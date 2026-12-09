# =============================================================================
# 文件：sim/vc_smoke/vcf_smoke.tcl
# 用途：VC Formal 端到端最小 smoke —— gcm_ctr（M4）BMC/证明链路打通（F1~F8 铺路）
# 语法依据：$VC_STATIC_HOME/doc/vcst/VC_Formal_Docs/Tcl_Templates/fpv.tcl
#           $VC_STATIC_HOME/doc/vcst/examples/FPV/FPV/solution/run.tcl
# 执行：cd /home/songwenlong/work/SM4_GCM && vcf -f sim/vc_smoke/vcf_smoke.tcl
# =============================================================================
set_fml_appmode FPV

# smoke 时限保护（单位 M=分钟，参照官方示例 5M/10M/15M）
set_fml_var fml_max_time 5M

# 无属性时降噪（官方模板要求）
set_message_severity -names NO_PROPERTIES_FOUND_FV  info
set_message_severity -names NO_PROPERTIES_FOUND_COV info

# ---- 编译/展开（RTL 只读；SVA 检查器 bind 挂载于 gcm_ctr_props.sv）----
read_file -top gcm_ctr -format sverilog -sva -vcs {-f sim/vc_smoke/files.f}

# ---- 时钟/复位（clk_data 200MHz；rst_data_n 异步低有效）----
create_clock clk_data -period 5
create_reset rst_data_n -sense low

# ---- 初态建立（官方模板 Mandatory）----
sim_run -stable
sim_save_reset

# ---- 最小证明（2 assert + 1 cover）----
check_fv -block

# ---- 结果汇总 ----
report_fv -list
exit
