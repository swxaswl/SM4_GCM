# M5 `ghash_core` RTL 自审清单（R-M5-1，2026-12-07）

> 任务：M5 ghash_core（GHASH/GF(2^128)）编码 + R-M2-3 补排（H 供给/H 幂预计算归属）。
> 依据：doc/microarch_v0.3.md §2 M5/§4/§5/§6；doc/naming_dictionary.md v1.2；
> PROJECT_RULES §3/§4；D-2026-12-04-7/8、R-6 方案①、R-M2-3、lessons_learned 2026-12-07-2。
> 交付：`rtl/ghash_core/ghash_core.sv`（新）；`rtl/sm4_key_exp/sm4_key_exp.sv`（R-M2-3 补口最小改动）；
> `scripts/m5_gf_check.py`、`scripts/remote_m5_check.py`、`scripts/remote_vlogan_check_m5.py`、
> `scripts/verify_vlogan_m5_log.py`；sim/filelist 增 M5 条目。

## 0. 结论摘要

| 项 | 结论 |
|---|---|
| vlogan 编译 | **error=0**（设计项 0；日志仅 VCS 横幅文本与工具环境告警 LNX_OS_VERUN，见证据 E1） |
| verilator lint | **M5：UNDRIVEN=0 / UNUSED=0 / %Warning=0；M2：同 0**（`--lint-only -sv -Wall`，证据 E2） |
| 数值核对（≥3 条向量） | **PASS**：GCM-D01/D03/D04/D05 共 4 条，H/GHASH_Y 逐块全等；窗口公式同结果；双实现互证 2006 组 0 差异（证据 E3） |
| 3 级流水 | S1 乘法（w_s1_pp_*）→ S2 约减（w_s2_red）→ S3 累加（w_y_acc）**逐级寄存**，P1 链不合并 |
| 接口时序契约 | 与 M3/M4 推进式 4 块/拍语义对齐（i_blk_adv/4×128b/i_blk_valid）；E_K(J0) 对齐 M3 o_j0_*；新增 o_blk_ready 节流口（理由见 §4） |
| 遗留风险 | **R-M5-1（重要）**：Y 链递推经 3 级回环 ⇒ 单链窗口发射 II=3（4 块/3 拍），与微架构 §4.3「吞吐无损（每拍出 1 个 Y'）」口径不符——冻结结构固有约束，**提请设计门/经理裁决**（选项见 §7） |

## 1. 六维自审（微架构 §6 M5 行）

| 维 | 核对内容 | 结论 |
|---|---|---|
| 接口 | 4 块 valid 掩码（i_blk_valid 4b，缺席 lane 乘法器输入置 0〔§4.2〕）、phase 编码（PHASE_AAD/DATA/LEN 完整，o_phase 观测输出）；端口与微架构 §2 M5 I/O 行对应：i_blk(4×128b)/i_blk_valid/i_y_init/o_y_acc/o_tag_calc/i_tag_exp/o_tag_match 全具备；i_h_pow 输入行按任务默认归属改为 i_h_we/i_h_wdata/i_h_sid + 内部预计算（§5）；新增 o_blk_ready/o_phase/o_tag_valid/o_tag_match_valid（可观测/节流，理由 §4/§5） | ✅ 通过 |
| 位宽 | 4×128b 窗口、y_acc 128b、H 幂 4×128b×4 流、TUSER 48b 位段 [0]SOP/[1]err/[3:2]SID/[39:4]PKT_LEN 36b 字节粒度〔D-7〕/[47:40]AAD_LEN 8b（≤255B〔D-7〕）；长度块 {aad_bits[63:0],payload_bits[63:0]} | ✅ 通过 |
| 复位 | rst_data_n 异步低有效+同步释放（释放点 M1/M9）；每包 Y=0 语义=w_y_acc 于 SOP 按 i_y_init 初始化（集成侧接 0，非整复位）；流水/组装/Tag 寄存全复位；H 幂表复位 0 且 w_h_ready=0（未预计算流不接收包） | ✅ 通过 |
| CDC | 本模块纯 clk_data 域；i_h_*（M2 域内）、i_j0_*（M3 域内）、i_tuser（M6/M7 域内）均落地后信号；§5 CDC 落点表无 M5 项；无绕过 M9 的跨域连线 | ✅ 通过 |
| 可综合性 | GF 乘法=纯 AND/XOR 阵列（禁原语〔②-13〕、不可映射 DSP〔§4.1〕）；无 delay/系统任务；always_comb 赋值全覆盖、always_ff 非阻塞；无 latch；3 级流水可综合（逐级寄存）；行为级 for 静态展开 | ✅ 通过（附 lint 实测 E2，按 lessons_learned 2026-12-07-2 前置） |
| 命名维 | 见 §6（词典 v1.2 + 追加行建议） | ✅ 通过（附追加行建议待裁决） |

## 2. 数值核对记录（自建 GF 参考模型，≥3 条向量）

参考模型：`scripts/m5_gf_check.py`（位序=NIST SP 800-38D：块向量 bit[127-i]=x^i 系数；约减 x^128=x^7+x^2+x+1）。
基准：`tools/golden/vectors/gcm_vectors_v0.txt` 的 H/GHASH_Y（GmSSL 3.2.0 交叉校验产物，mismatch=0；
本地为 E-SafeNet 密文，**数值核对在服务器明文侧执行**，`scripts/remote_m5_check.py` 上传运行）。

| 检查 | 内容 | 结果 |
|---|---|---|
| C1 乘法器双实现互证 | Mastrovito 列 XOR+约减（RTL 同构）vs 串行移位法（NIST Alg.1 语义），随机 2000 组 + 边界 6 组 | **mismatch=0 / 2006** |
| C2 GHASH_Y 逐块比对 | GCM-D01（H=2677f46b…a22a，3 块）、GCM-D03（4 块）、GCM-D04（6 块）、GCM-D05（H=1e9634b7…82a3，4 块）：y_i=(y_{i-1}⊕X_i)·H 逐块与 golden GHASH_Y 全等 | **4/4 PASS** |
| C3 窗口公式比对 | Y'=(X1⊕Y)·H⁴⊕X2·H³⊕X3·H²⊕X4·H（尾窗右对齐变体：首有效 lane 取 H^k、缺席 lane 置 0）与串行链同结果；覆盖 4 向量整链 + 合成 n=1,2,3,5,6,7,8,11（含尾窗 1~3 块、多窗、单块窗） | **12/12 PASS** |

自审中发现并修正的模型/结构问题（留档）：
1. 首版约减丢弃二次折叠项（k≥249 时 x^(k-121)≥128 未再折叠）→ 与串行法差 1864/2006、golden 首字节差；改为自高向低完整折叠后全对。RTL S2 的双折叠平坦展开与修正后算法同构（含 k=254 的 k-126=128 特例项）；
2. 首版窗口功率表下标错位（H1..H4 偏移一格）→ C3 全 FAIL；修正为 H¹..H⁴=H,H·H,H²·H,H²·H²（微架构 §2 M2 ③ 同构）后全对。

> RTL 数值层面：参考模型与 RTL 乘法器/约减/窗口公式为**同一算法的两处独立实现**（模型=系数数组+向下折叠；RTL=Mastrovito 两半部分积+常量矩阵双折叠+右对齐窗口）；逐 bit 结构对应关系见 ghash_core.sv 头注释位序约定与 S2 注释。RTL 仿真比对由小孙 TB 承担（GHASH_Y/Tag 基准同源）。

## 3. 3 级流水结构（P1 链切断，逐级寄存——不得合并〔§4.3〕）

| 级 | 组合内容 | 寄存器 | 深度（估算） |
|---|---|---|---|
| S1 乘法 | 部分积 AND + 列 XOR 树（操作数 64b 两半分别折叠）〔§4.3 S1〕 | w_s1_pp_lo/hi[0..3]（4 路×2×255b） | ~2 LUT6 层 |
| S2 约减 | 列合并 ⊕ + Mastrovito 矩阵约减（双折叠平坦 XOR，生成式循环展开） | w_s2_red[0..3]（4×128b） | ~2 LUT6 层 |
| S3 累加 | 4 路窗口结果 ⊕（Y 已于 S1 输入折叠进首有效 lane） | w_y_acc（128b） | ~1 层 |

- 窗口寄存 w_r0_blk（S1 输入边界=§4.3「S1 前切段/掩码/mux 输出即流水寄存边界」，P3 mux/拼接在此前切断）；
- Y 折叠点=S1 级输入（w_lane_a[m]=w_r0_blk[m]⊕(w_r0_fold[m]?w_y_acc:0)）：保证 Y 回环恰好 3 级寄存（w_y_acc→S1→S2→w_y_acc），窗口发射间隔 II=3（w_gap 计 2 拍）。

## 4. 与 M3/M4 接口时序契约对齐

| 契约点 | M3/M4 基准 | M5 落地 | 对齐结论 |
|---|---|---|---|
| 推进语义 | i_blk_adv「拍推进，1 拍=4 块」（M3/M4） | i_blk_adv 同语义；(i_blk_adv && o_blk_ready) 消费 1 拍 | ✅ 语义同构 |
| 块布局 | 4×128b，[0*128 +: 128]=块 0（M3 i_blk_data/M4 o_ctr_blocks） | 同 | ✅ |
| 尾拍掩码 | i_blk_valid 4b（M3）/o_ctr_valid 4b（M4） | i_blk_valid 4b（缺席 lane 输入置 0〔§4.2〕） | ✅ |
| E_K(J0) 回收 | M3 o_j0_enc/o_j0_valid/o_j0_sid（R-6 方案①，插槽回收） | i_j0_enc/i_j0_valid/i_j0_sid 按 sid 锁存 4 份（w_j0_enc[sid]），Tag 计算时按包 sid 取用 | ✅ 端口镜像、时序同契约（回收脉冲 1 拍、早于包尾到达） |
| 推进限速 | M3/M4 无反压（固定延迟流水） | **M5 新增 o_blk_ready**：Y 链递推回环 3 级 ⇒ 窗口 II=3，必须节流（微架构 §4.3「吞吐无损」未计递推回环，见 §7 R-M5-1） | ⚠ 差异点，已声明；M6/M7 弹性 FIFO 衔接 |

## 5. R-M2-3 归属与 M2 最小改动记录

- **归属判定**：微架构 §2 M2 ③ 对 H²~H⁴ 预计算列为「复用 M5 一路 GF 乘法器 / 专用小型乘法器【设计提案】」两可项（归属含糊）→ 按任务默认：**M5 内部预计算 H²~H⁴、H 经 M2 预留口供给并在 M2 补上实现**。与微架构无明确冲突（② H=SM4_K(0) 本就归 M2；③ 的乘法器位置本就是待裁决项）。
- **M5 侧**：i_h_we/i_h_wdata/i_h_sid → H 入 w_h_pow[sid][0]，串行小型 GF 乘法器（128 拍/次）依次算 H²=H·H、H³=H²·H、H⁴=H²·H²（微架构 ③ 备选「专用小型乘法器」落地；不用 4 路数据乘法器的原因：换钥期间其他包在途、数据路无空闲保证，且 3 级流水红线不动）。~384 拍/换钥，w_h_ready[sid] 门控收包。
- **M2 侧（最小改动，不动存储/装载结构）**：
  1. 新增 ST_KEY_H_CALC（EXPAND→H_CALC→LOAD→COMMIT）：SM4(0) 32 拍迭代（复用口 B 读通道读 RK[i]，读延迟 1 拍对齐；新增加密轮 L 变换函数 sm4_lmat_enc，S 盒复用），输出变换 R=(X35,X34,X33,X32) → o_h_wdata；
  2. o_h_we/o_h_wdata 由恒 0 改为 1 拍脉冲输出；**新增 o_h_sid**（预留口组补齐属性：4 流 H 归属必需，微架构 I/O 行 w_h_* 未含 sid 属遗漏）；
  3. COMMIT 增加 w_h_wait_cnt（载 512>384 拍）固定等待——M5 H 幂预计算完成前不翻 bank，**无新握手端口**；换钥低频、吞吐无关〔T-L7 口径〕。
  4. 回归：M2 vlogan error=0、verilator UNDRIVEN=0/UNUSED=0/WARNING=0（证据 E2）。

## 6. 命名维（词典 v1.2）

- 端口：i_/o_ 前缀、成组对齐（i_h_*、i_j0_*、i_tag_*、o_tag_*、i_blk_*）；状态常量 ST_ 前缀名取微架构原文（ST_GH_IDLE/AAD/DATA/LEN/FINAL + ST_GH_REJ〔err 包拒收，语义对齐 M6 ST_CTL_REJ〕、ST_H_IDLE/SQ/CU/QR）；常量大写（GF_XTIME_R、PHASE_*）。
- 词根合规：blk/adv/valid/ready/tuser/sid/j0/enc/tag/init/last/len/sop/err/sbox/lmat/h 等均在表内或为表内特例（h 仅限 i_h_*/w_h_* 语境 ✓）；微架构 I/O 行名照录：i_y_init/o_y_acc（y）、i_tag_exp（exp）、o_phase（phase）。
- **建议追加行 5（待裁决，同 M2/M3 先例 D-2026-12-07-5/6/7 模式）**：`y` = GHASH 累加值 Y（GCM 标准记号，限 w_y_*/i_y_*/o_y_* 语境）；`exp` = 期望 Tag（expect）；`phase` = 相位；`tlast` = AXI-S TLAST 本名（同 tuser）；`pp` = 部分积（partial product）；`red` = 约减（reduce）；`mult` = 乘法器；`win` = 窗口；`asm` = 窗口组装；`rep` = 块重装；`gap` = 发射间隔；`xtime` = GF(2) 域 x·1 步；`r0/s1/s2/s3` = 流水级寄存编号（stage 词根派生）。裁决前不返工（风格一致、望文生义）。

## 7. 风险与未决项

| # | 项 | 说明 | 建议 | 状态 |
|---|---|---|---|---|
| R-M5-1 | **Y 链递推 vs 吞吐口径（重要）** | 窗口公式 Y'=(X1⊕Y)H⁴⊕… 的 Y 递推经 S1→S2→S3 回环 3 级寄存 ⇒ 单 GHASH 链窗口发射 II=3（4 块/3 拍 ≈ 34Gbps/链）；微架构 §4.3「吞吐无损（每拍出 1 个 Y'）」未计递推回环，4 路乘法器×3 级流水冻结结构下单链不可 II=1（递推项 Y·H⁴ 若不折叠需第 5 路乘法器，且折叠/不折叠均受回环延迟约束）。当前实现=正确性优先 + o_blk_ready 节流 | 选项 A：3 窗展开（幂表扩 H⁵~H¹²、13 乘积/3 拍，需 ≥5 路乘法器等效）恢复 4 块/拍单链；选项 B：多流交错（≥3 流并发时聚合可满线速，需多包上下文+M6 调度）；选项 C：维持现状（M6 限速+M7 弹性 FIFO，单流吞吐降级） | **提请设计门裁决** |
| R-M5-2 | 字节重装组合深度 | 64B/拍段感知重装（含段界拆块/零填充）位于 S1 前 P3 域，估算 5~7 级组合 | 由小涛实现门评估 WNS；必要时重装输出加一级寄存（不触 3 级流水红线） | 待实现门 |
| R-M5-3 | 命名追加行 5（§6） | y/exp/phase/tlast 等为微架构 I/O 行名或内部缩写 | 走词典修订+decision_log 裁决 | 待裁决 |
| R-M5-4 | i_tag_exp 迟到边界 | 比对契约=calc/exp 双就绪后 1~2 拍出比对脉冲；若期望 Tag 迟于下一包 Tag 计算，单包上下文下 o_tag_calc 会被覆盖 | M6/M7 保证顺序（M7 Tag FIFO 深 8 + 存转等待〔U-2/U-3 已确认语义〕）；集成联调验证 | 待集成验证 |
| R-M2-3 | **关闭**：H 供给已实现（本任务补排） | H=SM4_K(0) 经 o_h_* 供 M5，H²~H⁴ 归 M5 内部预计算（§5） | — | ✅ 关闭（D-2026-12-07-8 后续登记） |

## 8. 证据索引

- **E1 vlogan**：`scripts/remote_vlogan_check_m5.py`（10.10.30.100，VCS V-2023.12-SP1）→ `sim/vlogan_m5/vlogan_m5.log`：
  vlogan exit=0；grep error 唯一命中=横幅文本「The error message report included…」（第 7 行，`scripts/verify_vlogan_m5_log.py` 复核）；grep warning 唯一命中=Warning-[LNX_OS_VERUN]（工具环境告警，非设计项）→ **设计 error=0、设计 warning=0**。
- **E2 lint**：verilator `--lint-only -sv -Wall --top-module ghash_core|sm4_key_exp` → `sim/vlogan_m5/lint_ghash_core.log`、`lint_sm4_key_exp.log`：M5 UNDRIVEN=0/UNUSED=0/%Warning=0；M2 UNDRIVEN=0/UNUSED=0/%Warning=0。
- **E3 数值**：`scripts/remote_m5_check.py` 执行输出（2026-12-07）：C1 2006 cases mismatch=0；C2 GCM-D01/D03/D04/D05 chain_match=PASS；C3 窗口公式 12/12 PASS；RESULT: PASS (fail=0)。
- 修复史（同任务内）：约减二次折叠缺失、窗口功率表下标错位（§2 留档）；remote 脚本引号/环境加载问题 2 次内解决（bash -lc + source /opt/tools/synopsys/env.sh，沿 M4 脚本约定）。

---

## 9. 缺陷修复记录（2026-12-07，BUG-M5-A/B/C/D，修复人：小豪）

> 依据：doc/m5_ghash_tb_regression_20261207.md 缺陷单（小孙提单）§2 + §6 修复记录（逐条 diff）。
> 范围：仅 `rtl/ghash_core/ghash_core.sv`；契约/接口/命名（词典 v1.4）/期望值/II=3 结构零触碰；TB/M2/M3/M6 零改动。
> 详细 diff 说明、修复后自证 log 路径与移交项（TB-DEC-EXP）见缺陷单 §6.1~§6.7（此处不重复）。

### 9.1 修复后自证结论（第 3 轮终态，2026-12-07 20:14，scripts/remote_ghash_m5_fix_selfproof.py）

| 项 | 判据 | 结果 | 证据 |
|---|---|---|---|
| vlogan 编译 | error=0 | ✅ VLOGAN_EXIT=0、Error-[=0（仅 LNX_OS_VERUN 环境提示） | 服务器 sim/vlogan_m5/vlogan_m5.log |
| verilator lint | UNDRIVEN=0/UNUSED=0/%Warning=0 | ✅ 全 0、VERILATOR_EXIT=0 | 服务器 sim/vlogan_m5/lint_ghash_core.log |
| +VEC_ONLY=D01/D04/D07 | mismatch=0（3 条向量） | ✅ 3/3 PASS (y_mism=0 tag_mism=0) | sim/logs/20261207_m5_fix/simv_fix_GCM-D0{1,4,7}.log |
| 全量 16 向量预检 | GHASH_Y/Tag 不一致=0 | ✅ 比对点=68、不一致=0；TC-GCM-1-REJ PASS | simv_fix_full.log |
| TC-GCM-1-DEC | mismatch=0 | ⚠️ 仅 DEC-EARLY FAIL＝TB 期望值表达式缺陷（TB-DEC-EXP，移交小孙，非 RTL） | simv_fix_full.log |

### 9.2 修复引出的结构性修正（自审补录）
1. **容量上界重立**：rep 批次 ≤6（原「≤5」注释不成立，R001 收口拍 5 字节块+长度块实证）；
   asm 组装 ≤9 = 无段尾残留 ≤3 + 单拍 rep ≤6（R002 反压死锁实证；9=3+6 为上界证明）；
   `w_asm_cnt` 3→4 位，阈值/循环/索引 4 位一致化（lint WIDTH 清零）。
2. **末窗语义分离**：`w_asm_last`=段尾标记（窗口不跨段，TB 窗口模型同构）与
   `w_asm_pkt_last`=包末块标记（末窗 Tag 触发）分立——原式混用导致 Tag 在首个段尾窗错窗提交
   （对齐 :565「末窗 S3 提交」语义；新增信号命名取词根 pkt/last，词典 v1.4 允许）。
3. **单拍收口族**：单拍包（SOP+TLAST 同拍）正常包直接 ST_GH_LEN、err 包直接回 IDLE——
   原式均需"下一拍"，分别死等无 Tag / 吞掉下一包（跨包串扰）。
4. **残留清零**：FINAL→IDLE 清 `w_len_emit_r`；IDLE SOP 拍长度块由 `v_len_blk` 现算
   （`w_len_blk` 为上包残留）；tlast 项 IDLE 只认本拍 `i_tlast`。

### 9.3 风险与移交
- **TB-DEC-EXP**（移交小孙）：tb_unit_ghash_core.sv:484/:504 期望值 `bytes_to_blk(v.ghash_y, v.ghash_y_n-1)`
  off 语义错误（字节偏移 vs 块下标，应为 `y_entry(...)`）；DEC-EARLY 因此 FAIL，RTL 比对路径经
  16 组迟到 DEC+/TAMPER/NONE 与脉冲时序证据判为正确。修复 TB 后 DEC 预期转 PASS。
- tb_unit_ghash_tag 联合链（M2/M3/M5）与 make regression 5 TB 全量回归由小孙复跑；
  R-M5-1 吞吐结构裁决、R-M5-4 迟到边界仍开放（原 §7 未决项不变）。

## 10. D-15 流级节流改造记录（2026-12-07，修复人：小豪，R-M6-1=A 用户裁决）

> 范围：**仅发射节流**（模块级→流级，解除 D-2026-12-07-12「M5 不改」限制的本项）；
> 冻结契约/位序/组装/三级流水/y_acc/S1~S3 **零触碰**；TB/M2/M3/M4/M6/M7 零改动。

### 10.0 最小 diff 逐行说明（仅 rtl/ghash_core/ghash_core.sv，+27/-9 行）
| # | 位置 | 改动 |
|---|---|---|
| 1 | 头注释 2 处 | 依据补 D-2026-12-07-15；Y 链契约段改「**同流** ≥3 拍（II=3）、**跨流不互锁**」 |
| 2 | 端口表 | 新增 `o_blk_ready_strm[STREAM_NUM-1:0]`（按 gcm_ctl.sv 预留名对接 `i_gh_strm_ready`） |
| 3 | 声明段 | `w_gap` 拆分：`w_win_gap[0:STREAM_NUM-1]` 流级发射间隔数组；`w_gap` 保留为当前流（w_pkt_sid_r）组合镜像（发射门共用 + TB 调试口 `u_dut.w_gap` 兼容 ⇒ **TB 零改动**） |
| 4 | 发射门 | 判定改用 `w_win_gap[w_pkt_sid_r]`（经 w_gap 镜像共用，即流级判定） |
| 5 | FF 复位/更新 | 间隔计数改 per-sid 循环：发射流置 2、各流独立递减 ⇒ 同流 II=3、跨流互不阻塞 |
| 6 | 新增组合块 | `o_blk_ready_strm[s] = (w_win_gap[s]==0)`（流级发射许可，M6 stride-3 调度用） |

### 10.1 改造后自证结论（scripts/remote_ghash_m5_stream_throttle.py + _fix.py，2026-12-07 21:1x）
| 项 | 判据 | 结果 | 证据 |
|---|---|---|---|
| vlogan 编译 | error=0 | ✅ VLOGAN_EXIT=0、Error=0（warning=1 仅 LNX_OS_VERUN 环境提示） | sim/logs/20261207_m5_stream_throttle/（服务器 vlogan_m5/） |
| verilator lint | UNDRIVEN=0/UNUSED=0/%Warning=0 | ✅ 全 0、EXIT=0 | 同上 lint_ghash_core.log |
| +VEC_ONLY=D01/D04/D07 | mismatch=0（不回退） | ✅ 3/3 PASS (y_mism=0 tag_mism=0) | simv_thr_GCM-D0{1,4,7}.log |
| 全量 16 向量预检 | 不一致=0 | ✅ 16/16 PASS；TC-GCM-1-DEC PASS（TB-DEC-EXP 修复后转绿）、TC-GCM-1-REJ PASS | simv_thr_full.log |
| 节流节奏（自证工具 MODE=1，单流基线） | 同流 II=3 强制 | ✅ 1 窗/3 拍（14 窗/40 拍、1.40 块/拍），折叠对齐 mismatch=0 | run_mode1.stdout |
| 节流节奏（MODE=2，3 流 stride-3 轮转） | 3 流交错每拍 4 块 | ✅ **40 窗/40 拍 = 每拍 4 块、空隙 0**；折叠恰取到本流 Y'（mismatch=0、stride3 违例 0）→ PASS | run_mode2.stdout |
| 反证（MODE=3，4 流直排） | §4 预言对齐破坏 | ✅ EXPECTED-FAIL-CONFIRMED：发射仍每拍 4 块但折叠取到他流 Y'（mismatch=30、stride3 违例 35）——印证「同流间隔须**恰** 3 拍、调度必须 stride-3」 | run_mode3.stdout |

> 自证工具：`sim/selfproof/tb_m5_stream_throttle_selfproof.sv`（非项目验证环境：无记分板/无参考模型，
> 不在 sim/filelist；观测真实发射门/流级间隔/y_acc 折叠时序，H 幂经真实 i_h_* 端口预计算）。
> 激励口径：拍接口为包级原子契约（TUSER 仅 SOP 采样），窗口级多流交错无法经拍接口驱动〔§4-2〕，
> 工具以拍间隙 force 组装缓冲恒满+流号轮转观测发射路径（发射门/间隔/流水/y_acc 为 DUT 真实逻辑）。

**残余空隙说明（验收口径）**：M5 内部发射路径已解锁每拍 4 块（MODE=2 证据）；端到端经拍接口的
窗口级交错仍受包级原子 FSM+单份组装约束〔M6 并发记录 §4-2〕，包边界交接残余空隙 ≈4 拍（FSM 收口
排空）。多流端到端满速需**多包上下文**（R-M5-1 选项 B「多包上下文」）——超出 D-15「仅节流逻辑」
授权，登记为后续变更候选（§10.2 P3）。

### 10.2 接口会签提案（上报经理/M6 作者，不擅定）
| # | 提案 | 说明 |
|---|---|---|
| P1 | `o_blk_ready_strm[STREAM_NUM-1:0]` 语义/位宽/极性会签 | 流级窗口发射许可（`w_win_gap[s]==0`）；已按 gcm_ctl.sv 预留名落地（裁决 a 口径），请 M6 侧确认 |
| P2 | 对齐契约文字化：M6 调度须保证「同流相邻窗口发射间隔**恰** 3 拍（不足则整段空槽，不得他流填入）」 | 共享 y_acc 对齐成立的充要条件〔§4 证明 + MODE=3 反证〕；M5 节流仅强制 ≥3，不能强制「恰」；间隔 >3 且期间他流发射 ⇒ 折叠取他流 Y' |
| P3 | 端到端多流窗口级交错立项裁决 | 需 M5 多包上下文（per-sid 组装/FSM/y 上下文）+ TUSER 每拍 SID 契约扩展（现仅 SOP 采样）——超出 D-15 授权，须设计门/用户裁决 |
| P4 | 命名词典追加行 7 候选：`strm`（流 stream）、`gap`（发射间隔） | `w_win_gap` 中 win 在表内；`w_gap` 沿用既有名（R-M5-3 候选）；`o_blk_ready_strm` 对齐 M6 预留名——建议一并裁决 |

### 10.3 缺陷/变更记录
- 变更单：**D-2026-12-07-15**（R-M6-1=A）→ 本节改造记录；功能行为对既有合法激励**零变化**（单包 FSM 下流级/模块级节流等价，回退风险=0，16 向量+DEC/REJ 全绿佐证）；无新增缺陷单。
- 自证工具开发缺陷 2 例（工具侧、非 RTL）：① VCS ICPD——TB 过程赋值写 always_ff 变量；② VCS 禁 force memory word（w_h_pow/w_asm_blk）。处置：H 改真实端口写入、y 种子改 scalar force/release、窗口内容留零（Y'=Y·H4 流相关链）；另修正暖机首拍漏计与种子边界期望值 2 处检查口径。按停滞规则 2 次失败后换机理，第 3 机理一次通过。

## 11. 交叉验证段（裁决人：小刘〔M6 RTL〕，2026-12-07；只裁决不改码）

**裁决：CONFIRMED_FIXED**（4 缺陷修复 + 3 附带边界修复均正确落地，无回归）。

| 裁决要点 | 结论 | RTL 实证（行号=ghash_core.sv 现行） |
|---|---|---|
| BUG-M5-A 块序 [m*128] | ✅ | :278 `i_blk_data[m*128 + (15-b)*8 +: 8]`，对齐契约「[0*128 +: 128]=块 0」，掩码低位=块 0 不变 |
| BUG-M5-B 提交递减 | ✅ | :574-579 IDLE-SOP 拍提交 `v_aad_left/v_data_left/v_carry/v_cnt/v_len_blk/w_rep_len_emit` 六项递减后值，SOP 拍字节不再二次切分 |
| BUG-M5-C 长度块门控/单拍包 | ✅ | :319-329 状态白名单（AAD/DATA/IDLE-SOP 非 err）+ `!w_len_emit_r` + IDLE 只认本拍 `i_tlast` + 发射值 `v_len_blk`；:583-585 单拍包直迁 ST_GH_LEN；:222 o_blk_ready 加 `!=ST_GH_LEN` 反压门；:564-565 单拍 err 直回 IDLE（REJ 不再吞下一包） |
| BUG-M5-D append-once 右补零 | ✅ | :286/:302 `v_carry << 8*(15-v_cnt)`：发射追加后 v_carry（:281/:298 先移入再判发射），满块移 0，尾块低位补零=byte0 高位端，对齐期望格式 §3.1 |
| 边界①容器扩 9 上界 | ✅ | rep≤6：64B 拍 ceil(a/16)+ceil(d/16)≤5 + 长度块 1；asm≤9=不可成窗残留≤3 + rep≤6；反压 :225 `≤5'd9`，写索引 `asm_cnt-rep_win_k+e ≤8`（同拍先弹后填）不溢出 [0:8]；asm=9≥4 必可成窗（:341-344 p==3 收口）⇒ 无死锁上界成立 |
| 边界②w_r0_last 语义 | ✅ | :687 取 `w_asm_pkt_last[win_k-1]`（包末块=长度块，:326 唯一置位点；长度块必为窗口末位），镜像链 rep→asm→r0→s1→s2→FINAL Tag 提交；段尾 `w_asm_last` 仅控窗口截断，语义分立正确 |
| 边界③单拍 err 收口 | ✅ | :561-567 SOP+TLAST 同拍直回 IDLE，多拍 err 走 REJ 吞至 TLAST（:595-596），REJ 拍 `w_beat_use=0` 不入 GHASH，无跨包串扰路径 |

**P1 接口对表（o_blk_ready_strm ↔ M6 i_gh_strm_ready）**：位宽 `STREAM_NUM-1:0`（=4b，pkg 参数同源）✅；极性 1=发射许可 ✅；M6 :604/:610 用法 `w_sched_ok && i_gh_strm_ready[w_cur_sid]` 与语义匹配 ✅。**出入 1 条（非阻塞）**：o_blk_ready_strm 仅含 Y 链间隔许可（`w_win_gap[s]==0`，:238），不含 h_ready/组装余量/FSM 态——M6 侧 `w_gh_rdy` 已 AND `i_gh_blk_ready`（=o_blk_ready）覆盖余量，且 `w_gh_grant` 排除 `w_cur_byp` 不绕过 M5，闭环成立；建议 ICD/词典明示该语义窄化，防止后续集成误读为全就绪。

**P2 契约一致性**：M5 强制「同流 ≥3」（发射置 2 独立递减，:698-703），「恰 3 + 缺窗勿填」由 M6 固定相位槽（w_slot==sid）+宁空勿填（:615-618）强制——与我 M6 调度假设一致；共享 y_acc 折叠正确性的充要条件（E-3 拍发射者必为同流）在 stride-3 固定槽下成立，M5 MODE=2 正证（40 窗/40 拍 mismatch=0）/MODE=3 反证（EXPECTED-FAIL）双向支撑。

**diff 最小性/契约零触碰**：改动仅 ghash_core.sv（§10 +27/-9 及 §6 修复）；位序/组装/三级流水 S1→S2→S3 逐级寄存（:708-725）未合并 ✅；TB/M2/M3/M6/M7 零改动 ✅。

**残余风险（不阻塞裁决）**：① per-sid gap 在单包上下文 FSM 下无多流实际生效路径（P3 开放项，回归风险=0）；② TB-DEC-EXP 已移交小孙，DEC-EARLY 转绿待 TB 修复后复核；③ tb_unit_ghash_tag 联合链/全量回归待小孙复跑确认。

---
*起草：xiaoliu（RTL 设计）｜2026-12-07｜R-M5-1 + R-M2-3 补排；§9 增补：xiaohao（缺陷修复）2026-12-07；§10 增补：xiaohao（D-15 流级节流改造）2026-12-07*
