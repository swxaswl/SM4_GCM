/*
 * gen_golden_vectors.c — SM4-GCM golden 离线向量生成器（方案 B，自研代码）
 *
 * 职责：以 GmSSL（golden 模型）为基准，生成 TB 比对用期望文件，
 *       每条向量含 6 类中间值（轮密钥 / CTR 密钥流 / GHASH y / Tag / 明文 / H 子密钥）。
 *
 * golden 库：GmSSL v3.2.0（Apache-2.0），commit 7c9f02904ef33e59c87b4f16621cc8fd434e7579
 * GCM 语义：NIST SP 800-38D（bit-order / J0 / CTR），IV=96bit，Tag=128bit（冻结需求基线）
 *
 * 用法：
 *   gen_golden_vectors gen  <输出目录>   —— 生成 gcm_vectors_v0.txt + sm4_block_kat_v0.txt
 *   gen_golden_vectors check <期望文件>  —— 生成→重读→比对自洽校验，输出不一致数
 *
 * 自洽校验设计（三层）：
 *   1) 生成时：逐块自研 GHASH/CTR 拼装的 CT/Tag/y_final 与 GmSSL 一次性
 *      sm4_gcm_encrypt()/ghash() 输出交叉比对，不一致即报错退出；
 *   2) 生成时：sm4_gcm_decrypt() 回读明文与输入比对；
 *   3) check 模式：从落盘期望文件重读 KEY/IV/AAD/PT，重算全部字段并逐项比对。
 *
 * 确定性：随机向量用 xorshift64*（种子固定 RNG_SEED），输出无时间戳，
 *         同输入两次生成字节级一致（diff=0）。
 *
 * 版权：自研代码，供 SM4-GCM 算法核项目使用。
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

#include <gmssl/sm4.h>
#include <gmssl/gf128.h>
#include <gmssl/ghash.h>

/* ---------------- 版本与常量 ---------------- */
#define GEN_VERSION      "v0.1"
#define FORMAT_VERSION   1
#define GMSSL_VERSION_STR "3.2.0"
#define GMSSL_COMMIT_STR  "7c9f02904ef33e59c87b4f16621cc8fd434e7579"
#define RNG_SEED         20261204ULL

#define IV_LEN       12          /* 冻结需求：IV 仅 96bit */
#define TAG_LEN      16          /* 冻结需求：Tag 仅 128bit */
#define KEY_LEN      16
#define BLOCK_LEN    16

#define MAX_AAD      256
#define MAX_PT       256
#define MAX_KS       16          /* 密钥流块数上限 */
#define MAX_Y        32          /* GHASH y 个数上限（aad块+ct块+长度块） */

#define NUM_DIRECTED 12         /* 定向向量数 */
#define NUM_RANDOM   64         /* 随机向量数（估算/自定，见 golden_env_setup.md §5） */

/* ---------------- 工具 ---------------- */
static void put_be64(uint8_t p[8], uint64_t x)
{
	int i;
	for (i = 7; i >= 0; i--) { p[i] = (uint8_t)x; x >>= 8; }
}

static void hex_lower(const uint8_t *in, size_t n, char *out)
{
	static const char *d = "0123456789abcdef";
	size_t i;
	for (i = 0; i < n; i++) {
		out[2 * i]     = d[in[i] >> 4];
		out[2 * i + 1] = d[in[i] & 0xf];
	}
	out[2 * n] = '\0';
}

static int hex_to_bin(const char *s, uint8_t *out, size_t max, size_t *outlen)
{
	size_t n = strlen(s), i;
	if (n % 2) return -1;
	if (n / 2 > max) return -1;
	for (i = 0; i < n; i += 2) {
		unsigned int v;
		if (sscanf(s + i, "%2x", &v) != 1) return -1;
		out[i / 2] = (uint8_t)v;
	}
	*outlen = n / 2;
	return 0;
}

/* ---------------- 确定性 PRNG（xorshift64*，固定种子） ---------------- */
static uint64_t rng_state;

static void rng_seed(uint64_t s) { rng_state = s ? s : 0x9E3779B97F4A7C15ULL; }

static uint64_t rng_next(void)
{
	uint64_t x = rng_state;
	x ^= x >> 12; x ^= x << 25; x ^= x >> 27;
	rng_state = x;
	return x * 0x2545F4914F6CDD1DULL;
}

static void rng_bytes(uint8_t *buf, size_t n)
{
	size_t i;
	for (i = 0; i < n; i++) buf[i] = (uint8_t)(rng_next() >> 33);
}

/* 自定数据模式（来源标注为「自定」，字节 i 处取 (i*7+off) 低 8 位） */
static void pattern_bytes(uint8_t *buf, size_t n, unsigned off)
{
	size_t i;
	for (i = 0; i < n; i++) buf[i] = (uint8_t)(i * 7 + off);
}

/* ---------------- 向量结构 ---------------- */
typedef struct {
	char     id[64];
	char     source[160];
	/* 输入 */
	uint8_t  key[KEY_LEN];
	uint8_t  iv[IV_LEN];
	uint8_t  aad[MAX_AAD]; size_t aadlen;
	uint8_t  pt[MAX_PT];   size_t ptlen;
	/* 6 类中间值 + 密文 */
	uint8_t  ct[MAX_PT];
	uint8_t  tag[TAG_LEN];
	uint8_t  h[BLOCK_LEN];
	uint32_t rk[32];
	uint8_t  ks[MAX_KS][BLOCK_LEN]; int nks;
	uint8_t  y[MAX_Y][BLOCK_LEN];   int ny;
} gcm_vec_t;

/* ---------------- 核心计算：自研逐块拼装（GmSSL 原语做运算单元） ----------------
 * 轮密钥 rk[0..31]：sm4_set_encrypt_key 导出
 * H 子密钥      ：H = SM4_K(0^128)
 * J0            ：IV(96b) || 0^31 || 1（SP 800-38D）
 * CTR 密钥流    ：E_K(inc32^i(J0))，i=1..nks，nks = max(4, ceil(PT_LEN/16))
 * GHASH y       ：逐块 y_i = (y_{i-1} xor X_i) * H（GF(2^128) 乘法用 GmSSL gf128_mul），
 *                 X_i 依次为 AAD 块（尾块补零）、CT 块（尾块补零）、长度块
 *                 [len(A)*8 || len(C)*8]，与 GmSSL ghash() 语义逐位一致
 * Tag           ：Tag = E_K(J0) xor y_final
 */
static int gcm_compute(gcm_vec_t *v)
{
	SM4_KEY sm4key;
	uint8_t zero[BLOCK_LEN], j0[BLOCK_LEN], ctr[BLOCK_LEN], blk[BLOCK_LEN];
	gf128_t H, X, A;
	int i;

	if (v->aadlen == 0 || v->aadlen > MAX_AAD) return -1;   /* 冻结需求：AAD 0 字节不支持 */
	if (v->ptlen == 0 || v->ptlen > MAX_PT)   return -2;   /* 冻结需求：明文 0 字节不覆盖 */

	sm4_set_encrypt_key(&sm4key, v->key);
	for (i = 0; i < 32; i++) v->rk[i] = sm4key.rk[i];

	memset(zero, 0, BLOCK_LEN);
	sm4_encrypt(&sm4key, zero, v->h);                       /* H 子密钥 */

	/* J0 = IV || 0^31 || 1 */
	memcpy(j0, v->iv, IV_LEN);
	j0[12] = j0[13] = j0[14] = 0; j0[15] = 1;

	/* CTR 密钥流：E_K(J0+1), E_K(J0+2), ...（32 位大端计数器，仅低 4 字节递增） */
	{
		int nb = (int)((v->ptlen + BLOCK_LEN - 1) / BLOCK_LEN);
		v->nks = nb > 4 ? nb : 4;                            /* 冻结需求：前 N>=4 块 */
		if (v->nks > MAX_KS) return -3;
		memcpy(ctr, j0, BLOCK_LEN);
		for (i = 0; i < v->nks; i++) {
			int b;
			for (b = 15; b >= 12; b--) { if (++ctr[b]) break; }
			sm4_encrypt(&sm4key, ctr, v->ks[i]);
		}
	}

	/* CT = PT xor 密钥流 */
	for (i = 0; i < (int)v->ptlen; i++)
		v->ct[i] = (uint8_t)(v->pt[i] ^ v->ks[i / BLOCK_LEN][i % BLOCK_LEN]);

	/* GHASH 逐块链（与 GmSSL ghash() 同构），记录每块后 y */
	gf128_from_bytes(H, v->h);
	gf128_set_zero(X);
	v->ny = 0;

	{
		size_t off;
		for (off = 0; off < v->aadlen; ) {
			size_t take = v->aadlen - off; if (take > BLOCK_LEN) take = BLOCK_LEN;
			memset(blk, 0, BLOCK_LEN);
			memcpy(blk, v->aad + off, take); off += take;
			gf128_from_bytes(A, blk);
			gf128_add(X, X, A);
			gf128_mul(X, X, H);
			gf128_to_bytes(X, v->y[v->ny++]);
		}
		for (off = 0; off < v->ptlen; ) {
			size_t take = v->ptlen - off; if (take > BLOCK_LEN) take = BLOCK_LEN;
			memset(blk, 0, BLOCK_LEN);
			memcpy(blk, v->ct + off, take); off += take;
			gf128_from_bytes(A, blk);
			gf128_add(X, X, A);
			gf128_mul(X, X, H);
			gf128_to_bytes(X, v->y[v->ny++]);
		}
		/* 长度块 [aadlen*8 || ctlen*8] */
		memset(blk, 0, BLOCK_LEN);
		put_be64(blk,     (uint64_t)v->aadlen * 8);
		put_be64(blk + 8, (uint64_t)v->ptlen * 8);
		gf128_from_bytes(A, blk);
		gf128_add(X, X, A);
		gf128_mul(X, X, H);
		gf128_to_bytes(X, v->y[v->ny++]);
	}
	if (v->ny > MAX_Y) return -4;

	/* Tag = E_K(J0) xor y_final */
	{
		uint8_t ej0[BLOCK_LEN];
		sm4_encrypt(&sm4key, j0, ej0);
		for (i = 0; i < BLOCK_LEN; i++)
			v->tag[i] = (uint8_t)(ej0[i] ^ v->y[v->ny - 1][i]);
	}
	return 0;
}

/* ---------------- 交叉校验：与 GmSSL 一次性接口比对 ---------------- */
static int gcm_crosscheck(const gcm_vec_t *v)
{
	SM4_KEY k;
	uint8_t ct2[MAX_PT], tag2[TAG_LEN], pt2[MAX_PT], gy[BLOCK_LEN];

	sm4_set_encrypt_key(&k, v->key);
	if (sm4_gcm_encrypt(&k, v->iv, IV_LEN, v->aad, v->aadlen,
			v->pt, v->ptlen, ct2, TAG_LEN, tag2) != 1) return -1;
	if (memcmp(ct2, v->ct, v->ptlen) != 0)  return -2;   /* CT 不一致 */
	if (memcmp(tag2, v->tag, TAG_LEN) != 0) return -3;   /* Tag 不一致 */
	if (sm4_gcm_decrypt(&k, v->iv, IV_LEN, v->aad, v->aadlen,
			ct2, v->ptlen, tag2, TAG_LEN, pt2) != 1) return -4;
	if (memcmp(pt2, v->pt, v->ptlen) != 0)  return -5;   /* 解密明文不一致 */
	ghash(v->h, v->aad, v->aadlen, v->ct, v->ptlen, gy);
	if (memcmp(gy, v->y[v->ny - 1], BLOCK_LEN) != 0) return -6; /* GHASH y_final 不一致 */
	return 0;
}

/* ---------------- 定向向量表（覆盖 TC-AAD-1/TC-LEN-1/TC-PKT-1/TC-IV-1/TC-KEY-2 等） ---------------- */
typedef struct {
	const char *id;
	const char *src;
	uint8_t key[KEY_LEN];
	uint8_t iv[IV_LEN];
	size_t aadlen;
	size_t ptlen;
	unsigned pat_off;
} dir_def_t;

static const uint8_t KEY_STD[KEY_LEN]  = {0x01,0x23,0x45,0x67,0x89,0xab,0xcd,0xef,
                                          0xfe,0xdc,0xba,0x98,0x76,0x54,0x32,0x10};
static const uint8_t KEY_P1[KEY_LEN]   = {0x00,0x01,0x02,0x03,0x04,0x05,0x06,0x07,
                                          0x08,0x09,0x0a,0x0b,0x0c,0x0d,0x0e,0x0f};
static const uint8_t KEY_P2[KEY_LEN]   = {0x10,0x11,0x12,0x13,0x14,0x15,0x16,0x17,
                                          0x18,0x19,0x1a,0x1b,0x1c,0x1d,0x1e,0x1f};
static const uint8_t KEY_Z[KEY_LEN]    = {0};
static const uint8_t KEY_F[KEY_LEN]    = {0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,
                                          0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff};
static const uint8_t IV_Z[IV_LEN]      = {0};
static const uint8_t IV_F[IV_LEN]      = {0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,
                                          0xff,0xff,0xff,0xff};
static const uint8_t IV_INC[IV_LEN]    = {0,1,2,3,4,5,6,7,8,9,10,11};
static const uint8_t IV_A5[IV_LEN]     = {0xa5,0x5a,0xa5,0x5a,0xa5,0x5a,0xa5,0x5a,
                                          0xa5,0x5a,0xa5,0x5a};

#define SRC_STD_KEY "GB/T 32907-2016 附录 A.1 密钥 + IV/AAD/PT 自定（GmSSL v3.2.0 计算期望值）"
#define SRC_SELF    "自定输入 + GmSSL v3.2.0 计算期望值（随机向量池，seed=20261204）"

static const dir_def_t DIRS[NUM_DIRECTED] = {
	/* id            source   key        iv       aadlen ptlen pat */
	{"GCM-D01", SRC_STD_KEY, {0}, {0},  1,   1, 11},   /* 最小包：AAD 1B(TC-AAD-1)/PT 1B(TC-LEN-1) */
	{"GCM-D02", SRC_STD_KEY, {0}, {0},  7,  16, 22},   /* AAD 7B 非对齐(TC-AAD-1)+PT 整块 */
	{"GCM-D03", SRC_STD_KEY, {0}, {0}, 13,  17, 33},   /* AAD 13B 非对齐(TC-AAD-1)+PT 尾块非对齐(TC-PKT-1) */
	{"GCM-D04", SRC_STD_KEY, {0}, {0}, 16,  64, 44},   /* AAD 对齐 + PT 4 块（密钥流 4 块全覆盖，TC-GLD-1） */
	{"GCM-D05", SRC_SELF,    {0}, {0}, 21,   1, 55},   /* AAD 跨 2 块非对齐 */
	{"GCM-D06", SRC_SELF,    {0}, {0}, 32,  33, 66},   /* AAD 2 块对齐 + PT 跨 3 块 */
	{"GCM-D07", SRC_SELF,    {0}, {0}, 16,  16, 77},   /* 全 0 密钥边界 */
	{"GCM-D08", SRC_SELF,    {0}, {0}, 17,  16, 88},   /* 全 1 密钥边界 */
	{"GCM-D09", SRC_STD_KEY, {0}, {0}, 64, 128, 99},   /* 多块 AAD(4 块)+PT(8 块) */
	{"GCM-D10", SRC_SELF,    {0}, {0},  3,   5,110},   /* 双非对齐小包 */
	{"GCM-D11", SRC_STD_KEY, {0}, {0}, 13,  64,121},   /* TC-AAD-1 + 4 块密钥流 */
	{"GCM-D12", SRC_SELF,    {0}, {0}, 48,  24,132},   /* AAD 3 块 + PT 1.5 块 */
};

/* 组装定向向量输入 */
static void fill_directed(gcm_vec_t *v, int idx)
{
	const dir_def_t *d = &DIRS[idx];
	memset(v, 0, sizeof(*v));
	snprintf(v->id, sizeof(v->id), "%s", d->id);
	snprintf(v->source, sizeof(v->source), "%s", d->src);
	/* 密钥/IV 按表中显式常量填充 */
	switch (idx) {
	case 0: case 1: case 2: case 3: case 8: case 10:
		memcpy(v->key, KEY_STD, KEY_LEN); break;
	case 4: case 9:
		memcpy(v->key, KEY_P1, KEY_LEN); break;
	case 5: case 11:
		memcpy(v->key, KEY_P2, KEY_LEN); break;
	case 6:
		memcpy(v->key, KEY_Z, KEY_LEN); break;
	case 7:
		memcpy(v->key, KEY_F, KEY_LEN); break;
	}
	switch (idx) {
	case 0: case 7: case 10:
		memcpy(v->iv, IV_Z, IV_LEN); break;
	case 1: case 6: case 11:
		memcpy(v->iv, IV_INC, IV_LEN); break;
	case 2: case 5:
		memcpy(v->iv, IV_F, IV_LEN); break;
	case 3: case 9:
		memcpy(v->iv, IV_A5, IV_LEN); break;
	case 4: case 8:
		memcpy(v->iv, IV_INC, IV_LEN); break;
	}
	v->aadlen = d->aadlen;
	v->ptlen  = d->ptlen;
	pattern_bytes(v->aad, v->aadlen, d->pat_off);
	pattern_bytes(v->pt,  v->ptlen,  d->pat_off + 3);
}

/* 随机向量（xorshift64*，固定种子，可复现） */
static void fill_random(gcm_vec_t *v, int idx)
{
	memset(v, 0, sizeof(*v));
	snprintf(v->id, sizeof(v->id), "GCM-R%03d", idx + 1);
	snprintf(v->source, sizeof(v->source), "%s", SRC_SELF);
	rng_bytes(v->key, KEY_LEN);
	rng_bytes(v->iv, IV_LEN);
	v->aadlen = 1 + (size_t)(rng_next() % 64);     /* [1,64]，AAD 0 字节不支持 */
	v->ptlen  = 1 + (size_t)(rng_next() % 128);    /* [1,128]，明文 0 字节不覆盖 */
	rng_bytes(v->aad, v->aadlen);
	rng_bytes(v->pt, v->ptlen);
}

/* ---------------- 期望文件写出 ---------------- */
static void write_vec(FILE *fp, const gcm_vec_t *v)
{
	char hex[2 * MAX_PT + 4];
	char rkhex[32 * 8 + 4];
	char kshex[MAX_KS * 2 * BLOCK_LEN + 4];
	char yhex[MAX_Y * 2 * BLOCK_LEN + 4];
	int i;

	fprintf(fp, "[VECTOR]\n");
	fprintf(fp, "TYPE: SM4-GCM\n");
	fprintf(fp, "ID: %s\n", v->id);
	fprintf(fp, "SOURCE: %s\n", v->source);
	fprintf(fp, "STREAM: 1\n");
	hex_lower(v->key, KEY_LEN, hex);
	fprintf(fp, "KEY: %s\n", hex);
	hex_lower(v->iv, IV_LEN, hex);
	fprintf(fp, "IV: %s\n", hex);
	fprintf(fp, "AAD_LEN: %u\n", (unsigned)v->aadlen);
	hex_lower(v->aad, v->aadlen, hex);
	fprintf(fp, "AAD: %s\n", hex);
	fprintf(fp, "PT_LEN: %u\n", (unsigned)v->ptlen);
	hex_lower(v->pt, v->ptlen, hex);
	fprintf(fp, "PT: %s\n", hex);
	hex_lower(v->ct, v->ptlen, hex);
	fprintf(fp, "CT: %s\n", hex);
	hex_lower(v->tag, TAG_LEN, hex);
	fprintf(fp, "TAG: %s\n", hex);
	hex_lower(v->h, BLOCK_LEN, hex);
	fprintf(fp, "H: %s\n", hex);
	/* 轮密钥 rk[0..31]，每项 8 位十六进制（32bit 大端表示），空格分隔 */
	{
		char *p = rkhex;
		for (i = 0; i < 32; i++) {
			sprintf(p, "%08x", v->rk[i]);
			p += 8;
			if (i < 31) *p++ = ' ';
		}
		*p = '\0';
	}
	fprintf(fp, "RK: %s\n", rkhex);
	fprintf(fp, "KS_N: %d\n", v->nks);
	{
		uint8_t flat[MAX_KS * BLOCK_LEN];
		for (i = 0; i < v->nks; i++) memcpy(flat + i * BLOCK_LEN, v->ks[i], BLOCK_LEN);
		hex_lower(flat, (size_t)v->nks * BLOCK_LEN, kshex);
	}
	fprintf(fp, "KS: %s\n", kshex);
	fprintf(fp, "GHASH_Y_N: %d\n", v->ny);
	{
		uint8_t flat[MAX_Y * BLOCK_LEN];
		for (i = 0; i < v->ny; i++) memcpy(flat + i * BLOCK_LEN, v->y[i], BLOCK_LEN);
		hex_lower(flat, (size_t)v->ny * BLOCK_LEN, yhex);
	}
	fprintf(fp, "GHASH_Y: %s\n", yhex);
	fprintf(fp, "[END]\n");
}

/* ---------------- SM4 单块 KAT（GB/T 32907-2016 附录 A，期望值取自标准公开文本） ---------------- */
/* 来源：GB/T 32907-2016 附录 A.1/A.2（GM/T 0002-2012 英译本 PDF，gmbz.org.cn 公开）
 * https://www.gmbz.org.cn/upload/2018-04-04/1522788048733065051.pdf */
static const uint8_t KAT_PT[16] = {0x01,0x23,0x45,0x67,0x89,0xab,0xcd,0xef,
                                   0xfe,0xdc,0xba,0x98,0x76,0x54,0x32,0x10};
static const uint8_t KAT_CT_1[16] = {0x68,0x1e,0xdf,0x34,0xd2,0x06,0x96,0x5e,
                                     0x86,0xb3,0xe9,0x4f,0x53,0x6e,0x42,0x46}; /* A.1 单次 */
static const uint8_t KAT_CT_1M[16] = {0x59,0x52,0x98,0xc7,0xc6,0xfd,0x27,0x1f,
                                      0x04,0x02,0xf8,0x04,0xc3,0x3d,0x3f,0x66}; /* A.2 10^6 次 */
/* 标准附录 A.1 给出的 32 个轮密钥（用于 TC-ALG-2 标准锚定） */
static const uint32_t KAT_RK_STD[32] = {
	0xF12186F9,0x41662B61,0x5A6AB19A,0x7BA92077,
	0x367360F4,0x776A0C61,0xB6BB89B3,0x24763151,
	0xA520307C,0xB7584DBD,0xC30753ED,0x7EE55B57,
	0x6988608C,0x30D895B7,0x44BA14AF,0x104495A1,
	0xD120B428,0x73B55FA3,0xCC874966,0x92244439,
	0xE89E641F,0x98CA015A,0xC7159060,0x99E1FD2E,
	0xB79BD80C,0x1D2115B0,0x0E228AEB,0xF1780C81,
	0x428D3654,0x62293496,0x01CF72E5,0x9124A012};

static int write_block_kat(const char *path)
{
	FILE *fp = fopen(path, "wb");
	SM4_KEY k;
	uint8_t out[16], blk[16];
	char hex[40];
	int i;
	long it;

	if (!fp) { fprintf(stderr, "ERROR: cannot open %s\n", path); return -1; }

	fprintf(fp, "# SM4 单块/密钥扩展 KAT（辅助文件，供 M2/M3 模块级 TB 使用）\n");
	fprintf(fp, "# format_version: %d\n", FORMAT_VERSION);
	fprintf(fp, "# SOURCE: GB/T 32907-2016 附录 A.1/A.2（GM/T 0002-2012 英译本公开 PDF）\n");
	fprintf(fp, "# golden_lib: GmSSL %s commit %s\n", GMSSL_VERSION_STR, GMSSL_COMMIT_STR);
	fprintf(fp, "# 说明: ITER=1 为附录 A.1 单次加密; ITER=1000000 为附录 A.2 迭代加密;\n");
	fprintf(fp, "#       RK 为 32 个轮密钥（32bit 大端 hex，空格分隔），期望值直接取自标准附录 A.1。\n");

	/* KAT-1: 单次加密 + 标准轮密钥 */
	sm4_set_encrypt_key(&k, KEY_STD);
	sm4_encrypt(&k, KAT_PT, out);
	if (memcmp(out, KAT_CT_1, 16) != 0) {
		fprintf(stderr, "ERROR: KAT-1 CT mismatch vs GB/T 32907 A.1\n");
		fclose(fp); return -1;
	}
	for (i = 0; i < 32; i++) {
		if (k.rk[i] != KAT_RK_STD[i]) {
			fprintf(stderr, "ERROR: RK[%d] mismatch vs GB/T 32907 A.1\n", i);
			fclose(fp); return -1;
		}
	}
	fprintf(fp, "[VECTOR]\nTYPE: SM4-BLOCK-KAT\nID: GB32907-A1\n");
	fprintf(fp, "SOURCE: GB/T 32907-2016 附录 A.1（期望值直接取自标准）\nSTREAM: 1\n");
	fprintf(fp, "KEY: "); hex_lower(KEY_STD, 16, hex); fprintf(fp, "%s\n", hex);
	fprintf(fp, "PT: ");  hex_lower(KAT_PT, 16, hex);  fprintf(fp, "%s\n", hex);
	fprintf(fp, "CT: ");  hex_lower(out, 16, hex);     fprintf(fp, "%s\n", hex);
	fprintf(fp, "ITER: 1\nRK: ");
	for (i = 0; i < 32; i++) {
		fprintf(fp, "%08x", k.rk[i]);
		if (i < 31) fprintf(fp, " ");
	}
	fprintf(fp, "\n[END]\n");

	/* KAT-2: 10^6 次迭代加密 */
	memcpy(blk, KAT_PT, 16);
	for (it = 0; it < 1000000L; it++) sm4_encrypt(&k, blk, blk);
	if (memcmp(blk, KAT_CT_1M, 16) != 0) {
		fprintf(stderr, "ERROR: KAT-2 (1e6 iter) CT mismatch vs GB/T 32907 A.2\n");
		fclose(fp); return -1;
	}
	fprintf(fp, "[VECTOR]\nTYPE: SM4-BLOCK-KAT\nID: GB32907-A2\n");
	fprintf(fp, "SOURCE: GB/T 32907-2016 附录 A.2（期望值直接取自标准）\nSTREAM: 1\n");
	fprintf(fp, "KEY: "); hex_lower(KEY_STD, 16, hex); fprintf(fp, "%s\n", hex);
	fprintf(fp, "PT: ");  hex_lower(KAT_PT, 16, hex);  fprintf(fp, "%s\n", hex);
	fprintf(fp, "CT: ");  hex_lower(blk, 16, hex);     fprintf(fp, "%s\n", hex);
	fprintf(fp, "ITER: 1000000\nRK: ");
	for (i = 0; i < 32; i++) {
		fprintf(fp, "%08x", k.rk[i]);
		if (i < 31) fprintf(fp, " ");
	}
	fprintf(fp, "\n[END]\n");
	fclose(fp);
	return 0;
}

/* ---------------- 生成主流程 ---------------- */
static int do_gen(const char *outdir)
{
	char path[512];
	FILE *fp;
	gcm_vec_t v;
	int i, bad = 0;

	snprintf(path, sizeof(path), "%s/gcm_vectors_v0.txt", outdir);
	fp = fopen(path, "wb");
	if (!fp) { fprintf(stderr, "ERROR: cannot open %s\n", path); return -1; }

	fprintf(fp, "# SM4-GCM golden 期望向量文件（方案 B 离线向量生成器产物）\n");
	fprintf(fp, "# format_version: %d\n", FORMAT_VERSION);
	fprintf(fp, "# generator: gen_golden_vectors %s (自研)\n", GEN_VERSION);
	fprintf(fp, "# golden_lib: GmSSL %s commit %s (Apache-2.0)\n",
		GMSSL_VERSION_STR, GMSSL_COMMIT_STR);
	fprintf(fp, "# gcm_semantics: NIST SP 800-38D (bit-order/J0/CTR); IV=96bit; TAG=128bit\n");
	fprintf(fp, "# rng: xorshift64* seed=%llu (随机向量确定性可复现)\n",
		(unsigned long long)RNG_SEED);
	fprintf(fp, "# streams: 单流语义向量；N=4 流由 TB 映射（每流独立 KEY+IV 计数）\n");
	fprintf(fp, "# GB/T 36624-2018 附录 SM4 示例: 获取受限（标准正文未公开），已标注并由 GmSSL 自产向量补齐\n");
	fprintf(fp, "# vectors: %d (directed=%d + random=%d)\n",
		NUM_DIRECTED + NUM_RANDOM, NUM_DIRECTED, NUM_RANDOM);

	/* 定向向量 */
	for (i = 0; i < NUM_DIRECTED; i++) {
		fill_directed(&v, i);
		if (gcm_compute(&v) != 0) { fprintf(stderr, "ERROR: compute %s\n", v.id); bad++; continue; }
		if (gcm_crosscheck(&v) != 0) {
			fprintf(stderr, "ERROR: crosscheck %s failed (GmSSL 一致性被破坏)\n", v.id);
			bad++; continue;
		}
		write_vec(fp, &v);
	}
	/* 随机向量 */
	rng_seed(RNG_SEED);
	for (i = 0; i < NUM_RANDOM; i++) {
		fill_random(&v, i);
		if (gcm_compute(&v) != 0) { fprintf(stderr, "ERROR: compute %s\n", v.id); bad++; continue; }
		if (gcm_crosscheck(&v) != 0) {
			fprintf(stderr, "ERROR: crosscheck %s failed (GmSSL 一致性被破坏)\n", v.id);
			bad++; continue;
		}
		write_vec(fp, &v);
	}
	fclose(fp);

	snprintf(path, sizeof(path), "%s/sm4_block_kat_v0.txt", outdir);
	if (write_block_kat(path) != 0) bad++;

	if (bad) {
		fprintf(stderr, "GEN FAIL: %d vector(s) inconsistent with GmSSL\n", bad);
		return -1;
	}
	printf("GEN OK: %d GCM vectors + 2 SM4 block KAT written to %s\n",
		NUM_DIRECTED + NUM_RANDOM, outdir);
	printf("GEN CROSSCHECK: all vectors verified against GmSSL sm4_gcm_encrypt/decrypt/ghash, mismatch=0\n");
	return 0;
}

/* ---------------- check 模式：生成→重读→比对 ---------------- */
typedef struct {
	char key[128], iv[128], aad[2 * MAX_AAD + 8], pt[2 * MAX_PT + 8];
	char ct[2 * MAX_PT + 8], tag[128], h[128], rk[32 * 9 + 8];
	char ks[2 * MAX_KS * BLOCK_LEN + 8], y[2 * MAX_Y * BLOCK_LEN + 8];
	unsigned aadlen, ptlen;
	int nks, ny;
	char id[64], type[32];
	int has;
} rec_t;

static void parse_line(rec_t *r, const char *line)
{
	const char *c = strchr(line, ':');
	char name[32]; size_t n; const char *val;
	if (!c) return;
	n = (size_t)(c - line); if (n >= sizeof(name)) return;
	memcpy(name, line, n); name[n] = '\0';
	val = c + 1; while (*val == ' ') val++;
	{
		static char vbuf[2 * MAX_Y * BLOCK_LEN + 64];
		snprintf(vbuf, sizeof(vbuf), "%s", val);
		{ char *e = vbuf + strlen(vbuf); while (e > vbuf && (e[-1] == '\n' || e[-1] == '\r')) *--e = '\0'; }
		if      (!strcmp(name, "TYPE"))      snprintf(r->type, sizeof(r->type), "%s", vbuf);
		else if (!strcmp(name, "ID"))        snprintf(r->id, sizeof(r->id), "%s", vbuf);
		else if (!strcmp(name, "KEY"))       snprintf(r->key, sizeof(r->key), "%s", vbuf);
		else if (!strcmp(name, "IV"))        snprintf(r->iv, sizeof(r->iv), "%s", vbuf);
		else if (!strcmp(name, "AAD_LEN"))   r->aadlen = (unsigned)strtoul(vbuf, NULL, 10);
		else if (!strcmp(name, "AAD"))       snprintf(r->aad, sizeof(r->aad), "%s", vbuf);
		else if (!strcmp(name, "PT_LEN"))    r->ptlen = (unsigned)strtoul(vbuf, NULL, 10);
		else if (!strcmp(name, "PT"))        snprintf(r->pt, sizeof(r->pt), "%s", vbuf);
		else if (!strcmp(name, "CT"))        snprintf(r->ct, sizeof(r->ct), "%s", vbuf);
		else if (!strcmp(name, "TAG"))       snprintf(r->tag, sizeof(r->tag), "%s", vbuf);
		else if (!strcmp(name, "H"))         snprintf(r->h, sizeof(r->h), "%s", vbuf);
		else if (!strcmp(name, "RK"))        snprintf(r->rk, sizeof(r->rk), "%s", vbuf);
		else if (!strcmp(name, "KS_N"))      r->nks = atoi(vbuf);
		else if (!strcmp(name, "KS"))        snprintf(r->ks, sizeof(r->ks), "%s", vbuf);
		else if (!strcmp(name, "GHASH_Y_N")) r->ny = atoi(vbuf);
		else if (!strcmp(name, "GHASH_Y"))   snprintf(r->y, sizeof(r->y), "%s", vbuf);
	}
}

static int check_record(const rec_t *r)
{
	gcm_vec_t v;
	char hex[2 * MAX_PT + 4], rkhex[32 * 9];
	int i, mm = 0;
	uint8_t bin[MAX_Y * BLOCK_LEN];
	size_t bl;

	memset(&v, 0, sizeof(v));
	if (hex_to_bin(r->key, v.key, KEY_LEN, &bl) || bl != KEY_LEN) return -100;
	if (hex_to_bin(r->iv, v.iv, IV_LEN, &bl) || bl != IV_LEN)   return -101;
	v.aadlen = r->aadlen; v.ptlen = r->ptlen;
	if (hex_to_bin(r->aad, v.aad, MAX_AAD, &bl) || bl != v.aadlen) return -102;
	if (hex_to_bin(r->pt, v.pt, MAX_PT, &bl) || bl != v.ptlen)    return -103;

	if (gcm_compute(&v) != 0) return -104;
	if (gcm_crosscheck(&v) != 0) return -105;   /* 再次与 GmSSL 交叉校验 */

	/* 逐字段比对 */
	hex_lower(v.ct, v.ptlen, hex);   if (strcasecmp(hex, r->ct))  mm++;
	hex_lower(v.tag, TAG_LEN, hex);  if (strcasecmp(hex, r->tag)) mm++;
	hex_lower(v.h, BLOCK_LEN, hex);  if (strcasecmp(hex, r->h))   mm++;
	{
		char *p = rkhex;
		for (i = 0; i < 32; i++) { sprintf(p, "%08x", v.rk[i]); p += 8; if (i < 31) *p++ = ' '; }
		*p = '\0';
		if (strcasecmp(rkhex, r->rk)) mm++;
	}
	if (v.nks != r->nks) mm++;
	else {
		uint8_t flat[MAX_KS * BLOCK_LEN];
		for (i = 0; i < v.nks; i++) memcpy(flat + i * BLOCK_LEN, v.ks[i], BLOCK_LEN);
		hex_lower(flat, (size_t)v.nks * BLOCK_LEN, hex);
		if (strcasecmp(hex, r->ks)) mm++;
	}
	if (v.ny != r->ny) mm++;
	else {
		uint8_t flat[MAX_Y * BLOCK_LEN];
		for (i = 0; i < v.ny; i++) memcpy(flat + i * BLOCK_LEN, v.y[i], BLOCK_LEN);
		hex_lower(flat, (size_t)v.ny * BLOCK_LEN, hex);
		if (strcasecmp(hex, r->y)) mm++;
	}
	(void)bin;
	return mm;
}

static int check_block_kat_record(const rec_t *r)
{
	SM4_KEY k;
	uint8_t key[16], pt[16], out[16];
	size_t bl;
	long i;
	int mm = 0;

	if (hex_to_bin(r->key, key, 16, &bl) || bl != 16) return -100;
	if (hex_to_bin(r->pt, pt, 16, &bl) || bl != 16)   return -101;
	sm4_set_encrypt_key(&k, key);
	memcpy(out, pt, 16);
	{
		/* 按文件 ITER 语义重算（ITER 字段未存入 rec_t，用 ID 判别） */
		long iter = 1, it;
		if (!strcmp(r->id, "GB32907-A2")) iter = 1000000L;
		for (it = 0; it < iter; it++) sm4_encrypt(&k, out, out);
	}
	{
		char hex[40];
		hex_lower(out, 16, hex);
		if (strcasecmp(hex, r->ct)) mm++;
	}
	/* RK 比对 */
	{
		char rkhex[32 * 9], *p = rkhex;
		for (i = 0; i < 32; i++) { sprintf(p, "%08x", k.rk[i]); p += 8; if (i < 31) *p++ = ' '; }
		*p = '\0';
		if (strcasecmp(rkhex, r->rk)) mm++;
	}
	return mm;
}

static int do_check(const char *path)
{
	FILE *fp = fopen(path, "rb");
	rec_t r;
	char line[2 * MAX_Y * BLOCK_LEN + 128];
	int total = 0, mismatch_vecs = 0, mismatch_fields = 0, in_vec = 0;

	if (!fp) { fprintf(stderr, "ERROR: cannot open %s\n", path); return -1; }
	memset(&r, 0, sizeof(r));
	while (fgets(line, sizeof(line), fp)) {
		if (!strncmp(line, "[VECTOR]", 8)) { memset(&r, 0, sizeof(r)); in_vec = 1; continue; }
		if (!strncmp(line, "[END]", 5)) {
			if (in_vec) {
				int mm;
				total++;
				if (!strcmp(r.type, "SM4-BLOCK-KAT")) mm = check_block_kat_record(&r);
				else                                   mm = check_record(&r);
				if (mm < 0) { fprintf(stderr, "CHECK FAIL %s: parse/verify error %d\n", r.id, mm); mismatch_vecs++; mismatch_fields += 1; }
				else if (mm > 0) {
					fprintf(stderr, "CHECK MISMATCH %s: %d field(s)\n", r.id, mm);
					mismatch_vecs++; mismatch_fields += mm;
				}
			}
			in_vec = 0;
			continue;
		}
		if (in_vec) parse_line(&r, line);
	}
	fclose(fp);
	printf("CHECK: vectors=%d, mismatch_vectors=%d, mismatch_fields=%d\n",
		total, mismatch_vecs, mismatch_fields);
	if (mismatch_fields == 0 && total > 0) {
		printf("SELFCHECK PASS: 生成→重读→比对 不一致数=0\n");
		return 0;
	}
	printf("SELFCHECK FAIL\n");
	return -1;
}

int main(int argc, char **argv)
{
	if (argc == 3 && !strcmp(argv[1], "gen"))   return do_gen(argv[2]) == 0 ? 0 : 1;
	if (argc == 3 && !strcmp(argv[1], "check")) return do_check(argv[2]) == 0 ? 0 : 1;
	fprintf(stderr, "usage: %s gen <outdir> | %s check <expected-file>\n", argv[0], argv[0]);
	return 2;
}
