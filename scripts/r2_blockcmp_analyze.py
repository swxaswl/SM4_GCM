# -*- coding: utf-8 -*-
"""r2_blockcmp_analyze.py — R2 三方块流对拍：ENC 入块 vs DEC 入块 vs golden 逐块
golden：e4_golden_check（IV=33330000 修正版）AAD(1blk) || CT(4095blk) || LEN(1blk)
分类：ENC/DEC 入块 == PT 块 => XOR 前（明文）串喂；== CT 块（golden）=> 正确；
      == 另一 (sid,sp) 流 => 串喂；L 块与 (alen*8<<64)|(plen_p*8) 比。
"""
import os, re, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__)))
from e4_golden_check import key_expand, sm4_enc_block, gmul, plain_byte  # noqa: E402

ARCH = os.path.join(os.path.dirname(__file__), "..", "sim", "logs", "20261210_r2_blockcmp")
PROBE = os.path.join(ARCH, "r2_blockcmp_probe.log")
PLEN, ALEN = 65536, 16
LEN_BLK = ((ALEN * 8) << 64) | ((PLEN - ALEN) * 8)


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
    return {"gh": gh, "pt": pt_list, "ct": ct_list}


GBLK = re.compile(r"\[GBLK\] side=(\w) pkt=(\S+) sid=(-?\d+) idx=(-?\d+) kind=(\w+) blk=([0-9a-fA-F]+)")
COUT = re.compile(r"\[COUT\] pkt=(\d+) sid=(\d+) beat=(\d+) keep=([0-9a-fA-F]+) last=(\d) data=([0-9a-fA-F]+)")

gblk = {"E": [], "D": []}   # 每项 (pkt, sid, idx, kind, blk)
cout = []
for ln in open(PROBE, encoding="utf-8", errors="replace"):
    m = GBLK.search(ln)
    if m:
        gblk[m.group(1)].append((int(m.group(2)) if m.group(2).isdigit() else -1,
                                 int(m.group(3)), int(m.group(4)),
                                 m.group(5), int(m.group(6), 16)))
        continue
    m = COUT.search(ln)
    if m:
        cout.append((int(m.group(1)), int(m.group(2)), int(m.group(3)),
                     m.group(4), int(m.group(5)), int(m.group(6), 16)))

print(f"[PARSE] E-blk={len(gblk['E'])} D-blk={len(gblk['D'])} COUT-beats={len(cout)}")

# golden 缓存（sid 0..3, sp 0..1）
GOLD = {(s, p): golden_streams(s, p) for s in range(4) for p in range(2)}

# 按 pkt 分组（D|L 序列），per (side,sid) 按出现序 => sp
def packets(side):
    pkts = {}
    for (pkt, sid, idx, kind, blk) in gblk[side]:
        if kind in ("D", "L") and sid >= 0:
            pkts.setdefault((pkt, sid), []).append((idx, kind, blk))
    out = {}
    for (pkt, sid), blks in pkts.items():
        blks.sort()
        out[(pkt, sid)] = [b for _, _, b in blks]
    return out


def classify(got, ghsidsp):
    g = GOLD[ghsidsp]
    if got in g["pt"]:
        return f"PT(明文 XOR前) blk@{g['pt'].index(got)}"
    for s in range(4):
        for p in range(2):
            gg = GOLD[(s, p)]
            if got == gg["gh"][0]:
                return f"AAD块 串喂 from (sid={s},sp={p})"
            if got in gg["ct"]:
                return f"CT块 串喂 from (sid={s},sp={p}) blk@{gg['ct'].index(got)}"
    return "未匹配"


def cmp_side(side):
    pkts = packets(side)
    seq = sorted(pkts.keys())  # 按 pkt 序
    sp_cnt = {}
    divs = []
    for key in seq:
        pkt, sid = key
        sp = sp_cnt.get(sid, 0)
        sp_cnt[sid] = sp + 1
        got_list = pkts[key]
        g = GOLD[(sid, sp)]["gh"]
        n = min(len(got_list), len(g))
        for i in range(n):
            if got_list[i] != g[i]:
                divs.append((pkt, sid, sp, i, g[i], got_list[i]))
                break
        if len(got_list) != len(g):
            divs.append((pkt, sid, sp, -9, len(g), len(got_list)))  # 块数不符
    return divs, pkts, seq


for side in ("E", "D"):
    divs, pkts, seq = cmp_side(side)
    print(f"\n==== side={side} pkts={len(pkts)} ====")
    # 前 3 块表（第一个包）
    if seq:
        key0 = seq[0]
        sid = key0[1]
        g0 = GOLD[(sid, 0)]["gh"]
        print(f"[TBL-3] side={side} pkt={key0[0]} sid={sid} (golden=sp0)")
        for i in range(3):
            got = pkts[key0][i] if i < len(pkts[key0]) else None
            mark = "OK" if got == g0[i] else "DIFF"
            print(f"  blk[{i}] exp={g0[i]:032x} got={None if got is None else format(got,'032x')} {mark}")
    if divs:
        pkt, sid, sp, i, e, r = divs[0]
        if i == -9:
            print(f"[DIV-FIRST] side={side} pkt={pkt} sid={sid} sp={sp} 块数不符 exp={e} got={r}")
        else:
            cls = classify(r, (sid, sp))
            print(f"[DIV-FIRST] side={side} pkt={pkt} sid={sid} sp={sp} idx={i} "
                  f"exp={e:032x} got={r:032x} => {cls}")
            # 分歧后连续 3 块的分类
            pk = pkts[(pkt, sid)]
            for j in range(i, min(i + 3, len(pk))):
                print(f"   [CLS] idx={j} got={pk[j]:032x} -> {classify(pk[j], (sid, sp))}")
    else:
        print(f"[DIV-FIRST] side={side} 无分歧（golden 全对）")

# COUT 侧：2 beat 64b -> 128b 块，与 golden CT 流比（capA=ENC 输出=CT）
print("\n==== COUT (capA 回放路) ====")
if cout:
    sid0 = cout[0][1]
    blocks = []
    cur = None
    for (pkt, sid, beat, keep, last, data) in cout[:8]:
        print(f"  [COUT] pkt={pkt} sid={sid} beat={beat} keep={keep} last={last} data={data:016x}")
    # 组块（beat0 高 64b？按 beat 序拼接：blk = data0<<64 | data1）
    b0 = (cout[0][5] << 64) | cout[1][5] if len(cout) > 1 else None
    b1 = (cout[2][5] << 64) | cout[3][5] if len(cout) > 3 else None
    aad = GOLD[(sid0, 0)]["gh"][0]
    ct0 = GOLD[(sid0, 0)]["ct"][0]
    print(f"  [CMP] blk0 got={b0:032x} vs AAD={aad:032x} vs CT0={ct0:032x} -> "
          f"{'AAD' if b0 == aad else 'CT0' if b0 == ct0 else 'neither'}")
    if b1:
        ct1 = GOLD[(sid0, 0)]["ct"][1]
        print(f"  [CMP] blk1 got={b1:032x} vs CT1={ct1:032x} -> {'CT1' if b1 == ct1 else 'neither'}")
print("==== analyze done ====")
