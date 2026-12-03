# 从外部描述符到 Local iMEM
Host 写入命令 RAM，DDR 存程序有效字节，不从 DDR 再取一份描述符表。命令含 64 位 DDR 字节地址、字节数、位宽格式、目标、global_queue_id、编码类、17 位 iMEM **字号**、first/last、expected_word_count。12 B/16 B 连续组装；AXI beat、32 B 程序包、iMEM word 是三个计量单位。合法两侧复制须各自提交。数据 DMA 不经过这条 Relay。
|外部 kind / encoding|物理 kind / 含义|区分|
|---|---|---|
|0 / Macro96|0，MEM bank|每半球 0–103；以真实 SRAM 写入计数。|
|1,2,3 / Macro128|1,2,3，MXM weight/dequant/compute|实例与流分别选；不是 QCTL ID。|
|7,8 / Macro128|7,8，PARAM/BACKEND|内部旧别名12/13不向 Host 发布。|
|7–11 / Native128|1,7,2,3,8|两字 payload+cycle/aux；整队选一种编码，不与 macro 混写。|
|4 / Macro96|4，中央八路顺序 VXM|East 唯一实际端；区别于 native VXM calendar。|
|5,6 / Native128|5,6，SXM transpose/permute|按两字事件装入，不解释成 FIFO96。|
|8/9 和配套0 / Native96|独立 Peer iMEM|endpoint-first；kind15 是内部别名，绝非外部通用地址。|
传输内部记录保留 13 位物理位置（半球/4-bit kind/8-bit index）和 2 位编码类；scope 独立。同编号在不同编码空间不互相覆盖。产品旧描述符存留；线上的记录只有一位 WRITE=0、PRIME=1，无旧宽度物理端口。一个旧主机若直接驱动裸 RTL 3-bit record 不能靠 Verilog 截断对接。
