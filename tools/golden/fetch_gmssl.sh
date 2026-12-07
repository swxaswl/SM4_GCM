#!/usr/bin/env bash
# fetch_gmssl.sh — GmSSL 源码获取脚本（GmSSL 源码不入 git 仓库）
#
# 策略：服务器 10.10.30.100 无外网（2026-12-04 实测 git/curl 均超时），
#       采用「有外网主机下载 tarball -> sha256 校验 -> SFTP 上传服务器」的离线获取方式。
#       本脚本在**有外网的主机**上执行下载与校验；上传到服务器见 doc/golden_env_setup.md §3。
#
# 版本锁定见 gmssl.version.lock（唯一权威来源，本脚本变量须与其一致）。
set -euo pipefail

GMSSL_VERSION="3.2.0"
GMSSL_TAG="v3.2.0"
GMSSL_COMMIT="7c9f02904ef33e59c87b4f16621cc8fd434e7579"   # v3.2.0 annotated tag 解引用后 commit
GMSSL_URL="https://github.com/guanzhi/GmSSL/archive/refs/tags/v3.2.0.tar.gz"
GMSSL_SHA256="b0bb50f935c1b35c614ff0a7f235b00520b86a3e9a659a681d77be6dadcb5d6b"
GMSSL_LICENSE="Apache-2.0"

OUT="${1:-GmSSL-3.2.0.tar.gz}"

echo "== GmSSL fetch =="
echo "version : ${GMSSL_VERSION} (tag ${GMSSL_TAG})"
echo "commit  : ${GMSSL_COMMIT}"
echo "url     : ${GMSSL_URL}"
echo "license : ${GMSSL_LICENSE}"

if command -v curl >/dev/null 2>&1; then
    curl -L --fail -o "${OUT}" "${GMSSL_URL}"
elif command -v wget >/dev/null 2>&1; then
    wget -O "${OUT}" "${GMSSL_URL}"
else
    echo "ERROR: need curl or wget" >&2; exit 1
fi

echo "== sha256 verify =="
if command -v sha256sum >/dev/null 2>&1; then
    echo "${GMSSL_SHA256}  ${OUT}" | sha256sum -c -
else
    # Windows PowerShell / Git Bash fallback
    ACTUAL=$(python -c "import hashlib,sys;print(hashlib.sha256(open(sys.argv[1],'rb').read()).hexdigest())" "${OUT}")
    if [ "${ACTUAL}" != "${GMSSL_SHA256}" ]; then
        echo "ERROR: sha256 mismatch: ${ACTUAL}" >&2; exit 1
    fi
    echo "${OUT}: OK"
fi
echo "== done: ${OUT} 可传输至 10.10.30.100，解压编译见 doc/golden_env_setup.md =="
