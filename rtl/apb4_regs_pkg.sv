// Register-map constants shared by the RTL and the testbench.
// Only constants live here: decode, byte-merge, next-state and IRQ logic are
// implemented separately in the DUT (rtl/apb4_regs.sv) and the reference
// model (tb/apb_env_pkg.sv).
package apb4_regs_pkg;
  localparam logic [11:0] ADDR_CTRL       = 12'h000;
  localparam logic [11:0] ADDR_STATUS     = 12'h004;
  localparam logic [11:0] ADDR_DATA       = 12'h008;
  localparam logic [11:0] ADDR_IRQ_ENABLE = 12'h00C;
  localparam logic [11:0] ADDR_IRQ_STATUS = 12'h010;
endpackage
