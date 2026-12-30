# APB4 register peripheral — design specification

RTL: [`rtl/apb4_regs.sv`](../rtl/apb4_regs.sv). Address constants: [`rtl/apb4_regs_pkg.sv`](../rtl/apb4_regs_pkg.sv).
Protocol reference: Arm AMBA APB Protocol Specification (APB4 signals: `PSTRB`, `PPROT`).

## 1. Interface

| Signal | Dir | Width | Notes |
|---|---|---|---|
| `PCLK` | in | 1 | Single clock; every flop is on its rising edge. |
| `PRESETn` | in | 1 | Active low. Assertion is asynchronous; see §5. |
| `PSEL`, `PENABLE`, `PWRITE` | in | 1 | Standard APB requester controls. |
| `PADDR` | in | 12 | Byte address. All 12 bits are decoded. |
| `PWDATA` | in | 32 | Write data. |
| `PSTRB` | in | 4 | Write byte strobes: `PSTRB[n]` covers `PWDATA[8n+7:8n]`. Reads use `4'b0000`. |
| `PPROT` | in | 3 | Accepted and ignored. No protection policy is applied. |
| `PRDATA` | out | 32 | Valid only on a completing read; otherwise 0. |
| `PREADY` | out | 1 | High only on the completing access cycle; otherwise 0. |
| `PSLVERR` | out | 1 | High only on a completing transfer that has an error. |
| `event_i` | in | 1 | Synchronous to `PCLK`. |
| `irq_o` | out | 1 | Level output: `IRQ_STATUS[0] & IRQ_ENABLE[0]`. |

## 2. Register map

All offsets are byte offsets. Any address not in this table is an error. That includes misaligned addresses (`PADDR[1:0] != 0`) and every high address such as `0x100` or `0x808`. Because all 12 bits are compared, high addresses never alias the low registers.

| Offset | Name | Access | Reset | Behaviour | Access wait cycles |
|---|---|---|---|---|---|
| `0x000` | CTRL | R/W | 0 | Bit 0 enables capture of `event_i`. Bits 31:1 read 0 and ignore writes. | 0 |
| `0x004` | STATUS | R/O | 0 | Bit 0 = pending interrupt (`IRQ_STATUS[0]`). Bit 1 = `irq_o`. Other bits read 0. **Any write gets `PSLVERR`.** | 1 |
| `0x008` | DATA | R/W | 0 | All 32 bits writable, byte-masked by `PSTRB`. | 2 |
| `0x00C` | IRQ_ENABLE | R/W | 0 | Bit 0 masks the pending interrupt onto `irq_o`. Bits 31:1 read 0. | 0 |
| `0x010` | IRQ_STATUS | R/W1C | 0 | Bit 0 = pending. A write with `PWDATA[0]=1` **and** `PSTRB[0]=1` requests a clear. Bits 31:1 read 0. | 1 |
| other | — | error | — | A read returns 0 with `PSLVERR`. A write gets `PSLVERR` and changes no state. | 1 |

Single-bit fields (CTRL[0], IRQ_ENABLE[0], IRQ_STATUS[0]) are updated only when `PSTRB[0]=1`.

## 3. Transfer timing

* **Setup** is a cycle with `PSEL=1, PENABLE=0`. **Access** begins on the next cycle (`PSEL=1, PENABLE=1`).
* A transfer **completes** on the rising edge where `PRESETn && PSEL && PENABLE && PREADY`.
* **Wait cycles** are access cycles with `PREADY=0` before the completion edge. The peripheral counts the access cycles it has already spent (`wait_cnt_q`) and raises `PREADY` combinationally once that count equals the wait length of the addressed location (table in §2). Reads and writes use the same wait length, and so do errors: a write to STATUS waits 1 cycle before `PSLVERR`.
* The requester holds `PADDR`, `PWRITE`, `PPROT`, `PSTRB` and (for writes) `PWDATA` stable from setup through completion. The peripheral relies on this, and the testbench checks it with SVA (`REQ_STABLE`).
* **Back-to-back transfers** are supported. The cycle after a completion edge may be a new setup with `PSEL` still high, so there are zero idle cycles.
* For deterministic simulation the outputs are forced to defined values: `PREADY=0` outside access, `PSLVERR=0` except on a completing error, and `PRDATA=0` except on a completing successful read.

Example: a DATA read (2 waits) followed immediately by a CTRL write (0 waits):

```
edge       E0     E1     E2     E3     E4     E5
phase      setup  acc/w  acc/w  acc    setup  acc
PSEL       1      1      1      1      1      1
PENABLE    0      1      1      1      0      1
PREADY     0      0      0      1      0      1
                                ^ read completes        ^ write completes
```

## 4. Commit and read ordering

* A write takes effect **once**, at its successful completion edge. A bus error (unmapped, misaligned, or STATUS write) changes no state, whatever the strobes.
* A write to a writable register with `PSTRB=4'b0000` succeeds (`PSLVERR=0`) and changes nothing.
* **A read returns the state just before the completion edge.** Changes made on that same edge, by a completed write or a captured event, are visible from the next cycle.
* **Event capture.** On every rising edge outside reset, `event_i=1` sets pending if `CTRL[0]` was 1 *before* that edge. If a write changes `CTRL[0]`, capture follows the new value only from the next edge onward.
* **Priority.** If a qualifying event and a completed W1C clear land on the same edge, **the event wins** and pending stays 1. A bus error never blocks event capture on the same edge.
* `irq_o = pending & IRQ_ENABLE[0]`, combinational from the registers. It changes on the cycle after the edge that updated either input.

## 5. Reset

* `PRESETn=0` clears CTRL, DATA, IRQ_ENABLE, pending, and the wait counter right away (asynchronous assertion). Any in-flight transfer is cancelled: the peripheral forgets it. After reset the requester must start again with a new setup phase, and the cancelled request never completes or writes.
* `PREADY`, `PSLVERR` and `PRDATA` are gated by `PRESETn`, so they stay 0 for the whole reset. `irq_o` is 0 because its source registers are cleared.
* Deassertion is synchronous in practice. The testbench releases `PRESETn` 1 ns after a falling clock edge, well away from the rising sampling edge. A real SoC would synchronise the deassertion upstream; that is outside this block.
* Verilator reports `SYNCASYNCNET` for `PRESETn` because it is both an async flop reset and a combinational output gate. That use is intentional.

## 6. Implementation choices

These are routine choices, documented here rather than raised as questions:

| Choice | Reason |
|---|---|
| `PREADY` is combinational from `wait_cnt_q` and the decoded address | No extra latency for 0-wait registers. Allowed by APB. |
| Error transfers wait 1 cycle | Matches the "any other offset" row of the requirement. |
| Writes to STATUS get an error even with `PSTRB=0` | "Writes to read-only or invalid addresses error regardless of strobe value." |
| `PPROT` drives a reduction-XOR into an unused net | Keeps `verilator -Wall` lint clean without a waiver. It has no functional effect. |
| No parameters | Fixed 12-bit/32-bit map. Generalising it is out of scope for v1. |

Out of scope for v1: AXI bridging, FPGA deployment, DMA, formal proofs, multiple peripherals, UVM RAL.
