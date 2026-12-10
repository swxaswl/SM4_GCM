# TB 动缺陷修复 + DEF-6 一拍分辨探针 告（D-2026-12-10-1，2026-12-10，小孙）

> 环境：10.10.30.100 VCS V-2023.12-SP1；编译窗口 1 次（make flists run_analysis run_elaboration TB=tb_tp_measure，MAKE_RC=0）。
> 围：仅改 tb/feature/tb_tp_measure.sv（RTL 零改动，仅 md5 同步小豪 DEF-3 既有修复 gcm_axis_if/gcm_ctl 服务器）。
> 脚本：scripts/remote_tb_fix_def6_probe.py；日志归档本目录。

## 1. TB 修复 diff 说明（DEF-2026-12-09-3 发源，红线内）

`dec_driver(src=1)` 子回环空窗分支（原 :258）：sh_q 空且未收口时仅 `@(posedge); continue;`，TVALID/TLAST 保持上一已接收拍 → 空窗每拍被重复握手（重复 TLAST 拍=碎包源头）。
修复=空窗插气泡：`else begin s_dec_tvalid <= 1'b0; s_dec_tlast <= 1'b0; @(posedge clk_data); continue; end`（发起端可撤，前拍握手已完成，AXIS 规）。
判据/期望值/XOR/汇总逻辑零改动（git diff：157 插入中 156 行为 +TP_PROBE 观测打点，激励改动仅此 1 行）。

## 2. DEF-6 一拍分辨结论：候选②定案（desc 未 push），候选①排除

判据（DEF-2026-12-09-6 §4）：p8（pkt=7）desc push/concl 与 disc 事件。GCM PPS=2 测 +TP_PROBE（in_beats=8192=8×1024 入、out_beats=7168=7 包出、50ms 全局超时=DEF-6 复现）：

| 证据 | 行 | 结论 |
|---|---|---|
| `[DEF6-DESC] n=1..7`（仅 7 次 push）+ `[PDESC-ENC]` 最大 pkt=6，**p8（pkt=7）desc 未 push** | def3_probe_gcm.log | → 按判据**候选②（CHECK 空洞家族）定案** |
| `[DEF6-E2]` 全程 **0 命中**；已 push 7 desc 全部 **concl=1** | 同上 | **候选①（E2 口径错位 gcm_ctl:234）双证排除** |
| `[DEF6-DISC]`（ENC）=0、`[PDEC]` disc=0 | 同上 | p8 不是被 discard 路径吞掉（desc 从未建立） |
| `[PWR-ENC] pkt=7 SOP cyc=43538 real_start=400` 后**无 pkt=7 TLAST**（真实受理 1/1024 ） | 同上 | 机制细化：TLAST 未达写口→desc 无从 push |

**机制细化（移交小刘）**：desc 未 push 的直接原因不是 CHECK 拍（吞拍签名=1024 拍全受理但登记丢失），而是 **M6→M7 res 发射链在 p8 首拍后中断**（i_res_enc_valid=0，写口 ready/owner/used 均有余量）→ 断点应向 DEF-2026-12-09-1 残余域（M6 消费/发射链）收敛；候选②仅对"desc 未 push"表象成立。
**顺带新线索**：DEC 侧 7 desc **全部 concl=0→全部 discard**（`[DEF6-DDESC]/[DEF6-DDISC] n=1..7 pass_ok=0`）→ GCM 域 DEC 零输出（"XOR=0 零样本"旧疑）机制=concl=0 包丢弃，疑 E2 族在 DEC 域存活（本次探针仅打 u_ctl_enc E2，建议补 u_ctl_dec.w_e2_hit 打点分辨）。

## 3. byp 复测快照（TB 修复 + DEF-3 修复合并效应）——期望未达成，如实报

| 项 | 期望 | 实测 | 判定 |
|---|---|---|---|
| XOR mismatch | 归零 | **458752** / cmp_bytes=524288 |  |
| dec_done | 8 | **7** |  |
| 流量 | — | in/out 8192 流、byte_err=0、ERR-PULSE=0 | ✓ |
| 驱动收口 | 无挂死 | enc/dec/tag driver 全 done（旧版 dec_driver 挂死已解，dec_done 2→7） | ✓ |

签名分析：458752=7×65536 为整包失配、首失配 `(sid=0 sp=1 pos=0)`（仅首包 64KB 匹配）——与旧版"恒差 0xAF 拍起失配"不同，**非重复拍**（TB 重复拍已消除），指向 byp 输出包标签/包序错位族（TUSER.SID/序 语义，DEF-3 余"126 拍偏移/拼装"家族）。**DEF-2026-12-09-3 的 XOR=0 关闭判据未达成，byp 域残余仍在。**

## 4. 证据索引（本目录）

- tp_gcm_pps2_probe.log：GCM PPS=2 测主日志（XOR/汇总/HB）；def3_probe_gcm.log：+TP_PROBE 打点（PWR/PDESC/DEF6-* 事件）；console_gcm.txt。
- tp_byp_smoke.log：byp smoke（XOR-CHK/A=458752、dec_done=7）；console_byp.txt；tb_fix_def6_make.log：编译 MAKE_RC=0。

## 5. 风险与残余

1. byp XOR 未归零 + dec_done=7/8：DEF-3 byp 残余（包标签/拼装族）未定位，上板前 byp 域不放行。
2. DEF-6 p8 断点机制从 CHECK 空洞修正为 res 发射链中断（候选②表象/机制不一致），需小刘复核定性后更新本单。
3. GCM DEC 全包 concl=0 丢弃（新线索）未定位，GCM 解密通路仍未打通（XOR 样本）。
4. DEC 侧 E2（u_ctl_dec.w_e2_hit）未打点，候选①在 DEC 域是否成立待一拍探针补证。