// SVA for the APB4 peripheral. Bound into apb4_regs (see tb_top.sv), so
// port names match the DUT and selected internal state is visible.
//
// Ownership:
//   REQ_*  requester-side rules; they check the testbench driver.
//   PER_*  peripheral-side rules; they check the DUT.
// All properties sample at posedge PCLK (preponed values), so a sequential
// effect of edge N is seen at edge N+1 via |=> and $past.
// Each assertion has a cover of its antecedent (COV_*) so coverage.dat shows
// it was exercised non-vacuously.
module apb4_sva
  import apb4_regs_pkg::*;
(
  input logic        PCLK, PRESETn,
  input logic        PSEL, PENABLE, PWRITE,
  input logic [11:0] PADDR,
  input logic [31:0] PWDATA,
  input logic [3:0]  PSTRB,
  input logic [2:0]  PPROT,
  input logic [31:0] PRDATA,
  input logic        PREADY, PSLVERR,
  input logic        event_i, irq_o,
  // DUT internals (bound by name)
  input logic        ctrl_en_q, pending_q,
  input logic [31:0] data_q
);
  logic setup, access, done;
  assign setup  = PSEL && !PENABLE;
  assign access = PSEL && PENABLE;
  assign done   = access && PREADY;

  default clocking @(posedge PCLK); endclocking
  default disable iff (!PRESETn);

  // ---------------- requester side ----------------
  // Setup is always followed by access.
  REQ_SETUP_TO_ACCESS: assert property (setup |=> access)
    else $error("SVA REQ_SETUP_TO_ACCESS: setup not followed by access");
  // Request signals are stable from setup through completion.
  REQ_STABLE: assert property (PSEL && !done |=>
      PSEL && PENABLE && $stable(PADDR) && $stable(PWRITE) && $stable(PPROT) &&
      $stable(PSTRB) && (!PWRITE || $stable(PWDATA)))
    else $error("SVA REQ_STABLE: request changed or dropped before completion");
  REQ_PENABLE_NEEDS_PSEL: assert property (PENABLE |-> PSEL)
    else $error("SVA REQ_PENABLE_NEEDS_PSEL");
  // After completion PENABLE drops (next cycle is idle or a new setup).
  REQ_PENABLE_DROPS: assert property (done |=> !PENABLE)
    else $error("SVA REQ_PENABLE_DROPS");
  REQ_READ_ZERO_STRB: assert property (PSEL && !PWRITE |-> PSTRB == 4'b0)
    else $error("SVA REQ_READ_ZERO_STRB");

  // ---------------- peripheral side ----------------
  PER_READY_ONLY_IN_ACCESS: assert property (PREADY |-> access)
    else $error("SVA PER_READY_ONLY_IN_ACCESS");
  PER_ERR_ONLY_ON_DONE: assert property (PSLVERR |-> done)
    else $error("SVA PER_ERR_ONLY_ON_DONE: PSLVERR outside a completing transfer");
  PER_RDATA_ZERO: assert property (!(done && !PWRITE) |-> PRDATA == '0)
    else $error("SVA PER_RDATA_ZERO: PRDATA=%h outside a completing read", PRDATA);
  // No access stalls longer than the longest legal wait (2 cycles).
  PER_NO_HANG: assert property ((access && !PREADY) [*3] |-> 1'b0)
    else $error("SVA PER_NO_HANG: access stalled more than 2 cycles");
  // DATA changes only at a successful write to DATA.
  PER_DATA_ONLY_ON_WRITE: assert property (##1 $changed(data_q) |->
      $past(done && PWRITE && !PSLVERR && PADDR == ADDR_DATA))
    else $error("SVA PER_DATA_ONLY_ON_WRITE: DATA changed without a successful write");
  // Byte lanes with PSTRB[n]=0 keep their value across a DATA write.
  for (genvar b = 0; b < 4; b++) begin : g_lane
    PER_DATA_LANE_KEEP: assert property (
        done && PWRITE && PADDR == ADDR_DATA && !PSTRB[b] |=>
        data_q[8*b +: 8] == $past(data_q[8*b +: 8]))
      else $error("SVA PER_DATA_LANE_KEEP lane %0d: masked byte changed %h -> %h",
                  b, $past(data_q[8*b +: 8]), data_q[8*b +: 8]);
  end
  // A qualifying event wins over a same-edge W1C clear.
  PER_EVENT_WINS: assert property (
      event_i && ctrl_en_q && done && PWRITE && PADDR == ADDR_IRQ_STATUS &&
      PSTRB[0] && PWDATA[0] |=> pending_q)
    else $error("SVA PER_EVENT_WINS: W1C cleared a same-edge captured event");

  // Reset gating (not disabled by reset).
  PER_RESET_QUIET: assert property (disable iff (1'b0)
      !PRESETn |-> !PREADY && !PSLVERR && PRDATA == '0 && !irq_o)
    else $error("SVA PER_RESET_QUIET: bus/IRQ outputs active during reset");

  // ---------------- antecedent covers ----------------
  COV_SETUP:        cover property (setup);
  COV_STALL:        cover property (access && !PREADY);
  COV_DONE_ERR:     cover property (done && PSLVERR);
  COV_DONE_READ:    cover property (done && !PWRITE);
  COV_B2B:          cover property (done ##1 setup);
  COV_DATA_WRITE:   cover property (done && PWRITE && PADDR == ADDR_DATA && PSTRB != 4'hF);
  COV_DATA_CHANGE:  cover property (##1 $changed(data_q));
  COV_EVENT_W1C:    cover property (event_i && ctrl_en_q && done && PWRITE &&
                                    PADDR == ADDR_IRQ_STATUS && PSTRB[0] && PWDATA[0]);
  COV_IN_RESET:     cover property (disable iff (1'b0) !PRESETn);
endmodule
