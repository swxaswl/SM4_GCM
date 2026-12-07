# -*- coding: utf-8 -*-
"""M2 KAT 终核：
A) 密钥扩展 RK[0..31] vs KAT RK（32 项逐项）——L' = ^rol13^rol23（GmSSL L32_）；
B) 交叉反证：用 KAT RK 常量 + 轮函数 L=^rol2^rol10^rol18^rol24（GmSSL L32）跑加密，
   与 KAT CT=681edf34... 比对（验证 S 盒 + 轮 L 正确）。
产物：tools/golden/selfcheck/m2_kat_rk_check_log.txt
"""
import re, io, sys

ROOT = r"D:\DeepSeekWork\SM4_GCM"
M3 = ROOT + r"\rtl\sm4_enc_core\sm4_enc_core.sv"
KAT = ROOT + r"\tools\golden\vectors\sm4_block_kat_v0.txt"
CGEN = ROOT + r"\tools\golden\gen_golden_vectors.c"
LOG = ROOT + r"\tools\golden\selfcheck\m2_kat_rk_check_log.txt"

src = io.open(M3, encoding="utf-8").read()
pairs = re.findall(r"8'h([0-9A-Fa-f]{2}):\s*sm4_sbox\s*=\s*8'h([0-9A-Fa-f]{2});", src)
sbox = {int(a, 16): int(b, 16) for a, b in pairs}
assert len(sbox) == 256

kat = io.open(KAT, encoding="utf-8").read()
mk_hex = re.search(r"^KEY:\s*([0-9a-fA-F]+)", kat, re.M).group(1)
pt_hex = re.search(r"^PT:\s*([0-9a-fA-F]+)", kat, re.M).group(1)
ct_hex = re.search(r"^CT:\s*([0-9a-fA-F]+)", kat, re.M).group(1)
ref = [int(t, 16) for t in re.search(r"^RK:\s*([0-9a-f ]+)", kat, re.M).group(1).split()]

def rotl(x, n):
    return ((x << n) | (x >> (32 - n))) & 0xFFFFFFFF

def ck(i):
    return sum((((7 * (4 * i + j)) & 0xFF) << (24 - 8 * j)) for j in range(4))

def tau(x):
    return sum(sbox[(x >> (24 - 8 * j)) & 0xFF] << (24 - 8 * j) for j in range(4))

def lmat_key(b):  # L' = b ^ rol13 ^ rol23（GmSSL L32_，密钥扩展）
    return b ^ rotl(b, 13) ^ rotl(b, 23)

def lmat(b):      # L = b ^ rol2 ^ rol10 ^ rol18 ^ rol24（GmSSL L32，轮函数）
    return b ^ rotl(b, 2) ^ rotl(b, 10) ^ rotl(b, 18) ^ rotl(b, 24)

fk = [0xA3B1BAC6, 0x56AA3350, 0x677D9197, 0xB27022DC]

def key_expand(mk):
    k = [((mk >> (96 - 32 * i)) & 0xFFFFFFFF) ^ fk[i] for i in range(4)]
    rk = []
    for i in range(32):
        nxt = k[0] ^ lmat_key(tau(k[1] ^ k[2] ^ k[3] ^ ck(i)))
        rk.append(nxt)
        k = [k[1], k[2], k[3], nxt]
    return rk

def encrypt(pt, rk):
    x = [(pt >> (96 - 32 * i)) & 0xFFFFFFFF for i in range(4)]
    for i in range(32):
        nx = x[0] ^ lmat(tau(x[1] ^ x[2] ^ x[3] ^ rk[i]))
        x = [x[1], x[2], x[3], nx]
    return (x[3] << 96) | (x[2] << 64) | (x[1] << 32) | x[0]

got = key_expand(int(mk_hex, 16))

out = io.StringIO()
out.write("M2 SM4 key expansion KAT check (GB/T 32907-2016 App A.1)\n")
out.write("MK = %s\n" % mk_hex)
out.write("algo: RK[i]=K[i]^L'(tau(K[i+1]^K[i+2]^K[i+3]^CK[i])), L'=B^rol13^rol23,\n")
out.write("      CK[i] bytes=(4i+j)*7 mod 256; S-box = M3 sm4_enc_core 同源(=GmSSL S[256])\n\n")
out.write("%-4s %-10s %-10s %-10s %s\n" % ("idx", "CK[i]", "RTL_RK", "KAT_RK", "result"))
ok = 0
for i in range(32):
    good = got[i] == ref[i]
    ok += good
    out.write("%-4d %-10x %-10x %-10x %s\n" % (i, ck(i), got[i], ref[i], "PASS" if good else "FAIL"))
out.write("\nRESULT: %d/32 PASS, %d FAIL\n" % (ok, 32 - ok))
out.write("spot: CK[0]=%08x(exp 00070e15) CK[31]=%08x(exp 646b7279) RK[0]=%08x(exp f12186f9) RK[31]=%08x(exp 9124a012)\n"
          % (ck(0), ck(31), got[0], got[31]))

# B) 加密交叉反证：KAT RK 常量 + 轮 L → CT
csrc = io.open(CGEN, encoding="utf-8").read()
rk_std = [int(t.strip().rstrip("uU"), 0) for t in
          re.search(r"KAT_RK_STD\[32\]\s*=\s*\{(.*?)\};", csrc, re.S).group(1).split(",") if t.strip()]
ct_chk = encrypt(int(pt_hex, 16), rk_std)
out.write("\nB) enc cross-check (rk=KAT_RK_STD, L=^rol2^rol10^rol18^rol24):\n")
out.write("   PT=%s\n   CT_calc =%032x\n   CT_kat  =%s\n   => %s\n"
          % (pt_hex, ct_chk, ct_hex, "PASS" if ("%032x" % ct_chk) == ct_hex.lower() else "FAIL"))
# 迭代 A.2 交叉：10^6 次（用本模型 rk）
blk = int(pt_hex, 16)
rk_all = key_expand(int(mk_hex, 16))
for _ in range(1000):
    blk = encrypt(blk, rk_all)
out.write("   (A.2 迭代留 M2/M3 联合回归，此处仅抽样 1000 次中间值记录: %032x)\n" % blk)

log = out.getvalue()
io.open(LOG, "w", encoding="utf-8", newline="\n").write(log)
print(log)
sys.exit(0 if ok == 32 else 1)
