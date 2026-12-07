# -*- coding: utf-8 -*-
"""10 张模块逻辑框图共用图框（gen_arch_logic.py / gen_arch_logic2.py 复用）。"""
from gen_arch_lib import Canvas, CTRL, MEM, EXEC, FIFO, DOM, legend

ERRC = ("#fff2cc", "#ffd966", "#d6b656")   # 错误分支（执行域色）


def frame(c, title, sub, clkrst="clk_data 200M · rst_data_n<br>（异步断言+同步释放）"):
    c.node("n_title", 260, 20, 480, 60, title, sub, DOM)
    legend(c, 40, 20, 200, 160)
    c.node("n_clk", 760, 20, 200, 160, "时钟 / 复位", clkrst, DOM)


def content(c, title="内部数据通路（关键参数）", h=430):
    c.node("c_datapath", 260, 200, 480, h, title, "", DOM)


def port(c, i, side, y, title, body, h=70):
    x = 40 if side == "L" else 820
    c.node(i, x, y, 140, h, title, body, CTRL)


def fsm_box(c, states, err_states=(), y=680, note="", w=120, gap=20):
    """states: [(id,label,body)] 水平链；err_states: [(id,label,body,from_idx)] 下挂。"""
    c.node("c_fsm", 40, 660, 920, 220,
           "状态机 ST_ 链（default 分支·非法态自恢复〔规则 §4.3〕）" + ("　" + note if note else ""),
           "", DOM)
    n = len(states)
    total = n * w + (n - 1) * gap
    x0 = 500 - total // 2
    for k, (sid, lbl, body) in enumerate(states):
        c.node(sid, x0 + k * (w + gap), y, w, 60, lbl, body, MEM)
        if k:
            c.edge("e_fs%d" % k, states[k - 1][0], sid, "", 0,
                   [(x0 + k * (w + gap) - 10, y + 30)])
    for k, (sid, lbl, body, fi) in enumerate(err_states):
        x = x0 + fi * (w + gap)
        c.node(sid, x, y + 100, w, 60, lbl, body, ERRC)
        c.edge("e_fe%d" % k, states[fi][0], sid, "", 1,
               [(x + w // 2, y + 60), (x + w // 2, y + 100)])
