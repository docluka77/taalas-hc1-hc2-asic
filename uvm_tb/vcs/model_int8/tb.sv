`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;
interface model_if;
    bit finished;
endinterface
class model_test extends uvm_test;
    `uvm_component_utils(model_test)
    function new(string name, uvm_component parent); super.new(name,parent); endfunction
    task run_phase(uvm_phase phase);
        virtual model_if status;
        phase.raise_objection(this);
        if (!uvm_config_db#(virtual model_if)::get(this,"","status",status))
            `uvm_fatal("MODEL","missing model interface")
        wait(status.finished);
        `uvm_info("NEW_UVM_PASS","all quantized model matrix requests completed",UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass
module tb_model_int8;
    localparam int WORDS=40000;
    bit clk, rst_n, valid, first, last;
    always #5 clk=~clk;
    logic [127:0] x,w,weights[WORDS];
    logic attention_in, attention_last, attention_valid;
    logic [15:0] attention_scale;
    logic [255:0] queries, attended;
    logic [127:0] key, value;
    taalas_flash_decode_attention #(.HEAD_DIM(8),.GQA_RATIO(2)) flash(
        .clk(clk),.rst_n(rst_n),.start_seq_i(1'b0),.kv_valid_i(attention_in),
        .kv_last_i(attention_last),.q_heads_i(queries),.k_shared_i(key),
        .v_shared_i(value),.scale_log2e_q8_8_i(attention_scale),
        .log2e_scale_en_i(1'b0),.out_valid_o(attention_valid),.attn_out_o(attended));
    logic result_valid;
    logic signed [31:0] result;
    bit rank_input;
    logic [15:0] row_scale;
    logic rank_valid,rank_row;
    logic [8:0] rank_id;
    logic signed [47:0] rank_score;
    logic signed [31:0] rank_dot;
    taalas_vocab_projection #(.HIDDEN(64),.VOCAB(512)) head(
        .clk(clk),.rst_n(rst_n),.valid_i(rank_input && valid),.activation_i(x),.weight_i(w),
        .scale_i(row_scale),.row_valid_o(rank_row),.dot_o(rank_dot),.valid_o(rank_valid),
        .token_o(rank_id),.score_o(rank_score));
    model_if status();
    taalas_int8_dot dut(.clk(clk),.rst_n(rst_n),.valid_i(valid),.first_i(first),.last_i(last),
        .activations_i(x),.weights_i(w),.valid_o(result_valid),.sum_o(result));
    initial begin
        uvm_config_db#(virtual model_if)::set(null,"*","status",status);
        run_test();
    end
    initial begin
        int request_fd,response_fd,offset,rows,chunks,operations,dots,attentions;
        bit pending_row;
        logic signed [31:0] pending_dot;
        logic [127:0] activation[64];
        string image,request_path,response_path;
        if (!$value$plusargs("ROM=%s",image) || !$value$plusargs("REQUEST=%s",request_path)
            || !$value$plusargs("RESPONSE=%s",response_path))
            `uvm_fatal("MODEL","missing file paths")
        $readmemh(image,weights);
        repeat(3) @(negedge clk);
        rst_n=1;
        request_fd=$fopen(request_path,"r");
        response_fd=$fopen(response_path,"w");
        if (!request_fd || !response_fd) `uvm_fatal("MODEL","could not open streams")
        attention_in=0;
        attention_last=0;
        while ($fscanf(request_fd,"%d %d %d",offset,rows,chunks)==3 && offset!=-1) begin
            if (offset==-2) begin
                if (rows<1 || rows>512 || chunks<1 || chunks>65535 ||
                    $fscanf(request_fd,"%h",queries)!=1)
                    `uvm_fatal("MODEL","invalid attention request")
                attention_scale=16'(chunks);
                for (int i=0;i<rows;i++) begin
                    if ($fscanf(request_fd,"%h %h",key,value)!=2)
                        `uvm_fatal("MODEL","short attention history")
                    attention_in=1;
                    attention_last=(i==rows-1);
                    @(negedge clk);
                end
                attention_in=0;
                repeat (10) @(negedge clk);
                if (attention_valid!==1 || $isunknown(attended))
                    `uvm_fatal("MODEL","invalid attention result")
                $fdisplay(response_fd,"%064h",attended);
                $fflush(response_fd);
                attentions++;
                @(negedge clk);
                continue;
            end
            rank_input = offset<=-3;
            if (rank_input) begin
                offset=-3-offset;
                if (rows!=512 || chunks!=4) `uvm_fatal("MODEL","classifier geometry")
            end
            if (rows<1 || rows>512 || chunks<1 || chunks>64 || offset+rows*chunks>WORDS)
                `uvm_fatal("MODEL","invalid matrix request")
            for (int j=0;j<chunks;j++)
                if ($fscanf(request_fd,"%h",activation[j])!=1) `uvm_fatal("MODEL","short activation")
            for (int row=0;row<rows;row++) begin
                if (rank_input) begin
                    if ($fscanf(request_fd,"%d",row_scale)!=1)
                        `uvm_fatal("MODEL","short classifier scales")
                end
                for (int j=0;j<chunks;j++) begin
                    valid=1;first=(j==0);last=(j==chunks-1);
                    x=activation[j];w=weights[offset+row*chunks+j];
                    @(negedge clk);
                    if (rank_input && (rank_valid!==0 || rank_row!==pending_row || (pending_row && rank_dot!==pending_dot)))
                        `uvm_fatal("MODEL","classifier row mismatch")
                    pending_row=rank_input && last;
                    pending_dot=result;
                    if (result_valid!==last || (last && $isunknown(result)))
                        `uvm_fatal("MODEL","invalid or unknown dot")
                end
                $fdisplay(response_fd,"%0d",result);
            end
            valid=0;
            if (rank_input) begin
                @(negedge clk);
                if (rank_valid!==0 || rank_row!==1 || rank_dot!==pending_dot)
                    `uvm_fatal("MODEL","last classifier row")
                pending_row=0;
                @(negedge clk);
                if (rank_valid!==0 || rank_row!==0) `uvm_fatal("MODEL","early classifier")
                @(negedge clk);
                if (rank_valid!==1 || $isunknown({rank_id,rank_score}))
                    `uvm_fatal("MODEL","invalid classifier")
                $fdisplay(response_fd,"%0d %0d",rank_id,rank_score);
            end
            $fflush(response_fd);
            operations++;dots+=rows;
        end
        $display("MODEL_DOTS matrices=%0d outputs=%0d attention=%0d",operations,dots,attentions);
        $fclose(request_fd);
        $fclose(response_fd);
        status.finished=1;
    end
endmodule
