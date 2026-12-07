# M7 `gcm_axis_if` RTL 自审清单（六维 + 命名维，PROJECT_RULES §5.2）与 ICD 核对表

> 日期：2026-12-07；自审人：小豪（RTL 设计）；lint 实测前置〔lessons_learned 2026-12-07-2〕。
> 范围：rtl/gcm_axis_if/gcm_axis_if.sv（M7 全量：段 1 输入侧 + 段 2 输出存转缓冲）。
> 依据：doc/microarch_v0.3.md §2 M7（含 §6 M7 行）、doc/icd_draft_v0.1.md v0.4、
> doc/naming_dictionary.md v1.2、风格基线 M4/M2/M3；判据 TC-PKT-2/TC-VER-1 零放宽〔D-2026-12-04-8〕。
> 结论标记：**通过** / 不通过（本次六维+命名维**无不通过项**）。

## 0. lint/编译实测（前置证据，2026-12-07 服务器 10.10.30.100）

| 项 | 命令 | 结果 |
|---|---|---|
| vlogan 编译 | `vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl ../rtl/sm4_gcm_pkg.sv ../rtl/gcm_axis_if/gcm_axis_if.sv`（scripts/remote_vlogan_check_m7.py） | **VLOGAN_EXIT=0、error=0**；Warning 仅 LNX_OS_VERUN（工具环境提示，非 RTL） |
| verilator lint | `verilator --lint-only -sv -Wall --top-module gcm_axis_if -I../rtl`（Makefile lint 同款） | **VERILATOR_EXIT=0、%Warning=0（0 报警）、UNDRIVEN=0、UNUSED=0** |
| 服务器产物 | sim/vlogan_m7/vlogan_m7.log、sim/vlogan_m7/lint_m7.log | 见附录 A |

## 1. 维度①：接口维 —— **通过**

- S/M_AXIS/Tag 口全信号与 ICD §2 逐信号一致（位宽、方向；见 §5 ICD 逐接口核对表）；
  TID/TDEST 不引出〔③-5〕；TUSER 48b〔ICD §3〕。
- **valid 不依赖 ready**〔规则 §4.5〕：o_m_axis_*_tvalid=输出寄存（仅随 issue/ready 腾挪更新，
  不组合依赖 i_m_axis_*_tready）；o_core_*_valid=FIFO 计数导出；o_tag_enc_valid/o_tag_dec_ready/
  o_exp_tag_dec_valid 均为 FIFO 计数导出；o_s_axis_*_tready=(skid 计数<深度)||pop，不依赖 tvalid。
- **反压不吞数据**〔规则 §4.5〕：任何停顿只回压 ready；skid(2)+弹性 FIFO(8)+存转缓冲逐级吸收。
- 对内接口（M6）按微架构 §2 M6 输入口径逐项对应（i_sop/i_tlast/i_tuser/i_pkt_byte_cnt）；
  新增 i_res_*_sid（结果流 TLAST 拍 SID，描述符用）——内部接口提案，随 M6 对齐（§6 遗留项）。
- IF-6 o_verify_fail 归 M6〔微架构 §7 IF-6〕，不入 M7（核对表记明）。

## 2. 维度②：位宽维 —— **通过**

- TDATA 512b、TKEEP/TSTRB 64b、TUSER 48b（SOP[0]/err[1]/SID[3:2]/PKT_LEN[39:4] 36b/
  AAD_LEN[47:40] 8b〔ICD §3 已签〕）、Tag 128b、SID 2b〔U-4〕、字节计数 36b、
  存转地址 10b（1024×64B=64KB〔D-8〕）、扩展指针 11b（0..1024 无歧义区分空/满）。
- 位宽显式：所有信号/参数显式位宽；比较/加减经 $bits 尺寸转换或等值判断消除隐式扩展
  （verilator WIDTH 报警=0）。
- 描述符 ENC 189b={tag 128,byp 1,concl 1,sid 2,字节数 36,字数 11,起址 10}；DEC 61b 同构无 tag。
  「字数」为微架构描述符字段的落地补位（拍数权威值，字节数供尾拍掩码/TUSER），无契约影响。

## 3. 维度③：复位维 —— **通过**

- 全部状态机/指针/计数/FIFO 计数寄存：rst_data_n 异步低有效复位 + i_soft_rst 同步清零
  （C4 软复位〔微架构 §5〕，M9 落地同步释放）。
- **RAM 内容不复位**（BRAM 推断保持），复位=指针归零+FSM 回位→逻辑清空，
  在途数据永不出现在输出（R3.4 验收判据结构性成立：复位后 rd_ptr=wr_ptr、描述符 FIFO 空、
  M_AXIS valid=0）。
- 复位后 FSM 全部回 ST_IN_IDLE / ST_OUT_IDLE，case 带 default 非法态自恢复〔规则 §4.3〕。

## 4. 维度④：CDC 维 —— **通过**

- 本模块**纯 clk_data 单域**：S/M_AXIS、Tag 口、M6 接口、存转 RAM 全部 clk_data；
  i_soft_rst 为 M9 同步释放后的 clk_data 域信号〔③-7〕；模块内无跨域结构、无异步复位释放风险
  （释放点在 M1/M9〔微架构 §5〕）。CDC/RDC 清单零新增。

## 5. 维度⑤：可综合性维 —— **通过**

- 仅 always_ff/always_comb/assign/function automatic；无原语〔②-13〕、无仿真延迟/initial/
  force；case 全带 default；无锁存（组合输出全赋值）。
- **行为级推断**：存转数据 RAM=标准双口写读模板（写口 always_ff 写、读口 always_ff 同步读
  +读使能→输出寄存），推断 TDP BRAM 512b×1024/方向；skid/FIFO/描述符/Tag FIFO 小深度全 FF
  （推断口径与资源估算 v0.4 §2 一致：15~16 BRAM36/方向）。
- f_keep_bytes/f_tail_keep 为纯组合 automatic 函数（自带循环变量，无共享变量竞态）。
- 资源/时序预估落点与 doc/resource_timing_estimate_v0.4.md D2/D3 行一致（约 +30~32 BRAM36、
  控制逻辑约 +3k LUT/FF 量级〔估算〕；200MHz 收敛交小涛）。

## 6. 维度⑥：命名维（对照 naming_dictionary.md v1.2）—— **通过**（附词根增补建议）

- 模块名 gcm_axis_if（§2 模块命名表）✓；文件 rtl/gcm_axis_if/gcm_axis_if.sv 一文件一模块 ✓；
- 前缀 i_/o_/w_、ST_ 状态常量、localparam 大写、rst_data_n/_n 后缀 ✓；
- **无单/双字母无语义名**（初版输出寄存曾用 w_m_*，已改 w_m_axis_*；_q 后缀按 §3
  「暂不使用」口径去除）✓；无拼音、无驼峰混拼 ✓；valid/ready 全拼 ✓；
- 状态名：ST_IN_IDLE/ST_IN_DATA/ST_IN_REJ（rej 已入表）、ST_OUT_IDLE/FILL/CHECK/DRAIN/
  DISCARD（**照微架构 §2 M7 状态机原文**，非自造）✓；
- 词根使用自查：表内=sid/pkt/blk/enc/dec/err/len/cnt/wr/rd/start/last/valid/ready/sop/
  byp/drop/rej/ack/req/tuser/aad/addr/num/idx/sel/load/bank 等；**表外新词根按下表提请入表**
  （同 M2/M3 交付先例〔D-2026-12-07-5/6/7〕：先入表再使用，追加行 5 走词典修订+decision_log）。

### 6.1 词根增补建议（追加行 5 候选；全拼、无缩写杜撰）

| 建议词根 | 含义 | 使用处 | 说明 |
|---|---|---|---|
| axis | AXI-Stream（接口对象） | 模块名 gcm_axis_if（词典 §2 既有）、w_m_axis_* | 词典 §2 已用未入表，本次补登记 |
| skid | skid 缓冲 | w_skid_*（输入侧 skid 2 级） | 微架构 §2 M7 用语 |
| fifo | FIFO | w_fifo_*/w_desc_*_fifo/w_tag_*_fifo | 微架构用语 |
| buf | 缓冲（buffer） | w_buf_*（存转缓冲） | 微架构「存转缓冲」 |
| ram | 数据 RAM | w_buf_*_ram | 微架构「数据 RAM」 |
| ptr | 指针（pointer） | w_*_rd_ptr/w_*_wr_ptr | 微架构「读/写指针」 |
| ext | 扩展（extended） | w_buf_*_wr_ext/rd_ext | 扩展指针（11b） |
| desc | 描述符（descriptor） | w_desc_* | 微架构「包描述符」 |
| words | 拍数（512b 字数） | w_desc_*_words/w_rd_*_words | 描述符补位字段 |
| byte | 字节 | w_*_byte_cnt/f_keep_bytes | 微架构「字节计数」 |
| data/keep/strb/user | AXI-S 信号本名派生 | w_wr_*_data 等 | 照 tuser 追加行 2 先例 |
| owner | 包级写口持有者 | w_wr_*_owner | 旁路 2:1 互斥仲裁 |
| inflight | 在途（包） | w_inflight_* | 保包序互锁计数 |
| grant | 仲裁授权 | w_res_*_grant/w_byp_*_grant | 入口选通 |
| accept | 拍接收 | w_wr_*_accept | 写口握手 |
| head | 队列头 | w_desc_*_head | 描述符出队 |
| push/pop | 入队/出队 | w_desc_*_push/pop 等 | FIFO 操作 |
| deq | 出队（dequeue） | w_rd_*_deq | 读侧出队 |
| exp | 期望（expected） | o_exp_tag_*（ICD 内部命名） | 「期望 Tag」 |
| pass | 放行/通过 | w_rd_*_pass_ok | 描述符结论=放行 |
| concl | 结论（conclusion） | i_res_*_concl、描述符结论位 | 微架构「结论：放行/丢弃」 |
| mask | 掩码 | f_tail_keep 尾拍字节掩码 | 微架构「字节掩码」 |
| tail | 尾（拍/块） | f_tail_keep | 微架构「尾块」 |
| fill/drain/discard/check | 状态名 | ST_OUT_* | 照微架构 §2 M7 状态机原文 |
| soft | 软（复位） | i_soft_rst | ICD §4 软复位命名 |
| f_ 前缀 | 函数 | f_keep_bytes/f_tail_keep | 函数命名模式（§3 补充） |

## 7. 无溢出论证（微架构 M7 缓冲③口径，验收标准要求段）

**结构不变量**：存转缓冲=环形数据 RAM 512b×1024 深（64KB/方向）+ 包描述符 FIFO（深 16）。
1. **写侧准入**：每拍写入前检查 `占用(=wr_ext−rd_ext) != 1024`；无空间即回压
   （w_res_*_ready=0 / w_byp_*_ready=0 → skid/FIFO 逐级回压至 S_AXIS tready），**数据不丢**；
2. **占用上界**：占用被准入检查硬性限制 ≤1024 字=64KB=1 个最大包〔D-8〕；写读均 512b/拍，
   交付读出与丢弃跳指针即时释放占用；
3. **判据结构性保证（TC-PKT-2/TC-VER-1 零放宽）**：M_AXIS 输出**只**在描述符出队且
   结论=放行（concl=1）时发生；错误包（concl=0，E2/E3/E4/E5/M6 DROP）走 ST_OUT_DISCARD
   读指针跳过整包、**0 输出拍**；入口拒包（E1/E6）根本不入库、0 输出拍。三路径互斥，
   错误数据输出拍数=0 与明文有效输出拍数=0 由结构保证，与缓冲占用无关；
4. **长反压**：M_AXIS 长期反压→交付停顿→占用升至上限→输入反压联动（数据不丢，
   吞吐不承诺〔微架构 M7 异常路径〕）；DEC 期望 Tag 迟到（U-A 场景）：明文在缓冲内等待
   比对结论，占用可至上限→输入反压兜底（数据不丢、该场景吞吐不承诺〔D-2026-12-07-1〕）；
5. **写读同速**：双口 RAM 写读并发 512b/拍；连续包写读重叠（描述符 FIFO 深 16 排队），
   稳态吞吐 1 拍/包拍，存转不减吞吐〔微架构 M7 包尾交付时序行〕。
6. **描述符 FIFO**：满→TLAST 拍不接收（回压），不会溢出；Tag FIFO(4)/期望 Tag FIFO(8)
   满→反压主流水/输入口（数据不丢〔微架构 M7 异常路径〕）。

## 8. 三路径状态机齐备（验收标准）

| 路径 | 状态机 | 行为 | 判据 |
|---|---|---|---|
| 入口拒包（>64KB→E1、err→E6+E1） | ST_IN_IDLE→ST_IN_REJ→ST_IN_IDLE | 吞掉至 TLAST、不入 FIFO/不入核/不入库 | 0 输出拍 |
| 存转后丢弃（M6 结论=0：E2/E3/E4/E5） | ST_OUT_IDLE→ST_OUT_DISCARD→ST_OUT_IDLE | 读指针跳过整包 | TC-PKT-2/TC-VER-1 0 输出拍〔零放宽〕 |
| 旁路直通（i_byp_* 包边界生效） | 入口 2:1 选通 B 路→ST_OUT_FILL/CHECK/DRAIN | 原文经存转包尾交付、不出 Tag、err 不拉高 | 与 GCM 路包序一致（inflight 互锁） |

## 9. 与 ICD 逐接口核对表（v0.4）

| ICD 接口 | ICD 条目 | 本模块落点 | 核对结论 |
|---|---|---|---|
| IF-1 S_AXIS_ENC（§2.1） | tdata 512/tkeep 64/tstrb 64/tuser 48/tlast/tvalid/tready；TID/TDEST 不引出 | 端口逐信号一致；skid+FIFO 入口 | ✅ 一致；tuser 位宽按 §3 48b（§2.1 表「40」为 v0.4 修订遗留笔误，§3 明示「总宽 48b 不变」，按 48b 实现——**勘误提请 ICD 同步**） |
| IF-2 S_AXIS_DEC（§2.1） | 同上 | 同构 _dec 组 | ✅ 一致 |
| IF-3 M_AXIS_ENC（§2.2） | tdata/tkeep/tstrb(=tkeep)/tuser/tlast/tvalid/tready；**双向存转包尾交付〔D-8〕** | 存转缓冲→输出寄存；tstrb=tkeep 同值；输出 TUSER=SOP 拍{AAD_LEN=0,PKT_LEN=交付字节数,SID,err=0,SOP=1}（err=输出侧错误标志口径；错误包 0 输出拍故 err 恒 0 由结构保证） | ✅ 一致（输出 TUSER 非 SOP 拍驱动 0〔§3 非 SOP 不采样〕） |
| IF-4 Tag 出口（§2.3） | valid+data 128+sid 2+ready〔U-3 已签〕 | ENC Tag FIFO(4)→口；随描述符出队每包 1 拍〔②-11〕；反压经 FIFO 吸收 | ✅ 一致 |
| IF-5 M_AXIS_DEC（§2.4） | 同 §2.2+verify 失败不出明文〔答 2.2〕 | 同构；concl=0→DISCARD 0 拍（TC-VER-1 零放宽） | ✅ 一致 |
| IF-6 o_verify_fail（§2.4/§5 E4） | 脉冲+粘滞 | **归 M6**〔微架构 §7 IF-6：M6 ST_CTL_CMP→M10〕 | ✅ 不在 M7（归属已核对） |
| IF-7 Tag 入口（§2.5） | valid+data 128+sid 2+ready〔U-2/U-3 已签〕；可早到/迟到 | 期望 Tag FIFO(8)→o_exp_tag_*→M6 比对；早到存 FIFO、迟到由存转持有明文等待 | ✅ 一致 |
| §3 TUSER 48b | SOP[0]/err[1]/SID[3:2]/PKT_LEN[39:4] 36b/AAD_LEN[47:40] 8b | 解析仅 SOP 拍〔§3〕；PKT_LEN 36b 字节粒度 | ✅ 一致（§2.1/§2.2 表「40」勘误见上） |
| §3 R-5 契约句 | AAD>255B 上游置 err=1；核内 err+E1 双重报错拒包 | TUSER.err=1→o_err_upstream+o_err_len_overflow 双脉冲+ST_IN_REJ | ✅ 一致〔D-8 原文〕 |
| §3 最大包长 64KB | PKT_LEN>64KB 拒包报错归 E1 | SOP 拍 PKT_LEN>65536→E1+ST_IN_REJ | ✅ 一致 |
| §5 E1/E6 | 高有效 1 拍脉冲 | o_err_len_overflow/o_err_upstream（ENC/DEC 或合并；单端口口径〔②-4〕） | ✅ 一致；**注**：两方向同拍同时报错时合并为 1 脉冲（计数少 1），如需分方向计数走 ICD 变更登记 |
| §5 E2/E3/E5/E4 | 丢弃类 | 脉冲归 M6〔微架构 M6 错误路径总控〕；M7 提供 i_pkt_byte_cnt（E2 比对用）与 ST_OUT_DISCARD 落点 | ✅ 归属一致 |
| §2.2/§2.4 存转行为 | 双向存转、64KB/方向、包尾交付、判据零放宽〔D-8 已签〕 | 512b×1024 双口 RAM×2+描述符 FIFO；见 §7 无溢出论证 | ✅ 一致 |

## 10. 缺陷修复记录（本次自测）

| # | 现象 | 修复 |
|---|---|---|
| 1 | vlogan Error-[IND]：BEAT_W 未声明（拍打包重构残留） | 改 SKID_BEAT_W |
| 2 | verilator WIDTH×2：skid 数组 2b 索引进 [1:0] 数组 | skid 改 1b 指针环形队列 |
| 3 | verilator WIDTH×6：计数器与 32b 常量比较 | 等值判断+$bits 尺寸转换 |
| 4 | f_tail_keep `1<<bytes6` 32b 移位溢出 | 先扩位再移位 |
| 5 | 命名：w_m_*（单字母）与 _q 后缀（词典「暂不使用」） | 改 w_m_axis_*、去 _q |

## 11. 遗留/移交项（非本模块职责或待裁决）

| # | 项 | 去向 |
|---|---|---|
| 1 | LD-M7-1 落地决策：M7 双向单模块 vs 每方向一例 | 经理裁决（结构可机械拆分，接口不变） |
| 2 | 内部接口提案（i_res_*_sid 等）与 M6 ICD 对齐 | 晓意/M6 交付时对齐 |
| 3 | ICD §2.1/§2.2 表 TUSER 位宽「40」vs §3「48b」勘误 | 晓意 ICD 同步（本模块按 48b） |
| 4 | 词根追加行 5（§6.1）+ f_ 函数前缀 | 词典修订+decision_log（经理/词典维护流程） |
| 5 | E1/E6 双方向同拍合并计数口径 | M10 计数语义确认（或 ICD 变更登记） |
| 6 | 时序收敛（512b mux/BRAM 读出路径 @200MHz） | 小涛（时序） |
| 7 | 形式/CDC/门级验证、TB（TC-PKT-2/TC-VER-1/TC-LEN/TC-AAD 用例） | 小孙/小宇（验证）；本模块未写 TB〔边界〕 |
