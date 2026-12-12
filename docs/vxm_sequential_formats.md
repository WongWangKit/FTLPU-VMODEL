# VXM sequential instruction format mapping

The 96-bit local iMEM word retains the existing CModel compact ABI. No AXI,
DMA, execution-core, or instruction-word layout changes are required.

```
word = { reserved_zero[7:0], immediate_fp32[31:0], control[53:0], 2'b00 }
```

Relevant **control** fields (not absolute word positions):

| Field | Meaning |
| --- | --- |
| bit 10 | Arithmetic precision: 0 = FP16, 1 = FP32 |
| bits 12:11 | Output type: 0 = FP32, 1 = FP16, 2 = INT8, 3 = BF16 |
| bits 6:4 + bit 52 | LHS selector, low three bits + high bit |
| bits 9:7 + bit 53 | RHS selector, low three bits + high bit |
| selector 4 / 5 / 8 | Stream FP16 / BF16 / FP32 |
| selector 6 | Immediate, stored as IEEE FP32 in the instruction word |

## Supported mapping

| Arithmetic / output | Head stream formats | Native compute | Notes |
| --- | --- | --- | --- |
| FP16 / FP16 | FP16 | FP16 | Existing general arithmetic path |
| FP32 / FP32 | FP16, BF16, FP32 | FP32 | Independent LHS/RHS ingress formats |
| FP32 / BF16, **BYPASS only** | FP16, BF16, FP32 | BF16 | Separate conversion-only program; no accumulator update or feedback input |

The last row is a cast implemented using the native input converter. **It does
not authorize BF16 arithmetic in place of requested FP32 arithmetic.** General
FP32 arithmetic with BF16 output remains unsupported. A program needing this
combination must write its FP32 intermediate, then issue a separate all-BYPASS
conversion segment before a BF16 consumer (such as MXM).

INT8 output, scalar writes, and BF16/FP32 ingress into FP16 computation remain
unsupported. The pre-existing tightly checked two-stage NEG/BYPASS exception
is retained for compatibility; it is not a general output-conversion path.

## Bundle and stream rules

- Every participating queue agrees on chain size, compute dtype and repeat count.
- Only chain heads specify ingress dtypes. Internal queues use Previous,
  Original, Auxiliary or Immediate selectors, not stream formats. All active
  heads still agree on the one shared native ingress configuration.
- Native Global bits 9:8 select compute dtype: FP16=0, BF16=1, FP32=2.
  LHS bits 7:6 / 5:4 and RHS bits 3:2 / 1:0 select read width / dtype.
- FP32 native streams use **two consecutive 16-bit transfers on the same pair
  of byte streams**, low half then high half, on both input and output. Do not
  substitute four simultaneous byte streams. BF16/FP16 use one transfer.
- The sequential entry retains the existing left-to-right flow direction;
  this format change adds no direction bit or alternate instruction target.
- FP32 immediates preserve all 32 bits. BF16 conversion uses the existing
  round-to-nearest-even and flush-to-zero helper. Legacy FP16 immediate behavior
  is retained.

## Validation entry points

`sim/tb/icu/lpu_vxm_format_map_tb.sv` checks legal/supported separation, head
ingress fields, internal-stage formats, FP32 immediate preservation, BF16
rounding/FTZ and reserved-bit rejection.

The isolated experiment at
`learn/miu_layer_bandwidth_20261210/scripts/run.py` uses `--swiglu-probe` with
runtime `--swiglu-mode 0..4` for actual top-level DMA/iMEM/MEM/VXM checks. Modes
are FP16 SwiGLU, BF16-to-FP32 SwiGLU, FP32 SwiGLU, explicit FP32-to-BF16 cast,
and BF16 range/FP32 ADD respectively. Mode 5 additionally checks actual MEM
writeback, DMA feedback, conversion and a subsequent MXM projection. It is
still an integration prerequisite, not a complete model layer. Runtime modes share one elaborated
configuration. Test results must be taken from the experiment's retained logs;
these checks alone do not establish a complete FFN or ten-layer benchmark.
