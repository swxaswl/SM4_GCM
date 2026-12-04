# 踩坑记录（lessons_learned）

> 格式（PROJECT_RULES.md §9）：现象 / 根因 / 规避 / 复发检查项。
> 按条目倒序追加，每条独立小节。

## 2026-12-04-1 SSH 公钥登录 10.10.30.100 被拒

- **现象**：本机生成 ed25519 密钥并经密码通道装入服务器 authorized_keys（1 行完整、权限 700/600 正确）后，`ssh -o BatchMode=yes` 公钥登录仍返回 `Permission denied (publickey,password)`；verbose 显示 `Server accepts key` 后直接拒绝（非签名不匹配的典型回退路径）。
- **根因**：未完全定位。疑似服务器 sshd 对 pubkey 方式有附加策略（PAM/账户限制/密钥类型策略）；旧版 plink 因不支持服务器主机密钥算法（rsa-sha2/ed25519）先行淘汰，与本问题无关。
- **规避**：仿真自动化统一走 **paramiko 密码通道**（用户名/密码见 doc/server_access.md），已验证可执行远端命令；如需交互式登录由人用 ssh.exe 密码方式。
- **复发检查项**：若未来恢复公钥登录，先跑一次 `ssh -o BatchMode=yes songwenlong@10.10.30.100 echo OK` 验证；记录失败则维持 paramiko 通道。

---

## 暂无记录
