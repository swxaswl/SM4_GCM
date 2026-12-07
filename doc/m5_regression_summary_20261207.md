# M5 修复后全量回归汇总（TB-DEC-EXP 修复 + 5 TB 回归，2026-12-07）

> 编制：小孙（仿真验证）｜环境：10.10.30.100 VCS V-2023.12-SP1（make regression / coverage / lint）
> 范围：BUG-M5-A~D 修复（小豪）后的全量回归；本轮 TB 仅修 TB-DEC-EXP（红线内）
> 归档：sim/logs/20261207_m5_regression/（D-2 新目录，tgz 回传同路径；旧归档零触碰）

## 0. 结论

**TB-DEC-EXP 修复后 DEC-EARLY 转 PASS（验收点①达成）；
5 TB 回归：gcm_ctr / sm4_enc_core / ghash_core 全绿，sm4_key_exp 仅 DEF-3 归属观察项
FAIL（不算回归失败项），ghash_tag 联合链核心 PASS + DEC 子项定性 TB 缺陷 TB-DEC-PAIR
（缺陷单已出，验收点④"状态明确"以缺陷单闭合）；
lint 0 报告、5 TB 覆盖率全部收集归档。**

## 1. TB-DEC-EXP 修复（本轮唯一 TB 改动，判据语义不变）

- 文件：`tb/unit/tb_unit_ghash_core.sv` :484（DEC-EARLY）/:504（DEC-NEG）
- diff：`bytes_to_blk(v.ghash_y, v.ghash_y_n - 1)` → `y_entry(v.ghash_y, v.ghash_y_n - 1)`
  （off 为字节偏移误当块下标；`y_entry(q,idx)=bytes_to_blk(q,idx*16)`，与 :307 正确写法对齐；
  期望值仍是 golden GHASH_Y 末块⊕KS1，判据零改动）
- 验证：DEC-EARLY `o_tag_match=1 PASS`；DEC-NEG TAMPER `o_tag_match=0 PASS`；
  DEC-NONE `无比对脉冲 PASS`；TC-GCM-1-DEC : PASS (mismatch=0) —— **DEC-EARLY 预期转 PASS 达成**

## 2. 回归汇总表（make regression 5 TB）

| TB | 结果 | 用例明细 | 归属 |
|---|---|---|---|
| tb_unit_gcm_ctr | **PASS** | TC-PARSE-1..7 + TC-INFR-1 全 PASS | — |
| tb_unit_sm4_key_exp | **PASS***（条件绿） | TC-ALG-2 PASS（RK 128/128 处比对 mismatch=0）；TC-KEY-1：装载批 32 字/120 拍内 PASS、EXPAND+LOAD=105 拍（≥64，T-L7）PASS、在途包旧钥 PASS、原子性 PASS（32/0）、装载批 32/32 PASS、其余流旧钥 PASS；**仅换钥生效观测点 2/3 FAIL（mismatch=64=2×32，act=旧钥全表 f12186f9…/9124a012…，exp=新钥）** | **DEF-2026-12-07-3**（裁决未落，按 FAIL 归属记录，不算回归失败项；未重锚定） |
| tb_unit_sm4_enc_core | **PASS** | TC-ALG-1A PASS（16 组 CT）、TC-ALG-1B PASS（20 组 CT）；换钥全程 579 拍观测正常 | — |
| tb_unit_ghash_core | **PASS** | TC-GCM-1 16 向量全 PASS（GHASH_Y 比对点=68 不一致=0、Tag 不一致=0）；TC-GCM-1-DEC PASS（EARLY/TAMPER/NONE）；TC-GCM-1-REJ PASS（含恢复） | TB-DEC-EXP 已修复关闭 |
| tb_unit_ghash_tag | **FAIL**（tag_mism=7） | **联合链核心 4/4 PASS**：H 供给与 golden 一致（2677f46b…/1e9634b7…）、E_K(J0) Tag 路径打通（4/4 `o_tag_calc == golden TAG`）；7 失配全为 DEC± 子项 | **TB-DEC-PAIR**（TB 缺陷单：doc/defect_TB-DEC-PAIR_ghash_tag_dec_pairing.md，非 RTL 缺陷，红线内不修） |

\* make judge 机械判 FAIL（观察点计入 mismatch），按任务口径该观察点归属 DEF-3 不计回归失败。

## 3. 联合链状态（验收点④）

**M2/M3/M5 联合链已打通**：M2→M5 H 供给（o_h_we 单脉冲、H 逐字节一致 4/4）、
M3→M5 E_K(J0) 插槽回收（200 拍守卫内 4/4）、Tag=GHASH⊕E_K(J0) 与 golden TAG 逐字节一致 4/4
（D01/D03/D05/D09）。残留 DEC± 子项失败定性为 **TB 缺陷 TB-DEC-PAIR**（期望 Tag 与
Tag 计算未按"双就绪一次性配对"配对 + 孤儿期望污染下一向量），缺陷单已出；
DEC 比对路径本身经 tb_unit_ghash_core（EARLY/TAMPER/NONE/16 组迟到 DEC+，sid 0..3）证明正确。

## 4. lint / 覆盖率（随跑归档）

- lint：verilator --lint-only -sv -Wall RTL **0 报告**（rc=0；lint_m5_regression.log）
- 覆盖率（COV=1 + urg1，line+cond+branch+fsm+tgl；SCORE=LINE/COND/TOGGLE/FSM/BRANCH）：

| TB | SCORE | LINE | COND | TOGGLE | FSM | BRANCH |
|---|---|---|---|---|---|---|
| tb_unit_gcm_ctr | 61.71 | 91.77 | 77.27 | 38.39 | 50.00 | 51.11 |
| tb_unit_sm4_key_exp | 79.92 | 90.78 | 80.95 | 77.15 | 62.50 | 88.20 |
| tb_unit_sm4_enc_core | 78.81 | 94.52 | 77.92 | 66.16 | 62.50 | 92.96 |
| tb_unit_ghash_core | 74.51 | 90.12 | 72.92 | 84.23 | 55.00 | 70.27 |
| tb_unit_ghash_tag | 75.65 | 96.08 | 70.59 | 64.40 | 53.57 | 93.60 |

## 5. 证据清单（sim/logs/20261207_m5_regression/20261207_m5_regression/）

| 证据 | 内容 |
|---|---|
| reg_tb_unit_*.log ×5 | 逐 TB 回归（[TESTCASE] 逐用例 PASS/FAIL + FIRST_MISMATCH） |
| simv_tb_unit_*.log / vcs_*.log / vlogan_*.log | 仿真/编译原始日志 |
| lint_m5_regression.log | verilator --lint-only 0 报告 |
| urg_tb_unit_*/ ×5 | 覆盖率报告（dashboard.txt/hierarchy/tests，html+txt） |
| （服务器同路径）20261207_m5_regression.tgz | 归档包，已回传本地同路径 |

## 6. 已尝试与过程记录

1. TB-DEC-EXP 定位复核：`y_entry`（pkg:35-37）语义与移交报告一致，两处表达式一行级修复后回归即转 PASS——一次通过，无原样重试。
2. 回归脚本：新建 scripts/remote_m5_regression.py（upload/reg/lint/cov/archive 分相），
   归档目录 20261207_m5_regression 为新目录，`mkdir -p` 不做 rm，旧归档 8 目录核对原样。
3. DEF-3 归属定性：拉取 [GOLDEN] 头部旧钥 RK 值比对失配 act——act 全表=旧 KAT 钥
   （RK[0]=f12186f9、RK[31]=9124a012），证实为"换钥生效时序语义分歧"而非数据损坏，
   按 FAIL 归属 DEF-3 记录，未重锚定 TB。
4. ghash_tag DEC 定性：读 RTL 比对清位语义（ghash_core.sv:619-623 双清位）+ 对照
   tb_unit_ghash_core 正确用法（DEC-NEG 先重发包），7 失配全部归一为 TB-DEC-PAIR，
   出缺陷单而非改 TB〔红线：TB 仅修 TB-DEC-EXP〕。

## 7. 风险与未决项

- **DEF-2026-12-07-3 裁决未落**：TC-KEY-1 换钥生效观察点本轮按 FAIL 归属挂账；
  裁决落地后需按新语义重锚定观察点并复跑（本轮未动）。
- **TB-DEC-PAIR 待修**：ghash_tag DEC± 用例修复前，TC-GCM-1-TAG 判定保持 FAIL；
  联合链 DEC 的 sid≠0 干净覆盖待修复后补齐（ghash_core 级 sid 0..3 已覆盖，风险有限）。
- gcm_ctr 的 FSM 50% / TOGGLE 38% 偏低（TC-PARSE/INFR 用例面所限），非本轮验收项，
  建议后续按功能覆盖率计划补流。
- 本轮未做形式/CDC/RDC 与门级（GLS）——不在本任务范围，签核单相应栏目保持空缺。
