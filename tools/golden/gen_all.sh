#!/usr/bin/env bash
# gen_all.sh — 一键复现期望文件（在 10.10.30.100 上执行）
#
# 流程：编译生成器 -> 生成期望文件 -> 自洽校验(生成→重读→比对) -> 两次生成 diff=0 验证
# 用法：bash gen_all.sh [GmSSL_DIR] [OUTDIR]
#   GmSSL_DIR : GmSSL-3.2.0 源码目录（默认 /home/songwenlong/work/gmssl-build/GmSSL-3.2.0）
#   OUTDIR    : 期望文件输出目录（默认 ./vectors）
set -euo pipefail

GmSSL_DIR="${1:-/home/songwenlong/work/gmssl-build/GmSSL-3.2.0}"
OUTDIR="${2:-./vectors}"
HERE="$(cd "$(dirname "$0")" && pwd)"
BUILD="${HERE}/build"
CC="${CC:-gcc}"

echo "== [1/5] 编译 GmSSL（若已编译则跳过）=="
if [ ! -f "${GmSSL_DIR}/build/bin/libgmssl.so" ]; then
    mkdir -p "${GmSSL_DIR}/build"
    (cd "${GmSSL_DIR}/build" && cmake .. -DCMAKE_BUILD_TYPE=Release && make -j"$(nproc)")
fi
ls -l "${GmSSL_DIR}/build/bin/libgmssl.so"*

echo "== [2/5] 编译生成器（链接 GmSSL 共享库，rpath 固化）=="
mkdir -p "${BUILD}" "${OUTDIR}"
${CC} -O2 -Wall -I"${GmSSL_DIR}/include" -o "${BUILD}/gen_golden_vectors" \
    "${HERE}/gen_golden_vectors.c" \
    -L"${GmSSL_DIR}/build/bin" -lgmssl -Wl,-rpath,"${GmSSL_DIR}/build/bin"
ls -l "${BUILD}/gen_golden_vectors"

echo "== [3/5] 生成期望文件（run1）=="
"${BUILD}/gen_golden_vectors" gen "${OUTDIR}"

echo "== [4/5] 自洽校验：生成→重读→比对 =="
"${BUILD}/gen_golden_vectors" check "${OUTDIR}/gcm_vectors_v0.txt"

echo "== [5/5] 两次生成 diff=0 验证 =="
TMP2="$(mktemp -d)"
"${BUILD}/gen_golden_vectors" gen "${TMP2}"
diff "${OUTDIR}/gcm_vectors_v0.txt" "${TMP2}/gcm_vectors_v0.txt" && echo "DIFF gcm_vectors_v0: OK (0 差异)"
diff "${OUTDIR}/sm4_block_kat_v0.txt" "${TMP2}/sm4_block_kat_v0.txt" && echo "DIFF sm4_block_kat_v0: OK (0 差异)"
rm -rf "${TMP2}"

echo "== ALL PASS =="
