// Single-stream Stories260K decoder. Load the model once while idle, then
// submit a length command and exactly prompt_len token IDs. Results include
// teacher-forced prompt positions. The final prompt prediction is answer 0.
// The host can stall logits or tokens. Feedback never crosses the host.
// Signed Q16.16 vectors, symmetric INT8 weights, Q24 row scales and Q8.8 KV.
module taalas_stories260k_top #(
    parameter int MAC_ROWS=4,    // 1 or 4 independent output rows per vector beat
    parameter int HEAD_BITS=8    // 8 or 10, Transformer weights remain signed INT8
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
        FETCH,DOT,EMIT,ROTATE,STORE,SCAN_PRIME,SCAN,WAIT_ATTN,ACT,EMBED_PRIME,NORM_DRAIN,ACT_DRAIN,RETIRE} state_t;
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
    logic [1:0] grp;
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
    task automatic observe(input logic [4:0] kind,input logic [8:0] lane,
                           input logic signed [31:0] data);
        begin tap<=1; tap_kind<=kind; tap_index<=lane; tap_data<=data; end
    endtask

    assign busy_o=state!=IDLE;
    assign cfg_ready_o=rst_n && !busy_o;
    assign cmd_ready_o=cfg_ready_o && !cfg_valid_i;
    assign in_ready_o=rst_n && state==INPUT_ID;
    assign logit_valid_o=rst_n && state==EMIT && matrix==HEAD;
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
    wire write_w=load && cfg_space_i==0, write_scale=load && cfg_space_i==1;
    wire write_emb=load && cfg_space_i==2, write_gamma=load && cfg_space_i==3;
    wire write_phase=load && cfg_space_i==4, write_sig=load && cfg_space_i==5;
    wire write_hi=load && cfg_space_i==6;
    wire emit=state==EMIT && (matrix!=HEAD || logit_ready_i);
    wire [1:0] lane=MAC_ROWS==4 ? row[1:0] : 0;
    wire last_lane=lane==2'(MAC_ROWS-1);
    wire final_beat=beat==(matrix==DOWN ? 10 : 3);

    // Keep the original random-access row-major load ABI. Ordinary rows have
    // four beats. Each layer ends with 64 eleven-beat down rows, padded to 176.
    // Each down row occupies [start,start+11). At most one interval
    // matches. Reduce constant masks in parallel, then subtract once.
    // The divisions here run only at elaboration.
    function automatic logic [319:0] mask(input int k);
        int start,local_start;
        logic [13:0] code;
        for (int n=0;n<320;n++) begin
            start=2848*(n/64)+2144+11*(n%64);
            local_start=712*(n/64)+536+11*((n%64)/4);
            code={2'(n),12'(start-local_start)};
            mask[n]=code[k];
        end
    endfunction
    wire [13:0] mapped;
    if (MAC_ROWS==1) assign mapped=cfg_addr_i[13:0];
    else begin : load_decode
        wire [13:0] a=cfg_addr_i[13:0];
        wire [319:0] hit;
        wire [13:0] code;
        for (genvar n=0;n<320;n++) begin : interval
            localparam int BASE=2848*(n/64)+2144+11*(n%64);
            assign hit[n]=(a>=14'(BASE)) && (a<14'(BASE+11));
        end
        for (genvar k=0;k<14;k++) begin : reduce
            localparam logic [319:0] MASK=mask(k);
            assign code[k]=|(hit & MASK);
        end
        assign mapped=(|hit) ? {code[13:12],12'(a[11:0]-code[11:0])} :
                              {a[3:2],a[13:4],a[1:0]};
    end
    wire fetch=state==FETCH || (state==DOT && !final_beat);
    wire [511:0] vector_word;
    for (genvar i=0;i<16;i++) assign vector_word[32*i+:32]=vec[16*beat+i];
    wire signed [47:0] partial[MAC_ROWS];
    for (genvar r=0;r<MAC_ROWS;r++) begin : rows
        wire wr=write_w && (MAC_ROWS==1 || mapped[13:12]==2'(r));
        wire [127:0] low;
        wire [31:0] high;
        taalas_stories_sram #(.DEPTH(16288/MAC_ROWS),.WIDTH(128)) weights(
            clk,wr||fetch,wr,wr ? mapped[WA-1:0] : weight_addr[WA-1:0],cfg_data_i,low);
        if (HEAD_BITS==10) begin : extra
            wire wh=write_hi && (MAC_ROWS==1 || cfg_addr_i[3:2]==2'(r));
            wire [HA-1:0] host=MAC_ROWS==1 ? HA'(cfg_addr_i) :
                HA'({cfg_addr_i[10:4],cfg_addr_i[1:0]});
            wire [HA-1:0] next_high=HA'(weight_addr-14'(14240/MAC_ROWS));
            taalas_stories_sram #(.DEPTH(2048/MAC_ROWS),.WIDTH(32)) high_planes(
                clk,wh||(fetch && matrix==HEAD),wh,wh ? host : next_high,cfg_data_i[31:0],high);
        end else assign high='0;
        taalas_stories_mac #(.B(HEAD_BITS)) mac(vector_word,low,high,
            HEAD_BITS==10 && matrix==HEAD,partial[r]);
        always_ff @(posedge clk) if (state==DOT)
            sums[r]<=beat==0 ? partial[r] : sums[r]+partial[r];
    end
    // Only one result per cycle leaves the group. Share the rescaler and
    // prefetch its next scale only when retirement advances.
    wire signed [31:0] row_scale;
    taalas_stories_sram #(.DEPTH(3512),.WIDTH(32)) scales(
        clk,write_scale||(state==DOT && final_beat)||(emit && !last_lane),write_scale,
        write_scale ? cfg_addr_i[11:0] : scale_addr+12'(emit),cfg_data_i[31:0],row_scale);
    wire signed [31:0] embed_word,gain;
    wire [5:0] emb_next=state==EMBED_PRIME ? 0 : idx[5:0]+6'd1;
    taalas_stories_sram #(.DEPTH(32768),.WIDTH(32)) embeddings(
        clk,write_emb||state==EMBED_PRIME||(state==EMBED && idx<63),write_emb,
        write_emb ? cfg_addr_i[14:0] : {input_id,emb_next},cfg_data_i[31:0],embed_word);
    function automatic logic signed [31:0] sat(input logic signed [63:0] a);
        if (a>2147483647) return 32'sh7fffffff;
        if (a< -64'sd2147483648) return 32'sh80000000;
        return a[31:0];
    endfunction
    function automatic logic signed [31:0] q16(input logic signed [63:0] a);
        return sat((a+32768)>>>16);
    endfunction
    function automatic logic signed [15:0] q8(input logic signed [31:0] a);
        logic signed [63:0] t;
        t=(64'(a)+128)>>>8;
        if (t>32767) return 16'sh7fff;
        if (t< -32768) return 16'sh8000;
        return t[15:0];
    endfunction
    wire [31:0] trial=root | (32'b1<<root_bit);
    wire [63:0] trial_sq=trial*trial;
    wire signed [31:0] xi=x[idx[5:0]];
    wire signed [63:0] square=xi*xi;
    wire [69:0] next_squares=squares+{6'b0,square};
    wire [5:0] gain_next=state==RECIP ? 0 : idx[5:0]+6'd1;
    wire [9:0] gamma_addr=(layer==5 ? 10'd640 : {layer,7'b0}+
                         (matrix==GATE ? 10'd64 : 10'd0))+{4'b0,gain_next};
    taalas_stories_sram #(.DEPTH(704),.WIDTH(32)) gamma(
        clk,write_gamma||(state==RECIP && root_bit==0)||(state==NORM_APPLY && idx<63),write_gamma,
        write_gamma ? cfg_addr_i[9:0] : gamma_addr,cfg_data_i[31:0],gain);
    wire signed [31:0] weighted=q16(64'(xi)*64'(gain));
    // Keep the gamma SRAM and gain multiply out of the reciprocal multiply.
    // Preserve the original rounding point and drain lane 63 before the MAC.
    logic signed [31:0] weighted_q;
    always_ff @(posedge clk) if (state==NORM_APPLY) weighted_q<=weighted;
    wire signed [63:0] norm_product=weighted_q*$signed({1'b0,reciprocal});
    wire signed [31:0] normalized=sat((norm_product+8388608)>>>24);

    wire signed [47:0] total=sums[MAC_ROWS==1 ? 0 : int'(lane)];
    wire signed [63:0] scaled=total*row_scale;
    wire signed [31:0] projected=sat((scaled+8388608)>>>24);
    wire signed [31:0] residual=sat(64'($signed(x[row[5:0]]))+64'(projected));
    assign logit_o=projected;
    wire [8:0] end_row=(matrix==K || matrix==V) ? 31 :
                       (matrix==GATE || matrix==UP) ? 171 : (matrix==HEAD ? 511 : 63);
    wire [63:0] cs;
    wire [1:0] phase_next=state==ROTATE ? idx[1:0]+2'd1 : 0;
    taalas_stories_sram #(.DEPTH(2048),.WIDTH(64)) phases(
        clk,write_phase||(emit && matrix==V && row==31)||(state==ROTATE && idx<47),write_phase,
        write_phase ? cfg_addr_i[10:0] : {pos_o,phase_next},cfg_data_i[63:0],cs);
    wire signed [31:0] co=cs[31:0],si=cs[63:32];
    wire [5:0] pair_idx=state==ROTATE ? idx[5:0] : 0;
    wire signed [31:0] even=qk[2*pair_idx],odd=qk[2*pair_idx+1];
    wire signed [15:0] rot_a=q8(q16(64'(even)*co-64'(odd)*si));
    wire signed [15:0] rot_b=q8(q16(64'(even)*si+64'(odd)*co));
    wire signed [31:0] g=gate[idx[7:0]];
    wire [7:0] next_gate=state==ACT && idx<171 ? idx[7:0]+8'd1 : 0;
    wire signed [63:0] lut_index=((64'($signed(gate[next_gate]))+512)>>>10)+768;
    wire [10:0] lut_addr=lut_index<0 ? 0 : (lut_index>1536 ? 11'd1536 : lut_index[10:0]);
    // Endpoints round to exactly 0 and 65536.
    wire [16:0] sig;
    taalas_stories_sram #(.DEPTH(1537),.WIDTH(17)) sigmoid(
        clk,write_sig||(emit && matrix==UP && row==171)||(state==ACT && idx<171),write_sig,
        write_sig ? cfg_addr_i[10:0] : lut_addr,cfg_data_i[16:0],sig);
    wire signed [31:0] swish=q16(64'(g)*$signed({1'b0,sig}));
    // Cut the sigmoid SRAM -> two multipliers path at the rounded SiLU.
    // Delay the matching up lane with it, including the final lane.
    logic signed [31:0] swish_q,up_q;
    always_ff @(posedge clk) if (state==ACT) begin
        swish_q<=swish;
        up_q<=up[idx[7:0]];
    end
    wire signed [31:0] activated=q16(64'(swish_q)*64'(up_q));
    wire [13:0] write_addr={layer,grp,pos_o};
    wire [13:0] read_addr={layer,grp,scan_pos};
    // Issue one cycle before consumption. The final beat never reads past
    // the live prefix. Four layers occupy the main bank, layer 4 the tail.
    wire append=state==STORE && rst_n;
    wire prefetch=state==SCAN_PRIME || (state==SCAN && scan_pos<pos_o);
    wire [8:0] next_pos=state==SCAN_PRIME ? 0 : scan_pos+9'd1;
    wire [13:0] kv_addr=append ? write_addr : {layer,grp,next_pos};
    wire [255:0] kv_in={value[128*grp+:128],key[128*grp+:128]};
    wire [255:0] main_word,tail_word;
    taalas_stories_sram #(.DEPTH(8192),.WIDTH(256)) kv_main(
        clk,(append||prefetch)&&!kv_addr[13],append,kv_addr[12:0],kv_in,main_word);
    taalas_stories_sram #(.DEPTH(2048),.WIDTH(256)) kv_tail(
        clk,(append||prefetch)&&kv_addr[13],append,kv_addr[10:0],kv_in,tail_word);
    wire [255:0] history=read_addr[13] ? tail_word : main_word;
    wire attention_valid;
    wire [255:0] attention;
    taalas_flash_decode_attention #(.HEAD_DIM(8),.GQA_RATIO(2)) flash(
        .clk(clk),.rst_n(rst_n),.start_seq_i(1'b0),.kv_valid_i(state==SCAN),
        .kv_last_i(scan_pos==pos_o),.q_heads_i(query[256*grp+:256]),
        .k_shared_i(history[127:0]),.v_shared_i(history[255:128]),
        .scale_log2e_q8_8_i(16'd131),.log2e_scale_en_i(1'b0),
        .step_valid_o(),.out_valid_o(attention_valid),.attn_out_o(attention),
        .max_score_o(),.denom_sum_o());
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
            idx<=0; row<=0; beat<=0; grp<=0; layer<=0; scan_pos<=0;
            first_answer<=0; last_pos<=0; stop_eos<=0; eos<=0;
            weight_addr<=0; scale_addr<=0; matrix<=Q; input_id<=0;
            best<=0; squares<=0; root<=0; root_bit<=0;
            variance<=0; reciprocal<=0; dividend<=0; remainder<=0;
        end else begin
            error_o<=0; tap<=0; tap_layer<=layer;
            case (state)
                IDLE: begin
                    if (cfg_valid_i) error_o<=!config_ok;
                    else if (cmd_valid_i) begin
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
                    x[idx[5:0]]<=embed_word; observe(0,idx,embed_word);
                    if (idx==63) begin
                        weight_addr<=0; scale_addr<=0; matrix<=Q; squares<=0;
                        idx<=0; state<=NORM_SUM;
                    end else idx<=idx+1'b1;
                end
                NORM_SUM: begin
                    squares<=next_squares;
                    if (idx==63) begin
                        variance<=next_squares[69:6]+64'd42950;
                        root<=0; root_bit<=31; idx<=0; state<=ROOT;
                    end else idx<=idx+1'b1;
                end
                ROOT: begin
                    if (trial_sq<=variance) root<=trial;
                    if (root_bit==0) begin
                        // Restoring division of round(2^40 / sqrt(variance)).
                        // The final root bit never affects floor(root/2).
                        dividend<=(41'd1<<40)+{10'b0,root[31:1]};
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
                NORM_APPLY: begin
                    if (idx!=0) begin
                        vec[idx[7:0]-1'b1]<=normalized;
                        observe(matrix==Q ? 1 : (matrix==GATE ? 7 : 13),idx-1'b1,normalized);
                    end
                    if (idx==63) state<=NORM_DRAIN;
                    else idx<=idx+1'b1;
                end
                NORM_DRAIN: begin
                    vec[63]<=normalized;
                    observe(matrix==Q ? 1 : (matrix==GATE ? 7 : 13),9'd63,normalized);
                    idx<=0; row<=0; beat<=0; state<=FETCH;
                end
                FETCH: begin
                    weight_addr<=weight_addr+1'b1;
                    beat<=0; state<=DOT;
                end
                DOT: begin
                    if (final_beat) state<=EMIT;
                    else begin beat<=beat+1'b1; weight_addr<=weight_addr+1'b1; end
                end
                EMIT: if (matrix!=HEAD || logit_ready_i) begin
                    scale_addr<=scale_addr+1'b1;
                    row<=(row==end_row) ? 0 : row+1'b1;
                    if (last_lane) state<=FETCH;
                    case (matrix)
                        Q: begin
                            qk[row[6:0]]<=projected; observe(2,row,projected);
                            if (row==63) matrix<=K;
                        end
                        K: begin
                            qk[64+row]<=projected; observe(3,row,projected);
                            if (row==31) matrix<=V;
                        end
                        V: begin
                            value[16*row+:16]<=q8(projected); observe(4,row,projected);
                            if (row==31) begin idx<=0; state<=ROTATE; end
                        end
                        O: begin
                            x[row[5:0]]<=residual; observe(6,row,residual);
                            if (row==63) begin matrix<=GATE; squares<=0; idx<=0; state<=NORM_SUM; end
                        end
                        GATE: begin
                            gate[row[7:0]]<=projected; observe(8,row,projected);
                            if (row==171) matrix<=UP;
                        end
                        UP: begin
                            up[row[7:0]]<=projected; observe(9,row,projected);
                            if (row==171) begin idx<=0; state<=ACT; end
                        end
                        DOWN: begin
                            x[row[5:0]]<=residual; observe(11,row,residual);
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
                ROTATE: begin
                    if (idx<32) query[32*idx+:32]<={rot_b,rot_a};
                    else key[32*(idx-32)+:32]<={rot_b,rot_a};
                    if (idx==47) begin idx<=0; grp<=0; state<=STORE; end
                    else idx<=idx+1'b1;
                end
                STORE: begin scan_pos<=0; state<=SCAN_PRIME; end
                SCAN_PRIME: state<=SCAN;
                SCAN: begin
                    if (scan_pos==pos_o) state<=WAIT_ATTN;
                    else scan_pos<=scan_pos+1'b1;
                end
                WAIT_ATTN: if (attention_valid) begin
                    for (int i=0;i<16;i++)
                        vec[16*grp+i]<=$signed({{8{attention[16*i+15]}},attention[16*i+:16],8'b0});
                    if (grp==3) begin matrix<=O; state<=FETCH; end
                    else begin grp<=grp+1'b1; state<=STORE; end
                end
                ACT: begin
                    if (idx!=0) begin
                        vec[idx[7:0]-1'b1]<=activated;
                        observe(10,idx-1'b1,activated);
                    end
                    if (idx==171) state<=ACT_DRAIN;
                    else idx<=idx+1'b1;
                end
                ACT_DRAIN: begin
                    vec[171]<=activated; observe(10,9'd171,activated);
                    for (int i=172;i<176;i++) vec[i]<=0;
                    idx<=0; matrix<=DOWN; state<=FETCH;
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
        end
    end
endmodule
