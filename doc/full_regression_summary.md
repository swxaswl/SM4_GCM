# 全量回归汇总 20261209_full_regression（判据源=doc/verification_matrix.md〔③-10 裁决〕；证据=sim/logs/20261209_full_regression/；执行=scripts/remote_full_regression.py full，2026-12-09 13:05~13:29）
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
| 行 line | ≥90%，未达标书面风险放行 | 90.46%（8 份 min=ghash_core 份） | PASS | urg_*__*/（8 份） |
| 分支 branch | ≥90%，未达标书面风险放行 | 63.27%（8 份 min=gcm_ctr 份） | 风险放行〔D-2026-12-09-1 已签〕 | 同上 |
| 条件 cond | ≥90%，未达标书面风险放行 | 76.66%（8 份 min=gcm_ctl 份；对照放行记录 75.58%→+1.08pp，仍<90% 同归放行） | 风险放行〔D-2026-12-09-1 已签〕 | 同上 |
| lint 全模块 | WARN/UNDRIVEN/UNUSED=0〔R2.0/R4.4/TC-LINT-1〕 | 10 模块全 W0/U0/N0；PINCONNECTEMPTY 4 条书面豁免（lint_waiver_D-2026-12-08-7），0 未豁免告警 | PASS | lint_full/*.log |
| 豁免表 W1~W4〔plan v0.3 §0.1〕 | 逐项登记在案、不判 FAIL | W1 ✓/W2 ✓/W3 ✓/W4 ✓（单流/小包/0字节载荷/0字节明文） | PASS（登记在案） | plan v0.3 §0.1 |
| 未覆盖项归属 | 逐条登记→责任人/豁免单/风险放行单 | E1~E5/E7/E8 结构性豁免=验证侧登记；E6→小高（0 长 AAD/PT golden 向量增补） | PASS（归属完备） | cov_structural_exemptions_E8.md |
| 数据比对 mismatch（XOR 通道）〔lessons 2026-12-08-3〕 | 数据通路必含内容比对，mismatch 与控制 PASS 并列 | XOR-CHK TC-M6-9~15 共 7 条全 mismatch=0（cmp_bytes 合计 7744）；全 TB golden 比对 mismatch=0；XOR_RESULT=PASS | PASS | simv_tb_unit_gcm_ctl.log 等 |
| 版本存证 | manifest_md5 锁定、跑中零上传〔D-2026-12-08-7〕 | pre-run 本地 21 RTL/TB md5 ↔ 远端归档 manifest_md5.txt 21/21 全一致（sim 5 文件本地单侧登记）；git HEAD=2b2988cf | PASS | manifest_md5_local_pre_20261209.txt ↔ manifest_md5.txt |
| 总判定 | 8/8 PASS 且行/分支/条件≥90% 且 lint 0（缺一转缺陷单或书面风险放行） | 8/8 PASS；行达标；分支/条件<90% 依已签放行 D-2026-12-09-1；lint 0 未豁免告警 → **PASS-可签核（设计门收口证据）** | PASS | 执行 xiaosun 2026-12-09 |
（备注1）TC-M6-10=DEF-2026-12-08-3 预期缺陷观察项（OBSERVED 不计 FAIL；DEF-3 已关单=误报〔D-2026-12-08-8〕）；脚本自动判定串「FAIL-阻断」为覆盖率门禁原始分支，经已签书面风险放行 D-2026-12-09-1 的放行路径成立。
（备注2）归档=sim/logs/20261209_full_regression/（脚本 TAG 固定口径，跑中零改动零上传）；按任务命名另存同源副本 sim/logs/20261209_full_regression_final/（manifest_md5 同源一致）。
