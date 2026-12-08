# DEF-2026-12-08-1 双门日志拉取：服务器 sim/vlogan_m6/ -> 本地 sim/vlogan_m6/
import os
import paramiko

HOST, USER, PWD = "10.10.30.100", "songwenlong", "y"
REMOTE = "/home/songwenlong/work/SM4_GCM/sim/vlogan_m6"
LOCAL = os.path.join(os.path.dirname(__file__), "..", "sim", "vlogan_m6")

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PWD, timeout=20)
sftp = ssh.open_sftp()
os.makedirs(LOCAL, exist_ok=True)
files = sftp.listdir(REMOTE)
print("remote:", files)
for f in files:
    if f.endswith(".log") or f.endswith(".txt"):
        sftp.get(f"{REMOTE}/{f}", os.path.join(LOCAL, f))
        print("downloaded:", f)
sftp.close()
ssh.close()
print("DONE")
