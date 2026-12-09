# D-2026-12-08-7 覆盖率补强 前后对照与剩余差值（判据零改动，数值如实）
# 前=20261208_full_regression_dryrun 8 份 urg min；后=gcm_ctr 份 COV=1 复测（scripts/remote_cov_boost_gcm_ctr.py），
# 其余 7 份未动（预算内）。证据：sim/logs/20261208_cov_boost/20261208_cov_boost_urg/（urg 报告）、simv_tb_unit_gcm_ctr_covboost.log。

## 1. 补强用例（tb/unit/tb_unit_gcm_ctr.sv 新增，判据/PASS 标记未动）
| 用例 | 场景 | 关闭 bin | 期望来源 |
|---|---|---|---|
| TC-COV-1 | payload_blocks=2^32-1 触发 E1 超限拒包 + 不消耗 IV 编号 | gcm_ctr L192 '1'、FSM ST_CTR_OVF、L120 超限臂 | 需求卡答 1.8 / ICD |
| TC-COV-2A/2B | 0 块载荷（J0 照发、RUN 拍掩码全 0） | TB L190 (nblk==0)、gcm_ctr L194 (1,0) | ICD J0/掩码公式、答 4.3 |
| TC-COV-3A | 同拍同流 IV 写+包启动（写优先于递增〔②-6〕） | gcm_ctr L138 (1,1)、抑制臂 | ②-6 裁决 / 答 4.3 |
| TC-COV-3B | 同拍异流 IV 写+包启动（本流正常递增） | gcm_ctr L138 (1,0)、eq=0 | ②-6 裁决 |
| TC-COV-4 | tail_hex 短入参不截断路径 | TB tail_hex 假臂 | golden TAG 原文 |
复测结果：13/13 用例 PASS，[TESTCASE] FAIL=0、TB_RESULT: PASS（判据原样通过，日志见上）。

## 2. 覆盖率前后对照
### 2.1 门禁口径（8 份 min，③-10：行/分支/条件 ≥90%）
| 指标 | 前（8 份 min） | 后 | 差值 | min 归属 |
|---|---|---|---|---|
| 行 line | 89.59% | 89.59% | 0 | sm4_key_exp 份（未动）|
| 分支 branch | 51.11% | **61.70%** | **+10.59pp** | gcm_ctr 份（已复测）|
| 条件 cond | 69.92% | 69.92% | 0 | ghash_tag 份（未动）|
### 2.2 gcm_ctr 份（dashboard 六项：score/line/cond/toggle/fsm/branch）
| | 前 | 后 | Δ |
|---|---|---|---|
| 份总分 | 61.71/91.77/77.27/38.39/50.00/51.11 | 80.36/**94.43**/**91.30**/71.05/**83.33**/61.70 | 行+2.66 条+14.03 分+10.59 |
| tb_unit_gcm_ctr | 91.73/50.00/48.39（行/条/分） | 94.16/62.50/54.55 | 分支 15/31→18/33 |
| \LIB_RTL.gcm_ctr | 92.11/81.58/57.14，fsm 50 | **97.37/97.37/78.57**，fsm 83.33 | 条件 31/38→37/38，分支 8/14→11/14 |
（行/条 ≥90 已达；gcm_ctr DUT 条件仅剩 L161 假臂=E5 豁免。）

## 3. 剩余差值与构成（如实）
| 指标 | 差值 | 构成 |
|---|---|---|
| 行 | 0.41pp（sm4_key_exp 份） | TB/DUT 各 3~13 行待补（B 类），第二轮 1 次用例+复测可闭 |
| 分支 | 28.30pp（gcm_ctr 份） | TB 反向臂 ~14 bin（E1）+ plusarg 2 bin（E2）+ DUT 3 bin（E3/E5 各 1、B 类 RUN 气泡 1）→ 剔除豁免后 DUT 口径 78.57%；TB 口径受 E1 制约上限 ~82% |
| 条件 | 20.08pp（ghash_tag 份） | ghash_core DUT ~28 bin 组合（B：握手/反压/载荷组合矩阵）+ sm4_enc_core/key_exp 实例组合 + TB E1 臂；B 类需第二轮组合矩阵用例 |
- 结论：gcm_ctr 份行/条件已过线；**行/分支/条件三指标 8 份 min 均未达 90%**，差值如上；B 类缺口均有计划用例，
  E1~E7 豁免项见 cov_structural_exemptions.md，供③-10「书面风险放行记录」引用。

## 4. 本次动过的文件（红线自查：RTL/Makefile/判据/golden 均未动）
- tb/unit/tb_unit_gcm_ctr.sv（补 TC-COV-1~4 + smoke_verdict 助手）
- scripts/cov_gap_analysis.py、scripts/remote_cov_boost_gcm_ctr.py（新增）
- sim/logs/20261208_cov_boost/（D-2 新目录归档：cov_gap_bins.md/cov_gap_attribution.md/cov_structural_exemptions.md/本文件/urg 报告/日志）
