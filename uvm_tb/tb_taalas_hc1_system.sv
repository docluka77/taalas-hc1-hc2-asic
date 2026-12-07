`timescale 1ns/1ps
`include "uvm_macros.svh"
interface hc1_if(input logic clk);
 bit rst_n, awv, wv, arv, brdy, rrdy;
 bit [15:0] aw, ar; bit [31:0] wd; bit [3:0] st;
 logic awr,wr,arr,bv,rv,pulse; logic [1:0] br,rr;
 logic [31:0] rd, id, tokens, roms; logic [19:0] sampled, issued; int issued_count;
endinterface
package hc1_pkg;
 import uvm_pkg::*;
 class hc1_test extends uvm_test;
  `uvm_component_utils(hc1_test)
  virtual hc1_if v; int checks;
  function new(string name,uvm_component parent); super.new(name,parent); endfunction
  task aw(input bit [7:0] a);
   v.aw=a; v.awv=1; @(posedge v.clk);
   if(v.awr!==1) `uvm_fatal("AXI_AW","not accepted")
   @(negedge v.clk); v.awv=0; v.aw='1;
  endtask
  task w(input logic [31:0] d,input bit [3:0] s);
   v.wd=d; v.st=s; v.wv=1; @(posedge v.clk);
   if(v.wr!==1) `uvm_fatal("AXI_W","not accepted")
   @(negedge v.clk); v.wv=0; v.st=~s; v.wd=~d;
  endtask
  task write_csr(int a,logic [31:0] d,bit [3:0] s,int order);
   case(order)
    0: fork aw(a); w(d,s); join
    1: begin aw(a); @(negedge v.clk); w(d,s); end
    2: begin w(d,s); @(negedge v.clk); aw(a); end
   endcase
   repeat(2) begin
    if({v.bv,v.br}!==3'b100) `uvm_fatal("AXI_B","write response lost")
    @(negedge v.clk);
   end
   v.brdy=1; @(negedge v.clk); v.brdy=0;
  endtask
  task read_csr(int a,output logic [31:0] d);
   v.ar=a;v.arv=1; @(posedge v.clk);
   if(v.arr!==1) `uvm_fatal("AXI_AR","not accepted")
   @(negedge v.clk);v.arv=0;d=v.rd;
   repeat(2) begin
    if({v.rv,v.rr}!==3'b100 || v.rd!==d) `uvm_fatal("AXI_R","unstable response")
    @(negedge v.clk);
   end
   v.rrdy=1; @(negedge v.clk); v.rrdy=0;
  endtask
  task expect_csr(int a,logic [31:0] expected);
   logic [31:0] got; read_csr(a,got); checks++;
   if(got!==expected) `uvm_fatal("CSR_DATA",$sformatf("addr=%h expected=%h got=%h",a,expected,got))
  endtask
  task run_phase(uvm_phase phase);
   string mode; logic [31:0] model,d,got; bit [3:0] s; int addr; logic [19:0] sampled;
   phase.raise_objection(this);
   if(!uvm_config_db#(virtual hc1_if)::get(this,"","vif",v) || !$value$plusargs("MODE=%s",mode)) `uvm_fatal("CFG","vif/mode")
   repeat(4) @(negedge v.clk);v.rst_n=1; @(negedge v.clk);
   expect_csr(0,32'h54410100); if(v.id!==32'h54410100) `uvm_fatal("CHIP_ID","pin")
   if(mode=="csr" || mode=="smoke") begin
    for(int regidx=0;regidx<5;regidx++) begin
     case(regidx) 0:addr='h0c; 1:addr='h10; 2:addr='h14; 3:addr='h18; 4:addr='h40; endcase
     write_csr(addr,0,15,0); model=0;
     for(int i=0;i<(mode=="smoke"?1:64);i++) begin
      d=i<32 ? 32'd1<<(i%32) : ~(32'd1<<(i%32));
      write_csr(addr,d,15,i%3); expect_csr(addr,d); model=d;
     end
     if(mode=="csr") for(int order=0;order<3;order++) for(int mask=0;mask<16;mask++) begin
      d=$urandom; s=mask;write_csr(addr,d,s,order);
      for(int lane=0;lane<4;lane++) if(s[lane]) model[lane*8+:8]=d[lane*8+:8];
      expect_csr(addr,model);
     end
    end
   end else if(mode=="effects") begin
    write_csr('h1c,32'h0076,4'h3,2);expect_csr('h1c,32'h76);
    write_csr('h1c,32'h8000aaaa,4'h0,1);expect_csr('h1c,32'h76);
    read_csr('h08,got);if(got[5:4]!==0) `uvm_fatal("DMA_STROBE","masked command ran")
    write_csr('h1c,32'h00000002,4'h3,0);write_csr('h1c,32'h80000000,4'h8,2);
    repeat(8) @(negedge v.clk);expect_csr('h1c,2);read_csr('h08,got);
    if(got[5:4]!==2'b10) `uvm_fatal("DMA_STROBE","enabled trigger did not complete")
    write_csr('h20,32'hffffffff,4'h8,0);repeat(8) @(negedge v.clk);
    if(v.issued_count!=0) `uvm_fatal("TOKEN_STROBE","empty token write enqueued")
    write_csr('h20,32'hfedcba98,4'b0101,2);repeat(8) @(negedge v.clk);
    if(v.issued_count!=1 || v.issued!==20'hc0098) `uvm_fatal("TOKEN_WDATA",$sformatf("issued=%h count=%d",v.issued,v.issued_count))
   end else if(mode=="token") begin
    for(int i=0;i<3;i++) begin
     write_csr('h20,20'h51+i,15, i);
     for(int n=0;n<8000 && v.pulse!==1;n++) @(negedge v.clk);
     if(v.pulse!==1 || $isunknown(v.sampled)) `uvm_fatal("TOKEN_TIMEOUT",$sformatf("token=%d count=%d roms=%d sampled=%h",i,v.tokens,v.roms,v.sampled))
     sampled=v.sampled; @(negedge v.clk);expect_csr('h24,{12'd0,sampled});expect_csr('h30,i+1);expect_csr('h24,0);
    end
    if($isunknown(v.roms) || v.roms==0) `uvm_fatal("ROM","no ROM activity")
   end else `uvm_fatal("CFG",mode)
   `uvm_info("NEW_UVM_PASS",$sformatf("mode=%s reads_checked=%0d sampled_tokens=%0d rom_reads=%0d",mode,checks,v.tokens,v.roms),UVM_NONE)
   phase.drop_objection(this);
  endtask
 endclass
endpackage
module tb_hc1_system;
 import uvm_pkg::*; import hc1_pkg::*;bit clk;always #5 clk=~clk;hc1_if v(clk);
 taalas_hc1_chip_top #(.LEGACY_EMBED8(1)) dut(.clk(clk),.rst_n(v.rst_n),.s_axi_awaddr(v.aw),.s_axi_awvalid(v.awv),.s_axi_awready(v.awr),
 .s_axi_wdata(v.wd),.s_axi_wstrb(v.st),.s_axi_wvalid(v.wv),.s_axi_wready(v.wr),
 .s_axi_bresp(v.br),.s_axi_bvalid(v.bv),.s_axi_bready(v.brdy),.s_axi_araddr(v.ar),.s_axi_arvalid(v.arv),.s_axi_arready(v.arr),
 .s_axi_rdata(v.rd),.s_axi_rresp(v.rr),.s_axi_rvalid(v.rv),.s_axi_rready(v.rrdy),
 .c2c_ext_en_i(1'b0),.c2c_tx_ready_i(1'b1),.c2c_rx_valid_i(1'b0),.c2c_rx_flit_i('0),
 .chip_id_o(v.id),.last_sampled_token_o(v.sampled),.token_sampled_pulse_o(v.pulse),.perf_token_cnt_o(v.tokens),.perf_rom_reads_o(v.roms));
 always @(posedge clk) if (!v.rst_n) begin v.issued_count<=0; v.issued<='0; end
 else if (dut.tok_in_valid && dut.tok_in_ready) begin v.issued<=dut.tok_in_id; v.issued_count<=v.issued_count+1; end
 initial begin uvm_config_db#(virtual hc1_if)::set(null,"*","vif",v); run_test(); end
endmodule
