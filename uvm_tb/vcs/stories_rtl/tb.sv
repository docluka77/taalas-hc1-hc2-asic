`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;
// Observe only accepted transfers. Reconstruct the greedy decision without
// looking at DUT state or the software references used for trace replay.
typedef enum {COMMAND, PROMPT_ID, LOOKUP, SCORE, RESULT} event_kind;
typedef struct {
    event_kind kind;
    int a,b,c,d;
} stories_event;
class stories_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(stories_scoreboard)
    uvm_analysis_imp #(stories_event,stories_scoreboard) observed;
    int prompt,limit,eos,position,expected_id,count,best,winner,requests,positions;
    bit active,stop_eos,have_id,looked_up;
    function new(string name,uvm_component parent);
        super.new(name,parent);
        observed=new("observed",this);
    endfunction
    function void write(stories_event e);
        bit answer,last;
        if (e.kind!=COMMAND && !active) `uvm_fatal("ORDER","event outside request")
        case (e.kind)
            COMMAND: begin
                if (active) `uvm_fatal("ORDER","overlapping requests")
                active=1; prompt=e.a; limit=e.a+e.b-1; stop_eos=e.c; eos=e.d;
                position=0; have_id=0; looked_up=0; count=0;
            end
            PROMPT_ID: begin
                if (position>=prompt || have_id || looked_up) `uvm_fatal("ORDER","unexpected host token")
                expected_id=e.a; have_id=1;
            end
            LOOKUP: begin
                if (!have_id || looked_up || e.a!=position || e.b!=expected_id)
                    `uvm_fatal("FEEDBACK","wrong internal embedding request")
                looked_up=1;
            end
            SCORE: begin
                if (!looked_up || count>=512 || e.a!=count) `uvm_fatal("ROW","unexpected LM row")
                if (count==0 || e.b>best) begin best=e.b; winner=count; end
                count++;
            end
            RESULT: begin
                answer=position>=prompt-1;
                last=position==limit-1 || (answer && stop_eos && winner==eos);
                if (count!=512 || e.a!=position || e.b!=winner || e.c!=answer || e.d!=last)
                    `uvm_fatal("GREEDY","winner, EOS or position disagrees with accepted logits")
                position++; positions++; count=0; looked_up=0;
                expected_id=winner; have_id=answer && !last;
                if (last) begin requests++; active=0; end
            end
        endcase
    endfunction
    function void check_phase(uvm_phase phase);
        if (active || !requests || count) `uvm_fatal("INCOMPLETE","unfinished stream")
        `uvm_info("STORIES_SCOREBOARD",$sformatf("requests=%0d positions=%0d",requests,positions),UVM_NONE)
    endfunction
endclass
interface stories_status;
    uvm_analysis_port #(stories_event) events=new("events",null);
    function automatic void send(event_kind kind,int a,int b=0,int c=0,int d=0);
        stories_event e;
        e='{kind,a,b,c,d};
        events.write(e);
    endfunction
    bit finished;
endinterface
class stories_test extends uvm_test;
    `uvm_component_utils(stories_test)
    function new(string name,uvm_component parent);
        super.new(name,parent);
    endfunction
    virtual stories_status status;
    stories_scoreboard scoreboard;
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        scoreboard=stories_scoreboard::type_id::create("scoreboard",this);
        if (!uvm_config_db#(virtual stories_status)::get(this,"","status",status))
            `uvm_fatal("CFG","status")
    endfunction
    function void connect_phase(uvm_phase phase);
        status.events.connect(scoreboard.observed);
    endfunction
    task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        wait(status.finished);
        `uvm_info("NEW_UVM_PASS","protocol complete, independent trace replay required",UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass

module tb_stories;
    bit clk,rst_n,cfg_valid_i,cmd_valid_i,stop_eos_i,in_valid_i;
    bit logit_ready_i=1,out_ready_i=1;
    logic cfg_ready_o,cmd_ready_o,in_ready_o,logit_valid_o,out_valid_o;
    logic answer_o,last_o,error_o,busy_o;
    logic [2:0] cfg_space_i;
    logic [15:0] cfg_addr_i;
    logic [127:0] cfg_data_i;
    logic [9:0] prompt_len_i,answer_len_i;
    logic [8:0] eos_id_i,logit_id_o,token_o,pos_o;
    logic [19:0] token_i;
    logic signed [31:0] logit_o;
    localparam int ROWS=`STORIES_ROWS, BITS=`STORIES_BITS;
    taalas_stories260k_top #(.MAC_ROWS(ROWS),.HEAD_BITS(BITS)) dut(.*);
    initial $display("STORIES_CONFIG rows=%0d bits=%0d",ROWS,BITS);
    // A second address oracle uses arithmetic on the incoming row-major
    // stream. Check every low-byte word, including every padded down row.
    logic [143:0] accepted[$];
    logic [143:0] local_expected;
    wire [ROWS-1:0] local_we;
    for (genvar bank=0;bank<ROWS;bank++) begin : observe_config
        assign local_we[bank]=dut.rows[bank].weights.we;
        always @(posedge clk) if (rst_n && local_we[bank]) begin
            if (dut.rows[bank].weights.addr!==local_expected[$clog2(16288/ROWS)-1:0] ||
                dut.rows[bank].weights.din!==local_expected[143:16] ||
                (ROWS==4 && local_expected[13:12]!==2'(bank)))
                `uvm_fatal("LOCAL","wrong SRAM payload, address or row")
        end
    end
    bit due;
    always @(posedge clk) if (!rst_n) begin
        accepted.delete();
        due<=0;
    end else begin
        if ($isunknown(local_we) || $countones(local_we)!=int'(due) ||
            (cmd_ready_o && (accepted.size()!=0 || due)))
            `uvm_fatal("DRAIN","missing write or early command")
        due<=dut.write_w;
        if (dut.write_w) begin
            logic [143:0] item;
            if (!accepted.size()) `uvm_fatal("WR","spurious write")
            item=accepted.pop_front();
            if (ROWS==1 && dut.mapped!==item[13:0]) `uvm_fatal("ADDR","wrong address")
            local_expected<={item[143:16],2'b0,dut.mapped};
        end
        if (cfg_valid_i && cfg_ready_o && cfg_space_i==0 && cfg_addr_i<16288)
            accepted.push_back({cfg_data_i,cfg_addr_i});
    end
    logic [15:0] address_pipe[3];
    always @(posedge clk) begin
        address_pipe[0]<=cfg_addr_i;
        address_pipe[1]<=address_pipe[0];
        address_pipe[2]<=address_pipe[1];
    end
    if (ROWS==4) begin : check_banks
        bit seen[16384];
        always @(posedge clk) if (dut.write_w) begin
            int a,base,beat_index,r,expected;
            a=address_pipe[2];
            base=(a/2848)*2848+2144;
            if (a>=base && a<14240) begin
                r=(a-base)/11;
                beat_index=(a-base)%11;
                expected=(r%4)*4096+base/4+(r/4)*11+beat_index;
            end else expected=((a/4)%4)*4096+(a/16)*4+a%4;
            if (dut.mapped!==14'(expected) || seen[expected] || expected%4096>=4072)
                `uvm_fatal("BANK","incorrect or duplicate bank address in static image")
            seen[expected]=1;
        end
    end
    // Independent FIFO of accepted rescale operations. Compare the
    // unrounded product and the complete retired tag across head stalls.
    logic signed [31:0] scale_image[3512];
    logic [46:0] expected_rows[$];
    always @(posedge clk) begin : check_retirement
        if (!rst_n) expected_rows.delete();
        else begin
            if (dut.write_scale) scale_image[dut.cfg_addr]=dut.cfg_word[31:0];
            if (dut.emit) begin
                logic [46:0] item;
                if (!expected_rows.size()) `uvm_fatal("PIPE","retirement without issue")
                item=expected_rows.pop_front();
                if ({dut.layer,dut.matrix,dut.row,dut.projected}!==item)
                    `uvm_fatal("PIPE","incorrect result, matrix, layer or row tag")
            end
            if (dut.issue) begin
                logic signed [79:0] full_product,rounded;
                logic [31:0] result;
                if (dut.row_scale!==scale_image[dut.scale_addr])
                    `uvm_fatal("PIPE","scale response misaligned")
                full_product=$signed(dut.total)*$signed(scale_image[dut.scale_addr]);
                if (full_product[79:63]!=={17{full_product[63]}})
                    `uvm_fatal("PIPE","model product exceeds 64 bits")
                rounded=(full_product+8388608)>>>24;
                result=rounded>2147483647 ? 32'h7fffffff :
                       rounded< -80'sd2147483648 ? 32'h80000000 : rounded[31:0];
                expected_rows.push_back({dut.layer,dut.matrix,dut.issue_row,result});
            end
            if (expected_rows.size()>3 || (out_valid_o && expected_rows.size()!=0))
                `uvm_fatal("PIPE","incorrect pipeline occupancy")
        end
    end
    stories_status status();
    always #5 clk=~clk;
    int trace,cycle,reads,logits,retired,transactions;
    bit capture,stalls,hold_logit,hold_token,force_block;
    logic [40:0] held_logit;
    logic [19:0] held_token;
    logic [255:0] shadow[10240];
    int written[20];
    int next_read[20];
    initial begin
        uvm_config_db#(virtual stories_status)::set(null,"*","status",status);
        run_test();
    end
    bit [511:0] blocked_rows;
    int blocked_cycles;
    always @(negedge clk) begin
        logit_ready_i=!force_block && (!stalls || cycle%5<3);
        // Hold every head row, including the last row of every group and
        // the very last logit, long enough for a following dot to finish.
        if (capture && stalls && pos_o==0 && logit_valid_o && !blocked_rows[logit_id_o]) begin
            logit_ready_i=0;
            blocked_cycles++;
            if (blocked_cycles>=17+(logit_id_o%7)) begin
                blocked_rows[logit_id_o]=1;
                blocked_cycles=0;
            end
        end
        out_ready_i=!stalls || cycle%7==0;
    end
    // Observe the actual register file after NBA, independently of
    // the arithmetic tap. Include the two writes that cross ACT exit.
    // Compare the pipelined vector store against the original signed
    // multiply at the producer tap, including both tail writes in DOT.
    bit [2:0] norm_due;
    logic [8:0] norm_lanes[3];
    logic signed [31:0] norm_values[3];
    int unsigned checked_norm;
    always @(posedge clk) begin
        if (!rst_n) norm_due<=0;
        else begin
            if (norm_due[2]) begin
                if (dut.vec[norm_lanes[2]]!==norm_values[2] || $isunknown(norm_values[2]))
                    `uvm_fatal("NORM_WRITE","wrong RMSNorm writeback")
                checked_norm++;
            end
            if (dut.norm_valid[2]!==norm_due[1] ||
                (norm_due[1] && ({3'b0,dut.norm_dst2}!==norm_lanes[1] ||
                 dut.act_valid[1] || dut.norm_wb_q!==norm_values[1])))
                `uvm_fatal("NORM_TIME","missing, overlapping or misdirected RMSNorm write")
            norm_due<={norm_due[1:0],dut.tap && dut.tap_kind inside {1,7,13}};
            norm_lanes[0]<=dut.tap_index;
            norm_values[0]<=dut.tap_data;
            for (int i=1;i<3;i++) begin
                norm_lanes[i]<=norm_lanes[i-1];
                norm_values[i]<=norm_values[i-1];
            end
        end
    end
    final $display("NORM_CHECKED %0d",checked_norm);
    bit [1:0] act_due;
    logic [8:0] act_lanes[2];
    logic signed [31:0] act_values[2];
    int unsigned checked_act;
    always @(posedge clk) begin
        if (!rst_n) act_due<=0;
        else begin
            if (act_due[1]) begin
                if (dut.vec[act_lanes[1]]!==act_values[1] || $isunknown(act_values[1]))
                    `uvm_fatal("ACT_WRITE","wrong activation writeback")
                checked_act++;
            end
            if (dut.act_valid[1]!==act_due[0] ||
                (act_due[0] && {1'b0,dut.act_dst1}!==act_lanes[0]))
                `uvm_fatal("ACT_TIME","missing, unexpected or misdirected write")
            act_due<={act_due[0],dut.tap && dut.tap_kind==10};
            act_lanes[0]<=dut.tap_index;
            act_lanes[1]<=act_lanes[0];
            act_values[0]<=dut.tap_data;
            act_values[1]<=act_values[0];
        end
    end
    final $display("ACT_CHECKED %0d",checked_act);
    always @(posedge clk) begin
        cycle++;
        if (cycle>180000000) `uvm_fatal("TIMEOUT","cycle watchdog")
        if (!rst_n) begin hold_logit=0; hold_token=0; end
        else if (capture) begin
            if ($isunknown({error_o,logit_valid_o,out_valid_o,in_ready_o,busy_o}) || error_o)
                `uvm_fatal("CTRL","unknown or unexpected error")
            if (hold_logit && (!logit_valid_o || {logit_id_o,logit_o}!==held_logit))
                `uvm_fatal("STALL","logit changed")
            if (hold_token && (!out_valid_o || {pos_o,token_o,answer_o,last_o}!==held_token))
                `uvm_fatal("STALL","token changed")
            hold_logit=logit_valid_o && !logit_ready_i;
            hold_token=out_valid_o && !out_ready_i;
            held_logit={logit_id_o,logit_o};
            held_token={pos_o,token_o,answer_o,last_o};
            if (cmd_valid_i && cmd_ready_o) begin
                status.send(COMMAND,prompt_len_i,answer_len_i,stop_eos_i,eos_id_i);
                reads=0; logits=0; retired=0;
                for (int h=0;h<20;h++) begin written[h]=-1; next_read[h]=0; end
                $fdisplay(trace,"B %0d",cycle);
            end
            if (in_valid_i && in_ready_o) status.send(PROMPT_ID,token_i);
            if (dut.embedding_event) status.send(LOOKUP,pos_o,dut.input_id);
            if (in_valid_i && in_ready_o) $fdisplay(trace,"I %0d %0d",cycle,token_i);
            if (dut.embedding_event) $fdisplay(trace,"D %0d %0d",pos_o,dut.input_id);
            if (dut.projection_event)
                $fdisplay(trace,"T %0d %0d %0d %0d",dut.layer,dut.projection_kind,dut.row,$signed(dut.projected));
            if (dut.tap) begin
                if ($isunknown({dut.tap_layer,dut.tap_kind,dut.tap_index,dut.tap_data}))
                    `uvm_fatal("X","unknown intermediate")
                $fdisplay(trace,"T %0d %0d %0d %0d",dut.tap_layer,dut.tap_kind,dut.tap_index,$signed(dut.tap_data));
            end
            if ($isunknown(dut.group_valid) || (|dut.group_valid && !(&dut.group_valid)))
                `uvm_fatal("KV","Flash groups did not complete together")
            if (dut.store_event) begin
                if (dut.kv_addr!=={dut.layer,pos_o}) `uvm_fatal("KV","physical append address")
                for (int g=0;g<4;g++) begin
                    int h;
                    h=4*dut.layer+g;
                    if (written[h]+1!=pos_o) `uvm_fatal("KV","append order")
                    written[h]=pos_o; next_read[h]=0;
                    shadow[512*h+pos_o]={dut.value[128*g+:128],dut.key[128*g+:128]};
                    $fdisplay(trace,"S %0d %0d %0d %064h %064h",dut.layer,g,pos_o,
                        dut.query[256*g+:256],shadow[512*h+pos_o]);
                end
            end
            if (dut.prefetch) begin
                int expected;
                expected=dut.scan_event ? dut.scan_pos+1 : 0;
                if (expected>pos_o || dut.kv_addr!==12'(512*dut.layer+expected))
                    `uvm_fatal("KV","physical read address")
            end
            if (dut.scan_event) begin
                for (int g=0;g<4;g++) begin
                    int h;
                    h=4*dut.layer+g;
                    if (written[h]!=pos_o || next_read[h]>pos_o ||
                        dut.scan_pos!==9'(next_read[h]) || $isunknown(dut.history[g]) ||
                        dut.history[g]!==shadow[512*h+next_read[h]])
                        `uvm_fatal("KV","read address, order or data")
                    next_read[h]++; reads++;
                end
            end
            if (dut.attention_event) begin
                for (int g=0;g<4;g++) begin
                    if (next_read[4*dut.layer+g]!=pos_o+1 || $isunknown(dut.attention[g]))
                        `uvm_fatal("KV","incomplete scan or unknown attention")
                    $fdisplay(trace,"F %0d %0d %064h",dut.layer,g,dut.attention[g]);
                end
            end
            if (logit_valid_o && logit_ready_i) begin
                if ($isunknown({logit_id_o,logit_o}) || logit_id_o!=logits)
                    `uvm_fatal("LOGIT","row order or unknown")
                $fdisplay(trace,"L %0d %0d",logit_id_o,$signed(logit_o));
                status.send(SCORE,logit_id_o,$signed(logit_o));
                logits++;
            end
            if (out_valid_o && out_ready_i) begin
                if ($isunknown({pos_o,token_o,answer_o,last_o}) || logits!=512 ||
                    pos_o!=retired || reads!=10*(retired+1)*(retired+2))
                    `uvm_fatal("RETIRE","wrong count or tag")
                $fdisplay(trace,"R %0d %0d %0d %0d %0d %0d",cycle,pos_o,token_o,answer_o,last_o,reads);
                status.send(RESULT,pos_o,token_o,answer_o,last_o);
                retired++; logits=0;
                if (last_o) transactions++;
                if (retired%32==0 || last_o) begin
                    $fflush(trace);
                    $display("PROGRESS requests=%0d positions=%0d cycle=%0d",transactions,retired,cycle);
                end
            end
        end
    end

    task automatic reset_core;
        rst_n=0; cmd_valid_i=0; in_valid_i=0; cfg_valid_i=0;
        repeat(2) @(negedge clk);
        rst_n=1;
        @(negedge clk);
        if (!cmd_ready_o || busy_o || out_valid_o || logit_valid_o || error_o)
            `uvm_fatal("RESET","stale transaction")
    endtask
    task automatic command(input int p,n,stop,eos);
        if (!cmd_ready_o) `uvm_fatal("CMD","busy")
        prompt_len_i=p; answer_len_i=n; stop_eos_i=stop; eos_id_i=eos;
        cmd_valid_i=1;
        @(negedge clk);
        cmd_valid_i=0;
    endtask
    task automatic send_id(input int id);
        while (!in_ready_o) @(negedge clk);
        token_i=id; in_valid_i=1;
        @(negedge clk);
        in_valid_i=0;
    endtask
    task automatic expect_error;
        if (error_o!==1 || busy_o!==0) `uvm_fatal("ERROR","bad request accepted")
        @(negedge clk);
        if (error_o || !cmd_ready_o) `uvm_fatal("ERROR","no recovery")
    endtask
    task automatic boundaries;
        command(0,1,0,0); expect_error();
        command(1,0,0,0); expect_error();
        command(512,2,0,0); expect_error();
        command(1023,1023,0,0); expect_error();
        command(1,1,0,0); send_id(512); expect_error();
        command(1,1,0,0); send_id(65589); expect_error();
        command(1,1,0,0); send_id(1048575); expect_error();
        cfg_space_i=2; cfg_addr_i=32768; cfg_valid_i=1;
        @(negedge clk); cfg_valid_i=0; expect_error();
        cfg_space_i=6; cfg_addr_i=BITS==10 ? 2048 : 0; cfg_valid_i=1;
        @(negedge clk); cfg_valid_i=0; expect_error();
        for (int id=0;id<512;id++) begin
            command(1,1,0,0); send_id(id);
            @(negedge clk); // registered embedding read
            for (int i=0;i<64;i++) begin
                @(negedge clk);
                if (dut.tap!==1 || dut.tap_kind!==0 || dut.tap_index!==9'(i) || $isunknown(dut.tap_data))
                    `uvm_fatal("EMBED","missing lane")
                $fdisplay(trace,"E %0d %0d %0d",id,i,$signed(dut.tap_data));
            end
            reset_core();
        end
        command(1,2,0,0); send_id(511);
        wait(dut.scan_event); @(negedge clk); reset_core();
        force_block=1;
        command(1,2,0,0); send_id(309);
        wait(logit_valid_o); repeat(4) @(negedge clk);
        if (cfg_ready_o || !logit_valid_o) `uvm_fatal("STALL","blocked logit")
        force_block=0; reset_core();
        $fdisplay(trace,"BOUNDARIES");
    endtask
    initial begin
        string root,name;
        int f,n,p,count,stop,eos,stall,id,requests;
        if (!$value$plusargs("ROOT=%s",root) || !$value$plusargs("CASE=%s",name))
            `uvm_fatal("CFG","ROOT and CASE")
        trace=$fopen("events.txt","w");
        f=$fopen({root,"/image.txt"},"r");
        if (!f || !trace) `uvm_fatal("FILE","model or trace")
        reset_core();
        n=0;
        while ($fscanf(f,"%d %d %h",cfg_space_i,cfg_addr_i,cfg_data_i)==3) begin
            cfg_valid_i=1;
            if (!cfg_ready_o) `uvm_fatal("CFG","not ready")
            @(negedge clk);
            if (error_o) `uvm_fatal("CFG","load address")
            n++;
        end
        cfg_valid_i=0; $fclose(f); @(negedge clk);
        // Match the command edge for load-order comparisons. The normal
        // trajectory still starts on the first legal edge.
        if ($test$plusargs("FENCE")) repeat(3) @(negedge clk);
        else repeat (3) if (!cmd_ready_o) @(negedge clk);
        if (!cmd_ready_o || due || accepted.size()) `uvm_fatal("DRAIN","configuration not committed")
        if (n!=56857+(BITS==10 ? 2048 : 0)) `uvm_fatal("CFG",$sformatf("image size %0d",n))
        if (name=="smoke") boundaries();
        f=$fopen({root,"/",name,".txt"},"r");
        if (!f) `uvm_fatal("FILE","requests")
        capture=1;
        while ($fscanf(f,"%d %d %d %d %d",p,count,stop,eos,stall)==5) begin
            stalls=stall;
            command(p,count,stop,eos);
            for (int i=0;i<p;i++) begin
                if ($fscanf(f,"%d",id)!=1) `uvm_fatal("FILE","short prompt")
                send_id(id);
            end
            while (busy_o) @(negedge clk);
            requests++;
            if (transactions!=requests || retired<p || retired>p+count-1)
                `uvm_fatal("COUNT","incomplete request")
        end
        if (!requests) `uvm_fatal("COUNT","empty suite")
        if (name=="smoke") begin
            if (!(&blocked_rows)) `uvm_fatal("STALL","missing long stall on a vocabulary row")
            $display("STORIES_STALL_PASS rows=512 min_cycles=17");
        end
        $fclose(f); $fclose(trace); status.finished=1;
    end
    // Independent counter decode, including the drain and exit edges.
    always @(posedge dut.clk) if (dut.rst_n) begin
        logic [47:0] expected;
        expected=0;
        if (dut.state==dut.ROTATE && dut.idx>=5 && dut.idx<=52)
            expected[dut.idx-5]=1;
        if (dut.rot_we!==expected)
            $fatal(1,"RoPE mask state=%0d idx=%0d expected=%h got=%h",
                   dut.state,dut.idx,expected,dut.rot_we);
    end
endmodule
