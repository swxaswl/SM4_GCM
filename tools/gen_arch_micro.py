# -*- coding: utf-8 -*-
"""生成 doc/arch_microarch.drawio —— SM4-GCM 微架构图（TPL-004）。
内容：SM4 全展开 4 条/方向流水 + key-mux、GHASH 4 路 Mastrovito+3 级流水、
包控 FSM 阶段、FIFO 位置。坐标/尺寸 10 的整数倍；中轴 500；全正交走线。
"""
import io, os, html as _html
import xml.etree.ElementTree as ET

CTRL = ("#dae8fc", "#7ea6e0", "#6c8ebf")
MEM  = ("#e1d5e7", "#b598c9", "#9673a6")
EXEC = ("#fff2cc", "#ffd966", "#d6b656")
FIFO = ("#d5e8d4", "#97d077", "#82b366")
DOM  = ("#f5f5f5", "#d9d9d9", "#999999")

cells = []

def esc(t):
    return _html.escape(t, quote=True)

def node(i, x, y, w, h, title, body="", color=CTRL, dash=0, fs_body=11):
    f, g, s = color
    lbl = '<b><font style="font-size:12px">' + title + '</font></b>'
    if body:
        lbl += '<br><font style="font-size:%dpx">' % fs_body + body + '</font>'
    st = ("rounded=1;arcSize=10;whiteSpace=wrap;html=1;align=center;verticalAlign=middle;"
          "spacingLeft=8;spacingRight=8;fillColor=%s;gradientColor=%s;strokeColor=%s;dashed=%d;"
          % (f, g, s, dash))
    cells.append('<mxCell id="%s" value="%s" style="%s" vertex="1" parent="1">'
                 '<mxGeometry x="%d" y="%d" width="%d" height="%d" as="geometry"/></mxCell>'
                 % (i, esc(lbl), st, x, y, w, h))

def edge(i, src, dst, label="", dashed=0, pts=None, color="#6c8ebf"):
    p = ""
    if pts:
        arr = "".join('<mxPoint x="%d" y="%d"/>' % (px, py) for px, py in pts)
        p = '<Array as="points">' + arr + '</Array>'
    lbl = ' labelBackgroundColor=#ffffff;' if label else ""
    cells.append('<mxCell id="%s" value="%s" style="edgeStyle=orthogonalEdgeStyle;rounded=0;'
                 'html=1;dashed=%d;strokeColor=%s;%sfontSize=11;" edge="1" parent="1" '
                 'source="%s" target="%s"><mxGeometry relative="1" as="geometry">%s</mxGeometry></mxCell>'
                 % (i, esc(label), dashed, color, lbl, src, dst, p))

# ================= 标题 / 图例 =================
node("n_title", 320, 40, 360, 60, "SM4-GCM 微架构图",
     "SM4 流水 · GHASH 并行 · 包控 FSM · FIFO 位置（依据 microarch §2/§3/§4）", DOM)
leg = ('<font style="font-size:11px">'
       '<font color="#6c8ebf">■</font> 控制/读通路　<font color="#9673a6">■</font> 缓存/状态机/上下文<br>'
       '<font color="#d6b656">■</font> 执行/计算/写通路　<font color="#82b366">■</font> 队列/FIFO/缓冲<br>'
       '实线=数据/控制流；虚线=错误/反馈路径<br>ENC/DEC 两方向结构完全同构（§1.2）</font>')
cells.append('<mxCell id="n_legend" value="%s" style="rounded=1;arcSize=10;whiteSpace=wrap;html=1;'
             'align=left;verticalAlign=top;spacingLeft=8;spacingRight=8;spacingTop=4;'
             'fillColor=#ffffff;strokeColor=#999999;" vertex="1" parent="1">'
             '<mxGeometry x="40" y="40" width="250" height="130" as="geometry"/></mxCell>'
             % esc('<b><font style="font-size:12px">图例</font></b><br>' + leg))

# ================= A 带：SM4 全展开流水 + key-mux（§3） =================
node("c_sm4", 100, 180, 800, 300,
     "A. SM4 全展开流水（M3 sm4_enc_core）· 32 级 · 4 条/方向 ×2 方向 = 8 条（microarch §3）", "", DOM)
node("n_blk_in", 120, 210, 160, 50, "块输入 4×128b/拍", "512b = 4 块/拍（〔答 3.1〕）", CTRL)
node("n_st1", 120, 290, 170, 60, "级 1（每级 1 轮）",
     "4×S盒(8b→8b)→L→⊕rk<br>128b 级间寄存", EXEC)
node("n_st2", 320, 290, 170, 60, "级 2~31（同构）",
     "每级 128b key-mux<br>按 sid 2b 4:1 选通 rk", EXEC)
node("n_st3", 520, 290, 170, 60, "级 32",
     "输出寄存<br>o_blk_valid/sid 随块流转", EXEC)
node("n_blk_out", 720, 290, 160, 60, "块输出 128b", "×4 条并行 /拍", CTRL)
node("n_j0", 120, 380, 220, 60, "J0 块调度（§3.4 方案一）",
     "SOP 拍注入 SM4 空闲槽<br>结果按 tag 回收 → E_K(J0)", EXEC)
node("n_keymux", 380, 380, 280, 60, "key-mux 代价（§3.3）",
     "每级 128b 4:1 ≈128 LUT6/级<br>32 级×2 方向 ≈8k LUT（估算）", MEM)
node("n_rk", 700, 380, 180, 60, "轮密钥 rk[0..31]×4 流",
     "M2 双 bank（在途包旧钥〔②-6〕）", MEM)

edge("e_a1", "n_blk_in", "n_st1", "4 块/拍", 0, [(200, 280)])
edge("e_a2", "n_st1", "n_st2", "", 0, [(300, 320)])
edge("e_a3", "n_st2", "n_st3", "", 0, [(500, 320)])
edge("e_a4", "n_st3", "n_blk_out", "", 0, [(710, 320)])
edge("e_a5", "n_j0", "n_st1", "注入空闲槽", 0, [(230, 370)])
edge("e_a6", "n_rk", "n_keymux", "", 0, [(690, 410)])
edge("e_a7", "n_keymux", "n_st2", "每级 rk 选通", 0, [(520, 370), (400, 370)])

# ================= B 带：GHASH 4 路 Mastrovito + 3 级流水（§4） =================
node("c_ghash", 100, 510, 800, 310,
     "B. GHASH / GF(2^128)（M5 ghash_core）· 4 路 Mastrovito 位并行 · 3 级流水（microarch §4）", "", DOM)
node("n_window", 120, 540, 420, 50, "4 块窗口累加（§4.2）",
     "Y'=(X₁⊕Y)·H⁴ ⊕ X₂·H³ ⊕ X₃·H² ⊕ X₄·H（恰好 4 次乘法/拍/方向）", EXEC)
node("n_tag", 580, 540, 300, 50, "Tag 生成/比对（§4.1）",
     "Tag=GHASH_final⊕E_K(J0)；DEC 侧 o_tag_match", EXEC)

mx_x = [130, 320, 510, 700]
mx_lbl = ["乘法器① (X₁⊕Y)·H⁴", "乘法器② X₂·H³", "乘法器③ X₃·H²", "乘法器④ X₄·H"]
for k in range(4):
    node("n_mx%d" % k, mx_x[k], 610, 170, 30, mx_lbl[k], "", EXEC)
    node("n_mx%d_s0" % k, mx_x[k], 650, 170, 30, "S1 部分积 AND+XOR", "", EXEC)
    node("n_mx%d_s1" % k, mx_x[k], 690, 170, 30, "S2 XOR 树+GF 约减", "", EXEC)
    node("n_mx%d_s2" % k, mx_x[k], 730, 170, 30, "S3 ⊕y_acc 输出寄存", "", EXEC)
    edge("e_b_w%d" % k, "n_window", "n_mx%d" % k, "", 0, [(mx_x[k] + 80, 600)])
    edge("e_b_h%d" % k, "n_mx%d" % k, "n_mx%d_s0" % k, "", 0, None)
    edge("e_b_0%d" % k, "n_mx%d_s0" % k, "n_mx%d_s1" % k, "", 0, None)
    edge("e_b_1%d" % k, "n_mx%d_s1" % k, "n_mx%d_s2" % k, "", 0, None)

node("n_yacc", 330, 770, 340, 40, "y_acc 累加寄存（每包 Y=0〔标准〕）",
     "4 路 Mastrovito = 纯 LUT 阵列（不可映射 DSP）· 尾窗/段界暂存 ≤3 块", MEM)
edge("e_b_acc", "n_mx1_s2", "n_yacc", "4 路窗口结果 ⊕ y_acc（S3）", 0, [(400, 760)])
edge("e_b_out", "n_yacc", "n_tag", "Y' → GHASH_final", 0, [(830, 790)])

# ================= C 带：包控 FSM + FIFO 位置（§2 M6 / §2 M7） =================
node("c_fsm", 80, 850, 840, 360,
     "C. 包控 FSM（M6 gcm_ctl，每方向 1 个）+ FIFO 位置（M7 axis_if）（microarch §2）", "", DOM)
fsm = [("n_s0", "ST_CTL_IDLE", "复位/包间"),
       ("n_s1", "ST_CTL_SOP", "采样 TUSER 48b"),
       ("n_s2", "ST_CTL_AAD", "AAD→GHASH"),
       ("n_s3", "ST_CTL_PAYLOAD", "SM4∥GHASH 并行"),
       ("n_s4", "ST_CTL_FLUSH", "尾窗+长度块"),
       ("n_s5", "ST_CTL_TAG/CMP", "发/比对 Tag"),
       ("n_s6", "ST_CTL_DONE", "放行/丢弃")]
for k, (sid, t, b) in enumerate(fsm):
    node(sid, 90 + 120 * k, 900, 100, 50, t, b, MEM)
for k in range(6):
    edge("e_c_st%d" % k, fsm[k][0], fsm[k + 1][0], "", 0, [(160 + 120 * k, 930)])
edge("e_c_ret", "n_s6", "n_s0", "下一包（DONE→IDLE）", 0, [(860, 870), (140, 870)])

node("n_drop", 120, 1000, 220, 60, "ST_CTL_DROP（错误分支）",
     "吞包至 TLAST·清输出缓冲·报错 E1~E6〔②-7〕", MEM)
node("n_byp", 360, 1000, 220, 60, "ST_CTL_BYP（旁路分支）",
     "原文直出·不出 Tag·err 不拉高〔②-8〕", CTRL)
node("n_ctx2", 600, 1000, 280, 60, "包上下文寄存器 ×2/方向",
     "当前包 + 旧钥在途包（SID/PKT_LEN/AAD_LEN/bypass）", MEM)
edge("e_c_d1", "n_s3", "n_drop", "E2 长度不一致 / E6 上游 err", 1,
     [(500, 960), (230, 960), (230, 1000)])
edge("e_c_d2", "n_s1", "n_drop", "E3 AAD=0 / E5 SID 越界", 1,
     [(260, 970), (180, 970), (180, 1000)])
edge("e_c_d3", "n_s5", "n_drop", "E4 比对失败→丢弃", 1,
     [(740, 980), (160, 980), (160, 1000)])
edge("e_c_byp", "n_s1", "n_byp", "CTRL.MODE=1（包边界采样〔②-8〕）", 1,
     [(250, 990), (470, 990), (470, 1000)])

node("c_fifo", 80, 1080, 840, 120, "FIFO / 缓冲位置（M7 axis_if）", "", DOM, dash=1)
fifos = [("n_f0", "输入 skid（2 级）", ["skid[0]", "skid[1]"]),
         ("n_f1", "输入弹性 FIFO（深度 8）", ["槽 0", "槽 1", "… / 槽 7"]),
         ("n_f2", "ENC Tag FIFO（深度 4）", ["槽 0", "… / 槽 3"]),
         ("n_f3", "DEC 期望 Tag FIFO（深度 8）", ["槽 0", "槽 1", "… / 槽 7"]),
         ("n_f4", "输出存转 bank ×2", ["bank0 (PKT_BUF_DEPTH)", "bank1"])]
for k, (fid, cap, slots) in enumerate(fifos):
    x0 = 90 + 170 * k
    node(fid, x0, 1090, 140, 20, cap, "", FIFO)
    for j, s in enumerate(slots):
        node("%s_s%d" % (fid, j), x0, 1110 + 20 * j, 140, 20, s, "", FIFO, fs_body=10)
edge("e_c_f", "n_s3", "n_f1", "反压/毛刺吸收（§2 M7）", 0,
     [(500, 1070), (330, 1070), (330, 1090)])

# ================= 输出 =================
xml = ('<?xml version="1.0" encoding="UTF-8"?>\n'
       '<mxfile agent="sm4-gcm-arch-gen" version="24.0">\n'
       '<diagram id="arch_microarch" name="SM4-GCM 微架构">\n'
       '<mxGraphModel dx="1200" dy="900" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" '
       'arrows="1" fold="1" page="1" pageScale="1" pageWidth="1100" pageHeight="1250" math="0" shadow="0">\n'
       '<root><mxCell id="0"/><mxCell id="1" parent="0"/>\n'
       + "\n".join(cells) +
       '\n</root>\n</mxGraphModel>\n</diagram>\n</mxfile>\n')

out = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "doc",
                                    "arch_microarch.drawio"))
io.open(out, "w", encoding="utf-8", newline="\n").write(xml)
ET.fromstring(xml)
print("OK", out, len(cells), "cells")
