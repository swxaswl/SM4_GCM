# 缺陷单 DEF-2026-12-07-2：M2/M3 KAT TB 换钥守卫过紧（200 拍 < T-L7 换钥全程 579 拍）

| 项 | 内容 |
|---|---|
| 缺陷编号 | DEF-2026-12-07-2 |
| 发现日期 | 2026-12-07 |
| 发现人 | 小孙（仿真验证） |
| 发现阶段 | R-M2-3 H 补口后 M2/M3 KAT 首次复跑（make regression 5 TB，doc/m5_ghash_tb_regression_20261207.md §2.1 移交项） |
| 缺陷分类 | **验证环境问题（TB 侧）**：TB 换钥守卫时序参数 200 拍按 R-M2-3 补口**前**口径编写，未覆盖补口后换钥全程（EXPAND→H_CALC→LOAD→COMMIT 含 512 拍固定等待，实测 579 拍=T-L7 口径） |
| 严重级别 | 阻塞（守卫提前放弃致 RK 比对在 COMMIT 前读视图 → RK=X 假失败，掩盖真值；级联 t_key_load 守卫误报） |
| 影响文件 | tb/unit/tb_unit_sm4_key_exp.sv、tb/unit/tb_unit_sm4_enc_core.sv（守卫时序参数，判据语义不变） |
| 状态 | **CLOSED**（2026-12-07，小孙修复守卫 200→1024 后复跑关闭；证据见 §5） |

## 1. 现象（守卫放宽前，20261207_ghash 归档 reg_tb_unit_sm4_key_exp.log）

```
[1120000][FAIL] t_wait_rk_valid : o_rk_valid[0] not set within 200 cycles
[1120000][FAIL] TC-ALG-2 : sid=0 RK[0] exp=f12186f9 act=xxxxxxxx   ← RK=X（32 处×多流）
[2130000][FAIL] t_key_load : no o_key_ack for sid=1 within 200 cycles ← 级联（守卫放弃后下一流请求在 FSM 换钥在途时发起）
...
TB_RESULT: FAIL (err=4073)
```

## 2. 根因

- T-L7 契约（m2_sm4_key_exp_rtl_selfcheck.md §7.2）+ R-M2-3 补口（m5_ghash_core_rtl_selfcheck.md §5）：
  换钥全程 = EXPAND 32 → H_CALC 32（尾拍装载 w_h_wait_cnt=512）→ LOAD 32 字 → COMMIT 等待（512 拍固定
  等待，M5 H 幂预计算完成前不翻 bank）→ 翻转生效；tb_unit_ghash_tag 实测 **579 拍**。
- TB 守卫（t_wait_rk_valid / t_key_load / t_wait_bank_flip）均 200 拍上限 < 579 拍：提前放弃 →
  COMMIT 前读 RK 视图 → act=xxxxxxxx（RK=X 假失败），且下一流 t_key_load 在换钥在途时发起 →
  o_key_ack 排队至 FSM 返 IDLE → 守卫再次误报。**DUT 无缺陷**（放宽后 RK 128/128 全对）。

## 3. 修复（验证侧，仅守卫时序参数，判据语义不变）

| 位置 | 原值 | 新值 | 依据 |
|---|---|---|---|
| tb_unit_sm4_key_exp.sv t_key_load（行 368） | 200 | 1024 | 排队换钥时 ack 可等在途全程（≈579） |
| tb_unit_sm4_key_exp.sv t_wait_rk_valid（行 383） | 200 | 1024 | T-L7 全程 579 拍+裕量（≈1.77×） |
| tb_unit_sm4_enc_core.sv t_key_load（行 258） | 200 | 1024 | 同上 |
| tb_unit_sm4_enc_core.sv t_wait_rk_valid（行 272） | 200 | 1024 | 同上 |
| tb_unit_sm4_enc_core.sv t_wait_bank_flip（行 289） | 200 | 1024 | 同上（判据=翻转发生，超时上限放宽） |

判据语义不变：事件必须发生（ack / rk_valid / bank_sel 翻转），仅超时上限 200→1024（≥579+裕量）。

## 4. 关闭判据

- tb_unit_sm4_key_exp TC-ALG-2（RK KAT 128 处比对）复跑全绿；RK=X 假失败消失；
- tb_unit_sm4_enc_core 复跑全绿且 [REKEY] 实测换钥全程 579 拍落在守卫内；
- tb_unit_gcm_ctr 基线不受影响。

## 5. 关闭记录（验证 xiaosun，2026-12-07）

复跑（10.10.30.100，VCS V-2023.12-SP1，脚本 scripts/remote_kat_m2m3_guardfix.py，归档
sim/logs/20261207_kat_m2m3_guardfix/，D-2 新目录不覆盖旧档）：

| TB | 修复前 | 修复后 | 判据 | 结论 |
|---|---|---|---|---|
| tb_unit_sm4_key_exp TC-ALG-2 | FAIL（RK=X，err=4073 主体） | **PASS（mismatch=0/128）** | =0 | ✅ 守卫缺陷关闭 |
| tb_unit_sm4_enc_core | FAIL | **PASS**（[REKEY] 换钥全程 579 拍） | PASS | ✅ |
| tb_unit_gcm_ctr | PASS | PASS | PASS | ✅ 基线 |

残余失败 tb_unit_sm4_key_exp TC-KEY-1（err=64，exp=新钥/act=旧钥，非 RK=X）属**另一时序锚定问题**，
按经理裁定单独立单：**DEF-2026-12-07-3（M2 侧，OPEN）**，不阻塞本单关闭。

*起草：xiaosun（仿真验证）｜2026-12-07｜R-M2-8 移交项（TB 守卫疑点定性）*
