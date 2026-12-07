# M6 gcm_ctl 并发写入冲突 + 设计发现记录（2026-12-07，xiaoliu/小刘）

> 性质：执行中断记录（非自审清单）。M6 自审清单（六维+命名维+lint）待唯一作者指定后随 RTL 交付。
> 背景：经理派工 M6 gcm_ctl（D-2026-12-07-12 R-M5-1=B 多流交错）+ 接口对齐指令（D-2026-12-07-13）。

## 1. 冲突事实（停笔原因）

| 项 | 证据 |
|---|---|
| 本会话于同日写入 `rtl/gcm_ctl/gcm_ctl.sv`（端口表 v1，i_core_*/o_sm4_*/o_gh_* 命名） | write 工具返回成功 |
| 随后文件被**另一作者整体改写**为端口表 v2（i_blk_*/o_enc_*/o_gh_*、含 o_tag_valid/o_verify_fail_sticky/i_vf_clr 等，头注释引 D-2026-12-07-12/13、词典 v1.4），133 行止于 `);`，无 RTL 主体 | 文件内容核对（grep） |
| `rtl/gcm_ctl/gcm_ctl.sv` LastWriteTime = 2026-12-07 15:56:28（持续更新中） | `Get-Item` |
| 仓库期间前移：decision_log 已有 **D-2026-12-07-13**（M7 落地 LD-M7-1 + 词根 v1.4 + E1/E6 计数口径）；naming_dictionary 已到 **v1.4**（追加行 6：axis/skid/fifo/buf/ram/ptr/desc） | grep 命中 |

判定：**M6 存在并行双作者**（另一会话按同一派工单+同一接口对齐指令在写）。为避免互相覆盖（最小改动/不毁他人工作），本会话**停止写 RTL 与 m6_* 自审文档**，提请经理指定唯一作者。

## 2. 接口对齐核对草案（供唯一作者采用；对照 M7 端口表实际形态）

| M6 侧 | M7 实际端口（gcm_axis_if.sv） | 结论 |
|---|---|---|
| 结果流 512b/64b/tlast/valid + ready | `i_res_{enc,dec}_tdata/tkeep/tlast/valid`、`o_res_*_tready` | 对接口径=「M6 结果流+TLAST 结论」✓ |
| TLAST 结论 1b | `i_res_{enc,dec}_concl`（1=放行 0=丢弃） | ✓ 描述符「结论」字段由 M6 供 |
| TLAST SID 2b | `i_res_{enc,dec}_sid` | ✓（指令第 2 条） |
| TLAST Tag 128b（ENC） | `i_res_enc_tag`；**DEC 无对应口**（描述符 DEC 61b 无 tag） | ✓；DEC 实例不接 |
| 描述符 起址/字节数/拍数 | M7 写侧内部生成（wr_ptr/字节计数 FIFO） | M6 不产生；E2 检查用 `o_core_*_pkt_byte_cnt` |
| 期望 Tag 流 | `o_exp_tag_dec_{valid,data,sid}` + `i_exp_tag_dec_ready` | M6→M5 i_tag_exp_* 转发 ✓ |
| **并行文件的 `o_tag_valid/o_tag_data/o_tag_sid`** | **M7 端口表无落点**（Tag 经 i_res_enc_tag @TLAST 入描述符/Tag FIFO） | ⚠ 与「按 M7 端口表实际形态对接」冲突，需裁决保留（作 ILA/旁观）或删除 |

## 3. E1~E6 落位表草案（按经理分工：E2/E3/E5/verify_fail 脉冲在 M6）

| # | 错误 | 检测/脉冲 | 执行 | 说明 |
|---|---|---|---|---|
| E1 | len_overflow | **M7**（PKT_LEN>64KB 入口，o_err_len_overflow）；M4 o_err_len_overflow 为标准兜底（>2^32-2 块，64KB 上限后恒不触发，汇 M10） | M7 ST_IN_REJ 吞至 TLAST | M6 ST_CTL_REJ 为防御纵深（err/超限拍若到达 M6 亦吞掉），**不重复脉冲**防双计 |
| E2 | len_mismatch | **M6**（TLAST 拍 i_core_pkt_byte_cnt ≠ PKT_LEN） | M6 结论=丢弃（concl=0）→ M7 ST_OUT_DISCARD | 脉冲 1 拍 |
| E3 | aad_zero | **M6**（SOP 拍 AAD_LEN=0） | M6 ST_CTL_DROP（数据继续入存转、包尾整包丢弃） | ②-3 不支持 0 AAD；不产生 Tag〔TC-AAD-2〕 |
| E4 | verify_fail | **M6**（M5 o_tag_match_valid && !match，DEC） | concl=0 整包丢弃 + o_verify_fail 脉冲+粘滞（粘滞 W1C 归 M8/M10） | 验证失败不出明文〔答 2.2/TC-VER-1〕 |
| E5 | sid_invalid | **M6**（SOP 拍 SID≥N，U-4 条件化仅 N<4 生效） | ST_CTL_DROP | N=4 恒 0 |
| E6 | upstream err | **M7**（TUSER.err=1 入口，o_err_upstream + E1 双重报错〔D-8〕） | M7 ST_IN_REJ | M6 ST_CTL_REJ 防御纵深 |

## 4. R-M6-1（重要，独立于作者归属）：D-12「聚合 100G+」与 M5 现实现的结构性差距

**实测结构（ghash_core.sv 现状，R-M5-1=B 维持不改）**：
1. `w_gap` 为**模块级**单计数器（:166/:310/:629-634）：窗口发射 `w_win_issue` 要求 `w_gap==0` ⇒ **全模块 1 窗/3 拍**，聚合上限 4 块/3 拍 ≈ 34Gbps/方向——与流数无关，多流交错**无法**突破；
2. M5 包级 FSM 单包在途（`w_pkt_sid_r`/`w_y_acc` 单份，ST_GH_* 链锁包）；M4 亦单包（`i_pkt_start` 仅 ST_CTR_IDLE 采样）⇒ 换流粒度至多=**包边界**（窗口组级交错进不去）。

**填充论证（窗口级交错的正确性部分，可复用）**：Y' 递推经 S1→S2→S3 回环恰 3 级；同流相邻窗口发射间隔=**恰好 3 拍**时，前窗 Y' 于 edge(e+3) 落入共享 `w_y_acc`，后窗折叠（S1 输入）恰取到本流 Y'——3 流 stride-3 轮转（A,B,C,A,B,C…）可把乘法流水填满至 4 块/拍，聚合 100G+；4 流直排（A,B,C,D）会使共享 y_acc 被他流覆盖（e'=e+4 时取到 B 的 Y'）⇒ **调度必须 stride-3，第 4 流只在前三流空窗时轮入**。
**差距根因**：该填充要求发射间隔约束从「模块级 II=3」放开为「同流 II=3、跨流可 1 窗/拍」——属 **M5 改动**，触红线「M5 不改（R-M5-1=B 维持现状）」。
**建议**：提请设计门二选一：(a) M5 最小改动（w_gap 按 sid 分组/删除模块级节流，正确性由 stride-3 调度保证）解锁 100G+；(b) 维持 M5，接受聚合 ≈34Gbps/方向（=单流口径），走判据变更登记。**M6 侧调度器两种情形同构**（per-stream stride-3 窗口组轮转，换流不破坏包内原子性），不受影响。

## 5. 其余设计要点（供唯一作者）

- J0 插槽（R-6①）：`i_j0_valid` **电平保持直至被注入**；M3 契约=同拍数据优先、J0 顺延；M6 观测注入=非数据接收拍（o_enc_blk_adv=0 或 valid=0）出现即注入完成，随后拉低；J0 结果回收 o_j0_enc/o_j0_valid/o_j0_sid 建议**顶层直连 M5 i_j0_***（M5 端口镜像，不经 M6 转发）。
- E_K(J0) 空闲槽存在性〔§3.4〕：AAD≥1B（②-3）⇒ 首拍必有 AAD 块不进 SM4 ⇒ 每包 SM4 槽位 ≥ 载荷块+1，首拍即有空槽。
- 尾拍挂起：ENC 的 res TLAST 拍须等 M5 Tag（o_tag_valid）就绪、DEC 须等比对——尾拍进 1 深保持寄存，FLUSH→TAG/CMP 态等待（数据不丢；解密 Tag 迟到=U-A 语义〔D-2026-12-07-1〕）。
- 载荷 0 字节包（PKT_LEN==AAD_LEN）边界无需求覆盖：M4 需 1 拍 dummy `i_blk_adv&&i_blk_last` 释放（否则滞留 ST_CTR_RUN 死锁），res 侧建议出 0 字节尾拍+concl——登记未决（R-M6-2，需求/验证裁定）。
- M5 i_blk_data 位序歧义：ghash_core.sv 头注释「[0*128 +: 128]=块 0」与其重装逻辑 `(3-m)*128` 读块 m 不一致（自洽于其 golden 模型，但集成位序须与小孙对表）——集成核对项。

---
*记录：xiaoliu（RTL 设计）｜2026-12-07｜停笔原因=并发作者占用 M6 文件（不毁他人工作）；RTL/自审清单待唯一作者指定后交付。*
