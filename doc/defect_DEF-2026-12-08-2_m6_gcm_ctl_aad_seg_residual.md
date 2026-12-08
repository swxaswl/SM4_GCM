# 缺陷单 DEF-2026-12-08-2：M6 gcm_ctl 遗留观察三项——AAD 递减缺失 / SOP 掩码基址 / REJ 首拍写 BF

- 提交人：小豪（发现人修复）｜日期：2026-12-08｜状态：OPEN→FIXED（待小刘交叉验证→小孙复验）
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
