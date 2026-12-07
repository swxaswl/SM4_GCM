# -*- coding: utf-8 -*-
"""生成 doc/arch_top.drawio (v0.2) —— SM4-GCM 工程总体架构图。

v0.2 更新点（依据 decision_log 2026-12-07 + naming_dictionary v1.2）：
1. M7~M10 模块新命名（gcm_ 前缀，D-2026-12-07-4）：gcm_axis_if/gcm_regs/gcm_cfg_cdc/gcm_err_obs；
2. M2/M3 装载通道 T-L（D-2026-12-07-7/8/9）：rk_load_* valid/ready 握手 + o_rk_bank_sel，
   M2 轮密钥真 BRAM（ram_style=block），M3 读出缓存（双 bank 寄存器缓存）；
3. M3 读出缓存标注；M7 输出存转=环形存转 64KB/方向（512b×1024 + 描述符 FIFO 16）〔D-2026-12-04-8〕；
4. M8 寄存器映射已签字冻结〔D-2026-12-07-1 A〕；R-6=J0 空闲槽注入〔D-2026-12-07-1 B〕标注。
坐标全部 10 的整数倍；中轴 X_center=500；正交走线。
"""
from gen_arch_lib import Canvas, CTRL, MEM, EXEC, FIFO, DOM, BAND, legend

c = Canvas("arch_top", "SM4-GCM 顶层架构 v0.2")

# ================= 标题 / 图例 =================
c.node("n_title", 320, 30, 360, 60, "SM4-GCM 算法核 工程总体架构图 v0.2",
       "M1~M10 模块互连 · 双时钟域分区 · CDC 隔离带 C1~C8 · ICD IF-1~IF-10 对应<br>"
       "（依据 microarch v0.3 §1/§2/§5 · ICD v0.4 · D-2026-12-07-1/4/7/8）", DOM)
legend(c, 40, 30, 240, 160, "CDC 走廊：x=140/260/380/500/620/740/860")

# ---- clk_cfg(100M) 域 ----
c.node("c_cfg", 160, 210, 680, 240, "clk_cfg (100MHz) 域 · 配置通路", "", DOM)
c.node("n_m8", 180, 260, 290, 150, "M8 gcm_regs（寄存器块）",
       "S_AXI-Lite 从机 32b/12b〔IF-8〕<br>密钥/IV 初值×4 流 · CTRL(MODE/SOFT_RST)<br>"
       "STATUS/ERR_FLAG(W1C)/计数器/debug<br>寄存器映射已签字冻结〔D-2026-12-07-1 A〕", MEM)
c.node("n_m9", 530, 260, 290, 150, "M9 gcm_cfg_cdc（跨时钟域同步）",
       "五类 CDC 结构〔③-7〕：<br>密钥/IV 握手 · 控制双 FF<br>状态影子 · 计数快照 · 软复位同步释放", MEM)
c.node("n_p_axi", 20, 280, 100, 110, "IF-8", "S_AXI_LITE<br>32b/12b<br>（clk_cfg）", CTRL)

# ---- CDC 隔离带 ----
c.node("c_band", 40, 470, 920, 100,
       "CDC 边界（clk_cfg ↔ clk_data）· 落点表 microarch §5", "", BAND, dash=1)
badges = [
    ("n_c1", "C1 密钥 KEY 128b×4", "多比特握手 req/ack"),
    ("n_c2", "C2 IV 初值 96b×4", "多比特握手 req/ack"),
    ("n_c3", "C3 MODE/CORE_EN", "单比特双 FF"),
    ("n_c4", "C4 软复位", "异步断言+同步释放"),
    ("n_c5", "C5 STATUS/ERR_FLAG", "双 FF+影子寄存器"),
    ("n_c6", "C6 计数器组 32b", "握手快照（冻结读）"),
    ("n_c7", "C7 E1~E6 脉冲", "域内粘滞→走 C5"),
    ("n_c8", "C8 换钥/包边界回执", "域内状态→走 C5"),
]
for k, (bid, t1, t2) in enumerate(badges):
    c.node(bid, 30 + 120 * k, 490, 100, 60, t1, t2, MEM)

# ---- clk_data(200M) 域 ----
c.node("c_data", 40, 590, 920, 740,
       "clk_data (200MHz) 域 · 数据通路（512b@200M = 102.4Gbps/向〔①-2〕）", "", DOM)
c.node("c_m1", 180, 650, 640, 640,
       "M1 sm4_gcm_top（顶层集成 · 参数经 sm4_gcm_pkg）", "", DOM)

c.node("n_m2", 320, 680, 360, 60, "M2 sm4_key_exp（全核共享 1 套）",
       "rk[0..31]·H=SM4_K(0)·H²~H⁴（换钥空闲期〔§1.3〕）<br>"
       "轮密钥真 BRAM 推断 ram_style=block〔U-C，D-2026-12-07-1/7〕", EXEC)

# ENC / DEC 对称列（w=280，gap=40，中轴 500）
c.node("c_enc", 200, 770, 280, 390, "加密通路 ENC（独立实例 100G）", "", DOM)
c.node("c_dec", 520, 770, 280, 390, "解密通路 DEC（独立实例 100G）", "", DOM)

enc_rows = [
    ("n_m7e_in",  "M7 gcm_axis_if 输入侧", "skid(2 级)+弹性 FIFO(深度 8)", FIFO),
    ("n_m6e",     "M6 gcm_ctl", "包级 FSM·TUSER 48b 切段(U-1)·旁路·64KB 拒包", MEM),
    ("n_m4e",     "M4 gcm_ctr", "J0={IV,1}·CTR 4 块/拍·超限 E1", CTRL),
    ("n_m3e",     "M3 sm4_enc_core ×4", "32 级全展开·读出缓存(双 bank)〔D-7〕·key-mux 4:1", EXEC),
    ("n_m5e",     "M5 ghash_core", "4 路 Mastrovito·3 级流水·Tag=GHASH⊕E_K(J0)", EXEC),
    ("n_m7e_out", "M7 输出存转", "环形存转 64KB（512b×1024+描述符 FIFO 16）·Tag FIFO(4)", FIFO),
]
dec_rows = [
    ("n_m7d_in",  "M7 gcm_axis_if 输入侧", "skid(2 级)+弹性 FIFO(深度 8)", FIFO),
    ("n_m6d",     "M6 gcm_ctl", "包级 FSM·切段·Tag 比对(§2 M6)·64KB 拒包", MEM),
    ("n_m4d",     "M4 gcm_ctr", "DEC 侧独立 IV 计数器组〔§1.3〕", CTRL),
    ("n_m3d",     "M3 sm4_enc_core ×4", "32 级全展开·读出缓存(双 bank)〔D-7〕（解密=rk 逆序）", EXEC),
    ("n_m5d",     "M5 ghash_core", "4 路 Mastrovito·AAD+密文 GHASH", EXEC),
    ("n_m7d_out", "M7 输出存转", "环形存转 64KB·校验通过包尾交付·期望 Tag FIFO(8)", FIFO),
]
for k, (nid, t, b, cl) in enumerate(enc_rows):
    c.node(nid, 220, 790 + 60 * k, 240, 50, t, b, cl)
for k, (nid, t, b, cl) in enumerate(dec_rows):
    c.node(nid, 540, 790 + 60 * k, 240, 50, t, b, cl)
for k in range(5):
    c.edge("e_enc_%d" % k, enc_rows[k][0], enc_rows[k + 1][0], "", 0,
           [(340, 840 + 60 * k)])
    c.edge("e_dec_%d" % k, dec_rows[k][0], dec_rows[k + 1][0], "", 0,
           [(660, 840 + 60 * k)])

c.node("n_ctx", 200, 1190, 280, 80, "4 流上下文 ×4（密钥 128b+IV 96b+rk+H 幂）",
       "轮密钥双 bank：在途包按旧钥〔②-6〕<br>装载通道 rk_load_*（T-L1~T-L7〔D-9 随访〕）", MEM)
c.node("n_m10", 520, 1190, 280, 80, "M10 gcm_err_obs（错误统计与观测）",
       "E1~E7 汇总·32b 回绕计数·ILA 预留〔②-4/②-5〕", CTRL)

# ---- 端口（IF-1~IF-10，不新增） ----
c.node("n_p_clk", 20, 620, 100, 60, "IF-9 / IF-10",
       "i_clk_data 200M<br>i_clk_cfg 100M<br>i_rst_n 异步低有效", CTRL)
c.node("n_p_senc", 20, 710, 100, 70, "IF-1 S_AXIS_ENC",
       "512b 明文+AAD<br>TKEEP/TSTRB/TLAST<br>TUSER 48b", CTRL)
c.node("n_p_menc", 20, 800, 100, 70, "IF-3 M_AXIS_ENC",
       "512b 密文<br>（Tag 不占线路字节〔②-16〕）", CTRL)
c.node("n_p_tagout", 20, 890, 100, 80, "IF-4 Tag 输出口",
       "valid+ready<br>data 128b·sid 2b<br>（U-3 反压已签）", CTRL)
c.node("n_p_sdec", 880, 710, 100, 70, "IF-2 S_AXIS_DEC",
       "512b 密文+AAD<br>TKEEP/TSTRB/TLAST<br>TUSER 48b", CTRL)
c.node("n_p_tagin", 880, 800, 100, 80, "IF-7 Tag 输入口",
       "valid+ready<br>期望 Tag 128b·sid 2b<br>（U-2/U-3 已签）", CTRL)
c.node("n_p_mdec", 880, 900, 100, 70, "IF-5 M_AXIS_DEC",
       "512b 明文<br>verify 失败不出明文〔答 2.2〕", CTRL)
c.node("n_p_vfail", 880, 990, 100, 60, "IF-6 o_verify_fail",
       "脉冲 1 拍+粘滞<br>（W1C 清零）", CTRL)

# ================= 连线 =================
# 配置面
c.edge("e_axi_m8", "n_p_axi", "n_m8", "IF-8 S_AXI_LITE 32b/12b", 0, [(150, 340)])
c.edge("e_m8_m9", "n_m8", "n_m9", "寄存器读写侧带（密钥 128b×4/IV 96b×4/MODE/SOFT_RST）", 0,
       [(500, 340)])
c.edge("e_clk_cfg", "n_p_clk", "c_cfg", "i_clk_cfg / rst_cfg_n", 0,
       [(140, 650), (140, 430)])
c.edge("e_clk_data", "n_p_clk", "c_m1", "i_clk_data / rst_data_n", 0, [(160, 670)])

# CDC 跨域（全部虚线，走廊 x=500/620/740/860）
c.edge("e_c12", "n_m9", "n_m2",
       "C1/C2 密钥 128b×4+IV 96b×4（多比特握手 req/ack+数据保持）", 1,
       [(620, 410), (620, 680)], color="#9673a6")
c.edge("e_c34e", "n_m9", "c_enc",
       "C3 MODE 双 FF · C4 软复位（异步断言+同步释放）", 1,
       [(530, 330), (500, 330), (500, 570), (260, 570), (260, 770)], color="#9673a6")
c.edge("e_c34d", "n_m9", "c_dec",
       "C3/C4 同上（DEC 侧对称落点 M6/M7）", 1,
       [(740, 410), (740, 770)], color="#9673a6")
c.edge("e_c58", "n_m10", "n_m9",
       "C5/C6/C7/C8 回读：状态影子·计数快照（冻结读）·事件回执", 1,
       [(860, 1230), (860, 480), (680, 480), (680, 410)], color="#9673a6")

# 数据口
c.edge("e_senc", "n_p_senc", "c_enc", "IF-1 明文+AAD 512b", 0,
       [(170, 740), (170, 830)])
c.edge("e_menc", "c_enc", "n_p_menc", "IF-3 密文 512b", 0,
       [(150, 1040), (150, 830)])
c.edge("e_tagout", "c_enc", "n_p_tagout", "IF-4 Tag 128b（valid/ready/sid）", 0,
       [(130, 1080), (130, 930)])
c.edge("e_sdec", "n_p_sdec", "c_dec", "IF-2 密文+AAD 512b", 0,
       [(810, 740), (810, 830)])
c.edge("e_tagin", "n_p_tagin", "c_dec", "IF-7 期望 Tag 128b", 0,
       [(850, 840), (850, 880)])
c.edge("e_mdec", "c_dec", "n_p_mdec", "IF-5 明文 512b", 0,
       [(830, 1040), (830, 930)])
c.edge("e_vfail", "c_dec", "n_p_vfail", "IF-6 verify_fail", 0,
       [(840, 1080), (840, 1020)])

# 核内（含 v0.2 装载通道 T-L 标注）
c.edge("e_m2_ctx", "n_m2", "n_ctx",
       "rk 写入真 BRAM〔U-C〕+ H 幂（ST_KEY_COMMIT 包边界生效）", 0,
       [(190, 710), (190, 1230)])
c.edge("e_ctx_enc", "n_ctx", "c_enc",
       "装载通道 rk_load_*/o_rk_bank_sel（T-L1~T-L7）+ H 幂 4×128b（按 SID 选通）", 0,
       [(340, 1190), (340, 1160)])
c.edge("e_ctx_dec", "n_ctx", "c_dec",
       "装载通道 rk_load_*/o_rk_bank_sel（T-L1~T-L7）+ H 幂 4×128b（按 SID 选通）", 0,
       [(660, 1190), (660, 1160)])
c.edge("e_err_enc", "c_enc", "n_m10", "E1~E3/E6 脉冲（J0 空闲槽调度〔R-6=方案①〕）", 1,
       [(240, 1160), (240, 1170), (560, 1170), (560, 1190)])
c.edge("e_err_dec", "c_dec", "n_m10", "E1~E4/E6 脉冲", 1,
       [(760, 1160), (760, 1180), (620, 1180), (620, 1190)])

c.write("doc/arch_top.drawio", page_w=1100, page_h=1400)
