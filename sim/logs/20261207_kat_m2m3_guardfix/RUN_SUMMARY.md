# RUN_SUMMARY — M2/M3 KAT 复跑（TB 换钥守卫放宽定性，D-2 归档）

- 日期：2026-12-07｜执行：xiaosun（仿真验证）｜服务器：10.10.30.100（VCS V-2023.12-SP1）
- 脚本：scripts/remote_kat_m2m3_guardfix.py（upload → make run ×3 → archive；只跑 M2/M3 三 TB，
  tb_unit_ghash_* 未跑，避开小豪 M5 修复态）
- 归档：本目录（sim/logs/20261207_kat_m2m3_guardfix/，D-2 新目录，未覆盖 20261207_kat_m2m3 / _br_am / 20261207_ghash）

## 1. TB 改动（红线内：仅守卫时序参数，判据语义不变）

| 文件 | 位置 | 改动 |
|---|---|---|
| tb/unit/tb_unit_sm4_key_exp.sv | t_key_load / t_wait_rk_valid | 守卫 200→1024 拍 |
| tb/unit/tb_unit_sm4_enc_core.sv | t_key_load / t_wait_rk_valid / t_wait_bank_flip | 守卫 200→1024 拍 |

依据：T-L7 换钥全程实测 579 拍（EXPAND 32→H_CALC 32→LOAD 32 字→COMMIT 含 512 拍固定等待）+ 裕量
（1024≈1.77×）；排队换钥时 o_key_ack 可等在途全程。RTL 零改动。

## 2. 复跑结果（2026-12-07 19:43，SEED=1）

| TB | 结果 | 关键证据 |
|---|---|---|
| tb_unit_gcm_ctr | **PASS**（rc=0） | TC-PARSE-1~7 + TC-INFR-1 全绿，MISMATCH_COUNT=0（基线） |
| tb_unit_sm4_key_exp | **FAIL（err=64）** | TC-ALG-2 **PASS（mismatch=0/128，RK=X 消除）**；TC-KEY-1 FAIL（mismatch=64）：观测点2/3 exp=新钥 5390401c act=旧钥 f12186f9（2×32 字） |
| tb_unit_sm4_enc_core | **PASS**（rc=0） | TC-ALG-1A（16/16 CT）+ TC-ALG-1B（20/20 CT）；[REKEY] sid1 bank_sel 1->0，**换钥全程 579 拍**（T-L7 口径） |

判据：simv_<TB>.log 'TB_RESULT: PASS'；extract 见 pass_fail_extract.log。

## 3. 定性（经理裁定二选一）

- **TB 守卫缺陷：已修复并验证关闭**（DEF-2026-12-07-2 CLOSED）：放宽后 RK=X 类假失败消除
  （TC-ALG-2 由 FAIL err=4073 → PASS 128/128）、enc_core 全绿（579 拍全程落入守卫）。
- **回归未全绿**：tb_unit_sm4_key_exp TC-KEY-1 仍 FAIL（失败模式已变：确定值旧钥≠期望新钥，
  非 RK=X、非守卫超时）→ 按裁定走 M2 侧 DEF 单：**DEF-2026-12-07-3 状态 OPEN 交经理派修**。
  单内定位：R-M2-3 补口 ST_KEY_H_CALC（w_h_wait_cnt<=512，sm4_key_exp.sv:634）与 COMMIT 翻转条件
  （i_ctx_idle && w_h_wait_cnt==0，:658）衔接；失败机制=换钥生效时序语义分歧
  （旧 T-L7「边界 T+1 生效」 vs R-M2-3「512 拍固定等待后生效」，规格歧义），修复方向 A/B 待裁决。

## 4. 已尝试

1. 守卫放宽 200→1024（5 处）+ 复跑（本次，attempt #2 成功出结果）；
2. attempt #1：编排脚本 `full` 相位条件笔误（run 相位未含 full）致未跑仿真、误归档旧日志——
   已识别为 stale（err=4073 与守卫改动无关）、修复脚本后重跑，不计入定性。

## 5. 风险与未决项

- 本次仅跑 M2/M3 三 TB；tb_unit_ghash_* 未回归（等小豪 BUG-M5-A~D 修复后全量回归）。
- DEF-2026-12-07-3 修复方向（A=TB 生效观察重锚定+契约文本更新 / B=RTL COMMIT 衔接改造+M5 会签）
  待经理裁决；裁决后按关闭判据回归收口。
- TC-KEY-1 的 COMMIT 等待窗仅 20 拍（TB 行 565），若按方案 A 重锚定，建议同时把等待窗改为
  「翻转事件等待」式（同 t_wait_bank_flip）而非固定拍数。

*归档生成：2026-12-07｜console_full2.log / 20261207_kat_m2m3_guardfix.tgz 同目录*
