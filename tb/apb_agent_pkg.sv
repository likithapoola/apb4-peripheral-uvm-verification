// APB4 requester agent: transaction, sequencer, driver, passive monitor.
`include "uvm_macros.svh"
package apb_agent_pkg;
  import uvm_pkg::*;
  import apb4_regs_pkg::*;

  // Address classes used for stimulus constraints and coverage.
  //   ALIAS: aligned, unmapped, but its low 5 bits equal a mapped offset
  //          (would alias if the decoder ignored high address bits).
  typedef enum {ACLS_CTRL, ACLS_STATUS, ACLS_DATA, ACLS_IRQ_EN, ACLS_IRQ_ST,
                ACLS_UNMAPPED, ACLS_UNALIGNED, ACLS_ALIAS} addr_class_e;
  typedef enum {MON_XFER, MON_RESET} mon_kind_e;
  typedef enum {PH_IDLE, PH_SETUP, PH_ACCESS} bus_phase_e;

  function automatic addr_class_e classify(bit [11:0] a);
    case (a)
      ADDR_CTRL:       return ACLS_CTRL;
      ADDR_STATUS:     return ACLS_STATUS;
      ADDR_DATA:       return ACLS_DATA;
      ADDR_IRQ_ENABLE: return ACLS_IRQ_EN;
      ADDR_IRQ_STATUS: return ACLS_IRQ_ST;
      default: ;
    endcase
    if (a[1:0] != 2'b00) return ACLS_UNALIGNED;
    if (a[4:0] inside {5'h00, 5'h04, 5'h08, 5'h0C, 5'h10}) return ACLS_ALIAS;
    return ACLS_UNMAPPED;
  endfunction

  // ---------------------------------------------------------------------
  // Transaction. Request fields are randomizable; response fields are
  // filled by the driver (from pins) or the monitor (observed).
  // ---------------------------------------------------------------------
  class apb_item extends uvm_sequence_item;
    rand addr_class_e  acls;
    rand bit           write;
    rand bit [11:0]    addr;
    rand bit [31:0]    wdata;
    rand bit [3:0]     strb;
    rand bit [2:0]     prot;
    rand int unsigned  idle;        // idle cycles the driver inserts first

    // response / observation
    bit [31:0]   rdata;
    bit          slverr;
    int unsigned waits;
    bit          aborted;           // driver: cancelled by reset
    // monitor-only
    mon_kind_e   kind;
    int unsigned idle_before;       // idle cycles since previous completion
    bit          prev_valid, prev_write;
    bus_phase_e  rst_phase;

    constraint c_read_strb { !write -> strb == 4'b0; }
    constraint c_idle      { idle dist {0 := 60, [1:3] :/ 30, [4:8] :/ 10}; }  // 60% back-to-back
    constraint c_cls       { acls dist {[ACLS_CTRL:ACLS_IRQ_ST] :/ 80,
                                        [ACLS_UNMAPPED:ACLS_ALIAS] :/ 20}; }
    constraint c_addr {
      acls == ACLS_CTRL     -> addr == ADDR_CTRL;
      acls == ACLS_STATUS   -> addr == ADDR_STATUS;
      acls == ACLS_DATA     -> addr == ADDR_DATA;
      acls == ACLS_IRQ_EN   -> addr == ADDR_IRQ_ENABLE;
      acls == ACLS_IRQ_ST   -> addr == ADDR_IRQ_STATUS;
      acls == ACLS_UNALIGNED -> addr[1:0] != 2'b00;
      acls == ACLS_UNMAPPED -> addr[1:0] == 2'b00 && addr[4:0] inside {5'h14, 5'h18, 5'h1C};
      acls == ACLS_ALIAS    -> addr[1:0] == 2'b00 && addr[11:5] != 0 &&
                               addr[4:0] inside {5'h00, 5'h04, 5'h08, 5'h0C, 5'h10};
    }

    `uvm_object_utils(apb_item)
    function new(string name = "apb_item"); super.new(name); endfunction

    function string convert2string();
      if (kind == MON_RESET) return $sformatf("RESET during %s", rst_phase.name());
      return $sformatf("%s addr=%03h %s strb=%b waits=%0d err=%0b%s",
        write ? "WR" : "RD", addr,
        write ? $sformatf("wdata=%08h", wdata) : $sformatf("rdata=%08h", rdata),
        strb, waits, slverr, aborted ? " ABORTED" : "");
    endfunction
  endclass

  // One sampled clock edge (pre-edge pin values). The scoreboard consumes
  // these so event, IRQ and APB ordering is exact.
  class apb_cycle extends uvm_sequence_item;
    longint unsigned n;
    bit rst_n, psel, penable, pwrite, pready, pslverr, event_i, irq_o;
    bit [11:0] paddr; bit [31:0] pwdata, prdata; bit [3:0] pstrb; bit [2:0] pprot;
    `uvm_object_utils(apb_cycle)
    function new(string name = "apb_cycle"); super.new(name); endfunction
  endclass

  typedef uvm_sequencer #(apb_item) apb_sequencer;

  // ---------------------------------------------------------------------
  // Driver. Changes pins only at negedge; samples PREADY/PRESETn through the
  // clocking block. Each item is completed or aborted exactly once.
  // ---------------------------------------------------------------------
  class apb_driver extends uvm_driver #(apb_item);
    `uvm_component_utils(apb_driver)
    virtual apb_if vif;
    int unsigned watchdog_cycles = 16;
    int unsigned n_done, n_aborted;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual apb_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", "virtual interface not set")
    endfunction

    task drive_idle();
      vif.PSEL <= 1'b0; vif.PENABLE <= 1'b0; vif.PWRITE <= 1'b0;
      vif.PADDR <= '0;  vif.PWDATA <= '0;   vif.PSTRB <= '0; vif.PPROT <= '0;
    endtask

    task run_phase(uvm_phase phase);
      drive_idle();
      forever begin
        seq_item_port.get_next_item(req);
        @(negedge vif.PCLK);
        // Chain items without idle cycles while the sequencer has more.
        while (req != null) begin
          drive_item(req);
          seq_item_port.item_done();
          @(negedge vif.PCLK);
          seq_item_port.try_next_item(req);
          if (req == null) drive_idle();
        end
      end
    endtask

    // Entered at a negedge; returns just after the completion (or abort) edge.
    task drive_item(apb_item t);
      int unsigned w;
      while (!vif.PRESETn) begin drive_idle(); @(negedge vif.PCLK); end
      repeat (t.idle) begin
        drive_idle(); @(negedge vif.PCLK);
        if (!vif.PRESETn) begin abort(t); return; end
      end
      // setup phase
      vif.PSEL <= 1'b1; vif.PENABLE <= 1'b0;
      vif.PADDR <= t.addr; vif.PWRITE <= t.write; vif.PPROT <= t.prot;
      vif.PSTRB <= t.write ? t.strb : 4'b0;
      vif.PWDATA <= t.write ? t.wdata : '0;
      @(vif.cb);
      if (!vif.cb.PRESETn) begin abort(t); return; end
      // access phase
      @(negedge vif.PCLK);
      vif.PENABLE <= 1'b1;
      w = 0;
      forever begin
        @(vif.cb);
        if (!vif.cb.PRESETn) begin abort(t); return; end
        if (vif.cb.PREADY) break;
        if (++w > watchdog_cycles)
          `uvm_fatal("WATCHDOG", $sformatf("no PREADY after %0d wait cycles: %s", w, t.convert2string()))
      end
      t.rdata = vif.cb.PRDATA; t.slverr = vif.cb.PSLVERR; t.waits = w; t.aborted = 0;
      n_done++;
      `uvm_info("DRV", t.convert2string(), UVM_HIGH)
    endtask

    task abort(apb_item t);
      t.aborted = 1; t.rdata = '0; t.slverr = 0;
      n_aborted++;
      `uvm_info("DRV", $sformatf("reset cancelled %s", t.convert2string()), UVM_MEDIUM)
      @(negedge vif.PCLK);
      drive_idle();
      while (!vif.PRESETn) @(negedge vif.PCLK);
    endtask
  endclass

  // ---------------------------------------------------------------------
  // Passive monitor: publishes every sampled edge (cycle_ap) and
  // reconstructed completions / reset cancellations (item_ap).
  // ---------------------------------------------------------------------
  class apb_monitor extends uvm_monitor;
    `uvm_component_utils(apb_monitor)
    virtual apb_if vif;
    uvm_analysis_port #(apb_cycle) cycle_ap;
    uvm_analysis_port #(apb_item)  item_ap;
    int unsigned n_xfers, n_resets;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cycle_ap = new("cycle_ap", this);
      item_ap  = new("item_ap", this);
    endfunction

    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual apb_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", "virtual interface not set")
    endfunction

    task run_phase(uvm_phase phase);
      longint unsigned n = 0;
      bit in_reset = 1;          // start as if in reset; first reset is not reported
      bit prev_valid = 0, prev_write = 0;
      int unsigned acc = 0, idle_cnt = 0, idle_at_setup = 0;
      forever begin
        apb_cycle c;
        @(vif.cb);
        c = new("cyc");
        c.n = n++;
        c.rst_n = vif.cb.PRESETn; c.psel = vif.cb.PSEL; c.penable = vif.cb.PENABLE;
        c.pwrite = vif.cb.PWRITE; c.paddr = vif.cb.PADDR; c.pwdata = vif.cb.PWDATA;
        c.pstrb = vif.cb.PSTRB; c.pprot = vif.cb.PPROT; c.prdata = vif.cb.PRDATA;
        c.pready = vif.cb.PREADY; c.pslverr = vif.cb.PSLVERR;
        c.event_i = vif.cb.event_i; c.irq_o = vif.cb.irq_o;
        cycle_ap.write(c);

        if (!c.rst_n) begin
          if (!in_reset) begin
            apb_item r = apb_item::type_id::create("rst");
            r.kind = MON_RESET;
            r.rst_phase = !c.psel ? PH_IDLE : (!c.penable ? PH_SETUP : PH_ACCESS);
            r.addr = c.paddr; r.write = c.pwrite; r.waits = acc;
            n_resets++;
            `uvm_info("MON", r.convert2string(), UVM_MEDIUM)
            item_ap.write(r);
          end
          in_reset = 1; prev_valid = 0; acc = 0; idle_cnt = 0;
          continue;
        end
        in_reset = 0;

        if (c.psel && !c.penable) begin            // setup
          acc = 0; idle_at_setup = idle_cnt; idle_cnt = 0;
        end else if (c.psel && c.penable) begin    // access
          if (c.pready) begin
            apb_item t = apb_item::type_id::create("xfer");
            t.kind = MON_XFER;
            t.write = c.pwrite; t.addr = c.paddr; t.acls = classify(c.paddr);
            t.wdata = c.pwdata; t.strb = c.pstrb; t.prot = c.pprot;
            t.rdata = c.prdata; t.slverr = c.pslverr; t.waits = acc;
            t.idle_before = idle_at_setup; t.prev_valid = prev_valid; t.prev_write = prev_write;
            prev_valid = 1; prev_write = c.pwrite;
            n_xfers++;
            `uvm_info("MON", t.convert2string(), UVM_HIGH)
            item_ap.write(t);
          end else acc++;
        end else idle_cnt++;
      end
    endtask
  endclass

  class apb_agent extends uvm_agent;
    `uvm_component_utils(apb_agent)
    apb_sequencer sqr;
    apb_driver    drv;
    apb_monitor   mon;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      mon = apb_monitor::type_id::create("mon", this);
      sqr = apb_sequencer::type_id::create("sqr", this);
      drv = apb_driver::type_id::create("drv", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
  endclass
endpackage
