# DEF-2026-12-09-1 根因定位：M6 gcm_ctl 冷启动 SOP 接纳死锁（BF 空 ↔ tready=0 互锁）

## 根因信号条件链（行级，ENC 方向；DEC 对称）
1. S_AXIS 10 拍写满 M7 skid(2)+elastic FIFO(8)：gcm_axis_if.sv:267 `w_fifo_enc_in_ready=0` → :268 `w_skid_enc_pop=0` → :271 `o_s_axis_enc_tready=0`（s_rdy=0）。
2. FIFO 队头为非旁路 SOP 拍，pop 依赖 `i_core_enc_tready`：gcm_axis_if.sv:274-276。
3. `i_core_enc_tready` = gcm_ctl.sv:628-631 `o_blk_tready = i_res_tready && (...)`；SOP 拍其余条件均成立（state 恒 IDLE，gcm_ctl.sv:631）。
4. `i_res_tready` = gcm_axis_if.sv:716 `o_res_enc_tready = w_res_enc_grant`，而 :694-696 `w_res_enc_grant = i_res_enc_valid && owner/buf/desc 检查`——grant 被 **`i_res_enc_valid`（res 流 valid）限定**。
5. `i_res_enc_valid` = gcm_ctl.sv:614 `o_res_valid = w_head_ok`；:594-596 `w_head_ok = (w_bf_cnt!='0) && ...`。
6. BEAT_FIFO 仅在 `w_acc`（gcm_ctl.sv:178, :763）写入，而 `w_acc = i_blk_valid && o_blk_tready`；冷启动 `w_bf_cnt=0` → `w_head_ok=0` → `res_valid=0` → `grant=0` → `i_res_tready=0` → `o_blk_tready=0` → `w_acc` 恒 0 → `w_bf_cnt` 永为 0 —— **互锁环闭合，第一拍永远进不来，tready 永久 0、M_AXIS 零输出**。
7. 旁路同冻结系 FIFO 保序队头阻塞（gcm_axis_if.sv:274 队头为非旁路拍卡死，其后旁路拍不可达；旁路 grant 本身 :697-702 无 valid 限定，可独立 pop）。

## 修复记录（RTL 责任人 小豪，2026-12-09，状态 OPEN→FIXED〔根因域〕）
- 修复（建议 A）：gcm_ctl.sv:629 `o_blk_tready` 的 `i_res_tready` 依赖换 BF 空位检查
  `(w_bf_cnt != (BF_AW+1)'(1<<BF_AW))`（1 行语义 diff）；:626-631 SOP 门控（DEF-2026-12-08-1 DEF-A
  `!i_blk_sop || (w_state==ST_CTL_IDLE)`、DEF-2026-12-08-4 `w_state != ST_CTL_SOP`）逐行核对**零改动**。
- 双门：vlogan EXIT=0/Error=0（sim/vlogan_m6/vlogan_m6.log）；verilator lint UNDRIVEN=0/UNUSED=0/WARN=0。
- 自证（tb_tp_measure，与 14:53 复现 binary 同 TB 仅换 RTL）：修复前 in_beats=10 永久冻结 →
  修复后 **in_beats=74**（=skid2+fifo8+BF64 全路径收满，冷启动互锁解除、首拍接纳成立）。
  证据：sim/logs/console_fixproof_DEF-2026-12-09-1.log（远端 vcs_work/log/tp_smoke_fixproof.log、
  gcm_mode_fixproof.log，旁路/GCM 双模式一致）。
- **残余（非本单根因，不改码）**：out_beats 仍=0，74 拍后 BF 满冻结——第二断点在 keystream 链，
  与 D-2026-12-09-3 已登记「ADV-SOP 同拍契约违例（SOP 接纳拍含载荷〔AAD=16B<64〕→M4 IDLE 不收→
  keystream 断→w_head_ok 恒 0）」吻合。症状"零输出"全清待该缺陷修复后复测。
- 遗留阻塞：tb_tp_measure.sv:222 `bypass_mode` 前向引用致 vlogan lib_tb 分析失败（先在 TB 缺陷，
  今早归档 console 同报错、早于本修改）；本次自证经 lib_rtl 重分析+复用 14:53 lib_tb 等价达成。
  该 TB 编译缺陷请验证侧（小孙）修复后按 remote_tp_measure.py 全量复测四组吞吐。

## 最小修复建议（仅建议，未改码）
- A（推荐）：gcm_ctl.sv:629 将 `o_blk_tready` 中 `i_res_tready` 替换为 BF 空位检查（`w_bf_cnt != 深度 64`，BF 深已覆盖在途余量 gcm_ctl.sv:448）；`i_res_tready` 仅保留为 res 流握手（:778/:804），打破"BF 空↔tready=0"冷启动环。
- B（备选）：gcm_axis_if.sv:694-696 将 `o_res_enc_tready` 改为纯空间就绪（owner/buf/desc 检查、去掉 `i_res_enc_valid &&`），grant 语义另行保留；影响面更大（握手语义改变），不推荐首选。

## 修复影响面（邻接 DEF 修复点位）
- 同表达式邻接：DEF-2026-12-08-4（gcm_ctl.sv:630 SOP 译码拍禁收）与 DEF-2026-12-08-1 DEF-A（:626-631 SOP 仅 IDLE 接纳）——修改 `o_blk_tready` 时必须保留这两条 SOP 门控，防零气泡吞拍/孤儿拍回归。
- DEF-2026-12-08-5 ③（:506-555 adv 推迟 2 拍）不直接邻接，但修复后首拍可入，需回归单拍包/混合拍路径。
- 与草稿 doc/defect_DEF-2026-12-09-1_top_axis_input_stall_draft.md 同一现象（top 侧输入停摆），本条为其 M6 侧根因归属。
