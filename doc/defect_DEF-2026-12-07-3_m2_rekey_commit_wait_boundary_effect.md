# 缺陷单 DEF-2026-12-07-3：M2 换钥 COMMIT 512 拍固定等待与「包边界生效」契约的时序语义分歧（TC-KEY-1 换钥生效观察失败）

| 项 | 内容 |
|---|---|
| 缺陷编号 | DEF-2026-12-07-3 |
| 发现日期 | 2026-12-07 |
| 发现人 | 小孙（仿真验证） |
| 发现阶段 | DEF-2026-12-07-2（TB 换钥守卫）修复后 M2/M3 KAT 复跑（tb_unit_sm4_key_exp TC-KEY-1） |
| 缺陷分类 | **M2 真缺陷单（按经理 2026-12-07 裁定「仍 FAIL→定性 M2 真缺陷」立单）**；独立验证分析补充：失败机制指向**换钥生效时序语义分歧（规格歧义）**——R-M2-3 补口的 COMMIT 512 拍固定等待改变了「包边界生效」时序，与 T-L7「包级性能语义不变（…包边界生效均不变）」及 TB 编码的旧口径（边界+1 生效）不一致；DUT 功能正确性（RK 扩展/装载/加密）已全绿互证，详见 §2 |
| 严重级别 | 阻塞（TC-KEY-1 双缓冲包边界生效用例无法通过；M2/M3 KAT 回归不能收口） |
| 影响文件 | rtl/sm4_key_exp/sm4_key_exp.sv（**红线：验证侧不改 RTL**）；契约文本 doc/m2_sm4_key_exp_rtl_selfcheck.md §7.2 T-L7 |
| 行级定位线索 | **R-M2-3 补口的 ST_KEY_H_CALC 与 COMMIT 等待 512 拍衔接**：sm4_key_exp.sv 行 634（ST_KEY_H_CALC 尾拍 `w_h_wait_cnt <= 10'd512`）与行 658（ST_KEY_COMMIT 翻转条件 `i_ctx_idle[w_sid] && (w_h_wait_cnt == 10'd0)`） |
| 状态 | **OPEN**（交经理派修裁决修复方向 A/B，见 §4） |

## 1. 现象（守卫已放宽 200→1024 后复跑，归档 sim/logs/20261207_kat_m2m3_guardfix/）

```
[12275000][TEST] TC-KEY-1 : PASS 装载批 32 字未在 120 拍内完成（T-L2）      ← 装载通道正常
[12275000][TEST] TC-KEY-1 : PASS EXPAND+LOAD ≥ 105 拍（契约 ≥64，T-L7）    ← EXPAND+LOAD=105 拍正常
[KEY1] 阶段2：包边界释放（i_ctx_idle[1]=1），bank 翻转生效 ...
[12390000][FAIL] TC-KEY-1 : sid=1 RK[0] exp=5390401c act=f12186f9  ← 观测点2：期望新钥(GCM-D05) 实读旧钥(KAT)
[12395000][FAIL] TC-KEY-1 : sid=1 RK[0] exp=5390401c act=f12186f9  ← 观测点3：同上（共 64 处=2×32 字）
[TESTCASE] TC-KEY-1 : FAIL (mismatch=64)
TB_RESULT: FAIL (err=64)
```

失败模式与守卫放宽前（RK=X、err=4073）**完全不同**：RK 值全部为确定值（旧钥整表 32/32 原子一致），
无 X 态、无守卫超时、无装载比对失败。TC-ALG-2（RK KAT 128 处）PASS、TC-ALG-1A/1B（M3 加密链）PASS。

## 2. 定位（三层证据交叉）

1. **DUT 功能正确性排除**：同一 RTL 下 TC-ALG-2 RK 128/128 全对、tb_unit_sm4_enc_core TC-ALG-1B
   换钥后 CT'=KS1 20/20 全对，且 `[REKEY] sid1 bank_sel 1->0（换钥全程 579 拍，EXPAND→LOAD 32 字→COMMIT〔T-L7〕）`
   ——换钥在等待后**正确生效**。RK 扩展/装载/双 bank/加密均无功能缺陷。
2. **时序机制定位**（sm4_key_exp.sv R-M2-3 补口衔接处）：ST_KEY_H_CALC 尾拍装载
   `w_h_wait_cnt <= 10'd512`（行 634）；ST_KEY_COMMIT 翻转条件为
   `i_ctx_idle[w_sid] && (w_h_wait_cnt == 10'd0)`（行 658）——**512 拍固定等待与包边界条件是"与"关系**。
   TC-KEY-1 中边界释放发生在装载批完成后 20 拍（TB 行 565 等待窗），距 H_CALC 结束仅 ~52 拍，
   w_h_wait_cnt 尚余 ~460 拍 → 观测点2/3（边界释放后 +2/+3 拍）必读旧钥；按 T-L7 全程 579 拍推算，
   翻转点 ≈ key accept+579 拍 ≈ 14645000 ps，而仿真 12395000 ps 已结束（TB 未等到翻转）。
3. **契约分歧**：
   - 旧 T-L7 口径（TB 编码，tb_unit_sm4_key_exp.sv 行 574-593）：翻转唯一条件=i_ctx_idle，
     包边界释放后 T+1 生效（观测点1 允许旧钥、观测点2 起须新钥）。
   - R-M2-3 设计说明（m5_ghash_core_rtl_selfcheck.md §5）：「COMMIT 增加 w_h_wait_cnt（载 512>384 拍）
     固定等待——M5 H 幂预计算完成前不翻 bank……换钥低频、吞吐无关〔T-L7 口径〕」。
   - 两者张力：T-L7 明文「包级性能语义不变（……**包边界生效均不变**）」。若首个包边界早于 512 拍等待到期，
     新行为使换钥**推迟至后续包边界**生效（翻转条件每拍重检、绝不在包中途切换——"不在途切换"语义仍保持），
     与「首边界即生效」的旧口径分歧。属**规格歧义**，需经理/需求侧（晓意）裁决正式口径。

## 3. 期望 vs 实际

| 项 | 期望（TB 编码的旧 T-L7） | 实际（R-M2-3 补口后） |
|---|---|---|
| 换钥生效时机 | 包边界释放后 T+1 拍（首边界必生效） | max(包边界, 512 拍固定等待到期)+1 拍 |
| TC-KEY-1 观测点2/3 | 新钥 32/32 | 旧钥 32/32（exp=新 act=旧，64 处） |
| RK 扩展/装载/加密 | 正确 | 正确（TC-ALG-2/1A/1B 全绿） |
| 在途包保护（不中途切换） | 保持 | 保持 |

## 4. 修复建议（二选一，供经理派修裁决）

- **方案 A（若裁决 R1「翻转=无在途包 ∧ H 幂就绪，可晚于首边界」为正式口径）**：
  本单转**规格澄清**并降级/关闭，修复归 TB 侧：TC-KEY-1 生效观察按「max(包边界, 512 拍固定等待)+1」
  重锚定（参照 tb_unit_sm4_enc_core 的 t_wait_bank_flip 等待式观测），并同步更新 M2 自审 §7.2
  T-L7 契约文本（增补 512 拍固定等待条款）。
- **方案 B（若裁决 R2「换钥请求后首个包边界必生效」为硬契约）**：M2 RTL 修改 COMMIT 衔接
  （sm4_key_exp.sv 行 634/658 一带）：512 拍固定等待不得压后包边界生效。需与 M5 会签——
  确保翻转时 M5 对旧 H 幂的消费/新 H 幂预计算不被破坏（例如 M5 增加 h_valid/h_switch 握手
  替代固定等待，或翻转点改由 M5 预计算完成指示触发且保证不晚于首边界）。
- **红线**：验证侧不改 RTL；两方案均需经理派修后由对应责任人实施，小孙按新契约回归关闭。

## 5. 关闭判据（待经理裁决方案后执行）

- 方案 A：TC-KEY-1 生效观察重锚定后 tb_unit_sm4_key_exp 全绿（含原子性判据不变），T-L7 契约文本更新会签；
- 方案 B：RTL 修复后 TC-KEY-1 按旧口径（边界 T+1 生效）全绿，且 tb_unit_ghash_* 联合链回归不回退（M5 侧配合）；
- 无论何方案：tb_unit_sm4_key_exp/tb_unit_sm4_enc_core/tb_unit_gcm_ctr 三 TB 回归全绿收口。

## 6. 证据索引

- 复跑归档：sim/logs/20261207_kat_m2m3_guardfix/（D-2 新目录；console_full2.log、simv_tb_unit_sm4_key_exp.log、
  pass_fail_extract.log；服务器 10.10.30.100:/home/songwenlong/work/SM4_GCM/sim/logs/20261207_kat_m2m3_guardfix.tgz）
- 守卫放宽前失败基线：sim/logs/20261207_ghash/20261207_ghash/reg_tb_unit_sm4_key_exp.log（RK=X、err=4073）
- 换钥全程 579 拍实测：sim/logs/20261207_kat_m2m3_guardfix/20261207_kat_m2m3_guardfix/simv_tb_unit_sm4_enc_core.log（[REKEY]）
- TB 观察点编码：tb/unit/tb_unit_sm4_key_exp.sv 行 565（20 拍 COMMIT 等待）、574-593（T+1 生效观察）
- RTL 定位：rtl/sm4_key_exp/sm4_key_exp.sv 行 634、658；doc/m5_ghash_core_rtl_selfcheck.md §5；doc/m2_sm4_key_exp_rtl_selfcheck.md §7.2 T-L7

*起草：xiaosun（仿真验证）｜2026-12-07｜R-M2-8 移交项（TB 守卫疑点定性复跑）*
