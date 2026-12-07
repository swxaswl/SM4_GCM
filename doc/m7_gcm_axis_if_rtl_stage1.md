# M7 `gcm_axis_if` 段 1 阶段报告（骨架 + 输入侧）

> 任务：M7 gcm_axis_if RTL 实现（重派）。**两段交付防截断**——本文为段 1 阶段记录；
> 段 2（输出存转缓冲/旁路/Tag FIFO/自审清单/ICD 核对表）完成后另文收口。
> 日期：2026-12-07；实施：小豪（RTL）。依据：doc/microarch_v0.3.md §2 M7、
> doc/icd_draft_v0.1.md v0.4、doc/naming_dictionary.md v1.2、风格基线 M4/M2/M3。

## 0. 段 1 交付范围与状态

| 项 | 状态 |
|---|---|
| rtl/gcm_axis_if/gcm_axis_if.sv（完整端口表 + 参数 + 状态机框架 + 输入侧） | ✅ 已落盘 |
| vlogan 编译（服务器 10.10.30.100） | ✅ 见 §3 证据 |
| 段 2（输出侧存转缓冲/旁路 2:1/Tag FIFO/自审六维+命名维/ICD 核对表） | ⏳ 段 2 交付 |

**落地决策 LD-M7-1（待经理确认）**：微架构「M7 每方向 1 套」落地为**单模块内 ENC/DEC
两套对称结构**（64KB/方向×2 与〔D-8〕资源口径一致；ICD §2 命名 _enc/_dec 后缀可逐信号
直落；lint 无悬空端口）。若顶层要求拆分为两例，内部结构按方向分段可机械拆分，接口不变。

## 1. 端口清单（与 ICD §2 逐信号对齐；内部接口为提案，随 M6 对齐）

### 1.1 时钟/复位
| 端口 | 方向 | 位宽 | 说明 |
|---|---|---|---|
| clk_data | 入 | 1 | 200MHz 数据时钟（无跨域） |
| rst_data_n | 入 | 1 | 异步低有效、同步释放 |
| i_soft_rst | 入 | 1 | C4 软复位（M9 同步后；清 skid/FIFO/指针/状态） |

### 1.2 IF-1/IF-2 S_AXIS_ENC / S_AXIS_DEC（ICD §2.1）
| 端口 | 方向 | 位宽 |
|---|---|---|
| i_s_axis_enc_tdata / i_s_axis_dec_tdata | 入 | 512 |
| i_s_axis_enc_tkeep / i_s_axis_dec_tkeep | 入 | 64 |
| i_s_axis_enc_tstrb / i_s_axis_dec_tstrb | 入 | 64 |
| i_s_axis_enc_tuser / i_s_axis_dec_tuser | 入 | 48（ICD §3 口径） |
| i_s_axis_enc_tlast / i_s_axis_dec_tlast | 入 | 1 |
| i_s_axis_enc_tvalid / i_s_axis_dec_tvalid | 入 | 1 |
| o_s_axis_enc_tready / o_s_axis_dec_tready | 出 | 1 |

### 1.3 IF-3/IF-5 M_AXIS_ENC / M_AXIS_DEC（ICD §2.2/§2.4）
| 端口 | 方向 | 位宽 |
|---|---|---|
| o_m_axis_enc_tdata / o_m_axis_dec_tdata | 出 | 512 |
| o_m_axis_enc_tkeep / o_m_axis_dec_tkeep | 出 | 64 |
| o_m_axis_enc_tstrb / o_m_axis_dec_tstrb | 出 | 64（与 tkeep 同值〔ICD §2.2〕） |
| o_m_axis_enc_tuser / o_m_axis_dec_tuser | 出 | 48 |
| o_m_axis_enc_tlast / o_m_axis_dec_tlast | 出 | 1 |
| o_m_axis_enc_tvalid / o_m_axis_dec_tvalid | 出 | 1 |
| i_m_axis_enc_tready / i_m_axis_dec_tready | 入 | 1 |

### 1.4 IF-4 Tag 输出口（ICD §2.3）/ IF-7 Tag 输入口（ICD §2.5）
| 端口 | 方向 | 位宽 | 说明 |
|---|---|---|---|
| o_tag_enc_valid / o_tag_enc_data / o_tag_enc_sid | 出 | 1/128/2 | valid+ready+data〔U-3〕 |
| i_tag_enc_ready | 入 | 1 | Tag 口反压 |
| i_tag_dec_valid / i_tag_dec_data / i_tag_dec_sid | 入 | 1/128/2 | 期望 Tag〔U-2〕 |
| o_tag_dec_ready | 出 | 1 | 反压不吞数据〔§4.5〕 |

> IF-6 o_verify_fail 归 **M6**（微架构 §7 IF-6：M6 ST_CTL_CMP→M10），不入 M7 端口。

### 1.5 对内接口（提案；M6 输入口径 i_sop/i_tlast/i_tuser/i_pkt_byte_cnt 逐项对应）
| 端口 | 方向 | 位宽 | 说明 |
|---|---|---|---|
| o_core_enc_tdata/tkeep/tstrb/tlast/tuser/sop/pkt_byte_cnt/valid | 出 | 512/64/64/1/48/1/36/1 | 输入侧→M6 块流（DEC 同构 o_core_dec_*） |
| i_core_enc_tready / i_core_dec_tready | 入 | 1 | M6 反压 |
| i_res_enc_tdata/tkeep/tlast/valid/concl/tag(+sid 段 2) | 入 | 512/64/1/1/1/128(+2) | M6 结果流+包尾结论（DEC 无 tag：i_res_dec_*） |
| o_res_enc_tready / o_res_dec_tready | 出 | 1 | 存转入口接收 |
| o_exp_tag_dec_valid/data/sid、i_exp_tag_dec_ready | 出/入 | 1/128/2/1 | DEC 期望 Tag 流→M6 比对 |
| i_byp_enc / i_byp_dec | 入 | 1 | 旁路配置（包边界生效〔②-8〕） |
| o_err_len_overflow / o_err_upstream | 出 | 1 | E1/E6 1 拍脉冲（入口检查〔微架构 M7〕） |

## 2. 状态机（文字版）

### 2.1 输入侧 FSM（每方向 1 个，段 1 已实现）
```
            SOP 拍(接受) 且 [PKT_LEN>64KB 或 TUSER.err]         TLAST 拍(接受)
 ST_IN_IDLE ────────────────┬──────────────────────► ST_IN_REJ ────────┐
   │ SOP 拍(接受) 正常       │                                            │
   ▼                       │  拒包：吞掉至 TLAST、不入 FIFO               │
 ST_IN_DATA ◄──────────────┘  （E1：超限；E6+E1：err 双重报错）           │
   │ TLAST 拍(接受)                                                      │
   └────────────────────────────────────────────────► ST_IN_IDLE ◄──────┘
   default → ST_IN_IDLE（非法态自恢复〔规则 §4.3〕）
```
- 拒包判定在 SOP 拍组合完成：`PKT_LEN > 64KB(65536B) → E1`；`TUSER.err=1 → E6+E1
  双重报错`〔D-2026-12-04-8 R-5 契约句：AAD>255B 上游置 err，核内 err+E1 双重拒包〕。
- 拒包吞掉路径只消费 skid、不写弹性 FIFO → 不入库存转、不出 M6、0 输出拍。

### 2.2 输出侧 FSM 框架（ST_ 常量+default 已落，段 2 落地转移）
```
写侧（每方向）：ST_OUT_IDLE → ST_OUT_FILL（写 RAM+字节计数）
                 → ST_OUT_CHECK（TLAST：包尾结论落描述符登记）→ ST_OUT_IDLE
读侧（每方向）：ST_OUT_IDLE → ST_OUT_DRAIN（描述符出队、读出至 M_AXIS 包尾交付）
                            / ST_OUT_DISCARD（读指针跳过整包、0 输出拍）→ ST_OUT_IDLE
```
- 写侧/读侧各一个 FSM（同用 ST_OUT_* 常量），经双口 RAM **并发**（写读同速重叠保线速）
  〔微架构 M7 状态机行〕；
- 三路径齐备：**拒包**（ST_IN_REJ）/ **丢弃**（ST_OUT_DISCARD）/ **旁路**（存转入口 2:1
  选通 B 路，段 2）。

## 3. 编译证据（段 1 收口判据：vlogan error=0）

- 命令：`python scripts/remote_vlogan_check_m7.py`（paramiko 密码通道，10.10.30.100；
  vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl ../rtl/sm4_gcm_pkg.sv
  ../rtl/gcm_axis_if/gcm_axis_if.sv）
- 结果：**VLOGAN_EXIT=0、error 计数=0**（详见 §4 附录；服务器日志
  sim/vlogan_m7/vlogan_m7.log）
- 段 2 判据不变量提前声明：vlogan error=0、verilator lint UNDRIVEN=0/UNUSED=0
  （命令行与 Makefile lint 同款：--lint-only -sv -Wall）。

### 3.1 vlogan/lint 输出摘录（实测，2026-12-07 19:26，服务器 sim/vlogan_m7/）

```
vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl \
  ../rtl/sm4_gcm_pkg.sv ../rtl/gcm_axis_if/gcm_axis_if.sv
Parsing design file '../rtl/sm4_gcm_pkg.sv'
Parsing design file '../rtl/gcm_axis_if/gcm_axis_if.sv'
VLOGAN_EXIT=0 ; ^Error 计数=0
（仅 Warning-[LNX_OS_VERUN]/[VFS_SDB_SYNC] 两条工具环境提示，非 RTL 告警）

verilator --lint-only -sv -Wall --top-module gcm_axis_if -I../rtl \
  ../rtl/sm4_gcm_pkg.sv ../rtl/gcm_axis_if/gcm_axis_if.sv
VERILATOR_EXIT=0 ; %Warning=0（0 报警）; UNDRIVEN=0 ; UNUSED=0
```

> 段 1 中间态曾有 1 处 vlogan 未声明标识符（BEAT_W 残留）与 skid 索引 WIDTH×2，
> 均已修复（记录见 m7_gcm_axis_if_rtl_selfcheck.md §10）；段 2 收口判据全部达成。

## 4. 输入侧微架构说明（段 1 范围）

`S_AXIS → skid(2 级寄存队列) → 弹性 FIFO(深 8，全 FF 行为级) → 出口分流
（非旁路拍 → M6 核 o_core_*；旁路拍 → 存转入口 B 路，段 2 接入）`

1. **skid 2 级**〔微架构 M7 缓冲①〕：进出同拍、深 2 恒不丢；`o_s_axis_*_tready =
   (cnt<2)||pop`，ready 不依赖 valid、valid 不依赖 ready〔规则 §4.5〕；
2. **弹性 FIFO 深 8**〔微架构 M7 缓冲②〕：吸收存转写入反压毛刺/时序切级；拍打包
   {累计字节 36b, 旁路 1b, tlast, tuser 48b, tstrb 64b, tkeep 64b, tdata 512b}；
3. **TUSER 解析**（仅 SOP 拍采样〔ICD §3〕）：SOP[0]/err[1]/SID[3:2]/PKT_LEN[39:4]/
   AAD_LEN[47:40]；旁路配置 i_byp_* 包边界生效〔②-8〕（SOP 拍锁存）；
4. **入口检查**（SOP 拍组合）：`PKT_LEN > 64KB → o_err_len_overflow(E1)`；
   `TUSER.err=1 → o_err_upstream(E6) + E1`（双重报错〔D-8〕）；命中即 ST_IN_REJ；
5. **36b 字节计数**：TKEEP popcount 累计（尾块字节使能→字节掩码〔微架构 M7 ②〕），
   随拍送 M6 `o_core_*_pkt_byte_cnt`（E2 PKT_LEN 一致性检查归 M6〔微架构 M6〕），
   并随拍入 FIFO 供段 2 描述符字节数；
6. **反压不吞数据**：任何停顿（skid 满/FIFO 满/M6 不 ready/存转满）只回压 tready，
   不丢拍〔规则 §4.5〕。

## 5. 防截断状态与下一步

- 段 1 **已交付**（RTL 骨架+输入侧+vlogan 证据，本文档）。
- 段 2 待做：输出存转缓冲（512b×1024 双口 BRAM 推断×2 + 包描述符 FIFO + 包尾交付 +
  ST_OUT_DISCARD 读指针跳过整包）、旁路 2:1 选通、ENC Tag FIFO(4)/DEC 期望 Tag FIFO(8)、
  无溢出论证、自审六维+命名维（词典 v1.2+追加候选）、ICD 逐接口核对表、lint UNDRIVEN=0/
  UNUSED=0 实测。
