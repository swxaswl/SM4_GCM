# DEF-2026-12-09-2：旁路模式（MODE=1）零输出断点〔byp 域〕

- 日期：2026-12-09｜提交：小孙（验证）｜状态：OPEN｜建议责任人：小刘（byp 域断点疑点提出人）/小豪联查
- 来源：TC-TP 四组复测顺带旁路冒烟（`+TP_DIST=FIXED +TP_SEED=1 +TP_PHASES=A +TP_PPS=2 +TP_BYPASS`）
- 判定口径：按经理指令 **不判 FAIL**（旁路非 100G 判据域），如实记录另立单。

## 症状（tp_smoke_bypass.log，20261209_tp_rerun 归档）
- AXI-Lite 配置/回读全绿（VERSION=0001_0000、KEY 回读一致）后，in_beats 涨至 **1034** 冻结
  （s_rdy=0 恒定、s_val=1），**out_beats=0 恒定（m_val=0）**，ERR 口零脉冲，至超时无恢复。
- 对照：GCM 模式同 TB 同激励同症状（in_beats=1101 冻结、零输出）——两模式共享下游消费链，
  但 bypass 绕过 M2~M5（MODE=1 直通）仍零输出 ⇒ 断点在 **M6 消费/发射或 M7 输出侧**，
  与密钥/keystream 无关；小刘"byp 域另有断点"疑点**成立（复测确认）**。

## 演进对照（同 TB）
| 时点 | in_beats | out_beats | 备注 |
|---|---|---|---|
| 12-09 14:53（DEF-1 修复前） | 10 冻结 | 0 | 冷启动互锁环 |
| 12-09 17:17（DEF-1 修复后） | 74 冻结 | 0 | BF 满冻结（第二断点） |
| 12-09 17:50（③采样拍差修复后，本次） | 1034/1101 冻结 | 0 | 消费链再前进，仍断 |

## 请求
1. 定位 bypass 直通路径（M6 byp 分支 → M7 输出）零发射断点；与 GCM 模式残余断点是否同源一并结论；
2. 修复后回归：`python scripts/remote_tp_measure.py`（旁路冒烟 + 四组，判据零改动）。

## 根因定位（小刘，2026-12-09 静态定位）
- **结论（条件链断点）**：M6 `gcm_ctl` BEAT_FIFO 占用计数 `w_bf_cnt` 在**同拍 push+pop** 时净 **−1**：push 侧 `gcm_ctl.sv:788` 被 `!pop` 门控不加、pop 侧 `:817` 恒减 ⇒ 计数系统性低估 ⇒ `o_blk_tready`(:638) BF 满判据失效 ⇒ BF(64) 物理溢出覆写 `w_bf_last` ⇒ **res 流丢 TLAST** ⇒ M7 写 FSM `gcm_axis_if.sv:835-848` 停 ST_OUT_FILL 不进 ST_OUT_CHECK ⇒ 描述符永不 push(:948) ⇒ 读侧 `w_desc_enc_cnt` 恒 0(:729-735) 不出队/不丢弃 ⇒ `w_buf_enc_rd_ext` 不推进 ⇒ 存转缓冲涨满冻结。
- **证据（行号/实测）**：冻结拍数吻合——byp `in_beats=1034` = RAM 1024 + 输入 FIFO 8 + skid 2；GCM `1101` = 1034 + M6 BF 64 + hold 1 + adv 2。两模式同断 ⇒ 断点在 **M6 消费→M7 写入条件链**（非 keystream，非 byp 分支本身）。gcm_ctl.sv:788（`if (!(o_res_valid && i_res_tready && (w_bf_cnt != '0))) w_bf_cnt <= w_bf_cnt + 1`）与 :817（`if (w_bf_cnt != '0) w_bf_cnt <= w_bf_cnt - 1`）为矛盾点；gcm_ctl ENC/DEC 双实例同构，两方向同根因。
- **已做最小修复（1 行 + 注释）**：gcm_ctl.sv:817 改 `if ((w_bf_cnt != '0) && !(w_acc && !w_eff_rej)) w_bf_cnt <= w_bf_cnt - 1;`——同拍 push 抑制本侧递减，占用数净 0。不触碰 DEF 系已修 28+ 处。
- **双门**：vlogan lib_rtl/lib_tb Error=0/0；verilator lint exit 0（%Error=0、%Warning=0）。
- **风险/次生疑点（待经理裁决，未改）**：① `gcm_axis_if.sv:726-727/1105-1106` `w_rd_*_pass_ok = concl && !byp` 会把 bypass 包（byp=1）判为丢弃——与 microarch「旁路包同样经存转包尾交付、原文直出」相悖；当前被根因掩盖（描述符根本没 push），根因修复后 byp 域可能转为"部分包被误丢弃"。② M7 输入侧 byp 标记采样 `i_byp_enc`=M6 `o_bypass`（`w_cur_byp`，M6 见 SOP 才更新）滞后一包，首包被误标 byp=0 走 core 路径。两点均为独立单行级修复，改不改由经理定。
- **下一步**：根因修复后回归 `python scripts/remote_tp_measure.py`（旁路冒烟+四组，判据零改动），重点观察 byp 域 out_beats 是否>0 及是否触发风险①。
