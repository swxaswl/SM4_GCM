# DEF-2026-12-09-1 根因定位：M6 gcm_ctl 冷启动 SOP 接纳死锁（BF 空 ↔ tready=0 互锁）

## 根因信号条件链（行级，ENC 方向；DEC 对称）
1. S_AXIS 10 拍写满 M7 skid(2)+elastic FIFO(8)：gcm_axis_if.sv:267 `w_fifo_enc_in_ready=0` → :268 `w_skid_enc_pop=0` → :271 `o_s_axis_enc_tready=0`（s_rdy=0）。
2. FIFO 队头为非旁路 SOP 拍，pop 依赖 `i_core_enc_tready`：gcm_axis_if.sv:274-276。
3. `i_core_enc_tready` = gcm_ctl.sv:628-631 `o_blk_tready = i_res_tready && (...)`；SOP 拍其余条件均成立（state 恒 IDLE，gcm_ctl.sv:631）。
4. `i_res_tready` = gcm_axis_if.sv:716 `o_res_enc_tready = w_res_enc_grant`，而 :694-696 `w_res_enc_grant = i_res_enc_valid && owner/buf/desc 检查`——grant 被 **`i_res_enc_valid`（res 流 valid）限定**。
5. `i_res_enc_valid` = gcm_ctl.sv:614 `o_res_valid = w_head_ok`；:594-596 `w_head_ok = (w_bf_cnt!='0) && ...`。
6. BEAT_FIFO 仅在 `w_acc`（gcm_ctl.sv:178, :763）写入，而 `w_acc = i_blk_valid && o_blk_tready`；冷启动 `w_bf_cnt=0` → `w_head_ok=0` → `res_valid=0` → `grant=0` → `i_res_tready=0` → `o_blk_tready=0` → `w_acc` 恒 0 → `w_bf_cnt` 永为 0 —— **互锁环闭合，第一拍永远进不来，tready 永久 0、M_AXIS 零输出**。
7. 旁路同冻结系 FIFO 保序队头阻塞（gcm_axis_if.sv:274 队头为非旁路拍卡死，其后旁路拍不可达；旁路 grant 本身 :697-702 无 valid 限定，可独立 pop）。

## 最小修复建议（仅建议，未改码）
- A（推荐）：gcm_ctl.sv:629 将 `o_blk_tready` 中 `i_res_tready` 替换为 BF 空位检查（`w_bf_cnt != 深度 64`，BF 深已覆盖在途余量 gcm_ctl.sv:448）；`i_res_tready` 仅保留为 res 流握手（:778/:804），打破"BF 空↔tready=0"冷启动环。
- B（备选）：gcm_axis_if.sv:694-696 将 `o_res_enc_tready` 改为纯空间就绪（owner/buf/desc 检查、去掉 `i_res_enc_valid &&`），grant 语义另行保留；影响面更大（握手语义改变），不推荐首选。

## 修复影响面（邻接 DEF 修复点位）
- 同表达式邻接：DEF-2026-12-08-4（gcm_ctl.sv:630 SOP 译码拍禁收）与 DEF-2026-12-08-1 DEF-A（:626-631 SOP 仅 IDLE 接纳）——修改 `o_blk_tready` 时必须保留这两条 SOP 门控，防零气泡吞拍/孤儿拍回归。
- DEF-2026-12-08-5 ③（:506-555 adv 推迟 2 拍）不直接邻接，但修复后首拍可入，需回归单拍包/混合拍路径。
- 与草稿 doc/defect_DEF-2026-12-09-1_top_axis_input_stall_draft.md 同一现象（top 侧输入停摆），本条为其 M6 侧根因归属。
