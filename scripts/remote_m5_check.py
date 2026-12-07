# -*- coding: utf-8 -*-
"""remote_m5_check.py — 上传并执行 m5_gf_check.py（服务器明文侧向量，
本地 vectors 为 E-SafeNet 密文不可读〔remote_golden_probe.py 同因〕）"""
import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"

def main():
    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(HOST, username=USER, password=PW, timeout=20)
    sftp = ssh.open_sftp()
    sftp.put("scripts/m5_gf_check.py", "/tmp/m5_gf_check.py")
    sftp.close()
    cmd = ("python3 /tmp/m5_gf_check.py "
           + BASE + "/tools/golden/vectors/gcm_vectors_v0.txt GCM-D01,GCM-D03,GCM-D04,GCM-D05")
    _, stdout, stderr = ssh.exec_command(cmd, timeout=300)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    print(out)
    if err.strip():
        print("[STDERR]", err)
    print("[EXIT]", stdout.channel.recv_exit_status())
    ssh.close()

if __name__ == "__main__":
    main()
