# APB4 Peripheral Design and UVM Verification

A small synthesizable SystemVerilog APB4 register peripheral, with a complete Accellera-UVM verification environment around it, run on the open-source Verilator simulator. This project shows how a written requirement becomes stimulus, checks, coverage, and a reproducible debug result. The core of it: **an independent checker catches deliberately broken RTL, while the clean design passes.**

* Design spec and register map: [docs/design_spec.md](docs/design_spec.md)
* Verification plan (requirement → evidence): [docs/verification_plan.md](docs/verification_plan.md)
* Debug walkthrough (a priority bug caught by scoreboard and SVA): [docs/debug_walkthrough.md](docs/debug_walkthrough.md)
* Latest executed evidence: [docs/evidence/](docs/evidence/)

## Block diagram

```mermaid
flowchart LR
  subgraph TB["UVM testbench (tb/)"]
    SEQ["sequences<br/>directed + constrained-random"] --> SQR[sequencer] --> DRV["driver<br/>negedge drive, watchdog,<br/>reset abort"]
    MON["passive monitor<br/>clocking-block sampling"]
    SB["scoreboard<br/>+ spec reference model"]
    COV["coverage<br/>native covergroups"]
    MON -- every edge --> SB
    MON -- transfers / resets --> COV
    SB -- pre-edge state --> COV
  end
  DRV -- APB4 requester pins --> DUT
  SEQ -. "event_i, PRESETn" .-> DUT
  DUT["apb4_regs (rtl/)<br/>CTRL, STATUS, DATA,<br/>IRQ_ENABLE, IRQ_STATUS"] -- "PRDATA PREADY PSLVERR irq_o" --> MON
  SVA["apb4_sva<br/>(bound into DUT)"] -.- DUT
```

## Register map (summary; details in the [spec](docs/design_spec.md#2-register-map))

| Offset | Register | Access | Reset | Waits | Behaviour |
|---|---|---|---|---|---|
| 0x000 | CTRL | R/W | 0 | 0 | bit 0 enables `event_i` capture |
| 0x004 | STATUS | R/O | 0 | 1 | bit 0 pending, bit 1 `irq_o`; writes return `PSLVERR` |
| 0x008 | DATA | R/W | 0 | 2 | 32 bits, byte strobes |
| 0x00C | IRQ_ENABLE | R/W | 0 | 0 | bit 0 masks pending onto `irq_o` |
| 0x010 | IRQ_STATUS | R/W1C | 0 | 1 | bit 0 pending; clear = `PWDATA[0]=1` with `PSTRB[0]=1`; a same-edge event wins |
| other | — | error | — | 1 | `PSLVERR`; reads return 0; no state change (full 12-bit decode, no aliasing) |

## Quick start (clean checkout)

Requirements: Verilator **5.054**, Z3 (Verilator uses it for `randomize()`), Python ≥ 3.9 (standard library only), GNU make, git. Verified on macOS 27 arm64 with Homebrew:

```sh
brew install verilator z3          # Verilator 5.054, Z3 5.5.0 at time of writing
make setup                         # fetch Accellera uvm-core 2020.3.1 (pinned commit) into third_party/
make probe                         # toolchain capability probe (UVM, randomize, SVA, covergroups, clocking block)
make lint smoke regress coverage mutations
```

| Command | What it does | Fails (nonzero exit) when |
|---|---|---|
| `make probe` | builds a minimal UVM program and checks seq→driver, constrained `randomize()`, SVA pass + deliberate failure, covergroup bins, clocking-block sampling | any capability missing |
| `make lint` | `verilator --lint-only -Wall` on `rtl/` | any warning |
| `make smoke` | `apb_smoke_test`, seed 1 | test fails |
| `make run TEST=<t> SEED=<n> [WAVES=1] [VERBOSITY=UVM_HIGH]` | one test, one seed, optional VCD at `build/runs/<t>_s<n>/waves.vcd` | test fails |
| `make regress [SEEDS="1 2 …"] [NUM_TXNS=200]` | 6 directed tests + `apb_random_test` on each seed; `build/regress/summary.md` | any run fails, result missing, < 10 seeds or < 100 txns/seed |
| `make coverage` | merged functional + RTL code coverage; `build/coverage/coverage_report.md` | any planned functional bin unhit |
| `make mutations` | negative controls (broken RTL copies) + clean re-run | a mutant is not caught by its expected check, or clean fails |
| `make evidence` | refreshes `docs/evidence/` and the waveforms in `docs/img/` | — |

A run **passes** only if it exits 0, prints a UVM report summary with zero `UVM_ERROR`/`UVM_FATAL`, has no Verilator `%Error` (assertion failure), and its scoreboard reports zero errors with at least one completed transfer. Verilator exits 0 after `UVM_FATAL`, so logs are always parsed ([scripts/run_test.py](scripts/run_test.py)).

## Verified results

Clean checkout on macOS 27 arm64 (fresh `make setup`, then `make probe lint smoke regress coverage mutations`):

| Check | Result |
|---|---|
| Toolchain probe | PASS: UVM seq→driver, constrained `randomize()`, SVA pass + deliberate fail, covergroup bins, clocking-block pre-edge sampling |
| RTL lint (`-Wall`) | PASS, 0 warnings |
| Regression | **16/16 PASS**: 6 directed tests + `apb_random_test` × 10 seeds × 200 transactions; 35,441 scoreboard checks, 0 errors; 2,213 completed transfers (623 with PSLVERR) |
| Functional coverage | **84/84 planned bins hit**, no exclusions ([report](docs/evidence/coverage_report.md)) |
| RTL code coverage (separate, `rtl/` only) | line 34/34, toggle 352/352 |
| Negative controls | 3 mutants × 2 modes all **DETECTED** by the expected check (`PER_DATA_LANE_KEEP`/`SB_RDATA`, `PER_EVENT_WINS`/`SB_IRQ`, `PER_NO_HANG`/`SB_WAIT`+`WATCHDOG`); clean RTL re-run PASS in both modes |
| Seed reproducibility | same seed → identical stimulus digest; different seeds → different digests |

## Waveform: the W1C / event collision

The spec says a qualifying `event_i` and a completed W1C clear on the same edge leave the interrupt pending. `apb_irq_test` raises `event_i` exactly on the completion edge of the W1C write (575 ns).

Clean RTL: `pending_q` and `irq_o` stay high through the collision.
![clean collision](docs/img/collision_clean.svg)

Mutant `w1c_priority` (W1C given priority): `pending_q` and `irq_o` drop at the completion edge. The scoreboard reports `SB_IRQ … expected 1 … observed 0` on the next sampled edge, and SVA `PER_EVENT_WINS` fires on the same edge.
![mutant collision](docs/img/collision_w1c_priority_mutant.svg)

## Repository layout

```
rtl/       apb4_regs.sv (DUT), apb4_regs_pkg.sv (address constants only)
tb/        apb_if.sv, apb4_sva.sv, apb_agent_pkg.sv (item/driver/monitor/agent),
           apb_env_pkg.sv (reference model, scoreboard, coverage, env),
           apb_test_pkg.sv (sequences, tests), tb_top.sv
docs/      design_spec.md, verification_plan.md, debug_walkthrough.md, evidence/, img/
scripts/   run_test.py, regress.py, cov_report.py, mutations.py, wave_svg.py,
           setup_uvm.sh, ci_build_verilator.sh, coverage.vlt, compat/, probe/
```

`build/` (all simulation output) and `third_party/` (fetched UVM) are git-ignored. `docs/evidence/` and `docs/img/` hold small, generated evidence files.

## Toolchain, warnings and limits

* **Verilator 5.054**, **Accellera uvm-core 2020.3.1** (commit `78c06547a2a0a29b3dc9dcafae62b75b2ff61544`), **Z3 5.5.0** (macOS) / Ubuntu 24.04's `z3` package (CI).
* UVM portability fixes for Verilator (no changes inside `third_party/`): [scripts/compat/malloc.h](scripts/compat/malloc.h) (macOS lacks `<malloc.h>`) and [scripts/compat/uvm_dpi_verilator.cc](scripts/compat/uvm_dpi_verilator.cc). The latter builds the vendor-neutral UVM DPI; the HDL backdoor is compiled off with `+define+UVM_HDL_NO_DPI` and is unused.
* The UVM build suppresses Verilator lint/style warnings and `CONSTRAINTIGN`/`SYMRSVDWORD`, which come from the third-party UVM sources. An unsuppressed `-Wall` lint of the project's own `tb/` files showed no `CONSTRAINTIGN`, `COVERIGN` or other unsupported-construct warnings. What remains is benign: `UNUSED`/`UNDRIVEN` on class fields and on interface signals driven through the virtual interface, and `SYNCASYNCNET` on `PRESETn` (intentional, see the spec §5). The UVM DPI C code raises clang `sprintf` deprecation warnings.
* Functional coverage uses native SystemVerilog covergroups and `cover property`, read back from Verilator's `coverage.dat`. RTL code coverage (line + toggle, `rtl/` only) is reported separately.
* Simulation only (v1). Out of scope: AXI bridging, FPGA, DMA, formal, multiple peripherals, UVM RAL. Other known limits are in [verification_plan.md §7](docs/verification_plan.md#7-known-limits).

**CI** ([.github/workflows/smoke.yml](.github/workflows/smoke.yml)) builds Verilator v5.054 from source on `ubuntu-24.04`, then runs `make probe lint smoke regress coverage JOBS=4`. Status: **VERIFIED**. [First GitHub run](https://github.com/likithapoola/apb4-peripheral-uvm-verification/actions/runs/52681626470) passed in 8m28s with results identical to macOS: 16/16 runs, 35,441 checks, 84/84 bins. Mutations are not run in CI (they need 3 extra builds) and are verified locally. `JOBS=4` is pinned because a local `ubuntu:24.04` replay at `-j10` ran g++ out of memory in 8 GB.

## Contributors

* **likithapoola**: project owner. Defined the requirements, reviewed the design and evidence, and is responsible for the published result.
* **AI assistance**: the RTL, testbench, scripts and documents were drafted and debugged with Claude Code (Anthropic) working from the owner's written requirements. Every result above was produced by the commands in this README.

## Third-party software and licenses

* [Accellera UVM reference implementation (uvm-core)](https://github.com/accellera-official/uvm-core): Apache License 2.0. Fetched by `make setup`, not redistributed here; its `LICENSE.txt` and `NOTICE.txt` stay in `third_party/uvm-core/`.
* [Verilator](https://verilator.org): LGPL-3.0-only or Artistic-2.0. Used as a tool, not redistributed.
* [Z3](https://github.com/Z3Prover/z3): MIT. Used as a tool.
* Arm AMBA APB Protocol Specification: protocol reference only; no Arm material is reproduced.

This repository does not yet declare its own license. Choose one before publishing.
