"""Reviewed paths. Each row is a signal path, not an instance list. @ denotes a port
or local logic (never a module). A reverse label after / is a separate channel."""
PAGES = []
def page(key, title, group, scope, note, *rows):
    PAGES.append(dict(key=key,title=title,group=group,scope=scope.split(),note=note,rows=rows))
def row(title, *path): return (title, path)
TOP='lpu_top'
PC='u_program_control'; PA='u_program_axi_read'; AX='u_shared'; DA='u_data'
EX='u_expert'; WS='u_weight_schedule'; PE='u_peer_subsystem'; FU='u_fu_subsystems'
RT='u_transport_native_router'; WA='u_transport_wave_arbiter'; CT='u_transport_control'; AD='u_transport_context_admission'; EP='u_epoch'
BUS='@AXI 主接口|m_axi_*'; HOST='@主机命令|program_command_write_*'
page('top','LPU 顶层 · 从 Host 到执行阵列','总览',TOP+' lpu_fu_subsystem_cluster','原生执行路径；直接实例与区域前端分层绘制。')
page('ddr','外部存储边界','边界与 AXI',TOP+' lpu_dma_shared_axi','RTL 核对终点是 m_axi_* 引脚；外部可能连接 DRAM 控制器、互连或测试平台，源码未确认其实现。',
 row('读事务',AX,'m_axi_ar*',BUS,'地址请求', '@外部读服务|实现未指定'),
 row('读返回','@外部读服务|实现未指定','读数据',BUS,'m_axi_r*',AX),
 row('写事务及应答',AX,'AW · W/B',BUS,'写地址与载荷/写响应','@外部写服务|实现未指定'))
page('axi','共享 AXI · 两类请求与返回','边界与 AXI',TOP+' lpu_dma_shared_axi','程序侧与数据侧共用外部主接口；数据读返回按接收顺序交付。C2C 是另一组 peer_* 端口，不是这个 AXI 的串接桥。',
 row('程序读 · ID 0',PA,'pv · pa/prv · pd',AX,'AR/R',BUS),
 row('数据读请求',DA,'dv · da · dl',AX,'非零 ID · AR',BUS),
 row('数据读返回',BUS,'RID · RDATA','u_returns','ordered · payload',DA),
 row('数据写与应答',DA,'AW · W/B',AX,'AW · W/B',BUS))
page('load','程序装载与东西分发','程序与控制','lpu_program_control_system lpu_program_load_subsystem lpu_program_load_path','装载事务同时携带配置与读命令；两个输入在重组器汇合。写入目标和提交确认是不同方向。',
 row('命令与格式','u_loader','load txn','u_config_fifo','config_dequeue_*','u_reassembler'),
 row('取数与成字','u_instruction_dma','reasm_rsp_*','u_reassembler','word_fifo_enqueue_*','u_word_fifo'),
 row('正常字流与提交','u_word_fifo','load_word_*','u_distributor','分发写入','@东西端点|endpoint_load_*'),
 row('东侧写入记账','@东侧写入握手|east_bus_fire','记录已接受 WRITE','u_east_commit_fifo','east_commit_expected_valid','@核对东侧提交|east_commit_valid_i'),
 row('西侧写入记账','@西侧写入握手|west_bus_fire','记录已接受 WRITE','u_west_commit_fifo','west_commit_expected_valid','@核对西侧提交|west_commit_valid_i'),
 row('PRIME 旁路','u_loader','PRIME','u_prime_fifo','仲裁输入','u_distributor'))
page('idma','指令 DMA · 请求记账与响应缓冲','程序与控制','lpu_instruction_dma lpu_program_load_path','ID FIFO 保存已接受的命令标识；响应 FIFO 缓存实际返回的数据。ID 路不承载指令数据。',
 row('发起读取','@装载控制|ctrl_dma_cmd_*','握手后发出','@有序读接口|ddr_read_req_*'),
 row('跟踪未完成命令','@命令接受|ctrl_dma_cmd_fire','ctrl_dma_cmd_id_i','u_outstanding_id_fifo','outstanding_head_id','@响应 ID 核对|本地控制逻辑'),
 row('回送重组器','@读响应|ddr_read_rsp_*','response_enqueue_data','u_response_fifo','reasm_rsp_*','u_reassembler'))
page('qctl','QCTL · 分区装载与事件唤醒','程序与控制','lpu_qctl_global_subsystem','ENABLE_QCTL 时生成。分区记录走 QCTL 自己的中继链；事件按目标队列送达，不经过程序分发 Relay。',
 row('东侧记录','u_load_manager','relay_packet_*','u_east_relay_chain','store_head_*','endpoint'),
 row('西侧记录','u_load_manager','relay_packet_*','u_west_relay_chain','store_head_*','endpoint'),
 row('事件与等待','@事件输入|event_valid_i','tag · mask','u_generation_events','fire[q]/wait · wait_tag','endpoint'))
page('data','数据 DMA · 读入、写出与长度检查','DMA 与 Transport','lpu_dma_data_channel','load 和 store 的数据通道相反；lengths 只记 burst 长度。索引读取不把索引表项放进 rx。',
 row('LOAD · 外存到片内','@AXI 读返回|rdata','有效数据拍','rx','rx_data','@原生 MEM 写|mem_req · mem_data'),
 row('STORE · 片内到外存','@原生 MEM 返回|mem_ret · mem_q','mem_q','tx','wdata','@AXI 写数据|wvalid · wdata'),
 row('读拍序校验','@读地址接受|arfire','arlen','lengths','expected_len','@末拍核对|last_expected'))
page('weights','专家权重 · 查表、调度与窗口','DMA 与 Transport',TOP+' lpu_dma_expert_loader lpu_dma_weight_schedule_port','ENABLE_STATIC_WEIGHTS 控制静态权重功能；专家表、状态机和 grant 门控是模块内逻辑，不是额外的 RTL 实例。',
 row('专家描述符','@配置与任务|word_i · task_valid_i','表项 / 任务'.replace(' / ',' · '),EX,'ex_cmd → issue_cmd',WS),
 row('后台数据通道',WS,'sc_valid · sc_*',DA,'mem_req · bank',WS),
 row('原生访问窗口','@租约与时窗|cycle · epoch · bank','窗口匹配','window_check','grant','@授权后请求|native_req_o'))
page('peer','Peer · 主机与程序两条通路','DMA 与 Transport','lpu_peer_subsystem','ENABLE_PEER=1 时生成两条路径；裸 lpu_top 默认关闭。外部链路只确认 TX/RX/credit 端口，不假定存在外部适配器。',
 row('主机事务','@主机入口|peer_cmd_valid_i','send · bank · row','u_peer','peer_req/peer_return','@Native 路由|host 通路'),
 row('程序事务','@东侧程序装载|PEER_IMEM','96-bit word','u_program','ip_req/program_return','@Native 路由|program 通路'),
 row('收发链路','@两路发送选择|host / program','peer_tx_valid_o','@链路引脚|peer_tx_* · peer_rx_*','peer_rx_valid_i','@接收选择|host / program'))
page('transport','Transport · 准入、仲裁与路由','DMA 与 Transport',TOP+' lpu_transport_control lpu_transport_native_router lpu_transport_wave_arbiter lpu_transport_context_admission','四个框均为顶层并列实例。WAVE = ENABLE_PEER && TRANSPORT_WAVE；仲裁状态仅在相应模式下有意义。',
 row('上下文准入',AD,'give_peer · data_slot',CT,'data_enable',DA),
 row('主机 Peer 准入',AD,'permit',PE,'peer_req',RT),
 row('选择与反馈',RT,'native_req · bus_ready',WA,'pick · wave_live',RT),
 row('共享片内端口',RT,'route_req · route_data/native_ret · native_err',FU))
page('epoch','Epoch · 装载、启动与取消','程序与控制',TOP+' lpu_program_epoch_control','u_epoch 是叶模块。load_fire、start_fire 和 drain 条件由顶层组合；没有单独的“复位控制器”子实例。',
 row('输入事件',PC,'load_complete · start_ack',EP,'admit_epoch',CT),
 row('取消读事务','@主机取消 / 重置|program_cancel_valid_i · program_reset_i','cancel · reload',EP,'cancel_transport',PA),
 row('排空与重装',FU,'endpoint_execution_drained',EP,'reload_ack',PC))
page('cluster','FU 集群 · 装载网络与双向流','执行集群','lpu_fu_subsystem_cluster','半球索引 h=0 东、h=1 西；大框只表示逻辑通路。QCTL 独立生成，不能把两类 Relay 合成一条链。',
 row('程序分发','@集群装载口|endpoint_load_*','区域选择','u_relay','目标端口','@本地指令入口|MEM / SXM / MXM'),
 row('原生矩阵队列','u_issue_frontend','enqueue · launch','@原生 MXM|g_native.u_execution'),
 row('SXM 本地时序','u_calendar','launch · word_q','u_sxm_subsystem'),
 row('片内数据流','u_vxm_subsystem','east_to_mem/mem_to_vxm_west','u_mem_subsystem','mem_east/sxm_west','u_sxm_subsystem','sxm_east/mxm_west','@原生 MXM|g_native.u_execution'),
 row('DMA 与队列控制','@Native MEM|dma_req_i','dma 请求/读返回','u_mem_subsystem'),
 row('独立事件网络','@集群 QCTL 口|qctl_event_*','事件 / 分区'.replace(' / ',' · '),'u_qctl_fabric'))
for side,region,h in [('west','西',1),('east','东',0)]:
    grp=region+'半球'
    page(side+'-mem',region+'侧 MEM · iMEM、DMA 与 SRAM 通路',grp,'lpu_fu_subsystem_cluster lpu_mem_subsystem','h='+str(h)+'；原生 MEM 路径。执行命令与 DMA wave 合并到 bank 入口；写入、执行与数据返回分开。',
     row('本地指令','@区域分发|bank_data_i','写入 / PRIME'.replace(' / ',' · '),'u_frontend','local_issue_*','@Bank 发射选择|bank_valid · bank_inst'),
     row('DMA 进入片内','@集群 DMA 口|dma_req_i','请求与载荷','u_mem_wave','wave_valid · data','u_native_mem'),
     row('读回与边界','u_native_mem','ev · ed','u_mem_wave','DMA 返回','@集群返回|dma_ret_o · dma_rdata_o'))
    page(side+'-sxm',region+'侧 SXM · 双向流与执行核',grp,'lpu_fu_subsystem_cluster lpu_sxm_subsystem','h='+str(h)+'；ENABLE_SXM_VXM_EXECUTION 打开时的执行路径。边界按选中的流读取，执行核返回 consume 或写入数据。',
     row('向外流','@来自 MEM|east_inner_*','east valid · data','boundary','east_outer_*','@送往 MXM|sxm_east_*'),
     row('向内流','@来自 MXM|west_outer_*','west valid · data','boundary','west_inner_*','@送往 MEM|sxm_west_*'),
     row('执行与回写','@指令发射|ctrl_issue_i · exec_issue_i','操作 · 上下文','u_execution','take · wv · wd/rv · rd','boundary'))
    page(side+'-mxm',region+'侧 MXM · 原生矩阵通路',grp,'lpu_fu_subsystem_cluster lpu_mxm_native_stream lpu_mxm_core','h='+str(h)+'；LEGACY_MXM=0 且 local_mxm_gen < ACTIVE_MXMS。下排三个实例在 u_core 内，不把兼容实现算作并行硬件。',
     row('五路发射','u_issue_frontend','enqueue · launch','@原生包装|g_native.u_execution','payload · launch','u_core'),
     row('部分和到结果','u_frontend','partial_*','u_result_return','returned_*','u_backend'),
     row('流接口','@SXM 边界|sxm_east_*','east_valid_i','@原生包装|g_native.u_execution','west_valid_o','@向 SXM 合流|local_mxm_west_*'))
page('vxm','中央 VXM · 配置、执行与流返回','中央执行','lpu_fu_subsystem_cluster lpu_vxm_subsystem','使用产品 filelist 中的 ICU/VXM 定义。按队列载入配置；有配置的顺序执行路径与 compat_issue 旁路不同。',
 row('按队列装载','u_frontend','dispatch_valid','u_config_fifo','native_local · count','@配置组包|bundle_local · bundle_count'),
 row('顺序执行','@配置组包|command_fire','bundle_*','u_instruction_controller','execute_valid','u_execution'),
 row('数据面','@两侧 MEM|mem_to_vxm_west_*','west_from_mem_*','u_execution','east_to_mem_*','@MEM 返回口|east_to_mem_*'))

