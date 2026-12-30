# Coverage report

Source: `build/regress/merged_coverage.dat` (merged over every regression run).

## Functional coverage (v1 goal: all planned bins hit)

Mechanism: native SystemVerilog covergroups + SVA cover property (Verilator --coverage-user), merged over all regression runs.

**84/84 bins hit** — gaps: none

### cg_b2b

| Bin | Hits |
|---|---|
| `cp.rd_rd` | 350 |
| `cp.rd_wr` | 347 |
| `cp.wr_rd` | 361 |
| `cp.wr_wr` | 331 |

### cg_irq

| Bin | Hits |
|---|---|
| `cp.auto[IRQ_EVT_CAPTURED_MASKED]` | 358 |
| `cp.auto[IRQ_EVT_CAPTURED_UNMASKED]` | 207 |
| `cp.auto[IRQ_EVT_CAPTURE_DISABLED]` | 601 |
| `cp.auto[IRQ_EVT_ON_CTRL_DISABLE]` | 4 |
| `cp.auto[IRQ_EVT_ON_CTRL_ENABLE]` | 3 |
| `cp.auto[IRQ_EVT_W1C_COLLISION]` | 5 |
| `cp.auto[IRQ_EVT_WHILE_PENDING]` | 525 |
| `cp.auto[IRQ_PIN_HIGH]` | 2447 |
| `cp.auto[IRQ_STATUS_READ_IRQ]` | 56 |
| `cp.auto[IRQ_ST_READ_PENDING]` | 102 |
| `cp.auto[IRQ_UNMASK_PENDING]` | 18 |
| `cp.auto[IRQ_W1C_CLEAR]` | 29 |
| `cp.auto[IRQ_W1C_DATA0]` | 24 |
| `cp.auto[IRQ_W1C_STRB0_OFF]` | 22 |

### cg_outcome

| Bin | Hits |
|---|---|
| `cp.auto[OUT_ALIAS_RD_ERR]` | 76 |
| `cp.auto[OUT_ALIAS_WR_ERR]` | 82 |
| `cp.auto[OUT_OK_READ]` | 922 |
| `cp.auto[OUT_OK_WRITE]` | 668 |
| `cp.auto[OUT_RO_WRITE_REJECTED]` | 174 |
| `cp.auto[OUT_UNALIGNED_RD_ERR]` | 74 |
| `cp.auto[OUT_UNALIGNED_WR_ERR]` | 79 |
| `cp.auto[OUT_UNMAPPED_RD_ERR]` | 63 |
| `cp.auto[OUT_UNMAPPED_WR_ERR]` | 75 |

### cg_reset

| Bin | Hits |
|---|---|
| `cp.idle` | 1 |
| `cp.setup` | 1 |
| `cp.stalled_access` | 1 |

### cg_strb

| Bin | Hits |
|---|---|
| `cp.mask[0]` | 17 |
| `cp.mask[10]` | 12 |
| `cp.mask[11]` | 9 |
| `cp.mask[12]` | 13 |
| `cp.mask[13]` | 10 |
| `cp.mask[14]` | 9 |
| `cp.mask[15]` | 37 |
| `cp.mask[1]` | 8 |
| `cp.mask[2]` | 12 |
| `cp.mask[3]` | 12 |
| `cp.mask[4]` | 7 |
| `cp.mask[5]` | 6 |
| `cp.mask[6]` | 11 |
| `cp.mask[7]` | 16 |
| `cp.mask[8]` | 9 |
| `cp.mask[9]` | 11 |

### cg_xfer

| Bin | Hits |
|---|---|
| `cp_cls.auto[ACLS_ALIAS]` | 158 |
| `cp_cls.auto[ACLS_CTRL]` | 326 |
| `cp_cls.auto[ACLS_DATA]` | 384 |
| `cp_cls.auto[ACLS_IRQ_EN]` | 329 |
| `cp_cls.auto[ACLS_IRQ_ST]` | 350 |
| `cp_cls.auto[ACLS_STATUS]` | 375 |
| `cp_cls.auto[ACLS_UNALIGNED]` | 153 |
| `cp_cls.auto[ACLS_UNMAPPED]` | 138 |
| `cp_op.rd` | 1135 |
| `cp_op.wr` | 1078 |
| `cp_waits.w0` | 655 |
| `cp_waits.w1` | 1174 |
| `cp_waits.w2` | 384 |
| `x_op_cls.<rd,auto[ACLS_ALIAS]>` | 76 |
| `x_op_cls.<rd,auto[ACLS_CTRL]>` | 174 |
| `x_op_cls.<rd,auto[ACLS_DATA]>` | 185 |
| `x_op_cls.<rd,auto[ACLS_IRQ_EN]>` | 183 |
| `x_op_cls.<rd,auto[ACLS_IRQ_ST]>` | 179 |
| `x_op_cls.<rd,auto[ACLS_STATUS]>` | 201 |
| `x_op_cls.<rd,auto[ACLS_UNALIGNED]>` | 74 |
| `x_op_cls.<rd,auto[ACLS_UNMAPPED]>` | 63 |
| `x_op_cls.<wr,auto[ACLS_ALIAS]>` | 82 |
| `x_op_cls.<wr,auto[ACLS_CTRL]>` | 152 |
| `x_op_cls.<wr,auto[ACLS_DATA]>` | 199 |
| `x_op_cls.<wr,auto[ACLS_IRQ_EN]>` | 146 |
| `x_op_cls.<wr,auto[ACLS_IRQ_ST]>` | 171 |
| `x_op_cls.<wr,auto[ACLS_STATUS]>` | 174 |
| `x_op_cls.<wr,auto[ACLS_UNALIGNED]>` | 79 |
| `x_op_cls.<wr,auto[ACLS_UNMAPPED]>` | 75 |

### sva_cover

| Bin | Hits |
|---|---|
| `COV_B2B` | 1390 |
| `COV_DATA_CHANGE` | 181 |
| `COV_DATA_WRITE` | 162 |
| `COV_DONE_ERR` | 623 |
| `COV_DONE_READ` | 1135 |
| `COV_EVENT_W1C` | 5 |
| `COV_IN_RESET` | 73 |
| `COV_SETUP` | 2214 |
| `COV_STALL` | 1943 |

## RTL code coverage (informational, separate from the functional goal)

Mechanism: Verilator --coverage-line --coverage-toggle, rtl/ only (tb/ and third_party/ excluded via scripts/coverage.vlt).

- line: 34/34 points (100.0%)
- toggle: 352/352 points (100.0%)
