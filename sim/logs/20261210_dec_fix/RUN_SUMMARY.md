# DEC 零输出 TB 侧修复 + E3/E4 闭证 档（2026-12-10，小孙，案 B〔D-2026-12-10-5〕）

> 环境：10.10.30.100 VCS V-2023.12-SP1；每轮编译窗口 1 次（MAKE_RC=0）。
> 范围：仅改 tb/feature/tb_tp_measure.sv；RTL 只读（服务器 md5=本地：gcm_ctl 941fad58 / gcm_axis_if a41b5c7e / top bc1a7bcd，本轮未同步 RTL）。
> 脚本：remote_dec_fix.py <pre|post|post2>；用例=GCM DEC smoke（+TP_DIST=FIXED +TP_SEED=1 +TP_PHASES=A +TP_PPS=2 +TP_PROBE）。

## 1. TB 修复（激励真实性，判据/期望值/XOR 零改动）
-  B：M7 出口 TUSER.AAD_LEN=0=契约（ICD §3:122）；DEC 输入 AAD_LEN=TB 义务。
- 修复=回环捕获 SOP 按 TB 发包记录补值：`aad_rec_q[sid]`（gen_one_pkt 记录 alen）→ `m_beat.user[47:40]`；其余字段不动。
- 修探针口径注释（PWR-ENC 仅打 SOP/TLAST、中间拍静默 pr_enc_words++，防"仅 1 拍受理"误读）。

## 2. E3 闭证（u_ctl_dec.w_j_e3/w_e3_r；命中=SOP 受理拍，gcm_ctl:383/:402 条件）
| 轮次 | e3_hit | e3r_cyc | DEC-SOP 判决 | dec_done | 结论 |
|---|---|---|---|---|---|
| pre（修前） | **7**（cyc 10570..43540） | 7 | alen=0→e3=1 | 0 | E3→DROP 全包丢弃，根因复现 |
| post/post2（修后） | **0** | 0 | alen=16，rej/e1z/e3/e5/byp 全 0 | 0（被 E4 挡） | E3 链闭证成立 |

注：w_j_e3 为组合比较（tuser[47:40]==0）空闲拍恒 1，探针必须 SOP 受理拍限定，否则只测到启动噪声（首轮 8 hit@cyc0..7 此类，已修口径）。

## 3. 余第二丢弃源（新发现，移交小豪/小刘）
- 修后 `[DEC-E4]`×6（每包尾一拍 cyc 16723..43540）→ E4 Tag 比对失败 → desc concl=0×6 → 全包丢弃。
- E2 排除（d_e2=0，[DEF6] §7"疑 E2 族在 DEC 活"修正为 E4）。
- dec_done>0 期望未达成（如实报）：待 E4 根因（DEC Tag 计算 vs 回环 Tag 对/序、或 DEF-5 J0 重触发族）闭环后复测。
- 已知并存滞留：p8 留（DEF-6 本体，ENC 侧 7168/8192）与 DEC 侧第 7 包滞留，全局 50ms 超时由该 join 挂起导致（汇总行不打印，计数以 HB 快照为准）。

## 4. 证据索引（本目录）
- dec_fix_pre.log / dec_fix_pre_probe.log：修前（e3_hit=7、dec_done=0、[E3-DEC]×7）。
- dec_fix_post.log / dec_fix_post_probe.log：修后（e3_hit=0、[E3-DEC]=0、DDESC concl=0）。
- dec_fix_post2.log / dec_fix_post2_probe.log：修后+分辨（[DEC-SOP]/[DEC-E2]=0/[DEC-E4]×6、HB 计数）。