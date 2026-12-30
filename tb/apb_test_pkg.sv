// Sequences and tests. Correctness is judged by the scoreboard and SVA;
// directed sequences also check spec literals (SEQ_CHECK) so each test is
// self-describing.
`include "uvm_macros.svh"
package apb_test_pkg;
  import uvm_pkg::*;
  import apb4_regs_pkg::*;
  import apb_agent_pkg::*;
  import apb_env_pkg::*;

  // ---------------------------------------------------------------------
  // Base sequence: bus helpers plus pin helpers for event_i and PRESETn.
  // Pin helpers act at negedge + 1ns (after requester pins and DUT
  // combinational outputs settle), never on the sampling edge.
  // ---------------------------------------------------------------------
  class apb_base_seq extends uvm_sequence #(apb_item);
    `uvm_object_utils(apb_base_seq)
    virtual apb_if vif;
    function new(string name = "apb_base_seq"); super.new(name); endfunction

    task pre_body();
      if (!uvm_config_db#(virtual apb_if)::get(null, "", "vif", vif))
        `uvm_fatal("NOVIF", "virtual interface not set")
    endtask

    task xfer(bit write, bit [11:0] addr, bit [31:0] wdata, bit [3:0] strb,
              int unsigned idle, output apb_item t);
      t = apb_item::type_id::create("t");
      start_item(t);
      t.write = write; t.addr = addr; t.wdata = write ? wdata : '0;
      t.strb = write ? strb : 4'b0; t.prot = 3'b000; t.idle = idle;
      finish_item(t);
    endtask

    task wr(bit [11:0] addr, bit [31:0] wdata, bit [3:0] strb = 4'hF, int unsigned idle = 0);
      apb_item t; xfer(1, addr, wdata, strb, idle, t);
    endtask

    task rd(bit [11:0] addr, output bit [31:0] rdata, input int unsigned idle = 0);
      apb_item t; xfer(0, addr, '0, 4'b0, idle, t); rdata = t.rdata;
    endtask

    task expect_rd(bit [11:0] addr, bit [31:0] exp, string what = "");
      apb_item t; xfer(0, addr, '0, 4'b0, 0, t);
      if (t.slverr || t.rdata !== exp)
        `uvm_error("SEQ_CHECK", $sformatf("%s read %03h: expected %08h observed %08h slverr=%0b",
                   what, addr, exp, t.rdata, t.slverr))
    endtask

    task expect_err(bit write, bit [11:0] addr, bit [31:0] wdata = 32'hFFFF_FFFF, bit [3:0] strb = 4'hF);
      apb_item t; xfer(write, addr, wdata, strb, 0, t);
      if (!t.slverr || t.rdata !== 0)
        `uvm_error("SEQ_CHECK", $sformatf("%s %03h: expected PSLVERR=1 PRDATA=0, observed %0b %08h",
                   write ? "WR" : "RD", addr, t.slverr, t.rdata))
    endtask

    task settle(); @(negedge vif.PCLK); #1ns; endtask

    task pulse_event();
      settle(); vif.event_i = 1'b1;
      settle(); vif.event_i = 1'b0;
    endtask

    // Raise event_i for exactly the completion edge of the next write to addr.
    task event_on_completion(bit [11:0] addr);
      do settle(); while (!(vif.PSEL && vif.PENABLE && vif.PREADY && vif.PWRITE && vif.PADDR == addr));
      vif.event_i = 1'b1;
      settle(); vif.event_i = 1'b0;
    endtask

    task idle_cycles(int unsigned n); repeat (n) settle(); endtask

    // Assert PRESETn on the nth cycle whose bus phase matches, hold, release.
    task reset_when(bus_phase_e ph, int unsigned nth = 1, int unsigned hold = 3);
      int unsigned hits = 0;
      forever begin
        settle();
        if (ph == PH_IDLE   && !vif.PSEL) hits++;
        if (ph == PH_SETUP  && vif.PSEL && !vif.PENABLE) hits++;
        if (ph == PH_ACCESS && vif.PSEL && vif.PENABLE && !vif.PREADY) hits++;
        if (hits == nth) break;
      end
      `uvm_info("SEQ", $sformatf("asserting PRESETn during %s", ph.name()), UVM_LOW)
      vif.PRESETn = 1'b0;
      repeat (hold) settle();
      vif.PRESETn = 1'b1;
    endtask
  endclass

  // Register map and reset values; reserved bits read zero.
  class apb_smoke_seq extends apb_base_seq;
    `uvm_object_utils(apb_smoke_seq)
    function new(string name = "apb_smoke_seq"); super.new(name); endfunction
    task body();
      expect_rd(ADDR_CTRL, 0, "reset CTRL");
      expect_rd(ADDR_STATUS, 0, "reset STATUS");
      expect_rd(ADDR_DATA, 0, "reset DATA");
      expect_rd(ADDR_IRQ_ENABLE, 0, "reset IRQ_ENABLE");
      expect_rd(ADDR_IRQ_STATUS, 0, "reset IRQ_STATUS");
      wr(ADDR_CTRL, 32'hFFFF_FFFF);       expect_rd(ADDR_CTRL, 32'h1, "CTRL reserved bits");
      wr(ADDR_CTRL, 32'hFFFF_FFFE);       expect_rd(ADDR_CTRL, 32'h0, "CTRL bit0 clear");
      wr(ADDR_IRQ_ENABLE, 32'hFFFF_FFFF); expect_rd(ADDR_IRQ_ENABLE, 32'h1, "IRQ_ENABLE reserved bits");
      wr(ADDR_IRQ_ENABLE, 32'h0);         expect_rd(ADDR_IRQ_ENABLE, 32'h0, "IRQ_ENABLE clear");
      wr(ADDR_IRQ_STATUS, 32'hFFFF_FFFF); expect_rd(ADDR_IRQ_STATUS, 32'h0, "IRQ_STATUS reserved bits");
      wr(ADDR_DATA, 32'hDEAD_BEEF);       expect_rd(ADDR_DATA, 32'hDEAD_BEEF, "DATA full write");
      wr(ADDR_DATA, 32'h0);               expect_rd(ADDR_DATA, 32'h0, "DATA zero");
      expect_rd(ADDR_STATUS, 0, "STATUS after writes");
    endtask
  endclass

  // All 16 PSTRB masks on DATA. Old bytes are 0x1n, new bytes 0xAn/0xBn..,
  // so every lane shows whether it was written or retained.
  class apb_strobe_seq extends apb_base_seq;
    `uvm_object_utils(apb_strobe_seq)
    function new(string name = "apb_strobe_seq"); super.new(name); endfunction
    task body();
      bit [31:0] old_v = 32'h1122_3344, new_v = 32'hAABB_CCDD, exp;
      for (int m = 0; m < 16; m++) begin
        wr(ADDR_DATA, old_v);
        wr(ADDR_DATA, new_v, 4'(m));
        for (int b = 0; b < 4; b++) exp[8*b +: 8] = m[b] ? new_v[8*b +: 8] : old_v[8*b +: 8];
        expect_rd(ADDR_DATA, exp, $sformatf("DATA after PSTRB=%04b", m[3:0]));
      end
    endtask
  endclass

  // Zero-idle consecutive transfers covering all read/write pairs and
  // 0/1/2 wait registers.
  class apb_b2b_seq extends apb_base_seq;
    `uvm_object_utils(apb_b2b_seq)
    function new(string name = "apb_b2b_seq"); super.new(name); endfunction
    task body();
      bit [31:0] d;
      wr(ADDR_DATA, 32'h0BAD_F00D);       // W
      wr(ADDR_CTRL, 32'h1);               // W->W  (2 waits then 0 waits)
      rd(ADDR_DATA, d);                   // W->R
      rd(ADDR_STATUS, d);                 // R->R  (1 wait)
      wr(ADDR_IRQ_ENABLE, 32'h1);         // R->W
      rd(ADDR_IRQ_STATUS, d);             // W->R
      rd(ADDR_CTRL, d);                   // R->R  (0 waits)
      wr(ADDR_IRQ_STATUS, 32'h1);         // R->W
      wr(ADDR_DATA, 32'h1234_5678, 4'h3); // W->W
      rd(ADDR_IRQ_ENABLE, d);             // W->R
      expect_rd(ADDR_DATA, 32'h0BAD_5678, "DATA after back-to-back");
      expect_rd(ADDR_CTRL, 32'h1, "CTRL after back-to-back");
      wr(ADDR_CTRL, 32'h0, 4'hF, 3);      // with idle cycles, for contrast
      rd(ADDR_CTRL, d, 2);
    endtask
  endclass

  // Unmapped, misaligned, alias and read-only-write errors; known registers
  // are checked for unintended changes afterwards.
  class apb_error_seq extends apb_base_seq;
    `uvm_object_utils(apb_error_seq)
    function new(string name = "apb_error_seq"); super.new(name); endfunction
    task body();
      bit [11:0] bad[$] = '{12'h014, 12'h018, 12'h01C, 12'hFFC,          // unmapped aligned
                            12'h001, 12'h002, 12'h003, 12'h009, 12'h00E,  // misaligned
                            12'h100, 12'h108, 12'h80C, 12'h810, 12'h020}; // alias candidates
      wr(ADDR_CTRL, 32'h1);
      wr(ADDR_DATA, 32'hCAFE_0001);
      wr(ADDR_IRQ_ENABLE, 32'h1);
      foreach (bad[i]) begin
        expect_err(0, bad[i]);
        expect_err(1, bad[i], 32'h0);            // would clear CTRL/IRQ_ENABLE if aliased
        expect_err(1, bad[i], 32'hFFFF_FFFF);    // would set them / overwrite DATA
      end
      foreach (bad[i]) expect_err(1, bad[i], 32'h5555_5555, 4'h0);   // zero strobe still errors
      expect_err(1, ADDR_STATUS, 32'hFFFF_FFFF, 4'hF);
      expect_err(1, ADDR_STATUS, 32'hFFFF_FFFF, 4'h0);
      expect_err(1, ADDR_STATUS, 32'h0000_0003, 4'h1);
      expect_rd(ADDR_CTRL, 32'h1, "CTRL after errors");
      expect_rd(ADDR_DATA, 32'hCAFE_0001, "DATA after errors");
      expect_rd(ADDR_IRQ_ENABLE, 32'h1, "IRQ_ENABLE after errors");
      expect_rd(ADDR_STATUS, 32'h0, "STATUS after errors");
      wr(ADDR_DATA, 32'h0, 4'h0);                 // zero strobe on writable register: OK no-op
      expect_rd(ADDR_DATA, 32'hCAFE_0001, "DATA after zero-strobe write");
    endtask
  endclass

  // Interrupt capture, masking, W1C variants and same-edge priority.
  class apb_irq_seq extends apb_base_seq;
    `uvm_object_utils(apb_irq_seq)
    function new(string name = "apb_irq_seq"); super.new(name); endfunction
    task body();
      // capture disabled
      pulse_event();
      expect_rd(ADDR_IRQ_STATUS, 0, "event ignored while CTRL[0]=0");
      // capture enabled, masked; several pulses before service
      wr(ADDR_CTRL, 1);
      pulse_event();
      expect_rd(ADDR_IRQ_STATUS, 1, "pending after event");
      expect_rd(ADDR_STATUS, 32'b01, "STATUS pending, irq masked");
      pulse_event(); pulse_event();
      expect_rd(ADDR_IRQ_STATUS, 1, "pending after repeated events");
      // unmask
      wr(ADDR_IRQ_ENABLE, 1);
      expect_rd(ADDR_STATUS, 32'b11, "STATUS pending + irq");
      // W1C variants that must not clear
      wr(ADDR_IRQ_STATUS, 32'h0, 4'h1);
      expect_rd(ADDR_IRQ_STATUS, 1, "clear with data 0");
      wr(ADDR_IRQ_STATUS, 32'hFFFF_FFFF, 4'hE);
      expect_rd(ADDR_IRQ_STATUS, 1, "clear with PSTRB[0]=0");
      // successful clear
      wr(ADDR_IRQ_STATUS, 32'h1, 4'h1);
      expect_rd(ADDR_IRQ_STATUS, 0, "after W1C");
      expect_rd(ADDR_STATUS, 0, "STATUS after W1C");
      // collision: event on the completion edge of a W1C, pending already set
      pulse_event();
      fork
        event_on_completion(ADDR_IRQ_STATUS);
        wr(ADDR_IRQ_STATUS, 32'h1, 4'h1);
      join
      expect_rd(ADDR_IRQ_STATUS, 1, "event wins over same-edge W1C (pending was 1)");
      wr(ADDR_IRQ_STATUS, 32'h1, 4'h1);
      // collision with pending clear before the edge
      fork
        event_on_completion(ADDR_IRQ_STATUS);
        wr(ADDR_IRQ_STATUS, 32'h1, 4'h1);
      join
      expect_rd(ADDR_IRQ_STATUS, 1, "event wins over same-edge W1C (pending was 0)");
      expect_rd(ADDR_STATUS, 32'b11, "irq still asserted after collision");
      // mask with pending set
      wr(ADDR_IRQ_ENABLE, 0);
      expect_rd(ADDR_STATUS, 32'b01, "masked again");
      wr(ADDR_IRQ_STATUS, 1);
      // CTRL[0] change takes effect on later edges only
      wr(ADDR_CTRL, 0);
      fork
        event_on_completion(ADDR_CTRL);
        wr(ADDR_CTRL, 1);
      join
      expect_rd(ADDR_IRQ_STATUS, 0, "event on CTRL-enable edge not captured");
      fork
        event_on_completion(ADDR_CTRL);
        wr(ADDR_CTRL, 0);
      join
      expect_rd(ADDR_IRQ_STATUS, 1, "event on CTRL-disable edge captured");
      wr(ADDR_IRQ_STATUS, 1);
      expect_rd(ADDR_IRQ_STATUS, 0, "final clear");
    endtask
  endclass

  // Reset in idle, setup and stalled access; fresh write/read afterwards.
  class apb_reset_seq extends apb_base_seq;
    `uvm_object_utils(apb_reset_seq)
    function new(string name = "apb_reset_seq"); super.new(name); endfunction

    task arm();   // put non-reset values everywhere, including irq_o=1
      wr(ADDR_DATA, 32'h5A5A_A5A5); wr(ADDR_CTRL, 1); wr(ADDR_IRQ_ENABLE, 1);
      pulse_event();
      expect_rd(ADDR_STATUS, 32'b11, "armed");
    endtask

    task check_reset_state(string what);
      expect_rd(ADDR_CTRL, 0, what); expect_rd(ADDR_DATA, 0, what);
      expect_rd(ADDR_IRQ_ENABLE, 0, what); expect_rd(ADDR_IRQ_STATUS, 0, what);
      expect_rd(ADDR_STATUS, 0, what);
      wr(ADDR_DATA, 32'h600D_0001); expect_rd(ADDR_DATA, 32'h600D_0001, {what, " fresh write"});
    endtask

    task cancelled_write(bus_phase_e ph, int unsigned nth);
      apb_item t;
      fork
        reset_when(ph, nth);
        xfer(1, ADDR_DATA, 32'hBAD0_BAD0, 4'hF, 0, t);
      join
      if (!t.aborted) `uvm_error("SEQ_CHECK", $sformatf("write not cancelled by reset in %s", ph.name()))
    endtask

    task body();
      arm();
      idle_cycles(2);
      reset_when(PH_IDLE);
      check_reset_state("after idle reset");

      arm();
      cancelled_write(PH_SETUP, 1);
      check_reset_state("after setup reset");

      arm();
      cancelled_write(PH_ACCESS, 2);   // second stalled access cycle of a 2-wait DATA write
      check_reset_state("after stalled-access reset");
    endtask
  endclass

  // Constrained-random traffic plus one-clock event pulses in the background.
  class apb_random_seq extends apb_base_seq;
    `uvm_object_utils(apb_random_seq)
    int unsigned n_txns = 200;
    function new(string name = "apb_random_seq"); super.new(name); endfunction
    task body();
      int unsigned attempted, completed, aborted, errs;
      bit [31:0] digest = 32'h1;
      bit stop = 0;
      void'($value$plusargs("NUM_TXNS=%d", n_txns));
      fork
        begin
          bit last = 0;
          while (!stop) begin
            settle();
            vif.event_i = !last && ($urandom_range(0, 5) == 0);
            last = vif.event_i;
          end
          vif.event_i = 1'b0;
        end
      join_none
      repeat (n_txns) begin
        apb_item t = apb_item::type_id::create("t");
        start_item(t);
        if (t.randomize() == 0)
          `uvm_fatal("RAND", "apb_item.randomize() failed")
        attempted++;
        digest = {digest[30:0], digest[31]} ^ {t.addr, t.wdata[19:0]} ^ {t.strb, t.idle[3:0], 24'(t.write)};
        finish_item(t);
        if (t.aborted) aborted++; else completed++;
        if (t.slverr) errs++;
      end
      stop = 1;
      settle(); settle();
      `uvm_info("RANDOM_SUMMARY", $sformatf("attempted=%0d completed=%0d aborted=%0d slverr=%0d digest=%08h",
                attempted, completed, aborted, errs, digest), UVM_NONE)
      if (attempted < n_txns) `uvm_error("RANDOM", "not all transactions attempted")
    endtask
  endclass

  // ---------------------------------------------------------------------
  // Tests
  // ---------------------------------------------------------------------
  class apb_base_test extends uvm_test;
    `uvm_component_utils(apb_base_test)
    apb_env env;
    virtual apb_if vif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    virtual function apb_base_seq make_seq();
      return null;
    endfunction

    function void build_phase(uvm_phase phase);
      env = apb_env::type_id::create("env", this);
      if (!uvm_config_db#(virtual apb_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", "virtual interface not set")
      uvm_top.set_timeout(1ms, 0);
    endfunction

    task run_phase(uvm_phase phase);
      apb_base_seq s = make_seq();
      int seed = 0;
      void'($value$plusargs("verilator+seed+%d", seed));
      `uvm_info("TEST", $sformatf("test=%s seed=%0d", get_type_name(), seed), UVM_NONE)
      if (s == null) `uvm_fatal("TEST", "no sequence for this test")
      phase.raise_objection(this);
      repeat (4) @(negedge vif.PCLK);
      #1ns vif.PRESETn = 1'b1;              // initial reset release, off the sampling edge
      s.start(env.agt.sqr);
      repeat (4) @(negedge vif.PCLK);
      phase.drop_objection(this);
    endtask

    function void report_phase(uvm_phase phase);
      `uvm_info("DRV_SUMMARY", $sformatf("items done=%0d aborted=%0d; monitor xfers=%0d resets=%0d",
                env.agt.drv.n_done, env.agt.drv.n_aborted, env.agt.mon.n_xfers, env.agt.mon.n_resets), UVM_NONE)
    endfunction
  endclass

  `define APB_TEST(TNAME, SNAME) \
    class TNAME extends apb_base_test; \
      `uvm_component_utils(TNAME) \
      function new(string name, uvm_component parent); super.new(name, parent); endfunction \
      virtual function apb_base_seq make_seq(); \
        SNAME s = SNAME::type_id::create("seq"); return s; \
      endfunction \
    endclass

  `APB_TEST(apb_smoke_test,  apb_smoke_seq)
  `APB_TEST(apb_strobe_test, apb_strobe_seq)
  `APB_TEST(apb_b2b_test,    apb_b2b_seq)
  `APB_TEST(apb_error_test,  apb_error_seq)
  `APB_TEST(apb_irq_test,    apb_irq_seq)
  `APB_TEST(apb_reset_test,  apb_reset_seq)
  `APB_TEST(apb_random_test, apb_random_seq)
endpackage
