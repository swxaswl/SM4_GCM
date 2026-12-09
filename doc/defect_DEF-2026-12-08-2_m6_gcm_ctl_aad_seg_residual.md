# 缺陷单 DEF-2026-12-08-2：M6 gcm_ctl 遗留观察三项——AAD 递减缺失 / SOP 掩码基址 / REJ 首拍写 BF

- 提交人：小豪（发现人修复）｜日期：2026-12-08｜状态：OPEN→FIXED→**CLOSED（关账复审 CONFIRMED_FIXED〔掩码/FRAMING 范围〕，见 §8，裁决人：小豪 2026-12-08）**
- 来源：DEF-2026-12-08-1 修复过程中报出的 3 项遗留观察（决策 D-2026-12-08-2 立单派修）
- 范围：rtl/gcm_ctl/gcm_ctl.sv 最小 diff 共 5 处；TB 零触碰
- 证据归档：sim/vlogan_m6/vlogan_m6.log、sim/vlogan_m6/lint_gcm_ctl.log（双门）

## 1. DEF-①（P0）w_aad_left 无递减 → AAD>0 多拍包 FSM 永不进 PAYLOAD、无 keystream
### 1.1 复核结论：CONFIRMED（真缺陷；递减缺失 + 转换条件 off-by-one 两处根因）
- 根因 a（递减缺失）：w_aad_left 全文件仅 3 处赋值——复位 :323、软复位 :340、SOP 装载
  :370（原），按拍消耗递减逻辑不存在。AAD>0 时 ST_CTL_AAD 退出条件除 TLAST 外永不
  成立 → PAYLOAD 态不可达 → o_ctr_blk_adv 恒 0 → M4 无块推进 → 无 keystream。
  真实包几乎都有 AAD（AAD_LEN=0 走 E3 拒包），多拍包必踩，P0 成立。
- 根因 b（条件错）：原条件 w_aad_left=='0 表示"本拍起已无 AAD"才转 PAYLOAD，载荷首拍
  仍留在 AAD 态（该拍无推进），迟一拍。
- 反证排查（为何现 TB 未暴露）：TC1/2/3 不查 res 流数据/keystream（TC3 res 数据错而
  TB 不查，与观察原文一致）；TC4 掩码恒 0；TC5~8 为 drop/E2/单拍路径。TLAST 拍
  AAD→FLUSH 兜底回收使 FSM 不挂死，故 TC1~8 可过而 res 数据通路从未被验证。
### 1.2 修复（3 处 diff）
- :364-367 新增：每接受拍递减 `if (w_acc && (w_aad_left != '0)) w_aad_left <=
  (w_aad_left > AAD_LEN_W'(64)) ? (w_aad_left - AAD_LEN_W'(64)) : '0;`（饱和归零）。
- :379-381 改：SOP 装载 `w_aad_left <= w_tu_alen` → 饱和 `w_tu_alen>64 ? w_tu_alen-64 : 0`；
  统一语义 = w_aad_left 为"本拍消耗后剩余 AAD 字节"（SOP 拍消耗随装载入账）。
- :273 改：`else if (w_aad_left == '0)` → `else if (w_aad_left <= AAD_LEN_W'(127))`。
  推导：下一拍必含载荷 ⟺ 剩余 <128B（不足 2 拍）；127=2×64-1 与 64B/拍口径一致〔R-M6-4〕。
- 拍推演核对：alen=192/256B（TC4 型）：AAD 态拍 1~2、拍 3 PAYLOAD ✓；alen=32/256B
  （TC1 型）：AAD 态可见（TB fsm_seen_aad 口径 ✓）→ 拍 2 起 PAYLOAD ✓；alen=128：
  拍 1 纯 AAD、拍 2 起 PAYLOAD ✓。SOP 分支 w_cur_alen!=0→AAD 未动（保 TC1 口径）。

## 2. DEF-②（P1）SOP 拍 f_pay_mask 基址取 w_pkt_pos 旧值（应为 0）
### 2.1 复核结论：CONFIRMED（真缺陷）
- w_pkt_pos 仅在 SOP 接纳拍置 64、其后每拍 +64，包间不回 0；f_pay_mask 基址直取
  w_pkt_pos（原 :713）→ 第二包起 SOP 拍基址=上包末值（64k），掩码 v_pos 整体错位：
  多包流 SOP 拍载荷字节误标/误 XOR（TC3 res 数据会错但 TB 不查，与观察原文一致）。
  首包（复位后 w_pkt_pos=0）偶然正确，掩盖缺陷。
### 2.2 修复（1 处 diff）
- :726-728：基址改 `(i_blk_sop && (w_state == ST_CTL_IDLE)) ? PKT_LEN_W'(0) : w_pkt_pos`
  （与 w_pkt_pos 推进的 SOP 拍判据同口径）。TC3 推演：包 2 SOP 拍基址 0 → 掩码
  16..63B 有效（原误标全 64B），16B AAD 字节不再误 XOR、keystream 消费对齐恢复。

## 3. DEF-③（P2）REJ 首拍仍写 BF（framing 隐患）
### 3.1 复核结论：CONFIRMED（真缺陷）
- BF 写入判定（原 :710）`w_state != ST_CTL_REJ`：REJ 判定拍是 SOP 拍（state=IDLE），
  首拍恒写 BF；后续拍（state=REJ）不写 → 多拍 REJ 留孤儿非末拍、单拍 REJ 留伪包尾拍
  混入 res 流，破坏包 framing。GHASH 侧已按 w_eff_rej 排除（:645 hold_load），BF 侧口径不一致。
### 3.2 修复（1 处 diff）
- :721-723：判定改 `w_acc && !w_eff_rej`（本拍生效量：SOP 拍取 w_j_rej、非 SOP 拍取
  state==REJ，与 DEF-B 的 w_eff_* 口径一致）。非 SOP 拍与原逻辑完全等价，零波及。

## 4. 影响面与回归核对
- TB 零触碰（tb/unit/tb_unit_gcm_ctl.sv 未改）；TB 口径"字节语义 plen 优先"未动。
- DEF-2026-12-08-1 五处 diff 零回退：修复前后 diff（快照比对）仅含本单 5 处；DEF-1 现场
  :261-263（w_br_last 收口）、:601（SOP 接纳门控）、:731（掩码第 4 参 w_eff_*）、
  :645（hold_load !w_eff_sopdrop）、ST_CTL_DROP 出口 DONE 均原样（grep 证据见自审清单 §16）。
- TC 推演：TC1~8 各检查点（fsm_seen_aad/gh_cnt/E2/E3 计数/concl/res 拍数）不变；① 使
  TC1/2/3 多拍包拍 2+ 真正进 PAYLOAD（原滞留 AAD），TAG/CMP 事件由 TB 模型（TLAST 后
  6 拍发 i_gh_tag_valid / i_tag_match_valid=1）供给，FSM DONE→IDLE 正常回收。

## 5. 遗留风险（新观察，未在本单修，建议另立单，P1 候选）
- 现象：载荷 keystream 生成与数据拍强耦合（o_ctr_blk_adv 仅 PAYLOAD 态拍、4 块/拍），
  但 SOP 拍（state=IDLE）无法推进 M4（gcm_ctr 仅 ST_CTR_RUN 收 adv，pkt_start 同拍与
  J0 拍不收），单拍（SOP=TLAST）正常包 0 次推进。
- 影响：AAD%64!=0 的混合段界拍与 alen<128 的包存在 keystream 块缺口（<=128B，即
  SOP 拍/第二拍的载荷字节），res 流对应字节停等（w_head_ok 恒 0）；alen>=128 多拍包在
  本单修复后 keystream 完整 ✓；单拍正常包（掩码非 0 时）同样停等。
- 为何超本单范围：需 advance 与数据拍解耦（自由推进/挂起推进队列）或 gcm_ctr 契约变更
  （同拍 start+adv），跨 M4/M6 接口，非"递减/条件/基址/REJ"最小 diff 可收口；现 TB 无
  res 数据/keystream 检查，本单内无法安全验证该重构。
- 建议：另立单（P1，M4/M6 接口评审裁决推进节奏方案）；小孙 AAD 多拍复验建议 alen>=128
  用例先行（本单修复完整生效域），alen<128 + res 数据检查会暴露本缺口，届时按新单挂账。

## 6. 双门自证（服务器 10.10.30.100，2026-12-08 复跑）
| 门 | 命令/脚本 | 结果 | 日志 |
|---|---|---|---|
| vlogan 编译 | `python scripts/remote_vlogan_check_m6.py`（vlogan O-2018.09-SP2 -sverilog -full64） | ✅ EXIT=0，Error=0 | sim/vlogan_m6/vlogan_m6.log |
| verilator lint | `python scripts/remote_lint_check_m6.py`（--lint-only -Wall） | ✅ EXIT=0，UNDRIVEN=0/UNUSED=0/WARN=0 | sim/vlogan_m6/lint_gcm_ctl.log |

- 环境备注：doc/m6_gcm_ctl_rtl_selfcheck.md 尾部曾混入 4881B 异常二进制块（主机加密
  代理写入异常），已清除并复核 §1~§15 文本零丢失；RTL/TB 文件完整性复核 ctrl=0。

## 7. 交叉验证（裁决人：小刘，2026-12-08，与 DEF-2026-12-08-1 合并裁决）

**裁决：PARTIAL**（本单 3 处修复逐条 CONFIRMED、与 DEF-1 五处零回退、证据对应、TB 口径确认；
但同一修复现场残留 1 项零气泡拍流可达缺口，故维持 FIXED 不关单，见 §7.4）

### 7.1 本单 3 处逐条核对（RTL 现场 commit cb55474）
- DEF-① ✅：递减（:367-369，饱和归零）+ SOP 装载含首拍消耗（:380-381）+ 阈值 :273。
  阈值 127 复核：w_aad_left 在第 k 拍周期值=前 k-1 拍消耗后剩余，`<=127` ⟺ 第 k+1 拍必含载荷
  字节（64B/拍口径）✓；SOP 装载块在 always_ff 中后于递减块，SOP 拍后写覆盖语义正确 ✓。
  拍推演独立复算一致（alen=192→AAD 拍 1~2、拍 3 起 PAYLOAD；alen=128→拍 1 纯 AAD、拍 2 起
  PAYLOAD，"拍 N"=SOP 后第 N 拍编号）✓。
- DEF-② ✅：掩码基址（:726-728）`(i_blk_sop && state==IDLE) ? 0 : w_pkt_pos`，与 w_pkt_pos
  推进判据（:744）同口径；w_pkt_pos 在 SOP 接纳拍置 64、其后 +64，多包流第二包 SOP 拍基址 0 ✓。
- DEF-③ ✅：BF 写判定（:723）`w_acc && !w_eff_rej`；非 SOP 拍 w_eff_rej=(state==REJ) 与原
  `w_state != ST_CTL_REJ` 严格等价（零波及确认）；SOP 首拍取 w_j_rej 现值排除 ✓。

### 7.2 互不回退 / 证据对应 / TB 口径
- DEF-1 五处零回退 ✅：:261-263（w_br_last 收口）、:601（SOP-IDLE 门控）、:731（掩码第 4 参
  w_eff_*）、:645（hold_load !w_eff_sopdrop）、DROP→DONE（:295）在本单 5 处 diff 后原样（grep 现场核对）。
- 证据对应 ✅：TC9（adv=3 res=8 tlast=2）↔DEF-①②——独立复算：包1 alen=128/plen=192（3 拍，
  载荷 1 拍）+包2 alen=192/plen=320（5 拍，载荷 2 拍）=adv 3、res 8 拍、tlast 2 ✓；TC3/5↔DEF-A/B/C ✓；
  TC-M6-1~9 PASS、TC-M6-10 仅观测（DEF-3 预期）、7 TB 基线 7/7 PASS 零回退
  （sim/logs/20261208_m6_reverify/console_regression.log、console_m6_reverify_run.log）✓。
- TB 口径 ✅：拍数按 plen 字节语义（TC1/2=plen256B=4 拍）；TC9 两包 alen=128/192 均 ≥128
  （本单修复完整生效域先行）；TB 期望值零改动确认。

### 7.3 DEF-3 范围界定复核
- ✅ 准确：keystream 节奏缺口（SOP 拍/混合段界拍/alen<128）需 M4/M6 advance 解耦或契约变更，
  跨接口重构，不在 DEF-1/DEF-2 任一最小 diff 内；两批 diff 均未触及 o_ctr_blk_adv 推进逻辑，
  与 DEF-3 描述的影响域（res 停等、w_head_ok=0）一致。建议按原单另立并裁决推进节奏方案。

### 7.4 残余（PARTIAL 根因，新观察，非两批引入，建议立 DEF-2026-12-08-4）
- 现象：零气泡（back-to-back）拍流下，第 2 拍可在 ST_CTL_SOP 译码拍被收（:601 仅挡 i_blk_sop，
  非 SOP 拍 tready 可为 1）：(a) 2 拍包（TLAST 在第 2 拍）的 TLAST 在 SOP 译码拍被吞，FSM 滞留
  AAD/PAYLOAD 且被 :601 门控永久堵死下一包 SOP（整流死锁）；(b) REJ 多拍包第 2 拍 w_eff_rej=
  (state==REJ)=0→写 BF+装载 GHASH，孤儿拍/污染回潮——恰是 DEF-③ 声称收口的症状族。
- 佐证：TB send_beat 每拍后强制拉低 valid 一拍（tb :387-390），零气泡拍流从未被激励；
  M7 skid/FIFO 输出可连续 valid，ICD"单包流式连续传输"允许零气泡，故结构性可达。
- 定性：两批修复前即存在（DEF-③ 原判定 `w_state != ST_CTL_REJ` 对该拍同样放行），
  非回退；但 DEF-③ "防孤儿拍破坏 res framing" 与 DEF-A "回收后再接下一包" 的目标在
  零气泡域未完全收口。修复方向（供参考）：w_eff_rej 非 SOP 项补 `w_br_rej`，SOP 译码拍
  tready 排除非 SOP 拍或 SOP 态补 TLAST 检查。零气泡拍内用例补入 TB 后再关单。

## 8. 关账复审（裁决人：小豪，2026-12-08，只裁决不改码）

**裁决：CONFIRMED_FIXED → CLOSED（掩码/FRAMING 修复域关账）**

1. TC-M6-9 双轮 PASS（reverify/reverify2 归档）：adv=3 res=8 tlast=2——独立复算
   包1 alen=128/plen=192（载荷 1 拍）+包2 alen=192/plen=320（载荷 2 拍）=adv 3、
   res 8 拍、2 包尾，掩码基址=0/原文直通语义随 res 拍数+tlast framing 双确认。
2. 三处修复现场核对（RTL MD5=880C66E3…，无混版）：DEF-① 递减/阈值 :273、DEF-② 基址
   :498-499 `w_eff_base`（SOP&&IDLE→0）与 w_pkt_pos 推进同口径、DEF-③ :723 区域
   `w_acc && !w_eff_rej` BF 写排除，均与缺陷单 diff 一致。
3. §7.4 零气泡残余已由 DEF-2026-12-08-4 收口：TC-M6-11~13 全 PASS，其中 TC-12/13
   REJ 零泄漏+旁路原文直通（mask=0 直出）复证本单 DEF-③/掩码域在零气泡下同样成立。
4. 范围限定（明示）：TC-M6-9 XOR mismatch=71B（第 2 包 KS 错位）属 keystream 收口域
   DEF-2026-12-08-5，非掩码/FRAMING 域；按任务口径不阻本单关账，数据正确性以 DEF-5
   关账为准。
5. DEF-3 处置确认（任务附带）：症状误报关单维持（TC-M6-10 res=3/3 反证「alen<128 停等」）；
   根因（混合段 keystream 欠推→载荷 XOR 静默错）实证真实——reverify2 XOR 计数
   TC-10 mismatch=35（累计 106-71=35）——归并 DEF-5 收口，同意 D-2026-12-08-11 处置。
