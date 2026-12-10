# -*- coding: utf-8 -*-
"""e4_golden_variants.py — 激励映射变体扫描（D-2026-12-10-16）
golden 管线已过 GmSSL GCM-D01 验证；此处扫映射假设空间，看能否命中
ENC 链值（714d810b…/8539d6fe…）或 DEC 链值（eda451d6…/fc9bb30c…）。
"""
import sys
sys.path.insert(0, r'D:\DeepSeekWork\SM4_GCM\scripts')
from e4_golden_check import key_expand, sm4_enc_block, gmul

TARGETS = {"ENC_pkt3": "714d810b020a2fabfe9442f1ec1da4d4",
           "ENC_pkt7": "8539d6fea8fb2d193384ed81da98ee88",
           "DEC_pkt3": "eda451d63f38f6700da31a3781f794ce",
           "DEC_pkt7": "fc9bb30cefe8244c1ac37f4a7d3f9d92"}


def plain_byte(sid, sp, pos):
    return (sid * 73 + sp * 131 + pos * 29 + (pos >> 7) * 17) & 0xFF


def words(n, w, be=True, rev=False):
    bs = b"".join(((x >> 24) & 0xFF).to_bytes(1, 'big') if be else
                  bytes(((x >> (8 * i)) & 0xFF) for i in range(4))
                  for x in w)
    return bs[::-1] if rev else bs


def gcm_tag(sid, sp, key, iv0, ctr0=2, spoff=0, aad_zero=False):
    iv_ctr = (int.from_bytes(iv0, 'big') + sp + spoff) & ((1 << 96) - 1)
    rk = key_expand(key)
    h = int.from_bytes(sm4_enc_block(rk, b'\x00' * 16), 'big')
    j0 = (iv_ctr << 32) | 1
    e_j0 = int.from_bytes(sm4_enc_block(rk, j0.to_bytes(16, 'big')), 'big')
    aad = b'\x00' * 16 if aad_zero else bytes(plain_byte(sid, sp, p) for p in range(16))
    y = gmul(int.from_bytes(aad, 'big'), h)
    nctr = ctr0
    for off in range(0, 65520, 16):
        ctr = (iv_ctr << 32) | (nctr & 0xFFFFFFFF)
        ks = sm4_enc_block(rk, ctr.to_bytes(16, 'big'))
        pt = bytes(plain_byte(sid, sp, 16 + off + i) for i in range(16))
        ct = bytes(a ^ b for a, b in zip(pt, ks))
        y = gmul(y ^ int.from_bytes(ct, 'big'), h)
        nctr += 1
    y = gmul(y ^ ((128 << 64) | (65520 * 8)), h)
    return y ^ e_j0


sid, sp = 2, 0
w = [0x01234567 + sid, 0x89ABCDEF, 0x00112233, 0x44556677 + sid]
iw = [0x11110000 + sid, 0x22220000, 0x33330000]  # 〔D-2026-12-10-17 修正〕实录 IV W2（原 33333333 笔误）

for kname, key in [("Wbe", words(0, w, True)), ("Wle", words(0, w, False)),
                   ("Wrev", words(0, w, True, True))]:
    for iname, iv0 in [("Ibe", words(0, iw, True)), ("Ile", words(0, iw, False))]:
        for spoff in (0, 1):
            for ctr0 in (2, 1):
                for az in (False, True):
                    g = gcm_tag(sid, sp, key, iv0, ctr0, spoff, az)
                    hs = format(g, '032x')
                    hit = [k for k, v in TARGETS.items() if v == hs]
                    if hit:
                        print(f"[HIT] {kname}/{iname}/spoff={spoff}/ctr0={ctr0}/aadz={az} -> {hs} == {hit}")
print("scan done")
