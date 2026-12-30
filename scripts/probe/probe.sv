// Toolchain capability probe: UVM seq/driver exchange, constrained randomize,
// SVA pass + deliberate fail (+FAIL_SVA), native covergroup bin.
`include "uvm_macros.svh"
package probe_pkg;
  import uvm_pkg::*;
  class item extends uvm_sequence_item;
    rand bit [7:0] v;
    constraint c { v inside {[8'd10:8'd20]}; }
    `uvm_object_utils(item)
    function new(string name="item"); super.new(name); endfunction
  endclass
  class seq extends uvm_sequence #(item);
    `uvm_object_utils(seq)
    function new(string name="seq"); super.new(name); endfunction
    task body();
      repeat (5) begin
        item it = item::type_id::create("it");
        start_item(it);
        if (!it.randomize()) `uvm_fatal("RAND", "randomize failed")
        finish_item(it);
      end
    endtask
  endclass
  class drv extends uvm_driver #(item);
    `uvm_component_utils(drv)
    int n; covergroup cg with function sample(bit [7:0] v);
      cp: coverpoint v { bins lo = {[10:14]}; bins hi = {[15:20]}; bins never = {99}; }
    endgroup
    function new(string name, uvm_component parent); super.new(name, parent); cg = new(); endfunction
    task run_phase(uvm_phase phase);
      forever begin
        seq_item_port.get_next_item(req);
        if (!(req.v inside {[10:20]})) `uvm_error("CONSTR", $sformatf("bad %0d", req.v))
        cg.sample(req.v); n++;
        `uvm_info("DRV", $sformatf("got v=%0d", req.v), UVM_LOW)
        #10;
        seq_item_port.item_done();
      end
    endtask
    function void report_phase(uvm_phase phase);
      `uvm_info("COV", $sformatf("items=%0d cg=%0.1f%%", n, cg.get_inst_coverage()), UVM_NONE)
      if (n != 5) `uvm_error("CNT", "wrong item count")
    endfunction
  endclass
  class test extends uvm_test;
    `uvm_component_utils(test)
    drv d; uvm_sequencer #(item) sqr;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      d = drv::type_id::create("d", this); sqr = new("sqr", this);
    endfunction
    function void connect_phase(uvm_phase phase); d.seq_item_port.connect(sqr.seq_item_export); endfunction
    task run_phase(uvm_phase phase);
      seq s = seq::type_id::create("s");
      phase.raise_objection(this); s.start(sqr); phase.drop_objection(this);
    endtask
  endclass
endpackage

module probe_top;
  import uvm_pkg::*; import probe_pkg::*;
  logic clk = 0, a = 0, b = 0;
  always #5 clk = ~clk;
  int pass_cnt = 0;
  // a |=> b : pass normally; +FAIL_SVA drops b to force a failure
  property p_ab; @(posedge clk) a |=> b; endproperty
  ap_ab: assert property (p_ab) pass_cnt++; else $error("SVA_FAIL ap_ab");
  initial begin
    bit fail = $test$plusargs("FAIL_SVA");
    repeat (2) @(negedge clk);
    a = 1; @(negedge clk); a = 0; b = !fail; @(negedge clk); b = 0;
  end
  cv_ab: cover property (@(posedge clk) a ##1 b);
  final $display("SVA pass_cnt=%0d", pass_cnt);
  initial run_test("test");
endmodule
