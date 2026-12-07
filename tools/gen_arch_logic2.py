# -*- coding: utf-8 -*-
"""生成 doc/arch_logic_m6~m10 五张逻辑框图。基线 microarch v0.3 §2/§5 + ICD v0.4 + D-2026-12-07-*。"""
from gen_arch_lib import Canvas, CTRL, MEM, EXEC, FIFO, DOM
from gen_arch_frame import frame, content, port, fsm_box

# ================= M6 gcm_ctl =================
c = Canvas("arch_logic_m6", "M6 gcm_ctl 逻辑")
frame(c, "M6 gcm_ctl 逻辑框图",
      "包级控制状态机 · 每方向 1 个（microarch §2 M6 · D-2026-12-04-7/8）")
content(c, "内部数据通路（关键参数）", 430)
c.node("n_tu", 270, 230, 210, 90, "TUSER 48b 解码（SOP 拍）",
       "[0]SOP/[1]err/[3:2]SID/[39:4]PKT_LEN 36b<br>[47:40]AAD_LEN 8b〔ICD §3〕<br>非 SOP 拍不采样", CTRL)
c.node("n_chk", 520, 230, 210, 90, "入口检查（REJ 判定）",
       "PKT_LEN>64KB→拒包 E1〔D-8〕<br>TUSER.err=1→err+E1 双重拒包〔D-8〕<br>SID 越界 E5（U-4 条件化）·AAD_LEN=0→E3", MEM)
c.node("n_seg", 270, 350, 210, 90, "AAD/载荷切段与掩码",
       "AAD 字节计数/段界比较 8b（≤255B〔D-7〕）<br>段界块拆「AAD 尾块(零填充)+载荷首块」<br>→ M5 两个 GHASH 输入〔§2 M6〕", CTRL)
c.node("n_ctx", 520, 350, 210, 90, "包上下文寄存器组",
       "每方向 2 组（当前包+已锁旧钥在途包）<br>SID/PKT_LEN/AAD_LEN/bypass/旧钥 bank 号<br>换钥包边界生效〔②-6〕", MEM)
c.node("n_tag", 270, 470, 210, 80, "Tag 发射/比对",
       "ENC：o_tag_valid→M7 Tag FIFO<br>DEC：o_tag_match 门控（来自 M5）", EXEC)
c.node("n_vf", 520, 470, 210, 80, "verify_fail 门控",
       "比对失败→整包丢弃 E4<br>o_verify_fail 脉冲+粘滞〔答 2.2〕<br>验证失败不出明文", MEM)
port(c, "n_p_tu", "L", 210, "i_sop/i_tlast/i_tuser", "48b（M7 派生）")
port(c, "n_p_bc", "L", 290, "i_pkt_byte_cnt", "36b 字节计数")
port(c, "n_p_hs", "L", 370, "M3/M4/M5 握手", "blk/ctr/ghash 联动")
port(c, "n_p_tm", "L", 450, "i_tag_match", "M5 比对结论")
port(c, "n_p_tv", "R", 210, "o_tag_valid", "→ M7 Tag FIFO")
port(c, "n_p_vf", "R", 290, "o_verify_fail", "IF-6 脉冲+粘滞")
port(c, "n_p_err", "R", 370, "o_err_* E1~E6", "→ M10")
port(c, "n_p_byp", "R", 450, "o_bypass / o_ctx_sw", "旁路/换钥控制")
port(c, "n_p_desc", "R", 530, "包描述符结论", "放行/丢弃→M7")
c.edge("e_1", "n_p_tu", "n_tu", "", 0, [(230, 245)])
c.edge("e_2", "n_p_bc", "n_chk", "", 0, [(230, 325), (230, 320), (520, 320), (520, 300)])
c.edge("e_3", "n_p_hs", "n_seg", "", 0, [(230, 405), (230, 395)])
c.edge("e_4", "n_p_tm", "n_vf", "", 0, [(230, 485), (230, 505), (520, 505)])
c.edge("e_5", "n_tu", "n_chk", "PKT_LEN/AAD_LEN/err", 0, [(480, 275)])
c.edge("e_6", "n_tu", "n_seg", "", 0, [(375, 320), (375, 350)])
c.edge("e_7", "n_seg", "n_ctx", "", 0, [(480, 395)])
c.edge("e_8", "n_ctx", "n_tag", "", 0, [(560, 440), (560, 455), (375, 455), (375, 470)])
c.edge("e_9", "n_tag", "n_p_tv", "", 0, [(770, 490), (770, 245)])
c.edge("e_10", "n_vf", "n_p_vf", "", 0, [(770, 515), (770, 325)])
c.edge("e_11", "n_chk", "n_p_err", "", 1, [(730, 275), (770, 275), (770, 405)])
c.edge("e_12", "n_seg", "n_p_byp", "", 0, [(770, 485)])
c.edge("e_13", "n_vf", "n_p_desc", "", 0, [(730, 530), (770, 530), (770, 565)])
fsm_box(c, [
    ("n_st0", "ST_CTL_IDLE", "空闲"),
    ("n_st1", "ST_CTL_SOP", "采样 TUSER·锁定上下文"),
    ("n_st2", "ST_CTL_AAD", "AAD 段处理"),
    ("n_st3", "ST_CTL_PAYLOAD", "载荷段处理"),
    ("n_st4", "ST_CTL_FLUSH", "尾窗/长度块冲刷"),
    ("n_st5", "ST_CTL_TAG/CMP", "ENC 发射/DEC 比对"),
    ("n_st6", "ST_CTL_DONE", "交付完成"),
], [("n_e1", "ST_CTL_REJ", "入口拒包：>64KB/err=1 吞掉至 TLAST 不入库", 1),
    ("n_e2", "ST_CTL_DROP", "存转后整包丢弃：E2/E3/E5/E6", 3),
    ("n_e3", "ST_CTL_BYP", "旁路：存转包尾交付·不出 Tag", 0)],
   note="状态编码独热·DBG_FSM_STATE 回读 0x48", w=100)
c.write("doc/arch_logic_m6.gcm_ctl.drawio", 1000, 920)

# ================= M7 gcm_axis_if =================
c = Canvas("arch_logic_m7", "M7 gcm_axis_if 逻辑")
frame(c, "M7 gcm_axis_if 逻辑框图",
      "AXI-S 接口与存转缓冲 · 每方向 1 套（microarch §2 M7）【M7 实现中，以 v0.3 为基线，偏差由经理安排勘误】")
content(c, "内部数据通路（关键参数）", 430)
c.node("n_skid", 270, 220, 210, 50, "输入 skid（2 级）", "valid 不依赖 ready〔§4.5〕", FIFO)
c.node("n_fifo", 270, 290, 210, 140, "输入弹性 FIFO（深度 8）", "", FIFO)
for k in range(4):
    c.node("n_slot%d" % k, 280, 330 + 20 * k, 180, 20, "slot %d" % k, "", FIFO)
c.node("n_cnt", 520, 220, 210, 50, "字节计数器 36b", "PKT_LEN 校验→E2 不一致", CTRL)
c.node("n_chk", 520, 290, 210, 50, "入口包长检查", "PKT_LEN>64KB→拒包 E1〔D-8〕", MEM)
c.node("n_mux", 520, 360, 210, 50, "旁路/GCM 2:1 选通", "存转缓冲入口〔§2 M7〕", CTRL)
c.node("n_saf", 270, 450, 460, 110, "输出存转缓冲 64KB/方向（环形存转〔D-8〕）",
       "数据 RAM 512b×1024=64KB（双口 BRAM 推断≈16 块 BRAM36/方向·估算）<br>"
       "包描述符 FIFO 深 16：{起址 10b·字节数·SID·结论(放行/丢弃)·Tag}<br>"
       "写读并发 512b/拍·无溢出论证：缓冲深度=最大包长〔D-8〕·包尾交付", MEM)
c.node("n_tagf", 270, 580, 460, 50, "Tag FIFO",
       "ENC 输出 FIFO 深 4 / DEC 期望 Tag FIFO 深 8（估算）", FIFO)
port(c, "n_p_s", "L", 210, "S_AXIS_ENC/DEC", "512b·TKEEP 64b·TLAST·TUSER 48b")
port(c, "n_p_tin", "L", 290, "IF-7 Tag 输入口", "i_tag_dec_valid/ready/data/sid")
port(c, "n_p_desc", "L", 370, "M6 结论/控制", "描述符结论·o_bypass")
port(c, "n_p_m", "R", 210, "M_AXIS_ENC/DEC", "512b 密文/明文（包尾交付）")
port(c, "n_p_tout", "R", 290, "IF-4 Tag 输出口", "o_tag_enc_valid/ready/data/sid")
port(c, "n_p_bp", "R", 370, "反压/状态", "i_pkt_byte_cnt·ready 联动")
c.edge("e_1", "n_p_s", "n_skid", "", 0, [(230, 245)])
c.edge("e_2", "n_skid", "n_fifo", "", 0, [(375, 270), (375, 290)])
c.edge("e_3", "n_fifo", "n_cnt", "512b 块流", 0, [(480, 320), (500, 320), (500, 245), (520, 245)])
c.edge("e_4", "n_cnt", "n_chk", "", 0, [(625, 270), (625, 290)])
c.edge("e_5", "n_chk", "n_mux", "", 0, [(625, 340), (625, 360)])
c.edge("e_6", "n_mux", "n_saf", "", 0, [(625, 410), (625, 450)])
c.edge("e_7", "n_fifo", "n_saf", "", 0, [(375, 430), (375, 450)])
c.edge("e_8", "n_p_desc", "n_saf", "结论登记描述符", 0, [(230, 405), (230, 505)])
c.edge("e_9", "n_p_tin", "n_tagf", "", 0, [(230, 325), (230, 570), (270, 570), (270, 580)])
c.edge("e_10", "n_saf", "n_p_m", "读出交付（TLAST）", 0, [(770, 495), (770, 245)])
c.edge("e_11", "n_tagf", "n_p_tout", "", 0, [(730, 605), (770, 605), (770, 325)])
c.edge("e_12", "n_saf", "n_p_bp", "占用/计数", 1, [(770, 525), (770, 405)])
fsm_box(c, [
    ("n_st0", "ST_OUT_IDLE", "空闲"),
    ("n_st1", "ST_OUT_FILL", "写 RAM+描述符登记"),
    ("n_st2", "ST_OUT_CHECK", "M6 校验结论落描述符"),
    ("n_st3", "ST_OUT_DRAIN", "出队读出·包尾交付"),
], [("n_e1", "ST_OUT_DISCARD", "存转后整包丢弃：读指针跳过·0 输出拍〔D-8〕", 2)],
   note="输入写入与交付读出经双口 RAM 并发（均 512b/拍）")
c.write("doc/arch_logic_m7.gcm_axis_if.drawio", 1000, 920)

# ================= M8 gcm_regs =================
c = Canvas("arch_logic_m8", "M8 gcm_regs 逻辑")
frame(c, "M8 gcm_regs 逻辑框图",
      "S_AXI-Lite 寄存器块 · clk_cfg 域（microarch §2 M8 · 映射冻结 D-2026-12-07-1 A）",
      "clk_cfg 100M · rst_cfg_n<br>（异步断言+同步释放）")
content(c, "内部数据通路（关键参数）", 430)
c.node("n_dec", 270, 230, 210, 90, "地址解码（4B 对齐）",
       "0x000-0x0FF 全局区<br>0x100+n×0x40 流上下文〔D-1 A 冻结〕<br>地址常量集中 sm4_gcm_pkg", CTRL)
c.node("n_regs", 520, 230, 210, 90, "寄存器组",
       "KEY×4·IV_INIT×4·CTRL/STATUS<br>ERR_FLAG(W1C)/ERR_MASK<br>计数器×10·debug〔ICD §7〕", MEM)
c.node("n_rd", 270, 350, 460, 60, "读数据 mux",
       "保留地址：写忽略/读 0〔ICD §7.3〕·无 latch 解码", CTRL)
c.node("n_note", 270, 440, 460, 60, "AXI4-Lite 从机约束",
       "DATA=32b·ADDR=12b（4KB 空间）·valid 不依赖 ready〔§4.5〕·计数器 32b 回绕〔②-5〕", MEM)
port(c, "n_p_lite", "L", 210, "S_AXI_LITE", "AW/W/B/AR/R 5 通道")
port(c, "n_p_side", "R", 210, "寄存器读写侧带", "→ M9 分发（C1~C8）")
port(c, "n_p_stat", "R", 290, "STATUS/ERR_FLAG", "经 C5 影子回读")
c.edge("e_1", "n_p_lite", "n_dec", "", 0, [(230, 245)])
c.edge("e_2", "n_dec", "n_regs", "写/读命中", 0, [(480, 275)])
c.edge("e_3", "n_regs", "n_rd", "", 0, [(625, 320), (625, 350)])
c.edge("e_4", "n_regs", "n_p_side", "", 0, [(770, 275), (770, 245)])
c.edge("e_5", "n_regs", "n_p_stat", "", 0, [(770, 305), (770, 325)])
fsm_box(c, [
    ("n_st0", "ST_LITE_IDLE", "空闲"),
    ("n_st1", "ST_LITE_WR", "写通道"),
    ("n_st2", "ST_LITE_RESP", "B/R 响应"),
], [("n_e1", "ST_LITE_RD", "读通道：IDLE→RD→RESP 对称分支", 0)],
   note="标准 AXI-Lite 从机四态")
c.write("doc/arch_logic_m8.gcm_regs.drawio", 1000, 920)

# ================= M9 gcm_cfg_cdc =================
c = Canvas("arch_logic_m9", "M9 gcm_cfg_cdc 逻辑")
frame(c, "M9 gcm_cfg_cdc 逻辑框图",
      "跨时钟域同步 · ③-7 五类结构落地（microarch §2 M9/§5 C1~C8）",
      "clk_cfg 100M + clk_data 200M<br>rst_cfg_n / rst_data_n")
content(c, "内部数据通路（关键参数）", 430)
c.node("n_hs", 270, 230, 210, 90, "多比特握手（C1/C2）",
       "req 双 FF+ack 双 FF 回程<br>+数据保持寄存器（128b/96b）<br>慢→快/快→慢均安全", MEM)
c.node("n_dff", 520, 230, 210, 90, "单比特双 FF（C3）",
       "MODE/CORE_EN<br>包边界采样生效〔②-8〕", MEM)
c.node("n_rst", 270, 350, 210, 90, "复位同步器（C4）",
       "软复位：异步断言+同步释放<br>数据域流水先清空〔R3.4〕<br>释放后 STATUS.BUSY=0", MEM)
c.node("n_sh", 520, 350, 210, 90, "影子+双 FF（C5/C7/C8）",
       "状态/ERR 粘滞/事件回执<br>脉冲不直接跨域（防单拍丢失）", MEM)
c.node("n_snap", 270, 470, 460, 60, "计数器握手快照（C6）",
       "cfg 触发快照→data 冻结计数器→保持寄存器回读·读值精确一致（TC-OBS-1 偏差=0）", MEM)
port(c, "n_p_cfg", "L", 210, "cfg 侧", "寄存器侧带·快照触发")
port(c, "n_p_rst", "L", 290, "i_rst_n / SOFT_RST", "C4 异步断言源")
port(c, "n_p_dat", "R", 210, "data 侧", "→ M2/M6/M7 落点")
port(c, "n_p_ack", "R", 290, "ack/快照数据", "回读 → M8")
c.edge("e_1", "n_p_cfg", "n_hs", "", 0, [(230, 245)])
c.edge("e_2", "n_p_cfg", "n_dff", "", 0, [(230, 275), (230, 320), (500, 320), (500, 330), (520, 330), (520, 275)])
c.edge("e_3", "n_p_rst", "n_rst", "", 0, [(230, 325), (230, 385)])
c.edge("e_4", "n_hs", "n_p_dat", "数据保持期释放", 0, [(770, 245)])
c.edge("e_5", "n_dff", "n_p_dat", "", 0, [(770, 275), (770, 265)])
c.edge("e_6", "n_sh", "n_p_ack", "", 0, [(730, 395), (770, 395), (770, 325)])
c.edge("e_7", "n_snap", "n_p_ack", "快照数据回读", 0, [(730, 500), (770, 500), (770, 345)])
c.edge("e_8", "n_p_cfg", "n_snap", "快照触发", 0, [(230, 305), (240, 305), (240, 500), (270, 500)])
c.edge("e_9", "n_rst", "n_p_dat", "rst_data_n 派生", 1, [(480, 415), (490, 415), (490, 255), (770, 255)])
fsm_box(c, [
    ("n_st0", "ST_HS_IDLE", "空闲"),
    ("n_st1", "ST_HS_REQ", "数据保持+req 翻转"),
    ("n_st2", "ST_HS_SYNC", "双 FF 采样"),
    ("n_st3", "ST_HS_ACK", "ack 回程"),
], [], note="每握手通道 1 套（C1/C2/C6 各自独立）")
c.write("doc/arch_logic_m9.gcm_cfg_cdc.drawio", 1000, 920)

# ================= M10 gcm_err_obs =================
c = Canvas("arch_logic_m10", "M10 gcm_err_obs 逻辑")
frame(c, "M10 gcm_err_obs 逻辑框图",
      "错误统计与观测（microarch §2 M10 · ICD §5 E1~E7 · ②-4/②-5/②-16）")
content(c, "内部数据通路（关键参数）", 430)
c.node("n_agg", 270, 230, 210, 80, "错误汇总 E1~E7",
       "高有效单拍脉冲〔ICD §5〕<br>o_err_any=E1~E6 聚合（E7）", CTRL)
c.node("n_stk", 520, 230, 210, 80, "粘滞位组（W1C）",
       "ERR_FLAG[5:0] 对应 E1~E6<br>W1C 清零经 M8〔②-4〕", MEM)
c.node("n_cnt", 270, 340, 460, 90, "32b 回绕计数器组（〔②-5〕）",
       "ENC_PKT_CNT/DEC_PKT_CNT·TAG_FAIL_CNT·ERR_OVF/MIS/AAD0/SID/UP_CNT<br>"
       "PERF_BYTE_CNT=M_AXIS 线路字节〔②-16〕（@100G 约 0.34s 回绕，R-3 提示快照读取）·debug 计数", MEM)
c.node("n_ila", 270, 460, 460, 60, "ILA 观测点预留", "清单随设计门输出〔答 5.6〕", CTRL)
port(c, "n_p_e", "L", 210, "错误输入脉冲", "E1~E6（M4/M5/M6/M7）")
port(c, "n_p_snap", "L", 290, "快照冻结", "C6 握手快照（M9）")
port(c, "n_p_any", "R", 210, "o_err_any（E7）", "聚合中断挂接")
port(c, "n_p_flag", "R", 290, "ERR_FLAG/计数器", "C5/C6 → M9 → M8")
port(c, "n_p_ila", "R", 370, "ILA 预留信号组", "观测点")
c.edge("e_1", "n_p_e", "n_agg", "", 0, [(230, 245)])
c.edge("e_2", "n_p_snap", "n_cnt", "读时冻结", 0, [(230, 325), (230, 385)])
c.edge("e_3", "n_agg", "n_stk", "", 0, [(480, 270)])
c.edge("e_4", "n_agg", "n_cnt", "", 0, [(375, 310), (375, 340)])
c.edge("e_5", "n_stk", "n_cnt", "", 0, [(625, 310), (625, 340)])
c.edge("e_6", "n_agg", "n_p_any", "", 0, [(770, 245)])
c.edge("e_7", "n_cnt", "n_p_flag", "", 0, [(770, 385), (770, 325)])
c.edge("e_8", "n_ila", "n_p_ila", "", 0, [(770, 490), (770, 405)])
c.node("n_nofsm", 40, 660, 920, 220,
       "状态机：无（组合+计数寄存器）",
       "<font style=\"font-size:11px\">"
       "复位：计数器=0·粘滞位清零（rst_data_n 异步断言+同步释放）<br>"
       "异常路径：计数器 32b 回绕〔②-5〕为约定行为非错误；快照读取由 M9 握手快照保证一致性（TC-OBS-1 偏差=0）<br>"
       "错误脉冲极性统一：高有效单拍脉冲〔ICD §5 约定〕·E4=verify_fail 同源（脉冲+粘滞）</font>", DOM)
c.write("doc/arch_logic_m10.gcm_err_obs.drawio", 1000, 920)
