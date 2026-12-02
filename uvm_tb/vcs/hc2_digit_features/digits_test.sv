package hc2_digit_tests;
 import uvm_pkg::*;
 class hc2_digits extends uvm_test;
  `uvm_component_utils(hc2_digits)
  virtual hc2_if v;
  function new(string name,uvm_component parent);super.new(name,parent);endfunction
  task run_phase(uvm_phase phase);
   int fd,id,row,n,exact; logic [31:0] act,exp_bits; string path;
   bit accepted,delivered;
   phase.raise_objection(this);
   if (!uvm_config_db#(virtual hc2_if)::get(this,"","vif",v) || !$value$plusargs("ROWS=%s",path)) `uvm_fatal("CFG","inputs")
   fd=$fopen(path,"r");if (!fd) `uvm_fatal("CFG","file")
   repeat(5) @(negedge v.clk);v.rst_n=1;@(negedge v.clk);
   while($fscanf(fd,"%d %d %h %h",id,row,act,exp_bits)==4)begin
    accepted=0;delivered=0;v.valid=1;v.id=n;v.user_id=0;v.pos=row;
    v.act=act;v.exponent=127;v.word={32'(id),32'(row)};
    for(int tick=0;tick<200 && !delivered;tick++)begin
     @(posedge v.clk);
     if(v.valid && v.ready) accepted=1;
     if(v.outvalid)begin
      if(!accepted || v.outword!=={32'(id),32'(row)} || v.seqno!==8'(n))
       `uvm_fatal("ORDER","out-of-order token")
      $display("HC2_ROW %0d %0d %08x",id,row,v.fp);
      if(v.fp===exp_bits) exact++;
      delivered=1;
     end
     @(negedge v.clk);if(accepted)v.valid=0;
    end
    if(!delivered) `uvm_fatal("TIMEOUT","missing top output")
    n++;
   end
   `uvm_info("NEW_UVM_PASS",$sformatf("rows=%0d exact=%0d good_frames=%0d",n,exact,v.good),UVM_NONE)
   if(n!=720 || exact!=n || v.good!==16'(4*n)) `uvm_error("FEATURES","image feature mismatch")
   $fclose(fd);phase.drop_objection(this);
  endtask
 endclass
endpackage
