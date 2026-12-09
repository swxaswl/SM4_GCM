# =============================================================================
# sim/vc_smoke/run_smoke.tcl —— VC Formal FPV 最小 BMC smoke（gcm_ctr M4，可删）
# 运行：vcf -f run_smoke.tcl（工作目录 sim/vc_smoke/，服务器侧 /home/songwenlong/work/SM4_GCM/sim/vc_smoke）
# 许可：SNPSLMD_LICENSE_FILE=/opt/synopsys2023/scl/scl/2023.09/admin/license/Synopsys.dat
# =============================================================================
set_fml_appmode FPV

# analyze：RTL 只读引用（不修改），smoke 属性文件在本目录（绝对路径，任意 cwd 可跑）
analyze -format sverilog -vcs {/home/songwenlong/work/SM4_GCM/rtl/gcm_ctr/gcm_ctr.sv gcm_ctr_smoke_top.sv}

# elaborate：顶层为 smoke 包装层（SVA 在其内，-sva 使能断言）
elaborate gcm_ctr_smoke_top -sva

# 时钟/复位（create_reset -sense 语义坑：sense 指复位有效极性，low=低有效）
create_clock clk_data -period 5
create_reset rst_data_n -sense low

# 复位态收敛并保存（sim_force -apply 仅用于到达复位态，sim_save_reset 后证明从该态起跑）
sim_force rst_data_n -apply 1'b0
sim_run -stable
sim_save_reset

# prove（BMC/证明引擎）→ 结果读取
# TCL 语法坑②：check_fv 缺省非阻塞（Block Mode: false），须 -block 同步等 prove 完成，
#             否则 report_fv 读到 not_run 且 exit 触发 ORCH_FATAL 'Unable to add VP'（编排被拆）
check_fv -block
report_fv -list > smoke_fv_report.txt

exit
