# 交接检查点（模型切换归档 2）— 2026-12-10

> 状态：**全部任务暂停**，等待新模型接手。本文件为唯一进度真相源（前次交接：doc/handover_checkpoint_20261209.md，已过时，以本文件为准）。
> 仓库：https://github.com/swxaswl/SM4_GCM（同步至本检查点）

## 1. 工程阶段快照

- 设计门：✅ 已关闭（2026-12-09）；验证门：🔄 约 80%（功能链全链定案/修复中，性能出数中）
- 实现门/交付门：未开始（Vivado 2023.2、xcu250-figd2104-2L-e）
- 形式化范围已裁决：**安全关键子集 F1/F2/F4**（用户拍板 2026-12-10，D-2026-12-10-5）
- DEC 契约已裁决：**案 B=输出 AAD_LEN=0 为契约**（用户拍板，D-2026-12-10-5；ICD §3:122 按此定稿待 xiaoyi 注记）
- 性能判据：实测数值如实交付不设门槛（D-2026-12-09-11）

## 2. 未完成任务清单（按优先级）

| # | 任务 | 状态 | 恢复操作 |
|---|---|---|---|
| 1 | **R2 修复**（ENC GHASH 串喂明文——E4 最后根因，D-10-20 定案） | **暂停于执行中**（小豪改 gcm_ctl.sv o_gh_blk_data 喂给点=XOR 后密文；暂停时进度见缺陷单 DEF-2026-12-09-6 §15） | 恢复派小豪续修（或查 git status 未提交改动续作）；判据=修后 ENC tag 公式=GHASH(密文)⊕E_K(J0) 手算对照 golden |
| 2 | **DEC 复测**（R2 修复后） | 待 1 | E4=0 + dec_done + **ENC/DEC tag 双双命中 golden**（R2 闭环三条件）；随后 DEC 性能数值 |
| 3 | **PPS=300 饱和跑结果收集**（ENC 饱和 Gbps=用户第一优先） | **服务器 nohup 在跑**（FIXED→RANDOM→byp smoke，完成后写 sim/vcs_work/log/urt2.flag） | 服务器 10.10.30.100 查 `cat sim/vcs_work/log/urt2.flag`；`grep TP-MEAS sim/vcs_work/log/urt2_*.log` 出数值表；日志回传 sim/logs/20261210_unified_retest/ |
| 4 | R1 elaboration 门闭（tag 竞态修复三关门禁） | 双门绿、elaboration 挂起（守护 automation aut_25e3039 或手动） | `cd sim && make run_analysis run_elaboration TB=tb_tp_measure`（**等服务器无 simv 进程再跑**）；绿则 R1 收口（DEF-6 §13.6 回写） |
| 5 | **交叉验证待补**（agent 故障期经理代执行/代析清单） | 待补 | DEF-6 双修（小豪修/小刘审）、E4 P1（小豪修/小刘审）、R1（小豪修/小刘审）、w_ks_ep 多驱动修复（经理修/配对审）、R2 修复（小豪修/小刘审）、R2 定案代析（经理/小刘复核） |
| 6 | byp 域 XOR 残留（DEF-2026-12-09-3 关闭判据） | byp XOR=458752 未归零（TB 修复后残留 RTL 拼装族） | 关闭判据=byp XOR=0+dec_done=8+全相位；小刘已定位帧界错位（缺陷单 §6/§8） |
| 7 | P2（gcm_ctl:593 exp-tag 反压，U-2/U-3 迟到/早到契约） | **缓议**（D-10-13：接口契约红线不降级期定） | U-2/U-3 用例执行前/验证门收口前必补 |
| 8 | FD-CONSIST dup_err=8182（全双工 ENC 漂移）、golden 48/96 变体现象、TC-BYP-2 实测闭环 | 复盘项 | 统一复测复盘批 |
| 9 | 形式化 F1/F2/F4 执行 | 工具链就绪（VC Formal 4 proven smoke） | 9~17 人日；check_fv 必须 -block 等坑见 doc/vc_formal_smoke.md |
| 10 | L1 全链联调+ILA 三源对拍（R-M6-2）+CDC/RDC 签核 | 待 | 验证门收口项 |

## 3. 首批性能数值（已产出，PPS=2 节流口径，非饱和）

TC-TP-1 ENC=18.164/20.968、TC-TP-1F ENC=18.166/20.968、TC-TP-2 ENC=18.475/19.125 Gbps（全窗/输出窗，bytes=exp_bytes 零丢包）；DEC=0（E4 全丢，修复中）。**口径警示：节流激励占空 ~18%，饱和数值待 urt2**。

## 4. E4/R1/R2 缺陷链（本日主战场，全定案）

- **R1 tag 读写竞态**：gcm_ctl w_tag_reg 读出早于写入（stride-4 sid 粘滞）→ 修复=提交令牌闸门（已落，待 elaboration 门）；
- **R2 ENC GHASH 串喂明文**（三方块流对拍定案，D-10-20）：ENC 侧 GHASH 吃到明文（ramp 图案）而非密文（XOR 点前取值）→ 修复执行中（任务 1）；
- 修复齐后 DEC 复测=任务 2。

## 5. 环境备忘（恢复必读）

- 服务器 10.10.30.100：paramiko 密码通道（凭据 doc/server_access.md，本地不入库）；
- **SafeNet node 通道事件**（D-10-10）：doc/*.md 对 read/Edit 工具拒读（binary/not-UTF-8）时——**grep/rg/git/python 可读写**；恢复法=rg 全量导出+python 写回；doc/ 编辑后**及时 commit**；
- **agent 系统间歇故障**（xiaoliu/xiaohao/xiaosun 偶发 "cannot run as a subagent"）：失败即换兜底（经理 shell 直跑），恢复后补交叉验证；
- **服务器长仿真用 nohup**（paramiko 通道 2400s 会杀前台仿真）；pgrep simv 在跑时禁 make 重链 simv；
- **门禁三关**：vlogan + lint + **elaboration**（D-10-14 教训：vlogan 单跑漏 ICPD 多驱动）；
- 验证环境质量事件台账 5 起：TB 假激励/探针静默误读/门禁盲区/golden IV 参数错/集成喂给点串喂——证据口径先审环境再审 DUT。

## 6. 关键文档

doc/decision_log.md（D-2026-12-04 ~ D-2026-12-10-20 契约级）；doc/defect_DEF-2026-12-09-6_tail_packet_stranding.md（§1~§15 主战场）；doc/defect_DEF-2026-12-09-3_byp_data_misalignment.md；doc/verification_matrix.md（R2.5 判据已改实测口径）；doc/vc_formal_smoke.md；doc/lessons_learned.md（5 条）。

## 7. 恢复顺序建议

1. 收 urt2 饱和跑数值（任务 3，服务器已跑或已完）→ 向用户报 ENC 饱和 Gbps；
2. 续 R2 修复（任务 1）→ DEC 复测（任务 2）→ DEC 数值；
3. 补交叉验证（任务 5）+ R1 门闭（任务 4）；
4. 用户已裁决项全部落定（DEC 案 B、F1/F2/F4、性能实测口径）——无待用户决策项。
