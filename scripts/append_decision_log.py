# -*- coding: utf-8 -*-
"""append_decision_log.py — decision_log 追加 D-2026-12-10-7 条目 + DEF-6 状态行更新（保编码）"""
import os

LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

def load(path):
    raw = open(path, "rb").read()
    for enc in ("utf-8", "gb18030"):
        try:
            return raw, raw.decode(enc), enc
        except UnicodeDecodeError:
            continue
    raise RuntimeError(path)

def save(path, text, enc, raw):
    eol = "\r\n" if b"\r\n" in raw else "\n"
    open(path, "wb").write(text.replace("\r\n", "\n").replace("\n", eol).encode(enc))

# ---- 1) decision_log.md：插入 D-2026-12-10-7（追加在本节末尾标记之前）----
P1 = os.path.join(LROOT, "doc", "decision_log.md")
raw, txt, enc = load(P1)
print("decision_log encoding:", enc)

ENTRY = """### D-2026-12-10-7 DEF-6 定案（C1-a∗C1-b 复合）+ 双修落地、双门绿
- 事项：小刘 DEF6B 判别探针（gcm_ctl.sv `ifdef 临时打点，HB 周期采 w_bf_cnt/w_ks_cnt/w_head_need/w_wr_enc_words_cnt + 事件，TB 零改动、跑毕删除）GCM PPS=2 复现：p8 稳态 bf=25 ks=16 need=64 wrw=999（words<1024 ⇒ C1 系，C2 排除），算术闭合（1024 组−被清 25 组=63936B vs beat1..999 消费 63920B，残 16B=alen<64）。定案：**C1-a（:833-835 清零吞 p8 已入账 25 组，[D6P-TLP] ksp_d=25@cyc43533）∗ C1-b（:729 sid 滤波丢收口包尾组 25 次，[D6P-KSD] 包界 3/5/3/3/3/5/3——包尾"借用下一包组"错字节并把 p7 TLP 拖后放大清零量）**；C1-c 排除（[D6P-ADVZ]=0、advin=advout=8192 全发）。口径修正：「p8 仅 1 拍受理」系探针静默误读（实测全 1024 拍受理，卡 beat1000 起 25 拍）。
- 决策（经理裁定口径，小刘执行）：双修落地（仅 gcm_ctl.sv）——C1-b 回流按记录 sid 认领（放行 BF 队头在排包在途组）；C1-a 清零改「在途组入账后再清」（w_ks_keep+BF 拍 epoch 打标，仅丢残留 R=cnt−keep；keep=0 退化原全清=DEF-4 ②包尾域逐拍等价、①同拍 push 语义不变）。双门绿（vlogan EXIT=0/Error=0；verilator lint UNDRIVEN/UNUSED/WARN=0）；自证推演（p8 TLAST 逐拍表）落 DEF-6 §8.3；修后不跑仿真，统一复测小孙执行。
- 影响：DEF-6 冻结链闭环待统一复测实证；顺带消除「包尾借用错字节」XOR 隐患（GCM XOR 复测观察项）；TP-MEAS 出数闸口开闸条件=统一复测绿。

"""

MARK = "---\n*新条目追加在本节之后，按日期倒序维护。*"
if MARK not in txt:
    raise RuntimeError("marker not found")
txt = txt.replace(MARK, ENTRY + MARK, 1)
save(P1, txt, enc, raw)
print("decision_log: entry inserted")

# ---- 2) DEF-6 缺陷单状态行更新 ----
P2 = os.path.join(LROOT, "doc", "defect_DEF-2026-12-09-6_tail_packet_stranding.md")
raw, txt, enc = load(P2)
print("def6 encoding:", enc)
old = "- 状态：OPEN（已定位到两候选路径，差 1 拍分辨）"
new = "- 状态：OPEN（定案 C1-a∗C1-b + 双修已落地、双门绿，待统一复测关闭）"
if old not in txt:
    raise RuntimeError("status line not found")
txt = txt.replace(old, new, 1)
save(P2, txt, enc, raw)
print("def6: status updated")
