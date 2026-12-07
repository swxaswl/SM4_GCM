# 20261207_ghash 归档说明（M5 ghash_core TB + 数值回归，D-2）

结论：TC-GCM-1 **FAIL**——RTL 缺陷 4 项（BUG-M5-A lane 反序 / BUG-M5-B SOP 计数器不提交 /
BUG-M5-C 长度块收口死锁 / BUG-M5-D 成块重复追加），详见 doc/m5_ghash_tb_regression_20261207.md §2。
回归 make regression 5 TB = 1 PASS（gcm_ctr）/ 4 FAIL；其中 sm4_key_exp/sm4_enc_core FAIL 为
R-M2-3 补口后 KAT 首次复跑发现（§2.1，移交裁决）。lint RTL 0；覆盖率 urg 已归档。

内容清单：
- simv/vcs_tb_unit_ghash_core.log、simv/vcs_tb_unit_ghash_tag.log：M5 单元 + M2/M3/M5 联合链仿真
  （含 PASS/FAIL+错误计数+FIRST_MISMATCH；联合链 H 供给与 golden 一致 4/4、换钥全程 579 拍）
- reg_tb_unit_*.log ×5：回归逐 TB 结果（PASS 计数）
- lint_m5_ghash.log（+lint_m2m3/m4 历史）：verilator --lint-only -sv -Wall
- urg_tb_unit_ghash_core/、urg_tb_unit_ghash_tag/：line/cond/branch/fsm/tgl 覆盖率报告

TB 交付：tb/unit/tb_unit_ghash_core.sv（TC-GCM-1/DEC/REJ，+VEC_ONLY/+DBG/+REV_PACK 调试口）、
tb/unit/tb_unit_ghash_tag.sv（联合链 E_K(J0) Tag 路径）、tb/common/ghash_stream_pkg.sv、
scripts/remote_ghash_m5.py（upload/run/dbg/cov/full/archive）。

编制：小孙 | 2026-12-07
