`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;

interface four_status;
    bit finished;
endinterface

class four_test extends uvm_test;
    `uvm_component_utils(four_test)
    function new(string name, uvm_component parent);
        super.new(name,parent);
    endfunction
    task run_phase(uvm_phase phase);
        virtual four_status status;
        phase.raise_objection(this);
        if (!uvm_config_db#(virtual four_status)::get(this,"","status",status))
            `uvm_fatal("CONFIG","missing status interface")
        wait(status.finished);
        `uvm_info("NEW_UVM_PASS","all four rows checked",UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass

module tb_four;
    bit clk,rst_n,valid;
    logic [127:0] activation,dots;
    logic [511:0] weight;
    logic [63:0] scale;
    logic row_valid,done;
    logic [16:0] winner;
    logic signed [47:0] score;
    four_status status();
    always #5 clk=~clk;
    taalas_vocab_projection4 dut(.clk(clk),.rst_n(rst_n),.valid_i(valid),
        .activation_i(activation),.weight_i(weight),.scale_i(scale),
        .row_valid_o(row_valid),.dots_o(dots),.valid_o(done),.token_o(winner),.score_o(score));

    // One signed byte per shard. The first frame ties at a negative score.
    // The next frame selects the last bank. Both arrive without a gap.
    bit tiny_valid;
    logic [511:0] tiny_weights;
    logic tiny_done;
    logic [1:0] tiny_id;
    logic signed [47:0] tiny_score;
    taalas_vocab_projection4 #(.HIDDEN(1),.ROWS(1)) tiny(
        .clk(clk),.rst_n(rst_n),.valid_i(tiny_valid),.activation_i(128'd1),
        .weight_i(tiny_weights),.scale_i({4{16'd1}}),.row_valid_o(),.dots_o(),
        .valid_o(tiny_done),.token_o(tiny_id),.score_o(tiny_score));
    function automatic bit [31:0] mix(input bit [31:0] index);
        bit [31:0] word;
        word = index * 32'h9e3779b9;
        word = (word ^ (word >> 16)) * 32'h85ebca6b;
        return word ^ (word >> 13);
    endfunction

    initial begin
        uvm_config_db#(virtual four_status)::set(null,"*","status",status);
        run_test();
    end
    initial begin
        int fd,rows,width,want_id,cycles,pending;
        int reference[128256];
        longint signed want_score;
        logic [127:0] vector_words[256];
        string path,name;
        if (!$value$plusargs("ROWS=%s",path)) `uvm_fatal("CFG","ROWS")
        fd=$fopen(path,"r");
        if (!fd || $fscanf(fd,"%s %d %d",name,rows,width)!=3 ||
            name!="classifier" || rows!=128256 || width!=4096) `uvm_fatal("FILE","shape")
        for (int i=0;i<128256;i++)
            if ($fscanf(fd,"%d",reference[i])!=1) `uvm_fatal("FILE","row")
        if ($fscanf(fd,"%d %d",want_id,want_score)!=2) `uvm_fatal("FILE","winner")
        $fclose(fd);
        for (int i=0;i<1024;i++)
            vector_words[i/4][32*(i%4)+:32]=mix(7*4096+i);
        repeat(3) @(negedge clk);
        rst_n=1;
        tiny_valid=1;
        tiny_weights={4{128'hff}};
        @(negedge clk);
        tiny_weights[384+:8]=8'd2;
        @(negedge clk);
        tiny_valid=0;
        repeat(4) @(negedge clk);
        if (tiny_done!==1 || tiny_id!==0 || tiny_score!==-48'sd1) `uvm_fatal("TIE","negative tie")
        @(negedge clk);
        if (tiny_done!==1 || tiny_id!==3 || tiny_score!==48'sd2) `uvm_fatal("TIE","last bank")
        pending=-1;
        for (int row=0;row<32064;row++) begin
            for (int j=0;j<256;j++) begin
                valid=1;
                activation=vector_words[j];
                for (int bank=0;bank<4;bank++) begin
                    int id;
                    id=bank*32064+row;
                    scale[16*bank+:16]=16'(id*251+17);
                    for (int i=0;i<4;i++)
                        weight[128*bank+32*i+:32]=mix(32'h80000000+id*1024+j*4+i);
                end
                @(negedge clk);
                cycles++;
                if (done!==0 || row_valid!==(pending>=0)) `uvm_fatal("VALID","unexpected timing")
                if (pending>=0) for (int bank=0;bank<4;bank++)
                    if (dots[bank*32+:32]!==reference[bank*32064+pending]) `uvm_fatal("DOT","row")
                pending=(j==255) ? row : -1;
            end
        end
        valid=0;
        for (int i=1;i<=5;i++) begin
            @(negedge clk);
            if (row_valid!==(i==1) || done!==(i==5)) `uvm_fatal("DRAIN","timing")
            if (i==1) for (int bank=0;bank<4;bank++)
                if (dots[bank*32+:32]!==reference[bank*32064+32063]) `uvm_fatal("DOT","last")
        end
        if (winner!==17'(want_id) || score!==48'(want_score)) `uvm_fatal("RANK","winner")
        $display("FOUR rows=128256 width=4096 cycles=%0d drain=5 id=%0d score=%0d",cycles,winner,score);
        status.finished=1;
    end
endmodule
