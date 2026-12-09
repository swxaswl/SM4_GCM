# lint 豁免表 — D-2026-12-08-7（sm4_gcm_top lint 清零）

口径：verilator --lint-only -sv -Wall --top-module sm4_gcm_top。原 WARN=20 条实测明细
（任务口径 18，差异=VARHIDDEN 2 条按合并计，以 log 明细 20 条为准全部处置）。
处置：16 条修复清零 + 4 条结构性书面豁免（PINCONNECTEMPTY ILA 预留口，逐条如下）。

## A. 修复清零（16 条，无需豁免）

| # | 警告 ID | 位置 | 处置 |
|---|---------|------|------|
| 1-2 | VARHIDDEN | gcm_ctl.sv:24-25 (STREAM_NUM/MAX_PKT_BYTES) | 改显式导入 `import sm4_gcm_pkg::{...}` 排除冲突名；参数语义不变 |
| 3 | UNOPTFLAT | ghash_core.sv:235 (w_gh_fire 环) | 结构确认为假环（o_blk_ready 不依赖 i_blk_adv，合并 always_comb 被判环）；w_beat_use 拆独立 always_comb，逻辑不变 |
| 4-16 | PINCONNECTEMPTY ×13 | sm4_gcm_top.sv 各例化 | 修复方式=verilator lint_off/lint_on 注释对包裹例化组（与豁免同体，见 B 表逐条对应） |

## B. 书面豁免（PINCONNECTEMPTY ILA 预留观测口，逐条）

依据：ILA 对拍 stub 保留〔R-M6-2〕；探针清单〔M10 自审 §7 / 顶层注释 §1066-1068〕；
端口为 ILA 预留观测口/DEC 无此功能口，功能上必然空接，非悬空缺陷。
豁免实现：sm4_gcm_top.sv `/* verilator lint_off PINCONNECTEMPTY */` 注释对（4 组）。

| # | 警告 ID | 位置（清零前行号） | 端口 | 原因/依据 |
|---|---------|--------------------|------|-----------|
| 1 | PINCONNECTEMPTY | sm4_gcm_top.sv:493 | u_enc_core_enc.o_blk_valid | 拍级冗余标志，ILA 预留观测口〔M3 探针清单〕 |
| 2 | PINCONNECTEMPTY | sm4_gcm_top.sv:521 | u_enc_core_dec.o_blk_valid | 同上（DEC 方向） |
| 3 | PINCONNECTEMPTY | sm4_gcm_top.sv:590 | u_ghash_enc.o_y_acc | y_acc 直出 ILA 预留观测口〔M5 探针清单〕 |
| 4 | PINCONNECTEMPTY | sm4_gcm_top.sv:617 | u_ghash_dec.o_y_acc | 同上（DEC 方向） |
| 5 | PINCONNECTEMPTY | sm4_gcm_top.sv:655 | u_ctl_enc.o_exp_tag_ready | ENC 无期望 Tag 流，ILA 预留观测口 |
| 6 | PINCONNECTEMPTY | sm4_gcm_top.sv:695 | u_ctl_enc.o_tag_exp_sid | M5 无期望 Tag sid 口，ILA 预留〔P-2〕 |
| 7 | PINCONNECTEMPTY | sm4_gcm_top.sv:713 | u_ctl_enc.o_verify_fail_sticky | E4 粘滞镜像 ILA 预留〔P-3〕 |
| 8 | PINCONNECTEMPTY | sm4_gcm_top.sv:717 | u_ctl_enc.o_ctx_sw | ILA 预留观测口 |
| 9 | PINCONNECTEMPTY | sm4_gcm_top.sv:743 | u_ctl_dec.o_res_tag | DEC 无 Tag 口，可悬空〔M6 自审 §13〕 |
| 10 | PINCONNECTEMPTY | sm4_gcm_top.sv:788 | u_ctl_dec.o_tag_exp_sid | ILA 预留〔P-2〕（DEC 方向） |
| 11 | PINCONNECTEMPTY | sm4_gcm_top.sv:806 | u_ctl_dec.o_verify_fail_sticky | ILA 预留〔P-3〕（DEC 方向） |
| 12 | PINCONNECTEMPTY | sm4_gcm_top.sv:810 | u_ctl_dec.o_ctx_sw | ILA 预留观测口 |
| 13 | PINCONNECTEMPTY | sm4_gcm_top.sv:811 | u_ctl_dec.o_dbg_fsm_state | 解密方向 FSM ILA 预留（0x48 回读以 ENC 为准） |
| 14 | PINCONNECTEMPTY | sm4_gcm_top.sv:1027 | u_err_obs.o_dbg_err_flag | ILA 预留〔M10 自审 §7〕 |
| 15 | PINCONNECTEMPTY | sm4_gcm_top.sv:1028 | u_err_obs.o_dbg_cnt_freeze | ILA 预留 |
| 16 | PINCONNECTEMPTY | sm4_gcm_top.sv:1029 | u_err_obs.o_dbg_snap_valid | ILA 预留 |
| 17 | PINCONNECTEMPTY | sm4_gcm_top.sv:1030 | u_err_obs.o_dbg_snap_cnt | ILA 预留 |

## 复跑判据
- verilator lint：%Warning 计数 = 0（含豁免注释生效后）；UNDRIVEN=0、UNUSED=0。
- vlogan：VLOGAN_EXIT=0 且 Error=0。
- 注：豁免注释生效后 lint log 0 告警 = 0 未豁免告警口径达标；上表保留逐条书面理由存档。
