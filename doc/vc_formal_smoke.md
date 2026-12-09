# VC Formal 端到端 smoke（gcm_ctr/M4）——2026-12-09 小豪
- **结论：端到端通**（R1）：`read_file`→`create_clock/create_reset`→`sim_run -stable/sim_save_reset`→`check_fv -block`→`report_fv -list` 全链跑通（13s/峰值1238MB，elaborate 0 error，2065 instances，SVA bind 收集正常）；RTL 只读，md5 `42f31872c1f4b7b5c891a3d77da9cb83` 与本地一致。
- 结果：`o_ctr_valid` 单调掩码断言 **proven(1s)**；cover(4块全有效) **covered depth=3**；初值断言 `!rst|=>` **vacuous**（工具约束 `rst_data_n==1`、前件永假，非 RTL 问题）。
- 命令模板：`source /opt/tools/synopsys/env.sh && export SNPSLMD_LICENSE_FILE=/opt/synopsys2023/scl/scl/2023.09/admin/license/Synopsys.dat && cd /home/songwenlong/work/SM4_GCM && vcf -f sim/vc_smoke/vcf_smoke.tcl`。
- 环境要点：vcf=V-2023.12-SP2（VC Static 壳；**必须 source env.sh**，否则 `VC_STATIC_HOME not set`）；许可 VC-FORMAL-FPV 99/0 可用（doc/vc_formal_license_probe.md）；Tcl 语法以 `$VC_STATIC_HOME/doc/vcst/VC_Formal_Docs/Tcl_Templates/fpv.tcl` + `examples/FPV/FPV/solution/run.tcl` 为准：`set_fml_appmode FPV` / `read_file -sva -vcs {-f files.f}` / `create_clock` / `create_reset -sense low` / `check_fv -block` / `report_fv -list`。
- F1~F8 排期输入：①声明 `create_reset` 后勿以 `!rst` 作属性前件（恒 vacuous），初值类属性改用初态语义；②本版 VCS SVA 不支持 `$initstate`（报 STASKEC_TIWFE）；③Tcl 出错时 vcf 停交互提示不退出，批跑须加 stdin 兜底 `exit`；④工具/许可无阻塞，F1~F8 可按计划铺开。
- 失败记录：B1（补 `$initstate` 初值断言增强）失败 1 次已归因并停止重试；证据 sim/vc_smoke/：`vcf_smoke_run.log`=R1 通过、`vcf_smoke_run_r2.log`=B1 根因、`gcm_ctr_props.sv`/`vcf_smoke.tcl`/`files.f`/`official_run_batch.tcl`。
- 风险：sim/vc_smoke/ 存在他方并发会话产物（`grid_probe.log`、`gcm_ctr_smoke_top.sv` 等，非本任务所建、未触碰），建议排期约定目录/命名隔离；我方挂死进程已清理（CLEANED）。
