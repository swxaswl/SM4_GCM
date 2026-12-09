# 缺陷单 DEF-2026-12-08-1：M6 gcm_ctl 整改②⑤残余——单拍包 FSM 回收 / BF 掩码旧值 / drop 拍进 GHASH

- 提交人：小孙（仿真验证）｜日期：2026-12-08｜状态：FIXED→**CLOSED（关账复审 CONFIRMED_FIXED，见 §7，裁决人：小豪 2026-12-08）**
- 发现方式：tb/unit/tb_unit_gcm_ctl.sv TC-M6-1~8 实证（doc/m6_gcm_ctl_rtl_selfcheck.md §14.3 清单）
- 证据归档：sim/logs/20261208_m6/（simv_tb_unit_gcm_ctl.log 等）
- 复现：`make run TB=tb_unit_gcm_ctl`（服务器 10.10.30.100，VCS V-2023.12-SP1）

## 1. DEF-A（P0，TC-M6-3/TC-M6-5 FAIL 根因）单拍（SOP=TLAST）BYP/DROP 包 FSM 不回收
- 现象：旁路单拍包（SOP=TLAST）后 FSM 滞留 ST_CTL_BYP；E3 单拍包后滞留 ST_CTL_DROP。
  下一包被当本包延续：SOP 拍不锁存 w_cur_*（锁存条件 state==IDLE）、e3 脉冲不发、
  GHASH 只收 SOP 拍（非 SOP 拍 w_eff_byp 取旧 w_cur_byp=1 被吞）。
- 实测：TC-M6-3 GHASH 收 1/3 拍且无 TLAST；TC-M6-5 e3 脉冲=0（期望 1）。
- 根因：ST_CTL_SOP 分支优先级 byp(e3/e5) > last——单拍包 TLAST 已在 SOP 拍消耗，
  ST_CTL_BYP/DROP 退出条件 `w_acc && i_blk_tlast` 等待的是"下一包"的 TLAST（:288-293）。
- 期望修复：SOP=TLAST 单拍包在 SOP 态直接收口（如 last 分支优先或 BYP/DROP 退出
  复用 w_br_last），保证 DONE→IDLE 回收后再接下一包。

## 2. DEF-B（P1，TC-M6-5 结果流卡死根因）BF 载荷掩码 SOP 拍仍用旧包锁存值
- 现象：旁路单拍包紧跟 GCM 包时，结果流永久卡死（res=0、concl 不可达）。
- 实测：TC-M6-5 res=0（期望 2 拍 concl=0）。
- 根因：`f_pay_mask(w_pkt_pos, ..., w_cur_byp || w_cur_drop || w_j_rej)`（~L704-707）
  第 4 参未改 w_eff_*（②整改只改了 BF drop/byp 标志）；SOP 拍 w_cur_byp 旧值=0 →
  掩码算出载荷字节 → need>0 永等 keystream（旁路包无 keystream）→ 队头不出。
- 期望修复：掩码旁路参数同步改 w_eff_byp || w_eff_drop || w_eff_rej。

## 3. DEF-C（P1，TC-M6-5 FAIL 根因之一）E3/E5 drop 整包进 GHASH
- 现象：E3 单拍包的块拍进入 GHASH（gh=1）；§14.3 TC-M6-5 期望"不入 GHASH"。
- 实测：TC-M6-5 GHASH 收 1 拍（期望 0）。
- 根因：`w_hold_load = w_acc && !w_eff_byp && !w_eff_rej`（:625）缺 drop/sopdrop 排除；
  整改前 w_gh_grant 含 !w_cur_drop，整改后发射源改保持寄存器时该排除丢失
  （§14.2#2 注释声称"SOP 拍 E3/E5 整包不进 GHASH〔TC-AAD-2〕"，未落实到装载判定）。
- 期望修复：w_hold_load 增加 `&& !w_eff_sopdrop`（或多拍 drop 包等价排除）。

## 4. 影响面
- 三处均在 SOP 拍旧值/单拍包路径家族（D-2026-12-07-18 ②⑤整改覆盖盲区）；
- TC-M6-1/2/4/6/7/8 六条 PASS，①死锁/反压与 ⑤E2 同检（单拍+多拍）修复有效；
- 本缺陷不影响 M5/M2/M3 已签核结论（M6 单元级）。

## 5. 整改记录（小刘 2026-12-08，rtl/gcm_ctl/gcm_ctl.sv 最小 diff 共 5 行级改动）

### 5.1 DEF-A → FIXED（FSM 单拍包回收 + 下一包 SOP 接纳门控）
- 改动 1（ST_CTL_SOP，:258-264）：`w_br_rej / w_br_e3||w_br_e5 / w_br_byp` 三分支
  改 `w_br_last ? ST_CTL_DONE : <原子分支>`——SOP=TLAST 单拍包在 SOP 态按分支终端
  直接收口（BYP/REJ 退出目标=DONE），不再滞留等"下一包 TLAST"。
- 改动 2（o_blk_tready，:583-587）：增 `&& (!i_blk_sop || (w_state == ST_CTL_IDLE))`
  ——下一包 SOP 仅 IDLE 态接纳，落实"**DONE→IDLE 回收后再接下一包**"；否则背靠背
  下一包 SOP 拍在 SOP/DONE 态被吞不锁存（TC5 e3 脉冲仍为 0 的必要条件）。
- 自证：TC5 时序 P1 收旁路包→P2 SOP 收口→P3 DONE→P4 IDLE 收 E3 包并锁存、e3_r 置位；
  TC3 旁路单拍包 DONE→IDLE 后 GCM 包 3 拍全锁存入 GHASH（gh=3、末拍 TLAST、首拍 tuser=包2）。

### 5.2 DEF-B → FIXED（BF 掩码第 4 参接本拍生效量）
- 改动 3（f_pay_mask 调用，:704-708）：第 4 参 `w_cur_byp || w_cur_drop || w_j_rej`
  → `w_eff_byp || w_eff_drop || w_eff_rej`（与 :709-710 整改② 同口径）。
- 自证：SOP 拍掩码取 w_j_* 现值——旁路包（w_eff_byp=1）/E3 包（w_eff_drop=1）掩码
  恒 0 → need=0 不等 keystream，队头即出（TC5 res=2 拍、TC4 旁路原文直通不 XOR）。

### 5.3 DEF-C → FIXED（hold_load 补 drop 排除 + 连带 DROP 出口改道）
- 改动 4（w_hold_load，:625）：补 `&& !w_eff_sopdrop`（SOP 拍取 w_j_e3/e5，非 SOP 拍取
  w_br_e3/e5，多拍 drop 包整包等价排除），与 w_hold_need 同口径。
- 改动 5（ST_CTL_DROP 出口，:288-292，连带必要）：TLAST 退出 `ST_CTL_FLUSH`→`ST_CTL_DONE`。
  依据 §2 E3 表"DROP（concl=0，**不产生 Tag**〔TC-AAD-2〕）"：drop 拍不进 GHASH 即无
  Tag/Match 事件，原 FLUSH→TAG/CMP 会永久等待——改直 DONE 回收（FLUSH 为纯过桥无数据动作）。
- 自证：TC5 gh=0（旁路+E3 均不入 GHASH）、res concl=0；多拍 drop 包走 DROP→DONE 亦不挂死。

### 5.4 自证依据（双门，服务器 10.10.30.100）
| 门 | 命令/脚本 | 结果 | 日志 |
|---|---|---|---|
| vlogan 编译 | `python scripts/remote_vlogan_check_m6.py`（vlogan O-2018.09-SP2 -sverilog -full64） | ✅ EXIT=0，Error=0（仅 LINX_KRNL 工具内核提示） | sim/vlogan_m6/vlogan_m6.log |
| verilator lint | `python scripts/remote_lint_check_m6.py`（--lint-only -Wall） | ✅ EXIT=0，UNDRIVEN=0/UNUSED=0/%Warning=0 | sim/vlogan_m6/lint_gcm_ctl.log |

- TB 零触碰；功能复验（TC-M6-1~8）由小孙按 `make run TB=tb_unit_gcm_ctl` 复跑。
- TB 口径留痕（行为基准）：拍数/字节按"字节语义 plen 优先"——TC1/2=4 拍（4×64B=plen256B）、
  TC4 AAD=192B；本次修复行为均按该口径推演，未改任何 TB 期望值。

## 6. 交叉验证（裁决人：小刘，2026-12-08，合并两批 DEF-2026-12-08-1/2 裁决）

**裁决：PARTIAL**（本单 5 处修复逐条 CONFIRMED、零回退；但合并裁决发现 1 项拍间契约残余，见 §6.3）

### 6.1 本单 5 处逐条核对（对照 RTL 现场 commit cb55474）
- DEF-A 改动1（:261-263）✅：SOP 态 `w_br_last ? DONE : <分支>` 三分支收口，单拍包不再滞留 BYP/DROP/REJ；
  w_br_rej/w_br_e3/e5/w_br_byp/w_br_last 均为 SOP 接纳拍锁存（:386-390），时序自洽。
- DEF-A 改动2（:599-601）✅：`(!i_blk_sop || state==IDLE)` 落实 DONE→IDLE 回收后再接下一包 SOP。
- DEF-B 改动3（:731）✅：f_pay_mask 第 4 参接 `w_eff_byp||w_eff_drop||w_eff_rej`，SOP 拍取 w_j_* 现值。
- DEF-C 改动4（:645）✅：`w_hold_load` 补 `!w_eff_sopdrop`（:237 定义 SOP 拍取 w_j_e3/e5、非 SOP 拍取 w_br_e3/e5，多拍 drop 整包等价排除），与 w_hold_need（:238）同口径。
- DEF-C 改动5（:292-295）✅：ST_CTL_DROP TLAST→DONE，绕开 FLUSH→TAG/CMP 永等；drop 拍不入 GHASH 无 Tag 事件，改道依据成立。

### 6.2 互不回退 / 证据对应性 / TB 口径
- 互不回退 ✅：DEF-2 五处 diff（:273/:367-369/:380-381/:723/:726-728）不触及 DEF-1 五处；DEF-1 五处在当前 RTL 原样（grep 现场核对）。
- 证据对应 ✅：TC3（gh=3、tuser=包2）↔DEF-A 改动1/2；TC5（e3=1、gh=0、res concl=0）↔DEF-A+B+C 合力；
  TC9（adv=3 res=8 tlast=2）↔DEF-2①②；TC-M6-1~9 PASS + TC-M6-10 仅观测（DEF-3 预期缺陷不判）+
  7 TB 基线 7/7 PASS 零回退（sim/logs/20261208_m6_reverify/console_regression.log、console_m6_reverify_run.log）。
- TB 口径 ✅：plen 优先（TC1/2=4 拍=4×64B）、alen≥128（TC9 两包 alen=128/192）与两单推演一致；TB 期望值零改动确认。

### 6.3 残余（PARTIAL 根因，新观察，非本两批引入）
- 现象：本 TB 发拍节奏为拍间 ≥1 空拍（send_beat 发完拉低 valid 一拍）；若上行按 ICD"单包流式
  连续传输"零气泡背靠背发拍，ST_CTL_SOP 译码拍同拍可再收 1 个非 SOP 数据拍（:601 仅挡 i_blk_sop），
  状态/拍错位一拍。后果：(a) 2 拍包（plen≤128B）TLAST 拍在 SOP 态被吞→FSM 滞留 AAD/PAYLOAD，
  且下一包 SOP 被 IDLE 门控永久堵死（整流死锁）；(b) REJ 多拍包第 2 拍（SOP 态、w_eff_rej=state==REJ
  为 0）写入 BF→孤儿非末拍回潮（DEF-2③ 症状族）；(c) alen≥128 多拍包 keystream 缺 1 拍推进→res 停等（DEF-3 族）。
- 边界：该家族两批修复前已存在（SOP 译码态吞拍为微架构固有），非回退；现 TB 无零气泡拍内用例，无法在本批复验覆盖。
- 建议：新立 DEF-2026-12-08-4（P1 候选，SOP 译码态吞拍家族，含零气泡拍内背靠背用例）；两单按 §6.1/6.2 所列已修复点可独立关账或与新单一并裁决。

## 7. 关账复审（裁决人：小豪，2026-12-08，只裁决不改码）

**裁决：CONFIRMED_FIXED → CLOSED**

1. 双轮 PASS 实证：reverify 轮 `sim/logs/20261208_m6_reverify/console_m6_reverify_run.log`
   （TC-M6-1~8 全 PASS、TB_RESULT PASS）+ reverify2 轮 `sim/logs/20261208_m6_reverify2/
   console_reg_tb_unit_gcm_ctl.log`（TC-M6-1~8 二轮全 PASS）——双轮归档齐全。
2. 「SOP 仅 IDLE 接纳」现场核对（RTL MD5=880C66E3…，工作区仅叠加 D-7 lint 导入改动，
   与缺陷单 diff 一致、无混版）：gcm_ctl.sv :619 `(!i_blk_sop || (w_state == ST_CTL_IDLE))`
   与 :618 `(w_state != ST_CTL_SOP)`（DEF-4 纵深防御）并存，DEF-1 五处修复原样。
3. §6.3 交叉验证残余（零气泡家族 a/b/c）已由 DEF-2026-12-08-4 收口：TC-M6-11~13 全转
   PASS（res_tlast=2/1/2、REJ 零泄漏、adv/res 计数全 EXPECT），残余不再阻本单关账。
4. XOR 失配（TC-9=71B、TC-10=35B，累计 106）定位在 keystream 推进/收口域（DEF-5，
   w_ks_* 收口），非本单 FSM/掩码/GHASH 域，不阻本单关账。
5. 互不回退：DEF-2/DEF-4 diff 均未触及本单五处（git diff + grep 现场核对）。
