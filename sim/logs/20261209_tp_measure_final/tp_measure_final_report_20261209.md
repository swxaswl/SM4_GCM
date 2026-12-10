# TC-TP 性能数值测量（终测）— 2026-12-09 20:44~21:15｜小孙
口径：D-2026-12-09-11 不设达标门槛、如实出数；判据零改动、未改 RTL、未重编译（simv_tb_tp_measure 12-09 19:37 版）。

## 1. 性能数值表（如实：全部未测出）
| 用例 | FIXED 64KB | RANDOM ≥1500B | 实测参数 |
|---|---|---|---|
| TC-TP-1 ENC | 未测出（相位A冻结零输出） | 未测出（同） | PPS=300/PPS=2，SEED=1，50ms 全局超时 |
| TC-TP-1D DEC | 未测出（相位B未达） | 未测出 | 同上 |
| TC-TP-1F 全双工 ENC+DEC | 未测出（相位C未达） | 未测出 | 同上 |
| TC-TP-2 gap（观察） | 未测出（相位D未达） | 未测出 | PPS_GAP=2 |

## 2. XOR mismatch 计数
- GCM 域：**0 样本**（零输出无比对样本；mismatch=0 为空证据，按 D-2026-12-09-3 第4项不作 PASS）。
- byp 域（不判 FAIL，DEF-2026-12-09-3 已知错位）：XOR-FAIL **8 行**（首拍 pos=0..7，exp=00/1d/3a… got=af/cc/e9…），in/out 8192 全流、dec_done=2。

## 3. 执行记录（4 组独立出数尝试 + 1 参数调整）
| # | 命令（服务器 /home/songwenlong/work/SM4_GCM/sim） | 结果 |
|---|---|---|
| 1 | `./vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_SEED=1 +TP_PHASES=ABC +TP_PPS=300 -l vcs_work/log/tp_meas_short.log`（恢复原文） | [PHASE] A → in_beats=1095 冻结（s_rdy=0 恒、out_beats=0）→ [TP-TIMEOUT] 50ms → FAIL，无 TP-MEAS |
| 2 | 同上改 `+TP_DIST=RANDOM`（并入 #4 并行执行） | in_beats=739 冻结（历史 19:53 轮），同 FAIL |
| 3 | 全双工组：grep TB 确认相位语义 **A=ENC/B=DEC/C=全双工(FD)/V=FD补比对/D=gap(TC-TP-2)；无 F 相位**，全双工即 C，用 PHASES=ABCD | 未达（相位 A 即冻结） |
| 4 | 参数调整（item4）：`+TP_PPS=2 +TP_PPS_GAP=2 +TP_PHASES=ABCD`，FIXED 与 RANDOM 双分布并行 | 两组同样相位 A 冻结、无 TP-MEAS（冻结点与 PPS 无关） |

同根因失败 ≥2 次（含历史 2 轮）达停滞阈值，停报回。

## 4. 关键更正（需经理裁决）
交接检查点 §2-1「GCM 数据通路已通（in/out 8192 全流、GCM 模式 XOR=0）」**与实测不符**：
- "8192/8192 全流"证据实为 **byp 冒烟**（sim/logs/20261209_tp_measure/tp_smoke_bypass.log，且内容错位=DEF-2026-12-09-3）；
- "GCM XOR=0" 为零输出下 XOR-FAIL 计数=0 的**空证据**（零样本）；
- GCM 模式实为冻结演进 10（DEF-1 前）→74（DEF-1 后）→1095/1101（③采样拍差修复后，本轮/17:50 复测）——**消费/发射链残余断点未解除**，归属 DEF-2026-12-09-1 残余域/DEF-5 延伸（D-2026-12-09-5）。

## 5. 归档（D-2）sim/logs/20261209_tp_measure_final/
tp_meas_short.log、tp_final_fixed_pps2.log、tp_final_random_pps2.log（本轮 3 份服务器实测）、tp_smoke_bypass.log（byp 域对照副本）、本报告。
