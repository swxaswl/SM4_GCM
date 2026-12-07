# -*- coding: utf-8 -*-
"""verify_vlogan_m5_log.py — 核对 vlogan_m5.log 中 error/warning 命中行是否为设计问题"""
import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"


def main():
    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(HOST, username=USER, password=PW, timeout=20)
    cmd = ("bash -lc 'cd {b}/sim; "
           "echo ---ERR_LINES---; grep -in \"error\" vlogan_m5/vlogan_m5.log; "
           "echo ---WARN_LINES---; grep -in \"warning\" vlogan_m5/vlogan_m5.log'").format(b=BASE)
    _, stdout, stderr = ssh.exec_command(cmd, timeout=120)
    print(stdout.read().decode("utf-8", "replace"))
    e = stderr.read().decode("utf-8", "replace")
    if e.strip():
        print("[STDERR]", e)
    ssh.close()


if __name__ == "__main__":
    main()
