# 踩坑记录（lessons_learned）

> 格式（PROJECT_RULES.md §9）：现象 / 根因 / 规避 / 复发检查项。
> 按条目倒序追加，每条独立小节。

## 2026-12-08-3 控制流 PASS≠数据流对：静默数据错靠数据比对才现形

- **现象**：M6 的 TC-M6-1~10 多轮回归全 PASS（res/gh/e2 等控制计数判据全对），但补 payload XOR 比对后一次抓出 2 处载荷数据错（多包流 KS 错位 106B、混合段 KS 缺失）——此前 DEF-2①③/DEF-3 根因/DEF-5 三波 keystream 域错误均属静默数据错，控制流判据完全无感。
- **根因**：TB 自检判据集中在控制信号（计数/脉冲/FSM 态），数据通路只验 framing 不验内容；XOR/逐字节比对缺位时，keystream 错位类缺陷"每拍都有输出、计数都对"地潜伏。
- **规避**：**数据通路 TB 必含数据内容比对**（XOR 结果/逐字节对 golden），控制信号 PASS 不得作为数据正确性证据；新增观测通道（xor_err）与控制通道分离计数。
- **复发检查项**：每个数据通路 TB 检查是否存在内容比对判据；回归报告中数据比对 mismatch 计数与控制 PASS 并列呈现；上板前签核清单核对数据域验证项（TC-M6-9/10 类）已闭合。

## 2026-12-07-2 自审「可综合性」维目检放行，漏检端口无驱动（DEF-2026-12-07-1）

- **现象**：M4 gcm_ctr 自审清单「可综合性=通过」、vlogan 编译 error=0、人工审阅通过；但 DUT 冒烟 18 处比对不一致（o_ctr_blocks 恒 X），verilator lint 首跑即报 UNDRIVEN——FF 只写内部 w_ctr_blocks，无语句接到端口。
- **根因**：自审「可综合性」维仅凭人工目检+编译快检打 PASS；vlogan 编译不检查端口驱动完整性，lint 未纳入自审前置。
- **规避**：自审清单「可综合性」维必须附 **lint 实测输出**（verilator/svlint，UNDRIVEN/UNUSED=0 或书面豁免）方可打 PASS；每个模块派工单将 lint 实测列为自审前置项。
- **复发检查项**：交付物清单核对 lint 报告存在且无 UNDRIVEN；抽查自审清单该维是否引用 lint 报告编号。

## 2026-12-04-1 SSH 公钥登录 10.10.30.100 被拒

- **现象**：本机生成 ed25519 密钥并经密码通道装入服务器 authorized_keys（1 行完整、权限 700/600 正确）后，`ssh -o BatchMode=yes` 公钥登录仍返回 `Permission denied (publickey,password)`；verbose 显示 `Server accepts key` 后直接拒绝（非签名不匹配的典型回退路径）。
- **根因**：未完全定位。疑似服务器 sshd 对 pubkey 方式有附加策略（PAM/账户限制/密钥类型策略）；旧版 plink 因不支持服务器主机密钥算法（rsa-sha2/ed25519）先行淘汰，与本问题无关。
- **规避**：仿真自动化统一走 **paramiko 密码通道**（用户名/密码见 doc/server_access.md），已验证可执行远端命令；如需交互式登录由人用 ssh.exe 密码方式。
- **复发检查项**：若未来恢复公钥登录，先跑一次 `ssh -o BatchMode=yes songwenlong@10.10.30.100 echo OK` 验证；记录失败则维持 paramiko 通道。

---

## 暂无记录
