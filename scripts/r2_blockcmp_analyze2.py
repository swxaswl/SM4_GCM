# -*- coding: utf-8 -*-
"""r2_blockcmp_analyze2.py — R2 三方块流对拍 v2（rev128 归一 + COUT 512b 4-lane）
约定：探针 128b lane 字节序为小端（rev128 后与 golden 大端整数比）。
三方：ENC 入块(GBK E) vs capA 回放(COUT lane 流=DEC 入块) vs golden(AAD||CT||L)。
分类：rev(obs)==PT 块 => XOR 前（明文串喂）；== golden CT => 正确；跨 (sid,sp) => 串喂。
"""
import os, re, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__)))
from e4_golden_check import key_expand, sm4_enc_block, plain_byte  # noqa: E402

ARCH = os.path.join(os.path.dirname(__file__), "..", "sim", "logs", "20261210_r2_blockcmp")
PROBE = os.path.join(ARCH, "r2_blockcmp_probe.log")
PLEN, ALEN = 65536, 16
LEN_BLK = ((ALEN * 8) << 64) | ((PLEN - ALEN) * 8)
MASK = (1 << 128) - 1


def rev128(x):
    b = x.to_bytes(16, "big")
    return int.from_bytes(b[::-1], "big")


def golden_streams(sid, sp):
    key = ((0x01234567 + sid).to_bytes(4, "big") + 0x89ABCDEF.to_bytes(4, "big")
           + (0x00112233).to_bytes(4, "big") + (0x44556677 + sid).to_bytes(4, "big"))
    iv0 = ((0x11110000 + sid).to_bytes(4, "big") + (0x22220000).to_bytes(4, "big")
           + (0x33330000).to_bytes(4, "big"))
    iv_ctr = (int.from_bytes(iv0, "big") + sp) & ((1 << 96) - 1)
    rk = key_expand(key)
    aad = bytes(plain_byte(sid, sp, p) for p in range(ALEN))
    gh = [int.from_bytes(aad, "big")]
    pt_list, ct_list = [], []
    nctr = 2
    for off in range(0, PLEN - ALEN, 16):
        ctr = (iv_ctr << 32) | (nctr & 0xFFFFFFFF)
        ks = sm4_enc_block(rk, ctr.to_bytes(16, "big"))
        pt = bytes(plain_byte(sid, sp, ALEN + off + i) for i in range(16))
        ct = bytes(a ^ b for a, b in zip(pt, ks))
        gh.append(int.from_bytes(ct, "big"))
        pt_list.append(int.from_bytes(pt, "big"))
        ct_list.append(int.from_bytes(ct, "big"))
        nctr += 1
    gh.append(LEN_BLK)
    return {"gh": gh, "pt": pt_list, "ct": ct_list, "e_j0": None}


GOLD = {(s, p): golden_streams(s, p) for s in range(4) for p in range(2)}

GBLK = re.compile(r"\[GBLK\] side=(\w) pkt=(\S+) sid=(-?\d+) idx=(-?\d+) kind=(\w+) blk=([0-9a-fA-F]+)")
COUT = re.compile(r"\[COUT\] pkt=(\d+) sid=(\d+) beat=(\d+) keep=([0-9a-fA-F]+) last=(\d) user=([0-9a-fA-F]+) data=([0-9a-fA-F]+)")

gblk = {"E": [], "D": []}
cout = []
bad = 0
for ln in open(PROBE, encoding="utf-8", errors="replace"):
    if "[GBLK]" in ln:
        m = GBLK.search(ln)
        if not m:
            bad += 1
            continue
        gblk[m.group(1)].append((int(m.group(2)) if m.group(2).isdigit() else -1,
                                 int(m.group(3)), int(m.group(4)),
                                 m.group(5), int(m.group(6), 16)))
    elif "[COUT]" in ln:
        m = COUT.search(ln)
        if not m:
            bad += 1
            if bad < 4:
                print("[BAD-LINE]", ln[:120])
            continue
        cout.append((int(m.group(1)), int(m.group(2)), int(m.group(3)),
                     m.group(7), int(m.group(5)), int(m.group(7), 16)))
print(f"[PARSE] E={len(gblk['E'])} D={len(gblk['D'])} COUT={len(cout)} bad={bad}")

# ---- COUT -> 128b lane 流（capA 回放 = DEC 入块），按 pkt/sid 分组，lane k=0..3 顺序 ----
cout_pkts = {}
for (pkt, sid, beat, hexdata, last, data) in cout:
    for k in range(4):
        cout_pkts.setdefault((pkt, sid), []).append((data >> (128 * k)) & MASK)


def gblk_pkts(side):
    pkts = {}
    for (pkt, sid, idx, kind, blk) in gblk[side]:
        if kind in ("D", "L") and sid >= 0:
            pkts.setdefault((pkt, sid), []).append((idx, kind, blk))
    out = {}
    for key, lst in pkts.items():
        lst.sort()
        out[key] = [b for _, _, b in lst]
    return out


def classify(obs, sid, sp):
    r = rev128(obs)
    g = GOLD[(sid, sp)]
    if r == g["gh"][0]:
        return "AAD块(golden)"
    if r in g["ct"]:
        return f"CT正确 blk@{g['ct'].index(r)}"
    if r in g["pt"]:
        return f"**PT明文(XOR前) blk@{g['pt'].index(r)}**"
    if r == LEN_BLK:
        return "LEN块(golden)"
    for s in range(4):
        for p in range(2):
            if (s, p) == (sid, sp):
                continue
            gg = GOLD[(s, p)]
            if r in gg["pt"]:
                return f"PT串喂(sid={s},sp={p}) blk@{gg['pt'].index(r)}"
            if r in gg["ct"]:
                return f"CT串喂(sid={s},sp={p}) blk@{gg['ct'].index(r)}"
    return "未匹配"


def cmp_stream(name, pkts, sp_mod=2):
    seq = sorted(pkts.keys())
    divs = []
    occ = {}
    for key in seq:
        pkt, sid = key
        o = occ.get(sid, 0)
        occ[sid] = o + 1
        sp = o % sp_mod
        got = pkts[key]
        g = GOLD[(sid, sp)]["gh"]
        n = min(len(got), len(g))
        hit = None
        for i in range(n):
            if rev128(got[i]) != g[i]:
                divs.append((pkt, sid, sp, o, i, g[i], got[i]))
                hit = i
                break
        if hit is None and len(got) != len(g):
            divs.append((pkt, sid, sp, o, -9, len(g), len(got)))
    return divs, seq, occ


for name, pkts in (("ENC入块(GBK E)", gblk_pkts("E")),
                   ("DEC入块(GBK D)", gblk_pkts("D")),
                   ("capA回放(COUT)", cout_pkts)):
    divs, seq, _ = cmp_stream(name, pkts)
    print(f"\n==== {name} pkts={len(pkts)} ====")
    if seq:
        key0 = seq[0]
        sid = key0[1]
        g0 = GOLD[(sid, 0)]["gh"]
        got0 = pkts[key0]
        print(f"[TBL-3] {name} pkt={key0[0]} sid={sid} (golden sp0)")
        for i in range(3):
            gr = rev128(got0[i]) if i < len(got0) else None
            mark = "OK" if gr == g0[i] else "DIFF"
            print(f"  blk[{i}] exp={g0[i]:032x} got_norm={None if gr is None else format(gr,'032x')} {mark}")
    if divs:
        d = divs[0]
        if d[4] == -9:
            print(f"[DIV-FIRST] {name} pkt={d[0]} sid={d[1]} sp={d[2]} 块数不符 exp={d[5]} got={d[6]}")
        else:
            pkt, sid, sp, occ, i, e, r = d
            print(f"[DIV-FIRST] {name} pkt={pkt} sid={sid} sp={sp} (occ={occ}) idx={i}")
            print(f"   exp(golden CT) = {e:032x}")
            print(f"   got_norm       = {rev128(r):032x}")
            gotl = pkts[(pkt, sid)]
            for j in range(max(0, i - 1), min(i + 2, len(gotl))):
                tag = " <--DIV" if j == i else ""
                print(f"   [CLS] idx={j} -> {classify(gotl[j], sid, sp)}{tag}")
    else:
        print(f"[DIV-FIRST] {name} 无分歧（golden 全对）")

# ---- 三方同块并排：第一分歧处（取 ENC 侧第一分歧 idx，列三方）----
print("\n==== 三方并排（pkt=1 sid=0 前 3 块）====")
ek = (1, 0)
if ek in gblk_pkts("E") and ek in cout_pkts:
    ge, gc = gblk_pkts("E")[ek], cout_pkts[ek]
    g0 = GOLD[(0, 0)]["gh"]
    for i in range(3):
        e_n = rev128(ge[i])
        c_n = rev128(gc[i]) if i < len(gc) else None
        print(f" blk[{i}] ENC={e_n:032x}")
        print(f"        COUT={None if c_n is None else format(c_n,'032x')} "
              f"{'(=ENC)' if c_n == e_n else '(≠ENC)'}")
        print(f"        gold={g0[i]:032x}  ENC_cls={classify(ge[i],0,0)}")
print("==== analyze2 done ====")
