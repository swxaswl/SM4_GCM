# 缺陷单 DEF-2026-12-07-1：M4 gcm_ctr o_ctr_blocks 输出端口无驱动（块号输出恒 X）

| 项 | 内容 |
|---|---|
| 缺陷编号 | DEF-2026-12-07-1 |
| 发现日期 | 2026-12-07 |
| 发现人 | 小孙（仿真验证） |
| 发现阶段 | DUT 联调冒烟 TC-INFR-1（INFRA-1，D-2026-12-07-3 冻结基线后首次联调） |
| 缺陷分类 | **RTL 缺陷**（非验证环境问题、非规格歧义——接口契约在 RTL 头注释与 doc/m4_gcm_ctr_rtl_selfcheck.md 中均明确） |
| 严重级别 | 阻塞（TC-INFR-1 冒烟比对无法归零；M3 keystream 无法取到块号） |
| 影响文件 | rtl/gcm_ctr/gcm_ctr.sv（**红线：验证侧不改 RTL，由 RTL 责任人修复**） |
| 状态 | **FIXED**（2026-12-07，RTL 责任人 xiaohao 修复；证据见 §7；待小孙回归 TC-INFR-1 关闭、小刘交叉验证） |

## 1. 现象

TC-INFR-1 冒烟比对 **不一致数=18**（`[SMOKE] MISMATCH_COUNT=18`），18 处全部为
`o_ctr_blocks` 各槽块号 `act=xxxxxxxx...`（恒 X），其余检查项（o_j0、o_j0_valid、
o_ctr_valid 掩码、o_sid、o_err_len_overflow、IDLE 返回）**全部通过**：

```
[SMOKE][MISMATCH] TC-INFR-1A: beat0 slot0: 块号 exp={IV,2}=0000...0002 act=xxxxxxxx...
（1A×1 + 1B×4 + 1C×5 + 1D×8 = 18 处，均为块号槽位）
```

## 2. 定位（三层证据交叉）

1. **verilator 4.038 lint 独立告警**（sim/logs/20261207_tb_unit_gcm_ctr/lint_m4.log）：
   ```
   %Warning-UNDRIVEN: gcm_ctr.sv:55:41: Signal is not driven: 'o_ctr_blocks'
   %Warning-UNUSED:   gcm_ctr.sv:93:30: Signal is not used: 'w_ctr_blocks'
   ```
2. **RTL 代码审读**（gcm_ctr.sv）：时序块只写内部寄存器 `w_ctr_blocks`
   （行 108/140-143/171-174），**没有任何语句把 `w_ctr_blocks` 送到输出端口
   `o_ctr_blocks`**（行 55 仅声明；全文无 `o_ctr_blocks` 赋值/连接）。
   `w_j0`（行 92）同样只写不用（o_j0 在行 136 直接寄存，属冗余寄存器，一并提示）。
3. **仿真行为**：o_ctr_blocks 恒 X 与"输出未驱动"完全一致；而写入
   `w_ctr_blocks` 的块号序列（J0+1 起、每拍 +4）若引出即符合期望——接口契约
   （RTL 头注释行 19-21：「o_ctr_blocks 为寄存器输出…布局 [0*128 +: 128]={IV,c}…」）
   与实测期望完全对应，说明是**输出漏接**而非算法错误。

## 3. 期望 vs 实际

| 项 | 期望（golden GCM-D01 等推导） | 实际 |
|---|---|---|
| o_ctr_blocks 槽0..3 块号 | {IV,2},{IV,3},{IV,4},{IV,5}… 每拍 +4 | 全 X |
| o_j0 | {IV,32'h1} | 正确 |
| o_ctr_valid 掩码 | 尾拍截断正确 | 正确 |
| FSM 时序（J0 1 拍登记延迟、IDLE 返回） | 符合 M4 时序契约 | 正确 |

## 4. 修复建议（供 RTL 责任人，验证侧不动 RTL）

把 `w_ctr_blocks` 引出到端口，例如在组合输出段补
`o_ctr_blocks = w_ctr_blocks;`，或将行 140-143/171-174 的写入对象直接改为
`o_ctr_blocks`（注意与契约「寄存器输出」一致，保持 always_ff 直写端口即可）；
顺带清理 `w_j0`/`w_sid`/`w_ctr_blocks` 三处 UNUSED。

## 5. 关闭判据

RTL 修复后重跑 `make run TB=tb_unit_gcm_ctr`：TC-INFR-1 全部块号槽比对
MISMATCH_COUNT=0 且 TB_RESULT: PASS，归档 sim/logs/{日期}_tb_unit_gcm_ctr/ 后关闭本单。

## 6. 证据索引

- sim/logs/20261207_tb_unit_gcm_ctr/simv_tb_unit_gcm_ctr.log（MISMATCH_COUNT=18）
- sim/logs/20261207_tb_unit_gcm_ctr/lint_m4.log（UNDRIVEN/UNUSED）
- sim/logs/20261207_tb_unit_gcm_ctr/urg_report/（覆盖率，服务器侧明文）

## 7. 修复记录（RTL 责任人 xiaohao，2026-12-07，状态 OPEN→FIXED）

**改动**（采纳 §4 修复建议②：FF 直写端口 + 清冗余，diff 仅 rtl/gcm_ctr/gcm_ctr.sv 13 行增删，逐行说明见 doc/m4_gcm_ctr_rtl_selfcheck.md「缺陷修复记录」段）：

1. `w_ctr_blocks` 的 2 处 FF 写入（装载拍/推进拍）对象改为 `o_ctr_blocks`——补上输出驱动缺口，保持「寄存器输出」契约与原时序结构不变；
2. 复位段新增 `o_ctr_blocks <= '0;`（保持复位全清零语义）；
3. 清理只写不用的冗余寄存器 `w_sid`/`w_j0`/`w_ctr_blocks`（声明、复位、重复写入共 3 组），`o_j0`/`o_sid` 原寄存路径不动；
4. 不改接口端口名/宽度（冻结基线）、不动命名、不碰 M2/M3、不动 TB/仿真。

**证据**（修复后自测，10.10.30.100，脚本 scripts/remote_vlogan_check_m4_fix.py）：

| 项 | 修复前 | 修复后 | 判据 |
|---|---|---|---|
| vlogan 编译 | — | VLOGAN_EXIT=0，RTL error=0 / warning=0 | error=0 ✅ |
| verilator lint UNDRIVEN | 1（o_ctr_blocks） | **0** | =0 ✅ |
| verilator lint UNUSED | 3（w_sid/w_j0/w_ctr_blocks） | **0** | =0 ✅ |

- lint log：服务器 `sim/vlogan_m4_fix/lint_m4_fix.log`（空日志=零告警，VERILATOR_EXIT=0）
- vlogan log：服务器 `sim/vlogan_m4_fix/vlogan_m4_fix.log`

**待办**：小孙按 §5 关闭判据回归 TC-INFR-1（MISMATCH_COUNT=0 且 PASS）后关闭本单；小刘对本修复做交叉验证（CONFIRMED_FIXED / PARTIAL / REGRESSION）。
