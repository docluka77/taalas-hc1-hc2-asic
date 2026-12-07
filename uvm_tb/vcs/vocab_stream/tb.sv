`include "uvm_macros.svh"
import uvm_pkg::*;
interface vocab_status;
    bit finished;
endinterface
class vocab_test extends uvm_test;
    `uvm_component_utils(vocab_test)
    function new(string name, uvm_component parent);
        super.new(name,parent);
    endfunction
    task run_phase(uvm_phase phase);
        virtual vocab_status status;
        phase.raise_objection(this);
        if (!uvm_config_db#(virtual vocab_status)::get(this,"","status",status))
            `uvm_fatal("CFG","status")
        wait(status.finished);
        `uvm_info("NEW_UVM_PASS","streamed classifier",UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass
module tb_vocab;
    bit clk,rst_n,valid_i;
    logic [127:0] activation_i,weight_i;
    logic [15:0] scale_i;
    logic row_valid_o,valid_o;
    logic signed [31:0] dot_o;
    logic [1:0] token_o;
    logic signed [47:0] score_o;
    vocab_status status();
    taalas_vocab_projection #(.HIDDEN(23),.VOCAB(3)) dut(.*);
    always #5 clk=~clk;
    initial begin
        uvm_config_db#(virtual vocab_status)::set(null,"*","status",status);
        run_test();
    end
    initial begin
        int fd,n,cycles,frames,expected_valid,expected_id,row_valid,dot;
        longint signed expected_score;
        string path;
        if (!$value$plusargs("DATA=%s",path)) `uvm_fatal("CFG","DATA")
        fd=$fopen(path,"r");
        if (!fd) `uvm_fatal("FILE","open")
        forever begin
            n=$fscanf(fd,"%d %d %h %h %d %d %d %d %d %d",rst_n,valid_i,activation_i,weight_i,
                      scale_i,row_valid,dot,expected_valid,expected_id,expected_score);
            if (n==-1) break;
            if (n!=10) `uvm_fatal("FILE","short line")
            @(negedge clk);
            cycles++;
            if (row_valid_o!==row_valid[0] || (row_valid && dot_o!==dot) ||
                valid_o!==expected_valid[0] || (expected_valid &&
                (token_o!==expected_id[1:0] || score_o!==expected_score[47:0])))
                `uvm_fatal("VOCAB",$sformatf("cycle %0d",cycles))
            frames+=expected_valid;
        end
        $fclose(fd);
        if (frames!=128) `uvm_fatal("COUNT",$sformatf("%0d frames",frames))
        $display("VOCAB cycles=%0d frames=%0d",cycles,frames);
        status.finished=1;
    end
endmodule
