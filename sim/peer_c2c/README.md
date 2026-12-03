# Fixed-peer product regression
From the VMODEL root with Vivado 2023.2 on PATH (Windows), choose a fresh output directory:
```
python sim/peer_c2c/run.py --suite t4 --bytes 32 --out C:/temp/peer-t4-32
python sim/peer_c2c/run.py --suite t5 --bytes 32 --out C:/temp/peer-t5-32
python sim/peer_c2c/run.py --suite dma --bytes 32 --out C:/temp/peer-dma-32
```
Use 16 for the mixed16 geometry. The T4 suite includes the decoded-host T3 regression (40/41), native loader path (42), and invalid-image cases (43–49). T5 runs two complete product tops: receiver-first (50), armed late START (51), independent link stall (52), combined stalls (53), refusal of late or stale authorization (54/55), and reverse direction (56). Each node has private DDR. This is not a PHY or multi-chip compute test.

The small synthetic v41 containers in fixtures are the actual regression images. The matching .hex files are physical iMEM bytes; .queues / queues.txt contain the original kind, queue index, source DDR byte address and byte count from the runtime physicalizer. No weights or SOFTWARE implementation are included. The TB loads those bytes over its real Program DMA path. Endpoint actions and MEM row/SR selectors are not TB commands. A's TX retire acknowledges a link handshake, not B's SRAM commit. See each case log for credit, last leaf write and consumer first read.
