# Toolchain capability probe

`make probe` builds `probe.sv` against the pinned UVM and checks the four features the testbench relies on. Recorded result (Verilator 5.054, uvm-core 2020.3.1, Z3 5.5.0, macOS arm64):

| Feature | How it is probed | Result |
|---|---|---|
| UVM sequence → driver exchange | `uvm_sequence` sends 5 items through `uvm_sequencer` to a `uvm_driver` (`get_next_item` / `item_done`) | 5 items received; UVM_ERROR 0, UVM_FATAL 0 |
| Constrained `randomize()` | `v inside {[10:20]}`, return value checked | All values in range. **Without Z3 installed, `randomize()` returns 0** ("Unable to communicate with SAT solver") and the probe's check raises UVM_FATAL. |
| SVA | `a \|=> b` passes; `+FAIL_SVA` breaks it | Pass run rc=0; fail run prints `Assertion failed in probe_top.ap_ab` and exits rc=1 |
| Covergroup bins | 3 bins, 2 reachable | `coverage.dat`: `cp.lo=2 cp.hi=3 cp.never=0`, plus `cover property` count `cv_ab=1` |

`cb_probe.sv` (also run by `make probe`) reads a counter flop from a class through a `default input #1step` clocking block:
`CB_PROBE n=10 errs=0 last cb.q=9 raw q=10`. At the same posedge, `cb.q` is the pre-edge value and a raw read already shows the post-NBA value. This is why all testbench sampling uses the clocking block.

Other observations that shaped the build:
* `uvm_dpi.h` includes `<malloc.h>`, which macOS lacks, so the build adds `scripts/compat/malloc.h`.
* `uvm_hdl.c` stops with `#error "hdl vendor backend is missing"` for non-VCS/Questa/Xcelium tools. `scripts/compat/uvm_dpi_verilator.cc` builds only the vendor-neutral DPI and `+define+UVM_HDL_NO_DPI` turns off the SV side.
* Verilator returns exit code 0 after `UVM_FATAL`, so `scripts/run_test.py` also parses the log.
