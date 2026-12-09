# -*- coding: utf-8 -*-
"""B1 取证：查服务器侧 r2 日志/残留进程，判定 vcf 是跑完了还是挂死。"""
import io
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
REMOTE_DIR = "/home/songwenlong/work/SM4_GCM/sim/vc_smoke"
LOCAL_DIR = r"D:\DeepSeekWork\SM4_GCM\sim\vc_smoke"

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)

def run(cmd, timeout=120):
    print(f"\n===== $ {cmd}")
    stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    print(out)
    if err.strip():
        print("[STDERR]", err[:1000])
    print("[RC]", stdout.channel.recv_exit_status())
    return out, err

# 1) r2 日志是否已完整落盘（tee 在服务器侧写）
run(f"ls -l {REMOTE_DIR}/ && tail -40 {REMOTE_DIR}/vcf_smoke_run_r2.log 2>/dev/null || echo NO_R2_LOG")
# 2) 是否有残留 vcf 进程挂死
run("ps -ef | grep -E 'vcf|vc_static' | grep -v grep || echo NO_VCF_PROC")
# 3) 回取 r2 日志
sftp = ssh.open_sftp()
try:
    sftp.get(f"{REMOTE_DIR}/vcf_smoke_run_r2.log", f"{LOCAL_DIR}\\vcf_smoke_run_r2.log")
    print("[FETCH] vcf_smoke_run_r2.log OK")
except Exception as e:
    print("[FETCH-FAIL]", e)
sftp.close()
ssh.close()
