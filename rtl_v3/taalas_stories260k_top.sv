// Single-stream Stories260K decoder. Load the model once while idle, then
// submit a length command and exactly prompt_len token IDs. Results include
// teacher-forced prompt positions. The final prompt prediction is answer 0.
// The host can stall logits or tokens. Feedback never crosses the host.
// Signed Q16.16 vectors, symmetric INT8 weights, Q24 row scales and Q8.8 KV.
module taalas_stories260k_top #(
    parameter int MAC_ROWS=4,         // 1 or 4 independent output rows per vector beat
    parameter int HEAD_BITS=8,        // 8 or 10, Transformer weights remain signed INT8
    parameter bit OPT_SQRT_RADIX4=0,  // 0: 32-cyc baseline (T6 parity); 1: 16-cyc bit-exact Radix-4 sqrt
    parameter bit OPT_KV_ECC=0        // 0: 256b KV baseline (T6 parity); 1: 288b inline 16x(72,64) SECDED ECC
) (
    input logic clk, rst_n,
    input logic cfg_valid_i, output logic cfg_ready_o,
    input logic [2:0] cfg_space_i, input logic [15:0] cfg_addr_i,
    input logic [127:0] cfg_data_i,
    input logic cmd_valid_i, output logic cmd_ready_o,
    input logic [9:0] prompt_len_i, answer_len_i,
    input logic stop_eos_i, input logic [8:0] eos_id_i,
    input logic in_valid_i, output logic in_ready_o, input logic [19:0] token_i,
    output logic logit_valid_o, input logic logit_ready_i,
    output logic [8:0] logit_id_o, output logic signed [31:0] logit_o,
    output logic out_valid_o, input logic out_ready_i,
    output logic [8:0] token_o, pos_o, output logic answer_o, last_o,
    output logic error_o, busy_o
);
    typedef enum logic [4:0] {IDLE,INPUT_ID,EMBED,NORM_SUM,ROOT,RECIP,NORM_APPLY,
        FETCH,DOT,EMIT,ROTATE,STORE,SCAN_PRIME,SCAN,WAIT_ATTN,ACT,EMBED_PRIME,NORM_DRAIN,DRAIN,RETIRE,DOT_DRAIN,VARIANCE} state_t;
    typedef enum logic [2:0] {Q,K,V,O,GATE,UP,DOWN,HEAD} matrix_t;
    state_t state;
    matrix_t matrix;
    if ((MAC_ROWS!=1 && MAC_ROWS!=4) || (HEAD_BITS!=8 && HEAD_BITS!=10))
        initial $fatal(1,"Unsupported Stories geometry");
    localparam int WA=$clog2(16288/MAC_ROWS), HA=$clog2(2048/MAC_ROWS);
    localparam int SHIFT=MAC_ROWS==4 ? 2 : 0;
    logic signed [31:0] x[0:63], vec[0:175], gate[0:171], up[0:171], qk[0:95];
    logic [1023:0] query;
    logic [511:0] key,value;
    logic [8:0] input_id, eos, last_pos, first_answer;
    logic stop_eos;
    logic [2:0] layer;
    logic [8:0] idx,row,scan_pos;
    logic [8:0] issue_row;
    logic [2:0] scale_valid;
    logic [8:0] tag0,tag1;
    logic signed [31:0] projected;
    logic [3:0] beat;
    logic [13:0] weight_addr;
    logic [11:0] scale_addr;
    logic signed [47:0] sums[MAC_ROWS];
    logic signed [31:0] best;
    logic [69:0] squares;
    logic [63:0] variance;
    logic [31:0] root;
    logic [5:0] root_bit;
    logic [47:0] reciprocal;
    logic [40:0] dividend;
    logic [32:0] remainder;
    wire [32:0] shifted_rem={remainder[31:0],dividend[40]};
    wire quotient_bit=shifted_rem>={1'b0,root};
    // Registered observation points used by the non-driving UVM monitor.
    logic tap;
    logic [4:0] tap_kind;
    logic [8:0] tap_index;
    logic signed [31:0] tap_data;
    // Keep the main FSM instrumentable by VCS tmerge. A task with side
    // effects here excludes the entire clocked process from X propagation.
    function automatic logic [45:0] observation(input logic [4:0] kind,
            input logic [8:0] lane, input logic signed [31:0] data);
        observation = {kind, lane, data};
    endfunction

    logic [3:0] cfg_pipe;
    assign busy_o=state!=IDLE;
    assign cfg_ready_o=rst_n && !busy_o;
    assign cmd_ready_o=cfg_ready_o && !cfg_valid_i && !(|cfg_pipe);
    assign in_ready_o=rst_n && state==INPUT_ID;
    assign logit_valid_o=rst_n && scale_valid[2] && matrix==HEAD;
    assign logit_id_o=row;
    assign out_valid_o=rst_n && state==RETIRE;
    assign answer_o=pos_o>=first_answer;
    assign last_o=(pos_o==last_pos) || (answer_o && stop_eos && token_o==eos);
    wire [10:0] length_sum={1'b0,prompt_len_i}+{1'b0,answer_len_i};
    wire config_ok = (cfg_space_i==0 && cfg_addr_i<16288) ||
        (cfg_space_i==1 && cfg_addr_i<3512) || (cfg_space_i==2 && cfg_addr_i<32768) ||
        (cfg_space_i==3 && cfg_addr_i<704) || (cfg_space_i==4 && cfg_addr_i<2048) ||
        (cfg_space_i==5 && cfg_addr_i<1537) ||
        (HEAD_BITS==10 && cfg_space_i==6 && cfg_addr_i<2048);
    wire load=cfg_valid_i && cfg_ready_o && config_ok;
    // A word may arrive every cycle. Flush pending writes on reset.
    // Configuration wins arbitration until the final physical write.
    logic [15:0] cfg_addr;
    logic [127:0] cfg_word,word1,word2;
    logic [2:0] cfg_space;
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) cfg_pipe<=0;
        else cfg_pipe<={cfg_pipe[2:1],cfg_pipe[0] && cfg_space==0,load};
    always_ff @(posedge clk) if (load) begin
        cfg_addr<=cfg_addr_i;
        cfg_word<=cfg_data_i;
        cfg_space<=cfg_space_i;
    end
    wire write_w=cfg_pipe[2], write_scale=cfg_pipe[0] && cfg_space==1;
    wire write_emb=cfg_pipe[0] && cfg_space==2, write_gamma=cfg_pipe[0] && cfg_space==3;
    wire write_phase=cfg_pipe[0] && cfg_space==4, write_sig=cfg_pipe[0] && cfg_space==5;
    wire write_hi=cfg_pipe[0] && cfg_space==6;
    // Keep the matrix and layer stable through the last accepted row.
    // A stalled head freezes all scale stages. The next dot group may
    // finish independently, but cannot issue into the blocked pipeline.
    wire advance=!logit_valid_o || logit_ready_i;
    wire issue=state==EMIT && advance;
    wire emit=scale_valid[2] && advance;
    wire [8:0] end_row=(matrix==K || matrix==V) ? 31 :
                       (matrix==GATE || matrix==UP) ? 171 : (matrix==HEAD ? 511 : 63);
    wire [1:0] lane=MAC_ROWS==4 ? issue_row[1:0] : 0;
    wire last_lane=lane==2'(MAC_ROWS-1);
    wire final_beat=beat==(matrix==DOWN ? 10 : 3);

    // Each down matrix has 16 groups of four 11-beat rows.
    // First isolate the layer, then the group, then the row.
    logic [13:0] ordinary1,ordinary2;
    logic [9:0] offset1;
    logic [11:0] base1,base2;
    logic down1,down2;
    logic [5:0] residual2;
    always_ff @(posedge clk) if (cfg_pipe[0] && cfg_space==0) begin
        word1<=cfg_word;
        ordinary1<=MAC_ROWS==1 ? cfg_addr[13:0] :
                   {cfg_addr[3:2],cfg_addr[13:4],cfg_addr[1:0]};
        down1<=0;
        offset1<=0;
        base1<=0;
        for (int d=0;d<5;d++)
            if (MAC_ROWS==4 && cfg_addr>=2848*d+2144 && cfg_addr<2848*d+2848) begin
                down1<=1;
                offset1<=10'(cfg_addr-(2848*d+2144));
                base1<=12'(712*d+536);
            end
    end
    always_ff @(posedge clk) if (cfg_pipe[1]) begin
        word2<=word1;
        ordinary2<=ordinary1;
        down2<=down1;
        base2<=0;
        residual2<=0;
        for (int h=0;h<16;h++)
            if (offset1>=44*h && offset1<44*(h+1)) begin
                base2<=base1+12'(11*h);
                residual2<=6'(offset1-44*h);
            end
    end
    wire [1:0] bank2=residual2>=33 ? 3 : residual2>=22 ? 2 : residual2>=11 ? 1 : 0;
    wire [11:0] index2=base2+12'(residual2)-12'(bank2*11);
    wire [13:0] mapped=down2 ? {bank2,index2} : ordinary2;
    wire restart=issue && last_lane && issue_row!=end_row;
    wire fetch=state==FETCH || restart || (state==DOT && !final_beat);
    wire [511:0] vector_word;
    for (genvar i=0;i<16;i++) assign vector_word[32*i+:32]=vec[16*beat+i];
    logic [511:0] vector_q;
    always_ff @(posedge clk) if (state==DOT) vector_q<=vector_word;
    wire signed [47:0] partial[MAC_ROWS];
    for (genvar r=0;r<MAC_ROWS;r++) begin : rows
        logic wr_q;
        logic [WA-1:0] local_addr;
        logic [127:0] local_word;
        wire selected=write_w && (MAC_ROWS==1 || mapped[13:12]==2'(r));
        always_ff @(posedge clk or negedge rst_n)
            if (!rst_n) wr_q<=0;
            else wr_q<=selected;
        always_ff @(posedge clk) if (selected) begin
            local_addr<=mapped[WA-1:0];
            local_word<=word2;
        end
        wire wr=rst_n && wr_q;
        wire [127:0] low;
        wire [31:0] high;
        taalas_stories_sram #(.DEPTH(16288/MAC_ROWS),.WIDTH(128)) weights(
            clk,wr||fetch,wr,wr ? local_addr : weight_addr[WA-1:0],local_word,low);
        if (HEAD_BITS==10) begin : extra
            wire wh=write_hi && (MAC_ROWS==1 || cfg_addr[3:2]==2'(r));
            wire [HA-1:0] host=MAC_ROWS==1 ? HA'(cfg_addr) :
                HA'({cfg_addr[10:4],cfg_addr[1:0]});
            wire [HA-1:0] next_high=HA'(weight_addr-14'(14240/MAC_ROWS));
            taalas_stories_sram #(.DEPTH(2048/MAC_ROWS),.WIDTH(32)) high_planes(
                clk,wh||(fetch && matrix==HEAD),wh,wh ? host : next_high,cfg_word[31:0],high);
        end else assign high='0;
        logic [127:0] low_q;
        logic [31:0] high_q;
        always_ff @(posedge clk) if (state==DOT) begin
            low_q<=low;
            // Resolve the high-plane mux alongside the synchronous read.
            // An INT8 lane supplies two copies of its sign bit.
            for (int j=0;j<16;j++)
                high_q[2*j+:2]<=HEAD_BITS==10 && matrix==HEAD
                    ? high[2*j+:2] : {2{low[8*j+7]}};
        end
        taalas_stories_mac #(.B(HEAD_BITS)) mac(clk,state==DOT || state==DOT_DRAIN,vector_q,low_q,high_q,
            HEAD_BITS==10,partial[r]);
        always_ff @(posedge clk) begin
            // The registered four-product groups trail the SRAM by two
            // beats. Keep the final group live through every stalled issue.
            if (state==DOT && beat>=2)
                sums[r]<=beat==2 ? partial[r] : sums[r]+partial[r];
            if (state==DOT_DRAIN) sums[r]<=sums[r]+partial[r];
        end
    end
    // Prime the synchronous scale while accumulating the last beat.
    // With CE low, a synchronous RAM may invalidate its output. Re-read
    // the current address while blocked, including a stalled last lane.
    wire scale_read=state==DOT_DRAIN || (state==EMIT && (!advance || !last_lane));
    wire signed [31:0] row_scale;
    taalas_stories_sram #(.DEPTH(3512),.WIDTH(32)) scales(
        clk,write_scale||scale_read,write_scale,
        write_scale ? cfg_addr[11:0] : scale_addr+12'(issue),cfg_word[31:0],row_scale);
    wire signed [31:0] embed_word,gain;
    wire [5:0] emb_next=state==EMBED_PRIME ? 0 : idx[5:0]+6'd1;
    taalas_stories_sram #(.DEPTH(32768),.WIDTH(32)) embeddings(
        clk,write_emb||state==EMBED_PRIME||(state==EMBED && idx<63),write_emb,
        write_emb ? cfg_addr[14:0] : {input_id,emb_next},cfg_word[31:0],embed_word);
    function automatic logic signed [31:0] sat(input logic signed [63:0] a);
        if (a>2147483647) sat = 32'sh7fffffff;
        else if (a< -64'sd2147483648) sat = 32'sh80000000;
        else sat = a[31:0];
    endfunction
    function automatic logic signed [31:0] q16(input logic signed [63:0] a);
        return sat((a+32768)>>>16);
    endfunction
    function automatic logic signed [15:0] q8(input logic signed [31:0] a);
        logic signed [63:0] t;
        t=(64'(a)+128)>>>8;
        if (t>32767) q8 = 16'sh7fff;
        else if (t< -32768) q8 = 16'sh8000;
        else q8 = t[15:0];
    endfunction
    // Consume two radicand bits per cycle (or four when OPT_SQRT_RADIX4=1).
    // The reciprocal divider is idle during ROOT, so its 33-bit remainder can be reused.
    wire [31:0] root_next, root_next2;
    wire [32:0] sqrt_rem, sqrt_rem2;
    taalas_sqrt_step digit(root[30:0],remainder[31:0],variance[63:62],
                           root_next,sqrt_rem);
    taalas_sqrt_step digit2(root_next[30:0],sqrt_rem[31:0],variance[61:60],
                            root_next2,sqrt_rem2);
    wire signed [31:0] xi=x[idx[5:0]];
    // Cut the 64:1 selection off the multiplier. Index 64 computes
    // lane 63. VARIANCE consumes that final square without an extra state.
    logic signed [31:0] square_input_q;
    logic signed [63:0] square;
    always_ff @(posedge clk) if (state==NORM_SUM) begin
        if (idx<64) square_input_q<=xi;
        if (idx!=0) square<=square_input_q*square_input_q;
    end
    wire [69:0] next_squares=squares+{6'b0,square};
    wire [5:0] gain_next=state==RECIP ? 0 : idx[5:0]+6'd1;
    wire [9:0] gamma_addr=(layer==5 ? 10'd640 : {layer,7'b0}+
                         (matrix==GATE ? 10'd64 : 10'd0))+{4'b0,gain_next};
    taalas_stories_sram #(.DEPTH(704),.WIDTH(32)) gamma(
        clk,write_gamma||(state==RECIP && root_bit==0)||(state==NORM_APPLY && idx<63),write_gamma,
        write_gamma ? cfg_addr[9:0] : gamma_addr,cfg_word[31:0],gain);
    logic signed [31:0] xi_q,gain_q;
    always_ff @(posedge clk) if (state==NORM_APPLY) begin
        xi_q<=xi;
        gain_q<=gain;
    end
    wire signed [31:0] weighted=q16(64'(xi_q)*64'(gain_q));
    // Keep the gamma SRAM and gain multiply out of the reciprocal multiply.
    // Preserve the original rounding point and drain lane 63 before the MAC.
    logic signed [31:0] weighted_q;
    always_ff @(posedge clk) if (state==NORM_APPLY || state==NORM_DRAIN) weighted_q<=weighted;
    // The observation tap keeps the original producer cycle. Its
    // monolithic product has no functional fanout after synthesis.
    wire signed [63:0] norm_product=weighted_q*$signed({1'b0,reciprocal});
    wire signed [31:0] normalized=sat((norm_product+8388608)>>>24);

    // Split the unsigned reciprocal into three zero-extended digits.
    // Truncate only modulo 2^64, exactly as the original product assignment.
    // Lane 63 writes at DOT beat 1 and is consumed at beat 3.
    wire norm_fire=(state==NORM_APPLY || state==NORM_DRAIN) && idx>=2;
    logic [2:0] norm_valid;
    logic [5:0] norm_dst0,norm_dst1,norm_dst2;
    logic signed [48:0] norm_part[3];
    logic signed [63:0] norm_join_q;
    logic signed [31:0] norm_wb_q;
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) norm_valid<=0;
        else norm_valid<={norm_valid[1:0],norm_fire};
    always_ff @(posedge clk) begin
        for (int k=0;k<3;k++)
            norm_part[k]<=weighted_q*$signed({1'b0,reciprocal[16*k+:16]});
        norm_join_q<=64'(norm_part[0])+(64'(norm_part[1])<<<16)+(64'(norm_part[2])<<<32);
        norm_wb_q<=sat((norm_join_q+64'sd8388608)>>>24);
        norm_dst0<=6'(idx-2);
        norm_dst1<=norm_dst0;
        norm_dst2<=norm_dst1;
    end

    wire signed [47:0] completed[MAC_ROWS];
    for (genvar r=0;r<MAC_ROWS;r++) assign completed[r]=sums[r]+partial[r];
    // Explicit leading zero keeps unsigned indices positive in slang RTLIL.
    wire signed [47:0] total=completed[MAC_ROWS==1 ? 0 : int'({1'b0, lane})];
    logic signed [47:0] total_q;
    logic signed [31:0] scale_q;
    logic signed [63:0] product_q;
    // Residual rows retire in ascending order, so the preceding write
    // targets a different x entry. Hold the operand with its tag on stalls.
    logic signed [31:0] residual_input_q;
    // Preserve the original signed 64-bit product and single Q24 rounding.
    // Tags advance with data, including bubbles between groups.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) scale_valid<='0;
        else if (advance) scale_valid<={scale_valid[1:0],issue};
    end
    always_ff @(posedge clk) if (advance) begin
        if (issue) begin
            total_q<=total; scale_q<=row_scale; tag0<=issue_row;
        end
        if (scale_valid[0]) begin
            product_q<=total_q*scale_q; tag1<=tag0;
        end
        if (scale_valid[1]) begin
            residual_input_q<=x[tag1[5:0]];
            projected<=sat((product_q+8388608)>>>24); row<=tag1;
        end
    end
    wire signed [31:0] residual=sat(64'(residual_input_q)+64'(projected));
    assign logit_o=projected;
    wire [63:0] cs;
    // The last V issue primes the phase SRAM. Three unstalled V drain
    // cycles hide the added sum, Q16 and Q8 pipeline registers.
    wire rotate_prime=issue && matrix==V && issue_row==31;
    wire rotating=state==ROTATE || (state==DRAIN && matrix==V);
    wire [1:0] phase_next=rotating ? idx[1:0]+2'd1 : 0;
    taalas_stories_sram #(.DEPTH(2048),.WIDTH(64)) phases(
        clk,write_phase||rotate_prime||(rotating && idx<47),write_phase,
        write_phase ? cfg_addr[10:0] : {pos_o,phase_next},cfg_word[63:0],cs);
    wire [5:0] pair_idx=idx<48 ? idx[5:0] : 0;
    logic signed [31:0] even_q,odd_q,co_q,si_q;
    logic signed [63:0] ec,os,es,oc;
    logic signed [63:0] rot_sum_a,rot_sum_b;
    logic signed [31:0] rot_q16_a,rot_q16_b;
    logic signed [15:0] rot_a,rot_b;
    always_ff @(posedge clk) if (rotating) begin
        even_q<=qk[2*pair_idx]; odd_q<=qk[2*pair_idx+1];
        co_q<=cs[31:0]; si_q<=cs[63:32];
        ec<=even_q*co_q; os<=odd_q*si_q;
        es<=even_q*si_q; oc<=odd_q*co_q;
        rot_sum_a<=ec-os; rot_sum_b<=es+oc;
        rot_q16_a<=q16(rot_sum_a); rot_q16_b<=q16(rot_sum_b);
        rot_a<=q8(rot_q16_a); rot_b<=q8(rot_q16_b);
    end
    // The rotation counter advances every cycle through index 52.
    // Seed the write wave one edge before pair zero becomes valid.
    // The last key pair lands on the ROTATE to STORE transition.
    logic [47:0] rot_we;
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) rot_we<=0;
        else rot_we<={rot_we[46:0],rotating && idx==4};
    for (genvar j=0;j<32;j++) begin : write_query
        always_ff @(posedge clk)
            if (rot_we[j]) query[32*j+:32]<={rot_b,rot_a};
    end
    for (genvar j=0;j<16;j++) begin : write_key
        always_ff @(posedge clk)
            if (rot_we[32+j]) key[32*j+:32]<={rot_b,rot_a};
    end

    // ACT issues a gate/up pair, computes a registered lookup address,
    // captures the synchronous response and rounds SiLU before the up MAC.
    logic signed [31:0] g0,g1,g2,u0,u1,u2,swish_q,up_q;
    logic [10:0] lut_addr;
    logic [16:0] sig_q;
    wire signed [63:0] lut_index=((64'(g0)+512)>>>10)+768;
    wire [16:0] sig;
    taalas_stories_sram #(.DEPTH(1537),.WIDTH(17)) sigmoid(
        clk,write_sig||(state==ACT && idx>=2 && idx<174),write_sig,
        write_sig ? cfg_addr[10:0] : lut_addr,cfg_word[16:0],sig);
    logic signed [31:0] g3,u3;
    always_ff @(posedge clk) if (state==ACT) begin
        if (idx<172) begin g0<=gate[idx]; u0<=up[idx]; end
        lut_addr<=lut_index<0 ? 0 : (lut_index>1536 ? 11'd1536 : lut_index[10:0]);
        g1<=g0; g2<=g1; g3<=g2;
        u1<=u0; u2<=u1; u3<=u2;
        sig_q<=sig;
        swish_q<=q16(64'(g3)*$signed({1'b0,sig_q}));
        up_q<=u3;
    end
    wire signed [63:0] act_product=64'(swish_q)*64'(up_q);
    // ACT produces one result per cycle. The last two writes (170,171)
    // overlap FETCH and DOT beat 0. DOT reads them only at beat 10.
    wire act_fire=state==ACT && idx>=5;
    wire [7:0] act_lane=8'(idx-5);
    logic [1:0] act_valid;
    logic [7:0] act_dst0,act_dst1;
    logic signed [63:0] act_product_q;
    logic signed [31:0] activated_q;
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) act_valid<=0;
        else act_valid<={act_valid[0],act_fire};
    always_ff @(posedge clk) begin
        act_product_q<=act_product;
        act_dst0<=act_lane;
        activated_q<=q16(act_product_q);
        act_dst1<=act_dst0;
    end
    // Each group stores five layers of 512 positions. All four banks
    // append together, then advance in lockstep at one position per cycle.
    wire append=state==STORE && rst_n;
    wire prefetch=state==SCAN_PRIME || (state==SCAN && scan_pos<pos_o);
    wire [8:0] next_pos=state==SCAN_PRIME ? 0 : scan_pos+9'd1;
    wire [11:0] kv_addr={layer,append ? pos_o : next_pos};
    wire [255:0] history[4],attention[4];
    wire [3:0] group_valid;
    wire [3:0] kv_group_sec, kv_group_ded;
    wire kv_ecc_sec_any = (state==SCAN) && (|kv_group_sec);
    wire kv_ecc_ded_any = (state==SCAN) && (|kv_group_ded);
    logic [15:0] kv_ecc_sec_cnt_q, kv_ecc_ded_cnt_q;
    wire attention_valid=&group_valid;
    logic history_valid,history_last;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            history_valid<=0; history_last<=0;
            kv_ecc_sec_cnt_q<=16'd0; kv_ecc_ded_cnt_q<=16'd0;
        end else begin
            history_valid<=state==SCAN;
            history_last<=state==SCAN && scan_pos==pos_o;
            if (OPT_KV_ECC && kv_ecc_sec_any) kv_ecc_sec_cnt_q <= kv_ecc_sec_cnt_q + 16'd1;
            if (OPT_KV_ECC && kv_ecc_ded_any) kv_ecc_ded_cnt_q <= kv_ecc_ded_cnt_q + 16'd1;
        end
    end
    for (genvar h=0;h<4;h++) begin : kv_group
        wire [255:0] kv_in={value[128*h+:128],key[128*h+:128]};
        if (OPT_KV_ECC) begin : gen_kv_ecc
            wire [31:0]  kv_ecc_wr;
            wire [287:0] kv_sram_rd;
            wire [3:0]   lane_sec, lane_ded;
            for (genvar ln=0; ln<4; ln++) begin : ecc_lane
                wire [7:0] unused_syn;
                taalas_secded72_enc u_kv_enc (
                    .data_i (kv_in[64*ln +: 64]),
                    .ecc_o  (kv_ecc_wr[8*ln +: 8])
                );
                taalas_secded72_dec u_kv_dec (
                    .data_i      (kv_sram_rd[64*ln +: 64]),
                    .ecc_i       (kv_sram_rd[256 + 8*ln +: 8]),
                    .data_corr_o (history[h][64*ln +: 64]),
                    .syndrome_o  (unused_syn),
                    .sec_err_o   (lane_sec[ln]),
                    .ded_err_o   (lane_ded[ln])
                );
            end
            taalas_stories_sram #(.DEPTH(2560),.WIDTH(288)) cache(
                clk,append||prefetch,append,kv_addr,{kv_ecc_wr,kv_in},kv_sram_rd);
            assign kv_group_sec[h] = |lane_sec;
            assign kv_group_ded[h] = |lane_ded;
        end else begin : gen_kv_raw
            taalas_stories_sram #(.DEPTH(2560),.WIDTH(256)) cache(
                clk,append||prefetch,append,kv_addr,kv_in,history[h]);
            assign kv_group_sec[h] = 1'b0;
            assign kv_group_ded[h] = 1'b0;
        end
        logic [255:0] data_q;
        always_ff @(posedge clk) if (state==SCAN) data_q<=history[h];
        taalas_flash_decode_attention #(.HEAD_DIM(8),.GQA_RATIO(2),
            .PIPELINE_SCORE(1),.SINGLE_SEQUENCE(1),.FREE_RUN_SCORE(1)) flash(
            .clk(clk),.rst_n(rst_n),.start_seq_i(1'b0),.kv_valid_i(history_valid),
            .kv_last_i(history_last),.q_heads_i(query[256*h+:256]),
            .k_shared_i(data_q[127:0]),.v_shared_i(data_q[255:128]),
            .scale_log2e_q8_8_i(16'd131),.log2e_scale_en_i(1'b0),
            .step_valid_o(),.out_valid_o(group_valid[h]),.attn_out_o(attention[h]),
            .max_score_o(),.denom_sum_o());
    end
    logic [2:0] tap_layer;
    wire embedding_event=state==EMBED && idx==0;
    wire projection_event=emit && (matrix==O || matrix==DOWN);
    wire [4:0] projection_kind=matrix==O ? 5 : 12;
    wire store_event=state==STORE;
    wire attention_event=state==WAIT_ATTN && attention_valid;
    wire scan_event=state==SCAN;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state<=IDLE; error_o<=0; tap<=0; token_o<=0; pos_o<=0;
            idx<=0; issue_row<=0; beat<=0; layer<=0; scan_pos<=0;
            first_answer<=0; last_pos<=0; stop_eos<=0; eos<=0;
            weight_addr<=0; scale_addr<=0; matrix<=Q; input_id<=0;
            best<=0; squares<=0; root<=0; root_bit<=0;
            variance<=0; reciprocal<=0; dividend<=0; remainder<=0;
        end else begin
            error_o<=OPT_KV_ECC && kv_ecc_ded_any; tap<=0; tap_layer<=layer;
            if (act_valid[1]) vec[act_dst1]<=activated_q;
            if (norm_valid[2]) vec[norm_dst2]<=norm_wb_q;
            case (state)
                IDLE: begin
                    if (cfg_valid_i) error_o<=!config_ok;
                    else if (cmd_valid_i && cmd_ready_o) begin
                        if (prompt_len_i==0 || answer_len_i==0 || length_sum>513) error_o<=1;
                        else begin
                            first_answer<=9'(prompt_len_i-1);
                            last_pos<=9'(length_sum-2);
                            eos<=eos_id_i; stop_eos<=stop_eos_i;
                            pos_o<=0; state<=INPUT_ID;
                        end
                    end
                end
                INPUT_ID: if (in_valid_i) begin
                    // Validate the full ingress width before narrowing to the vocabulary.
                    if (token_i>=512) begin error_o<=1; state<=IDLE; end
                    else begin input_id<=token_i[8:0]; idx<=0; layer<=0; state<=EMBED_PRIME; end
                end
                EMBED_PRIME: state<=EMBED;
                EMBED: begin
                    x[idx[5:0]]<=embed_word;
                    {tap,tap_kind,tap_index,tap_data} <= {1'b1,observation(0,idx,embed_word)};
                    if (idx==63) begin
                        weight_addr<=0; scale_addr<=0; matrix<=Q; squares<=0;
                        idx<=0; state<=NORM_SUM;
                    end else idx<=idx+1'b1;
                end
                NORM_SUM: begin
                    if (idx>=2) squares<=next_squares;
                    if (idx==64) begin
                        root<=0; root_bit<=OPT_SQRT_RADIX4 ? 6'd15 : 6'd31; idx<=0; state<=VARIANCE;
                    end else idx<=idx+1'b1;
                end
                VARIANCE: begin
                    variance<=next_squares[69:6]+64'd42950;
                    remainder<=0;
                    state<=ROOT;
                end
                ROOT: begin
                    root<=OPT_SQRT_RADIX4 ? root_next2 : root_next;
                    variance<=OPT_SQRT_RADIX4 ? {variance[59:0],4'b0} : {variance[61:0],2'b0};
                    remainder<=OPT_SQRT_RADIX4 ? sqrt_rem2 : sqrt_rem;
                    if (root_bit==0) begin
                        // Restoring division of round(2^40 / sqrt(variance)).
                        // Before the last shift, root (radix-2) or root_next (radix-4) is floor(sqrt/2).
                        dividend<=(41'd1<<40)+{10'b0, OPT_SQRT_RADIX4 ? root_next[30:0] : root[30:0]};
                        reciprocal<=0; remainder<=0; root_bit<=40; state<=RECIP;
                    end
                    else root_bit<=root_bit-1'b1;
                end
                RECIP: begin
                    dividend<={dividend[39:0],1'b0};
                    remainder<=quotient_bit ? shifted_rem-{1'b0,root} : shifted_rem;
                    reciprocal<={reciprocal[46:0],quotient_bit};
                    if (root_bit==0) state<=NORM_APPLY;
                    else root_bit<=root_bit-1'b1;
                end
                NORM_APPLY,NORM_DRAIN: begin
                    if (idx>=2) begin
                        {tap,tap_kind,tap_index,tap_data} <= {1'b1,observation(matrix==Q ? 1 : (matrix==GATE ? 7 : 13),idx-2,normalized)};
                    end
                    if (idx==63) state<=NORM_DRAIN;
                    if (idx==65) begin
                        idx<=0; issue_row<=0; beat<=0; state<=FETCH;
                    end else idx<=idx+1'b1;
                end
                FETCH: begin
                    weight_addr<=weight_addr+1'b1;
                    beat<=0; state<=DOT;
                end
                DOT: begin
                    if (final_beat) state<=DOT_DRAIN;
                    else begin beat<=beat+1'b1; weight_addr<=weight_addr+1'b1; end
                end
                DOT_DRAIN: state<=EMIT;
                EMIT: if (issue) begin
                    if (rotate_prime) idx<=0;
                    scale_addr<=scale_addr+1'b1;
                    issue_row<=issue_row==end_row ? 0 : issue_row+1'b1;
                    if (issue_row==end_row) state<=DRAIN;
                    else if (restart) begin
                        weight_addr<=weight_addr+1'b1; beat<=0; state<=DOT;
                    end
                end
                DRAIN: if (matrix==V) idx<=idx+1'b1;
                ROTATE: begin
                    if (idx==52) begin idx<=0; state<=STORE; end
                    else idx<=idx+1'b1;
                end
                STORE: begin scan_pos<=0; state<=SCAN_PRIME; end
                SCAN_PRIME: state<=SCAN;
                SCAN: begin
                    if (scan_pos==pos_o) state<=WAIT_ATTN;
                    else scan_pos<=scan_pos+1'b1;
                end
                WAIT_ATTN: if (attention_valid) begin
                    for (int h=0;h<4;h++)
                        for (int i=0;i<16;i++)
                            vec[16*h+i]<=$signed({{8{attention[h][16*i+15]}},attention[h][16*i+:16],8'b0});
                    matrix<=O; state<=FETCH;
                end
                ACT: begin
                    if (idx>=5) begin
                        {tap,tap_kind,tap_index,tap_data} <= {1'b1,observation(10,idx-5,q16(act_product))};
                    end
                    if (idx==176) begin
                        for (int i=172;i<176;i++) vec[i]<=0;
                        idx<=0; matrix<=DOWN; state<=FETCH;
                    end else idx<=idx+1'b1;
                end
                RETIRE: if (out_ready_i) begin
                    if (last_o) state<=IDLE;
                    else begin
                        pos_o<=pos_o+1'b1;
                        if (answer_o) begin
                            input_id<=token_o; idx<=0; layer<=0; state<=EMBED_PRIME;
                        end else state<=INPUT_ID;
                    end
                end
                default: begin error_o<=1; state<=IDLE; end
            endcase
            if (emit) begin
                case (matrix)
                    Q: begin
                        qk[row[6:0]]<=projected;
                        {tap,tap_kind,tap_index,tap_data} <= {1'b1,observation(2,row,projected)};
                        if (row==63) begin matrix<=K; state<=FETCH; end
                    end
                    K: begin
                        qk[64+row]<=projected;
                        {tap,tap_kind,tap_index,tap_data} <= {1'b1,observation(3,row,projected)};
                        if (row==31) begin matrix<=V; state<=FETCH; end
                    end
                    V: begin
                        value[16*row+:16]<=q8(projected);
                        {tap,tap_kind,tap_index,tap_data} <= {1'b1,observation(4,row,projected)};
                        if (row==31) state<=ROTATE;
                    end
                    O: begin
                        x[row[5:0]]<=residual;
                        {tap,tap_kind,tap_index,tap_data} <= {1'b1,observation(6,row,residual)};
                        if (row==63) begin matrix<=GATE; squares<=0; idx<=0; state<=NORM_SUM; end
                    end
                    GATE: begin
                        gate[row[7:0]]<=projected;
                        {tap,tap_kind,tap_index,tap_data} <= {1'b1,observation(8,row,projected)};
                        if (row==171) begin matrix<=UP; state<=FETCH; end
                    end
                    UP: begin
                        up[row[7:0]]<=projected;
                        {tap,tap_kind,tap_index,tap_data} <= {1'b1,observation(9,row,projected)};
                        if (row==171) begin idx<=0; state<=ACT; end
                    end
                    DOWN: begin
                        x[row[5:0]]<=residual;
                        {tap,tap_kind,tap_index,tap_data} <= {1'b1,observation(11,row,residual)};
                        if (row==63) begin
                            matrix<=layer==4 ? HEAD : Q;
                            layer<=layer+1'b1; idx<=0; squares<=0; state<=NORM_SUM;
                        end
                    end
                    HEAD: begin
                        if (row==511) state<=RETIRE;
                        if (row==0 || projected>best) begin best<=projected; token_o<=row; end
                    end
                    default: begin error_o<=1; state<=IDLE; end
                endcase
            end
        end
    end
endmodule

// For a prefix equal to r*r + u with 0 <= u <= 2*r, appending d
// gives (2*r)^2 + 4*u + d. The next square costs 4*r+1.
// Before the last iteration r has at most 31 bits and u at most 32.
module taalas_sqrt_step(input logic [30:0] r, input logic [31:0] u,
                        input logic [1:0] d, output logic [31:0] result,
                        output logic [32:0] residue);
    wire [33:0] shifted={u,d};
    wire [34:0] diff={1'b0,shifted}-{2'b0,r,2'b01};
    assign result={r,!diff[34]};
    assign residue=diff[34] ? shifted[32:0] : diff[32:0];
endmodule
