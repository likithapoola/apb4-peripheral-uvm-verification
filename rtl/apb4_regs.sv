// APB4 register peripheral: single clock, 32-bit data, 12-bit byte address.
// Spec: docs/design_spec.md. Summary of the timing contract:
//   * A transfer completes on the rising PCLK edge where
//     PRESETn && PSEL && PENABLE && PREADY.
//   * PREADY is held low for a per-register number of access wait cycles.
//   * Register writes, W1C and event capture commit on that edge; a read
//     returns the state that held immediately before the edge.
//   * PRESETn is asynchronous-assert; all bus outputs are gated by PRESETn.
module apb4_regs
  import apb4_regs_pkg::*;
(
  input  logic        PCLK,
  input  logic        PRESETn,
  input  logic        PSEL,
  input  logic        PENABLE,
  input  logic        PWRITE,
  input  logic [11:0] PADDR,
  input  logic [31:0] PWDATA,
  input  logic [3:0]  PSTRB,
  input  logic [2:0]  PPROT,   // accepted, no access policy applied
  output logic [31:0] PRDATA,
  output logic        PREADY,
  output logic        PSLVERR,
  input  logic        event_i, // synchronous to PCLK
  output logic        irq_o
);

  // ---------------- architectural state ----------------
  logic        ctrl_en_q;   // CTRL[0]
  logic [31:0] data_q;      // DATA
  logic        irq_en_q;    // IRQ_ENABLE[0]
  logic        pending_q;   // IRQ_STATUS[0]
  logic [1:0]  wait_cnt_q;  // access cycles already spent with PREADY=0

  // ---------------- address decode (full 12-bit compare) ----------------
  logic sel_ctrl, sel_status, sel_data, sel_irq_en, sel_irq_st, mapped;
  assign sel_ctrl   = (PADDR == ADDR_CTRL);
  assign sel_status = (PADDR == ADDR_STATUS);
  assign sel_data   = (PADDR == ADDR_DATA);
  assign sel_irq_en = (PADDR == ADDR_IRQ_ENABLE);
  assign sel_irq_st = (PADDR == ADDR_IRQ_STATUS);
  assign mapped     = sel_ctrl | sel_status | sel_data | sel_irq_en | sel_irq_st;

  // Error: unmapped/unaligned offset, or any write to read-only STATUS.
  logic err;
  assign err = !mapped || (sel_status && PWRITE);

  // Access wait cycles of the addressed location.
  logic [1:0] waits;
  always_comb begin
    if (sel_ctrl || sel_irq_en) waits = 2'd0;
    else if (sel_data)          waits = 2'd2;
    else                        waits = 2'd1;  // STATUS, IRQ_STATUS, errors
  end

  // ---------------- handshake ----------------
  logic access, done;
  assign access = PRESETn && PSEL && PENABLE;
  assign done   = access && (wait_cnt_q == waits);

  assign PREADY  = done;
  assign PSLVERR = done && err;

  always_ff @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn)                wait_cnt_q <= '0;
    else if (access && !done)    wait_cnt_q <= wait_cnt_q + 2'd1;
    else                         wait_cnt_q <= '0;
  end

  // ---------------- read path ----------------
  logic [31:0] rdata;
  always_comb begin
    rdata = '0;
    if (sel_ctrl)   rdata[0]  = ctrl_en_q;
    if (sel_status) rdata[1:0] = {irq_o, pending_q};
    if (sel_data)   rdata     = data_q;
    if (sel_irq_en) rdata[0]  = irq_en_q;
    if (sel_irq_st) rdata[0]  = pending_q;
  end
  assign PRDATA = (done && !PWRITE && !err) ? rdata : '0;

  // ---------------- write path ----------------
  logic wr_ok;
  assign wr_ok = done && PWRITE && !err;

  logic w1c_clear, capture;
  assign w1c_clear = wr_ok && sel_irq_st && PSTRB[0] && PWDATA[0];
  assign capture   = event_i && ctrl_en_q;   // CTRL[0] as it was before this edge

  always_ff @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      ctrl_en_q <= 1'b0;
      data_q    <= '0;
      irq_en_q  <= 1'b0;
      pending_q <= 1'b0;
    end else begin
      if (wr_ok && sel_ctrl   && PSTRB[0]) ctrl_en_q <= PWDATA[0];
      if (wr_ok && sel_irq_en && PSTRB[0]) irq_en_q  <= PWDATA[0];
      if (wr_ok && sel_data) begin
        for (int b = 0; b < 4; b++)
          if (PSTRB[b]) data_q[8*b +: 8] <= PWDATA[8*b +: 8];
      end
      // A qualifying event wins over a W1C clear on the same edge.
      if (capture)        pending_q <= 1'b1;
      else if (w1c_clear) pending_q <= 1'b0;
    end
  end

  assign irq_o = pending_q && irq_en_q;

  // PPROT is part of the APB4 interface but this peripheral applies no
  // protection policy.
  logic unused_pprot;
  assign unused_pprot = ^PPROT;

endmodule
