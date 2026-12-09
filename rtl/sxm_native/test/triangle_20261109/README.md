# Isolated LPU32 SXM experiment

- The historical source set is listed in `baseline.f` (paths relative to the VMODEL root). Six identical leaves are shared with `rtl/sxm_native/`. The single canonical `sxm_row_core` lives in `baseline/sxm_row_core.sv`: the original standalone simulation and synthesis scripts use that exact path.
- Two compatibility modules have logic differences. Their reference versions and their parent have the `sxm_20261109_` prefix. Build the historical full top as `sxm_20261109_compatible_core`, not `sxm_compatible_core`. To reproduce the original ten files byte-for-byte, use the historical Git revision `ef00bda`; do not use the current compatibility engine as a golden reference.
- `candidate/sxm_wide_queue.sv`: experimental replacement capture/storage/wide-P data path using the baseline column/row transpose indexing. TRI=0 is the fixed16 controlled experiment; TRI=1 is the 1/2/3/4-slot folded triangle. This is not the full baseline command/compatibility ABI and is not a product replacement.
- Actual source data stays in SXM. No MXM buffer is included, reused or charged. No second payload copy is made on block completion or P output.
- Existing full VECTOR_PERMUTE remains in the untouched product and baseline snapshot. Candidate vector smoke covers one-row packed forwarding/block routing, not the complete original arbitrary lane permutation/command behavior.

Scripts, cases, results, constraints, measurement definitions and limitations:

Local workspace-relative path: `learn/sxm_triangle_wide_20261109/README.md`
(outside the VMODEL Git repository; not included in a standalone clone).

Only the explicit experimental top is compiled; no production filelist is changed.
