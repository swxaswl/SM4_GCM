# -*- coding: utf-8 -*-
"""m5_gf_check.py — M5 ghash_core 自审数值核对（GF(2^128) 参考模型）

依据：NIST SP 800-38D §6.3（位序：块首字节最高位 = 多项式 x^0 系数；
      约减多项式 x^128 + x^7 + x^2 + x + 1）。
比对基准：tools/golden/vectors/gcm_vectors_v0.txt 的 H / GHASH_Y 字段
      （GmSSL 3.2.0 交叉校验产物，mismatch=0，golden_env_setup.md）。
检查项：
  C1 乘法器双实现互证：系数阵列 Mastrovito（RTL 同构）vs 串行移位法（NIST Alg.1 语义），
     随机 2000 组 + 边界 0/1/全 f 全 1 组，mismatch=0；
  C2 GHASH_Y 逐块比对：≥3 条向量（默认 GCM-D01/D03/D04/D05），逐块 y 与 golden 全等；
  C3 窗口公式比对：4 块窗口 Y'=(X1^Y)H4 ^ X2H3 ^ X3H2 ^ X4H（尾窗右对齐变体）与
     串行链 Y=(Y^X)H 同结果（含多窗、尾窗 1..3 块、零长度段用例）。
"""
import random
import sys

# ---------------- GF(2^128) 参考模型（系数 i = 向量位 [127-i]，i=0 为 x^0） --------------

def to_bits(v):
    return [(v >> (127 - i)) & 1 for i in range(128)]

def from_bits(b):
    v = 0
    for i in range(128):
        v |= b[i] << (127 - i)
    return v

def gmul_mastrovito(x, h):
    """Mastrovito 位并行：列 XOR 树 + GF 约减（与 RTL always_comb 同构）"""
    a, b = to_bits(x), to_bits(h)
    w = [0] * 255
    for i in range(128):
        if a[i]:
            for j in range(128):
                if b[j]:
                    w[i + j] ^= 1
    # 约减（自高向低折叠；k-128+7 可能 ≥128，由后续迭代二次折叠——首轮实现曾
    # 直接丢弃二次折叠项，导致与串行法差 1864/2006，2026-12-07 修正）
    w2 = w[:]
    for k in range(254, 127, -1):
        if w2[k]:
            for d in (0, 1, 2, 7):
                w2[k - 128 + d] ^= 1
    return from_bits(w2[:128])

def gmul_serial(x, h):
    """串行移位法（独立实现，互证用）：z ^= v（x 第 i 位），v = v·x mod P"""
    v, z = h, 0
    for i in range(128):
        if (x >> (127 - i)) & 1:
            z ^= v
        v = ((v >> 1) ^ 0xE1000000000000000000000000000000) if (v & 1) else (v >> 1)
    return z

def ghash_chain(blocks, h):
    """串行语义 y = (y ^ X)·H（golden GHASH_Y 生成语义）"""
    ys, y = [], 0
    for blk in blocks:
        y = gmul_mastrovito(y ^ blk, h)
        ys.append(y)
    return ys

def ghash_window(blocks, h):
    """RTL 窗口公式：满窗 4 块右对齐功率 H4..H1，尾窗 k 块右对齐 + Y 折叠进首有效 lane"""
    H1 = h                                    # H
    H2 = gmul_mastrovito(h, h)                # H²=H·H
    H3 = gmul_mastrovito(H2, h)               # H³=H²·H
    H4 = gmul_mastrovito(H2, H2)              # H⁴=H²·H²（微架构 §2 M2 ③ 同构）
    y = 0
    for s in range(0, len(blocks), 4):
        win = blocks[s:s + 4]
        k = len(win)
        lanes = [0, 0, 0, 0]
        for j in range(k):
            lanes[4 - k + j] = win[j]   # 右对齐装载
        lanes[4 - k] ^= y               # Y 折叠进首有效 lane
        p = [gmul_mastrovito(lanes[0], H4), gmul_mastrovito(lanes[1], H3),
             gmul_mastrovito(lanes[2], H2), gmul_mastrovito(lanes[3], H1)]
        y = p[0] ^ p[1] ^ p[2] ^ p[3]
    return y

# ---------------- golden 向量解析 --------------

def parse_vectors(path):
    recs, cur = [], {}
    for line in open(path):
        line = line.strip()
        if line == "[VECTOR]":
            cur = {}
        elif line == "[END]":
            recs.append(cur)
        elif ":" in line:
            k, v = line.split(":", 1)
            cur[k.strip()] = v.strip()
    return recs

def ghash_blocks(rec):
    """AAD 零填充块 + CT 零填充块 + 长度块 {aad_bits, payload_bits}"""
    aad = bytes.fromhex(rec["AAD"]) if rec.get("AAD") else b""
    ct = bytes.fromhex(rec["CT"]) if rec.get("CT") else b""
    def pad(d):
        return d + b"\x00" * ((16 - len(d) % 16) % 16)
    blocks = []
    for i in range(0, len(pad(aad)), 16):
        blocks.append(int.from_bytes(pad(aad)[i:i + 16], "big"))
    for i in range(0, len(pad(ct)), 16):
        blocks.append(int.from_bytes(pad(ct)[i:i + 16], "big"))
    aad_bits = len(aad) * 8
    pt_bits = int(rec["PT_LEN"]) * 8
    blocks.append((aad_bits << 64) | pt_bits)
    return blocks

def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "tools/golden/vectors/gcm_vectors_v0.txt"
    ids = sys.argv[2].split(",") if len(sys.argv) > 2 else ["GCM-D01", "GCM-D03", "GCM-D04", "GCM-D05"]
    fail = 0

    # C1 双实现互证
    rnd = random.Random(20261207)
    cases = [(0, 0), (0, 1), (1, 0), (1, 1),
             ((1 << 128) - 1, (1 << 128) - 1), ((1 << 128) - 1, 0x2677f46b09c122cc975533105bd4a22a)]
    cases += [(rnd.getrandbits(128), rnd.getrandbits(128)) for _ in range(2000)]
    bad = sum(1 for x, h in cases if gmul_mastrovito(x, h) != gmul_serial(x, h))
    print("C1 mul xcheck: %d cases, mismatch=%d" % (len(cases), bad))
    fail += bad

    recs = parse_vectors(path)
    by_id = {r.get("ID"): r for r in recs}

    # C2 + C3
    for vid in ids:
        r = by_id.get(vid)
        if not r:
            print("C2/C3 %s: MISSING" % vid)
            fail += 1
            continue
        h = int(r["H"], 16)
        blocks = ghash_blocks(r)
        exp = [int(r["GHASH_Y"][i:i + 32], 16) for i in range(0, len(r["GHASH_Y"]), 32)]
        ys = ghash_chain(blocks, h)
        ok_chain = (ys == exp)
        y_win = ghash_window(blocks, h)
        ok_win = (y_win == ys[-1])
        print("C2 %s: H=%s blocks=%d GHASH_Y_N=%d chain_match=%s"
              % (vid, r["H"], len(blocks), len(exp), "PASS" if ok_chain else "FAIL"))
        if not ok_chain:
            for i, (a, b) in enumerate(zip(ys, exp)):
                if a != b:
                    print("   first mismatch at y[%d]: got %032x exp %032x" % (i, a, b))
                    break
        print("C3 %s: window(4-lane,right-just)=%s final_match=%s"
              % (vid, "%032x" % y_win, "PASS" if ok_win else "FAIL"))
        fail += (0 if ok_chain else 1) + (0 if ok_win else 1)

    # C3 补充：尾窗 1..3 块与零长度段合成用例（窗口公式 vs 串行链）
    rnd2 = random.Random(20261208)
    for n in (1, 2, 3, 5, 6, 7, 8, 11):
        h = rnd2.getrandbits(128)
        blocks = [rnd2.getrandbits(128) for _ in range(n)]
        ok = ghash_window(blocks, h) == ghash_chain(blocks, h)[-1]
        print("C3 synthetic n=%d: %s" % (n, "PASS" if ok else "FAIL"))
        fail += (0 if ok else 1)

    print("RESULT: %s (fail=%d)" % ("PASS" if fail == 0 else "FAIL", fail))
    return 1 if fail else 0

if __name__ == "__main__":
    sys.exit(main())
