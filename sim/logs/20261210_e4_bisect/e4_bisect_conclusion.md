# E4 全失配二分归档（D-2026-12-10-15，2026-12-10，小刘）

- 激励：GCM PPS=2 +TP_DIST=FIXED +TP_SEED=1 +TP_PHASES=AB +TP_PROBE（N=4 流 stride-3 交错，sid 序 0,3,2,1）
- 编译：make flists run_analysis run_elaboration TB=tb_tp_measure 全链（D-10-14 教训）；RTL md5 校验一致零改动；TB 仅加 +TP_PROBE 门控 [CCALC]/[CEXP]/[CTAG] 对拍探针（纯观测）
- 文件：e4_bisect.log（run log）、def3_probe.log（探针：[CCALC] calc 提交序/[CEXP] exp 到达序/[CTAG] 比对表）
- 裁决：**值全不同支＝值链错误**；配对错位假说排除（P1 FIFO 弹出序 1:1）；exp 侧错值实锤（sid=2 两包 exp 同值 714d810b…，e=3/e=7）；calc 侧确定性复现待 golden
- 详见 doc/defect_DEF-2026-12-09-6_tail_packet_stranding.md §12
