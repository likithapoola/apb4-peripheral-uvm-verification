// Top level: clock, DUT, interface, SVA bind, UVM start. Reset and event_i
// start inactive/low here; tests drive them through the virtual interface.
`include "uvm_macros.svh"
module tb_top;
  import uvm_pkg::*;
  import apb_test_pkg::*;

  logic PCLK = 1'b0;
  always #5ns PCLK = ~PCLK;           // 100 MHz

  apb_if vif (PCLK);
  initial begin vif.PRESETn = 1'b0; vif.event_i = 1'b0; end

  apb4_regs dut (
    .PCLK, .PRESETn(vif.PRESETn),
    .PSEL(vif.PSEL), .PENABLE(vif.PENABLE), .PWRITE(vif.PWRITE), .PADDR(vif.PADDR),
    .PWDATA(vif.PWDATA), .PSTRB(vif.PSTRB), .PPROT(vif.PPROT),
    .PRDATA(vif.PRDATA), .PREADY(vif.PREADY), .PSLVERR(vif.PSLVERR),
    .event_i(vif.event_i), .irq_o(vif.irq_o));

  bind apb4_regs apb4_sva u_sva (.*);

  // +no_sva: run with assertions off, to show the scoreboard catches a defect
  // on its own (used by scripts/mutations.py).
  initial if ($test$plusargs("no_sva")) begin
    $assertoff(0, tb_top.dut.u_sva);
    $display("NOTE: SVA disabled by +no_sva");
  end

`ifdef APB_WAVES
  initial begin
    string f;
    if (!$value$plusargs("wavefile=%s", f)) f = "waves.vcd";
    $dumpfile(f);
    $dumpvars(0, tb_top);
  end
`endif

  initial begin
    uvm_config_db#(virtual apb_if)::set(null, "*", "vif", vif);
    run_test();
  end
endmodule
