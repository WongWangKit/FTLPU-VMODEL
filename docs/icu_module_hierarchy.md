# ICU Module Instantiation Hierarchy

## Product hierarchy (mixed16 / mixed32)

```text
lpu_top
  gen_hemisphere[0].u_half  (east)    gen_hemisphere[1].u_half  (west)
    u_relay                            u_relay
    MEM bank iMEM / issue → MEM/SRF    MEM bank iMEM / issue → MEM/SRF
    SXM T/P issue → FIFO execution     SXM T/P issue → FIFO execution
    MXM issue → native MXM ×1 or ×2    MXM issue → native MXM ×1 or ×2
  gen_vxm_execution: east program ingress → RAW96 or compat frontend → central VXM
  global QCTL: same-phase release to the original queue IDs on both sides
  u_execution_control: one START and schedule counter; drains both sides and central VXM
  program control, shared AXI, data DMA, transport, weight/expert and Peer remain global
```

The two halves are instances of the same [module](../rtl/core/lpu_hemisphere.sv);
[top wiring](../rtl/lpu_top.sv) owns inter-half streams, shared resources and the
[execution controller](../rtl/core/lpu_execution_control.sv). The east VXM ingress
does not imply a second VXM on the west. The local FIFO SXM uses the
[T/P contract](SXM_FIFO_MEM.md).

## Archived ICU design tree (prior to the product integration)

The following tree records an earlier ICU organization; it is not the current product filelist.

The `datapath` entries are placeholders. The corresponding FU datapath organization and
interfaces are not treated as final in this document.

```text
lpu_top
|
+-- lpu_program_load_system
|   |
|   +-- lpu_program_load_controller
|   |
|   +-- lpu_program_load_path
|   |   |
|   |   +-- lpu_program_load_config_fifo
|   |   |   +-- lpu_fifo
|   |   |
|   |   +-- lpu_instruction_dma
|   |   |   +-- lpu_fifo x2
|   |   |
|   |   +-- lpu_program_load_reassembler
|   |   |
|   |   +-- lpu_program_load_word_fifo
|   |       +-- lpu_fifo
|   |
|   +-- lpu_fifo                         (PRIME FIFO)
|
+-- lpu_program_distribute_system
|   |
|   +-- lpu_program_distributor
|   |   +-- lpu_program_distribute_elastic_stage
|   |       +-- lpu_fifo
|   |
|   +-- lpu_program_distribute_relay_chain x2
|       +-- lpu_program_distribute_relay x RELAY_COUNT
|
+-- lpu_fu_subsystem_cluster
    |
    +-- lpu_qctl_global_subsystem         (optional)
    |   |
    |   +-- lpu_qctl_load_manager
    |   +-- lpu_qctl_relay_chain x2
    |   |   +-- lpu_qctl_relay x RELAY_COUNT
    |   +-- lpu_qctl_event_buffer
    |   +-- lpu_qctl_fabric
    |
    +-- per Hemisphere x2
    |   |
    |   +-- lpu_mem_subsystem             (one per Hemisphere)
    |   |   |
    |   |   +-- instruction / ICU
    |   |   |   |
    |   |   |   +-- lpu_qctl_endpoint x MEM_BANKS_PER_HEMISPHERE
    |   |   |   |   +-- lpu_qctl_controller
    |   |   |   |
    |   |   |   +-- lpu_mem_local_imem_frontend x MEM_BANKS_PER_HEMISPHERE
    |   |   |       |
    |   |   |       +-- lpu_mem_local_imem
    |   |   |       |   +-- lpu_sram
    |   |   |       |   +-- lpu_fifo
    |   |   |       |
    |   |   |       +-- lpu_mem_imem_fetch
    |   |   |       |
    |   |   |       +-- lpu_mem_macro_frontend
    |   |   |           +-- lpu_fifo x2
    |   |   |           +-- lpu_mem_macro_decoder
    |   |   |           +-- lpu_mem_macro_scheduler
    |   |   |
    |   |   +-- datapath                  (placeholder)
    |   |
    |   +-- lpu_sxm_subsystem             (one per enabled Hemisphere)
    |   |   +-- lpu_sxm_local_imem_frontend x2 (T: LocalTranspose; P: Rotate)
    |   |   |   +-- lpu_sxm_local_imem -> lpu_sram (96-bit, two-cycle read)
    |   |   |   +-- lpu_sxm_imem_fetch
    |   |   |   +-- lpu_sxm_macro_frontend
    |   |   |       +-- word FIFO -> lpu_sxm_macro_decoder -> context FIFO
    |   |   |       +-- lpu_sxm_macro_scheduler + lpu_program_prime_window
    |   |   +-- lpu_sxm_fifo_execution    (single transpose array / cyclic rotate)
    |   |
    |   +-- lpu_mxm_subsystem x2          (two per Hemisphere)
    |       |
    |       +-- instruction / ICU
    |       |   |
    |       |   +-- lpu_qctl_endpoint x MXM_QUEUE_COUNT
    |       |   |   +-- lpu_qctl_controller
    |       |   |
    |       |   +-- lpu_mxm_local_imem_frontend x MXM_QUEUE_COUNT
    |       |       |
    |       |       +-- lpu_mxm_local_imem
    |       |       |   +-- lpu_sram
    |       |       |   +-- lpu_fifo
    |       |       |
    |       |       +-- lpu_mxm_imem_fetch
    |       |       |
    |       |       +-- lpu_mxm_macro_frontend
    |       |           +-- lpu_fifo x2
    |       |           +-- lpu_mxm_macro_decoder_core
    |       |           +-- lpu_mxm_macro_scheduler_core
    |       |
    |       +-- datapath                  (placeholder)
    |
    +-- lpu_vxm_subsystem                 (one global instance)
        |
        +-- instruction / ICU
        |   |
        |   +-- per VXM Queue x8
        |   |   |
        |   |   +-- lpu_vxm_local_imem_frontend
        |   |   |   +-- lpu_mem_local_imem
        |   |   |   +-- lpu_mem_imem_fetch
        |   |   |   +-- lpu_fifo x2
        |   |   |   +-- lpu_vxm_sequential_decoder
        |   |   |
        |   |   +-- lpu_fifo              (configuration FIFO)
        |   |   +-- lpu_vxm_sequential_decoder
        |   |
        |   +-- lpu_vxm_instruction_controller
        |
        +-- datapath                      (placeholder)
```

## Notes

- Solid tree branches mean that the parent module instantiates the child module.
- `lpu_program_load_system`, `lpu_program_distribute_system`, and
  `lpu_fu_subsystem_cluster` are sibling instances under `lpu_top`.
- QCTL global logic communicates with the local QCTL endpoints inside MEM and MXM,
  but does not instantiate those endpoints.
- Package files such as `*_pkg.sv` and the source manifest `filelist_icu.f` are not
  shown because they are compiled or imported rather than instantiated.
