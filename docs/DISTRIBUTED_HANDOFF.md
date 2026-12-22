# Fixed distributed transport — software and verification boundary

The product manifest is rtl/filelist_product.f. Keep the existing descriptor
ABI and the four ordered I clients. There is no MIU mode switch. The miu_*
pin names are retained. The two sim flat filelists are generated mirrors.

* Topology: lpu_dma_topology_pkg::fixed_sr. On **each** hemisphere D0..5
  use SR24..29, D6..7 use SR18..19 and P0..1 use SR30..31. These are DMA
  injection points, not dedicated registers. Preserve legal internal users;
  schedule collision-free windows, including skew and last tile. Never infer
  destination SR from Peer lane. In dist_system_tb the lane-5 transfer uses
  the fixed Peer tap; W19 is the later MEM consumer, not a new DMA port.
* Loader: four ordered paths and seven relay levels per path, with a central
  VXM bypass. Do not submit obsolete single-AXI host command sequences.
* Credit: bind generation, destination and producer before use. Budget at
  most 16 notifications per bound source in a generation. A stopped target
  may withhold credit. Peer reserves at start. TX completion, RX credit,
  last tile commit, RX completion and downstream consumption are distinct.
  A page release is subject to the reader and credit checks of that page.
* Packet: see [QCTL](../sim/dist/QCTL.md). Configure QID/ordinal at 0x4180,
  two little-endian Raw96 words at 0x4184..0x4198, commit at 0x419c and
  release the matching vector/tag at 0x41a0. The physical receipt comes
  from lpu_qctl_mem_transport. The old qctl_mem_packet_retired_i pin cannot
  substitute for execution. Do not reconstruct that shortcut in a driver.
* Shared FIFO source and RECIP/RSQRT helper extraction change no descriptor,
  queue depth, rounding operation, register address or software API. No
  SOFTWARE source change is required for those edits. External HDL manifests
  naming rtl/queue/lpu_queue_fifo.sv must select rtl/common/lpu_fifo.sv once
  and instantiate lpu_fifo. Use the product packages, not MIU typedef aliases.

[Native windows](../sim/dist/NATIVE.md) · [D-DMA](../sim/dist/DATA.md) ·
[validation boundary](../sim/legacy/README.md).
