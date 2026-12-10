# DEF-2026-12-09-4：GCM 域双断点（sid 旧锁存 + ks_cnt 同拍丢结存）修复记录

- 日期：2026-12-09｜作者：小豪（RTL）｜派单：D-2026-12-09-18｜范围：rtl/gcm_ctl/gcm_ctl.sv 单文件（最小 diff 2 处 + ③条件处置）｜状态：**CLOSED**（2026-12-09 复测实证：1095 冻结解除、in/out beats 单调推进 28.5 万拍〔D-2026-12-09-23〕）
- 现象：GCM 域多包流包 2+ keystream 消费冻结（w_ks_push 全拒 → w_head_ok 恒 0 → BF 零弹出 → out_beats=0）；包尾 ~4 拍饿死不收口（TLAST 不弹、描述符不 push）；冻结拍数 1095=1024-4+64+1+10 精确吻合；byp 侧 need=0 短路免检，与 byp 通/GCM 冻分叉吻合。

## 根因①【主断点·包 2+】sid 旧锁存（行级）
- gcm_ctl.sv:552（原）：`assign o_pkt_sid = w_cur_sid;`——SOP 接纳拍（`w_acc&&i_blk_sop&&(w_state==ST_CTL_IDLE)`）输出的是**上一包**锁存 sid（w_cur_sid 于 :385 同拍才更新）。
- 传导链：o_pkt_sid 旧值 → M4 pkt_start 采样旧 sid（gcm_ctr 契约同拍采样）→ M3 流携带旧 sid → 回流 `i_enc_sid`=旧包 sid ≠ `w_cur_sid`（已更新为本包）→ :727 `w_ks_push=(i_enc_valid!=0)&&(i_enc_sid==w_cur_sid)` 对**包 2+ 全拒** → w_ks_cnt=0 → :604 w_head_ok 恒 0 → BF 零弹出。
- TB sid 序 0,3,2,1 下包 1 恰合（w_cur_sid 复位=0）不显错，包 2 起全拒——与"包 2+ 冻结"完全吻合。

## 根因②【同拍丢结存】ks_cnt 置数式（行级）
- gcm_ctl.sv:838-839（原）：`w_ks_cnt <= w_ks_push ? (64 - w_head_need) : (w_ks_cnt - w_head_need);`——pop 非 TLAST 拍同拍 push 时用**置数** `64-need`，丢弃旧结存（与 BF 计数 :791/:825 同型漏修）。
- 传导链：包尾旧结存 C 被丢 → 后续 need 拍 w_head_ok 假（~4 拍饿死）→ o_res_tlast 不弹 → 包尾收口(:833)不可达 → 描述符不 push → out_beats=0。

## 修复记录（最小 diff，2 处）
| # | 位置（修后） | 修前 | 修后 | 依据 |
|---|---|---|---|---|
| ① | gcm_ctl.sv:552-553 | `o_pkt_sid=w_cur_sid` | `(i_blk_sop&&(w_state==ST_CTL_IDLE)) ? w_tu_sid : w_cur_sid`（SOP 拍组合直算采样） | 同 :555 o_pkt_payload_blocks、:790 w_bf_sid ③组合直算先例；其余拍回退 w_cur_sid 保持 ICD 口径 |
| ② | gcm_ctl.sv:842-844 | `w_ks_push ? (64-need) : (cnt-need)`（置数） | `w_ks_cnt + (w_ks_push?64:0) - need`（结存累加正确式，(KS_AW+1)' 显式扩展） | 同拍 push 由上方 :806 写口+wp 入账，本式只累加净额；:833 TLAST 收口语义不动（w_ks_push?64:0 保留） |

## 自证推演：包 2+ sid 链修正后 w_ks_push 接受表（TB sid 序 0,3,2,1）
| 包 | w_tu_sid@SOP | 修前 o_pkt_sid | 修后 o_pkt_sid | i_enc_sid@回流 | w_cur_sid@回流 | 修前 w_ks_push | 修后 w_ks_push |
|---|---|---|---|---|---|---|---|
| 1 | 0 | 0（复位初值恰合） | 0 | 0 | 0 | 接受 | 接受 |
| 2 | 3 | **0（旧锁存）** | 3 | 0 | 3 | **全拒** | 接受 |
| 3 | 2 | **3（旧锁存）** | 2 | 3 | 2 | **全拒** | 接受 |
| 4 | 1 | **2（旧锁存）** | 1 | 2 | 1 | **全拒** | 接受 |

②结存例证（pop 非 TLAST、同拍 push、旧结存 C=200、need=64）：修前 64-64=0（丢 200）→ w_head_ok 假饿死；修后 200+64-64=200 连续可弹。

## ③处置结论：不改（推演不实锤，控范围纪律）
- **机制成立**：gcm_ctr.sv:191 `o_j0_valid=(ST_CTR_J0||ST_CTR_RUN)` 为包内全程电平；gcm_ctl.sv:534 `i_ctr_j0_valid&&!w_j0_pend` 在注入撤销 pend 后重捕获 → RUN 全程每 2 个无数据拍重复注入 J0 属实。
- **但 GHASH 污染不实锤**：①同包重注入 J0 值恒同（M4 RUN 期 o_j0_data 保持本包 J0）+ sid 恒同（串行 FSM 下 RUN 期 w_cur_sid 不变）→ ghash_core.sv:548-549 `w_j0_enc[sid]<=i_j0_enc` 为**同值同址幂等覆写**，GHASH 值不污染；②跨包窗口被双遮蔽排除：M4 仅 ST_CTR_IDLE 采 pkt_start（gcm_ctr.sv:18，RUN 尾电平不跨包）+ gcm_ctl 下一 SOP 须等本包 DONE（tag/match 事件）远晚于 M4 回 IDLE → 不会出现"旧 J0 值 + 新 sid"错位捕获。
- **残余风险（建议另立单，低优先级）**：重复注入使 M3 空转加密 J0（带宽/功耗）；ghash_core.sv:82 "回收有效（1 拍）"契约被多次脉冲违例（当前写口幂等故无功能后果，属健壮性风险）。按控范围纪律本次不并修。

## 双门证据（2026-12-09，服务器 10.10.30.100）
- vlogan：`python scripts/remote_vlogan_check_m6.py` → **EXIT=0、Error=0**（仅已知 LINX_KRNL 内核提示），sim/vlogan_m6/vlogan_m6.log。
- lint：`python scripts/remote_lint_check_m6.py` → **EXIT=0、UNDRIVEN=0、UNUSED=0、WARN=0**，sim/vlogan_m6/lint_gcm_ctl.log。
- diff 范围：仅 gcm_ctl.sv 2 处 + 注释；未触碰 DEF 系 30+ 处已 CONFIRMED 修复（:790/:833/:836 等原语义复核未动）。

## 遗留验证项（风险）
1. ②的包 1 精确丢组拍静态未闭合（D-18 留项）：待小孙性能复测波形确认收口拍数 1095→正常出数。
2. ③契约违例另立单建议（见上）。
3. 交叉验证（小刘独立审查裁决）待经理排期。
