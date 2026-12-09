# 缺陷单草稿 DEF-2026-12-09-1（待经理/设计侧确认后转正式单）

> **状态更新（2026-12-09 小豪）**：M6 侧根因（冷启动互锁）已按修复建议 A 修复，OPEN→**FIXED（根因域）**，
> 证据见 doc/defect_DEF-2026-12-09-1_m6_gcm_ctl_zero_bubble_sop_gating.md 修复记录 + sim/logs/console_fixproof_DEF-2026-12-09-1.log。
> 残余零输出系第二断点（D-2026-12-09-3 ADV-SOP 契约违例）；四组吞吐复测待 tb_tp_measure.sv:222 TB 编译缺陷修复后进行。

- **标题**：顶层 S_AXIS 输入 10 拍后永久反压、零输出——M7→M6 数据通路不消费（GCM 与旁路模式均复现）
- **提交**：小孙（仿真验证）｜日期：2026-12-09｜来源：TC-TP 吞吐实测（验证门首棒 D-2026-12-09-2）
- **环境**：10.10.30.100，VCS V-2023.12-SP1，TB=tb/feature/tb_tp_measure.sv（N=4 stride-3、AAD=16B、PKT_LEN=65536）
- **现象**：AXI-Lite 配置全部正常（VERSION=0001_0000 回读 OK、KEY0_W0 回读 01234567 OK、无 BRESP/RRESP 警告）；
  复位正常（rst_data_n=rst_cfg_n=1）。S_AXIS_ENC 连续激励下 DUT 仅接收 **10 拍**（=SKID 2+IN_FIFO 8，恰满）
  后 o_s_axis_enc_tready 永久拉低，M_AXIS_ENC/DEC 全程零输出、错误口零脉冲，50ms 仿真无恢复。
- **对照**：MODE=1 旁路直通（+TP_BYPASS，CTRL=0x5）**同样冻结** → 与密钥/IV/上下文装载无关，定位在
  M7 输入 FIFO→M6 消费链（M6 不再 pop）。
- **复现**：`./vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_PPS=2 +TP_BYPASS +TP_PHASES=A`（100% 复现，见
  sim/logs/20261209_tp_measure/tp_smoke_bypass.log 心跳 [HB] in_beats=10 恒定）。
- **影响**：TC-TP-1/1D/1F/2 四组 100G 吞吐实测全部被阻塞（无输出可测）；验证门 L1 联调同阻。
- **疑点线索（供设计侧，不改 RTL）**：①回归 8 项均为单元 TB，M1+M7+M6 全链数据通路此前未做顶层仿真；
  ②旁路模式也冻结 → 疑 M6 输入消费使能/握手链断点（如 i_blk_* 反压或 FSM 进入条件）；
  ③SOF_RST 写路径（CTRL[1]）本轮未复测（早前疑似 BRESP 丢失已证实为 TB 驱动竞态，撤回）。
- **建议**：设计侧（小刘）用 ILA/单波定位 M7 FIFO pop 与 M6 输入 ready 断点；修复后本 TB 直接复测四组吞吐。
