# TC-TP 四组吞吐复测报告（100G 判据首验）— 2026-12-09 17:50 run｜小孙

口径：判据零改动〔②-16 毛吞吐/全窗口/不扣 IFG，各组 ≥100Gbps〕；前置三断点修复（DEF-1 冷启动互锁 +
TB 编译 + ③采样拍差 w_pl_blkcnt_n）均已就位（本地↔远端 md5 全一致，0 上传，见 remote_tp_rerun_sync.py）。

## 1. 吞吐数值表（Gbps，M_AXIS 线路字节）
| 用例 | 定长 64KB | 随机≥1500B | 判定（≥100G） |
|---|---|---|---|
| TC-TP-1（ENC） | 未测出（TP-TIMEOUT 零输出） | 未测出（同） | **FAIL** |
| TC-TP-1D（DEC） | 未测出（相位 B 未达） | 未测出 | **FAIL** |
| TC-TP-1F（全双工） | 未测出（相位 C 未达） | 未测出 | **FAIL** |
| TC-TP-2（空隙，观察项） | 未测出（相位 D 未达） | 未测出 | 无数据（观察项） |

## 2. 症状与证据（两组分布同根因）
- 编译：vlogan+vcs 通过（tb_tp_measure+gcm_ctl 增量重编译，修复版 RTL）；AXI-Lite 配置/回读全绿。
- 冻结：in_beats 涨至 **1101** 后 s_rdy=0 恒定、m_val=0 恒定、ERR 口零脉冲 → 50ms 全局超时 TB_RESULT=FAIL。
- 性质：DUT 侧不收不发（非 TB 竞态；无 TP-WARN/无断言违例）；两组失败同根因，达 2 次阈值即停未重试。
- 演进：10（DEF-1 前）→74（DEF-1 后）→1101（③修复后）——三断点修复均有效果但**消费链仍有残余断点**，
  M_AXIS 零发射未解除；建议并入 DEF-2026-12-09-1 残余域（keystream/发射链）由小豪/小刘续查。

## 3. XOR mismatch 计数
比对样本 0（cmp_bytes=0）：零输出未能产生比对样本，mismatch=0 **不构成数据域证据**，不作 PASS 依据。

## 4. ③ 填充落差定论（小豪 "~1/3 填充" 疑点）
**仍无法定论**——无 TP-MEAS 样本；但可定性：输入侧接纳已从 10→74→1101 拍推进，"1/3 填充"的吞吐落差
度量必须等输出侧打通后由本 TB（口径不变）实测，当前不得引用任何填充比例结论。

## 5. 旁路域（MODE=1）
**断**：in_beats=1034 冻结、out_beats=0（byp 绕过 M2~M5 仍零输出 ⇒ 断点在 M6 消费/M7 输出侧）。
按指令不判 FAIL；已立单 doc/defect_DEF-2026-12-09-2_byp_domain_zero_output.md（建议小刘主查）。

## 6. 归档（D-2）
sim/logs/20261209_tp_rerun/：console、FIXED/RANDOM/bypass 三日志、runner×2、本报告。
