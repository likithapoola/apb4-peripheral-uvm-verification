// Environment: spec-derived reference model, cycle scoreboard, functional
// coverage subscriber.
`include "uvm_macros.svh"
package apb_env_pkg;
  import uvm_pkg::*;
  import apb4_regs_pkg::*;
  import apb_agent_pkg::*;

  // ---------------------------------------------------------------------
  // Reference model, written from docs/design_spec.md (not from the RTL).
  // Usage per sampled edge:  predict() with pre-edge state, compare, then
  // advance() to apply the edge's effects.
  // ---------------------------------------------------------------------
  typedef enum {R_CTRL, R_STATUS, R_DATA, R_IRQ_EN, R_IRQ_ST, R_NONE} reg_e;

  class apb_ref_model;
    bit          ctrl_en;   // CTRL[0]
    bit [31:0]   data;      // DATA
    bit          irq_en;    // IRQ_ENABLE[0]
    bit          pending;   // IRQ_STATUS[0]
    int unsigned acc;       // access cycles already spent in this transfer

    function void reset();
      ctrl_en = 0; data = '0; irq_en = 0; pending = 0; acc = 0;
    endfunction

    // Register table (spec §3).
    static function reg_e lookup(bit [11:0] a);
      case (a)
        ADDR_CTRL:       return R_CTRL;
        ADDR_STATUS:     return R_STATUS;
        ADDR_DATA:       return R_DATA;
        ADDR_IRQ_ENABLE: return R_IRQ_EN;
        ADDR_IRQ_STATUS: return R_IRQ_ST;
        default:         return R_NONE;
      endcase
    endfunction

    static function int unsigned wait_cycles(reg_e r);
      case (r)
        R_CTRL, R_IRQ_EN: return 0;
        R_DATA:           return 2;
        default:          return 1;   // STATUS, IRQ_STATUS, unmapped
      endcase
    endfunction

    static function bit rejects(reg_e r, bit write);
      return (r == R_NONE) || (r == R_STATUS && write);
    endfunction

    function bit irq();
      return pending & irq_en;
    endfunction

    function bit [31:0] readback(reg_e r);
      case (r)
        R_CTRL:   return {31'b0, ctrl_en};
        R_STATUS: return {30'b0, irq(), pending};
        R_DATA:   return data;
        R_IRQ_EN: return {31'b0, irq_en};
        R_IRQ_ST: return {31'b0, pending};
        default:  return '0;
      endcase
    endfunction

    // Expected bus outputs for this edge, from pre-edge state.
    function void predict(apb_cycle c, output bit ready, output bit err,
                          output bit [31:0] rdata);
      reg_e r = lookup(c.paddr);
      ready = c.psel && c.penable && (acc == wait_cycles(r));
      err   = ready && rejects(r, c.pwrite);
      rdata = (ready && !c.pwrite && !err) ? readback(r) : '0;
    endfunction

    // Apply the edge. `ready`/`err` are the model's own predictions.
    function void advance(apb_cycle c, bit ready, bit err);
      reg_e r = lookup(c.paddr);
      bit wr_ok = ready && c.pwrite && !err;
      bit capture = c.event_i && ctrl_en;         // CTRL[0] before this edge
      bit next_pending = pending;
      bit [31:0] lanes = {{8{c.pstrb[3]}}, {8{c.pstrb[2]}}, {8{c.pstrb[1]}}, {8{c.pstrb[0]}}};
      if (wr_ok) begin
        case (r)
          R_CTRL:   if (c.pstrb[0]) ctrl_en = c.pwdata[0];
          R_DATA:   data = (data & ~lanes) | (c.pwdata & lanes);
          R_IRQ_EN: if (c.pstrb[0]) irq_en = c.pwdata[0];
          R_IRQ_ST: if (c.pstrb[0] && c.pwdata[0]) next_pending = 0;
          default: ;
        endcase
      end
      if (capture) next_pending = 1;              // applied last: event wins
      pending = next_pending;
      acc = (c.psel && c.penable && !ready) ? acc + 1 : 0;
    endfunction
  endclass

  // Pre-edge model context for one edge, sent to coverage so IRQ/W1C bins
  // can be qualified by state that is not visible on pins.
  class irq_ctx extends uvm_sequence_item;
    reg_e r; bit ready, err, write, event_i, irq_o;
    bit [3:0] strb; bit [31:0] wdata, rdata;
    bit ctrl_en, irq_en, pending;
    `uvm_object_utils(irq_ctx)
    function new(string name = "irq_ctx"); super.new(name); endfunction
  endclass

  // ---------------------------------------------------------------------
  // Scoreboard: compares every sampled edge against the model.
  // ---------------------------------------------------------------------
  class apb_scoreboard extends uvm_subscriber #(apb_cycle);
    `uvm_component_utils(apb_scoreboard)
    uvm_analysis_port #(irq_ctx) ctx_ap;
    apb_ref_model m;
    int unsigned n_checks, n_errors, n_xfers, n_err_xfers, n_reads, n_writes, n_reset_cycles;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      ctx_ap = new("ctx_ap", this);
      m = new(); m.reset();
    endfunction

    function void check(bit ok, string id, string msg);
      n_checks++;
      if (!ok) begin n_errors++; `uvm_error(id, msg) end
    endfunction

    function void write(apb_cycle c);
      bit ready, err; bit [31:0] rdata;
      reg_e r;
      if (!c.rst_n) begin
        n_reset_cycles++;
        check(!c.pready && !c.pslverr && c.prdata == 0 && !c.irq_o, "SB_RESET",
              $sformatf("cycle %0d: outputs active in reset (PREADY=%0b PSLVERR=%0b PRDATA=%08h irq_o=%0b)",
                        c.n, c.pready, c.pslverr, c.prdata, c.irq_o));
        m.reset();
        return;
      end
      r = apb_ref_model::lookup(c.paddr);
      m.predict(c, ready, err, rdata);

      check(c.irq_o == m.irq(), "SB_IRQ",
            $sformatf("cycle %0d: irq_o expected %0b (pending=%0b irq_en=%0b) observed %0b",
                      c.n, m.irq(), m.pending, m.irq_en, c.irq_o));
      check(c.pready == ready, "SB_WAIT",
            $sformatf("cycle %0d: %s %03h access cycle %0d: PREADY expected %0b observed %0b (spec waits=%0d)",
                      c.n, c.pwrite ? "WR" : "RD", c.paddr, m.acc, ready, c.pready,
                      apb_ref_model::wait_cycles(r)));
      check(c.pslverr == err, "SB_ERR",
            $sformatf("cycle %0d: %s %03h PSLVERR expected %0b observed %0b",
                      c.n, c.pwrite ? "WR" : "RD", c.paddr, err, c.pslverr));
      check(c.prdata == rdata, "SB_RDATA",
            $sformatf("cycle %0d: %s %03h PRDATA expected %08h observed %08h",
                      c.n, c.pwrite ? "WR" : "RD", c.paddr, rdata, c.prdata));
      if (ready) begin
        n_xfers++;
        if (err) n_err_xfers++;
        if (c.pwrite) n_writes++; else n_reads++;
      end

      begin
        irq_ctx x = new("ctx");
        x.r = r; x.ready = ready; x.err = err; x.write = c.pwrite;
        x.event_i = c.event_i; x.irq_o = c.irq_o; x.strb = c.pstrb;
        x.wdata = c.pwdata; x.rdata = c.prdata;
        x.ctrl_en = m.ctrl_en; x.irq_en = m.irq_en; x.pending = m.pending;
        ctx_ap.write(x);
      end
      m.advance(c, ready, err);
    endfunction

    function void report_phase(uvm_phase phase);
      `uvm_info("SB_SUMMARY", $sformatf("checks=%0d errors=%0d xfers=%0d (reads=%0d writes=%0d slverr=%0d) reset_cycles=%0d",
                n_checks, n_errors, n_xfers, n_reads, n_writes, n_err_xfers, n_reset_cycles), UVM_NONE)
      if (n_xfers == 0) `uvm_error("SB_EMPTY", "scoreboard saw no completed transfers")
    endfunction
  endclass

  // ---------------------------------------------------------------------
  // Functional coverage (native SystemVerilog covergroups).
  // ---------------------------------------------------------------------
  typedef enum {OUT_OK_READ, OUT_OK_WRITE, OUT_RO_WRITE_REJECTED,
                OUT_UNMAPPED_RD_ERR, OUT_UNMAPPED_WR_ERR,
                OUT_UNALIGNED_RD_ERR, OUT_UNALIGNED_WR_ERR,
                OUT_ALIAS_RD_ERR, OUT_ALIAS_WR_ERR, OUT_OTHER} outcome_e;

  typedef enum {IRQ_EVT_CAPTURE_DISABLED, IRQ_EVT_CAPTURED_MASKED, IRQ_EVT_CAPTURED_UNMASKED,
                IRQ_EVT_WHILE_PENDING, IRQ_UNMASK_PENDING, IRQ_W1C_DATA0, IRQ_W1C_STRB0_OFF,
                IRQ_W1C_CLEAR, IRQ_EVT_W1C_COLLISION, IRQ_EVT_ON_CTRL_ENABLE,
                IRQ_EVT_ON_CTRL_DISABLE, IRQ_PIN_HIGH, IRQ_STATUS_READ_IRQ,
                IRQ_ST_READ_PENDING} irq_case_e;

  `uvm_analysis_imp_decl(_item)
  `uvm_analysis_imp_decl(_ctx)

  class apb_coverage extends uvm_component;
    `uvm_component_utils(apb_coverage)
    uvm_analysis_imp_item #(apb_item, apb_coverage) item_imp;
    uvm_analysis_imp_ctx  #(irq_ctx,  apb_coverage) ctx_imp;

    covergroup cg_xfer with function sample(bit write, addr_class_e cls, int unsigned waits);
      cp_op:  coverpoint write { bins rd = {0}; bins wr = {1}; }
      cp_cls: coverpoint cls;
      x_op_cls: cross cp_op, cp_cls;
      cp_waits: coverpoint waits { bins w0 = {0}; bins w1 = {1}; bins w2 = {2}; }
    endgroup

    covergroup cg_outcome with function sample(outcome_e o);
      cp: coverpoint o { ignore_bins other = {OUT_OTHER}; }
    endgroup

    covergroup cg_strb with function sample(bit [3:0] s);   // successful DATA writes
      cp: coverpoint s { bins mask[] = {[0:15]}; }
    endgroup

    covergroup cg_b2b with function sample(bit [1:0] pair); // {prev_write, write}, zero idle
      cp: coverpoint pair { bins rd_rd = {2'b00}; bins rd_wr = {2'b01};
                            bins wr_rd = {2'b10}; bins wr_wr = {2'b11}; }
    endgroup

    covergroup cg_irq with function sample(irq_case_e k);
      cp: coverpoint k;
    endgroup

    covergroup cg_reset with function sample(bus_phase_e p);
      cp: coverpoint p { bins idle = {PH_IDLE}; bins setup = {PH_SETUP}; bins stalled_access = {PH_ACCESS}; }
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      item_imp = new("item_imp", this);
      ctx_imp  = new("ctx_imp", this);
      cg_xfer = new(); cg_outcome = new(); cg_strb = new();
      cg_b2b = new(); cg_irq = new(); cg_reset = new();
    endfunction

    static function outcome_e outcome(apb_item t);
      case (t.acls)
        ACLS_STATUS:    return t.write ? (t.slverr ? OUT_RO_WRITE_REJECTED : OUT_OTHER)
                                       : (t.slverr ? OUT_OTHER : OUT_OK_READ);
        ACLS_UNMAPPED:  return t.slverr ? (t.write ? OUT_UNMAPPED_WR_ERR  : OUT_UNMAPPED_RD_ERR)  : OUT_OTHER;
        ACLS_UNALIGNED: return t.slverr ? (t.write ? OUT_UNALIGNED_WR_ERR : OUT_UNALIGNED_RD_ERR) : OUT_OTHER;
        ACLS_ALIAS:     return t.slverr ? (t.write ? OUT_ALIAS_WR_ERR     : OUT_ALIAS_RD_ERR)     : OUT_OTHER;
        default:        return t.slverr ? OUT_OTHER : (t.write ? OUT_OK_WRITE : OUT_OK_READ);
      endcase
    endfunction

    function void write_item(apb_item t);
      if (t.kind == MON_RESET) begin cg_reset.sample(t.rst_phase); return; end
      cg_xfer.sample(t.write, t.acls, t.waits);
      cg_outcome.sample(outcome(t));
      if (t.write && t.acls == ACLS_DATA && !t.slverr) cg_strb.sample(t.strb);
      if (t.prev_valid && t.idle_before == 0) cg_b2b.sample({t.prev_write, t.write});
    endfunction

    function void write_ctx(irq_ctx x);
      bit wr_ok   = x.ready && x.write && !x.err;
      bit rd_ok   = x.ready && !x.write && !x.err;
      bit capture = x.event_i && x.ctrl_en;
      bit w1c_hit = wr_ok && x.r == R_IRQ_ST && x.strb[0] && x.wdata[0];
      if (x.event_i && !x.ctrl_en)                 cg_irq.sample(IRQ_EVT_CAPTURE_DISABLED);
      if (capture && !x.irq_en)                    cg_irq.sample(IRQ_EVT_CAPTURED_MASKED);
      if (capture && x.irq_en)                     cg_irq.sample(IRQ_EVT_CAPTURED_UNMASKED);
      if (capture && x.pending)                    cg_irq.sample(IRQ_EVT_WHILE_PENDING);
      if (wr_ok && x.r == R_IRQ_EN && x.strb[0] && x.wdata[0] && !x.irq_en && x.pending)
                                                   cg_irq.sample(IRQ_UNMASK_PENDING);
      if (wr_ok && x.r == R_IRQ_ST && x.strb[0] && !x.wdata[0] && x.pending)
                                                   cg_irq.sample(IRQ_W1C_DATA0);
      if (wr_ok && x.r == R_IRQ_ST && !x.strb[0] && x.wdata[0] && x.pending)
                                                   cg_irq.sample(IRQ_W1C_STRB0_OFF);
      if (w1c_hit && x.pending && !capture)        cg_irq.sample(IRQ_W1C_CLEAR);
      if (w1c_hit && capture)                      cg_irq.sample(IRQ_EVT_W1C_COLLISION);
      if (x.event_i && wr_ok && x.r == R_CTRL && x.strb[0] && x.wdata[0] && !x.ctrl_en)
                                                   cg_irq.sample(IRQ_EVT_ON_CTRL_ENABLE);
      if (x.event_i && wr_ok && x.r == R_CTRL && x.strb[0] && !x.wdata[0] && x.ctrl_en)
                                                   cg_irq.sample(IRQ_EVT_ON_CTRL_DISABLE);
      if (x.irq_o)                                 cg_irq.sample(IRQ_PIN_HIGH);
      if (rd_ok && x.r == R_STATUS && x.rdata[1:0] == 2'b11) cg_irq.sample(IRQ_STATUS_READ_IRQ);
      if (rd_ok && x.r == R_IRQ_ST && x.rdata[0])  cg_irq.sample(IRQ_ST_READ_PENDING);
    endfunction

    function void report_phase(uvm_phase phase);
      `uvm_info("COV_SUMMARY", $sformatf(
        "xfer=%0.1f%% outcome=%0.1f%% strb=%0.1f%% b2b=%0.1f%% irq=%0.1f%% reset=%0.1f%% (this run only; merged report: make coverage)",
        cg_xfer.get_inst_coverage(), cg_outcome.get_inst_coverage(), cg_strb.get_inst_coverage(),
        cg_b2b.get_inst_coverage(), cg_irq.get_inst_coverage(), cg_reset.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  class apb_env extends uvm_env;
    `uvm_component_utils(apb_env)
    apb_agent      agt;
    apb_scoreboard sb;
    apb_coverage   cov;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      agt = apb_agent::type_id::create("agt", this);
      sb  = apb_scoreboard::type_id::create("sb", this);
      cov = apb_coverage::type_id::create("cov", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      agt.mon.cycle_ap.connect(sb.analysis_export);
      agt.mon.item_ap.connect(cov.item_imp);
      sb.ctx_ap.connect(cov.ctx_imp);
    endfunction
  endclass
endpackage
