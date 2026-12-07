# 缺陷单 TB-DEC-PAIR：tb_unit_ghash_tag DEC± 用例未遵守"calc/exp 双就绪一次性配对"比对契约

> 编制：小孙（仿真验证）｜日期：2026-12-07｜类别：**TB 侧缺陷**（非 RTL 缺陷）
> 影响用例：tb_unit_ghash_tag / TC-GCM-1-TAG 的 DEC± 子项（tag_mism=7）
> 证据归档：sim/logs/20261207_m5_regression/20261207_m5_regression/reg_tb_unit_ghash_tag.log

## 1. 现象

M5 修复后全量回归中，tb_unit_ghash_tag 联合链 **核心判据全部 PASS**：
- H 供给 4/4 与 golden 一致（o_h_we 单脉冲、sid 正确）；
- E_K(J0) Tag 路径打通：4/4 向量 `o_tag_calc == golden TAG`（GCM-D01/D03/D05/D09）。

但 DEC± 子项 7 处失配（tag_mism=7）：
| 子项 | 现象 |
|---|---|
| GCM-D01.DEC+ | PASS（唯一无污染场景，比对脉冲 1 个、match=1） |
| GCM-D01.DEC- | pulse_cnt=0 match=1（期望 1/0） |
| GCM-D03/D05/D09.DEC+ | pulse_cnt=0 match=0（期望 1/1） |
| GCM-D03/D05/D09.DEC- | pulse_cnt=0 match=0（期望 1/0） |

## 2. 根因（TB 侧，行级）

**RTL 比对契约为"双就绪一次性配对"**（ghash_core.sv:619-623）：
`if (w_tag_done_r && w_tag_exp_v)` 才出 1 拍 `o_tag_match_valid`，并**双清位**
（w_tag_exp_v、w_tag_done_r 同拍归零）；契约文档（ghash_core.sv:47-48）明示
"calc/exp 双就绪后 1~2 拍内出脉冲；ENC 侧不发期望 Tag 即无比对脉冲"。

tb_unit_ghash_tag.sv:433-450 的 DEC± 用法违反该契约：
1. **DEC-（:443-444）写期望 Tag 时没有配对的 Tag 计算**（该向量的 w_tag_done_r 已在
   DEC+ 比对中消耗）→ 必然无比对脉冲 → D01.DEC- 失配（match=1 为 DEC+ 残留）。
2. **孤儿期望污染下一向量**：D01.DEC- 写入的篡改期望滞留 w_tag_exp_v=1，在 D03 的
   Tag 提交拍即触发隐藏比对（match=0，脉冲发生在 :435 清零之前，不计数）并把
   w_tag_done_r 消耗掉 → D03.DEC+ 写期望时无配对计算 → pulse_cnt=0、match=0
   （残留隐藏比对值）→ 连锁导致 D03/D05/D09 全部 DEC± 失配。

对照：tb_unit_ghash_core.sv:495-511 的 DEC-NEG **先重发包（新 Tag 计算）再迟到写
篡改期望**，符合双就绪配对 → 本轮全 PASS。同 TB 的 DEC-EARLY/NONE 亦 PASS，
反证 RTL 比对路径正确。

## 3. 归属与建议修复方向（TB 侧，需经理排期；本轮红线"TB 仅修 TB-DEC-EXP"未动）

- 归属：TB 缺陷（ghash_tag DEC± 用例期望表达/激励时序），**非 RTL 缺陷**、非 M5 修复回归。
- 建议修复（二选一，判据语义"正用例 match=1 / 反用例 match=0"不变）：
  ① 与 tb_unit_ghash_core DEC-NEG 对齐：每个 DEC± 写期望前先重发包（新 Tag 计算）；
  ② DEC- 只在"写期望→等比对脉冲"前补一次 Tag 计算（如重发同包）。
- 残余风险：修复前，联合链中 DEC 比对路径的 sid 0 以外场景未获干净覆盖
  （D03/D05/D09 的 DEC+ 被污染遮蔽）；ghash_core 级 sid 0..3 迟到 DEC+ 已由
  tb_unit_ghash_core 全 PASS 覆盖，风险有限。

## 4. 复现

`python scripts/remote_m5_regression.py upload reg`（10.10.30.100，VCS V-2023.12-SP1），
见 reg_tb_unit_ghash_tag.log：`[TAG] ... PASS` ×4 + `[FAIL] ...DEC±` ×7 +
`TB_RESULT: FAIL (err=7)`。
