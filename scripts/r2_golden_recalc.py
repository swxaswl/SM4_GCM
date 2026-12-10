# -*- coding: utf-8 -*-
"""r2_golden_recalc.py — R2 golden 基参数复核（D-2026-12-10-17）

修正 e4_golden_check.py 的 IV 字段笔误：IV_INIT_W2 实录（[AXI-WR] 118/158/198/1d8 <= 33330000）
= 0x33330000，脚本旧值 0x33333333（e4_golden_check.py:100）。KEY 实录与脚本一致。
SM4/GHASH 管线沿用 e4_golden_check（过 GmSSL GCM-D01 TAG/H 全等验证）。
对拍 E4 三分 ENC calc（[TP-W]）/ DEC calc（[CCALC]）全 8 包。
"""
import sys
sys.path.insert(0, __file__.rsplit("\\", 1)[0] if "\\" in __file__ else ".")
from e4_golden_check import key_expand, sm4_enc_block, gmul, plain_byte  # noqa: E402

ENC_CALC = {  # [TP-W]（sp 按 sid 到达序）
    (0, 0): "2ab6055d55cbd703d03245d536164819",
    (3, 0): "7170442862497af606c527ad28eef60f",
    (2, 0): "714d810b020a2fabfe9442f1ec1da4d4",
    (1, 0): "2b680e9e253dc46398308f65098507be",
    (0, 1): "d08e6e36206dff735b802f8b0a8dfbf5",
    (3, 1): "ec2f190be7c1c253329870a071458f7a",
    (2, 1): "8539d6fea8fb2d193384ed81da98ee88",
    (1, 1): "d9118cbc4e007828996371dcfc9d2eb7",
}
DEC_CALC = {  # [CCALC] k=1..8（回放序 = ENC 出包序）
    (0, 0): "1b67bfab5819c73f1b9921b63d1b9ff9",
    (3, 0): "a6706aa66e5c26fa676b27e81d3083e9",
    (2, 0): "eda451d63f38f6700da31a3781f794ce",
    (1, 0): "12dadfc87bac84d885b28c9abd9ba892",
    (0, 1): "8909e696428d2a92a64f7729b708d2f1",
    (3, 1): "c7bff75c8fc2140b86e4246f24e1507a",
    (2, 1): "fc9bb30cefe8244c1ac37f4a7d3f9d92",
    (1, 1): "fd6ed7f625cddfc1bd8fe75a9c207b3b",
}

IV_W2_REC = 0x33330000  # [AXI-WR] 实录（TB tb_tp_measure.sv:230 写值）
IV_W2_OLD = 0x33333333  # e4_golden_check.py:100 笔误值


def gcm_tag(sid, sp, iv_w2, plen=65536, alen=16, ctr_start=2, j0_plus_sp=True):
    key = ((0x01234567 + sid).to_bytes(4, "big") + 0x89ABCDEF.to_bytes(4, "big")
           + 0x00112233.to_bytes(4, "big") + (0x44556677 + sid).to_bytes(4, "big"))
    iv0 = ((0x11110000 + sid).to_bytes(4, "big") + 0x22220000.to_bytes(4, "big")
           + iv_w2.to_bytes(4, "big"))
    iv_ctr = (int.from_bytes(iv0, "big") + (sp if j0_plus_sp else 0)) & ((1 << 96) - 1)
    j0 = (iv_ctr << 32) | 1
    rk = key_expand(key)
    h = int.from_bytes(sm4_enc_block(rk, b"\x00" * 16), "big")
    e_j0 = int.from_bytes(sm4_enc_block(rk, j0.to_bytes(16, "big")), "big")
    aad = bytes(plain_byte(sid, sp, p) for p in range(alen))
    y = gmul(int.from_bytes(aad, "big"), h)
    nctr = ctr_start
    plen_p = plen - alen
    for off in range(0, plen_p, 16):
        ctr = (iv_ctr << 32) | (nctr & 0xFFFFFFFF)
        ks = sm4_enc_block(rk, ctr.to_bytes(16, "big"))
        pt = bytes(plain_byte(sid, sp, alen + off + i) for i in range(16))
        ct = bytes(a ^ b for a, b in zip(pt, ks))
        y = gmul(y ^ int.from_bytes(ct, "big"), h)
        nctr += 1
    len_blk = (alen * 8 << 64) | (plen_p * 8)
    y = gmul(y ^ len_blk, h)
    return y ^ e_j0


if __name__ == "__main__":
    for iv_w2, tag_name in ((IV_W2_REC, "IV=33330000(实录)"), (IV_W2_OLD, "IV=33333333(旧笔误)")):
        print(f"==== {tag_name} ====")
        for sid in range(4):
            for sp in range(2):
                g = f"{gcm_tag(sid, sp, iv_w2):032x}"
                enc, dec = ENC_CALC[(sid, sp)], DEC_CALC[(sid, sp)]
                hit = "ENC" if g == enc else ("DEC" if g == dec else "-")
                print(f"sid={sid} sp={sp} golden={g} enc={enc} dec={dec} HIT={hit}")