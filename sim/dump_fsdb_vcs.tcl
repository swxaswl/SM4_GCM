# ============================================================
# FSDB 转储静态模板（PROJECT_RULES §6）
# 占位符：@FSDB@ = FSDB 输出路径（waves/<TB>.fsdb）；@TOP@ = TB 顶层名
# 由 make gen_tcl 用 sed 注入生成 vcs_work/dump_fsdb_<TB>.tcl
# 刻意不设 +define+DUMP_FSDB，避免 TB 侧宏与 UCLI 重复转储同一文件
# ============================================================
fsdbDumpfile "@FSDB@"
fsdbDumpvars 0 @TOP@ +all
run
exit
