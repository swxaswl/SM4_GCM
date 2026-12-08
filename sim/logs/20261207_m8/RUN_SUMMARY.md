# M8 gcm_regs TB 回归归档 — 2026-12-07（小孙，仿真验证）

## 1. 范围
- TB：tb/unit/tb_unit_gcm_regs.sv（新建）；DUT：rtl/gcm_regs/gcm_regs.sv（M8 交付件，未改动）
- 期望值唯一来源：doc/icd_draft_v0.1.md §7 v0.5 冻结映射（规则 §7.3）；行为口径按 doc/m8_gcm_regs_rtl_selfcheck.md §7.1~§7.4
- 用例：TC-RST-1R-A（复位值）/ TC-LITE-1A（23 项冻结映射逐寄存器写后读回，含 4 流 0x100+n×0x40）/
  TC-LITE-1B（保留地址写忽略/读 0/恒 OKAY + RO 写忽略）/ TC-LITE-1C（AW 先/W 先/同拍 + WSTRB 字节生效）/
  TC-OBS-1B（32b 自然回绕）/ TC-OBS-1A（已知事件数计数读回，E1/E6 合并脉冲 1:1 口径〔D-13〕）/
  TC-OBS-1C（ERR_FLAG 6 位逐位 W1C + 同拍置位优先双向）/ TC-RST-1R-B（SOFT_RST 自清零+单拍脉冲）/
  TC-SIDEBAND-1（KEY/IV 装载侧带 4 流 valid/数据时序）

## 2. 结果（服务器 10.10.30.100，VCS V-2023.12-SP1）
| 项 | 命令 | 结果 |
|---|---|---|
| TB 回归 | `make run TB=tb_unit_gcm_regs`（sim/Makefile） | judge=**PASS**，9/9 用例 PASS，err=0 |
| 写读一致率 | TB [CONSISTENCY] | **285/285 = 100%** |
| lint | `make lint` + `verilator --lint-only -sv -Wall --top-module gcm_regs` | EXIT=0，UNDRIVEN=0、UNUSED=0、%Warning=0 |
| 覆盖率 | `make coverage TB=tb_unit_gcm_regs`（urg） | LINE 97.01 / BRANCH 86.41 / COND 86.81 / FSM 75.00 / TOGGLE 43.73（SCORE 77.79） |
| 回归（基线不回退） | `make regression` | **total=6 pass=6 fail=0**（tb_unit_gcm_ctr / sm4_key_exp / sm4_enc_core / ghash_core / ghash_tag / gcm_regs 全 PASS） |

## 3. 行为验证要点（对 M8 自审 §7）
- 32b 自然回绕：PERF_BYTE_CNT 以 +255/拍造 16,843,009 拍跨 0xFFFF_FFFF（边界值读回 0xFFFF_FFFF、再 +255 读回 254）✓
- W1C 同拍置位优先：flag=0 与 flag=1（粘滞）两方向逐位（E1~E6）验证，同拍 W1C+脉冲后位保持 1、计数器一次事件计一次 ✓
- ERR_FLAG 6 位逐位 W1C、写 0 无效、STRB[0]=0 不清 ✓；E6 仅置标志无计数器（8 计数器零变化逐项核对）✓
- SOFT_RST：写 1 读 0 自清零、o_soft_rst_req 恰 1 拍脉冲 ✓
- 侧带：CTX_CTRL 写提交沿出 valid，o_key_data/o_iv_init=寄存器当前值（{W3..W0}/{W2..W0} 字序），流间独立 ✓
- VERSION 实测 0x0001_0000（ICD 仅冻结 RO 语义，数值 M8 自定【AI 提案】——观察项）

## 4. 证据文件（本目录）
make_run.log / make_lint.log / lint_m8_regs.log / make_coverage.log / make_regression.log /
simv_tb_unit_gcm_regs.log / vcs_tb_unit_gcm_regs.log / vlogan_lib_rtl.log / vlogan_lib_tb.log /
reg_tb_*.log（6 件）/ urg_dashboard.txt、urg_hierarchy.txt、urg_modinfo.txt、urg_modlist.txt、
urg_tests.txt、urg_session.xml / console_summary.log

## 5. 残余与未决
- 覆盖率 BRANCH 86.41 / COND 86.81 < 计划 90% 门禁口径（TC-COV-1 为项目级签核项）：缺口=FSM default 分支、
  响应恒 OKAY 分支（bresp/rresp 无错误路径）、AXI 状态机复位分支等不可达/结构性分支——待覆盖分析定性（豁免或补激励）。
- +1 计数器（ENC/DEC/ERR 类）完整 2^32 回绕未直接仿真（需 42.9 亿事件），以同构 PERF 累加器验证回绕语义。
- TOGGLE/FSM 偏低为单元 TB 常态（位翻转/状态空间大），不作 M8 单元签核判据。
- 计划 §6 #5 勘误已落 doc/verification_plan_draft_v0.3.md（§6 #5 + §9 #13）。
