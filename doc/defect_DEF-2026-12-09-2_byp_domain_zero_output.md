# DEF-2026-12-09-2：旁路模式（MODE=1）零输出断点〔byp 域〕

- 日期：2026-12-09｜提交：小孙（验证）｜状态：**CLOSED**（2026-12-09 收口，D-2026-12-09-17：根因 BF 计数+①pass_ok+②byp 随包判定三处全交叉验证 CONFIRMED）｜建议责任人：小刘/小豪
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

---

## 次生②返工（2026-12-09，小豪；交叉验证 NEEDS_REWORK 后〔D-2026-12-09-13〕）

- **裁决回顾**：经理代执行 `gcm_ctl.sv:642 o_bypass=w_eff_byp` 被裁 NEEDS_REWORK——M7 在 **FIFO push 拍**采样 i_byp_enc（gcm_axis_if:356-359），而 w_eff_byp 正确值在 **M6 FIFO pop 侧 SOP 拍**才出现（至少晚 1 拍）；多拍包流配置切换后 pkt N 的 SOP push 拍 i_blk_sop=0 → o_bypass=pkt N-1 锁存值 → 首个新配置包误标旧配置（违 TC-BYP-2）。
- **语义选择：B（byp 位随包携带，判定收敛到 pop 侧 SOP 拍）**。否决 A（push 拍锁存配置源）的理由：push→pop 传输窗口（FIFO 驻留数拍）内配置切换时，M7 标记=push 现值、M6 `w_eff_byp`=pop 现值，**两判定仍分歧**（core→byp 切换窗口内：pkt N 被 M7 走 core 路进 M6，M6 却按 byp 处理 → 原文直出缺加密 + res 路描述符 BYP=0 → ENC 误发 Tag=0、DEC w_match_res 陈旧整包误丢——次生风险原样存活）。A 无法自证「两包边界判定同源」。
- **改动清单（最小 diff，共 6 处语义点）**：
  1. `gcm_ctl.sv:642`（1 行）：`o_bypass = w_j_byp`（纯配置源 `i_cfg_mode||!i_cfg_core_en`，〔②-8〕i_byp_*「旁路配置」口径）；ENC/DEC 双实例同构覆盖。
  2. `gcm_axis_if.sv` ENC：新增 pop 侧判定 `w_fifo_enc_sop / w_out_enc_byp_eff = SOP拍? i_byp_enc : w_out_enc_byp_r`（:279-281）+ 随包锁存 `w_out_enc_byp_r`（:389-391，SOP pop 拍采样配置源）；消费点改 eff：pop 路由（:283-284）、`o_core_enc_valid` 门（:296）、`w_byp_enc_grant`（:723）、inflight 计数（:808/:812）。
  3. DEC 同构（:468-473、:485、:573-575、:1109、:1181/:1185 + 双复位 :510/:528）。
  4. push 侧 BEAT_BYP_LSB 写点保留但读侧全部退役（FIFO 字占位，零格式改动）。
- **一致性自证（逐拍推演，ENC；DEC 同构）**。约定：判定边界=**pop 侧 SOP 拍**（=M6 SOP 接纳拍=写口开始交付该包的拍），w_j_byp=配置源。
  - 场景 1（TC-BYP-2 标准：pkt N-1 双拍 core→切 byp→pkt N 双拍）：

    | 拍 | 事件 | w_j_byp | 头拍 | w_out_enc_byp_eff | 路由 | M6 w_eff_byp | 描述符 BYP/Tag |
    |---|---|---|---|---|---|---|---|
    | t0 | N-1 SOP pop | 0 | S1(SOP) | i_byp_enc=0 | core→M6 | SOP 现值 0 ✓ | 0/真 Tag |
    | t1 | N-1 D1 pop | 0 | D1 | r=0 | core | w_cur_byp=0 | 0/真 Tag |
    | t2 | **配置写 core→byp** | 1 | — | — | — | — | — |
    | t3 | N SOP pop | 1 | S2(SOP) | **i_byp_enc=1** | **byp→B 路（不进 M6）** | 不涉及 | 1/恒无 Tag ✓ |
    | t4 | N D2 pop | 1 | D2 | r=1 | byp | — | 1/恒无 Tag |

    ⇒ pkt N-1 旧配置收尾、pkt N 起新配置 = TC-BYP-2「次包起按新配置」✓。
  - 场景 2（敌意：切换落在 push→pop 传输窗口）：t0 pkt N SOP **push**（旧机制此拍采样=滞后值）；t1 配置写 core→byp；t2 pkt N SOP **pop**：eff=i_byp_enc **pop 拍现值=1** → byp→B 路，M6 不见该包，**分歧窗口=0**。旧机制 t2 取 w_cur_byp=N-1 值 0 → 误标 core 进 M6 → 假 Tag=0 +（DEC）陈旧 w_match_res 误丢——返工后不复存在。
  - **同拍同源恒等式**：core 路包 SOP 接纳拍 ≡ 其 SOP 拍 FIFO pop 拍（pop 需 `i_core_enc_tready`=o_blk_tready，w_acc 同拍）；该拍 M7 `w_out_enc_byp_eff`=i_byp_enc=M6 `w_j_byp`=M6 `w_eff_byp`（同一组合源同拍）⇒ eff=0 ⇔ M6 视图 byp=0 **恒等**；非 SOP 拍两侧各随包锁存（`w_out_*_byp_r`/`w_cur_byp`）同值延续 ⇒ 任意配置切换时刻、任意 FIFO 占用下 M6/M7 判定零分歧。**次生风险（ENC 多发 Tag、DEC 陈旧 w_match_res 整包误丢）结构性消除**：byp 包不进 M6 且 `w_tag_enc_push`=deq&&CONCL&&!BYP 恒 0；core 包 M6 必走 CMP，w_match_res 包尾前必更新。
- **双门证据**：`remote_vlogan_check_m7.py`（VLOGAN_EXIT=0、error=0、verilator UNDRIVEN=0/UNUSED=0/WARNING=0）；`remote_vlogan_check_m6.py`（EXIT=0、0 error）+ `remote_lint_check_m6.py`（UNDRIVEN=0/UNUSED=0/WARN=0），2026-12-09。
- **已知特性（不影响正确性，记录不修）**：pop 侧判定使 `o_core_enc_valid/o_core_dec_valid` 在「SOP 拍滞留 FIFO 头且配置恰在其间翻转」的窄窗口内可撤回（i_blk 为模块间握手，M6 仅 w_acc 推进、撤回不吞拍不毁状态，拍仍在 FIFO 内）；描述符 BYP 仍由写口互斥仲裁导出（`w_wr_*_byp`=grant，accept 拍与 eff 恒等，res/byp 互斥保证不误标）。
- **不动项**：pass_ok（①已 CONFIRMED）、BF 计数（③已 CONFIRMED）、DEF 系 30+ 处均未触碰。
