# M2/M3 KAT 仿真（TC-ALG-1/2、TC-KEY-1 M2 部分）运行汇总 — 2026-12-07

执行人：小孙（仿真验证）| 服务器：10.10.30.100 | VCS V-2023.12-SP1 + Verdi V-2023.12-SP2
命令：`make run TB=tb_unit_sm4_key_exp`、`make run TB=tb_unit_sm4_enc_core`、`make regression`、
`make coverage TB=… URG=$VCS_HOME/linux64/bin/urg1`（COV=1，LD_LIBRARY_PATH 修 libhvpapi）、`make lint`
脚本：scripts/remote_kat_m2m3.py（paramiko 密码通道，source /opt/tools/synopsys/env.sh）
归档约定（D-2）：本目录 = sim/logs/20261207_kat_m2m3/（服务器侧同路径，tgz 回传后解开；
本地 .log 明文存档；console_phase_*.log 为远程执行控制台全程）

## 1. 用例结果（判据全部达成 ✅）
| 用例 | TB | 判据 | 结果 | 证据 |
|---|---|---|---|---|
| TC-ALG-2 | tb_unit_sm4_key_exp | RK 与标准附录 A.1 逐个一致，不一致数=0 | **PASS mismatch=0**（4 流 × RK[0..31] = 128/128 全对） | simv_tb_unit_sm4_key_exp.log |
| TC-KEY-1（M2 语义） | tb_unit_sm4_key_exp | 在途包按旧钥 + 包边界原子切换新钥 + 其他流不变 | **PASS mismatch=0** | 同上 |
| TC-ALG-1A | tb_unit_sm4_enc_core | KAT A.1 CT 逐字节一致（N=4 流 × 4 lane） | **PASS mismatch=0**（16/16） | simv_tb_unit_sm4_enc_core.log |
| TC-ALG-1B | tb_unit_sm4_enc_core | 跨流 key-mux：sid1=GCM-D05（CT'=KS 第 1 块）交错比对 | **PASS mismatch=0**（20/20） | 同上 |

- 期望值来源（红线 §7.3）：sm4_block_kat_v0.txt（KEY/PT/CT/RK）+ gcm_vectors_v0.txt（GCM-D05 KEY/RK/IV/KS）
  + expected_file_format.md §3.1（KS 第 1 块=E_K({IV,32'd2})）；golden_lib 指纹对账通过（GmSSL 3.2.0 7c9f029…）
- 首个不匹配位置：无（全部用例 0 错误）；流水延迟观测 4 拍一致=34 周期（输入捕获拍起算 33，符合 M3 契约）

## 2. 回归（PASS 计数落盘 ✅）
`make regression`：**total=3 pass=3 fail=0**（tb_unit_gcm_ctr / tb_unit_sm4_key_exp / tb_unit_sm4_enc_core）
证据：reg_tb_unit_*.log（3 份）；M2/M3 新增未破坏 tb_unit_gcm_ctr 基线

## 3. 覆盖率（COV=1 + urg1 双 vdb，仅证据不判门槛）
| 范围 | SCORE | LINE | COND | TOGGLE | FSM | BRANCH |
|---|---|---|---|---|---|---|
| tb_unit_sm4_key_exp 合计 | 55.53 | 74.72 | 55.56 | 10.33 | 75.00 | 62.07 |
| └ u_dut=sm4_key_exp | 63.96 | 68.51 | **100.00** | 12.99 | 75.00 | 63.30 |
| tb_unit_sm4_enc_core 合计 | 69.90 | 87.28 | 65.22 | 43.51 | 75.00 | 78.47 |
| └ u_enc_core=sm4_enc_core | 83.68 | **99.35** | 71.43 | 64.31 | -- | **99.62** |
| └ u_key_exp=sm4_key_exp | 63.88 | 68.51 | 100.00 | 12.97 | 75.00 | 62.92 |

- 门禁口径（行/分支/条件 ≥90%）本轮**未全达**：sm4_enc_core 行 99.35/分支 99.62 达标、条件 71.43 未达；
  sm4_key_exp 行 68.51/分支 63.30 未达（S 盒 256 项 case 单钥只能覆盖部分行；条件已 100%）。
  本轮任务范围=定向 KAT（单钥+单换钥），覆盖率仅随跑留证据；补覆盖需随机密钥回归（见 RUN 风险项）。
- 证据：urg_tb_unit_sm4_key_exp/、urg_tb_unit_sm4_enc_core/（dashboard.txt/hierarchy.txt）

## 4. lint（✅ 0 报警）
`make lint`（verilator --lint-only -sv -Wall，top=gcm_ctr，含 M2/M3 于 lib_rtl 表内）：
LINT_EXIT=0，lint_m2m3.log 零 %Warning / %Error

## 5. 缺陷与修复（本轮 2 项，均已闭环）
1. **验证环境问题**（非 RTL）：golden_file_pkg.commit_kat 按 expected_file_format.md §4 的 8 字段表
   校验，但 golden 生成器实际输出 `STREAM: 1`（§3 通用字段惯例）→ 解析报 "unknown field STREAM"。
   修复：commit_kat 接受并校验 STREAM==1（tb/common/golden_file_pkg.sv，TB 侧解析器）。
   **遗留提请**：expected_file_format.md §4 字段表应补列 STREAM（规格歧义，owner 小高/晓意裁决）。
2. **环境问题**：非交互 SSH 不加载 ~/.bashrc（内含 source /opt/tools/synopsys/env.sh）→ vlogan 找不到；
   urg1 缺 libhvpapi.so。修复：远程命令显式 source env.sh；urg1 前置
   `LD_LIBRARY_PATH=$VCS_HOME/linux64/lib`（沿用 remote_urg_probe6.py 已验证口径）。
- RTL 零改动（红线 ✅）；sm4_gcm_pkg.sv / M2↔M3 冻结契约零触碰（红线 ✅）

## 6. 风险与未决项
- R-A：sm4_key_exp 行/分支覆盖率 68.51/63.30 < 90% 门禁（S 盒 case 行为主因）——定向 KAT 之外需
  随机密钥回归补覆盖后按验收矩阵人工核对放行；
- R-B：TC-KEY-1 完整判据（换钥前后包 Tag 对双钥 golden）属 L2 与 M6/M4/M8/M9 联测范围，本轮只覆盖
  M2 语义（RK 表包边界行为）；
- R-C：KAT A.2 迭代 10^6（595298c7…）未跑（R-M2-6 留 M2/M3 联合回归，本轮范围外）；
- R-D：J0 空闲槽注入（i_j0_*）口未激励（M6 调度范围）；o_h_we/o_h_wdata 恒 0 预留口仅观测；
- R-E：TC-KEY-1 只测单流换钥 + 其余流隔离；多流并发换钥组合留 TC-STR-2/TC-PAR-1 细化。
