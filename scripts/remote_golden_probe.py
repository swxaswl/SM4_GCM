# -*- coding: utf-8 -*-
"""TC-INFR-1 冒烟前置探针：服务器侧读取 golden 向量关键字段（本地为 E-SafeNet 密文不解析）
输出：GCM-D01 的 IV/PT_LEN/KS_N + 各向量 KS_N 分布（决定 TB 驱动拍数）
"""
import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"

REMOTE_PY = "/tmp/probe_golden.py"

PROBE_PY = '''# -*- coding: utf-8 -*-
path = "/home/songwenlong/work/SM4_GCM/tools/golden/vectors/gcm_vectors_v0.txt"
recs = []
cur = {}
for line in open(path):
    line = line.strip()
    if line == "[VECTOR]":
        cur = {}
    elif line == "[END]":
        recs.append(cur)
    elif ":" in line:
        k, v = line.split(":", 1)
        cur[k.strip()] = v.strip()
print("N_RECORDS=%d" % len(recs))
ksn = sorted({int(r.get("KS_N", 0)) for r in recs})
print("KS_N_VALUES=%s" % ksn)
big = [(r.get("ID"), int(r.get("KS_N", 0)), int(r.get("PT_LEN", 0))) for r in recs if int(r.get("KS_N", 0)) >= 5]
print("MULTIBEAT_CANDIDATES=%s" % big[:10])
for r in recs:
    if r.get("ID") == "GCM-D01":
        for k in ("TYPE", "ID", "IV", "PT_LEN", "KS_N", "STREAM"):
            print("D01_%s=%s" % (k, r.get(k)))
        ks = r.get("KS", "")
        print("D01_KS_LEN_HEX=%d" % len(ks))
        print("D01_KS=%s" % ks)
'''


def main():
    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(HOST, username=USER, password=PW, timeout=20)
    sftp = ssh.open_sftp()
    with sftp.open(REMOTE_PY, "w") as f:
        f.write(PROBE_PY)
    sftp.close()
    _, stdout, stderr = ssh.exec_command("python3 " + REMOTE_PY, timeout=60)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    print(out)
    if err.strip():
        print("[STDERR]", err)
    ssh.close()

if __name__ == "__main__":
    main()
