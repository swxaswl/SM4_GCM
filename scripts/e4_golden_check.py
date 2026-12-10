# -*- coding: utf-8 -*-
"""e4_golden_check.py — E4 双错排除 golden（D-2026-12-10-16）

独立 Python 复算 SM4-GCM tag，对拍 ENC/DEC calc 逐包值（[TP-W]/[CCALC]）。
激励语义（tb_tp_measure.sv）：
  plain_byte(sid,sp,pos) = (sid*73 + sp*131 + pos*29 + (pos>>7)*17) & 0xFF
  PKT_LEN=65536（AAD 16B + 载荷 65520B，ghash_core:44 PKT_LEN=AAD+载荷）
  KEY(sid n) = W0||W1||W2||W3 = (01234567+n)||89ABCDEF||00112233||(44556677+n) 大端
  IV_INIT(n) = (11110000+n)||22220000||33333333（96b），每包 +1（gcm_ctr ②-6）
  J0(sp) = {IV_INIT(n)+sp, 32'h1}；CTR 从 {IV,32'h2} 起（gcm_ctr:75-76）
  GHASH 输入 = AAD 块(16B) || 密文块(4095) || 长度块{aad_bits=128,pl_bits=65520*8}
  tag = GHASH_final ^ SM4_K(J0)
用法：python e4_golden_check.py [pkt3calc pkt7calc ...]  默认对拍 sid=2 两包。
"""
import sys

MSB = 0xE1000000000000000000000000000000


def gmul(x, h):
    """NIST SP800-38D 串行法（MSB-first），独立于 RTL Mastrovito 实现"""
    z, v = 0, h
    for i in range(128):
        if (x >> (127 - i)) & 1:
            z ^= v
        v = (v >> 1) ^ MSB if (v & 1) else (v >> 1)
    return z


# ---------------- SM4（GB/T 32907，T 表合成） ----------------
SBOX = [
    0xD6, 0x90, 0xE9, 0xFE, 0xCC, 0xE1, 0x3D, 0xB7, 0x16, 0xB6, 0x14, 0xC2, 0x28, 0xFB, 0x2C, 0x05,
    0x2B, 0x67, 0x9A, 0x76, 0x2A, 0xBE, 0x04, 0xC3, 0xAA, 0x44, 0x13, 0x26, 0x49, 0x86, 0x06, 0x99,
    0x9C, 0x42, 0x50, 0xF4, 0x91, 0xEF, 0x98, 0x7A, 0x33, 0x54, 0x0B, 0x43, 0xED, 0xCF, 0xAC, 0x62,
    0xE4, 0xB3, 0x1C, 0xA9, 0xC9, 0x08, 0xE8, 0x95, 0x80, 0xDF, 0x94, 0xFA, 0x75, 0x8F, 0x3F, 0xA6,
    0x47, 0x07, 0xA7, 0xFC, 0xF3, 0x73, 0x17, 0xBA, 0x83, 0x59, 0x3C, 0x19, 0xE6, 0x85, 0x4F, 0xA8,
    0x68, 0x6B, 0x81, 0xB2, 0x71, 0x64, 0xDA, 0x8B, 0xF8, 0xEB, 0x0F, 0x4B, 0x70, 0x56, 0x9D, 0x35,
    0x1E, 0x24, 0x0E, 0x5E, 0x63, 0x58, 0xD1, 0xA2, 0x25, 0x22, 0x7C, 0x3B, 0x01, 0x21, 0x78, 0x87,
    0xD4, 0x00, 0x46, 0x57, 0x9F, 0xD3, 0x27, 0x52, 0x4C, 0x36, 0x02, 0xE7, 0xA0, 0xC4, 0xC8, 0x9E,
    0xEA, 0xBF, 0x8A, 0xD2, 0x40, 0xC7, 0x38, 0xB5, 0xA3, 0xF7, 0xF2, 0xCE, 0xF9, 0x61, 0x15, 0xA1,
    0xE0, 0xAE, 0x5D, 0xA4, 0x9B, 0x34, 0x1A, 0x55, 0xAD, 0x93, 0x32, 0x30, 0xF5, 0x8C, 0xB1, 0xE3,
    0x1D, 0xF6, 0xE2, 0x2E, 0x82, 0x66, 0xCA, 0x60, 0xC0, 0x29, 0x23, 0xAB, 0x0D, 0x53, 0x4E, 0x6F,
    0xD5, 0xDB, 0x37, 0x45, 0xDE, 0xFD, 0x8E, 0x2F, 0x03, 0xFF, 0x6A, 0x72, 0x6D, 0x6C, 0x5B, 0x51,
    0x8D, 0x1B, 0xAF, 0x92, 0xBB, 0xDD, 0xBC, 0x7F, 0x11, 0xD9, 0x5C, 0x41, 0x1F, 0x10, 0x5A, 0xD8,
    0x0A, 0xC1, 0x31, 0x88, 0xA5, 0xCD, 0x7B, 0xBD, 0x2D, 0x74, 0xD0, 0x12, 0xB8, 0xE5, 0xB4, 0xB0,
    0x89, 0x69, 0x97, 0x4A, 0x0C, 0x96, 0x77, 0x7E, 0x65, 0xB9, 0xF1, 0x09, 0xC5, 0x6E, 0xC6, 0x84,
    0x18, 0xF0, 0x7D, 0xEC, 0x3A, 0xDC, 0x4D, 0x20, 0x79, 0xEE, 0x5F, 0x3E, 0xD7, 0xCB, 0x39, 0x48,
]
FK = [0xA3B1BAC6, 0x56AA3350, 0x677D9197, 0xB27022DC]
CK = [((4 * i + j) * 7) & 0xFF for i in range(32) for j in range(4)]  # CK[i] 标准生成式


def _rotl(x, n):
    return ((x << n) | (x >> (32 - n))) & 0xFFFFFFFF


def _tau(a):
    b = 0
    for i in range(4):
        b |= SBOX[(a >> (24 - 8 * i)) & 0xFF] << (24 - 8 * i)
    return b


def _l(b, c):
    return b ^ _rotl(b, 2) ^ _rotl(b, 10) ^ _rotl(b, 18) ^ _rotl(b, 24) ^ c


def _lp(b):
    return b ^ _rotl(b, 13) ^ _rotl(b, 23)


def key_expand(key128):
    k = [int.from_bytes(key128[4 * i:4 * i + 4], "big") ^ FK[i] for i in range(4)]
    rk = []
    for i in range(32):
        ck = int.from_bytes(bytes(CK[4 * i:4 * i + 4]), "big")
        t = k[0] ^ _lp(_tau(k[1] ^ k[2] ^ k[3] ^ ck))
        k = [k[1], k[2], k[3], t]
        rk.append(t)
    return rk


def sm4_enc_block(rk, blk):
    x = [int.from_bytes(blk[4 * i:4 * i + 4], "big") for i in range(4)]
    for i in range(32):
        t = x[0] ^ _l(_tau(x[1] ^ x[2] ^ x[3] ^ rk[i]), 0)
        x = [x[1], x[2], x[3], t]
    return b"".join(x[3 - i].to_bytes(4, "big") for i in range(4))


# ---------------- GCM tag 复算 ----------------
def plain_byte(sid, sp, pos):
    return (sid * 73 + sp * 131 + pos * 29 + (pos >> 7) * 17) & 0xFF


def gcm_tag(sid, sp, plen=65536, alen=16):
    key = ((0x01234567 + sid).to_bytes(4, "big") + 0x89ABCDEF.to_bytes(4, "big")
           + 0x00112233.to_bytes(4, "big") + (0x44556677 + sid).to_bytes(4, "big"))
    iv0 = ((0x11110000 + sid).to_bytes(4, "big") + 0x22220000.to_bytes(4, "big")
           + 0x33330000.to_bytes(4, "big"))  # 〔D-2026-12-10-17 修正〕实录 IV W2=33330000
           # （原 0x33333333 为笔误，[AXI-WR] 118/158/198/1d8 <= 33330000）
    iv_ctr = (int.from_bytes(iv0, "big") + sp) & ((1 << 96) - 1)
    j0 = (iv_ctr << 32) | 1
    rk = key_expand(key)
    h = int.from_bytes(sm4_enc_block(rk, b"\x00" * 16), "big")
    e_j0 = int.from_bytes(sm4_enc_block(rk, j0.to_bytes(16, "big")), "big")

    # AAD 段（16B=1 块）| 密文段 | 长度块
    aad = bytes(plain_byte(sid, sp, p) for p in range(alen))
    y = gmul(int.from_bytes(aad, "big"), h)

    nctr = 2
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
    pkts = [(2, 0, "eda451d63f38f6700da31a3781f794ce"),
            (2, 1, "fc9bb30cefe8244c1ac37f4a7d3f9d92")]
    if len(sys.argv) > 1:
        pkts = [(2, i, v.lstrip("0") and v) for i, v in enumerate(sys.argv[1:])]
    for sid, sp, dec_calc in pkts:
        g = gcm_tag(sid, sp)
        print(f"[GOLDEN] sid={sid} sp={sp} tag={g:032x} dec_calc={dec_calc} "
              f"MATCH={format(g, '032x') == dec_calc.lower()}")
