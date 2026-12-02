# 三仓接口交接（未修改 CModel/SOFTWARE 生产代码）
|仓库/基线|实际位置|交接与验收|
|---|---|---|
|VMODEL integration|rtl/lpu_top.sv、rtl/program_load/、rtl/icu/icu_qctl/、rtl/integration/lpu_product_program_relay.sv|按 CONTRACT、PROGRAM_ABI_MAPPING 接 pin；Program AR/R 程序 ID0，真实目的 iMEM WRITE，依赖 PRIME，事件另带代次/phase；产品清单 rtl/filelist_product.f|
|CMODEL c49f6ac|include/ftlpu/system/icu.hpp 的 configure_queue_control_pool 与队列控制分派|**必须**在现有 MEM、MXM LOAD/DEQUANT/COMPUTE 外显式增加 PARAM_LOAD 与 BACKEND；保留前220编号、generation、原子 release、receipt 与真实执行/退休的独立时间。用同一九目标 WAIT 轨迹做 golden|
|CMODEL 同上|include/ftlpu/system/program_loader.hpp 的 begin_direct_program、WaitCommit/Prime/Ready/Draining|**建议**分开 DMA 完成、iMEM 提交、PRIME、首次 issue；区域传播建模为加载物理延迟，不改变 epoch 内编译日历。设备端 RELOAD 真正 drain 才复用。不要新增第二套 AXI|
|SOFTWARE 05ff535|runtime/src/runtime/binary.cpp 的 read_queue_controls/write_queue_controls；runtime/src/runtime/icu_program.cpp 的 validate_queue_index/prepare_program_images|QCTL v1 为 typed partition/record/event 记录，不是把一个 220-bit C struct 直接写文件；**必须**扩展 queue kind/index 的校验与目标能力、解析和 reader/writer roundtrip，旧版 mask 明确零扩展或拒绝；不原地改变旧字段边界|
|SOFTWARE 同上|runtime/src/runtime/c2c_weight_pager.cpp 的 lower_c2c_weight_page_to_icu；compiler/src/Target/CommandBinary.cpp 的 emit_compiled_mem_write_sync|增加新 queue kind 的 mask/lease 绑定与最终消费者覆盖；保留 bit1 使能和按 target 的 MEM 行宽；普通老目标无需重新编号。用真实编译旧镜像及新增两类目标的新镜像验证|
Loader 不从 AXI fetch descriptor table；按 scope 发 WRITE/PRIME，REFILL/SEAL 是命令；CLEAR/ABORT 改由 cancel/drain/reload。MXM 旧49-bit 与 count-free 的五目标不混作一种编码。SXM 现为两字 calendar；VXM Raw96 有独立格式。Peer 暂用 Native96 私有控制，不新增 Macro ISA。
验收次序：先做 220 旧镜像 reader/writer roundtrip 与越界拒绝，再做 228 能力发现及导出、两个新增目标的真实数值退休，最后同一份镜像核对 SRAM 提交→START→逐拍 issue/retire。上述跨仓产品变更未落地。
