# -*- coding: utf-8 -*-
"""生成 doc/arch_block.drawio —— M1~M10 模块框图（信号级互连）。
依据 microarch v0.3 §1/§2 + ICD v0.4 + naming_dictionary v1.2 + D-2026-12-07-1/4/7/8。
坐标 10 的整数倍；中轴 500（容器 140..860，端口列 20..120/880..980 镜像）；全正交。
"""
from gen_arch_lib import Canvas, CTRL, MEM, EXEC, FIFO, DOM, BAND, legend

c = Canvas("arch_block", "SM4-GCM 模块框图")

c.node("n_title", 320, 30, 360, 60, "SM4-GCM 模块框图（M1~M10 信号级互连）",
       "连线标注=信号组名（命名词典 v1.2）· 数据通路 512b=4 blk/拍", DOM)
legend(c, 40, 30, 200, 160, "反馈/控制虚线走 x=150/850 走廊")

# ---- clk_cfg 域 ----
c.node("c_cfg", 140, 210, 720, 160, "clk_cfg (100MHz) 域", "", DOM)
c.node("n_m8", 180, 250, 320, 100, "M8 gcm_regs",
       "S_AXI-Lite 32b/12b〔IF-8〕· 寄存器读写侧带<br>映射已冻结〔D-2026-12-07-1 A〕", MEM)
c.node("n_m9", 500, 250, 320, 100, "M9 gcm_cfg_cdc",
       "握手/双 FF/影子/快照/同步释放〔③-7〕<br>C1~C8 落点（microarch §5）", MEM)

# ---- CDC 隔离带 ----
c.node("c_band", 140, 390, 720, 80, "CDC 隔离带（clk_cfg ↔ clk_data）", "", BAND, dash=1)
c.node("n_c12", 150, 410, 220, 50, "C1/C2 密钥+IV", "多比特握手 req/ack", MEM)
c.node("n_c34", 390, 410, 220, 50, "C3/C4 控制+软复位", "双 FF·异步断言+同步释放", MEM)
c.node("n_c58", 630, 410, 220, 50, "C5~C8 状态/计数/事件", "影子+双 FF·握手快照", MEM)

# ---- M1 容器（clk_data 域） ----
c.node("c_m1", 140, 500, 720, 620, "M1 sm4_gcm_top（clk_data 200MHz · 纯结构集成 · 参数经 sm4_gcm_pkg）",
       "", DOM)

# 三列栅格：x=170/400/630，w=200，中心 270/500/730（镜像对称）
c.node("n_m2", 170, 540, 200, 110, "M2 sm4_key_exp",
       "rk 扩展 32 轮·H/H²~H⁴<br>rk 真 BRAM 双 bank〔U-C〕", EXEC)
c.node("n_m4", 400, 540, 200, 110, "M4 gcm_ctr",
       "IV 96b×8·块计数 32b×2<br>J0={IV,1}·4 blk/拍预递增", CTRL)
c.node("n_m10", 630, 540, 200, 110, "M10 gcm_err_obs",
       "E1~E7 汇总·32b 回绕计数<br>粘滞位 W1C·ILA 预留", CTRL)

c.node("n_m3", 170, 680, 200, 130, "M3 sm4_enc_core ×4 lane",
       "32 级全展开流水<br>读出缓存(双 bank)〔D-7〕<br>key-mux 4:1 按 sid", EXEC)
c.node("n_m5", 400, 680, 200, 130, "M5 ghash_core",
       "4 路 Mastrovito×3 级流水<br>Y'=(X₁⊕Y)·H⁴⊕X₂·H³⊕X₃·H²⊕X₄·H<br>Tag=GHASH⊕E_K(J0)", EXEC)
c.node("n_m6", 630, 680, 200, 130, "M6 gcm_ctl",
       "包级 FSM·TUSER 48b 切段<br>64KB 拒包/丢包/旁路总控", MEM)

c.node("n_m7", 170, 850, 660, 150, "M7 gcm_axis_if（每方向 1 套）",
       "skid(2)+弹性 FIFO(8)+字节计数 36b · 存转缓冲 64KB/方向（数据 RAM 512b×1024 + 包描述符 FIFO 16）<br>"
       "Tag FIFO(ENC 4 / DEC 期望 8) · 包尾交付 · 存转后整包丢弃 ST_OUT_DISCARD〔D-2026-12-04-8〕", FIFO)

# ---- 端口 ----
c.node("n_p_axi", 20, 250, 100, 80, "IF-8", "S_AXI_LITE<br>32b/12b", CTRL)
c.node("n_p_senc", 20, 640, 100, 70, "IF-1 S_AXIS_ENC", "512b 明文+AAD<br>TUSER 48b", CTRL)
c.node("n_p_sdec", 20, 730, 100, 70, "IF-2 S_AXIS_DEC", "512b 密文+AAD<br>TUSER 48b", CTRL)
c.node("n_p_tagin", 20, 820, 100, 70, "IF-7 Tag 输入口", "期望 Tag 128b<br>valid/ready/sid", CTRL)
c.node("n_p_menc", 880, 640, 100, 70, "IF-3 M_AXIS_ENC", "512b 密文", CTRL)
c.node("n_p_mdec", 880, 730, 100, 70, "IF-5 M_AXIS_DEC", "512b 明文", CTRL)
c.node("n_p_tagout", 880, 820, 100, 70, "IF-4 Tag 输出口", "Tag 128b<br>valid/ready/sid", CTRL)
c.node("n_p_err", 880, 910, 100, 80, "IF-6 + 错误端口组",
       "o_verify_fail<br>E1~E7（o_err_*）", CTRL)

# ================= 连线 =================
c.edge("e_m8_m9", "n_m8", "n_m9", "寄存器读写侧带（KEY/IV_INIT/CTRL）", 0, [(500, 330)])
c.edge("e_axi", "n_p_axi", "n_m8", "S_AXI_LITE", 0, [(145, 290)])
c.edge("e_m9_m2", "n_m9", "n_m2", "C1/C2 落地：i_key_in 128b·i_key_load·o_key_ack（IV→M4 同通道）",
       1, [(490, 390), (270, 390)], color="#9673a6")
c.edge("e_m9_m6", "n_m9", "n_m6", "C3 MODE/CORE_EN 双 FF · C4 软复位", 1,
       [(730, 390), (730, 500), (760, 500), (760, 680)], color="#9673a6")
c.edge("e_m10_m9", "n_m10", "n_m9", "C5 状态影子·C6 计数快照·C7/C8 事件回执", 1,
       [(850, 560), (850, 470), (660, 470), (660, 390)], color="#9673a6")

c.edge("e_m2_m3", "n_m2", "n_m3", "装载通道 T-L1~T-L7：rk_load_valid/ready/data 128b/addr 5b + o_rk_bank_sel",
       0, [(220, 655), (220, 680)], exit_pt=(0.25, 1), entry_pt=(0.25, 0))
c.edge("e_m2_m5", "n_m2", "n_m5", "w_h_pow 4×128b（H,H²,H³,H⁴ 按 SID 选通）", 0,
       [(320, 660), (500, 660)], exit_pt=(0.75, 1), entry_pt=(0.5, 0))
c.edge("e_m4_m3", "n_m4", "n_m3", "o_ctr_blocks 4×128b + o_j0 128b（J0 空闲槽注入〔R-6=①〕）", 0,
       [(440, 650), (320, 650)], exit_pt=(0.2, 1), entry_pt=(0.75, 0))
c.edge("e_m6_m4", "n_m6", "n_m4", "i_pkt_start·i_sid·i_payload_blocks（PKT_LEN/AAD_LEN 换算）", 0,
       [(620, 690), (620, 585)], exit_pt=(0, 0.3), entry_pt=(1, 0.5))
c.edge("e_m3_m5", "n_m3", "n_m5", "w_j0_enc 128b（E_K(J0)→Tag 异或〔§3.4〕）", 0,
       [(385, 720)], exit_pt=(1, 0.3), entry_pt=(0, 0.3))
c.edge("e_m5_m6", "n_m5", "n_m6", "o_tag_calc 128b·o_tag_match", 0,
       [(615, 710)], exit_pt=(1, 0.2), entry_pt=(0, 0.2))
c.edge("e_m6_m5", "n_m6", "n_m5", "i_blk 4×128b·i_blk_valid 4b·i_phase（AAD/DATA/LEN 切段）", 0,
       [(615, 780)], exit_pt=(0, 0.8), entry_pt=(1, 0.8))
c.edge("e_m6_m3", "n_m6", "n_m3", "i_block_in 4×128b·i_sid（载荷块→CTR 加密）", 0,
       [(700, 820), (245, 820), (245, 800)], exit_pt=(0.5, 1))
c.edge("e_m3_m7", "n_m3", "n_m7", "o_block_out 4×128b·o_blk_valid·o_sid（⊕ 载荷块）", 0,
       [(270, 850)], exit_pt=(0.5, 1), entry_pt=(0.15, 0))
c.edge("e_m5_m7", "n_m5", "n_m7", "o_tag_calc 128b→包描述符/Tag FIFO（保持至包尾〔D-8〕）", 0,
       [(500, 850)], exit_pt=(0.5, 1), entry_pt=(0.5, 0))
c.edge("e_m7_m6", "n_m7", "n_m6", "512b 块流·i_sop/i_tlast/i_tuser 48b·i_pkt_byte_cnt 36b", 0,
       [(730, 850), (730, 810)], exit_pt=(0.85, 0), entry_pt=(0.5, 1))
c.edge("e_m6_m7", "n_m6", "n_m7", "包描述符结论（放行/丢弃）·o_tag_valid·o_bypass·o_ctx_sw", 0,
       [(680, 810), (680, 850)], exit_pt=(0.25, 1), entry_pt=(0.75, 0))
c.edge("e_bp_m7", "n_m7", "n_m6", "反压联动 ready（数据不丢）", 1,
       [(150, 940), (150, 620), (630, 620)], color="#9673a6")
c.edge("e_err_m10", "n_m6", "n_m10", "o_err_* E1~E6 脉冲（M4/M7 同汇）", 1,
       [(830, 745), (850, 745), (850, 640), (730, 640)], color="#9673a6")

c.edge("e_p_senc", "n_p_senc", "n_m7", "IF-1 512b", 0, [(160, 675), (160, 900)])
c.edge("e_p_sdec", "n_p_sdec", "n_m7", "IF-2 512b", 0, [(145, 765)])
c.edge("e_p_tagin", "n_p_tagin", "n_m7", "IF-7 期望 Tag", 0, [(160, 855), (160, 950)])
c.edge("e_p_menc", "n_m7", "n_p_menc", "IF-3 密文 512b", 0, [(840, 900), (840, 700)])
c.edge("e_p_mdec", "n_m7", "n_p_mdec", "IF-5 明文 512b", 0, [(825, 765)])
c.edge("e_p_tagout", "n_m7", "n_p_tagout", "IF-4 Tag", 0, [(855, 855), (855, 880)])
c.edge("e_p_err", "n_m10", "n_p_err", "E1~E7·o_verify_fail（IF-6）", 0,
       [(780, 650), (865, 650), (865, 950)])

c.write("doc/arch_block.drawio", page_w=1100, page_h=1180)
