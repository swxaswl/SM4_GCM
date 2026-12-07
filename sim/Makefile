# ============================================================
# SM4_GCM 仿真 Makefile（PROJECT_RULES §6）
# 服务器：10.10.30.100（VCS V-2023.12-SP1 + Verdi V-2023.12-SP2）
# 日常三命令：make run / make clean / make open_verdi
# 阶段可单独调用：flists run_analysis run_elaboration run_simulation
#                gen_tcl judge unit regression lint coverage coverage_all
# 用法：make run TB=tb_unit_gcm_ctr（缺省取 regression.list 首条；TOP= 为兼容旧写法）
# 产物隔离：vcs_work/（库/可执行/日志/vdb） waves/（FSDB）
# ============================================================

SHELL := /bin/bash
.SUFFIXES:

REG_LIST  := regression.list
VCS_WORK  := vcs_work
WAVES     := waves
LOG_DIR   := $(VCS_WORK)/log
LIB_RTL   := lib_rtl
LIB_TB    := lib_tb
FSDB_TCL  := dump_fsdb_vcs.tcl
PASS_MARK := TB_RESULT: PASS
PASS_MARK2:= ALL TESTS PASSED

# ---- TB 选择：TB={name} 显式指定；TOP= 兼容旧写法；缺省取 regression.list 首条
TOP ?=
ifeq ($(origin TB),undefined)
  ifneq ($(strip $(TOP)),)
    TB := $(TOP)
  else
    TB := $(shell sed -e 's/\#.*//' -e '/^[[:space:]]*$$/d' $(REG_LIST) | head -n1)
  endif
endif

# ---- TB 分析模式：split（默认，公共子集+单 TB 源）/ whole（tb 层整表）
TB_MODE ?= split

# ---- 工具与随机种子
SEED        ?= 1
VLOGAN ?= vlogan
VCS    ?= vcs
SIMV   ?= simv
VERDI  ?= verdi
URG    ?= urg

# ---- 编译选项（§6：-full64 -sverilog -timescale、-kdb、-debug_access+r、完整 -LDFLAGS）
# +define/* 只在 vlogan 侧给（§6）
TIMESCALE  ?= 1ns/1ps
DEFINES    ?=
VLOGAN_OPTS := -full64 -sverilog -timescale=$(TIMESCALE) -kdb $(addprefix +define+,$(DEFINES))
VCS_OPTS    := -full64 -sverilog -timescale=$(TIMESCALE) -kdb -debug_access+r \
               -LDFLAGS "-Wl,-E"
SIMV_OPTS   := -ucli -i $(VCS_WORK)/dump_fsdb_$(TB).tcl +fsdb+delta +ntb_random_seed=$(SEED)

# ---- 覆盖率（§6 {COVER_METRIC}，2026-12-04 修订含 branch）
COVER_METRIC := -cm line+cond+branch+fsm+tgl
# COV=1 时启用：设计 vdb=simv_$(TB).vdb（elab 阶段）；测试 vdb=cov_$(TB).vdb（sim 阶段）
ifeq ($(COV),1)
# VCS V-2023.12 语义实测（2026-12-07）：-cm_dir X 产出 X.vdb，-cm_name 为 vdb 内测试名；
# 双 vdb（设计 vdb + 测试 vdb）需 -cm_dir 分别给 vdb 基名（见 sim/logs/20261207_tb_unit_gcm_ctr/）
VCS_OPTS  += $(COVER_METRIC) -cm_dir $(VCS_WORK)/simv_$(TB) -cm_name simv_$(TB)
SIMV_OPTS += $(COVER_METRIC) -cm_dir $(VCS_WORK)/cov_$(TB) -cm_name cov_$(TB)
endif

.PHONY: run clean open_verdi flists run_analysis run_elaboration run_simulation \
        gen_tcl judge unit regression lint coverage coverage_all help

# ============================================================
# 日常命令 1/3：make run —— 串联入口（analysis -> elaboration -> simulation -> judge）
# ============================================================
run:
	@echo "==== [RUN] TB=$(TB) (SEED=$(SEED)) ===="
	@$(MAKE) --no-print-directory flists
	@$(MAKE) --no-print-directory run_analysis
	@$(MAKE) --no-print-directory run_elaboration
	@$(MAKE) --no-print-directory gen_tcl
	@$(MAKE) --no-print-directory run_simulation
	@$(MAKE) --no-print-directory judge

# ============================================================
# 日常命令 2/3：make clean —— 清全部仿真产物（只动 sim/ 内）
# ============================================================
clean:
	rm -rf $(VCS_WORK) $(WAVES)
	@echo "==== [CLEAN] vcs_work/ waves/ removed ===="

# ============================================================
# 日常命令 3/3：make open_verdi —— 生成 Verdi 打开脚本（只生成脚本，不开 GUI）
# ============================================================
open_verdi: $(VCS_WORK)/open_verdi_$(TB).sh
	@echo "==== [VERDI] 脚本已生成（不在本流程内启动 GUI）===="
	@cat $(VCS_WORK)/open_verdi_$(TB).sh

$(VCS_WORK)/open_verdi_$(TB).sh: | $(VCS_WORK)
	@printf '%s\n' \
	  '#!/bin/bash' \
	  '# 由 make open_verdi 生成：Verdi 波形/调试打开命令' \
	  'cd "$$(dirname "$$0")/.."' \
	  '$(VERDI) -sverilog -dbdir $(VCS_WORK)/simv_$(TB).daidir/kdb -ssf $(WAVES)/$(TB).fsdb \' \
	  '  -logfile $(LOG_DIR)/verdi_$(TB).log &' \
	  > $@
	@chmod +x $@

# ============================================================
# 阶段 0：filelist 分流（lib/ip/rtl -> lib_rtl；tb 公共子集+单 TB 源 -> lib_tb）
# ============================================================
flists: | $(VCS_WORK) $(WAVES) $(LOG_DIR)
	@rm -f $(VCS_WORK)/flist_$(LIB_RTL).f $(VCS_WORK)/flist_tb_all.f
	@touch $(VCS_WORK)/flist_$(LIB_RTL).f
	@awk ' \
	  /^[[:space:]]*#LAYER:[[:space:]]*(lib|ip|rtl)/ { lay="rtl"; next } \
	  /^[[:space:]]*#LAYER:[[:space:]]*tb/           { lay="tb";  next } \
	  /^[[:space:]]*#LAYER:/                        { lay="";   next } \
	  /^[[:space:]]*(#|$$)/                         { next } \
	  { if (lay=="rtl") print > "$(VCS_WORK)/flist_$(LIB_RTL).f"; \
	    else if (lay=="tb") print > "$(VCS_WORK)/flist_tb_all.f" }' filelist
	@rm -f $(VCS_WORK)/flist_$(LIB_TB).f
	@if [ "$(TB_MODE)" = "whole" ]; then \
	   cp $(VCS_WORK)/flist_tb_all.f $(VCS_WORK)/flist_$(LIB_TB).f; \
	   echo "[FLISTS] TB_MODE=whole：tb 层整表进 $(LIB_TB)"; \
	 else \
	   grep -v -E '/tb/(unit|feature|top)/tb_[^/]*\.sv$$' $(VCS_WORK)/flist_tb_all.f \
	     > $(VCS_WORK)/flist_$(LIB_TB).f || true; \
	   tb_src=""; \
	   for d in unit feature top; do \
	     if [ -f ../tb/$$d/$(TB).sv ]; then tb_src=../tb/$$d/$(TB).sv; fi; \
	   done; \
	   if [ -n "$$tb_src" ]; then \
	     echo "$$tb_src" >> $(VCS_WORK)/flist_$(LIB_TB).f; \
	     echo "[FLISTS] $(LIB_TB) = TB 公共子集 + $$tb_src"; \
	   else \
	     echo "[FLISTS][ERROR] 未找到 TB 源 ../tb/{unit,feature,top}/$(TB).sv"; exit 1; \
	   fi; \
	 fi
	@echo "[FLISTS] $(LIB_RTL) 文件数: $$(grep -c . $(VCS_WORK)/flist_$(LIB_RTL).f)"

# ============================================================
# 阶段 1：run_analysis（vlogan；RTL+公共包一次进 lib_rtl，TB 公共子集+单 TB 源进 lib_tb）
# ============================================================
run_analysis: flists
	@echo "==== [ANALYSIS] vlogan $(LIB_RTL) ===="
	@if [ -s $(VCS_WORK)/flist_$(LIB_RTL).f ]; then \
	   $(VLOGAN) $(VLOGAN_OPTS) -work $(LIB_RTL) -f $(VCS_WORK)/flist_$(LIB_RTL).f \
	     -l $(LOG_DIR)/vlogan_$(LIB_RTL).log || exit 1; \
	 else \
	   echo "[ANALYSIS] $(LIB_RTL) 层为空（RTL 未交付），跳过（非错误）"; \
	 fi
	@echo "==== [ANALYSIS] vlogan $(LIB_TB) ===="
	@$(VLOGAN) $(VLOGAN_OPTS) -work $(LIB_TB) -f $(VCS_WORK)/flist_$(LIB_TB).f \
	  -l $(LOG_DIR)/vlogan_$(LIB_TB).log

# ============================================================
# 阶段 2：run_elaboration（vcs -top $(TB)）
# ============================================================
run_elaboration:
	@echo "==== [ELABORATION] vcs -top $(TB) ===="
	@$(VCS) $(VCS_OPTS) -top $(TB) \
	   -o $(VCS_WORK)/simv_$(TB) -Mdir=$(VCS_WORK)/csrc_$(TB) \
	   -l $(LOG_DIR)/vcs_$(TB).log

# ============================================================
# 阶段 3a：gen_tcl（sed 注入 @FSDB@/@TOP@ 生成 dump_fsdb_$(TB).tcl）
# ============================================================
gen_tcl: | $(VCS_WORK) $(WAVES)
	@sed -e 's|@FSDB@|$(WAVES)/$(TB).fsdb|' -e 's|@TOP@|$(TB)|' \
	  $(FSDB_TCL) > $(VCS_WORK)/dump_fsdb_$(TB).tcl
	@echo "[TCL] $(VCS_WORK)/dump_fsdb_$(TB).tcl generated"

# ============================================================
# 阶段 3b：run_simulation（simv -ucli -i dump tcl +fsdb+delta）
# ============================================================
run_simulation: gen_tcl
	@echo "==== [SIMULATION] simv TB=$(TB) ===="
	@cd . && ./$(VCS_WORK)/simv_$(TB) $(SIMV_OPTS) -l $(LOG_DIR)/simv_$(TB).log
	@# 工具杂散文件归置（§6 产物隔离：不污染 sim/ 根目录）
	@for f in ucli.key novas_dump.log novas.rc verdiLog; do \
	   if [ -e $$f ]; then mv -f $$f $(VCS_WORK)/; fi; \
	 done

# ============================================================
# 阶段 4：judge —— 逐用例判定（§6：任一失败必须非零退出）
# ============================================================
judge:
	@echo "==== [JUDGE] $(TB) ===="
	@log=$(LOG_DIR)/simv_$(TB).log; \
	 fail=0; \
	 if [ ! -f $$log ]; then echo "[JUDGE] 缺少仿真日志 $$log"; exit 1; fi; \
	 grep -E '^\[TESTCASE\]' $$log || true; \
	 if grep -E '\[TESTCASE\].*FAIL' $$log >/dev/null 2>&1; then \
	   echo "[JUDGE] 存在 FAIL 用例"; fail=1; \
	 fi; \
	 if ! grep -q '$(PASS_MARK)' $$log; then \
	   echo "[JUDGE] 未找到 PASS 标记 '$(PASS_MARK)'"; fail=1; \
	 fi; \
	 if [ $$fail -ne 0 ]; then \
	   echo "$(TB)_RESULT: FAIL"; exit 1; \
	 fi; \
	 echo "$(TB)_RESULT: PASS"

# ============================================================
# unit / regression（§7.5 回归门禁：任何 RTL 改动跑完整 make run 并存日志）
# ============================================================
unit:
	@$(MAKE) --no-print-directory run TB=$$(sed -e 's/\#.*//' -e '/^[[:space:]]*$$/d' $(REG_LIST) | grep '^tb_unit_' | head -n1)

regression:
	@echo "==== [REGRESSION] 开始 ===="; \
	total=0; pass=0; failn=0; failed=""; \
	for tb in $$(sed -e 's/\#.*//' -e '/^[[:space:]]*$$/d' $(REG_LIST)); do \
	  total=$$((total+1)); \
	  if $(MAKE) --no-print-directory run TB=$$tb > $(LOG_DIR)/reg_$$tb.log 2>&1; then \
	    pass=$$((pass+1)); echo "[REGRESSION] $$tb : PASS"; \
	  else \
	    failn=$$((failn+1)); failed="$$failed $$tb"; echo "[REGRESSION] $$tb : FAIL (见 $(LOG_DIR)/reg_$$tb.log)"; \
	  fi; \
	done; \
	echo "==== [REGRESSION] total=$$total pass=$$pass fail=$$failn ===="; \
	if [ $$failn -ne 0 ]; then echo "[REGRESSION] 失败用例:$$failed"; exit 1; fi

# ============================================================
# lint（§6：verilator 优先、svlint 兜底；皆无则跳过并提示，不用 || true 吞错）
# 对象：lib_rtl 层可综合 RTL（lint 面向 RTL；TB 的 SV class 不适用 verilator lint）
# ============================================================
lint: flists
	@if [ ! -s $(VCS_WORK)/flist_$(LIB_RTL).f ]; then \
	   echo "[LINT] RTL 层为空（M4 RTL 未交付），无可 lint 对象，跳过"; exit 0; \
	 fi; \
	 if command -v verilator >/dev/null 2>&1; then \
	   echo "[LINT] verilator --lint-only（优先）"; \
	   rtl_top=$$(sed -e 's/\#.*//' $(VCS_WORK)/flist_$(LIB_RTL).f | grep -v '_pkg\.sv$$' | head -n1 | xargs -r basename | sed 's/\.sv$$//'); \
	   verilator --lint-only -sv -Wall -f $(VCS_WORK)/flist_$(LIB_RTL).f \
	     --top-module $$rtl_top -I../rtl || exit 1; \
	 elif command -v svlint >/dev/null 2>&1; then \
	   echo "[LINT] svlint（兜底）"; \
	   svlint $$(sed -e 's/\#.*//' $(VCS_WORK)/flist_$(LIB_RTL).f) || exit 1; \
	 else \
	   echo "[LINT] verilator 与 svlint 均不可用，跳过静态检查（提示：请安装其一）"; \
	 fi

# ============================================================
# 覆盖率（§6：urg -dir 同时给设计 vdb 与测试 vdb，缺一为空报告）
# ============================================================
coverage:
	@$(MAKE) --no-print-directory run_analysis
	@$(MAKE) --no-print-directory run_elaboration COV=1
	@$(MAKE) --no-print-directory run_simulation COV=1
	@echo "==== [COVERAGE] urg ===="
	@# urg 真实二进制选项为 -report（2026-12-07 实测 urg1 V-2023.12-SP1；-reportdir 不识别）
	@$(URG) -dir $(VCS_WORK)/simv_$(TB).vdb $(VCS_WORK)/cov_$(TB).vdb \
	  -report $(LOG_DIR)/urg_$(TB) -format both
	@echo "[COVERAGE] 报告: $(LOG_DIR)/urg_$(TB)"

coverage_all:
	@for tb in $$(sed -e 's/\#.*//' -e '/^[[:space:]]*$$/d' $(REG_LIST)); do \
	  $(MAKE) --no-print-directory coverage TB=$$tb || exit 1; \
	done

# ============================================================
# 目录
# ============================================================
$(VCS_WORK) $(WAVES) $(LOG_DIR):
	@mkdir -p $@

help:
	@echo "make run [TB=name] [SEED=n]  - 串联入口（analysis->elaboration->simulation->judge）"
	@echo "make clean                   - 清 vcs_work/ 与 waves/"
	@echo "make open_verdi              - 生成 Verdi 打开脚本（不开 GUI）"
	@echo "阶段: flists run_analysis run_elaboration gen_tcl run_simulation judge lint regression unit coverage coverage_all"
