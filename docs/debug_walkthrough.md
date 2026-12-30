# Debug walkthrough: catching a priority bug at the W1C/event collision

The requirement says: *when a qualifying event and a completed W1C land on the same edge, the event wins.* An RTL author can easily get this backwards, and directed tests that never line up the two on one edge will not notice. This page shows the testbench catching it with two independent checkers.

## Reproduce

```sh
make mutations                 # all negative controls, then the clean re-run
# just this one, with waveforms:
python3 scripts/mutations.py --only w1c_priority --waves
# rerun the failing simulation directly (scoreboard only):
build/mut_w1c_priority/sim_waves/simv +UVM_TESTNAME=apb_irq_test +verilator+seed+1 +no_sva \
    +wavefile=collision.vcd
```

The mutant swaps two lines in a copy of `rtl/apb4_regs.sv`:

```diff
-      if (capture)        pending_q <= 1'b1;
-      else if (w1c_clear) pending_q <= 1'b0;
+      if (w1c_clear)      pending_q <= 1'b0;
+      else if (capture)   pending_q <= 1'b1;
```

## The stimulus that exposes it

`apb_irq_seq` sets pending and unmasks the IRQ (`irq_o=1`). Then it forks two processes:

* `wr(IRQ_STATUS, 1, PSTRB=0001)`, a successful W1C clear with 1 wait cycle.
* `event_on_completion(IRQ_STATUS)`, which at negedge + 1 ns waits for `PSEL && PENABLE && PREADY && PWRITE && PADDR==0x010`. That condition is known half a cycle before the edge because `PREADY` is combinational. It then raises `event_i` for exactly that edge.

So the clear and the event meet at the 575 ns rising edge.

## Expected vs observed

| | Expected (spec / model) | Observed (mutant) |
|---|---|---|
| pending after the 575 ns edge | 1 (event wins) | 0 |
| `irq_o` from 585 ns | 1 | 0 |
| IRQ_STATUS readback | `00000001` | `00000000` |
| STATUS readback | `00000003` | `00000000` |

Scoreboard-only run ([`evidence/w1c_priority_trace.txt`](evidence/w1c_priority_trace.txt)):

```
UVM_ERROR ... @ 585000: uvm_test_top.env.sb [SB_IRQ] cycle 58: irq_o expected 1 (pending=1 irq_en=1) observed 0
UVM_ERROR ... @ 615000: uvm_test_top.env.sb [SB_RDATA] cycle 61: RD 010 PRDATA expected 00000001 observed 00000000
UVM_ERROR ... @ 615000: ... [SEQ_CHECK] event wins over same-edge W1C (pending was 1) read 010: expected 00000001 observed 00000000
```

Same mutant with SVA enabled. The assertion fires on the first edge where the effect is visible:

```
[585000] %Error: apb4_sva.sv:78: Assertion failed in tb_top.dut.u_sva.PER_EVENT_WINS: SVA PER_EVENT_WINS: W1C cleared a same-edge captured event
```

## Waveform

Clean RTL. At the completion edge `event_i` and the W1C coincide, and `pending_q`/`irq_o` stay high:

![clean](img/collision_clean.svg)

Mutant. `pending_q` and `irq_o` drop at the completion edge. The scoreboard flags `irq_o` on the next sampled edge (585 ns):

![mutant](img/collision_w1c_priority_mutant.svg)

## Reading it as a debugger

1. **The first failure is a pin check, not a readback.** `SB_IRQ` fires 3 cycles before the next read. Because the scoreboard checks `irq_o` on every cycle, the failure points at the exact edge (cycle 58 is the sample right after the 575 ns edge), not at whichever read comes next.
2. **The model's message gives the pre-edge state** (`pending=1 irq_en=1`). So the DUT, not the IRQ mask, dropped pending.
3. **The waveform confirms the edge:** `PREADY=1`, `PWRITE=1`, `PADDR=0x010`, `PWDATA=1` and `event_i=1` all hold at 575 ns. That is a collision, and the spec says the event wins.
4. **SVA localises it further:** `PER_EVENT_WINS` names the rule directly, independent of the model.
5. The fix is in the priority order of the `pending_q` update. The clean RTL is re-run afterwards on the same test in both modes and passes (`make mutations` → `CLEAN PASS apb_irq_test [sva]`, `[sb]`).

## The other controls

| Mutant | First diagnostic, SVA on | First diagnostic, `+no_sva` |
|---|---|---|
| `strobe_ignored` | `PER_DATA_LANE_KEEP lane 0: masked byte changed` (135 ns, the edge after a `PSTRB=0000` DATA write) | `SB_RDATA cycle 16: RD 008 PRDATA expected 11223344 observed aabbccdd` |
| `pready_stuck_data` | `PER_NO_HANG: access stalled more than 2 cycles` | `SB_WAIT cycle 13: RD 008 access cycle 2: PREADY expected 1 observed 0 (spec waits=2)`, then `UVM_FATAL [WATCHDOG]` |

Full records: [`evidence/mutations.json`](evidence/mutations.json).
