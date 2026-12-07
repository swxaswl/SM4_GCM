# -*- coding: utf-8 -*-
"""生成 doc/arch_logic_m1~m5 五张逻辑框图。基线 microarch v0.3 §2/§3/§4 + D-2026-12-07-*。"""
from gen_arch_lib import Canvas, CTRL, MEM, EXEC, FIFO, DOM
from gen_arch_frame import frame, content, port, fsm_box

# ================= M1 sm4_gcm_top =================
c = Canvas("arch_logic_m1", "M1 sm4_gcm_top 逻辑")
frame(c, "M1 sm4_gcm_top 逻辑框图", "顶层集成 · 双时钟域划分 · 复位派生（microarch §2 M1）")
content(c, "内部结构（M2~M10 集成 · 纯结构）", 430)
c.node("n_m8", 270, 240, 200, 70, "M8 gcm_regs", "寄存器读写侧带（clk_cfg）", MEM)
c.node("n_m9", 530, 240, 200, 70, "M9 gcm_cfg_cdc", "C1~C8 同步结构落点", MEM)
c.node("n_cdc", 270, 330, 460, 40, "CDC 边界（C1~C8，microarch §5）", "", BAND := DOM, dash=1)
c.node("n_m2", 270, 390, 140, 60, "M2 sm4_key_exp", "共享 1 套", EXEC)
c.node("n_m3", 430, 390, 140, 60, "M3 sm4_enc_core ×8", "4 lane/方向", EXEC)
c.node("n_m4", 590, 390, 140, 60, "M4 gcm_ctr", "IV/CTR", CTRL)
c.node("n_m5", 270, 470, 140, 60, "M5 ghash_core", "4 路 GF 乘", EXEC)
c.node("n_m6", 430, 470, 140, 60, "M6 gcm_ctl ×2", "包级 FSM", MEM)
c.node("n_m7", 590, 470, 140, 60, "M7 gcm_axis_if ×2", "存转 64KB", FIFO)
c.node("n_m10", 270, 550, 460, 60, "M10 gcm_err_obs",
       "错误端口组 E1~E7 汇总引出（无独立异常路径）", CTRL)
port(c, "n_p_axi", "L", 210, "IF-8 S_AXI_LITE", "32b/12b")
port(c, "n_p_senc", "L", 300, "IF-1 S_AXIS_ENC", "512b+TUSER 48b")
port(c, "n_p_sdec", "L", 380, "IF-2 S_AXIS_DEC", "512b+TUSER 48b")
port(c, "n_p_tagin", "L", 460, "IF-7 Tag 输入口", "128b+sid 2b")
port(c, "n_p_clk", "L", 540, "IF-9 / IF-10", "i_clk_data/cfg·i_rst_n")
port(c, "n_p_menc", "R", 300, "IF-3 M_AXIS_ENC", "512b 密文")
port(c, "n_p_mdec", "R", 380, "IF-5 M_AXIS_DEC", "512b 明文")
port(c, "n_p_tagout", "R", 460, "IF-4 Tag 输出口", "128b+sid 2b")
port(c, "n_p_vfail", "R", 540, "IF-6 o_verify_fail", "脉冲+粘滞")
port(c, "n_p_err", "R", 620, "错误端口组", "o_err_* E1~E7")
c.edge("e_1", "n_p_axi", "n_m8", "", 0, [(230, 245)])
c.edge("e_2", "n_p_clk", "n_m9", "rst_cfg_n/rst_data_n 派生", 0, [(230, 560), (230, 480), (630, 480), (630, 310)])
c.edge("e_3", "n_p_senc", "n_m7", "IF-1", 0, [(230, 335), (230, 420), (590, 420)])
c.edge("e_4", "n_p_sdec", "n_m7", "IF-2", 0, [(230, 415), (230, 440), (590, 440)])
c.edge("e_5", "n_p_tagin", "n_m7", "IF-7", 0, [(230, 495), (230, 510), (590, 510)])
c.edge("e_6", "n_m7", "n_p_menc", "IF-3", 0, [(770, 420)])
c.edge("e_7", "n_m7", "n_p_mdec", "IF-5", 0, [(770, 440), (770, 415)])
c.edge("e_8", "n_m7", "n_p_tagout", "IF-4", 0, [(770, 510), (770, 495)])
c.edge("e_9", "n_m10", "n_p_vfail", "IF-6", 0, [(770, 570), (770, 575)])
c.edge("e_10", "n_m10", "n_p_err", "E1~E7", 0, [(770, 590), (770, 655)])
c.node("n_nofsm", 40, 660, 920, 220,
       "状态机：无（纯结构集成）",
       "<font style=\"font-size:11px\">"
       "复位：域内派生 rst_data_n / rst_cfg_n（异步断言、各域同步释放〔答 3.4/②-12〕）；软复位=全核、同步释放（C4）<br>"
       "参数化清单〔②-14〕：DATA_W=512 · SM4 流水级数=32 固定 · GHASH 乘法流水级数 2~3 可参数化 · "
       "缓冲深度参数化（输入弹性 FIFO / 存转 bank / Tag FIFO）· GHASH 乘法器结构切换点（Mastrovito/备选）· N=4〔②-22〕<br>"
       "全部端口照录 ICD §1/§2 信号表，不增删不改协议；错误端口组自 M10 汇总引出〔②-4〕</font>", DOM)
c.write("doc/arch_logic_m1.sm4_gcm_top.drawio", 1000, 920)

# ================= M2 sm4_key_exp =================
c = Canvas("arch_logic_m2", "M2 sm4_key_exp 逻辑")
frame(c, "M2 sm4_key_exp 逻辑框图",
      "密钥扩展 + H 幂预计算 · 全核共享 1 套（microarch §2 M2 · U-C/D-2026-12-07-7）",
      "clk_cfg 侧接收 / clk_data 侧落地<br>rst_cfg_n / rst_data_n")
content(c, "内部数据通路（关键参数）", 430)
c.node("n_iter", 270, 230, 210, 80, "迭代折叠密钥扩展",
       "sbox+lmat L′ 与轮函数同构<br>32 轮迭代 → rk[0..31]<br>60~100 LUT/轮（估算）", EXEC)
c.node("n_h", 520, 230, 210, 80, "H 幂预计算",
       "H=SM4_K(0^128)〔标准〕<br>H²=H·H·H³=H²·H·H⁴=H²·H²<br>复用 M5 一路 GF 乘（换钥空闲期）", EXEC)
c.node("n_rkram", 270, 340, 210, 110, "轮密钥存储（真 BRAM〔U-C〕）",
       "ram_style=block·禁原语〔②-13〕<br>32×128b/流×4 流=16kb<br>双 bank：旧钥在途/新钥预写〔②-6〕<br>≈1 块 RAMB18/36+DO_REG〔U-B〕", MEM)
c.node("n_load", 520, 340, 210, 110, "装载通道发射（T-L1~T-L7）",
       "rk_load 字自描述 valid/ready<br>批量/分批装载·o_rk_bank_sel<br>→ M3 读出缓存（D-2026-12-07-9）", FIFO)
c.node("n_hs", 270, 480, 460, 60, "C1/C2 握手数据保持寄存器",
       "key 128b / IV 96b 保持稳定期跨域（req/ack 经 M9）", MEM)
port(c, "n_p_key", "L", 210, "i_key_in", "128b（C1 握手）")
port(c, "n_p_kl", "L", 290, "i_key_load / o_key_ack", "req/ack 握手")
port(c, "n_p_idle", "L", 370, "w_ctx_idle", "M6 包边界排队")
port(c, "n_p_rkl", "R", 210, "rk_load 通道", "valid/ready/data/addr")
port(c, "n_p_bsel", "R", 290, "o_rk_bank_sel", "活跃存储体选择")
port(c, "n_p_h", "R", 370, "w_h_we / w_h_wdata", "H 幂写出口")
port(c, "n_p_kv", "R", 450, "KEY_VALID（CTX_CTRL）", "写入未完成=无效")
c.edge("e_1", "n_p_key", "n_hs", "", 0, [(230, 245), (230, 505)])
c.edge("e_2", "n_p_kl", "n_iter", "", 0, [(230, 325)])
c.edge("e_3", "n_p_idle", "n_load", "排队不丢", 0, [(230, 405), (230, 395), (520, 395)])
c.edge("e_4", "n_iter", "n_rkram", "rk[0..31] 写入", 0, [(375, 310), (375, 340)])
c.edge("e_5", "n_h", "n_rkram", "H~H⁴ 写入", 0, [(625, 310), (625, 330), (480, 330)])
c.edge("e_6", "n_rkram", "n_load", "rk 读出", 0, [(480, 395)])
c.edge("e_7", "n_hs", "n_iter", "", 0, [(300, 480), (300, 420), (330, 420), (330, 310)])
c.edge("e_8", "n_load", "n_p_rkl", "", 0, [(770, 245)])
c.edge("e_9", "n_rkram", "n_p_bsel", "", 0, [(480, 400), (480, 430), (770, 430), (770, 325)])
c.edge("e_10", "n_h", "n_p_h", "", 0, [(730, 265), (770, 265), (770, 405)])
fsm_box(c, [
    ("n_st0", "ST_KEY_IDLE", "空闲/等待"),
    ("n_st1", "ST_KEY_EXPAND", "32 拍迭代"),
    ("n_st2", "ST_KEY_H_CALC", "SM4(0^128)"),
    ("n_st3", "ST_KEY_H_POW", "GF 幂 3 次"),
    ("n_st4", "ST_KEY_COMMIT", "握手写上下文"),
    ("n_st5", "ST_KEY_LOAD", "T-L 装载发射"),
], [("n_ex1", "异常：换钥排队", "与在途包冲突→排队不丢", 5)],
   note="ST_KEY_LOAD 为 D-2026-12-07-9 新增装载态")
c.write("doc/arch_logic_m2.sm4_key_exp.drawio", 1000, 920)

# ================= M3 sm4_enc_core =================
c = Canvas("arch_logic_m3", "M3 sm4_enc_core 逻辑")
frame(c, "M3 sm4_enc_core 逻辑框图",
      "SM4 轮函数流水 · 单条 lane=4 blk 并行（microarch §2 M3/§3 · D-2026-12-07-7 读出缓存）")
content(c, "内部数据通路（关键参数）", 430)
c.node("n_cache", 270, 230, 460, 70, "读出缓存（双 bank 寄存器缓存〔D-2026-12-07-7〕）",
       "≈8k FF/实例·rk 读口替身·w_bank_sel 选择活跃 bank·4:1 key-mux 结构不变", MEM)
c.node("n_s1", 270, 330, 140, 60, "第 1 级", "1 轮函数·128b 打拍", EXEC)
c.node("n_s2", 430, 330, 140, 60, "第 2 级", "同构", EXEC)
c.node("n_s3", 590, 330, 140, 60, "第 32 级", "全展开×32", EXEC)
c.node("n_stage", 270, 420, 460, 120, "单级展开（每级 1 轮函数）",
       "4×sbox（8b→8b，case ROM 推断，2~3 级 LUT6）→ lmat L（32b XOR 网 ~2 层）→ rk XOR<br>"
       "每级轮密钥 4:1 key-mux 按 sid 选通（128b 4:1 mux≈128 LUT6/级·32 级×2 向≈8k LUT〔§3.3〕）<br>"
       "sid 2b 级间流转寄存 · 每级 128b 寄存 · 4 lane（512b=4 blk/拍）并行同构", MEM)
c.node("n_dec", 270, 560, 460, 50, "解密复用",
       "同一模块实例化（解密=rk 地址倒序〔标准〕，rk 逆序供给由 M6/M4 实现）", CTRL)
port(c, "n_p_bin", "L", 210, "i_block_in", "512b=4×128b")
port(c, "n_p_bv", "L", 290, "i_blk_valid / i_sid", "4b/2b 随块流转")
port(c, "n_p_rk", "L", 370, "rk_load 通道", "T-L1~T-L7（自 M2）")
port(c, "n_p_bout", "R", 210, "o_block_out", "512b=4×128b")
port(c, "n_p_ov", "R", 290, "o_blk_valid / o_sid", "成对流转")
c.edge("e_1", "n_p_bin", "n_cache", "", 0, [(230, 245), (230, 255)])
c.edge("e_2", "n_p_bv", "n_s1", "", 0, [(230, 325), (230, 355)])
c.edge("e_3", "n_p_rk", "n_cache", "", 0, [(230, 405), (230, 275)])
c.edge("e_4", "n_cache", "n_stage", "rk 供各级", 0, [(300, 300), (300, 420)])
c.edge("e_5", "n_s1", "n_s2", "", 0, [(420, 360)])
c.edge("e_6", "n_s2", "n_s3", "⋯×32 级", 0, [(580, 360)])
c.edge("e_7", "n_s3", "n_p_bout", "", 0, [(770, 355), (770, 245)])
c.node("n_nofsm", 40, 660, 920, 220,
       "状态机：无（纯流水）",
       "<font style=\"font-size:11px\">"
       "无缓冲（流水寄存即延迟，32 级）· 无异常路径（数据侧错误由 M6 处理）<br>"
       "复位：全部流水寄存统一 rst_data_n 复位（异步断言+同步释放）· 纯 clk_data 200M 域<br>"
       "自审〔§6〕：valid/sid 随块流转成对 · S 盒 case ROM 可综合 · 无 latch（always_comb 全覆盖）· "
       "解密实例化同一模块不改数据通路</font>", DOM)
c.write("doc/arch_logic_m3.sm4_enc_core.drawio", 1000, 920)

# ================= M4 gcm_ctr =================
c = Canvas("arch_logic_m4", "M4 gcm_ctr 逻辑")
frame(c, "M4 gcm_ctr 逻辑框图",
      "J0 / 计数器生成（microarch §2 M4 · D-2026-12-07-1 R-6=方案① 空闲槽）")
content(c, "内部数据通路（关键参数）", 430)
c.node("n_iv", 270, 230, 210, 90, "IV 计数器 96b×8",
       "4 流×2 方向独立〔§1.3〕<br>初值寄存器配置·每包自动递增<br>上下文写入经 C1/C2 握手", CTRL)
c.node("n_bcnt", 520, 230, 210, 90, "块计数器 32b×2",
       "每方向 1 主计数器<br>包内递增·SID 切换按上下文恢复<br>32b 回绕口径〔②-5〕", CTRL)
c.node("n_j0", 270, 350, 210, 80, "J0 发射",
       "J0={IV_ctr,32'h1}〔标准〕<br>登记入包上下文→空闲槽注入", EXEC)
c.node("n_ctr4", 520, 350, 210, 80, "CTR 4 块/拍预递增",
       "CTR={IV_ctr,32'h2} 起〔答 4.3〕<br>每拍 {c,c+1,c+2,c+3}", EXEC)
c.node("n_ovf", 270, 460, 460, 60, "超限检测",
       "载荷块数 >2^32-2 报错〔答 1.8〕〔标准〕（64KB 后恒满足→保留合规断言）；>64KB 拒包落 M6/M7 入口同归 E1〔D-8〕", MEM)
port(c, "n_p_ps", "L", 210, "i_pkt_start / i_sid", "包起始/流 ID")
port(c, "n_p_pb", "L", 290, "i_payload_blocks", "36b→块数（M6 换算）")
port(c, "n_p_iv", "L", 370, "i_iv_sid/i_iv_init/i_iv_wr", "IV 上下文写入")
port(c, "n_p_cb", "R", 210, "o_ctr_blocks", "4×128b")
port(c, "n_p_j0", "R", 290, "o_j0 / o_j0_valid", "128b")
port(c, "n_p_e1", "R", 370, "o_err_len_overflow", "E1 脉冲")
c.edge("e_1", "n_p_ps", "n_bcnt", "", 0, [(230, 245), (230, 265), (520, 265)])
c.edge("e_2", "n_p_pb", "n_bcnt", "", 0, [(230, 325), (230, 300), (490, 300)])
c.edge("e_3", "n_p_iv", "n_iv", "", 0, [(230, 405), (230, 285)])
c.edge("e_4", "n_iv", "n_j0", "IV_ctr", 0, [(375, 320), (375, 350)])
c.edge("e_5", "n_iv", "n_ctr4", "IV_ctr", 0, [(480, 285), (500, 285), (500, 330), (560, 330), (560, 350)])
c.edge("e_6", "n_bcnt", "n_ctr4", "块基准", 0, [(625, 320), (625, 350)])
c.edge("e_7", "n_j0", "n_p_j0", "", 0, [(770, 375), (770, 325)])
c.edge("e_8", "n_ctr4", "n_p_cb", "", 0, [(730, 385), (770, 385), (770, 245)])
c.edge("e_9", "n_ctr4", "n_ovf", "", 1, [(620, 430), (620, 450), (560, 450), (560, 490)])
c.edge("e_10", "n_ovf", "n_p_e1", "", 0, [(770, 505), (770, 405)])
fsm_box(c, [
    ("n_st0", "ST_CTR_IDLE", "空闲"),
    ("n_st1", "ST_CTR_J0", "J0 发射/登记"),
    ("n_st2", "ST_CTR_RUN", "4 块/拍预递增"),
    ("n_st3", "ST_CTR_OVF", "报错 E1→M6 丢包"),
], [])
c.write("doc/arch_logic_m4.gcm_ctr.drawio", 1000, 920)

# ================= M5 ghash_core =================
c = Canvas("arch_logic_m5", "M5 ghash_core 逻辑")
frame(c, "M5 ghash_core 逻辑框图",
      "GHASH / GF(2^128) 乘法（microarch §2 M5/§4）【M5 实现中，以 v0.3 为基线，偏差由经理安排勘误】")
content(c, "内部数据通路（关键参数）", 430)
for k, (nid, lbl) in enumerate([("n_mu1", "MUL1 (X₁⊕Y)·H⁴"), ("n_mu2", "MUL2 X₂·H³"),
                                ("n_mu3", "MUL3 X₃·H²"), ("n_mu4", "MUL4 X₄·H")]):
    c.node(nid, 270 + 120 * k, 230, 100, 90, lbl, "Mastrovito<br>位并行·3 级流水<br>3k~6k LUT/路", EXEC)
c.node("n_win", 270, 350, 460, 60, "4 块窗口累加",
       "Y'=(X₁⊕Y)·H⁴⊕X₂·H³⊕X₃·H²⊕X₄·H〔§4.2 线性性〕恰好 4 乘法/拍·每拍收 4 blk 出 1 Y'", MEM)
c.node("n_yacc", 270, 440, 220, 70, "y_acc 累加寄存 128b", "每包 Y=0〔标准〕·尾窗冲刷", MEM)
c.node("n_tag", 510, 440, 220, 70, "Tag 计算/比对",
       "Tag=GHASH⊕w_j0_enc〔标准〕<br>DEC：i_tag_exp→o_tag_match", EXEC)
c.node("n_tail", 270, 530, 460, 60, "尾窗/段界暂存（≤3 块）",
       "非对齐 AAD 零填充〔②-3〕·AAD 段界 8b 计数（≤255B〔D-7〕）·GHASH 终值保持至包尾交付〔D-8〕", FIFO)
port(c, "n_p_blk", "L", 210, "i_blk", "4×128b")
port(c, "n_p_bv", "L", 290, "i_blk_valid / i_phase", "4b 掩码/AAD·DATA·LEN")
port(c, "n_p_h", "L", 370, "i_h_pow", "4×128b 按 SID 选通")
port(c, "n_p_y", "L", 450, "i_y_init", "128b")
port(c, "n_p_te", "L", 530, "i_tag_exp（DEC）", "128b")
port(c, "n_p_ya", "R", 210, "o_y_acc", "128b")
port(c, "n_p_tc", "R", 290, "o_tag_calc", "128b")
port(c, "n_p_tm", "R", 370, "o_tag_match", "DEC 比对结论")
c.edge("e_1", "n_p_blk", "n_mu1", "4 路分发（0.2/0.5/0.8 锚点）", 0,
       [(230, 245), (255, 245), (255, 275)], exit_pt=(0, 0.5), entry_pt=(0, 0.5))
c.edge("e_2", "n_p_bv", "n_win", "", 0, [(230, 325), (230, 380)])
c.edge("e_3", "n_p_h", "n_mu2", "", 0, [(230, 405), (240, 405), (240, 255), (390, 255)])
c.edge("e_4", "n_p_y", "n_yacc", "", 0, [(230, 485), (230, 470)])
c.edge("e_5", "n_p_te", "n_tag", "", 0, [(230, 565), (230, 505), (510, 505)])
c.edge("e_6", "n_mu1", "n_win", "", 0, [(320, 320), (320, 350)])
c.edge("e_7", "n_mu4", "n_win", "", 0, [(680, 320), (680, 350)])
c.edge("e_8", "n_win", "n_yacc", "Y'", 0, [(380, 410), (380, 440)])
c.edge("e_9", "n_win", "n_tag", "", 0, [(560, 410), (560, 440)])
c.edge("e_10", "n_yacc", "n_tail", "", 1, [(380, 510), (380, 530)])
c.edge("e_11", "n_tag", "n_p_tc", "", 0, [(770, 455)])
c.edge("e_12", "n_tag", "n_p_tm", "", 0, [(770, 485), (770, 405)])
c.edge("e_13", "n_tail", "n_p_ya", "", 0, [(770, 555), (770, 245)])
fsm_box(c, [
    ("n_st0", "ST_GH_IDLE", "Y=0 复位"),
    ("n_st1", "ST_GH_AAD", "AAD 累加"),
    ("n_st2", "ST_GH_DATA", "载荷/密文"),
    ("n_st3", "ST_GH_LEN", "长度块入窗"),
    ("n_st4", "ST_GH_FINAL", "冲刷+Tag 异或"),
], [("n_ex1", "异常：AAD_LEN=0", "M6 判定丢包 E3，不进 GHASH", 1),
    ("n_ex2", "异常：AAD>255B", "err+E1 双重拒包〔D-8〕", 1)],
   note="每包复位 Y=0（非整复位）")
c.write("doc/arch_logic_m5.ghash_core.drawio", 1000, 920)
