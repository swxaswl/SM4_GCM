# 全量回归汇总 20261208_full_regression_dryrun（DRYRUN）（判据源=doc/verification_matrix.md〔③-10 裁决〕；证据=sim/logs/20261208_full_regression_dryrun（DRYRUN）/；执行=scripts/remote_full_regression.py）
| # | 用例集 | 判据〔验收矩阵〕 | 结果 | 证据 |
|---|---|---|---|---|
| 1 | tb_unit_gcm_ctr | TB_RESULT=PASS 且 [TESTCASE] FAIL=0〔R4.4/TC-LANG-2〕 | PASS | simv_tb_unit_gcm_ctr.log |
| 2 | tb_unit_sm4_key_exp | 同上〔R4.4〕 | PASS | simv_tb_unit_sm4_key_exp.log |
| 3 | tb_unit_sm4_enc_core | 同上〔R4.4〕 | PASS | simv_tb_unit_sm4_enc_core.log |
| 4 | tb_unit_ghash_core | 同上〔R4.4〕 | PASS | simv_tb_unit_ghash_core.log |
| 5 | tb_unit_ghash_tag | 同上〔R4.4〕 | PASS | simv_tb_unit_ghash_tag.log |
| 6 | tb_unit_gcm_regs | 同上〔R4.4〕 | PASS | simv_tb_unit_gcm_regs.log |
| 7 | tb_unit_gcm_ctl | 同上〔R4.4〕 | PASS | simv_tb_unit_gcm_ctl.log |
| 8 | bubbleless（TC-M6-11~13 并入 gcm_ctl TB，SEED=2） | BUBBLELESS_RESULT=PASS〔DEF-2026-12-08-4 收口〕 | PASS | simv_bubbleless.log |
| 覆盖率（urg 双 vdb 8 份合并） | 门禁〔③-10/R5.4〕 | 实测 | 判定 | 证据 |
| 行 line | ≥90%，未达标书面风险放行 | 89.59%（8 份 min） | 风险放行 | 逐项 urg_*__*/（8 份） |
| 分支 branch | ≥90%，未达标书面风险放行 | 51.11%（8 份 min） | 风险放行 | 逐项 urg_*__*/（8 份） |
| 条件 cond | ≥90%，未达标书面风险放行 | 69.92%（8 份 min） | 风险放行 | 逐项 urg_*__*/（8 份） |
| lint 全模块 | WARN/UNDRIVEN/UNUSED=0〔R2.0/R4.4/TC-LINT-1〕 | gcm_ctr:W0/U0/N0 / sm4_key_exp:W0/U0/N0 / sm4_enc_core:W0/U0/N0 / ghash_core:W0/U0/N0 / gcm_ctl:W0/U0/N0 / gcm_regs:W0/U0/N0 / gcm_axis_if:W0/U0/N0 / gcm_cfg_cdc:W0/U0/N0 / gcm_err_obs:W0/U0/N0 / sm4_gcm_top:W18/U0/N0 | FAIL | lint_full/*.log |
| 豁免表 W1~W4〔plan v0.3 §0.1〕 | 逐项登记在案、不判 FAIL | W1 □/W2 □/W3 □/W4 □ | 人工核对 | plan §0.1 |
| 未覆盖项归属 | 逐条登记→责任人/豁免单/风险放行单 | 待填 | 人工核对 | — |
| 总判定 | 8/8 PASS 且行/分支/条件≥90% 且 lint 0（缺一转缺陷单或书面风险放行） | 【DRYRUN】链路验证（8/8 条目已跑），不作签核证据；正式回归须 8/8 全跑后按本表判据签核 | 执行 xiaosun 2026-12-08 | — |
