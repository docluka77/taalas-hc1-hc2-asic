`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;

interface projection_status;
    bit finished;
endinterface

class projection_test extends uvm_test;
    `uvm_component_utils(projection_test)
    function new(string name, uvm_component parent);
        super.new(name,parent);
    endfunction
    task run_phase(uvm_phase phase);
        virtual projection_status status;
        phase.raise_objection(this);
        if (!uvm_config_db#(virtual projection_status)::get(this,"","status",status))
            `uvm_fatal("CONFIG","missing status interface")
        wait(status.finished);
        `uvm_info("NEW_UVM_PASS","all projection rows checked",UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass

module tb_projection;
    bit clk, rst_n, valid, first, last;
    logic [127:0] activation, weight;
    logic signed [31:0] result;
    logic done;
    projection_status status();
    always #5 clk = ~clk;
    taalas_int8_dot dut(.clk(clk),.rst_n(rst_n),.valid_i(valid),
        .first_i(first),.last_i(last),.activations_i(activation),
        .weights_i(weight),.valid_o(done),.sum_o(result));

    function automatic bit [31:0] mix(input bit [31:0] index);
        bit [31:0] word;
        word = index * 32'h9e3779b9;
        word = (word ^ (word >> 16)) * 32'h85ebca6b;
        return word ^ (word >> 13);
    endfunction

    logic [15:0] scale;
    bit classify;
    logic class_valid, class_row;
    logic [16:0] class_id;
    logic signed [47:0] class_score;
    logic signed [31:0] class_dot;
    taalas_vocab_projection classifier(.clk(clk),.rst_n(rst_n),.valid_i(valid && classify),
        .activation_i(activation),.weight_i(weight),.scale_i(scale),.row_valid_o(class_row),
        .dot_o(class_dot),.valid_o(class_valid),.token_o(class_id),.score_o(class_score));
    bit rank_first, rank_last;
    logic [15:0] rank_scale;
    logic ranked;
    logic [16:0] winner;
    logic signed [47:0] score;
    taalas_scaled_argmax ranker(.clk(clk),.rst_n(rst_n),.valid_i(done),
        .first_i(rank_first),.last_i(rank_last),.dot_i(result),.scale_i(rank_scale),
        .valid_o(ranked),.token_o(winner),.score_o(score));

    initial begin
        uvm_config_db#(virtual projection_status)::set(null,"*","status",status);
        run_test();
    end
    initial begin
        string path, name;
        int fd, rows, width, expected, cycles;
        bit pending_row;
        int pending_dot;
        int want_id;
        longint signed want_score;
        logic [127:0] vector_words[896];
        if (!$value$plusargs("ROWS=%s",path)) `uvm_fatal("CONFIG","missing rows")
        fd = $fopen(path,"r");
        if (!fd) `uvm_fatal("FILE","open rows")
        repeat(3) @(negedge clk);
        rst_n = 1;
        for (int matrix=0; matrix<8; matrix++) begin
            if ($fscanf(fd,"%s %d %d",name,rows,width)!=3 ||
                rows<=0 || width<=0 || width>14336 || width%16!=0)
                `uvm_fatal("FILE","invalid matrix")
            for (int i=0; i<width/4; i++)
                vector_words[i/4][32*(i%4)+:32] = mix(matrix*4096+i);
            classify = matrix==7;
            cycles = 0;
            for (int row=0; row<rows; row++) begin
                if ($fscanf(fd,"%d",expected)!=1) `uvm_fatal("FILE","missing score")
                for (int beat=0; beat<width/16; beat++) begin
                    valid = 1;
                    first = beat==0;
                    last = beat==width/16-1;
                    activation = vector_words[beat];
                    for (int i=0; i<4; i++)
                        weight[32*i+:32] = mix((matrix+1)*32'h10000000+row*(width/4)+beat*4+i);
                    scale = 16'(row*251+17);
                    @(negedge clk);
                    cycles++;
                    if (ranked!==0) `uvm_fatal("RANK","early result")
                    // The reference dot is registered. Hold its metadata
                    // through the next edge even as the next row starts.
                    rank_scale = scale;
                    rank_first = row==0;
                    rank_last = row==rows-1;
                    if (class_valid!==0 || class_row!==pending_row ||
                        (pending_row && class_dot!==pending_dot))
                        `uvm_fatal("CLASS","row protocol or score")
                    pending_row = classify && last;
                    pending_dot = expected;
                    if (done!==last || (last && result!==expected))
                        `uvm_fatal("DOT",$sformatf("%s row=%0d beat=%0d got=%0d expected=%0d",name,row,beat,result,expected))
                end
            end
            valid = 0;
            @(negedge clk);
            if (class_row!==pending_row || (pending_row && class_dot!==pending_dot))
                `uvm_fatal("CLASS","last row mismatch")
            pending_row = 0;
            if (ranked!==0 || class_valid!==0) `uvm_fatal("RANK","early final result")
            @(negedge clk);
            if ($fscanf(fd,"%d %d",want_id,want_score)!=2 ||
                ranked!==1 || winner!==17'(want_id) || score!==48'(want_score))
                `uvm_fatal("RANK",$sformatf("got %0d %0d expected %0d %0d",winner,score,want_id,want_score))
            if (class_valid!==0 || class_row!==0) `uvm_fatal("CLASS","early or duplicate output")
            if (classify) @(negedge clk);
            if (class_valid!==classify || (classify && (class_id!==17'(want_id) || class_score!==48'(want_score))))
                `uvm_fatal("CLASS","classifier mismatch")
            $display("PROJECTION name=%s rows=%0d width=%0d cycles=%0d drain=%0d id=%0d score=%0d",name,rows,width,cycles,(classify ? 3 : 2),winner,score);
        end
        if ($fscanf(fd,"%s",name)==1) `uvm_fatal("FILE","extra rows")
        $fclose(fd);
        valid = 0;
        status.finished = 1;
    end
endmodule
