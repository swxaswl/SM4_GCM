# SM4-GCM 架构/微架构框图 图说（TPL-004 交付物之三）

> **性质**：`doc/arch_top.drawio` 与 `doc/arch_microarch.drawio` 的框图说明与依据追溯（模板：doc/prompts.md TPL-004；起草：xiaosong（架构可视化），2026-12-04）。
> **输入基线**：`doc/microarch_v0.1.md`（框图信息主源）、`doc/icd_draft_v0.1.md`（v0.3 接口契约，IF-1~IF-10 / TUSER 位段）、`doc/decision_log.md`（D-2026-12-04-6 五项已签、D-2026-12-04-7 三项裁定，**AAD_LEN 8b / 上限 255B、PKT_LEN 36b 字节粒度、err=输入侧**）、`doc/SM4-GCM_需求卡_v0.1.md`（M1~M10 划分）。
> **红线**：框图信息与 ICD/微架构文档一致，不新增未定义接口、不改方案结构；差异一律进 §4「一致性与差异报告」，不自行改结构。

---

## 0. 绘图规范落实（两图通用）

| 规范项 | 落实 |
|---|---|
| 中轴对称 | 画布中轴 `X_center=500`；ENC/DEC 双列等宽（w=280，列间距 40，x=200..480 / 520..800）；GHASH 4 乘法器列对称分布（x=130/320/510/700，跨距中心 500）；FSM 7 态链跨距 105..895 中心 500 |
| 网格整除 | 全部坐标/尺寸为 10 的整数倍（FIFO 槽位 h=20 亦合规） |
| 正交走线 | 全部连线 `edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;`，拐点以 `Array as="points"` 显式锁定 |
| CDC/反馈走廊 | 跨域线只走隔离带内走廊 x=140/260/380/500/620/740/860（8 个 CDC 徽标间空隙）；错误反馈线（虚线）走 x=155/185/230 等阶梯差车道，不穿方框内部 |
| 配色（低饱和微渐变） | 接口/控制/读通路 `#dae8fc→#7ea6e0`；缓存/RAM/仲裁/状态机 `#e1d5e7→#b598c9`；执行/计算/写通路 `#fff2cc→#ffd966`；队列/FIFO `#d5e8d4→#97d077` |
| 文字 | 标题 `fontSize=12` 加粗、正文 `fontSize=11`；连线标签带白色底 `labelBackgroundColor=#ffffff` |
| 图元 ID | 语义化：`c_` 容器 / `n_` 模块 / `e_` 连线 / `n_c1~n_c8` CDC 徽标 |
| 图例 | 左上角（x=40, y=40），含配色域、线型、走廊约定 |

---

## 1. 图 1 `arch_top.drawio` —— 顶层架构图

### 1.1 容器（时钟域分区）

| ID | 框 | 依据 |
|---|---|---|
| c_cfg | clk_cfg (100MHz) 域 · 配置通路 | ICD §1 IF-8/IF-9（100M〔答 3.5〕）；microarch §1.1 |
| c_band | CDC 边界隔离带（含 C1~C8 徽标） | microarch §5 CDC 落点表（〔③-7〕裁决组合） |
| c_data | clk_data (200MHz) 域（512b@200M=102.4Gbps/向） | ICD §1 IF-9（200M〔答 3.1〕）；带宽核算 microarch §1.3〔①-2〕 |
| c_m1 | M1 sm4_gcm_top（顶层集成） | 需求卡 §3 M1；microarch §2 M1 |
| c_enc / c_dec | 加密/解密通路（各自独立实例 100G） | microarch §1.2（双工=方案 A【已签 D-2026-12-04-6】）；〔②-21〕全双工各自 100G |

### 1.2 模块框 M1~M10

| ID | 框 | 关键内容（图内标注） | 依据 |
|---|---|---|---|
| n_m2 | M2 sm4_key_exp（全核共享 1 套） | rk[0..31]、H=SM4_K(0)、H²~H⁴ 换钥空闲期计算 | microarch §2 M2、§1.3 共享资源表 |
| n_m6e/n_m6d | M6 gcm_ctl 包级 FSM | TUSER 切段（U-1）、旁路、Tag 比对 | microarch §2 M6；ICD §3（U-1 已签） |
| n_m4e/n_m4d | M4 gcm_ctr | J0={IV,1}、CTR 4 块/拍、超限 E1；DEC 侧独立 IV 计数组 | microarch §2 M4、§1.3（IV 计数器独立〔设计提案〕） |
| n_m3e/n_m3d | M3 sm4_enc_core ×4 | 32 级全展开 + key-mux；解密=rk 逆序〔标准〕 | microarch §2 M3、§3.2/§3.3 |
| n_m5e/n_m5d | M5 ghash_core | 4 路 Mastrovito、3 级流水 | microarch §4.1/§4.2/§4.3 |
| n_m7e_in/n_m7d_in | M7 输入侧 | skid(2)+弹性 FIFO(8) | microarch §2 M7 缓冲条目①② |
| n_m7e_out/n_m7d_out | M7 输出存转 | 双 bank ping-pong + Tag FIFO(4)/期望 Tag FIFO(8)；DEC 校验通过放行 | microarch §2 M7 缓冲条目③④；判据 TC-PKT-2/TC-VER-1 |
| n_ctx | 4 流上下文 ×4 | 密钥 128b+IV 96b+轮密钥+H 幂；双 bank 旧钥在途〔②-6〕 | microarch §1.3、§2 M2 |
| n_m10 | M10 err_obs | E1~E7 汇总、32b 回绕计数、ILA 预留 | microarch §2 M10；ICD §5〔②-4/②-5〕 |
| n_m8 | M8 axi_lite_regs | S_AXI-Lite 32b/12b、密钥/IV/CTRL/STATUS/ERR_FLAG/计数/debug | ICD §7 草表（**提案待签〔③-8〕**，图内已标注） |
| n_m9 | M9 cfg_cdc | 五类 CDC 结构 | microarch §2 M9、〔③-7〕裁决 |

### 1.3 端口框 IF-1~IF-10（与 ICD §1 逐一对应，不新增）

| ID | 端口 | 依据 |
|---|---|---|
| n_p_senc | IF-1 S_AXIS_ENC 512b（TKEEP/TSTRB/TLAST/TUSER 48b） | ICD §2.1；TUSER 位段见 §3（U-1/D-7 已签） |
| n_p_sdec | IF-2 S_AXIS_DEC 512b | ICD §2.1 |
| n_p_menc | IF-3 M_AXIS_ENC 512b 密文（Tag 不占线路字节） | ICD §2.2〔②-16〕 |
| n_p_tagout | IF-4 Tag 输出口 valid+ready+data 128b+sid 2b | ICD §2.3〔②-11〕+U-3 已签 |
| n_p_mdec | IF-5 M_AXIS_DEC 512b 明文（verify 失败不出明文） | ICD §2.4〔①-1 B〕〔答 2.2〕 |
| n_p_vfail | IF-6 o_verify_fail（脉冲 1 拍+粘滞） | ICD §2.4〔答 2.2〕 |
| n_p_tagin | IF-7 Tag 输入口 valid+ready+期望 Tag 128b+sid 2b | ICD §2.5（U-2/U-3 已签） |
| n_p_axi | IF-8 S_AXI_LITE 32b/12b | ICD §1 IF-8（位宽【AI 提案】照录不改） |
| n_p_clk | IF-9 i_clk_data/i_clk_cfg + IF-10 i_rst_n | ICD §4（红线：不改时钟/复位） |

### 1.4 CDC 徽标 C1~C8（隔离带内，与 microarch §5 落点表逐行对应）

| 徽标 | 跨域信号 | 同步结构〔③-7〕 | 图中连线 |
|---|---|---|---|
| n_c1 | 密钥 KEY 128b×4 | 多比特握手 req/ack+数据保持 | e_c12（M9→M2） |
| n_c2 | IV 初值 96b×4 | 多比特握手（可与 C1 合并帧） | e_c12 |
| n_c3 | MODE/CORE_EN 单比特 | 双 FF（包边界生效〔②-8〕） | e_c34e/e_c34d（M9→ENC/DEC 列） |
| n_c4 | 软复位 SOFT_RST | 异步断言+同步释放 | e_c34e/e_c34d |
| n_c5 | STATUS/ERR_FLAG 粘滞位 | 双 FF+影子寄存器 | e_c58（M10→M9） |
| n_c6 | 计数器组 32b | 握手快照（冻结读，TC-OBS-1 偏差=0） | e_c58 |
| n_c7 | E1~E6 错误脉冲 | 域内转粘滞位后走 C5（脉冲不直接跨域） | e_c58 |
| n_c8 | 换钥/包边界事件回执 | 域内状态入影子后走 C5 | e_c58 |

### 1.5 连线表（图 1）

| 边 ID | 语义 | 线型 | 依据 |
|---|---|---|---|
| e_axi_m8 | IF-8 → M8 | 实线 | ICD §1 IF-8 |
| e_m8_m9 | 寄存器读写侧带 M8→M9 | 实线 | microarch §2 M8/§5 |
| e_c12 | C1/C2：密钥+IV 多比特握手（cfg→data） | 虚线 | microarch §5 C1/C2 |
| e_c34e / e_c34d | C3 MODE 双 FF + C4 软复位（对称落 ENC/DEC 列 M6/M7） | 虚线 | microarch §5 C3/C4 |
| e_c58 | C5~C8 回读（data→cfg：状态影子/计数快照/事件回执） | 虚线 | microarch §5 C5~C8 |
| e_senc / e_sdec | IF-1/IF-2 输入流 → M7 输入侧 | 实线 | ICD §2.1 |
| e_menc / e_mdec | M7 输出存转 → IF-3/IF-5 | 实线 | ICD §2.2/§2.4 |
| e_tagout / e_tagin | Tag 出口（IF-4）/ 期望 Tag 入口（IF-7） | 实线 | ICD §2.3/§2.5（U-2/U-3） |
| e_vfail | verify_fail → IF-6 | 实线 | ICD §2.4〔答 2.2〕 |
| e_clk_cfg / e_clk_data | 时钟/复位分域派生 | 实线 | ICD §4（rst_cfg_n/rst_data_n 各域同步释放） |
| e_m2_ctx | M2 → 4 流上下文（rk/H 幂写入，换钥包边界生效） | 实线 | microarch §2 M2/§1.3〔②-6〕 |
| e_ctx_enc / e_ctx_dec | 上下文按 SID 选通 → ENC/DEC 列（M3 rk、M5 H 幂） | 实线 | microarch §2 M3/§4.2 |
| e_err_enc / e_err_dec | E1~E6 错误脉冲 → M10 | 虚线 | ICD §5；microarch §5 C7（图示为域内脉冲汇总） |

---

## 2. 图 2 `arch_microarch.drawio` —— 微架构图

### 2.1 A 带：SM4 全展开流水 + key-mux（microarch §3）

| ID | 框/线 | 依据 |
|---|---|---|
| n_blk_in / n_blk_out | 块输入 4×128b/拍 = 512b/拍 | 〔答 3.1〕；microarch §3.2 吞吐论证 |
| n_st1~n_st3 | 级 1 / 级 2~31 / 级 32：每级 1 轮（S盒→L→⊕rk）+ 128b 级间寄存 | microarch §2 M3、§3.1/§3.2 候选 A（全展开 32 级） |
| n_keymux | 每级 128b 4:1 key-mux（sid 2b 随块流转）≈128 LUT6/级；32 级×2 方向 ≈8k LUT（估算） | microarch §3.3（**跨包混流必须支持**；增量未入〔小涛 §1〕，风险 R-3） |
| n_rk | 轮密钥 rk[0..31]×4 流，M2 双 bank | microarch §2 M2（在途包按旧钥〔②-6〕） |
| n_j0 | J0 块注入 SM4 空闲槽 → E_K(J0)（方案一） | microarch §3.4（空闲槽存在性证明；备选=第 5 条流水，风险 R-6） |
| A 带容器注 | 4 条/方向 ×2=8 条；解密=轮密钥逆序的同一轮结构〔标准〕 | microarch §3.2 理由 4 |

### 2.2 B 带：GHASH 4 路 Mastrovito + 3 级流水（microarch §4）

| ID | 框/线 | 依据 |
|---|---|---|
| n_window | 4 块窗口公式 Y'=(X₁⊕Y)·H⁴ ⊕ X₂·H³ ⊕ X₃·H² ⊕ X₄·H（恰好 4 次乘法/拍/方向） | microarch §4.2（线性性推导；4 路=线速下限〔小涛 S3〕） |
| n_mx0~n_mx3 | 4 路 Mastrovito 位并行 GF 乘法器（纯 LUT 阵列，不可映射 DSP） | microarch §4.1（首选 Mastrovito，备选 Montgomery/Karatsuba 留档） |
| n_mx*_s0~s2 | 3 级流水：S1 部分积 AND+XOR / S2 XOR 树+GF 约减 / S3 ⊕y_acc | microarch §4.3（单级 ≤1.2ns；吸收 P3 串联深度〔小涛 §3.1 P3〕） |
| n_yacc | y_acc 累加寄存（每包 Y=0〔标准〕）；尾窗/段界暂存 ≤3 块 | microarch §2 M5 缓冲条目 |
| n_tag | Tag=GHASH_final ⊕ E_K(J0)（ENC 出 / DEC 比对） | 〔标准〕；microarch §2 M5 |
| H 幂来源 | H~H⁴ 由 M2 预计算、按 SID 选通（两方向共享） | microarch §4.2、§1.3 |

### 2.3 C 带：包控 FSM 阶段 + FIFO 位置（microarch §2 M6/§2 M7）

| ID | 框/线 | 依据 |
|---|---|---|
| n_s0~n_s6 | ST_CTL_IDLE→SOP→AAD→PAYLOAD→FLUSH→TAG/CMP→DONE→IDLE | microarch §2 M6 状态机行（状态名 ST_ 前缀〔规则 §3〕） |
| n_s1 注 | SOP 拍采样 TUSER 48b（SID/err/AAD_LEN/PKT_LEN） | ICD §3（U-1/D-7 已签）；microarch §2 M6 |
| n_s5 注 | ENC 发射 Tag / DEC 等期望 Tag 比对 | microarch §2 M6③；ICD §2.5 |
| n_drop | ST_CTL_DROP：吞包至 TLAST、清缓冲、报错 E1~E6 | microarch §2 M6 异常路径〔②-7〕 |
| n_byp | ST_CTL_BYP：原文直出、不出 Tag、err 不拉高 | 〔②-8 答〕；microarch §2 M6④ |
| n_ctx2 | 包上下文 ×2/方向（当前包+旧钥在途包） | microarch §2 M6 缓冲条目 |
| e_c_d1~d3 | 错误分支虚线：E2/E6（PAYLOAD）、E3/E5（SOP）、E4（TAG/CMP） | ICD §5 E1~E6；microarch §2 M6 异常路径 |
| e_c_byp | 旁路分支虚线（CTRL.MODE=1，包边界采样生效） | 〔②-8〕；microarch §2 M6④ |
| n_f0 | 输入 skid 2 级 | microarch §2 M7 缓冲① |
| n_f1 | 输入弹性 FIFO 深度 8（吸收反压毛刺/时序切级） | microarch §2 M7 缓冲②（估算〔本文推算〕） |
| n_f2 | ENC Tag FIFO 深度 4（防 Tag 口反压阻塞主流水） | microarch §2 M7 缓冲④ |
| n_f3 | DEC 期望 Tag FIFO 深度 8（Tag 可早到/迟到） | microarch §2 M7 缓冲④；ICD §7 一致性表 IF-7 |
| n_f4 | 输出存转 bank×2（PKT_BUF_DEPTH 参数化，默认 2^14B/bank） | microarch §2 M7 缓冲③；判据 TC-PKT-2/TC-VER-1（风险 R-2） |

---

## 3. 一致性与差异报告（**不自行改结构，只报告**）

| # | 发现 | 处理 |
|---|---|---|
| D1 | **TUSER 位宽表述不一致**：microarch §2 M6/§6 自审表写「TUSER 40b」，但同表位域写 [47:40]AAD_LEN（即 48b），ICD §3 明确「TUSER 总宽 48b 不变」 | 框图按 **ICD §3 = 48b** 绘制（D-2026-12-04-7 已签：AAD_LEN [47:40] 8b）。microarch 文本「40b」疑为笔误，提请 xiaoliu 勘误登记，不改微架构结构 |
| D2 | 任务书「Tag 独立口×4」vs ICD 实际 2 个 Tag 口（IF-4 出 / IF-7 入），每口 4 信号（valid/ready/data 128b/sid 2b） | 按 ICD【已签 U-2/U-3】绘 2 个 Tag 口，每口标注 4 信号；若「×4」确指 4 个物理 Tag 口，须 ICD 变更登记后重绘 |
| D3 | PKT_LEN 位宽：microarch §7 一致性表仍列「36b vs 32b 待用户裁定」，但 D-2026-12-04-7 已裁 36b 字节粒度（ICD v0.3 已签） | 框图按 **D-7 = 36b 字节粒度**；microarch 该行待同步关闭 |
| D4 | E1 超限类含「AAD>255B 报错拒包」归并（ICD §5 E1，D-7） | 框图 M6 错误分支标注与 ICD §5 一致（E3 仅 0 字节 AAD；>255B 归 E1） |
| D5 | M3 描述「单条 lane，实例化 8 条」与图中「×4 条/方向」 | 一致（8=4×2 方向），图内注明 |

---

## 4. 自检结论

1. **XML 良构**：两文件均通过 `xml.etree.ElementTree` 解析验证，`<mxfile>` 完整包裹，UTF-8 编码，draw.io 可直接打开。
2. **坐标整除**：生成脚本（`tools/gen_arch_top.py` / `tools/gen_arch_micro.py`）硬约束 10 的整数倍（FIFO 槽 h=20 合规）。
3. **对称性**：ENC/DEC 双列镜像（等宽等距）；GHASH 4 路列、FSM 状态链、CDC 徽标行跨距中心均落 X=500；无单侧悬空。
4. **走线**：全部正交折线；1 对多分发（n_window→4 乘法器）经显式拐点锁定；错误/回读虚线走阶梯车道（y=958/962/966、x=155/185/230）不穿框；跨域线只经 CDC 隔离带走廊。
5. **文字**：所有图元 `whiteSpace=wrap` + 左右 8px 内边距；长文本拆行，未见溢出风险（最长行 <24 汉字）。
6. **ID 唯一**：72（图 1）+97（图 2）个图元 ID 语义化且唯一（`c_/n_/e_` 前缀）。
7. **接口零新增**：端口框与 ICD §1 IF-1~IF-10 一一对应；未定义信号（如 RTL 级命名）不出现在框图。

---

## 5. 风险与未决项

| # | 项 | 说明 | 建议 |
|---|---|---|---|
| 1 | TUSER 40b/48b 表述矛盾（§3 D1） | 微架构文本内部不一致 | 请 xiaoliu 勘误（40b→48b）；框图无需改 |
| 2 | 「Tag 独立口×4」语义（§3 D2） | 任务书与 ICD 端口数可能口径不同 | 请经理确认口径；若需 4 物理口，走 ICD 变更登记 |
| 3 | 寄存器映射草表未签〔③-8〕 | 图 1 M8 内容按草表描述并已标「提案待签」 | 设计门签字后复核 M8 框内容 |
| 4 | E_K(J0) 方案一/二（R-6）、key-mux 资源增量（R-3）、PKT_BUF_DEPTH 降级策略（R-2） | 均为 microarch §8 待裁决项，框图按方案一/推荐值绘制 | 设计门裁决后如改结构则重绘对应局部 |
| 5 | 器件暂定 xcu250-2L-e（R-8） | 不影响框图 | 定版后无需重绘 |

---

*起草：xiaosong（架构可视化）｜2026-12-04｜交付物：doc/arch_top.drawio、doc/arch_microarch.drawio、doc/arch_diagram_notes.md；生成脚本 tools/gen_arch_top.py、tools/gen_arch_micro.py（可复现）。*
