// APB4 + event/IRQ pins seen by the testbench.
//
// Race-free timing scheme (period T, see docs/verification_plan.md §2):
//   posedge         DUT state updates. All TB sampling goes through `cb`
//                   (input #1step = values just before the edge).
//   negedge (T/2)   APB driver changes requester pins.
//   negedge + 1ns   Event/reset helpers act, after bus pins and DUT
//                   combinational outputs have settled.
// Probe result (simulator 5.054): raw reads at posedge return post-NBA
// values, cb reads return pre-edge values (scripts/probe/README.md).
interface apb_if (input logic PCLK);
  logic        PRESETn;
  logic        PSEL, PENABLE, PWRITE;
  logic [11:0] PADDR;
  logic [31:0] PWDATA;
  logic [3:0]  PSTRB;
  logic [2:0]  PPROT;
  logic [31:0] PRDATA;
  logic        PREADY, PSLVERR;
  logic        event_i, irq_o;

  clocking cb @(posedge PCLK);
    default input #1step;
    input PRESETn, PSEL, PENABLE, PWRITE, PADDR, PWDATA, PSTRB, PPROT,
          PRDATA, PREADY, PSLVERR, event_i, irq_o;
  endclocking
endinterface
