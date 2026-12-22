# Fixed-peer product regression · distributed AXI

Use Vivado 2023.2 on PATH and a fresh directory under D:/LPU-scratch.
The shared admission gate and content-keyed snapshot runner are mandatory.

~~~powershell
python -B sim/peer_c2c/run.py --suite t5 --bytes 32 --out D:/LPU-scratch/pair-new
~~~

16/32 select two/four tiles. t4 selects a single looped product, t5 two
real tops. Both use dist_system_tb with fixed SR30/31 transfers, late RX,
independent data patterns, per-tile commits, readback, W19 consumer and W5
exclusion. dma selects ddata_tb. These tests do not accept v41 containers.
See [preserved checks and gaps](../legacy/README.md).

## Historical v41 only — do not run the following against this tree
The original launcher and images are available at ef00bda18403b7169b0a7ea2236f09b5f1fafc05.
From the VMODEL root with Vivado 2023.2 on PATH (Windows), choose a fresh output directory:
```
python sim/peer_c2c/run.py --suite t4 --bytes 32 --out C:/temp/peer-t4-32
python sim/peer_c2c/run.py --suite t5 --bytes 32 --out C:/temp/peer-t5-32
python sim/peer_c2c/run.py --suite dma --bytes 32 --out C:/temp/peer-dma-32
```
Use 16 for the mixed16 geometry. The T4 suite includes the decoded-host T3 regression (40/41), native loader path (42), and invalid-image cases (43–49). T5 runs two complete product tops: receiver-first (50), armed late START (51), independent link stall (52), combined stalls (53), refusal of late or stale authorization (54/55), and reverse direction (56). Each node has private DDR. This is not a PHY or multi-chip compute test.

The small synthetic v41 containers in fixtures are the actual regression images. The matching .hex files are physical iMEM bytes; .queues / queues.txt contain the original kind, queue index, source DDR byte address and byte count from the runtime physicalizer. No weights or SOFTWARE implementation are included. The TB loads those bytes over its real Program DMA path. Endpoint actions and MEM row/SR selectors are not TB commands. A's TX retire acknowledges a link handshake, not B's SRAM commit. See each case log for credit, last leaf write and consumer first read.
