# DEF-2026-12-07-1 回归关闭复跑 TC-INFR-1 运行汇总 — 2026-12-07

执行人：小孙（仿真验证）| 服务器：10.10.30.100 | VCS V-2023.12-SP1 + Verdi V-2023.12-SP2
命令：`make run TB=tb_unit_gcm_ctr`（COV=1 一次）、`make lint`、`make coverage TB=tb_unit_gcm_ctr URG=$VCS_HOME/linux64/bin/urg1`
脚本：scripts/remote_dut_smoke_fix.py（与首轮 scripts/remote_dut_smoke.py 同流程同激励同判据，仅归档目录改为本目录）
归档约定：D-2026-12-07-2（本目录 = sim/logs/20261207_tb_unit_gcm_ctr_fix/，与首轮 sim/logs/20261207_tb_unit_gcm_ctr/ 分开，首轮证据保留不覆盖；本地 urg 文本受 E-SafeNet 落盘加密，以服务器侧明文为准）

## 1. 冒烟比对（TC-INFR-1 判据：MISMATCH_COUNT=0 ✅）
- 用例矩阵与首轮完全一致：TC-INFR-1A（GCM-D01 IV 全 0，payload=1 尾拍截断）、1B（payload=4）、
  1C（GCM-R001 IV=9075b1…3142，payload=5 两拍）、1D（GCM-D09 IV=000102…0a0b，payload=8 两拍）
- 1A×1 + 1B×4 + 1C×5 + 1D×8 = 18 处块号槽位全部比对通过（首轮 18 处恒 X 全部归零）
- `[SMOKE] MISMATCH_COUNT=0` / `[TESTCASE] TC-INFR-1 : PASS (mismatch=0)` / `ALL TESTS PASSED` / `TB_RESULT: PASS`
- 用例汇总：total=8 PASS=8 FAIL=0；MAKE_RUN_EXIT=0
- 证据：simv_tb_unit_gcm_ctr.log（本目录，服务器侧同路径 sim/logs/20261207_tb_unit_gcm_ctr_fix/）

## 2. lint（4 条报警全清 ✅）
- `make lint`（verilator --lint-only 优先）：LINT_EXIT=0，日志零 %Warning
- 对照首轮 lint_m4.log 4 条（UNDRIVEN o_ctr_blocks + UNUSED w_sid/w_j0/w_ctr_blocks）→ 全部消失
- 证据：lint_m4.log（本目录）；修复期自测证据：服务器 sim/vlogan_m4_fix/lint_m4_fix.log

## 3. 覆盖率（COV=1 重跑，仅证据不判门槛）
- 手段：make run COV=1（-cm line+cond+branch+fsm+tgl）+ urg1 双 vdb 合并（URG_EXIT=0）
- urg 报告：本目录 urg_report/（服务器侧明文）；数值对照首轮：

| 范围 | 轮次 | SCORE | LINE | COND | TOGGLE | FSM | BRANCH |
|---|---|---|---|---|---|---|---|
| 合计 | 首轮 | 59.19 | 93.44 | 77.27 | **21.92** | 50.00 | 53.33 |
| 合计 | 本次 | 61.71 | 91.77 | 77.27 | **38.39** | 50.00 | 51.11 |
| LIB_RTL.gcm_ctr | 首轮 | 61.45 | 92.86 | 81.58 | **25.69** | 50.00 | 57.14 |
| LIB_RTL.gcm_ctr | 本次 | 63.73 | 92.11 | 81.58 | **37.81** | 50.00 | 57.14 |

- Toggle 回升：合计 21.92→38.39、gcm_ctr 25.69→37.81（o_ctr_blocks 修复后由恒 X 变为正常翻转，符合预期）
- FSM 仍 50%（OVF 超限态未激励，>2^32-2 块不在冒烟范围）；LINE/BRANCH 小幅波动系 RTL 删 3 冗余寄存器后分母变化，仅记录不判门槛

## 4. 判读结论
- TC-INFR-1 回归 **PASS**（MISMATCH_COUNT=0），DEF-2026-12-07-1 满足 §5 关闭判据 → CLOSED
- 证据链闭环：首轮 FAIL(MISMATCH_COUNT=18, TB_RESULT: FAIL) → xiaohao 修复（FF 直写端口+清 3 冗余寄存器，
  lint UNDRIVEN/UNUSED=0）→ 本次复跑 PASS(MISMATCH_COUNT=0, TB_RESULT: PASS) + lint 0 报警
