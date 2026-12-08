# DEF-2026-12-08-4（P1）M6 gcm_ctl 零气泡拍流 SOP 译码拍接纳缺口

- 提交人：小刘（交叉验证发现，发现人修复）｜修复人：小刘｜复审：小豪（转复审角色）
- 日期：2026-12-08｜状态：**OPEN→FIXED**（待小孙零气泡用例复验 + DEF-1/2/4 三单一并关账）

## 1. 现象/根因（交叉验证报告原文）

零气泡（back-to-back）拍流下第 2 拍可在 ST_CTL_SOP 译码拍被收（:601 接纳门控仅挡 SOP 拍）：
(a) 2 拍包 TLAST 被吞→FSM 滞留+下一包 SOP 永久堵死；(b) REJ 多拍包第 2 拍写 BF+入 GHASH，
孤儿拍回潮（DEF-③ 声称收口的症状族）。ICD「单包流式连续传输」下结构性可达。

**根因**：ST_CTL_SOP 是纯译码拍（SOP 拍已在 IDLE 拍被 :723/:645/:372 收下并锁存 w_br_*，
SOP 态仅分支跳转、无 w_acc 消费语义）；而 :601 门控 `(!i_blk_sop || state==IDLE)` 只挡
SOP 拍，零气泡下同包第 2 拍（非 SOP）可在该译码拍被 w_acc 收下——FSM 无对应消费/TLAST
检查路径，(a) TLAST 被吞 FSM 滞留；(b) REJ 包该拍 w_eff_rej=(state==REJ)=0（尚在 SOP 态）
→写 BF+装载 GHASH 成孤儿拍。

## 2. 修复（最小 diff：1 行加法，0 行删除）

```diff
     assign o_blk_tready = (w_state == ST_CTL_REJ) ? 1'b1 :
                           (i_res_tready && (!w_hold_need || w_hold_room)
+                           && (w_state != ST_CTL_SOP)  // DEF-2026-12-08-4：SOP 译码拍不收任何拍（零气泡第 2 拍防吞/防孤儿）
                            && (!i_blk_sop || (w_state == ST_CTL_IDLE)));
```

## 3. 零气泡语义推演（逐场景）

| 场景 | 修复前 | 修复后 |
|---|---|---|
| 零气泡 2 拍包（TLAST=beat2） | beat2 在 SOP 译码拍被收，SOP 态分支按 w_br_last(=beat1 的 0) 进 AAD/PAYLOAD，TLAST 丢失→FLUSH 不可达→FSM 滞留，下一包 SOP 被 :601 永久堵死 | SOP 译码拍 tready=0，beat2 由 M7 保持；次拍进 AAD/PAYLOAD 后正常收，:270/:277 TLAST 检查命中→FLUSH→收口 ✅ |
| 零气泡 REJ 多拍包 | beat2 在 SOP 译码拍 w_eff_rej=(state==REJ)=0→写 BF(:723)+入 GHASH(:645) 孤儿拍 | beat2 顺延至 REJ 态收，w_eff_rej=1→不写 BF/不入 GHASH（REJ 吞噬恒收）✅ |
| 零气泡单拍包（SOP=TLAST）背靠背 | 后包 SOP 已被 :601（SOP-IDLE）挡，不受影响 | 不变（新增项对 SOP 拍同样为真值保持：SOP 译码拍本就无拍可收）✅ |
| 有气泡（现有 TB 域） | 正常 | 不变：SOP 译码拍无 valid 拍，门控真值不变 ✅ |
| REJ 恒收语义 | 恒收 | 不变：`(w_state==ST_CTL_REJ)?1` 分支在新增项之前，REJ 吞噬路径零影响 ✅ |

死锁排查：ST_CTL_SOP 无条件单拍跳出（:261-266 不依赖 w_acc），tready 仅多反压 ≤1 拍，
AXIS 反压合法（M7 skid/FIFO 保持），无活锁/死锁。

## 4. 双门复验（sim/vlogan_m6/，2026-12-08）

- vlogan：`python scripts/remote_vlogan_check_m6.py` → EXIT=0，Error=0（sim/vlogan_m6/vlogan_m6.log）
- lint：`python scripts/remote_lint_check_m6.py` → EXIT=0，UNDRIVEN=0/UNUSED=0/%Warning=0（sim/vlogan_m6/lint_gcm_ctl.log）

## 5. 既有 8 处修复零回退（git diff 核对）

`git diff rtl/gcm_ctl/gcm_ctl.sv`：**1 行加法、0 行删除/改写**，仅在 :600 表达式追加 AND 项。
DEF-1 五处（:261-263 w_br_last 收口、:601 SOP-IDLE 门控原文保留、:731 掩码第 4 参、
DEF-A 单拍包终端、DEF-C drop 排除）与 DEF-2 三处（:367-369 递减、:726-728 基址、:723 BF 判定）
均在 diff 外，零触碰=零回退。

## 6. 遗留/移交

- TB 零气泡拍内用例：小孙并行补入（本单不动 TB），修复后他复验；
- DEF-2026-12-08-1/2 维持 FIXED 不关单，按 D-2026-12-08-4 三单一并关账。
