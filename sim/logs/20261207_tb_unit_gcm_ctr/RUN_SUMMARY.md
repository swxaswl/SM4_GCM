# DUT 联调冒烟 TC-INFR-1 运行汇总（INFRA-1）— 2026-12-07

执行人：小孙（仿真验证）| 服务器：10.10.30.100 | VCS V-2023.12-SP1 + Verdi V-2023.12-SP2
命令：`make run TB=tb_unit_gcm_ctr`（COV=1 一次）、`make lint`、`make coverage TB=tb_unit_gcm_ctr URG=$VCS_HOME/linux64/bin/urg1`
归档约定：D-2026-12-07-2（本目录 = sim/logs/20261207_tb_unit_gcm_ctr/，服务器侧与本地同步；本地 urg 文本报告受 E-SafeNet 落盘加密，以服务器侧明文为准）

## 1. 编译（TC-INFR-1 判据①：error=0 ✅）
- vlogan lib_rtl（sm4_gcm_pkg.sv + gcm_ctr.sv）+ lib_tb（公共包 + tb_unit_gcm_ctr.sv）：Error-[ 计数 = 0
- vcs elab：0 error(s)；simv 运行正常，$finish @235ns
- 证据：vlogan_lib_rtl.log / vlogan_lib_tb.log / vcs_tb_unit_gcm_ctr.log

## 2. 冒烟比对（TC-INFR-1 判据②：不一致数=0 ❌ → 18，RTL 缺陷）
- 用例矩阵：TC-INFR-1A（GCM-D01 IV 全 0，payload=1 尾拍截断）、1B（D01 满 KS 块序 payload=4）、
  1C（GCM-R001 IV=9075b1…3142，payload=5 两拍）、1D（GCM-D09 IV=000102…0a0b，payload=8 两拍 +4 步进）
- 驱动链路（golden 期望文件 → TB → DUT → 比对）全通：IV 写（单拍 IV_RELOAD）→ pkt_start（IDLE 采样）
  → J0 1 拍登记延迟 → adv 逐拍推进 → 末拍 i_blk_last 回 IDLE，均按 M4 时序契约
- 期望值来源（红线合规）：golden 文件 IV/KS_N/PT_LEN + 期望格式 §3.1（KS 第 i 块=E_K(inc32^i(J0))），
  块号期望 = {IV, 2+j} ↔ golden KS 块序 j+1；未读 DUT 内部信号
- **MISMATCH_COUNT=18**：全部为 o_ctr_blocks 槽位恒 X → DEF-2026-12-07-1（o_ctr_blocks 端口未驱动）
- 通过项：o_j0={IV,1}、o_j0_valid（J0/RUN 高、IDLE 低）、o_ctr_valid 尾拍截断掩码、o_sid、无 E1、IDLE 返回
- 证据：simv_tb_unit_gcm_ctr.log（[SMOKE] 段 + TB_RESULT: FAIL(err=18)）

## 3. 覆盖率（M4 范围实测，仅证据不做门槛）
- 手段：make run COV=1（-cm line+cond+branch+fsm+tgl）+ urg 双 vdb（设计 vdb + 测试 vdb）
- vdb 语义实测（V-2023.12-SP1）：-cm_dir X 产出 X.vdb；Makefile 已改为
  vcs_work/simv_<TB>.vdb（设计）+ vcs_work/cov_<TB>.vdb（测试）双 vdb 合并进 urg
- urg 报告：本目录 urg_report/（服务器侧明文）；数值（TOTAL / gcm_ctr）：

| 范围 | SCORE | LINE | COND | TOGGLE | FSM | BRANCH |
|---|---|---|---|---|---|---|
| tb_unit_gcm_ctr | 52.37 | 93.53 | 50.00 | 14.33 | -- | 51.61 |
| LIB_RTL.gcm_ctr（M4） | 61.45 | 92.86 | 81.58 | 25.69 | 50.00 | 57.14 |
| 合计 | 59.19 | 93.44 | 77.27 | 21.92 | 50.00 | 53.33 |

（FSM 50%：4 态仅 IDLE/J0/RUN 实测，OVF 超限态未激励（>2^32-2 块不在冒烟范围）；
TOGGLE 偏低因 o_ctr_blocks 恒 X 无翻转 + 冒烟激励量小，属预期）

## 4. lint 实测（工具能力结论）
- verilator 4.038 2020-07-11 对 M4 真实 RTL **可直接跑**（无需 svlint 兜底）：
  `verilator --lint-only -sv -Wall -f flist_lib_rtl.f --top-module gcm_ctr -I../rtl`
- 真实输出 4 条（lint_m4.log）：UNDRIVEN o_ctr_blocks（→ DEF-2026-12-07-1 实锤）、
  UNUSED w_sid / w_j0 / w_ctr_blocks（w_ctr_blocks 只写不读同源）
- 工具能力结论：verilator 4.038 支持本工程 SV 语法（package/always_ff/always_comb/流内声明），
  lint 门禁可用；退出码 2（warning 当 error）符合"不用 || true 吞错"约定
- 框架修正记录：lint 目标 top-module 选取排除 *_pkg.sv（原取首个文件会选中 package）

## 5. 服务器工具链问题记录（能力结论）
- urg 包装脚本（$VCS_HOME/bin/urg）在 Ubuntu 22.04 上 arch 探测（vcs -location）失败 →
  包装脚本报 vcsMsgReport 丢失退出；**替代方案**：直调真实二进制
  `$VCS_HOME/linux64/bin/urg1`（需 LD_LIBRARY_PATH=$VCS_HOME/linux64/lib），实测可用
- urg1 选项为 `-report <dir>`（无 -reportdir），Makefile coverage 目标已修正

## 6. 遗留
- DEF-2026-12-07-1 OPEN：TC-INFR-1 判据② 未达成（18≠0），修复后回归关闭
