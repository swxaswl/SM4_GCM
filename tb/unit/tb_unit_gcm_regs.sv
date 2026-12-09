//======================================================================
// tb/unit/tb_unit_gcm_regs.sv — M8 gcm_regs 单元测试平台
// 覆盖：TC-LITE-1（#41 全遍历）、TC-OBS-1（#63 M8 计数器部分）、
//       KEY/IV 装载侧带时序（M8 自审 §1/§7.4）、软复位自清零（TC-RST-1r 部分）
// 依据：doc/icd_draft_v0.1.md §7（v0.5 冻结映射 = 期望值唯一来源〔规则 §7.3〕）；
//       doc/m8_gcm_regs_rtl_selfcheck.md §7.1~§7.4（W1C 同拍置位优先 / 32b 自然
//       回绕〔②-5〕/ 保留地址写忽略读 0 恒 OKAY / 侧带装载时序）；
//       doc/verification_plan_draft_v0.3.md（E1/E6 合并计数口径〔D-13〕：M8 侧
//       i_err_pulse 为已合并单脉冲口，TB 按脉冲 1:1 核对）
// 红线：期望值只来自 ICD §7 冻结映射；只用 DUT 端口、不读内部信号生成期望；
//       不改 RTL。VERSION 数值编码 ICD 未冻结（仅"版本编码"RO 语义），按
//       RO/稳定/写忽略核对并记录实测值（观察项，不作硬判据）。
// PASS 标记（§6）：ALL TESTS PASSED / TB_RESULT: PASS
// 编制：小孙（仿真验证）| 日期：2026-12-07
//======================================================================
`timescale 1ns / 1ps

module tb_unit_gcm_regs;

  import tb_utils_pkg::*;

  //--------------------------------------------------------------------
  // ICD §7 冻结地址常量（独立于 RTL pkg 抄写，期望值唯一依据）
  //--------------------------------------------------------------------
  // §7.1 全局寄存器（基址 0x000）
  localparam logic [11:0] A_VERSION       = 12'h000;
  localparam logic [11:0] A_CTRL          = 12'h004;
  localparam logic [11:0] A_STATUS        = 12'h008;
  localparam logic [11:0] A_ERR_FLAG      = 12'h00C;
  localparam logic [11:0] A_ERR_MASK      = 12'h010;
  localparam logic [11:0] A_ENC_PKT_CNT   = 12'h020;
  localparam logic [11:0] A_DEC_PKT_CNT   = 12'h024;
  localparam logic [11:0] A_TAG_FAIL_CNT  = 12'h028;
  localparam logic [11:0] A_ERR_OVF_CNT   = 12'h02C;
  localparam logic [11:0] A_ERR_MIS_CNT   = 12'h030;
  localparam logic [11:0] A_ERR_AAD0_CNT  = 12'h034;
  localparam logic [11:0] A_ERR_SID_CNT   = 12'h038;
  localparam logic [11:0] A_PERF_BYTE_CNT = 12'h03C;
  localparam logic [11:0] A_DBG_LAST_SID  = 12'h040;
  localparam logic [11:0] A_DBG_LAST_LEN  = 12'h044;
  localparam logic [11:0] A_DBG_FSM_STATE = 12'h048;
  localparam logic [11:0] A_DBG_SNAP_TRIG = 12'h04C;
  // §7.2 每流上下文偏移（n=0..3，基址 0x100+n*0x40）
  localparam logic [11:0] O_KEY_W0     = 12'h000;
  localparam logic [11:0] O_KEY_W1     = 12'h004;
  localparam logic [11:0] O_KEY_W2     = 12'h008;
  localparam logic [11:0] O_KEY_W3     = 12'h00C;
  localparam logic [11:0] O_IV_W0      = 12'h010;
  localparam logic [11:0] O_IV_W1      = 12'h014;
  localparam logic [11:0] O_IV_W2      = 12'h018;
  localparam logic [11:0] O_CTX_CTRL   = 12'h01C;
  localparam logic [11:0] O_CTX_STATUS = 12'h020;

  localparam int NSTRM = 4;   // 〔②-22〕
  localparam logic [1:0] RESP_OKAY = 2'b00;

  function automatic logic [11:0] ctx_a(input int n, input logic [11:0] off);
    return 12'h100 + (n * 12'h040) + off;
  endfunction

  //--------------------------------------------------------------------
  // DUT 接口信号（gcm_regs，clk_cfg 单域）
  //--------------------------------------------------------------------
  logic clk_cfg;
  logic rst_cfg_n;

  logic [11:0]  s_axi_awaddr;
  logic         s_axi_awvalid;
  logic         s_axi_awready;
  logic [31:0]  s_axi_wdata;
  logic [3:0]   s_axi_wstrb;
  logic         s_axi_wvalid;
  logic         s_axi_wready;
  logic [1:0]   s_axi_bresp;
  logic         s_axi_bvalid;
  logic         s_axi_bready;
  logic [11:0]  s_axi_araddr;
  logic         s_axi_arvalid;
  logic         s_axi_arready;
  logic [31:0]  s_axi_rdata;
  logic [1:0]   s_axi_rresp;
  logic         s_axi_rvalid;
  logic         s_axi_rready;

  logic         o_ctrl_mode;
  logic         o_ctrl_core_en;
  logic         o_soft_rst_req;
  logic [5:0]   o_err_mask;
  logic         o_snap_trig;

  logic [NSTRM-1:0]     o_key_valid;
  logic [NSTRM*128-1:0] o_key_data;
  logic [NSTRM-1:0]     o_iv_init_valid;
  logic [NSTRM*96-1:0]  o_iv_init;

  logic           i_busy;
  logic           i_enc_active;
  logic           i_dec_active;
  logic [NSTRM-1:0]   i_ctx_busy;
  logic [NSTRM*4-1:0] i_cur_iv_low;
  logic [1:0]     i_dbg_last_sid;
  logic [31:0]    i_dbg_last_len;
  logic [7:0]     i_dbg_fsm_state;
  logic           i_enc_pkt_inc;
  logic           i_dec_pkt_inc;
  logic [5:0]     i_err_pulse;
  logic [7:0]     i_perf_byte_add;

  gcm_regs u_dut (
    .clk_cfg          (clk_cfg),
    .rst_cfg_n        (rst_cfg_n),
    .s_axi_awaddr     (s_axi_awaddr),
    .s_axi_awvalid    (s_axi_awvalid),
    .s_axi_awready    (s_axi_awready),
    .s_axi_wdata      (s_axi_wdata),
    .s_axi_wstrb      (s_axi_wstrb),
    .s_axi_wvalid     (s_axi_wvalid),
    .s_axi_wready     (s_axi_wready),
    .s_axi_bresp      (s_axi_bresp),
    .s_axi_bvalid     (s_axi_bvalid),
    .s_axi_bready     (s_axi_bready),
    .s_axi_araddr     (s_axi_araddr),
    .s_axi_arvalid    (s_axi_arvalid),
    .s_axi_arready    (s_axi_arready),
    .s_axi_rdata      (s_axi_rdata),
    .s_axi_rresp      (s_axi_rresp),
    .s_axi_rvalid     (s_axi_rvalid),
    .s_axi_rready     (s_axi_rready),
    .o_ctrl_mode      (o_ctrl_mode),
    .o_ctrl_core_en   (o_ctrl_core_en),
    .o_soft_rst_req   (o_soft_rst_req),
    .o_err_mask       (o_err_mask),
    .o_snap_trig      (o_snap_trig),
    .o_key_valid      (o_key_valid),
    .o_key_data       (o_key_data),
    .o_iv_init_valid  (o_iv_init_valid),
    .o_iv_init        (o_iv_init),
    .i_busy           (i_busy),
    .i_enc_active     (i_enc_active),
    .i_dec_active     (i_dec_active),
    .i_ctx_busy       (i_ctx_busy),
    .i_cur_iv_low     (i_cur_iv_low),
    .i_dbg_last_sid   (i_dbg_last_sid),
    .i_dbg_last_len   (i_dbg_last_len),
    .i_dbg_fsm_state  (i_dbg_fsm_state),
    .i_enc_pkt_inc    (i_enc_pkt_inc),
    .i_dec_pkt_inc    (i_dec_pkt_inc),
    .i_err_pulse      (i_err_pulse),
    .i_perf_byte_add  (i_perf_byte_add)
  );

  //--------------------------------------------------------------------
  // 时钟/复位（clk_cfg 100MHz；rst_cfg_n 异步低有效）
  //--------------------------------------------------------------------
  initial clk_cfg = 1'b0;
  always #5.0 clk_cfg = ~clk_cfg;

  initial begin
    rst_cfg_n = 1'b0;
    #100;
    rst_cfg_n = 1'b1;
  end

  // 驱动信号初始化（防 X 传播进激励口）
  initial begin
    s_axi_awaddr = '0; s_axi_awvalid = 1'b0;
    s_axi_wdata  = '0; s_axi_wstrb = '0; s_axi_wvalid = 1'b0;
    s_axi_bready = 1'b0;
    s_axi_araddr = '0; s_axi_arvalid = 1'b0; s_axi_rready = 1'b0;
    i_busy = 1'b0; i_enc_active = 1'b0; i_dec_active = 1'b0;
    i_ctx_busy = '0; i_cur_iv_low = '0;
    i_dbg_last_sid = '0; i_dbg_last_len = '0; i_dbg_fsm_state = '0;
    i_enc_pkt_inc = 1'b0; i_dec_pkt_inc = 1'b0;
    i_err_pulse = '0; i_perf_byte_add = '0;
  end

  //--------------------------------------------------------------------
  // 自检记分板 + 用例判定（§7.2）
  //--------------------------------------------------------------------
  tb_scoreboard sb = new();   // 声明即建（防与 main 初值竞争）
  string        cur_tc;
  int           tc_err_base;
  int unsigned  n_tc_pass;
  int unsigned  n_tc_fail;
  int unsigned  rw_total;   // 写读一致率统计（TC-LITE-1 验收指标）
  int unsigned  rw_match;



  task automatic tc_begin(input string tc);
    cur_tc      = tc;
    tc_err_base = sb.err_cnt;
    $display("==== [TC-Begin] %s ====", tc);
  endtask

  task automatic tc_end();
    if (sb.err_cnt == tc_err_base) begin
      n_tc_pass++;
      $display("[TESTCASE] %s : PASS (err=0)", cur_tc);
    end else begin
      n_tc_fail++;
      $display("[TESTCASE] %s : FAIL (err=%0d)", cur_tc, sb.err_cnt - tc_err_base);
      sb.report_first_fail();
    end
  endtask

  // 32b 读值比对（写读一致性计数）
  task automatic chk32(input string msg, input logic [31:0] got, input logic [31:0] exp);
    rw_total++;
    if (got !== exp) begin
      sb.fail(cur_tc, $sformatf("%s: got=0x%08h exp=0x%08h", msg, got, exp));
    end else begin
      rw_match++;
    end
  endtask

  task automatic chk_bit(input string msg, input logic got, input logic exp);
    rw_total++;
    if (got !== exp) begin
      sb.fail(cur_tc, $sformatf("%s: got=%0b exp=%0b", msg, got, exp));
    end else begin
      rw_match++;
    end
  endtask

  //--------------------------------------------------------------------
  // AXI-Lite BFM（negedge 驱动 / posedge 采样；响应恒判 OKAY〔ICD §7.3〕）
  //   axi_wr         ：AW+W 同拍
  //   axi_wr_aw_first：AW 先、W 后
  //   axi_wr_w_first ：W 先、AW 后
  //   axi_wr_pulse   ：写提交沿同拍给 i_err_pulse（W1C 同拍置位优先语义用）
  //   axi_rd         ：读并返回数据
  //--------------------------------------------------------------------
  task automatic b_resp_check(input logic [1:0] resp, input string kind);
    if (resp !== RESP_OKAY)
      sb.fail(cur_tc, $sformatf("%s: 响应非 OKAY（ICD §7.3 恒 OKAY）got=0x%0b", kind, resp));
  endtask

  task automatic axi_wr(input logic [11:0] addr, input logic [31:0] data,
                        input logic [3:0] strb = 4'hF);
    @(negedge clk_cfg);
    s_axi_awaddr  = addr;
    s_axi_awvalid = 1'b1;
    s_axi_wdata   = data;
    s_axi_wstrb   = strb;
    s_axi_wvalid  = 1'b1;
    s_axi_bready  = 1'b1;
    do @(posedge clk_cfg); while (!(s_axi_awready && s_axi_wready));
    @(negedge clk_cfg);
    s_axi_awvalid = 1'b0;
    s_axi_wvalid  = 1'b0;
    do @(posedge clk_cfg); while (!s_axi_bvalid);
    b_resp_check(s_axi_bresp, "WR");
    @(negedge clk_cfg);
    s_axi_bready = 1'b0;
  endtask

  task automatic axi_wr_aw_first(input logic [11:0] addr, input logic [31:0] data,
                                 input logic [3:0] strb = 4'hF);
    @(negedge clk_cfg);
    s_axi_awaddr  = addr;
    s_axi_awvalid = 1'b1;
    s_axi_bready  = 1'b1;
    do @(posedge clk_cfg); while (!s_axi_awready);
    @(negedge clk_cfg);
    s_axi_awvalid = 1'b0;
    repeat (2) @(negedge clk_cfg);          // W 半部滞后 2 拍
    s_axi_wdata  = data;
    s_axi_wstrb  = strb;
    s_axi_wvalid = 1'b1;
    do @(posedge clk_cfg); while (!s_axi_wready);
    @(negedge clk_cfg);
    s_axi_wvalid = 1'b0;
    do @(posedge clk_cfg); while (!s_axi_bvalid);
    b_resp_check(s_axi_bresp, "WR(AW-first)");
    @(negedge clk_cfg);
    s_axi_bready = 1'b0;
  endtask

  task automatic axi_wr_w_first(input logic [11:0] addr, input logic [31:0] data,
                                input logic [3:0] strb = 4'hF);
    @(negedge clk_cfg);
    s_axi_wdata  = data;
    s_axi_wstrb  = strb;
    s_axi_wvalid = 1'b1;
    s_axi_bready = 1'b1;
    do @(posedge clk_cfg); while (!s_axi_wready);
    @(negedge clk_cfg);
    s_axi_wvalid = 1'b0;
    repeat (2) @(negedge clk_cfg);          // AW 半部滞后 2 拍
    s_axi_awaddr  = addr;
    s_axi_awvalid = 1'b1;
    do @(posedge clk_cfg); while (!s_axi_awready);
    @(negedge clk_cfg);
    s_axi_awvalid = 1'b0;
    do @(posedge clk_cfg); while (!s_axi_bvalid);
    b_resp_check(s_axi_bresp, "WR(W-first)");
    @(negedge clk_cfg);
    s_axi_bready = 1'b0;
  endtask

  // 写提交沿与 i_err_pulse 同拍（同拍置位优先语义专用）
  task automatic axi_wr_pulse(input logic [11:0] addr, input logic [31:0] data,
                              input logic [3:0] strb, input logic [5:0] pulse);
    @(negedge clk_cfg);
    s_axi_awaddr  = addr;
    s_axi_awvalid = 1'b1;
    s_axi_wdata   = data;
    s_axi_wstrb   = strb;
    s_axi_wvalid  = 1'b1;
    s_axi_bready  = 1'b1;
    i_err_pulse   = pulse;
    do @(posedge clk_cfg); while (!(s_axi_awready && s_axi_wready));
    @(negedge clk_cfg);
    s_axi_awvalid = 1'b0;
    s_axi_wvalid  = 1'b0;
    i_err_pulse   = 6'h0;
    do @(posedge clk_cfg); while (!s_axi_bvalid);
    b_resp_check(s_axi_bresp, "WR(pulse)");
    @(negedge clk_cfg);
    s_axi_bready = 1'b0;
  endtask

  task automatic axi_rd(input logic [11:0] addr, output logic [31:0] data);
    logic [1:0] resp;
    @(negedge clk_cfg);
    s_axi_araddr  = addr;
    s_axi_arvalid = 1'b1;
    s_axi_rready  = 1'b1;
    do @(posedge clk_cfg); while (!s_axi_arready);
    @(negedge clk_cfg);
    s_axi_arvalid = 1'b0;
    do @(posedge clk_cfg); while (!s_axi_rvalid);
    data = s_axi_rdata;
    resp = s_axi_rresp;
    b_resp_check(resp, "RD");
    @(negedge clk_cfg);
    s_axi_rready = 1'b0;
  endtask

  // 读并比对（回读检查主入口）
  task automatic rd_chk(input logic [11:0] addr, input logic [31:0] exp, input string msg);
    logic [31:0] d;
    axi_rd(addr, d);
    chk32(msg, d, exp);
  endtask

  //--------------------------------------------------------------------
  // 事件激励（单拍脉冲：negedge 置位、跨 1 个 posedge、negedge 撤销）
  //--------------------------------------------------------------------
  task automatic pulse_err(input logic [5:0] bits);
    @(negedge clk_cfg); i_err_pulse = bits;
    @(negedge clk_cfg); i_err_pulse = 6'h0;
  endtask

  task automatic pulse_inc(input bit enc, input bit dec);
    @(negedge clk_cfg); i_enc_pkt_inc = enc; i_dec_pkt_inc = dec;
    @(negedge clk_cfg); i_enc_pkt_inc = 1'b0; i_dec_pkt_inc = 1'b0;
  endtask

  task automatic pulse_perf(input logic [7:0] add);
    @(negedge clk_cfg); i_perf_byte_add = add;
    @(negedge clk_cfg); i_perf_byte_add = 8'h0;
  endtask

  //--------------------------------------------------------------------
  // 观测输入驱动
  //--------------------------------------------------------------------
  task automatic drive_status(input bit busy, input bit enc, input bit dec);
    @(negedge clk_cfg);
    i_busy = busy; i_enc_active = enc; i_dec_active = dec;
    @(negedge clk_cfg);
  endtask

  task automatic drive_dbg(input logic [1:0] sid, input logic [31:0] len, input logic [7:0] fsm);
    @(negedge clk_cfg);
    i_dbg_last_sid = sid; i_dbg_last_len = len; i_dbg_fsm_state = fsm;
    @(negedge clk_cfg);
  endtask

  task automatic drive_ctx(input int n, input bit busy, input logic [3:0] ivlow);
    @(negedge clk_cfg);
    i_ctx_busy[n]          = busy;
    i_cur_iv_low[n*4 +: 4] = ivlow;
    @(negedge clk_cfg);
  endtask

  //--------------------------------------------------------------------
  // 主激励序列
  //--------------------------------------------------------------------
  logic [31:0] rd0, rd1;
  logic [31:0] cnt_b [8];
  int          n, k;

  initial begin : main
    logic [31:0] pat_k0, pat_k1, pat_k2, pat_k3, pat_i0, pat_i1, pat_i2;

    //------------------------------------------------------------------
    // TC-RST-1R-A：复位值（ICD §7 复位列）
    //------------------------------------------------------------------
    tc_begin("TC-RST-1R-A-RESET-VAL");
    @(posedge rst_cfg_n);
    repeat (4) @(negedge clk_cfg);
    rd_chk(A_CTRL,          32'h0000_0000, "CTRL reset=0");
    rd_chk(A_ERR_FLAG,      32'h0000_0000, "ERR_FLAG reset=0");
    rd_chk(A_ERR_MASK,      32'h0000_0000, "ERR_MASK reset=0");
    rd_chk(A_ENC_PKT_CNT,   32'h0000_0000, "ENC_PKT_CNT reset=0");
    rd_chk(A_DEC_PKT_CNT,   32'h0000_0000, "DEC_PKT_CNT reset=0");
    rd_chk(A_TAG_FAIL_CNT,  32'h0000_0000, "TAG_FAIL_CNT reset=0");
    rd_chk(A_ERR_OVF_CNT,   32'h0000_0000, "ERR_OVF_CNT reset=0");
    rd_chk(A_ERR_MIS_CNT,   32'h0000_0000, "ERR_MIS_CNT reset=0");
    rd_chk(A_ERR_AAD0_CNT,  32'h0000_0000, "ERR_AAD0_CNT reset=0");
    rd_chk(A_ERR_SID_CNT,   32'h0000_0000, "ERR_SID_CNT reset=0");
    rd_chk(A_PERF_BYTE_CNT, 32'h0000_0000, "PERF_BYTE_CNT reset=0");
    rd_chk(A_DBG_SNAP_TRIG, 32'h0000_0000, "DBG_SNAP_TRIG reset=0");
    for (n = 0; n < NSTRM; n++) begin
      rd_chk(ctx_a(n, O_KEY_W0),   32'h0, $sformatf("S%0d KEY_W0 reset=0", n));
      rd_chk(ctx_a(n, O_KEY_W3),   32'h0, $sformatf("S%0d KEY_W3 reset=0", n));
      rd_chk(ctx_a(n, O_IV_W0),    32'h0, $sformatf("S%0d IV_W0 reset=0", n));
      rd_chk(ctx_a(n, O_IV_W2),    32'h0, $sformatf("S%0d IV_W2 reset=0", n));
      rd_chk(ctx_a(n, O_CTX_CTRL), 32'h0, $sformatf("S%0d CTX_CTRL reset=0", n));
    end
    // VERSION：RO + 稳定（数值编码 ICD 未冻结，记录实测值为观察项）
    axi_rd(A_VERSION, rd0);
    axi_rd(A_VERSION, rd1);
    if (rd0 !== rd1) sb.fail(cur_tc, $sformatf("VERSION 不稳定: 0x%08h vs 0x%08h", rd0, rd1));
    $display("[INFO] VERSION 实测值=0x%08h（ICD §7 仅冻结'版本编码'RO 语义，数值为 M8 自定【AI 提案】，观察项）", rd0);
    chk_bit("o_ctrl_mode reset=0",  o_ctrl_mode,  1'b0);
    chk_bit("o_ctrl_core_en reset=0", o_ctrl_core_en, 1'b0);
    chk_bit("o_snap_trig reset=0",  o_snap_trig,  1'b0);
    if (o_key_valid !== 4'h0)     sb.fail(cur_tc, "o_key_valid 复位非 0");
    if (o_iv_init_valid !== 4'h0) sb.fail(cur_tc, "o_iv_init_valid 复位非 0");
    tc_end();

    //------------------------------------------------------------------
    // TC-LITE-1A：逐寄存器写后读回全遍历（ICD §7 冻结映射，含 4 流上下文）
    //------------------------------------------------------------------
    tc_begin("TC-LITE-1A-WR-RD-SWEEP");
    // --- CTRL：[0]MODE [2]CORE_EN RW；[1]SOFT_RST 写 1 读 0（自清零）---
    axi_wr(A_CTRL, 32'h0000_0005);
    rd_chk(A_CTRL, 32'h0000_0005, "CTRL wr 0x5");
    chk_bit("o_ctrl_mode=1",    o_ctrl_mode,    1'b1);
    chk_bit("o_ctrl_core_en=1", o_ctrl_core_en, 1'b1);
    axi_wr(A_CTRL, 32'h0000_0003);
    rd_chk(A_CTRL, 32'h0000_0001, "CTRL wr 0x3（[1]SOFT_RST 读 0）");
    axi_wr(A_CTRL, 32'h0000_0002);
    rd_chk(A_CTRL, 32'h0000_0000, "CTRL wr 0x2（SOFT_RST 自清零，MODE/CORE_EN 跟写 0）");
    // --- ERR_MASK：6b RW（写全 1 读 0x3F，高位未实现读 0）---
    axi_wr(A_ERR_MASK, 32'h0000_003F);
    rd_chk(A_ERR_MASK, 32'h0000_003F, "ERR_MASK wr 0x3F");
    if (o_err_mask !== 6'h3F) sb.fail(cur_tc, "o_err_mask 输出与 ERR_MASK 写入不一致");
    axi_wr(A_ERR_MASK, 32'h0000_0015);
    rd_chk(A_ERR_MASK, 32'h0000_0015, "ERR_MASK wr 0x15");
    axi_wr(A_ERR_MASK, 32'hFFFF_FFFF);
    rd_chk(A_ERR_MASK, 32'h0000_003F, "ERR_MASK wr 全 1 → 高位读 0");
    axi_wr(A_ERR_MASK, 32'h0000_0000);
    rd_chk(A_ERR_MASK, 32'h0000_0000, "ERR_MASK wr 0");
    if (o_err_mask !== 6'h00) sb.fail(cur_tc, "o_err_mask 输出清 0 不一致");
    // --- DBG_SNAP_TRIG：1b RW ---
    axi_wr(A_DBG_SNAP_TRIG, 32'h0000_0001);
    rd_chk(A_DBG_SNAP_TRIG, 32'h0000_0001, "DBG_SNAP_TRIG wr 1");
    chk_bit("o_snap_trig=1", o_snap_trig, 1'b1);
    axi_wr(A_DBG_SNAP_TRIG, 32'h0000_0000);
    rd_chk(A_DBG_SNAP_TRIG, 32'h0000_0000, "DBG_SNAP_TRIG wr 0");
    chk_bit("o_snap_trig=0", o_snap_trig, 1'b0);
    // --- STATUS RO 直通：[0]BUSY [1]ENC_ACTIVE [2]DEC_ACTIVE ---
    drive_status(1'b1, 1'b0, 1'b1);
    rd_chk(A_STATUS, 32'h0000_0005, "STATUS busy=1,enc=0,dec=1");
    drive_status(1'b0, 1'b1, 1'b0);
    rd_chk(A_STATUS, 32'h0000_0002, "STATUS busy=0,enc=1,dec=0");
    drive_status(1'b0, 1'b0, 1'b0);
    rd_chk(A_STATUS, 32'h0000_0000, "STATUS 全 0");
    // --- DBG 观测 RO 直通 ---
    drive_dbg(2'b10, 32'hDEAD_BEEF, 8'hA5);
    rd_chk(A_DBG_LAST_SID,  32'h0000_0002, "DBG_LAST_SID=2（零扩展）");
    rd_chk(A_DBG_LAST_LEN,  32'hDEAD_BEEF, "DBG_LAST_LEN 直通");
    rd_chk(A_DBG_FSM_STATE, 32'h0000_00A5, "DBG_FSM_STATE=0xA5（零扩展）");
    drive_dbg(2'b11, 32'h1234_5678, 8'h5A);
    rd_chk(A_DBG_LAST_SID,  32'h0000_0003, "DBG_LAST_SID=3");
    rd_chk(A_DBG_LAST_LEN,  32'h1234_5678, "DBG_LAST_LEN 直通 2");
    rd_chk(A_DBG_FSM_STATE, 32'h0000_005A, "DBG_FSM_STATE=0x5A");
    // --- ERR_FLAG W1C：写 0x3F 无置位事件 → 读 0（详测在 TC-OBS-1C）---
    axi_wr(A_ERR_FLAG, 32'h0000_003F);
    rd_chk(A_ERR_FLAG, 32'h0000_0000, "ERR_FLAG 无事件时 W1C 读 0");
    // --- 计数器 RO（复位值 0，本阶段无事件）---
    rd_chk(A_ENC_PKT_CNT,   32'h0, "ENC_PKT_CNT=0");
    rd_chk(A_DEC_PKT_CNT,   32'h0, "DEC_PKT_CNT=0");
    rd_chk(A_TAG_FAIL_CNT,  32'h0, "TAG_FAIL_CNT=0");
    rd_chk(A_ERR_OVF_CNT,   32'h0, "ERR_OVF_CNT=0");
    rd_chk(A_ERR_MIS_CNT,   32'h0, "ERR_MIS_CNT=0");
    rd_chk(A_ERR_AAD0_CNT,  32'h0, "ERR_AAD0_CNT=0");
    rd_chk(A_ERR_SID_CNT,   32'h0, "ERR_SID_CNT=0");
    rd_chk(A_PERF_BYTE_CNT, 32'h0, "PERF_BYTE_CNT=0");
    // --- 每流上下文 0x100+n*0x40：KEY/IV/CTX_CTRL/CTX_STATUS ---
    for (n = 0; n < NSTRM; n++) begin
      pat_k0 = 32'hC0DE_0000 | (n << 12) | 32'h0001;
      pat_k1 = 32'hC0DE_0000 | (n << 12) | 32'h0002;
      pat_k2 = 32'hC0DE_0000 | (n << 12) | 32'h0003;
      pat_k3 = 32'hC0DE_0000 | (n << 12) | 32'h0004;
      pat_i0 = 32'h1000_0000 | (n << 8) | 32'h10;
      pat_i1 = 32'h1000_0000 | (n << 8) | 32'h20;
      pat_i2 = 32'h1000_0000 | (n << 8) | 32'h30;
      axi_wr(ctx_a(n, O_KEY_W0), pat_k0);
      axi_wr(ctx_a(n, O_KEY_W1), pat_k1);
      axi_wr(ctx_a(n, O_KEY_W2), pat_k2);
      axi_wr(ctx_a(n, O_KEY_W3), pat_k3);
      axi_wr(ctx_a(n, O_IV_W0),  pat_i0);
      axi_wr(ctx_a(n, O_IV_W1),  pat_i1);
      axi_wr(ctx_a(n, O_IV_W2),  pat_i2);
      rd_chk(ctx_a(n, O_KEY_W0), pat_k0, $sformatf("S%0d KEY_W0 写读", n));
      rd_chk(ctx_a(n, O_KEY_W1), pat_k1, $sformatf("S%0d KEY_W1 写读", n));
      rd_chk(ctx_a(n, O_KEY_W2), pat_k2, $sformatf("S%0d KEY_W2 写读", n));
      rd_chk(ctx_a(n, O_KEY_W3), pat_k3, $sformatf("S%0d KEY_W3 写读", n));
      rd_chk(ctx_a(n, O_IV_W0),  pat_i0, $sformatf("S%0d IV_W0 写读", n));
      rd_chk(ctx_a(n, O_IV_W1),  pat_i1, $sformatf("S%0d IV_W1 写读", n));
      rd_chk(ctx_a(n, O_IV_W2),  pat_i2, $sformatf("S%0d IV_W2 写读", n));
      // CTX_CTRL：[0]KEY_VALID [1]IV_RELOAD，[31:2] 读 0
      axi_wr(ctx_a(n, O_CTX_CTRL), 32'hFFFF_FFFF);
      rd_chk(ctx_a(n, O_CTX_CTRL), 32'h0000_0003, $sformatf("S%0d CTX_CTRL wr 全 1 → 读 0x3", n));
      axi_wr(ctx_a(n, O_CTX_CTRL), 32'h0000_0002);
      rd_chk(ctx_a(n, O_CTX_CTRL), 32'h0000_0002, $sformatf("S%0d CTX_CTRL wr 0x2", n));
      axi_wr(ctx_a(n, O_CTX_CTRL), 32'h0000_0000);
      rd_chk(ctx_a(n, O_CTX_CTRL), 32'h0000_0000, $sformatf("S%0d CTX_CTRL wr 0", n));
      // CTX_STATUS RO 直通：[0]CTX_BUSY [7:4]CUR_IV_LOW
      drive_ctx(n, 1'b1, 4'hA);
      rd_chk(ctx_a(n, O_CTX_STATUS), 32'h0000_00A1, $sformatf("S%0d CTX_STATUS busy=1,ivlow=0xA", n));
      drive_ctx(n, 1'b0, 4'h5);
      rd_chk(ctx_a(n, O_CTX_STATUS), 32'h0000_0050, $sformatf("S%0d CTX_STATUS busy=0,ivlow=0x5", n));
    end
    tc_end();

    //------------------------------------------------------------------
    // TC-LITE-1B：保留地址写忽略/读 0/恒 OKAY + RO 写忽略
    //------------------------------------------------------------------
    tc_begin("TC-LITE-1B-RESERVED-RO");
    // 保留地址（全局空洞 / 流上下文空洞 / 0x200 以上）：写忽略、读 0、恒 OKAY
    // （bresp/rresp 由 BFM 全程判 OKAY）
    axi_wr(12'h014, 32'hFFFF_FFFF);   rd_chk(12'h014, 32'h0, "保留 0x014 读 0");
    axi_wr(12'h018, 32'hFFFF_FFFF);   rd_chk(12'h018, 32'h0, "保留 0x018 读 0");
    axi_wr(12'h01C, 32'hFFFF_FFFF);   rd_chk(12'h01C, 32'h0, "保留 0x01C 读 0");
    axi_wr(12'h050, 32'hFFFF_FFFF);   rd_chk(12'h050, 32'h0, "保留 0x050 读 0");
    axi_wr(12'h080, 32'hFFFF_FFFF);   rd_chk(12'h080, 32'h0, "保留 0x080 读 0");
    axi_wr(12'h0FC, 32'hFFFF_FFFF);   rd_chk(12'h0FC, 32'h0, "保留 0x0FC 读 0");
    axi_wr(ctx_a(0, 12'h024), 32'hFFFF_FFFF);
    rd_chk(ctx_a(0, 12'h024), 32'h0, "S0 +0x24 保留读 0");
    axi_wr(ctx_a(1, 12'h028), 32'hFFFF_FFFF);
    rd_chk(ctx_a(1, 12'h028), 32'h0, "S1 +0x28 保留读 0");
    axi_wr(ctx_a(3, 12'h03C), 32'hFFFF_FFFF);
    rd_chk(ctx_a(3, 12'h03C), 32'h0, "S3 +0x3C 保留读 0");
    axi_wr(12'h200, 32'hFFFF_FFFF);   rd_chk(12'h200, 32'h0, "0x200 读 0");
    axi_wr(12'h7FC, 32'hFFFF_FFFF);   rd_chk(12'h7FC, 32'h0, "0x7FC 读 0");
    axi_wr(12'hFFC, 32'hFFFF_FFFF);   rd_chk(12'hFFC, 32'h0, "0xFFC 读 0");
    // 保留写无副作用：邻近真实寄存器保持
    rd_chk(A_ERR_MASK, 32'h0, "保留写后 ERR_MASK 不受影响");
    rd_chk(A_CTRL, 32'h0, "保留写后 CTRL 不受影响");
    // RO 写忽略：VERSION / 计数器 / 观测寄存器
    axi_rd(A_VERSION, rd0);
    axi_wr(A_VERSION, 32'hFFFF_FFFF);
    rd_chk(A_VERSION, rd0, "VERSION RO 写忽略");
    axi_wr(A_ENC_PKT_CNT, 32'hFFFF_FFFF);
    rd_chk(A_ENC_PKT_CNT, 32'h0, "ENC_PKT_CNT RO 写忽略");
    axi_wr(A_PERF_BYTE_CNT, 32'hFFFF_FFFF);
    rd_chk(A_PERF_BYTE_CNT, 32'h0, "PERF_BYTE_CNT RO 写忽略");
    axi_wr(A_DBG_LAST_LEN, 32'hFFFF_FFFF);
    rd_chk(A_DBG_LAST_LEN, 32'h1234_5678, "DBG_LAST_LEN RO 写忽略（直通保持）");
    axi_wr(ctx_a(2, O_CTX_STATUS), 32'hFFFF_FFFF);
    rd_chk(ctx_a(2, O_CTX_STATUS), 32'h0000_0050, "S2 CTX_STATUS RO 写忽略");
    tc_end();

    //------------------------------------------------------------------
    // TC-LITE-1C：AXI-Lite 握手序（AW 先/W 先/同拍）+ WSTRB 字节生效
    //------------------------------------------------------------------
    tc_begin("TC-LITE-1C-HANDSHAKE-WSTRB");
    axi_wr_aw_first(A_ERR_MASK, 32'h0000_002A);
    rd_chk(A_ERR_MASK, 32'h0000_002A, "AW 先 W 后写读一致");
    axi_wr_w_first(A_ERR_MASK, 32'h0000_0031);
    rd_chk(A_ERR_MASK, 32'h0000_0031, "W 先 AW 后写读一致");
    axi_wr(A_ERR_MASK, 32'h0000_0000);
    // WSTRB 按字节生效于 RW 寄存器（KEY 字）
    axi_wr(ctx_a(0, O_KEY_W0), 32'h1122_3344);
    axi_wr(ctx_a(0, O_KEY_W0), 32'hAABB_CCDD, 4'b0010);
    rd_chk(ctx_a(0, O_KEY_W0), 32'h1122_CC44, "WSTRB=0010 仅 byte1 生效");
    axi_wr(ctx_a(0, O_KEY_W0), 32'hAABB_CCDD, 4'b1010);
    rd_chk(ctx_a(0, O_KEY_W0), 32'hAA22_CC44, "WSTRB=1010 仅 byte2/0 生效");
    axi_wr(ctx_a(0, O_KEY_W0), 32'hAABB_CCDD, 4'b0000);
    rd_chk(ctx_a(0, O_KEY_W0), 32'hAA22_CC44, "WSTRB=0000 全不生效");
    // 控制/W1C 位仅 STRB[0] 生效：STRB[0]=0 写 CTRL 不改 MODE/CORE_EN
    axi_wr(A_CTRL, 32'h0000_0005);
    axi_wr(A_CTRL, 32'h0000_0000, 4'b1110);
    rd_chk(A_CTRL, 32'h0000_0005, "CTRL STRB[0]=0 写被忽略");
    axi_wr(A_CTRL, 32'h0000_0000);
    tc_end();

    //------------------------------------------------------------------
    // TC-LITE-1D（第二轮 B 类·AXI 反压/背靠背组合）：期望=ICD §7 寄存器语义
    //（写读一致/顺序生效），激励均为合法 AXI-Lite 时序。
    //   D-1 AW 先行+AW2 背靠背呈现（WR 态 aw_got_q=1&&awvalid=1 → L269 (0,1)）
    //   D-2 W 先行+W2 背靠背呈现（WR 态 w_got_q=1&&wvalid=1 → L273 (0,1)）
    //   D-3 bvalid 先于 bready（写响应反压 L293 (1,0)）+ 写 RESP 期 rready=1（L297 (0,1)）
    //   D-4 rvalid 先于 rready（读响应反压 L297 (1,0)）+ 读 RESP 期 bready=1（L293 (0,1)）
    //   D-5 单半部预登记 + axi_wr/axi_wr_pulse 等待环（TB L248/313 (0,1)(1,0)）
    //------------------------------------------------------------------
    tc_begin("TC-LITE-1D-AXI-BP");
    // D-1：AW1 → AW2 背靠背（同址）→ W1(D1) → B1 → AW2 入队 → W2(D2) → B2
    begin
      @(negedge clk_cfg);
      s_axi_awaddr  = A_ERR_MASK;
      s_axi_awvalid = 1'b1;
      do @(posedge clk_cfg); while (!s_axi_awready);   // AW1 接收（IDLE）
      // AW2 同址背靠背呈现（合法待接收）：WR 态 aw_got_q=1 && awvalid=1 → L269 (0,1)
      @(negedge clk_cfg);
      s_axi_wdata   = 32'h0000_002A;
      s_axi_wstrb   = 4'hF;
      s_axi_wvalid  = 1'b1;
      s_axi_bready  = 1'b1;
      do @(posedge clk_cfg); while (!s_axi_wready);    // W1 接收 → commit1（D1=0x2A）
      @(negedge clk_cfg);
      s_axi_wvalid = 1'b0;
      do @(posedge clk_cfg); while (!s_axi_bvalid);    // B1
      do @(posedge clk_cfg); while (!(s_axi_awvalid && s_axi_awready)); // AW2 入队
      @(negedge clk_cfg);
      s_axi_awvalid = 1'b0;
      s_axi_wdata   = 32'h0000_0033;
      s_axi_wvalid  = 1'b1;
      do @(posedge clk_cfg); while (!s_axi_wready);    // W2 → commit2（D2=0x33）
      @(negedge clk_cfg);
      s_axi_wvalid = 1'b0;
      do @(posedge clk_cfg); while (!s_axi_bvalid);
      b_resp_check(s_axi_bresp, "WR(btb-AW)");
      @(negedge clk_cfg);
      s_axi_bready = 1'b0;
      rd_chk(A_ERR_MASK, 32'h0000_0033, "AW 背靠背双写顺序生效（末写 0x33）");
    end
    // D-2：W1 → W2 背靠背（同址不同数）→ AW1 → B1 → W2 入队 → AW2 → B2
    begin
      @(negedge clk_cfg);
      s_axi_wdata   = 32'h0000_002A;
      s_axi_wstrb   = 4'hF;
      s_axi_wvalid  = 1'b1;
      s_axi_bready  = 1'b1;
      do @(posedge clk_cfg); while (!s_axi_wready);    // W1 接收（IDLE）→ w_got_q=1
      // W2 背靠背呈现：WR 态 w_got_q=1 && wvalid=1 → L273 (0,1)（合法待接收）
      @(negedge clk_cfg);
      s_axi_wdata   = 32'h0000_0033;
      s_axi_awaddr  = A_ERR_MASK;
      s_axi_awvalid = 1'b1;
      do @(posedge clk_cfg); while (!s_axi_awready);   // AW1 → commit1（D=w_wdata_q=0x2A）
      @(negedge clk_cfg);
      s_axi_awvalid = 1'b0;                            // W2 仍挂待接收
      do @(posedge clk_cfg); while (!s_axi_bvalid);    // B1
      do @(posedge clk_cfg); while (!(s_axi_wvalid && s_axi_wready)); // W2 入队
      @(negedge clk_cfg);
      s_axi_wvalid  = 1'b0;
      s_axi_awvalid = 1'b1;                            // AW2 → commit2（D=0x33）
      do @(posedge clk_cfg); while (!s_axi_awready);
      @(negedge clk_cfg);
      s_axi_awvalid = 1'b0;
      do @(posedge clk_cfg); while (!s_axi_bvalid);
      b_resp_check(s_axi_bresp, "WR(btb-W)");
      @(negedge clk_cfg);
      s_axi_bready = 1'b0;
      rd_chk(A_ERR_MASK, 32'h0000_0033, "W 背靠背双写顺序生效（末写 0x33）");
    end
    // D-3：写响应反压——bvalid 先立 2 拍 bready=0（L293 (1,0)），
    //      同时置 rready=1（读响应窗口 bvalid=0&rready=1 之反向由 D-4 兼顾）
    begin
      @(negedge clk_cfg);
      s_axi_awaddr  = A_ERR_MASK;
      s_axi_awvalid = 1'b1;
      s_axi_wdata   = 32'h0000_0015;      // ERR_MASK 仅 6b，用 <0x40 值
      s_axi_wstrb   = 4'hF;
      s_axi_wvalid  = 1'b1;
      s_axi_bready  = 1'b0;
      s_axi_rready  = 1'b1;              // 写 RESP 期 rvalid=0&rready=1 → L297 (0,1)
      do @(posedge clk_cfg); while (!(s_axi_awready && s_axi_wready));
      @(negedge clk_cfg);
      s_axi_awvalid = 1'b0;
      s_axi_wvalid  = 1'b0;
      do @(posedge clk_cfg); while (!s_axi_bvalid);
      repeat (2) @(posedge clk_cfg);    // bvalid=1 且 bready=0 反压 2 拍
      @(negedge clk_cfg);
      s_axi_bready = 1'b1;               // L293 (1,1) 放行
      do @(posedge clk_cfg); while (s_axi_bvalid);
      @(negedge clk_cfg);
      s_axi_bready = 1'b0;
      s_axi_rready = 1'b0;
      rd_chk(A_ERR_MASK, 32'h0000_0015, "bready 反压后写结果一致");
    end
    // D-4：读响应反压——rvalid 先立 2 拍 rready=0（L297 (1,0)），
    //      读 RESP 期 bready=1 → L293 (0,1)
    begin
      @(negedge clk_cfg);
      s_axi_araddr  = A_ERR_MASK;
      s_axi_arvalid = 1'b1;
      s_axi_rready  = 1'b0;
      s_axi_bready  = 1'b1;
      do @(posedge clk_cfg); while (!s_axi_arready);
      @(negedge clk_cfg);
      s_axi_arvalid = 1'b0;
      do @(posedge clk_cfg); while (!s_axi_rvalid);
      begin
        logic [31:0] rd_bp;
        rd_bp = s_axi_rdata;
        repeat (2) @(posedge clk_cfg);  // rvalid=1 且 rready=0 反压 2 拍
        @(negedge clk_cfg);
        s_axi_rready = 1'b1;
        do @(posedge clk_cfg); while (s_axi_rvalid);
        chk32("rready 反压后读数据一致", rd_bp, 32'h0000_0015);
      end
      @(negedge clk_cfg);
      s_axi_rready = 1'b0;
      s_axi_bready = 1'b0;
    end
    // D-5：单半部预登记 + axi_wr/axi_wr_pulse 等待环（TB L248/313 (0,1)(1,0)）
    //   (a) AW 预登记（合法握手完成）→ axi_wr：等待环采样 (awready,wready)=(0,1)，
    //       同时 WR 态 aw_got_q=1&&axi_wr.awvalid=1 → DUT L269 (0,1)；同址同数幂等
    //   (b) W 预登记 → axi_wr：采样 (1,0)；提交数据=首 W（取同值幂等）→ L273 (0,1)
    //   (c) AW 预登记 + axi_wr_pulse（pulse=0 纯写）覆盖 L313 等待环
    begin
      // (a) AW 预登记 → axi_wr（L248 (0,1) + DUT L269 (0,1)）
      @(negedge clk_cfg);
      s_axi_awaddr  = A_ERR_MASK;
      s_axi_awvalid = 1'b1;
      do @(posedge clk_cfg); while (!s_axi_awready);
      @(negedge clk_cfg);
      axi_wr(A_ERR_MASK, 32'h0000_0026);
      rd_chk(A_ERR_MASK, 32'h0000_0026, "AW 预登记 + axi_wr 提交一致");
      // (b) W 预登记 → axi_wr（L248 (1,0) + DUT L273 (0,1)）
      @(negedge clk_cfg);
      s_axi_wdata  = 32'h0000_0037;
      s_axi_wstrb  = 4'hF;
      s_axi_wvalid = 1'b1;
      do @(posedge clk_cfg); while (!s_axi_wready);
      @(negedge clk_cfg);
      axi_wr(A_ERR_MASK, 32'h0000_0037);     // 同值：首 W 数据=本次数据，幂等
      rd_chk(A_ERR_MASK, 32'h0000_0037, "W 预登记 + axi_wr 提交一致");
      // (c) axi_wr_pulse 等待环（L313）同法（无 err 脉冲，纯写）
      @(negedge clk_cfg);
      s_axi_awaddr  = A_ERR_MASK;
      s_axi_awvalid = 1'b1;
      do @(posedge clk_cfg); while (!s_axi_awready);
      @(negedge clk_cfg);
      axi_wr_pulse(A_ERR_MASK, 32'h0000_0026, 4'hF, 6'h0);
      rd_chk(A_ERR_MASK, 32'h0000_0026, "AW 预登记 + axi_wr_pulse 提交一致");
    end
    tc_end();

    //------------------------------------------------------------------
    // TC-OBS-1B：32b 自然回绕〔②-5〕（PERF 字节计数造回绕激励）
    //   口径：模 2^32 自然回绕、无饱和。+1 计数器完整回绕需 2^32 次事件
    //   （仿真不可行），以同构累加器 PERF_BYTE_CNT（+add/拍）强制跨
    //   0xFFFF_FFFF 验证回绕语义（残余风险见报告）。
    //------------------------------------------------------------------
    tc_begin("TC-OBS-1B-CNT-WRAP");
    rd_chk(A_PERF_BYTE_CNT, 32'h0, "回绕前置：PERF=0");
    // 255*16843009 = 2^32-1：回绕前边界值
    @(negedge clk_cfg);
    i_perf_byte_add = 8'hFF;
    repeat (16843009) @(posedge clk_cfg);
    @(negedge clk_cfg);
    i_perf_byte_add = 8'h0;
    rd_chk(A_PERF_BYTE_CNT, 32'hFFFF_FFFF, "PERF 边界值 0xFFFF_FFFF");
    // 再 +255：越过 2^32 → 254（自然回绕，无饱和）
    pulse_perf(8'hFF);
    rd_chk(A_PERF_BYTE_CNT, 32'h0000_00FE, "PERF 回绕后=254（模 2^32）");
    tc_end();

    //------------------------------------------------------------------
    // TC-OBS-1A：已知事件数读回计数器（M8 部分；E1/E6 合并脉冲 1:1 口径）
    //------------------------------------------------------------------
    tc_begin("TC-OBS-1A-CNT-EXACT");
    axi_rd(A_ENC_PKT_CNT,   cnt_b[0]);
    axi_rd(A_DEC_PKT_CNT,   cnt_b[1]);
    axi_rd(A_TAG_FAIL_CNT,  cnt_b[2]);
    axi_rd(A_ERR_OVF_CNT,   cnt_b[3]);
    axi_rd(A_ERR_MIS_CNT,   cnt_b[4]);
    axi_rd(A_ERR_AAD0_CNT,  cnt_b[5]);
    axi_rd(A_ERR_SID_CNT,   cnt_b[6]);
    axi_rd(A_PERF_BYTE_CNT, cnt_b[7]);
    for (k = 0; k < 1000; k++) pulse_inc(1'b1, 1'b0);
    for (k = 0; k < 500;  k++) pulse_inc(1'b0, 1'b1);
    for (k = 0; k < 3; k++) pulse_err(6'b00_0001);  // E1×3
    for (k = 0; k < 4; k++) pulse_err(6'b00_0010);  // E2×4
    for (k = 0; k < 5; k++) pulse_err(6'b00_0100);  // E3×5
    for (k = 0; k < 6; k++) pulse_err(6'b00_1000);  // E4×6（TAG_FAIL）
    for (k = 0; k < 7; k++) pulse_err(6'b01_0000);  // E5×7
    for (k = 0; k < 2; k++) pulse_err(6'b10_0000);  // E6×2（仅置标志，无计数器）
    for (k = 0; k < 10; k++) pulse_perf(8'd100);    // PERF +100×10
    axi_rd(A_ENC_PKT_CNT,   rd0); chk32("ENC_PKT_CNT=+1000",   rd0 - cnt_b[0], 32'd1000);
    axi_rd(A_DEC_PKT_CNT,   rd0); chk32("DEC_PKT_CNT=+500",    rd0 - cnt_b[1], 32'd500);
    axi_rd(A_TAG_FAIL_CNT,  rd0); chk32("TAG_FAIL_CNT=+6",     rd0 - cnt_b[2], 32'd6);
    axi_rd(A_ERR_OVF_CNT,   rd0); chk32("ERR_OVF_CNT=+3",      rd0 - cnt_b[3], 32'd3);
    axi_rd(A_ERR_MIS_CNT,   rd0); chk32("ERR_MIS_CNT=+4",      rd0 - cnt_b[4], 32'd4);
    axi_rd(A_ERR_AAD0_CNT,  rd0); chk32("ERR_AAD0_CNT=+5",     rd0 - cnt_b[5], 32'd5);
    axi_rd(A_ERR_SID_CNT,   rd0); chk32("ERR_SID_CNT=+7",      rd0 - cnt_b[6], 32'd7);
    axi_rd(A_PERF_BYTE_CNT, rd0); chk32("PERF_BYTE_CNT=+1000", rd0 - cnt_b[7], 32'd1000);
    // ERR_FLAG 粘滞位（E1~E6 全置位）
    rd_chk(A_ERR_FLAG, 32'h0000_003F, "ERR_FLAG E1~E6 全置位");
    // E6（bit5）无对应计数器〔ICD §7/自审 §8 注〕：再注 E6×3，全部计数器不动
    axi_rd(A_ENC_PKT_CNT,   cnt_b[0]);
    axi_rd(A_TAG_FAIL_CNT,  cnt_b[1]);
    axi_rd(A_ERR_OVF_CNT,   cnt_b[2]);
    axi_rd(A_ERR_MIS_CNT,   cnt_b[3]);
    axi_rd(A_ERR_AAD0_CNT,  cnt_b[4]);
    axi_rd(A_ERR_SID_CNT,   cnt_b[5]);
    axi_rd(A_DEC_PKT_CNT,   cnt_b[6]);
    axi_rd(A_PERF_BYTE_CNT, cnt_b[7]);
    for (k = 0; k < 3; k++) pulse_err(6'b10_0000);
    axi_rd(A_ENC_PKT_CNT,   rd0); chk32("E6 不计 ENC_PKT",   rd0 - cnt_b[0], 32'd0);
    axi_rd(A_TAG_FAIL_CNT,  rd0); chk32("E6 不计 TAG_FAIL",  rd0 - cnt_b[1], 32'd0);
    axi_rd(A_ERR_OVF_CNT,   rd0); chk32("E6 不计 ERR_OVF",   rd0 - cnt_b[2], 32'd0);
    axi_rd(A_ERR_MIS_CNT,   rd0); chk32("E6 不计 ERR_MIS",   rd0 - cnt_b[3], 32'd0);
    axi_rd(A_ERR_AAD0_CNT,  rd0); chk32("E6 不计 ERR_AAD0",  rd0 - cnt_b[4], 32'd0);
    axi_rd(A_ERR_SID_CNT,   rd0); chk32("E6 不计 ERR_SID",   rd0 - cnt_b[5], 32'd0);
    axi_rd(A_DEC_PKT_CNT,   rd0); chk32("E6 不计 DEC_PKT",   rd0 - cnt_b[6], 32'd0);
    axi_rd(A_PERF_BYTE_CNT, rd0); chk32("E6 不计 PERF",      rd0 - cnt_b[7], 32'd0);
    rd_chk(A_ERR_FLAG, 32'h0000_003F, "E6 脉冲不改其他 flag 位");
    tc_end();

    //------------------------------------------------------------------
    // TC-OBS-1C：ERR_FLAG W1C 逐位 + 同拍置位优先〔②-4/自审 §7.1〕
    //------------------------------------------------------------------
    tc_begin("TC-OBS-1C-W1C");
    // 逐位 W1C：置全 6 位后逐位清，其余位不受影响
    axi_wr(A_ERR_FLAG, 32'h0000_003F);            // 清干净（当前全置位）
    rd_chk(A_ERR_FLAG, 32'h0000_0000, "W1C 全清");
    for (k = 0; k < 6; k++) begin
      pulse_err(6'h1 << k);
      rd_chk(A_ERR_FLAG, 32'h1 << k, $sformatf("E%0d 脉冲置位 bit%0d", k+1, k));
      axi_wr(A_ERR_FLAG, 32'h1 << k);            // 逐位 W1C
      rd_chk(A_ERR_FLAG, 32'h0, $sformatf("bit%0d W1C 清零", k));
    end
    // 写 0 无效果
    pulse_err(6'h3F);
    axi_wr(A_ERR_FLAG, 32'h0000_0000);
    rd_chk(A_ERR_FLAG, 32'h0000_003F, "W1C 写 0 无效果");
    // STRB[0]=0 不清（W1C 仅 STRB[0] 生效）
    axi_wr(A_ERR_FLAG, 32'h0000_003F, 4'b1110);
    rd_chk(A_ERR_FLAG, 32'h0000_003F, "W1C STRB[0]=0 不清");
    axi_wr(A_ERR_FLAG, 32'h0000_003F);
    rd_chk(A_ERR_FLAG, 32'h0000_0000, "W1C 清干净");
    // 同拍置位优先（新错误不丢），逐位双向：
    //   a) flag[k]=0：同拍 W1C(1<<k)+脉冲(1<<k) → 置位优先 → flag[k]=1
    //   b) flag[k]=1（粘滞）：同拍 W1C+新脉冲 → 保持 1
    //   计数器：同拍事件各计一次（两方向共 +2；一次事件计一次）；E6 无计数器
    for (k = 0; k < 6; k++) begin
      axi_rd(A_ERR_OVF_CNT,  cnt_b[0]);
      axi_rd(A_ERR_MIS_CNT,  cnt_b[1]);
      axi_rd(A_ERR_AAD0_CNT, cnt_b[2]);
      axi_rd(A_TAG_FAIL_CNT, cnt_b[3]);
      axi_rd(A_ERR_SID_CNT,  cnt_b[4]);
      // 方向 a（flag[k]=0）
      axi_wr_pulse(A_ERR_FLAG, 32'h1 << k, 4'hF, 6'h1 << k);
      rd_chk(A_ERR_FLAG, 32'h1 << k, $sformatf("bit%0d 同拍 W1C+脉冲（flag=0）→ 置位优先", k));
      // 方向 b（flag[k]=1 粘滞）
      axi_wr_pulse(A_ERR_FLAG, 32'h1 << k, 4'hF, 6'h1 << k);
      rd_chk(A_ERR_FLAG, 32'h1 << k, $sformatf("bit%0d 同拍 W1C+脉冲（flag=1）→ 保持 1", k));
      axi_rd(A_ERR_OVF_CNT,  rd0);
      chk32($sformatf("bit%0d 同拍 ERR_OVF 计数", k), rd0 - cnt_b[0], (k == 0) ? 32'd2 : 32'd0);
      axi_rd(A_ERR_MIS_CNT,  rd0);
      chk32($sformatf("bit%0d 同拍 ERR_MIS 计数", k), rd0 - cnt_b[1], (k == 1) ? 32'd2 : 32'd0);
      axi_rd(A_ERR_AAD0_CNT, rd0);
      chk32($sformatf("bit%0d 同拍 ERR_AAD0 计数", k), rd0 - cnt_b[2], (k == 2) ? 32'd2 : 32'd0);
      axi_rd(A_TAG_FAIL_CNT, rd0);
      chk32($sformatf("bit%0d 同拍 TAG_FAIL 计数", k), rd0 - cnt_b[3], (k == 3) ? 32'd2 : 32'd0);
      axi_rd(A_ERR_SID_CNT,  rd0);
      chk32($sformatf("bit%0d 同拍 ERR_SID 计数", k), rd0 - cnt_b[4], (k == 4) ? 32'd2 : 32'd0);
      axi_wr(A_ERR_FLAG, 32'h0000_003F);        // 清干净供下一位
    end
    tc_end();

    //------------------------------------------------------------------
    // TC-RST-1R-B：软复位 SOFT_RST 自清零 + o_soft_rst_req 单拍脉冲〔②-12〕
    //------------------------------------------------------------------
    tc_begin("TC-RST-1R-B-SOFT-RST");
    fork
      begin : mon_pulse
        int unsigned n_high;
        n_high = 0;
        repeat (12) begin
          @(posedge clk_cfg);
          if (o_soft_rst_req === 1'b1) n_high++;
        end
        chk32("o_soft_rst_req 高电平拍数=1", n_high, 32'd1);
      end
      begin : drive_wr
        axi_wr(A_CTRL, 32'h0000_0002);
        rd_chk(A_CTRL, 32'h0000_0000, "SOFT_RST 写 1 读 0（自清零）");
      end
    join
    // 连续写 1×3：每次单拍脉冲、寄存器无粘滞
    for (k = 0; k < 3; k++) axi_wr(A_CTRL, 32'h0000_0002);
    rd_chk(A_CTRL, 32'h0000_0000, "SOFT_RST 连写 3 次后读 0");
    tc_end();

    //------------------------------------------------------------------
    // TC-SIDEBAND-1：KEY/IV 装载侧带（cfg 域 valid+数据）〔自审 §1/§7.4〕
    //   寄存器写触发：CTX_CTRL 写提交沿更新寄存器 → o_*_valid 为寄存器输出；
    //   o_key_data/o_iv_init 恒为该流 KEY/IV 寄存器当前值（{W3,W2,W1,W0} /
    //   {W2,W1,W0} 字序，高位字在前）。
    //------------------------------------------------------------------
    tc_begin("TC-SIDEBAND-1-KEY-IV");
    for (n = 0; n < NSTRM; n++) begin
      pat_k0 = 32'h1111_0000 | (n << 16) | 32'h0001;
      pat_k1 = 32'h2222_0000 | (n << 16) | 32'h0002;
      pat_k2 = 32'h3333_0000 | (n << 16) | 32'h0003;
      pat_k3 = 32'h4444_0000 | (n << 16) | 32'h0004;
      pat_i0 = 32'h5555_0000 | (n << 16) | 32'h0005;
      pat_i1 = 32'h6666_0000 | (n << 16) | 32'h0006;
      pat_i2 = 32'h7777_0000 | (n << 16) | 32'h0007;
      axi_wr(ctx_a(n, O_KEY_W0), pat_k0);
      axi_wr(ctx_a(n, O_KEY_W1), pat_k1);
      axi_wr(ctx_a(n, O_KEY_W2), pat_k2);
      axi_wr(ctx_a(n, O_KEY_W3), pat_k3);
      axi_wr(ctx_a(n, O_IV_W0),  pat_i0);
      axi_wr(ctx_a(n, O_IV_W1),  pat_i1);
      axi_wr(ctx_a(n, O_IV_W2),  pat_i2);
      // 数据侧带 = 寄存器当前值（写后供数），字序 {W3,W2,W1,W0} / {W2,W1,W0}
      chk32($sformatf("S%0d o_key_data W0", n), o_key_data[n*128 + 0*32 +: 32], pat_k0);
      chk32($sformatf("S%0d o_key_data W1", n), o_key_data[n*128 + 1*32 +: 32], pat_k1);
      chk32($sformatf("S%0d o_key_data W2", n), o_key_data[n*128 + 2*32 +: 32], pat_k2);
      chk32($sformatf("S%0d o_key_data W3", n), o_key_data[n*128 + 3*32 +: 32], pat_k3);
      chk32($sformatf("S%0d o_iv_init W0", n),  o_iv_init[n*96 + 0*32 +: 32],  pat_i0);
      chk32($sformatf("S%0d o_iv_init W1", n),  o_iv_init[n*96 + 1*32 +: 32],  pat_i1);
      chk32($sformatf("S%0d o_iv_init W2", n),  o_iv_init[n*96 + 2*32 +: 32],  pat_i2);
      if (o_key_valid[n] !== 1'b0)     sb.fail(cur_tc, $sformatf("S%0d KEY_VALID 写前非 0", n));
      if (o_iv_init_valid[n] !== 1'b0) sb.fail(cur_tc, $sformatf("S%0d IV_RELOAD 写前非 0", n));
      // CTX_CTRL[0] KEY_VALID=1 → o_key_valid[n]（写提交沿寄存器输出生效）
      axi_wr(ctx_a(n, O_CTX_CTRL), 32'h0000_0001);
      chk_bit($sformatf("S%0d o_key_valid=1", n),     o_key_valid[n],     1'b1);
      chk_bit($sformatf("S%0d o_iv_init_valid=0", n), o_iv_init_valid[n], 1'b0);
      // CTX_CTRL=0x3：双 valid
      axi_wr(ctx_a(n, O_CTX_CTRL), 32'h0000_0003);
      chk_bit($sformatf("S%0d KEY_VALID=1 (0x3)", n), o_key_valid[n],     1'b1);
      chk_bit($sformatf("S%0d IV_RELOAD=1 (0x3)", n), o_iv_init_valid[n], 1'b1);
      // 更新 KEY_W0：数据侧带跟踪寄存器当前值（换钥供数即时更新，包边界
      // 生效由 M2/M6 侧保证〔②-6〕，M8 只供数）
      pat_k0 = pat_k0 ^ 32'h00FF_00FF;
      axi_wr(ctx_a(n, O_KEY_W0), pat_k0);
      chk32($sformatf("S%0d o_key_data 跟踪更新", n), o_key_data[n*128 +: 32], pat_k0);
      // CTX_CTRL=0x2：仅 IV_RELOAD
      axi_wr(ctx_a(n, O_CTX_CTRL), 32'h0000_0002);
      chk_bit($sformatf("S%0d KEY_VALID=0 (0x2)", n), o_key_valid[n],     1'b0);
      chk_bit($sformatf("S%0d IV_RELOAD=1 (0x2)", n), o_iv_init_valid[n], 1'b1);
      // CTX_CTRL=0x0：撤 valid
      axi_wr(ctx_a(n, O_CTX_CTRL), 32'h0000_0000);
      chk_bit($sformatf("S%0d KEY_VALID=0", n), o_key_valid[n],     1'b0);
      chk_bit($sformatf("S%0d IV_RELOAD=0", n), o_iv_init_valid[n], 1'b0);
      // 流间独立性：其他流 valid 保持 0
      for (k = 0; k < NSTRM; k++) begin
        if (k != n) begin
          if (o_key_valid[k] !== 1'b0)
            sb.fail(cur_tc, $sformatf("S%0d 操作影响 S%0d o_key_valid", n, k));
          if (o_iv_init_valid[k] !== 1'b0)
            sb.fail(cur_tc, $sformatf("S%0d 操作影响 S%0d o_iv_init_valid", n, k));
        end
      end
    end
    tc_end();

    //------------------------------------------------------------------
    // 汇总
    //------------------------------------------------------------------
    $display("==== [SUMMARY] tc_pass=%0d tc_fail=%0d err=%0d ====", n_tc_pass, n_tc_fail, sb.err_cnt);
    $display("==== [CONSISTENCY] 写读一致率 %0d/%0d = %0d%% ====",
             rw_match, rw_total, (rw_total == 0) ? 0 : (rw_match * 100) / rw_total);
    if (sb.err_cnt == 0) begin
      $display("ALL TESTS PASSED");
      $display("TB_RESULT: PASS");
    end else begin
      sb.report_first_fail();
      $display("TB_RESULT: FAIL (err=%0d)", sb.err_cnt);
    end
    $finish;
  end

  //--------------------------------------------------------------------
  // 看门狗
  //--------------------------------------------------------------------
  initial begin
    #400ms;
    $display("[FAIL] TB watchdog timeout (400ms)");
    $display("TB_RESULT: FAIL (timeout)");
    $fatal(1);
  end

endmodule
