# QCTL 接口及版本
0–207 为 MEM；208–211 LOAD，212–215 DEQUANT，216–219 COMPUTE，220–223 PARAM_LOAD，224–227 BACKEND。每类内序号=半球×2+本地 MXM。以 active 位、scheduler_enable、queue-local cycle 控制实际发射口，不改 wave 的物理时钟。未配置队列沿用全局日历。
控制记录 96 位：cycle[31:0]、opcode[35:32]、operand[95:64]；3 SYNC、4 NOTIFY、7 WAIT_EVENT、8 MEM_PACKET。逻辑目录全机 512，单队列最多16。一个输入接受 partition 或一个 record；区域队列由 Relay 分配，端点直读本区域已装入的 head，非旧共享池每拍一次仲裁返回；分区聚集、PRIME 完成以及动态供给要重测。区域实现容量按最大18个队列×16分配，并非物理面积估计。
相位事件在同一个有界缓冲中匹配 generation/tag/参与 mask，无分支转发延迟地给所有已到 WAIT 的目标共同生效；回执保留当时设备边沿到 ACK。未配目标、空 mask、未来代属于非法输入。收到旧代合法事件不让同 tag 的新任务放行。读端可检查后继是否同逻辑拍，避免在尚有同拍控制记录时超前走钟。
软件 220 版保留原编号，上8位由**设备驱动**显式零扩展。不将旧二进制 overlay 到 228 位信号；若不能辨认能力版本则拒绝新增 kind。当前没有生产软件能力协商或新增两类 partition 的端到端证明。
