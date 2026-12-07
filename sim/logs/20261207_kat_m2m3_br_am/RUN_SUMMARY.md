# R-M2-8 移交回归（M2/M3 装载通道适配 + KAT 重跑）运行汇总 — 2026-12-07

执行人：小孙（仿真验证）| 服务器：10.10.30.100 | VCS V-2023.12-SP1 + Verdi V-2023.12-SP2
任务：M2/M3 已按 D-2026-12-07-7 完成接口改造（轮密钥真 BRAM + 装载通道 + M3 读出缓存），
TB 适配 + TC-KEY-1 按 T-L1~T-L7 重锚定 + KAT 回归重跑（期望值不变）。
命令：`make run/regression/coverage(COV=1+urg1)/lint`（脚本 scripts/remote_kat_m2m3_br_am.py，
paramiko 密码通道，source /opt/tools/synopsys/env.sh）。
归档：本目录 = sim/logs/20261207_kat_m2m3_br_am/（新目录，未覆盖旧归档 20261207_kat_m2m3/）。
**权威证据批次 = console_phase_full3.log 对应的服务器日志（20261207_kat_m2m3_br_am/ 内 .log）**；
console_phase_run/full/full2.log 为适配过程批次（full2 与 full3 仅差拍数核算显示修正）。

## 0. 结论
**回归全绿**：make regression total=3 pass=3 fail=0，全部用例 MISMATCH=0；lint 0 报警；
覆盖率无异常回落（DUT 条件覆盖 100% 保持，行/分支/装载通路 toggle 上升；FSM 差异为
新 RTL 分母变化的结构项，见 §3）。未改 RTL、未改判据语义（红线合规，§4）。

## 1. TB 适配要点（接口改造对齐，判据语义不变）
- tb_unit_sm4_key_exp.sv：删 o_rk_data 4096b 表口 → 改接装载通道
  `o_rk_load_{valid,sid,bank,addr,data} + i_rk_load_ready`（TB 模拟 M3 装载侧，ready 恒 1〔T-L7〕）
  + `o_rk_bank_sel`；新增 **M3 读出缓存替身**（影子缓存：握手字→rk_shadow[bank][sid][addr]，
  视图=rk_shadow[o_rk_bank_sel[sid]][sid][k]，行为与 M3 读出缓存一致）——只观察输出端口，
  红线合规。RK 比对双口径：①装载通道逐字 vs golden RK（端口直采）②读出视图整表 vs golden RK
  （原 o_rk_data 切片判据的替身口径，布局/语义不变）。
- tb_unit_sm4_enc_core.sv：M2 装载通道 + o_rk_bank_sel→i_rk_bank_sel 会签逐信号直连（M3 为真实
  装载侧握手）；TC-ALG-1B 换钥生效等待由「固定 40 拍」重锚定为 `t_wait_bank_flip`（o_rk_bank_sel
  翻转端口观测 = EXPAND→LOAD 32 字→COMMIT〔T-L7〕→ 新钥生效〔T-L3〕）。
- TC-KEY-1（M2 语义）按 T-L1~T-L7 重锚定：换钥全程=EXPAND(32 拍)→LOAD(32 字)→COMMIT 等待；
  包边界生效语义判据不变（在途包旧钥/原子切换/其余流隔离，观测点 1/2/3 结构原样保留）。
- 随行端口级契约检查（全部通过）：
  T-L1 addr=0..31 顺序/批 32 字/批内 sid 恒定/目标 bank=非活跃 bank（=T-L5 活跃侧不被写）；
  T-L2 bank 翻转仅在 i_ctx_idle=1 拍且该流恰完成 32 字；T-L4 翻转条件同 T-L2 检查；
  T-L6 复位后 o_rk_valid=0、复位期无装载发射；T-L7 反压/分批抽测窗口 A/B/C（ready=0 源端暂停：
  待发字保持稳定、不丢不重、FSM 保持、末字（addr=31）暂停发射）。

## 2. 用例结果（期望值不变：sm4_block_kat_v0.txt / gcm_vectors_v0.txt）
| 用例 | TB | 判据 | 结果 | 证据 |
|---|---|---|---|---|
| TC-ALG-2 | tb_unit_sm4_key_exp | RK 与 GB32907-A1 标准逐个一致，不一致数=0 | **PASS mismatch=0**（装载字 128/128 + 视图 128/128） | simv_tb_unit_sm4_key_exp.log |
| TC-KEY-1（M2 语义，T-L 重锚定） | tb_unit_sm4_key_exp | 在途包按旧钥 + 包边界原子切换 + 其他流不变 | **PASS mismatch=0**（装载批 32/32=GCM-D05 RK；EXPAND+LOAD=71 拍含反压抽测 6 拍，契约 ≥65 拍达成） | 同上 |
| TC-ALG-1A | tb_unit_sm4_enc_core | KAT A.1 CT 逐字节一致 | **PASS mismatch=0**（16/16） | simv_tb_unit_sm4_enc_core.log |
| TC-ALG-1B | tb_unit_sm4_enc_core | 跨流 key-mux（sid1=GCM-D05 CT'=KS1）交错比对 | **PASS mismatch=0**（20/20；换钥全程 66 拍=EXPAND→LOAD 32 字→COMMIT〔T-L7〕） | 同上 |
| tb_unit_gcm_ctr 基线 | tb_unit_gcm_ctr | 原判据 | **PASS**（基线不回退） | reg_tb_unit_gcm_ctr.log |

- 期望值来源（红线 §7.3）：golden 文件字段（KEY/PT/CT/RK/IV/KS）；golden_lib 指纹对账通过
  （GmSSL 3.2.0 7c9f029…）。
- 回归：`make regression` **total=3 pass=3 fail=0**（reg_tb_unit_*.log 3 份）。
- 流水延迟观测：4 拍一致=34 周期（33 契约口径，与基线一致）。

## 3. 覆盖率（COV=1 + urg1 双 vdb，随跑留证据；vs 基线 20261207_kat_m2m3）
| 范围 | SCORE | LINE | COND | TOGGLE | FSM | BRANCH | 与基线对比 |
|---|---|---|---|---|---|---|---|
| tb_unit_sm4_key_exp 合计 | 68.43 | 76.93 | 75.44 | 59.01 | 66.67 | 64.08 | TOGGLE 大幅↑（10.33→59.01，装载通路口激励） |
| └ u_dut=sm4_key_exp（DUT） | 74.49 | 71.17 | **100.00** | 69.40 | 66.67 | 65.22 | LINE 68.51→71.17↑、COND 100% 保持、BRANCH 63.30→65.22↑ |
| tb_unit_sm4_enc_core 合计 | 73.59 | 87.58 | 70.00 | 64.74 | 66.67 | 78.94 | LINE/BRANCH/TOGGLE 持平或↑ |
| └ u_enc_core=sm4_enc_core | 83.35 | **99.35** | 70.00 | 64.41 | -- | **99.62** | LINE/BRANCH 与基线持平（99.35/99.62） |
| └ u_key_exp=sm4_key_exp | 70.00 | 71.17 | 78.57 | 69.10 | 66.67 | 64.49 | LINE/BRANCH↑；COND=反压组合在本 TB 不可达（见归因 1） |

数值取各 TB 本批 urgency 报告（dashboard.txt/hierarchy.txt，权威批次 full3）。
**差异归因（无异常回落）**：
1. COND：sm4_key_exp 在 tb_unit_sm4_key_exp 运行 = 28/28 **100%**（首轮 22/28=78.57%——缺
   `i_rk_load_ready=0` 反压组合；已由 T-L7 反压抽测窗口 A/B/C 补齐并复测确认 100%）。
   在 tb_unit_sm4_enc_core 运行 = 78.57%：该 TB 经真实 M3 装载侧握手，M3 本版 o_rk_load_ready
   恒 1〔T-L7〕→ 反压组合在该运行**结构不可达**（组合已在 key_exp TB 覆盖，非激励损失）。
   sm4_enc_core 70.00%（基线 71.43→70.00 微降）= 新增读出缓存写条件 `i_rk_load_valid &&
   w_load_ready` 中 `w_load_ready` 恒 1〔T-L7 本版〕→ 该子项组合结构不可达，同上。
2. FSM 66.67%（基线 75%）：**分母变化**——新 RTL FSM 由 3 态变 4 态（+ST_KEY_LOAD），
   转移 4/6，状态 4/4 全覆盖、合法流弧 4/4 全覆盖；未覆盖 2 条=ST_KEY_EXPAND→IDLE、
   ST_KEY_LOAD→IDLE（均为**异步复位恢复弧**，仅运行中复位可触发，本轮回归范围外，见风险 R-2）。
3. BRANCH：IF@490 已 5/5=100%（反压分支补齐）；余量缺口=CASE@112 S 盒 256 项单钥覆盖
   162/257（与基线同因，随机密钥回归补，R-1）与 case default（4 状态编码全占用，结构不可达）。
4. TOGGLE 上升主因=装载通道/BRAM 读口/发射控制通路在本轮被真实激励。
证据：urg_tb_unit_sm4_key_exp/、urg_tb_unit_sm4_enc_core/（dashboard.txt/hierarchy.txt/modinfo.txt）。

## 4. lint（✅ 0 报警）
`make lint`（verilator --lint-only -sv -Wall，top=gcm_ctr，M2/M3 于 lib_rtl）：LINT_EXIT=0，
lint_m2m3.log 零 %Warning / %Error。（注：归档内 lint_m4.log 为服务器 vcs_work 既有 M4 日志、
通配 `cp lint_*` 顺带拷入，非本轮产物。）

## 5. 红线合规与缺陷
- RTL 零改动（✅）；sm4_gcm_pkg/ICD/寄存器映射零触碰（✅）；期望值只来自 golden 文件（✅）；
  判据语义未变（✅，TC-KEY-1 仅时序锚点按 T-L1~T-L7 重锚定，包边界生效判据原样）；
  旧归档 sim/logs/20261207_kat_m2m3/ 未覆盖（✅）。
- 缺陷：本轮 0（MISMATCH=0、T-L 契约检查 0 违约；判据与 T-L 契约无冲突，未触发停线条款）。
- 验证环境：新增脚本 scripts/remote_kat_m2m3_br_am.py（派生自 remote_kat_m2m3.py，仅改归档目录）；
  TB 侧一处自查修正：t_rk_stall_hold 占用拍数计数（stall_cycles）曾声明于 initial 局部作用域
  致模块级任务不可见，已移至模块级（编译前自查发现，未消耗失败预算）。

## 6. 风险与未决项
- R-1：sm4_key_exp S 盒 case 行/分支（162/257）<90% 门禁——定向 KAT 单钥所致，需随机密钥回归
  补覆盖（与基线同因，未恶化）；
- R-2：FSM 2 条异步复位恢复弧（EXPAND→IDLE/LOAD→IDLE）未覆盖——需运行中复位注入用例
  （T-L6 仅约定复位后行为，恢复弧建议列 TC-RST 专项，提请晓意/小宋裁决是否立项）；
- R-3：sm4_enc_core 读出缓存 `w_load_ready` 恒 1 组合结构不可达（T-L7 本版无反压）；
  未来 M3 支持反压时需补激励（T-L7 预留）；
- R-4：TC-KEY-1 完整判据（换钥前后包 Tag 对双钥 golden）属 L2 与 M6/M4/M8/M9 联测范围，
  本轮只覆盖 M2 语义（RK 表包边界行为）；
- R-5：KAT A.2 迭代 10^6（595298c7…）未跑（R-M2-6 留 M2/M3 联合回归）；J0 注入口未激励（M6 范围）；
  多流并发换钥留 TC-STR-2/TC-PAR-1；
- R-6：TC-KEY-1 反压抽测窗口为 T-L1/T-L7 契约场景（valid 可间断/分批、反压预留）；若项目裁定
  「本版反压路径不属验证范围」，可去掉窗口 A/B/C（判据不受影响，覆盖率 COND 将回落至 78.57%
  并按结构项记档）。

## 7. 证据清单（本目录）
- 服务器日志包：20261207_kat_m2m3_br_am.tgz / 解开目录 20261207_kat_m2m3_br_am/
  （vlogan_lib_rtl/tb.log、vcs_/simv_tb_unit_sm4_{key_exp,enc_core}.log、reg_tb_unit_*.log×3、
  lint_m2m3.log、urg_tb_unit_sm4_{key_exp,enc_core}/）。
- 远程控制台全程：console_phase_run.log（适配首跑）、console_phase_full.log（首轮全覆盖）、
  console_phase_full2.log（反压窗口批）、console_phase_full3.log（**权威批次**）、
  console_phase_archive.log。
- TB 源：tb/unit/tb_unit_sm4_key_exp.sv、tb/unit/tb_unit_sm4_enc_core.sv（git 工作区，R-M2-8 适配）。
