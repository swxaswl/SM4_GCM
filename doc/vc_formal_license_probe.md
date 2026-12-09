# VC Formal 许可探测报告（②-18 F1~F8 形式化验证）——2026-12-09 小豪
- **结论：许可可用 ✅（无需待购）**。VC Formal FPV 特性 `VC-FORMAL-FPV` 在许可文件中存在、可 checkout，F1~F8 形式化验证排期不受许可阻塞。
- 证据1（服务器/守护进程）：`lmutil lmstat -c /opt/synopsys2023/scl/scl/2023.09/admin/license/Synopsys.dat -a` → `27002@agilex5 ... license server UP (MASTER) v11.19.4`、`snpslmd: UP v11.19.4`。
- 证据2（VC Formal 特性 checkout）：`lmstat -f VC-FORMAL-FPV` → `Users of VC-FORMAL-FPV: (Total of 99 licenses issued; Total of 0 licenses in use)`；`lmstat -f VCSTools` 同样 99/0。
- 证据3（许可文件特性行）：`grep '^INCREMENT VC-' Synopsys.dat` → `INCREMENT VC-FORMAL-FPV snpslmd 2025.12 01-jan-2066 99`，另含 `VC-STATIC-FV/CDC/RDC/LINT/COV` 及 `VCSTools`（形式/CDC/RDC/lint 配套齐全）。
- 证据4（工具就位）：`/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2/bin/` 存在 `vcf`/`vc_static_shell` 等可执行；lmutil 位于 `/opt/synopsys2023/scl/scl/2023.09/linux64/bin/lmutil`。
- 备注：裸 `lmutil lmstat -a`（未指定 `-c`）报 `-13,66 No SERVER lines`，因默认未设 `SNPSLMD_LICENSE_FILE`/`LM_LICENSE_FILE` 环境变量；须用 `-c <Synopsys.dat>` 指定许可文件后再 checkout，此为配置提示非许可缺失。
- F1~F8 排期影响：无阻塞，可按计划用 VC Formal FPV 跑属性形式化；`VC-STATIC-FV/CDC/RDC` 齐备，配套形式/CDC/RDC 验证亦无许可风险。
- 风险/后续：跑形式化前确认每用户 checkout 上限（当前 0/99 占用充足）；若并行多特性任务留意 `VCSTools`/`VC-STATIC-*` 共享额度。
- 探测方式：只读（paramiko 密码通道，host 10.10.30.100），未安装/未修改任何文件；共 6 轮命令全部成功，无重试失败。
