# Pre-distributed test roots: preserved, not product inputs

The 14 SV files here retain the exact assertions of their respective Git
objects. They are not compiled with today's lpu_top. Static verification:

~~~powershell
python -B sim/legacy/check_frozen.py --out D:/LPU-scratch/frozen-new.json
~~~

This checks saved test text against Git and binds the original sources in
memory. No current RTL is mixed in; no simulation is claimed by that check.
The program_load roots use ef00bda18403b7169b0a7ea2236f09b5f1fafc05
(sim/filelist_program_integrated.f). The tb roots use
cd891065618d9431a635337f82e872da3b9d3d7b (RTL entries in sim/filelist.f).
Keep those Git objects available. Historical VCS and image launchers must not
silently pass against an unrelated interface. Do not revive host injection.

## Assertion mapping and limits

|Original stem(s), without _tb|Current executable checks|Historical coverage retained here|
|---|---|---|
|peer_pair_system|dist_system_tb: different node patterns, delayed RX/backpressure, stable TX, added one transfer/credit per lane, compare TX/RX bytes, each tile exactly once and in order, CQ after last commit, W5 exclusion, W19 data, both directions|v41 image parsing, direct W19 replay and original CASE 50–56 timing are not the new ABI|
|shared_dma_system|dist_system_tb: DDR write/readback, sixteen D ports, CQ, poison drain; ddata_tb: tagged responses, AXI stalls, windows, failures; dist_control_tb: queue/credit|old shared arbitration, host admission, CASE-specific error injections|
|program_system|native_chain_tb: actual loader issue payload, mask and FU results; dist_system_tb: prime, WAIT ordering and poison; QCTL positive/negative suites|old command RAM, manual schedule collision and scale-page stimuli|
|lpu_smoke, lpu_mem_stream|dist_system_tb and dist_cells_tb: bounded run, bidirectional cells and non-interference|legacy run counter, host addresses|
|lpu_mxm_accumulator, lpu_mxm_block8, lpu_mxm_column, lpu_mxm_int8_dequant, lpu_mxm_vector|native_chain_tb: five queues, command checks, per-tile arithmetic, opposite SRF and fault checks|old CModel golden arrays, exact INT8, block geometry and host readout|
|lpu_vxm_fp16, lpu_vxm_fp32_arithmetic, lpu_vxm_int8|native_chain_tb: issue timing and VXM lane results; vxm linear_fixed tests cover coefficient math|not every old datatype/opcode vector is replayed|
|lpu_smollm2_ffn|native_chain_tb covers component ordering and results only|no claim of full FFN equivalence from a small chain|

See [DMA assertion migration](../dist/MIGRATION.md). Do not delete these
historical checks on the strength of partial functional overlap. Use
sim/dist/run.py system, sim/peer_c2c/run.py, sim/dist/qctl_run.py and
sim/program_load/run_fu_chain.ps1 for the current product. For the old
direct-host vectors, retrieve the matching frozen scripts and inputs from
the same revision; run only through the machine-wide scheduler.
