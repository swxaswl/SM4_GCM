# DEF-2026-12-09-3 波形收敛归档（D-2，2026-12-09，小孙）

- 打点：tb_tp_measure.sv +TP_PROBE 门控（dut.u_axis_if.* 层级引用，RTL 零改动，正常回归零影响）；
- 跑法：remote_def3_wave.py（10.10.30.100，make 重编 TB 复用 lib_rtl，simv +TP_DIST=FIXED +TP_SEED=1 +TP_PHASES=A +TP_PPS=2 +TP_BYPASS +TP_PROBE）；
- def3_probe.log：PWR/PDESC（写侧包界+desc 对账）/PRD/POUT（读侧出界）/PDEC（DEC FSM 快照×20）；
- def3_smoke_byp.log：XOR-FAIL 首发 sid=0 sp=1（pkt0 全过）；dec_done 停 3、fork 挂死至 50ms 全局超时；
- 结论：错位唯一进入点=DEC 第 2 包界碎包（pkt1 族解，pkt0@126 排除）；DEC 死锁=gcm_axis_if.sv:1112 buf_used==BUF_WORDS 恒阻塞（碎包/吞拍残字节累积填满），写 FSM 停 ST_OUT_FILL/读 FSM 停 IDLE/desc_cnt=0。
- 编译备注：Verdi KDB elaboration 52 error（KDB 生成问题，simv 编译链接正常、仿真可跑）；
- 风险：逐拍 tlast 来源（i_res_dec vs FIFO LAST 位）未细分；服务器 RTL 含小豪在改 gcm_ctl.sv，与原 log（dec_done=2）行为已有漂移，修复后须统一复测。
