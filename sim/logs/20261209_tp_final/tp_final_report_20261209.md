# TC-TP 性能复测（GCM 双断点修复后）— 2026-12-09 22:10~22:50｜小孙
派单 D-2026-12-09-22；口径 D-11 如实出数不设门槛、判据零改动；RTL 零改动（仅 md5 同步既有修复，
gcm_ctl.sv=941fad58… 本地↔远端一致，0 上传）；TB 打点关闭（+TP_PROBE 未启用，纯测量）；
重编 1 次通过（MAKE_RC=0，lib_rtl 全量重分析含 gcm_ctl.sv:553 sid 直算 + :842 ks_cnt 结存）。

## 1. 性能数值表（TP-MEAS 口径全部未测出；HB 粗算参考值如实标注）
| 用例 | FIXED 64KB | RANDOM ≥1500B | 说明 |
|---|---|---|---|
| TC-TP-1 ENC[A] | TP-MEAS 未出；HB 粗算 in=2.93/out=2.92 Gbps | 未出；in=3.01/out=2.85 Gbps | 50ms 全局超时，测量窗未收口 |
| TC-TP-1D DEC[B] | 未测出（相位 B 未达：A 未收口） | 同 | dec_done=0 |
| TC-TP-1F 全双工[C] 两方向 | 未测出（相位 C 未达） | 同 | — |
| TC-TP-2 gap[D]（观察） | 未测出 | 未测出 | 回退组 PHASES=ABCD 亦滞留 A |

判据对照：HB 粗算 ~2.9 Gbps ≈ 线路 102.4G 的 2.9%，**远低于 ≥100Gbps 判据**（TP-MEAS 正式值无样本，不作 PASS/FAIL 判定）。

## 2. 1095 冻结解除确认：**已解除（CONFIRMED）**
- FIXED：in_beats=285729 / out_beats=284672（50ms 终值，全程单调推进）；RANDOM：293637/278326。
- 对照上轮 1095 拍 s_rdy=0 恒冻结：本轮 in/out 同步流动、out 恒滞后 in ~1 包（1057 拍≈64KB）。

## 3. GCM 域 XOR mismatch 计数
XOR-FAIL=0，但 **比对样本=0**（dec_done=0、XOR-CHK 行未打印）——空证据，不作 PASS 依据（同 D-11 口径）。

## 4. ③ 填充落差定论（~1/3 填充疑点）：**不成立（当前主落差另有断点）**
- 「1/3 填充」预测单流 ≈34 Gbps（m6 自审 §8.6）；实测毛吞吐 ~2.9 Gbps，比该预测还低 ~12 倍 ⇒ 1/3 填充**非当前主导项**。
- 实测瓶颈：① s_rdy 反压——s_val 恒 1（4997/4999 采样）而接收占空仅 ~2.9%（in_beats 速率 5.7 拍/µs @200MHz）；
  ② **尾包滞留（新发现，建议立单）**：PPS=2 时 8 包入 7 包出（in=8192/out=7168 永久冻结，恰好 1024 拍=1 个 64KB 包），
  RANDOM 同构（3037/3005，滞 2KB）⇒ 末包不交付致 wait(enc_out_beats>=exp_beats) 永不满足，A 相位无法收口。
- 1/3 填充上限（~34G）待上述断点解除后才有意义，届时以本 TB 同口径复测定论。

## 5. byp 域现状（不判 FAIL，DEF-2026-12-09-3/D-22 已知）
in/out 8192/8192 全流、dec_done=3、XOR-FAIL 8 行（pos=0..7 首拍错位）——与 D-22 定位一致，仅记录。
TC-BYP-2 配置切换闭环**未加跑**（非强制项，预算内让位于主测量）。

## 6. 执行记录
1. md5 同步 OK（0 上传）→ make 重编 attempt1 OK。
2. 主测（恢复原文）：`+TP_DIST=FIXED/RANDOM +TP_SEED=1 +TP_PHASES=ABC +TP_PPS=300` 并行——
   均 [TP-TIMEOUT] 50ms、TB_RESULT=FAIL、无 TP-MEAS（1.23M 拍激励 @5.7 拍/µs 需 ~215ms，超窗）。
3. 回退出数（已记录参数）：`+TP_PPS=2 +TP_PPS_GAP=2 +TP_PHASES=ABCD`，FIXED/RANDOM 各 1 次——同无 TP-MEAS（尾包滞留）。
4. 同根因无 TP-MEAS 共 4 轮，达阈值即停，未再重试。

## 7. 归档（D-2）sim/logs/20261209_tp_final/
remote_tp_final.py、console_tp_final.log、tp_final_make.log、tp_final_{FIXED,RANDOM}_pps300.log、
tp_final_{FIXED,RANDOM}_pps2_abcd.log、tp_final_byp_smoke.log、本报告。
