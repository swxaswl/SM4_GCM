# -*- coding: utf-8 -*-
"""r2_golden_variants2.py — 变体扫描（实录 IV=33330000 修正版，D-2026-12-10-17）

e4_golden_variants.py:49 iw[2] 笔误 33333333 -> 33330000（[AXI-WR] 118 <= 33330000 实录）。
48 组合零命中结论作废——整组变体均跑在错 IV 上。本脚本用实录 IV 重扫：
KEY 字序 3 × IV 字序 2 × CTR 起点 2 × sp 偏移 2 × AAD 2，另加块内字节序 2。
"""
import sys
sys.path.insert(0, r"D:\DeepSeekWork\SM4_GCM\scripts")
from e4_golden_check import key_expand, sm4_enc_block, gmul  # noqa: E402

TARGETS = {"ENC_p3": "714d810b020a2fabfe9442f1ec1da4d4",
           "ENC_p7": "8539d6fea8fb2d193384ed81da98ee88",
           "DEC_p3": "eda451d63f38f6700da31a3781f794ce",
           "DEC_p7": "fc9bb30cefe8244c1ac37f4a7d3f9d92"}


def plain_byte(sid, sp, pos):
    return (sid * 73 + sp * 131 + pos * 29 + (pos >> 7) * 17) & 0xFF


def words(w, be=True, rev=False):
    bs = b"".join(((x >> 24) & 0xFF).to_bytes(1, "big") if be else
                  bytes(((x >> (8 * i)) & 0xFF) for i in range(4)) for x in w)
    return bs[::-1] if rev else bs


def gcm_tag(sid, sp, key, iv0, ctr0=2, spoff=0, aad_zero=False, blk_rev=False):
    def load(b):
        return int.from_bytes(b[::-1] if blk_rev else b, "big")
    iv_ctr = (int.from_bytes(iv0, "big") + sp + spoff) & ((1 << 96) - 1)
    rk = key_expand(key)
    h = int.from_bytes(sm4_enc_block(rk, b"\x00" * 16), "big")
    j0 = (iv_ctr << 32) | 1
    e_j0 = int.from_bytes(sm4_enc_block(rk, j0.to_bytes(16, "big")), "big")
    aad = b"\x00" * 16 if aad_zero else bytes(plain_byte(sid, sp, p) for p in range(16))
    y = gmul(load(aad), h)
    nctr = ctr0
    for off in range(0, 65520, 16):
        ctr = (iv_ctr << 32) | (nctr & 0xFFFFFFFF)
        ks = sm4_enc_block(rk, ctr.to_bytes(16, "big"))
        pt = bytes(plain_byte(sid, sp, 16 + off + i) for i in range(16))
        ct = bytes(a ^ b for a, b in zip(pt, ks))
        y = gmul(y ^ load(ct), h)
        nctr += 1
    lenb = ((128 << 64) | (65520 * 8)).to_bytes(16, "big")
    y = gmul(y ^ load(lenb), h)
    return y ^ e_j0


sid = 2
w = [0x01234567 + sid, 0x89ABCDEF, 0x00112233, 0x44556677 + sid]
iw = [0x11110000 + sid, 0x22220000, 0x33330000]   # 实录 IV

hits = 0
for kname, key in [("Wbe", words(w, True)), ("Wle", words(w, False)), ("Wrev", words(w, True, True))]:
    for iname, iv0 in [("Ibe", words(iw, True)), ("Ile", words(iw, False))]:
        for spoff in (0, 1):
            for ctr0 in (2, 1):
                for az in (False, True):
                    for brv in (False, True):
                        for sp in (0, 1):
                            g = format(gcm_tag(sid, sp, key, iv0, ctr0, spoff, az, brv), "032x")
                            hit = [k for k, v in TARGETS.items() if v == g]
                            if hit:
                                hits += 1
                                print(f"[HIT] {kname}/{iname}/spoff={spoff}/ctr0={ctr0}"
                                      f"/aadz={az}/blkrv={brv}/sp={sp} -> {g} == {hit}")
print(f"scan done, hits={hits}")