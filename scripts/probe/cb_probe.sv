// Probe: does a clocking block with 'input #1step' return pre-edge values?
// q increments every posedge; cb.q must lag raw q by one at the same edge.
`timescale 1ns/1ps
interface ifc(input logic clk);
  logic [7:0] q; logic d;
  clocking cb @(posedge clk); default input #1step; input q, d; endclocking
endinterface
package p;
  class mon; virtual ifc vif; int errs, n;
    task run(); logic [7:0] prev; prev = 8'hxx;
      repeat (10) begin @(vif.cb);
        // q increments on every posedge; cb.q must be the PRE-edge value
        if (n > 1 && vif.cb.q !== prev + 1) begin errs++; $display("MISMATCH cb.q=%0d prev=%0d raw=%0d", vif.cb.q, prev, vif.q); end
        prev = vif.cb.q; n++;
      end
      $display("CB_PROBE n=%0d errs=%0d last cb.q=%0d raw q=%0d", n, errs, vif.cb.q, vif.q);
    endtask endclass
endpackage
module top; import p::*;
  logic clk = 0; always #5 clk = ~clk;
  ifc i(clk);
  initial i.q = 0;
  always_ff @(posedge clk) i.q <= i.q + 1;
  initial begin mon m = new; m.vif = i; m.run(); $finish; end
endmodule
