`include "uvm_macros.svh"
import uvm_pkg::*;
interface rank_status;
    bit finished;
endinterface
class rank_test extends uvm_test;
    `uvm_component_utils(rank_test)
    function new(string name, uvm_component parent);
        super.new(name,parent);
    endfunction
    task run_phase(uvm_phase phase);
        virtual rank_status status;
        phase.raise_objection(this);
        if (!uvm_config_db#(virtual rank_status)::get(this,"","status",status))
            `uvm_fatal("CFG","status")
        wait(status.finished);
        `uvm_info("NEW_UVM_PASS","streamed argmax",UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass
module tb_rank;
    bit clk,rst_n,valid_i,first_i,last_i;
    logic signed [31:0] dot_i;
    logic [15:0] scale_i;
    logic valid_o;
    logic [16:0] token_o;
    logic signed [47:0] score_o;
    rank_status status();
    taalas_scaled_argmax dut(.*);
    always #5 clk=~clk;
    initial begin
        uvm_config_db#(virtual rank_status)::set(null,"*","status",status);
        run_test();
    end
    initial begin
        int fd,n,cycles,frames,expected_valid,expected_id;
        longint signed expected_score;
        string path;
        if (!$value$plusargs("DATA=%s",path)) `uvm_fatal("CFG","DATA")
        fd=$fopen(path,"r");
        if (!fd) `uvm_fatal("FILE","open")
        forever begin
            n=$fscanf(fd,"%d %d %d %d %d %d %d %d %d",rst_n,valid_i,first_i,last_i,
                      dot_i,scale_i,expected_valid,expected_id,expected_score);
            if (n==-1) break;
            if (n!=9) `uvm_fatal("FILE","short line")
            @(negedge clk);
            cycles++;
            if (valid_o!==expected_valid[0] || (expected_valid &&
                (token_o!==expected_id[16:0] || score_o!==expected_score[47:0])))
                `uvm_fatal("RANK",$sformatf("cycle %0d",cycles))
            frames+=expected_valid;
        end
        $fclose(fd);
        if (frames!=262) `uvm_fatal("COUNT",$sformatf("%0d frames",frames))
        $display("RANK cycles=%0d frames=%0d",cycles,frames);
        status.finished=1;
    end
endmodule
