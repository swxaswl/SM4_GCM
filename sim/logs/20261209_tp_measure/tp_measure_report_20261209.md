# TC-TP 吞吐实测报告（验证门首棒 D-2026-12-09-2）— 状态：被 DEF-2026-12-09-1 阻塞

日期 2026-12-09｜小孙｜口径零改动〔D-2026-12-07-12/16、②-16/②-19/②-21〕

## 1. 吞吐数值表（判据：各组 ≥100Gbps，全窗口毛吞吐）
| 用例 | 定长 64KB | 随机≥1500B | 判定 |
|---|---|---|---|
| TC-TP-1（ENC） | 未测出（无输出） | 未测出 | BLOCKED→FAIL |
| TC-TP-1D（DEC） | 未测出 | 未测出 | BLOCKED→FAIL |
| TC-TP-1F（全双工） | 未测出 | 未测出 | BLOCKED→FAIL |
| TC-TP-2（空隙，观察） | 未测出 | 未测出 | BLOCKED |

## 2. 证据
- 编译：vlogan+vcs 通过（simv_tb_tp_measure）；AXI-Lite 配置/回读全绿（VERSION=0001_0000、KEY 回读一致）。
- 阻塞点：S_AXIS_ENC 仅接受 10 拍（skid2+fifo8 满）后 tready 恒 0、M_AXIS 零输出、ERR 口零脉冲；
  MODE=1 旁路对照同样冻结（tp_smoke_bypass.log）→ 非密钥/配置问题，M7→M6 消费链断。
- XOR 通道：已建成（回环恒等逐字节比对，A/D 影子在线 + C 相位捕获后补比对 + capC/capA 一致性），
  因零输出未能产生比对样本（mismatch=0 不构成有效证据，不作 PASS 依据）。
- 归档：sim/logs/20261209_tp_measure/（console、FIXED/RANDOM/bypass 日志、TB 快照、runner）。

## 3. 形式化工具 license 探测（F1~F8 前置）
- VC Formal：**目录存在** /opt/synopsys2023/vc/vc_formal（二进制/许可可用性待 `vcf -h`+lmstat 复核）；
- JasperGold：未安装（find 无）；SymbiYosys/yosys：未安装（which/find 无）；
- 可用替代：verilator（/usr/bin）、SpyGlass（/opt/synopsys2023/spyglass，可做 lint/CDC）、
  Formality（/opt/synopsys2023/fm，等价性）；lmutil 未在常规路径（scl 目录存在，许可查询待补）。
- 结论：F1~F8 形式签核首选 VC Formal（待许可复核），Jasper/SBY 路线不可用——残余风险需在验证计划中声明。

## 4. ③ 填充落差定论（小豪 M6 "~1/3 填充" 疑点）
**本次无法定论**——实测被 DEF-2026-12-09-1 阻塞，无吞吐样本；待缺陷修复后以本 TB 复测口径为准（不变）。

## 5. 已尝试（根因排查）
1) TB 阻塞赋值驱动→同沿竞态（BRESP/RRESP 假超时）：全驱动改 NBA，AXI-Lite 转全绿；
2) SOFT_RST 死锁假说：撤回（系竞态假象）；改 IV_RELOAD 归位 IV〔②-6〕；
3) CORE_EN 前置 + 2µs CDC 安定期 + 旁路对照冒烟：旁路同样冻结→定位 M7/M6 输入消费链（RTL/集成缺陷面）。
红线遵守：未改 RTL、未调判据；无数据不报数。

## 6. 下一步
① 小刘定位/修复 DEF-2026-12-09-1（M7 FIFO pop→M6 输入 ready 断点）；② 修复后 `python scripts/remote_tp_measure.py`
一键复测四组（TB/runner 已就绪，判据与 XOR 通道零改动）；③ vc_formal 许可复核（lmstat）后启动 F1~F8。
