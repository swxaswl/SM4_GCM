# -*- coding: utf-8 -*-
"""SM4-GCM 框图生成公共库（TPL-004）。

规范（自检基线）：
- 坐标/尺寸/拐点均为 10 的整数倍；中轴 X_center=500；
- 连线全正交 edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;
- 图元 ID 语义化：c_ 容器 / n_ 模块 / e_ 连线；
- 配色低饱和微渐变（四功能域 + 域容器 + CDC 隔离带）；
- 文本防溢出 whiteSpace=wrap + 左右 8px 内边距；连线标签白底。
"""
import io
import os
import html as _html
import xml.etree.ElementTree as ET

# ---- 配色（低饱和微渐变，按功能域） ----
CTRL = ("#dae8fc", "#7ea6e0", "#6c8ebf")   # 接口/控制/读通路
MEM  = ("#e1d5e7", "#b598c9", "#9673a6")   # 缓存/RAM/仲裁/状态机
EXEC = ("#fff2cc", "#ffd966", "#d6b656")   # 执行/计算/写通路
FIFO = ("#d5e8d4", "#97d077", "#82b366")   # 队列/FIFO/缓冲
DOM  = ("#f5f5f5", "#d9d9d9", "#999999")   # 时钟域/分区容器
BAND = ("#ffffff", "#eeeeee", "#666666")   # CDC 隔离带


def esc(t):
    return _html.escape(t, quote=True)


class Canvas:
    """一张 drawio 图页的图元集合。"""

    def __init__(self, diagram_id, name):
        self.diagram_id = diagram_id
        self.name = name
        self.cells = []

    def node(self, i, x, y, w, h, title, body="", color=CTRL, dash=0,
             fs_body=11, align="center"):
        f, g, s = color
        lbl = '<b><font style="font-size:12px">' + title + '</font></b>'
        if body:
            lbl += '<br><font style="font-size:%dpx">' % fs_body + body + '</font>'
        st = ("rounded=1;arcSize=10;whiteSpace=wrap;html=1;align=%s;"
              "verticalAlign=middle;spacingLeft=8;spacingRight=8;"
              "fillColor=%s;gradientColor=%s;strokeColor=%s;dashed=%d;"
              % (align, f, g, s, dash))
        self.cells.append(
            '<mxCell id="%s" value="%s" style="%s" vertex="1" parent="1">'
            '<mxGeometry x="%d" y="%d" width="%d" height="%d" as="geometry"/></mxCell>'
            % (i, esc(lbl), st, x, y, w, h))

    def edge(self, i, src, dst, label="", dashed=0, pts=None, color="#6c8ebf",
             exit_pt=None, entry_pt=None):
        """exit_pt/entry_pt = (x, y) 归一化锚点，如 (0.25, 1)。"""
        p = ""
        if pts:
            arr = "".join('<mxPoint x="%d" y="%d"/>'
                          % (int(round(px / 10.0)) * 10, int(round(py / 10.0)) * 10)
                          for px, py in pts)
            p = '<Array as="points">' + arr + '</Array>'
        lbl = ' labelBackgroundColor=#ffffff;' if label else ""
        ea = ""
        if exit_pt:
            ea += "exitX=%s;exitY=%s;" % exit_pt
        if entry_pt:
            ea += "entryX=%s;entryY=%s;" % entry_pt
        self.cells.append(
            '<mxCell id="%s" value="%s" style="edgeStyle=orthogonalEdgeStyle;rounded=0;'
            'html=1;dashed=%d;strokeColor=%s;%s%sfontSize=11;" edge="1" parent="1" '
            'source="%s" target="%s"><mxGeometry relative="1" as="geometry">%s</mxGeometry></mxCell>'
            % (i, esc(label), dashed, color, lbl, ea, src, dst, p))

    def write(self, relpath, page_w=1100, page_h=1450):
        xml = (
            '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<mxfile agent="sm4-gcm-arch-gen" version="24.0">\n'
            '<diagram id="%s" name="%s">\n'
            '<mxGraphModel dx="1200" dy="900" grid="1" gridSize="10" guides="1" '
            'tooltips="1" connect="1" arrows="1" fold="1" page="1" pageScale="1" '
            'pageWidth="%d" pageHeight="%d" math="0" shadow="0">\n'
            '<root><mxCell id="0"/><mxCell id="1" parent="0"/>\n'
            % (self.diagram_id, esc(self.name), page_w, page_h)
            + "\n".join(self.cells)
            + '\n</root>\n</mxGraphModel>\n</diagram>\n</mxfile>\n')
        out = os.path.normpath(os.path.join(
            os.path.dirname(os.path.abspath(__file__)), "..", relpath))
        io.open(out, "w", encoding="utf-8", newline="\n").write(xml)
        ET.fromstring(xml)  # 良构性自检
        print("OK", out, len(self.cells), "cells")


LEGEND_TEXT = (
    '<b><font style="font-size:12px">图例</font></b><br>'
    '<font style="font-size:11px">'
    '<font color="#6c8ebf">■</font> 接口/控制/读通路　'
    '<font color="#9673a6">■</font> 缓存/RAM/状态机<br>'
    '<font color="#d6b656">■</font> 执行/计算/写通路　'
    '<font color="#82b366">■</font> 队列/FIFO/缓冲<br>'
    '实线=数据/控制流；虚线=CDC/反馈/异常<br>'
    '全部坐标 10 的整数倍·全正交走线</font>')


def legend(c, x=40, y=30, w=200, h=160, extra=""):
    c.node("n_legend", x, y, w, h, "",
           LEGEND_TEXT + ("<br><font style=\"font-size:11px\">" + extra + "</font>" if extra else ""),
           DOM, align="left")
