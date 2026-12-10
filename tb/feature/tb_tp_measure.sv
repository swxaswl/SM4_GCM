//======================================================================
// tb/feature/tb_tp_measure.sv — TC-TP 吞吐实测 TB（验证门首棒〔D-2026-12-09-2〕）
// 判据（冻结口径〔D-2026-12-07-12/16、②-16/②-19/②-21〕，零改动）：
//   TC-TP-1（ENC）/TC-TP-1D（DEC）/TC-TP-1F（全双工）：N=4 流 stride-3 交错、
//   512b@200MHz 连续无空隙、包长两组（定长 64KB / 随机≥1500B）；
//   毛吞吐=M_AXIS 线路字节、不扣 IFG、全窗口（首个输入握手→末个输出握手〔②-16〕），
//   各自 ≥100Gbps；TC-TP-2=随机空隙平均吞吐（观察项不判 FAIL）；
//   单流峰值≈34Gbps、小包吞吐=已知特性不判 FAIL〔D-12/16〕。
// XOR 数据比对通道（lessons：吞吐 PASS 也要数据零失配）：
//   ENC→DEC 回环恒等校验（AAD 直通、载荷 XOR 两次=恒等），逐字节 mismatch 计数；
//   A/D 相位影子回环在线比对；C 相位 DEC 输入被回放占用 → ENC 输出捕获后
//   E 相位回放补比对 + 与 A 相位捕获一致性比对（capC vs capA）。
//   覆盖缺口：round-trip 不暴露 ENC/DEC 同源同错（KAT 32/32 golden 已单元层覆盖）。
// IV 对齐〔②-6 每包递增〕：每相位前 SOFT_RST+重配 KEY/IV（计数器归位）。
// 红线：不改 RTL；期望值=TB 自生成图案（非 golden 文件、非 DUT 内部信号）。
// 编制：小孙（仿真验证）| 日期：2026-12-09
//======================================================================
`timescale 1ns/1ps

module tb_tp_measure;
  import sm4_gcm_pkg::*;

  localparam int KEEP_W = DATA_W/8;              // 64

  // ---------------- 时钟/复位 ----------------
  logic clk_data = 1'b0;   // 200MHz
  logic clk_cfg  = 1'b0;   // 100MHz
  logic rst_n    = 1'b0;
  always #2.5 clk_data = ~clk_data;
  always #5.0 clk_cfg  = ~clk_cfg;

  longint cyc = 0;
  always @(posedge clk_data) cyc <= cyc + 1;

  // ---------------- DUT 信号 ----------------
  logic [DATA_W-1:0]  s_enc_tdata;  logic [KEEP_W-1:0] s_enc_tkeep, s_enc_tstrb;
  logic [TUSER_W-1:0] s_enc_tuser;  logic s_enc_tlast, s_enc_tvalid; logic s_enc_tready;
  logic [DATA_W-1:0]  s_dec_tdata;  logic [KEEP_W-1:0] s_dec_tkeep, s_dec_tstrb;
  logic [TUSER_W-1:0] s_dec_tuser;  logic s_dec_tlast, s_dec_tvalid; logic s_dec_tready;
  logic [DATA_W-1:0]  m_enc_tdata;  logic [KEEP_W-1:0] m_enc_tkeep, m_enc_tstrb;
  logic [TUSER_W-1:0] m_enc_tuser;  logic m_enc_tlast, m_enc_tvalid; logic m_enc_tready;
  logic [DATA_W-1:0]  m_dec_tdata;  logic [KEEP_W-1:0] m_dec_tkeep, m_dec_tstrb;
  logic [TUSER_W-1:0] m_dec_tuser;  logic m_dec_tlast, m_dec_tvalid; logic m_dec_tready;
  logic               tag_enc_valid; logic [TAG_W-1:0] tag_enc_data; logic [SID_W-1:0] tag_enc_sid;
  logic               tag_enc_ready;
  logic               tag_dec_valid; logic [TAG_W-1:0] tag_dec_data; logic [SID_W-1:0] tag_dec_sid;
  logic               tag_dec_ready;
  logic               verify_fail;
  logic [CFG_ADDR_W-1:0] awaddr, araddr;
  logic awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready;
  logic [CFG_DATA_W-1:0] wdata, rdata; logic [CFG_DATA_W/8-1:0] wstrb; logic [1:0] bresp, rresp;
  logic e_len_ovf, e_len_mis, e_aad0, e_sid_inv, e_any;

  sm4_gcm_top dut (
    .i_clk_data(clk_data), .i_clk_cfg(clk_cfg), .i_rst_n(rst_n),
    .i_s_axis_enc_tdata(s_enc_tdata), .i_s_axis_enc_tkeep(s_enc_tkeep),
    .i_s_axis_enc_tstrb(s_enc_tstrb), .i_s_axis_enc_tuser(s_enc_tuser),
    .i_s_axis_enc_tlast(s_enc_tlast), .i_s_axis_enc_tvalid(s_enc_tvalid),
    .o_s_axis_enc_tready(s_enc_tready),
    .i_s_axis_dec_tdata(s_dec_tdata), .i_s_axis_dec_tkeep(s_dec_tkeep),
    .i_s_axis_dec_tstrb(s_dec_tstrb), .i_s_axis_dec_tuser(s_dec_tuser),
    .i_s_axis_dec_tlast(s_dec_tlast), .i_s_axis_dec_tvalid(s_dec_tvalid),
    .o_s_axis_dec_tready(s_dec_tready),
    .o_m_axis_enc_tdata(m_enc_tdata), .o_m_axis_enc_tkeep(m_enc_tkeep),
    .o_m_axis_enc_tstrb(m_enc_tstrb), .o_m_axis_enc_tuser(m_enc_tuser),
    .o_m_axis_enc_tlast(m_enc_tlast), .o_m_axis_enc_tvalid(m_enc_tvalid),
    .i_m_axis_enc_tready(m_enc_tready),
    .o_tag_enc_valid(tag_enc_valid), .o_tag_enc_data(tag_enc_data),
    .o_tag_enc_sid(tag_enc_sid), .i_tag_enc_ready(tag_enc_ready),
    .o_m_axis_dec_tdata(m_dec_tdata), .o_m_axis_dec_tkeep(m_dec_tkeep),
    .o_m_axis_dec_tstrb(m_dec_tstrb), .o_m_axis_dec_tuser(m_dec_tuser),
    .o_m_axis_dec_tlast(m_dec_tlast), .o_m_axis_dec_tvalid(m_dec_tvalid),
    .i_m_axis_dec_tready(m_dec_tready),
    .o_verify_fail(verify_fail),
    .i_tag_dec_valid(tag_dec_valid), .i_tag_dec_data(tag_dec_data),
    .i_tag_dec_sid(tag_dec_sid), .o_tag_dec_ready(tag_dec_ready),
    .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
    .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
    .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
    .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
    .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
    .o_err_len_overflow(e_len_ovf), .o_err_len_mismatch(e_len_mis),
    .o_err_aad_zero(e_aad0), .o_err_sid_invalid(e_sid_inv), .o_err_any(e_any)
  );

  // 输出侧永远就绪（吞吐上限口径）
  assign m_enc_tready  = 1'b1;
  assign m_dec_tready  = 1'b1;
  assign tag_enc_ready = 1'b1;

  // TB 驱动信号初值
  initial begin
    s_enc_tdata = '0; s_enc_tkeep = '0; s_enc_tstrb = '0; s_enc_tuser = '0;
    s_enc_tlast = 1'b0; s_enc_tvalid = 1'b0;
    s_dec_tdata = '0; s_dec_tkeep = '0; s_dec_tstrb = '0; s_dec_tuser = '0;
    s_dec_tlast = 1'b0; s_dec_tvalid = 1'b0;
    tag_dec_valid = 1'b0; tag_dec_data = '0; tag_dec_sid = '0;
    awaddr = '0; awvalid = 1'b0; wdata = '0; wstrb = '0; wvalid = 1'b0; bready = 1'b0;
    araddr = '0; arvalid = 1'b0; rready = 1'b0;
  end

  // ---------------- 数据结构 ----------------
  typedef struct { logic [DATA_W-1:0] data; logic [KEEP_W-1:0] keep; logic [TUSER_W-1:0] user; logic last; } beat_t;
  typedef struct { logic [TAG_W-1:0] tag; logic [SID_W-1:0] sid; } tag_t;

  beat_t enc_tx_q[$];        // ENC 输入激励
  beat_t capA_q[$], capC_q[$];  // ENC 输出捕获（A/C 相位）
  beat_t dec_tx_q[$];        // DEC 回放
  tag_t  tagA_q[$], tagC_q[$];  // Tag 捕获
  tag_t  dec_tag_q[$];       // DEC 期望 Tag 回放
  beat_t sh_q[$];            // 影子回环数据 FIFO（A/D 相位）
  tag_t  sh_tag_q[$];        // 影子回环 Tag FIFO
  bit    sh_src_done = 0;
  longint gen_bytes = 0;     // 本次激励生成总字节（=期望输出字节）
  int aad_rec_q[STREAM_NUM][$];  // TB 发包记录：每包 AAD_LEN（激励自身已知量）——
                             // 案 B〔D-2026-12-10-5〕DEC 输入 AAD_LEN 上游/TB 义务，
                             // 回环捕获时按 per-SID 序补值（M7 口 AAD_LEN=0 为契约，勿改判据）

  // ---- E4 三分定位探针声明（D-2026-12-10-16，+TP_PROBE 门控，纯观测）----
  // 前置声明防前向引用编译缺陷（参照 bypass_mode 前移先例）；probe_fd 由 :394 前移至此。
  bit    tri_probe_en = 0;
  int    probe_fd = 0;
  longint triW_n = 0, triR_n = 0, triA_n = 0, triB_n = 0, triCp_n = 0, triCr_n = 0;

  // ---------------- 图案与随机 ----------------
  int rnd_state;
  function automatic int rnd();
    rnd_state = (rnd_state * 1103515245 + 12345) & 32'h7FFFFFFF;
    return rnd_state;
  endfunction
  function automatic logic [7:0] plain_byte(input int sid, input int sp, input int pos);
    return 8'((sid*73 + sp*131 + pos*29 + (pos>>7)*17) & 32'hFF);
  endfunction

  // ---------------- 激励生成 ----------------
  task automatic gen_one_pkt(input int sid, input int sp, input int alen, input int plen);
    int beats, tail, b, k, pos;
    beat_t bt;
    beats = (plen + KEEP_W - 1) / KEEP_W;
    tail  = plen - (beats-1)*KEEP_W;
    for (b = 0; b < beats; b++) begin
      for (k = 0; k < KEEP_W; k++) begin
        pos = b*KEEP_W + k;
        bt.data[k*8 +: 8] = (pos < plen) ? plain_byte(sid, sp, pos) : 8'h0;
      end
      bt.keep = (b == beats-1) ? KEEP_W'((64'h1 << tail) - 1) : {KEEP_W{1'b1}};
      if (b == 0) bt.user = {8'(alen), 36'(plen), 2'(sid), 1'b0, 1'b1}; // AAD_LEN|PKT_LEN|SID|err|SOP
      else        bt.user = '0;
      bt.last = (b == beats-1);
      enc_tx_q.push_back(bt);
    end
    gen_bytes += plen;
    aad_rec_q[sid].push_back(alen);   // 发包记录（DEC 输入 TUSER.AAD_LEN 补值源，非 DUT 信号）
  endtask

  task automatic gen_enc_pkts(input int pps, input bit rand_len);
    int sp_cnt[4]; int i, sid, plen;
    sp_cnt = '{default:0};
    for (i = 0; i < pps*STREAM_NUM; i++) begin
      sid = (i*3) % STREAM_NUM;                       // N=4 流 stride-3 交错〔D-12/16〕
      if (rand_len) plen = 1536 + 64*((rnd()>>8) % 1025);  // 随机 ≥1500B（64B 对齐，尾拍全 keep）
      else          plen = 65536;                     // 定长 64KB
      gen_one_pkt(sid, sp_cnt[sid], 16, plen);        // AAD_LEN=16B（E3：0 字节 AAD 拒收）
      sp_cnt[sid]++;
    end
  endtask

  // ---------------- AXI-Lite 驱动（clk_cfg） ----------------
  task automatic axi_wr(input logic [CFG_ADDR_W-1:0] a, input logic [CFG_DATA_W-1:0] d,
                        input bit need_resp = 1'b1);
    int ta, tw, tb;
    $display("[AXI-WR] %03h <= %08h @%0t", a, d, $time);
    @(posedge clk_cfg);
    awaddr <= a; awvalid <= 1'b1; wdata <= d; wstrb <= 4'hF; wvalid <= 1'b1; bready <= 1'b1;
    fork
      begin
        @(posedge clk_cfg); ta = 0;
        while (awready !== 1'b1 && ta < 200) begin @(posedge clk_cfg); ta++; end
        awvalid <= 1'b0;
      end
      begin
        @(posedge clk_cfg); tw = 0;
        while (wready !== 1'b1 && tw < 200) begin @(posedge clk_cfg); tw++; end
        wvalid <= 1'b0;
      end
    join
    if (ta >= 200 || tw >= 200)
      $display("[AXI-WARN] %03h AW/W 握手超时 ta=%0d tw=%0d", a, ta, tw);
    // BRESP 有界等待：SOFT_RST 写会复位 M8 自身（含 AXI FSM），BRESP 不回〔M8 自审〕，
    // 发后即走（need_resp=0）；其余写有界等待，超时告警不阻塞。
    @(posedge clk_cfg);
    tb = 0;
    while (bvalid !== 1'b1 && tb < 200) begin @(posedge clk_cfg); tb++; end
    bready <= 1'b0;
    if (need_resp && tb >= 200) $display("[AXI-WARN] %03h BRESP 超时", a);
    $display("[AXI-WR-DONE] %03h @%0t", a, $time);
  endtask

  task automatic axi_rd(input logic [CFG_ADDR_W-1:0] a, output logic [CFG_DATA_W-1:0] d);
    int t;
    @(posedge clk_cfg);
    araddr <= a; arvalid <= 1'b1; rready <= 1'b1;
    @(posedge clk_cfg);
    t = 0; while (arready !== 1'b1 && t < 200) begin @(posedge clk_cfg); t++; end
    arvalid <= 1'b0;
    @(posedge clk_cfg);
    t = 0; while (rvalid !== 1'b1 && t < 200) begin @(posedge clk_cfg); t++; end
    d = rdata;
    rready <= 1'b0;
    if (t >= 200) $display("[AXI-WARN] %03h RRESP 超时", a);
  endtask

  bit   bypass_mode = 0;   // 声明前移（修前向引用编译缺陷）：phase_reset_cfg(:222) 使用早于原声明(:388)

  task automatic phase_reset_cfg();   // 每相位前：重配 KEY/IV + IV_RELOAD 归位 IV 计数器〔②-6〕
    int n; logic [CFG_ADDR_W-1:0] base; logic [CFG_DATA_W-1:0] v;
    // 注：不用 CTRL.SOFT_RST——rst_cfg_n=hard&soft 组合会复位 M8 自身 AXI FSM
    //     （BRESP 丢失、后续写全超时，疑似软复位释放死锁）→ 缺陷观察项 DEF 候选，
    //     本 TB 改用设计意图机制 IV_RELOAD 归位每流 IV 计数器（不改 RTL）。
    axi_rd(ADDR_VERSION, v);
    $display("[CFG] VERSION(pre)=%08h @%0t", v, $time);
    for (n = 0; n < STREAM_NUM; n++) begin
      base = CFG_ADDR_W'(ADDR_CTX_BASE + n*ADDR_CTX_STRIDE);
      axi_wr(base + CTX_OFF_KEY_W0, 32'h0123_4567 + n);
      axi_wr(base + CTX_OFF_KEY_W1, 32'h89AB_CDEF);
      axi_wr(base + CTX_OFF_KEY_W2, 32'h0011_2233);
      axi_wr(base + CTX_OFF_KEY_W3, 32'h4455_6677 + n);
      axi_wr(base + CTX_OFF_IV_INIT_W0, 32'h1111_0000 + n);
      axi_wr(base + CTX_OFF_IV_INIT_W1, 32'h2222_0000);
      axi_wr(base + CTX_OFF_IV_INIT_W2, 32'h3333_0000);
      axi_wr(base + CTX_OFF_CTRL, 32'h3);        // KEY_VALID|IV_RELOAD
      axi_wr(base + CTX_OFF_CTRL, 32'h1);        // KEY_VALID
    end
    if (bypass_mode) axi_wr(ADDR_CTRL, 32'h5);   // 对照冒烟：CORE_EN + MODE=1 旁路直通
    else             axi_wr(ADDR_CTRL, 32'h4);   // CORE_EN=1, MODE=0(GCM)
    repeat (2000) @(posedge clk_cfg);            // 等 M9 C1/C2 全部握手回执（4 流×key+iv）
    axi_rd(ADDR_VERSION, v);
    $display("[CFG] VERSION(post)=%08h", v);
    axi_rd(12'h100, v);
    $display("[CFG] KEY0_W0(readback)=%08h (exp 01234567)", v);
  endtask

  // ---------------- 驱动器 ----------------
  task automatic enc_driver(input bit gaps);     // ENC 输入（0=连续无空隙）
    beat_t b;
    while (enc_tx_q.size() > 0) begin
      b = enc_tx_q.pop_front();
      if (gaps) begin
        int g; g = (rnd()>>8) % 4;
        s_enc_tvalid <= 1'b0;
        repeat (g) @(posedge clk_data);
      end
      s_enc_tdata <= b.data; s_enc_tkeep <= b.keep; s_enc_tstrb <= b.keep;
      s_enc_tuser <= b.user; s_enc_tlast <= b.last; s_enc_tvalid <= 1'b1;
      @(posedge clk_data);
      while (s_enc_tready !== 1'b1) @(posedge clk_data);
    end
    s_enc_tvalid <= 1'b0;
    $display("[DRV] enc_driver done @%0t", $time);
  endtask

  task automatic dec_driver(input int src);      // src=1 影子回环 / 2 回放
    beat_t b;
    forever begin
      if (src == 1) begin
        if (sh_q.size() > 0) b = sh_q.pop_front();
        else if (sh_src_done) break;
        else begin s_dec_tvalid <= 1'b0; s_dec_tlast <= 1'b0; @(posedge clk_data); continue; end  // 空窗插气泡：撤 TVALID 防上一拍重复握手〔DEF-3 触发源修复〕
      end else begin
        if (dec_tx_q.size() > 0) b = dec_tx_q.pop_front();
        else break;
      end
      s_dec_tdata <= b.data; s_dec_tkeep <= b.keep; s_dec_tstrb <= b.keep;
      s_dec_tuser <= b.user; s_dec_tlast <= b.last; s_dec_tvalid <= 1'b1;
      @(posedge clk_data);
      while (s_dec_tready !== 1'b1) @(posedge clk_data);
    end
    s_dec_tvalid <= 1'b0;
    $display("[DRV] dec_driver done @%0t", $time);
  endtask

  task automatic tag_driver(input int src);      // src=1 影子 Tag / 2 回放 Tag
    tag_t t;
    forever begin
      if (src == 1) begin
        if (sh_tag_q.size() > 0) t = sh_tag_q.pop_front();
        else if (sh_src_done) break;
        else begin @(posedge clk_data); continue; end
      end else begin
        if (dec_tag_q.size() > 0) t = dec_tag_q.pop_front();
        else break;
      end
      // [TP-CR] 点C 回放取出值（tag_driver 弹出拍，D-2026-12-10-16，纯观测）
      if (tri_probe_en && triCr_n < 32) begin
        triCr_n++;
        $fdisplay(probe_fd, "[TP-CR] n=%0d cyc=%0d tag=%032h sid=%0d", triCr_n, cyc, t.tag, t.sid);
      end
      tag_dec_data <= t.tag; tag_dec_sid <= t.sid; tag_dec_valid <= 1'b1;
      @(posedge clk_data);
      while (tag_dec_ready !== 1'b1) @(posedge clk_data);
      tag_dec_valid <= 1'b0;
    end
    $display("[DRV] tag_driver done @%0t", $time);
  endtask

  // ---------------- 测量与监测（②-16 口径：M_AXIS 线路字节、全窗口） ----------------
  bit    enc_meas_en = 0, dec_meas_en = 0;
  longint enc_bytes, enc_beats, enc_t0c, enc_t1c, enc_t0o, enc_t1o; bit enc_t0s;
  longint dec_bytes, dec_beats, dec_t0c, dec_t1c, dec_t0o, dec_t1o; bit dec_t0s;
  longint enc_in_beats, dec_in_beats;       // 输入握手拍数（窗口起点）
  int     cap_sel = 0;                      // 0=不捕获 1=capA 2=capC
  bit     shadow_en = 0;
  longint enc_out_beats, enc_tag_cnt;

  always @(posedge clk_data) begin
    if (enc_meas_en) begin
      if (s_enc_tvalid && s_enc_tready) begin
        enc_in_beats++;
        if (!enc_t0s) begin enc_t0c = cyc; enc_t0s = 1; end
      end
      if (m_enc_tvalid && m_enc_tready) begin
        enc_bytes += longint'($countones(m_enc_tkeep));
        enc_beats++; enc_t1c = cyc;
        if (enc_t0o == 0) enc_t0o = cyc;
        enc_t1o = cyc;
      end
    end
    if (m_enc_tvalid && m_enc_tready) enc_out_beats++;
    if (tag_enc_valid && tag_enc_ready) enc_tag_cnt++;
  end

  // ENC 输出捕获 + 影子回环 FIFO
  beat_t m_beat; tag_t m_tag;
  always @(posedge clk_data) begin
    if (m_enc_tvalid && m_enc_tready) begin
      m_beat.data = m_enc_tdata; m_beat.keep = m_enc_tkeep;
      m_beat.user = m_enc_tuser; m_beat.last = m_enc_tlast;
      //  B〔D-2026-12-10-5〕DEC 修复：M7 出口 TUSER.AAD_LEN=0 为契约（ICD §3:122），
      // DEC 输入 AAD_LEN 属上游/TB 义务 → 回环 SOP 拍按 TB 发包记录（per-SID 序）补真实值；
      // 其余字段（PKT_LEN/SID/err/SOP）口径不动。判据/期望值/XOR 改动。
      if (m_beat.user[0] && aad_rec_q[int'(m_beat.user[3:2])].size() > 0)
        m_beat.user[47:40] = 8'(aad_rec_q[int'(m_beat.user[3:2])].pop_front());
      if (cap_sel == 1) capA_q.push_back(m_beat);
      if (cap_sel == 2) capC_q.push_back(m_beat);
      if (shadow_en)    sh_q.push_back(m_beat);
    end
    if (tag_enc_valid && tag_enc_ready) begin
      m_tag.tag = tag_enc_data; m_tag.sid = tag_enc_sid;
      // [TP-B] 点B M7 Tag口出口值（TB 端口捕获拍）/ [TP-CP] 点C 存入值，D-2026-12-10-16
      if (tri_probe_en && triB_n < 32) begin
        triB_n++;
        $fdisplay(probe_fd, "[TP-B] n=%0d cyc=%0d tag=%032h sid=%0d", triB_n, cyc, tag_enc_data, tag_enc_sid);
      end
      if (cap_sel == 1) begin
        tagA_q.push_back(m_tag);
        if (tri_probe_en && triCp_n < 32) begin
          triCp_n++;
          $fdisplay(probe_fd, "[TP-CP] n=%0d cyc=%0d tag=%032h sid=%0d", triCp_n, cyc, m_tag.tag, m_tag.sid);
        end
      end
      if (cap_sel == 2) begin
        tagC_q.push_back(m_tag);
        if (tri_probe_en && triCp_n < 32) begin
          triCp_n++;
          $fdisplay(probe_fd, "[TP-CP] n=%0d cyc=%0d tag=%032h sid=%0d", triCp_n, cyc, m_tag.tag, m_tag.sid);
        end
      end
      if (shadow_en)    sh_tag_q.push_back(m_tag);
    end
  end

  // ---------------- DEC 输出 XOR 比对通道 ----------------
  bit     dec_chk_en = 0;
  int     xor_err = 0, xor_cmp_bytes = 0, xor_mm_log = 0;
  int     dec_sp_cnt[4];
  int     dec_pos, dec_csid, dec_csp;
  longint dec_done_pkts;
  longint exp_dec_pkts;                     // 相位期望包数（drain 等待）

  always @(posedge clk_data) begin
    if (dec_meas_en) begin
      if (s_dec_tvalid && s_dec_tready) begin
        dec_in_beats++;
        if (!dec_t0s) begin dec_t0c = cyc; dec_t0s = 1; end
      end
      if (m_dec_tvalid && m_dec_tready) begin
        dec_bytes += longint'($countones(m_dec_tkeep));
        dec_beats++; dec_t1c = cyc;
        if (dec_t0o == 0) dec_t0o = cyc;
        dec_t1o = cyc;
      end
    end
    if (dec_chk_en && m_dec_tvalid && m_dec_tready) begin
      if (dec_pos == 0) begin
        dec_csid = int'(m_dec_tuser[3:2]);
        dec_csp  = dec_sp_cnt[dec_csid];
        dec_sp_cnt[dec_csid] = dec_sp_cnt[dec_csid] + 1;
      end
      for (int k = 0; k < KEEP_W; k++) begin
        if (m_dec_tkeep[k]) begin
          xor_cmp_bytes++;
          if (m_dec_tdata[k*8 +: 8] !== plain_byte(dec_csid, dec_csp, dec_pos + k)) begin
            xor_err++;
            if (xor_mm_log < 8) begin
              xor_mm_log++;
              $display("[XOR-FAIL] %0t sid=%0d sp=%0d pos=%0d exp=%02h got=%02h",
                $time, dec_csid, dec_csp, dec_pos+k,
                plain_byte(dec_csid, dec_csp, dec_pos+k), m_dec_tdata[k*8 +: 8]);
            end
          end
        end
      end
      if (m_dec_tlast) begin dec_pos = 0; dec_done_pkts++; end
      else dec_pos += KEEP_W;
    end
  end

  // ---------------- DEF-2026-12-09-3 波形收敛打点（+TP_PROBE 门控，纯观测） ----------------
  // 红线：仅 TB 侧层级引用 dut.u_axis_if.*，零 RTL 改动、不改行为。
  // 目的：① desc start vs 真实起址逐包对账（126 拍偏移唯一解）② DEC 死锁 FSM 停态。
  bit   probe_en = 0;
  longint pr_cyc_cnt = 0, pr_dump_cnt = 0;
  longint pr_enc_wr_pkt = 0, pr_dec_wr_pkt = 0;
  longint pr_enc_rd_pkt = 0, pr_dec_rd_pkt = 0;
  longint pr_enc_out_pkt = 0, pr_dec_out_pkt = 0;
  bit     pr_enc_in_pkt = 0, pr_dec_in_pkt = 0;
  longint pr_enc_start = 0, pr_dec_start = 0, pr_enc_words = 0, pr_dec_words = 0;
  longint pr_enc_lstart = 0, pr_dec_lstart = 0, pr_enc_lwords = 0, pr_dec_lwords = 0;

  initial begin
    probe_en = $test$plusargs("TP_PROBE");
    tri_probe_en = probe_en;
    if (probe_en) begin
      probe_fd = $fopen("def3_probe.log", "w");
      if (probe_fd == 0) probe_fd = 1;
      $fdisplay(probe_fd, "[PROBE] DEF-2026-12-09-3 打点启动（ENC/DEC 写侧包界+desc 对账+DEC FSM 停态）");
    end
  end

  always @(posedge clk_data) if (probe_en) begin
    pr_cyc_cnt++;
    // ---- ENC 写侧包界（真实起址=wr_ext 当拍值）----
    // 探针口径（防误读，2026-12-10 刘口径修正）：[PWR-ENC] 仅在 SOP/TLAST 两点打印，
    //   中间拍静默 pr_enc_words++（不打日志）——每包恰 2 属正常口径，
    //   「日志无中间拍行」≠「仅 1 受理」；受理拍数以 TLAST 行 real_words 为准。
    if (dut.u_axis_if.w_wr_enc_accept) begin
      if (!pr_enc_in_pkt) begin
        pr_enc_in_pkt = 1; pr_enc_words = 1;
        pr_enc_start = longint'(dut.u_axis_if.w_buf_enc_wr_ext);
        if (pr_enc_wr_pkt < 8)
          $fdisplay(probe_fd, "[PWR-ENC] pkt=%0d SOP cyc=%0d real_start=%0h wr_state=%0d byp_eff=%b",
                    pr_enc_wr_pkt, cyc, dut.u_axis_if.w_buf_enc_wr_ext,
                    dut.u_axis_if.w_out_enc_wr_state, dut.u_axis_if.w_out_enc_byp_eff);
      end else pr_enc_words++;
      if (dut.u_axis_if.w_wr_enc_last) begin
        pr_enc_lstart = pr_enc_start; pr_enc_lwords = pr_enc_words;
        if (pr_enc_wr_pkt < 8)
          $fdisplay(probe_fd, "[PWR-ENC] pkt=%0d TLAST cyc=%0d real_words=%0d wr_state=%0d",
                    pr_enc_wr_pkt, cyc, pr_enc_words, dut.u_axis_if.w_out_enc_wr_state);
        pr_enc_in_pkt = 0; pr_enc_wr_pkt++;
      end
    end
    if (dut.u_axis_if.w_desc_enc_push && pr_enc_wr_pkt <= 8 && pr_enc_wr_pkt > 0)
      $fdisplay(probe_fd, "[PDESC-ENC] pkt=%0d push cyc=%0d desc_start=%0h desc_words=%0d byp=%b concl=%b | real_start=%0h real_words=%0d",
                pr_enc_wr_pkt-1, cyc, dut.u_axis_if.w_desc_enc_start_r,
                dut.u_axis_if.w_desc_enc_words_r, dut.u_axis_if.w_desc_enc_byp_r,
                dut.u_axis_if.w_desc_enc_concl_r, pr_enc_lstart, pr_enc_lwords);
    if (dut.u_axis_if.w_rd_enc_deq && pr_enc_rd_pkt < 8) begin
      $fdisplay(probe_fd, "[PRD-ENC] pkt=%0d deq cyc=%0d head_raw=%0h rd_ext=%0h rd_state=%0d",
                pr_enc_rd_pkt, cyc, dut.u_axis_if.w_desc_enc_head,
                dut.u_axis_if.w_buf_enc_rd_ext, dut.u_axis_if.w_out_enc_rd_state);
      pr_enc_rd_pkt++;
    end
    if (m_enc_tvalid && m_enc_tready && m_enc_tuser[0] && pr_enc_out_pkt < 3) begin
      $fdisplay(probe_fd, "[POUT-ENC] pkt=%0d SOP cyc=%0d tuser=%0h data0=%0h",
                pr_enc_out_pkt, cyc, m_enc_tuser, m_enc_tdata);
      pr_enc_out_pkt++;
    end

    // ---- DEC 写侧包界 + desc 对账 ----
    if (dut.u_axis_if.w_wr_dec_accept) begin
      if (!pr_dec_in_pkt) begin
        pr_dec_in_pkt = 1; pr_dec_words = 1;
        pr_dec_start = longint'(dut.u_axis_if.w_buf_dec_wr_ext);
        if (pr_dec_wr_pkt < 4)
          $fdisplay(probe_fd, "[PWR-DEC] pkt=%0d SOP cyc=%0d real_start=%0h wr_state=%0d byp_eff=%b owner=%0d inflight=%0d",
                    pr_dec_wr_pkt, cyc, dut.u_axis_if.w_buf_dec_wr_ext,
                    dut.u_axis_if.w_out_dec_wr_state, dut.u_axis_if.w_out_dec_byp_eff,
                    dut.u_axis_if.w_wr_dec_owner, dut.u_axis_if.w_inflight_dec);
      end else pr_dec_words++;
      if (dut.u_axis_if.w_wr_dec_last) begin
        pr_dec_lstart = pr_dec_start; pr_dec_lwords = pr_dec_words;
        if (pr_dec_wr_pkt < 4)
          $fdisplay(probe_fd, "[PWR-DEC] pkt=%0d TLAST cyc=%0d real_words=%0d wr_state=%0d",
                    pr_dec_wr_pkt, cyc, pr_dec_words, dut.u_axis_if.w_out_dec_wr_state);
        pr_dec_in_pkt = 0; pr_dec_wr_pkt++;
      end
    end
    if (dut.u_axis_if.w_desc_dec_push && pr_dec_wr_pkt <= 4 && pr_dec_wr_pkt > 0)
      $fdisplay(probe_fd, "[PDESC-DEC] pkt=%0d push cyc=%0d desc_start=%0h desc_words=%0d byp=%b concl=%b | real_start=%0h real_words=%0d",
                pr_dec_wr_pkt-1, cyc, dut.u_axis_if.w_desc_dec_start_r,
                dut.u_axis_if.w_desc_dec_words_r, dut.u_axis_if.w_desc_dec_byp_r,
                dut.u_axis_if.w_desc_dec_concl_r, pr_dec_lstart, pr_dec_lwords);
    if (dut.u_axis_if.w_rd_dec_deq && pr_dec_rd_pkt < 4) begin
      $fdisplay(probe_fd, "[PRD-DEC] pkt=%0d deq cyc=%0d head_raw=%0h rd_ext=%0h rd_state=%0d",
                pr_dec_rd_pkt, cyc, dut.u_axis_if.w_desc_dec_head,
                dut.u_axis_if.w_buf_dec_rd_ext, dut.u_axis_if.w_out_dec_rd_state);
      pr_dec_rd_pkt++;
    end
    if (m_dec_tvalid && m_dec_tready && m_dec_tuser[0] && pr_dec_out_pkt < 4) begin
      $fdisplay(probe_fd, "[POUT-DEC] pkt=%0d SOP cyc=%0d tuser=%0h data0=%0h",
                pr_dec_out_pkt, cyc, m_dec_tuser, m_dec_tdata);
      pr_dec_out_pkt++;
    end

    // ---- DEC 全局 FSM 停态周期快照（上限 40 条，防日志爆炸）----
    if ((pr_cyc_cnt % 20000) == 0 && pr_dump_cnt < 40) begin
      pr_dump_cnt++;
      $fdisplay(probe_fd, "[PDEC] cyc=%0d in_st=%0d wr_st=%0d rd_st=%0d owner=%0d inflight=%0d desc_cnt=%0d wr_acc=%0d res_gnt=%0d byp_gnt=%0d res_vld=%0d byp_dec=%0d byp_eff=%0d s_rdy=%b skid_pop=%0d deq=%0d disc=%0d m_val=%b",
                cyc, dut.u_axis_if.w_in_dec_state, dut.u_axis_if.w_out_dec_wr_state,
                dut.u_axis_if.w_out_dec_rd_state, dut.u_axis_if.w_wr_dec_owner,
                dut.u_axis_if.w_inflight_dec, dut.u_axis_if.w_desc_dec_cnt,
                dut.u_axis_if.w_wr_dec_accept, dut.u_axis_if.w_res_dec_grant,
                dut.u_axis_if.w_byp_dec_grant, dut.u_axis_if.i_res_dec_valid,
                dut.w_byp_dec, dut.u_axis_if.w_out_dec_byp_eff, s_dec_tready,
                dut.u_axis_if.w_skid_dec_pop, dut.u_axis_if.w_rd_dec_deq,
                dut.u_axis_if.w_rd_dec_discard, m_dec_tvalid);
    end
  end

  // ---------------- DEF-6 一拍分辨探针（+TP_PROBE 门控，纯观测） ----------------
  // 分辨判据（DEF-2026-12-09-6 §4）：p8（pkt=7）[DEF6-DESC] concl 与 desc push 有无
  //   concl=0 → 候选①（E2 口径错位 gcm_ctl:234）；desc 未 push → 候选②（CHECK 空洞家族）；
  //   [DEF6-E2]/[DEF6-DISC] 为一拍事件实证（E2 命中拍 / desc 静默丢弃拍）。
  longint def6_desc_n = 0, def6_ddesc_n = 0, def6_deq_n = 0, def6_disc_n = 0, def6_ddisc_n = 0, def6_e2_n = 0;
  always @(posedge clk_data) if (probe_en) begin
    if (dut.u_axis_if.w_desc_enc_push) begin
      def6_desc_n++;
      $fdisplay(probe_fd, "[DEF6-DESC] n=%0d cyc=%0d start=%0h words=%0d byp=%b concl=%b",
                def6_desc_n, cyc, dut.u_axis_if.w_desc_enc_start_r,
                dut.u_axis_if.w_desc_enc_words_r, dut.u_axis_if.w_desc_enc_byp_r,
                dut.u_axis_if.w_desc_enc_concl_r);
    end
    if (dut.u_ctl_enc.w_e2_hit) begin
      def6_e2_n++;
      $fdisplay(probe_fd, "[DEF6-E2] n=%0d cyc=%0d plen=%0d blk_cnt=%0d",
                def6_e2_n, cyc, dut.u_ctl_enc.w_cur_plen,
                dut.u_ctl_enc.i_blk_pkt_byte_cnt);
    end
    if (dut.u_axis_if.w_rd_enc_deq) begin
      def6_deq_n++;
      $fdisplay(probe_fd, "[DEF6-DEQ] n=%0d cyc=%0d pass_ok=%b head_raw=%0h",
                def6_deq_n, cyc, dut.u_axis_if.w_rd_enc_pass_ok,
                dut.u_axis_if.w_desc_enc_head);
    end
    if (dut.u_axis_if.w_rd_enc_discard) begin
      def6_disc_n++;
      $fdisplay(probe_fd, "[DEF6-DISC] n=%0d cyc=%0d pass_ok=%b head_raw=%0h",
                def6_disc_n, cyc, dut.u_axis_if.w_rd_enc_pass_ok,
                dut.u_axis_if.w_desc_enc_head);
    end
    if (dut.u_axis_if.w_desc_dec_push) begin
      def6_ddesc_n++;
      $fdisplay(probe_fd, "[DEF6-DDESC] n=%0d cyc=%0d start=%0h words=%0d byp=%b concl=%b",
                def6_ddesc_n, cyc, dut.u_axis_if.w_desc_dec_start_r,
                dut.u_axis_if.w_desc_dec_words_r, dut.u_axis_if.w_desc_dec_byp_r,
                dut.u_axis_if.w_desc_dec_concl_r);
    end
    if (dut.u_axis_if.w_rd_dec_discard) begin
      def6_ddisc_n++;
      $fdisplay(probe_fd, "[DEF6-DDISC] n=%0d cyc=%0d pass_ok=%b head_raw=%0h",
                def6_ddisc_n, cyc, dut.u_axis_if.w_rd_dec_pass_ok,
                dut.u_axis_if.w_desc_dec_head);
    end
  end

  // ---------------- E3 闭证探针（案 B〔D-2026-12-10-5〕：DEC 输入 AAD_LEN=0→DROP 链闭证，纯观测） ----------------
  // 口径：w_j_e3 为组合比较（i_blk_tuser[47:40]==0），空闲拍恒 1——命中=E3 丢弃判定拍，
  //       须 SOP 受理拍限定（=gcm_ctl:383/:402 w_e3_r 位条件）；w_e3_r 为命中后粘滞拍计数。
  longint e3_dec_pulse = 0, e3_dec_sticky = 0;
  longint d_sop_n = 0, d_e2_n = 0, d_e4_n = 0;
  always @(posedge clk_data) if (probe_en) begin
    if (dut.u_ctl_dec.w_acc && dut.u_ctl_dec.i_blk_sop && dut.u_ctl_dec.w_j_e3) begin
      e3_dec_pulse++;
      if (e3_dec_pulse <= 8) $fdisplay(probe_fd, "[E3-DEC] hit n=%0d cyc=%0d", e3_dec_pulse, cyc);
    end
    if (dut.u_ctl_dec.w_e3_r) e3_dec_sticky++;
    // DEC 第二丢弃源分辨（E3 修复后 concl=0 余，移交小刘/小豪）：SOP 决向量 + E2/E4
    if (dut.u_ctl_dec.w_acc && dut.u_ctl_dec.i_blk_sop) begin
      d_sop_n++;
      if (d_sop_n <= 8)
        $fdisplay(probe_fd, "[DEC-SOP] n=%0d cyc=%0d plen=%0d alen=%0d rej=%b e1z=%b e3=%b e5=%b byp=%b",
                  d_sop_n, cyc, dut.u_ctl_dec.w_tu_plen, dut.u_ctl_dec.w_tu_alen,
                  dut.u_ctl_dec.w_j_rej, dut.u_ctl_dec.w_j_e1z,
                  dut.u_ctl_dec.w_j_e3, dut.u_ctl_dec.w_j_e5, dut.u_ctl_dec.w_j_byp);
    end
    if (dut.u_ctl_dec.w_e2_hit) begin
      d_e2_n++;
      if (d_e2_n <= 8)
        $fdisplay(probe_fd, "[DEC-E2] n=%0d cyc=%0d byte_cnt=%0d tu_plen=%0d cur_plen=%0d",
                  d_e2_n, cyc, dut.u_ctl_dec.i_blk_pkt_byte_cnt,
                  dut.u_ctl_dec.w_tu_plen, dut.u_ctl_dec.w_cur_plen);
    end
    if (dut.u_ctl_dec.w_e4_r_next) begin
      d_e4_n++;
      if (d_e4_n <= 8) $fdisplay(probe_fd, "[DEC-E4] n=%0d cyc=%0d", d_e4_n, cyc);
    end
  end

  // ---------------- E4 二分对拍探针（+TP_PROBE 门控，纯观测零行为改动） ----------------
  // 目的：D-2026-12-10-15 E4 全失配二分——逐比对记录 calc/exp/sid/包序，
  //       判「同值误判 / 配对错位 / calc 链错」三选一。
  // 口径：calc 侧 sid 在 Tag 提交拍入队（u_ghash_dec:636 提交条件 w_state==4 && w_s2_valid && w_s2_last），
  //       比对拍（:653 w_tag_done_r && w_tag_exp_v）出队打印；exp 到达序另记 [CEXP] 对账。
  // 红线：仅 TB 侧层级读取 dut.u_ghash_dec.*，零 RTL 改动、不改行为。
  longint ctag_calc_n = 0, ctag_exp_n = 0, ctag_cmp_n = 0;
  int     ctag_sid;
  int     ctag_calc_sid_q[$];
  always @(posedge clk_data) if (probe_en) begin
    // calc 提交序（含被 w_tag_done_r 单挂起位覆写丢弃者，供 calc 序 vs 比对序对账）
    if (dut.u_ghash_dec.w_state == 3'd4 && dut.u_ghash_dec.w_s2_valid
        && dut.u_ghash_dec.w_s2_last) begin
      ctag_calc_n++;
      ctag_calc_sid_q.push_back(int'(dut.u_ghash_dec.w_s2_sid));
      if (ctag_calc_n <= 64)
        $fdisplay(probe_fd, "[CCALC] k=%0d cyc=%0d sid=%0d calc=%032h",
                  ctag_calc_n, cyc, dut.u_ghash_dec.w_s2_sid,
                  dut.u_ghash_dec.w_s3_sum ^ dut.u_ghash_dec.w_j0_enc[dut.u_ghash_dec.w_s2_sid]);
    end
    // exp 到达序（M7 描述符序压入）——与 [CTAG] 弹出序对账定位错位置换模式
    if (dut.u_ghash_dec.w_exp_push) begin
      ctag_exp_n++;
      if (ctag_exp_n <= 64)
        $fdisplay(probe_fd, "[CEXP] e=%0d cyc=%0d exp=%032h cnt=%0d wrp=%0d",
                  ctag_exp_n, cyc, dut.u_ghash_dec.i_tag_exp,
                  dut.u_ghash_dec.w_exp_cnt, dut.u_ghash_dec.w_exp_wr_ptr);
    end
    // 比对拍：calc（o_tag_calc 保持值）↔ exp（FIFO 头）逐包一行
    if (dut.u_ghash_dec.w_tag_done_r && dut.u_ghash_dec.w_tag_exp_v) begin
      ctag_cmp_n++;
      ctag_sid = (ctag_calc_sid_q.size() > 0) ? ctag_calc_sid_q.pop_front() : -1;
      if (ctag_cmp_n <= 64)
        $fdisplay(probe_fd, "[CTAG] pkt=%0d cyc=%0d sid=%0d calc=%032h exp=%032h MATCH=%0d rdp=%0d cnt=%0d",
                  ctag_cmp_n, cyc, ctag_sid, dut.u_ghash_dec.o_tag_calc,
                  dut.u_ghash_dec.w_tag_exp_r,
                  (dut.u_ghash_dec.o_tag_calc == dut.u_ghash_dec.w_tag_exp_r),
                  dut.u_ghash_dec.w_exp_rd_ptr, dut.u_ghash_dec.w_exp_cnt);
    end
  end

  // ---------------- E4 三分定位探针（D-2026-12-10-16，+TP_PROBE 门控，纯观测零行为改动） ----------------
  // 点 A：M7 ENC Tag FIFO 推入值（w_tag_enc_push=desc 弹出拍，tag=desc tag 字段）
  //       [TP-R] 读出拍（M7 写侧 w_wr_enc_tag 锁存=w_tag_reg 读出时刻值）
  //       [TP-W] 写侧源头（gcm_ctl(ENC) i_gh_tag_valid 拍，gcm_ctl:431-433 w_tag_reg 写）
  // 点 B/C：TB 端口捕获/队列存取（[TP-B]/[TP-CP]/[TP-CR]，捕获块与 tag_driver 内打点）
  // 红线：仅 TB 层级读取 dut.*，零 RTL 改动。
  always @(posedge clk_data) if (tri_probe_en) begin
    if (dut.u_ctl_enc.i_gh_tag_valid) begin
      triW_n++;
      if (triW_n <= 32)
        $fdisplay(probe_fd, "[TP-W] n=%0d cyc=%0d calc=%032h sid=%0d",
                  triW_n, cyc, dut.u_ctl_enc.i_gh_tag_calc, dut.u_ctl_enc.i_gh_tag_sid);
    end
    if (dut.u_axis_if.w_wr_enc_accept && dut.u_axis_if.w_wr_enc_last) begin
      triR_n++;
      if (triR_n <= 32)
        $fdisplay(probe_fd, "[TP-R] n=%0d cyc=%0d tag=%032h sid=%0d",
                  triR_n, cyc, dut.u_axis_if.w_wr_enc_tag, dut.u_axis_if.w_wr_enc_sid);
    end
    if (dut.u_axis_if.w_tag_enc_push) begin
      triA_n++;
      if (triA_n <= 32)
        $fdisplay(probe_fd, "[TP-A] n=%0d cyc=%0d tag=%032h sid=%0d head=%0h",
                  triA_n, cyc,
                  dut.u_axis_if.w_desc_enc_head[dut.u_axis_if.DESC_TAG_LSB +: TAG_W],
                  dut.u_axis_if.w_desc_enc_head[dut.u_axis_if.DESC_SID_LSB +: SID_W],
                  dut.u_axis_if.w_desc_enc_head);
    end
  end

  // ---------------- R2 GHASH 块流探针（D-2026-12-10-17，+TP_PROBE 门控，纯观测零行为改动） ----------------
  // 的：ENC/DEC 两条 GHASH calc 链互斥根因——逐块 dump 两侧 ghash 入块流
  //       （消费拍 = i_blk_adv && o_blk_ready，1 拍 = 4×128b 按 i_blk_valid 掩码展开），
  //       + 度块（u_ghash_*.w_len_blk 于 tlast 消费拍采样，ghash 内部由 TUSER 算）
  //       + J0（gcm_ctr o_j0，包内电平取上升沿）/ E_K(J0)（1 拍脉冲）。
  // [COUT]：TB capA 捕获源（ENC 输出 M_AXIS 拍）——DEC 回放输入即此流，三方块流对拍第三路。
  // 红线：仅 TB 层级读取 dut.*，零 RTL 改动、不改行为。
  longint gblkE_n = 0, gblkD_n = 0, cout_n = 0, j0E_n = 0, j0D_n = 0, ej0E_n = 0, ej0D_n = 0;
  int gblkE_pkt = 0, gblkD_pkt = 0, gblkE_idx = 0, gblkD_idx = 0;
  int gblkE_sid = -1, gblkD_sid = -1;
  int cout_pkt = 0, cout_idx = 0, cout_sid = -1;
  int gblkE_sp[4], gblkD_sp[4], cout_sp[4];
  bit j0vE_r = 0, j0vD_r = 0;
  always @(posedge clk_data) if (tri_probe_en) begin
    // ---- ENC 侧 GHASH 入块流 ----
    if (dut.w_enc_gh_blk_adv && dut.w_enc_gh_ready) begin
      if (dut.w_enc_gh_tuser[0]) begin          // SOP 拍：新包（ghash TUSER 仅 SOP 采样）
        gblkE_pkt++; gblkE_idx = 0;
        gblkE_sid = int'(dut.w_enc_gh_tuser[3:2]);
      end
      for (int k = 0; k < 4; k++) begin
        if (dut.w_enc_gh_blk_valid[k]) begin
          $fdisplay(probe_fd, "[GBLK] side=E pkt=%0d sid=%0d idx=%0d kind=D blk=%032h",
                    gblkE_pkt, gblkE_sid, gblkE_idx, dut.w_enc_gh_blk_data[k*128 +: 128]);
          gblkE_n++; gblkE_idx++;
        end
      end
      if (dut.w_enc_gh_tlast) begin
        $fdisplay(probe_fd, "[GBLK] side=E pkt=%0d sid=%0d idx=%0d kind=L blk=%032h",
                  gblkE_pkt, gblkE_sid, gblkE_idx, dut.u_ghash_enc.w_len_blk);
        gblkE_n++; gblkE_idx++;
      end
    end
    // ---- DEC 侧 GHASH 入块流 ----
    if (dut.w_dec_gh_blk_adv && dut.w_dec_gh_ready) begin
      if (dut.w_dec_gh_tuser[0]) begin
        gblkD_pkt++; gblkD_idx = 0;
        gblkD_sid = int'(dut.w_dec_gh_tuser[3:2]);
      end
      for (int k = 0; k < 4; k++) begin
        if (dut.w_dec_gh_blk_valid[k]) begin
          $fdisplay(probe_fd, "[GBLK] side=D pkt=%0d sid=%0d idx=%0d kind=D blk=%032h",
                    gblkD_pkt, gblkD_sid, gblkD_idx, dut.w_dec_gh_blk_data[k*128 +: 128]);
          gblkD_n++; gblkD_idx++;
        end
      end
      if (dut.w_dec_gh_tlast) begin
        $fdisplay(probe_fd, "[GBLK] side=D pkt=%0d sid=%0d idx=%0d kind=L blk=%032h",
                  gblkD_pkt, gblkD_sid, gblkD_idx, dut.u_ghash_dec.w_len_blk);
        gblkD_n++; gblkD_idx++;
      end
    end
    // ---- J0（gcm_ctr o_j0={IV,CNT_J0=1}，包内电平→上升沿登记）/ E_K(J0)（M3 回收 1 拍脉冲）----
    j0vE_r <= dut.w_enc_ctr_j0_valid;
    j0vD_r <= dut.w_dec_ctr_j0_valid;
    if (dut.w_enc_ctr_j0_valid && !j0vE_r) begin
      j0E_n++;
      $fdisplay(probe_fd, "[GBLK] side=E pkt=%0d sid=%0d idx=-1 kind=J0 blk=%032h",
                gblkE_pkt + 1, int'(dut.w_enc_ctr_sid), dut.w_enc_ctr_j0);
    end
    if (dut.w_dec_ctr_j0_valid && !j0vD_r) begin
      j0D_n++;
      $fdisplay(probe_fd, "[GBLK] side=D pkt=%0d sid=%0d idx=-1 kind=J0 blk=%032h",
                gblkD_pkt + 1, int'(dut.w_dec_ctr_sid), dut.w_dec_ctr_j0);
    end
    if (dut.w_enc_gh_j0_valid) begin
      ej0E_n++;
      $fdisplay(probe_fd, "[GBLK] side=E pkt=? sid=%0d idx=-2 kind=EJ0 blk=%032h",
                int'(dut.w_enc_gh_j0_sid), dut.w_enc_gh_j0_enc);
    end
    if (dut.w_dec_gh_j0_valid) begin
      ej0D_n++;
      $fdisplay(probe_fd, "[GBLK] side=D pkt=? sid=%0d idx=-2 kind=EJ0 blk=%032h",
                int'(dut.w_dec_gh_j0_sid), dut.w_dec_gh_j0_enc);
    end
    // ---- [COUT] ENC 输出拍（= capA 捕获源 = DEC 回放输入）----
    if (m_enc_tvalid && m_enc_tready) begin
      if (m_enc_tuser[0]) begin
        cout_pkt++; cout_idx = 0;
        cout_sid = int'(m_enc_tuser[3:2]);
      end
      $fdisplay(probe_fd, "[COUT] pkt=%0d sid=%0d beat=%0d keep=%0h last=%b user=%012h data=%016h",
                cout_pkt, cout_sid, cout_idx, m_enc_tkeep, m_enc_tlast,
                m_enc_tuser, m_enc_tdata);
      cout_n++; cout_idx++;
    end
  end

  // ---------------- 错误口监测（全部应为 0） ----------------
  int err_pulse_cnt = 0, vfy_fail_cnt = 0;
  always @(posedge clk_data) begin
    if (e_len_ovf | e_len_mis | e_aad0 | e_sid_inv | e_any) err_pulse_cnt++;
    if (verify_fail) vfy_fail_cnt++;
  end

  // ---------------- 报告与判定 ----------------
  string dist_str = "FIXED", phase_str = "ABCVD";
  int   seed_in = 1, pps = 16, pps_gap = 8;
  int   timeout_err = 0, byte_err = 0, dup_err = 0;
  bit   judged_pass = 1;
  longint expA_bytes = 0, expC_bytes = 0;

  function automatic bit ph_on(input string s, input string c);
    for (int i = 0; i < s.len(); i++) if (s.substr(i, i) == c) return 1;
    return 0;
  endfunction

  task automatic report_meas(input string case_id, input string dir, input bit judged,
                             input longint bytes, input longint exp_bytes,
                             input longint t0c, input longint t1c, input longint t0o, input longint t1o);
    longint w; real gbps, gbps_o;
    w = t1c - t0c + 1;
    gbps   = (real'(bytes) * 1.6) / real'(w);
    gbps_o = (real'(bytes) * 1.6) / real'(t1o - t0o + 1);
    $display("TP-MEAS case=%s dist=%s dir=%s bytes=%0d exp_bytes=%0d win_cyc=%0d gbps_full=%0.3f gbps_outwin=%0.3f",
             case_id, dist_str, dir, bytes, exp_bytes, w, gbps, gbps_o);
    if (bytes != exp_bytes) begin
      byte_err++;
      $display("[TP-WARN] %s %s 输出字节 %0d != 期望 %0d", case_id, dir, bytes, exp_bytes);
    end
    if (judged) begin
      if (gbps >= 100.0)
        $display("[TESTCASE] %s dist=%s dir=%s gbps_full=%0.3f thr=100.0 judge=PASS", case_id, dist_str, dir, gbps);
      else begin
        $display("[TESTCASE] %s dist=%s dir=%s gbps_full=%0.3f thr=100.0 judge=FAIL", case_id, dist_str, dir, gbps);
        judged_pass = 0;
      end
    end else
      $display("[TESTCASE] %s dist=%s dir=%s gbps_full=%0.3f judge=OBSERVE", case_id, dist_str, dir, gbps);
  endtask

  task automatic wait_dec(input longint exp_pkts, input string who);
    longint t0 = cyc;
    while (dec_done_pkts < exp_pkts && (cyc - t0) < 500000) @(posedge clk_data);
    if (dec_done_pkts < exp_pkts) begin
      timeout_err++;
      $display("[TP-TIMEOUT] %s dec_done_pkts=%0d exp=%0d", who, dec_done_pkts, exp_pkts);
    end
  endtask

  task automatic ph_begin();
    phase_reset_cfg();
    enc_bytes = 0; enc_beats = 0; enc_t0c = 0; enc_t1c = 0; enc_t0o = 0; enc_t1o = 0;
    enc_t0s = 0; enc_in_beats = 0;
    dec_bytes = 0; dec_beats = 0; dec_t0c = 0; dec_t1c = 0; dec_t0o = 0; dec_t1o = 0;
    dec_t0s = 0; dec_in_beats = 0;
    dec_sp_cnt = '{default:0}; dec_pos = 0; dec_done_pkts = 0;
    enc_out_beats = 0; enc_tag_cnt = 0;
  endtask

  longint exp_beats, exp_pkts;
  int xor0;

  // ---------------- 心跳观测（调试/证据） ----------------
  initial begin
    forever begin
      #10000;   // 10µs
      $display("[HB] t=%0t rst_data_n=%b soft_data_n=%b in_beats=%0d out_beats=%0d dec_done=%0d e3_hit=%0d e3r_cyc=%0d d_e2=%0d d_e4=%0d s_rdy=%b s_val=%b m_val=%b",
               $time, dut.rst_data_n, dut.w_soft_data_n, enc_in_beats, enc_out_beats,
               dec_done_pkts, e3_dec_pulse, e3_dec_sticky, d_e2_n, d_e4_n, s_enc_tready, s_enc_tvalid, m_enc_tvalid);
    end
  end

  // ---------------- 主序列 ----------------
  initial begin
    if (!$value$plusargs("TP_DIST=%s",   dist_str))   dist_str   = "FIXED";
    if (!$value$plusargs("TP_SEED=%d",   seed_in))    seed_in    = 1;
    if (!$value$plusargs("TP_PHASES=%s", phase_str))  phase_str  = "ABCVD";
    bypass_mode = $test$plusargs("TP_BYPASS");
    rnd_state = seed_in * 7919 + 17;
    if (dist_str == "RANDOM") begin pps = 24; end
    else                      begin pps = 16; end
    void'($value$plusargs("TP_PPS=%d", pps));
    void'($value$plusargs("TP_PPS_GAP=%d", pps_gap));

    $display("==== TB_TP_MEASURE start dist=%s seed=%0d pps=%0d phases=%s ====", dist_str, seed_in, pps, phase_str);
    rst_n = 1'b0;
    repeat (40) @(posedge clk_data);
    rst_n = 1'b1;
    repeat (40) @(posedge clk_cfg);

    // ---- Phase A：TC-TP-1（ENC 连续无空隙 + 影子回环 XOR） ----
    if (ph_on(phase_str, "A")) begin
      $display("[PHASE] A begin @%0t", $time);
      ph_begin();
      gen_bytes = 0;
      gen_enc_pkts(pps, dist_str == "RANDOM");
      expA_bytes = gen_bytes; exp_beats = longint'(enc_tx_q.size()); exp_pkts = pps*STREAM_NUM;
      xor0 = xor_err;
      cap_sel = 1; shadow_en = 1; dec_chk_en = 1; enc_meas_en = 1; sh_src_done = 0;
      fork
        enc_driver(1'b0);
        dec_driver(1);
        tag_driver(1);
        begin wait (enc_out_beats >= exp_beats); sh_src_done = 1; end
      join
      wait_dec(exp_pkts, "A");
      enc_meas_en = 0; shadow_en = 0; dec_chk_en = 0; cap_sel = 0;
      report_meas("TC-TP-1", "ENC", 1'b1, enc_bytes, expA_bytes, enc_t0c, enc_t1c, enc_t0o, enc_t1o);
      $display("XOR-CHK phase=A mismatch=%0d cmp_bytes=%0d", xor_err - xor0, xor_cmp_bytes);
    end

    // ---- Phase B：TC-TP-1D（DEC 回放 capA，连续无空隙） ----
    if (ph_on(phase_str, "B") && capA_q.size() > 0) begin
      ph_begin();
      dec_tx_q = capA_q; dec_tag_q = tagA_q;
      exp_beats = longint'(dec_tx_q.size()); exp_pkts = longint'(tagA_q.size());
      xor0 = xor_err;
      dec_chk_en = 1; dec_meas_en = 1;
      fork
        dec_driver(2);
        tag_driver(2);
      join
      wait_dec(exp_pkts, "B");
      dec_meas_en = 0; dec_chk_en = 0;
      report_meas("TC-TP-1D", "DEC", 1'b1, dec_bytes, expA_bytes, dec_t0c, dec_t1c, dec_t0o, dec_t1o);
      $display("XOR-CHK phase=B mismatch=%0d cmp_bytes=%0d", xor_err - xor0, xor_cmp_bytes);
    end

    // ---- Phase C：TC-TP-1F（ENC 新激励 + DEC 回放 capA，双工同时） ----
    if (ph_on(phase_str, "C") && capA_q.size() > 0) begin
      ph_begin();
      gen_bytes = 0;
      gen_enc_pkts(pps, dist_str == "RANDOM");
      expC_bytes = gen_bytes;
      dec_tx_q = capA_q; dec_tag_q = tagA_q;
      exp_beats = longint'(enc_tx_q.size()); exp_pkts = longint'(tagA_q.size());
      xor0 = xor_err;
      cap_sel = 2; dec_chk_en = 1; enc_meas_en = 1; dec_meas_en = 1;
      fork
        enc_driver(1'b0);
        dec_driver(2);
        tag_driver(2);
        begin wait (enc_out_beats >= exp_beats); end
      join
      wait_dec(exp_pkts, "C");
      enc_meas_en = 0; dec_meas_en = 0; dec_chk_en = 0; cap_sel = 0;
      report_meas("TC-TP-1F", "ENC", 1'b1, enc_bytes, expC_bytes, enc_t0c, enc_t1c, enc_t0o, enc_t1o);
      report_meas("TC-TP-1F", "DEC", 1'b1, dec_bytes, expA_bytes, dec_t0c, dec_t1c, dec_t0o, dec_t1o);
      $display("XOR-CHK phase=C mismatch=%0d cmp_bytes=%0d", xor_err - xor0, xor_cmp_bytes);
    end

    // ---- Phase V：TC-TP-1F 的 ENC 侧数据补比对（capC 回放 + capC vs capA 一致性） ----
    if (ph_on(phase_str, "V") && capC_q.size() > 0) begin
      ph_begin();
      dec_tx_q = capC_q; dec_tag_q = tagC_q;
      exp_pkts = longint'(tagC_q.size());
      xor0 = xor_err;
      dec_chk_en = 1;
      fork
        dec_driver(2);
        tag_driver(2);
      join
      wait_dec(exp_pkts, "V");
      dec_chk_en = 0;
      $display("XOR-CHK phase=V(FD-ENC补比对) mismatch=%0d cmp_bytes=%0d", xor_err - xor0, xor_cmp_bytes);
      if (capC_q.size() != capA_q.size()) begin
        dup_err++;
        $display("[TP-WARN] capC beats=%0d != capA beats=%0d", capC_q.size(), capA_q.size());
      end else begin
        for (int i = 0; i < capA_q.size(); i++)
          if (capC_q[i].data !== capA_q[i].data || capC_q[i].keep !== capA_q[i].keep) begin
            dup_err++;
            if (dup_err <= 4) $display("[TP-WARN] capC vs capA beat %0d 不一致（全双工下 ENC 输出漂移）", i);
          end
        $display("FD-CONSIST capC_vs_A beats=%0d dup_err=%0d", capA_q.size(), dup_err);
      end
    end

    // ---- Phase D：TC-TP-2（随机空隙激励，观察项） ----
    if (ph_on(phase_str, "D")) begin
      ph_begin();
      gen_bytes = 0;
      gen_enc_pkts(pps_gap, dist_str == "RANDOM");
      exp_beats = longint'(enc_tx_q.size()); exp_pkts = pps_gap*STREAM_NUM;
      xor0 = xor_err;
      shadow_en = 1; dec_chk_en = 1; enc_meas_en = 1; sh_src_done = 0;
      fork
        enc_driver(1'b1);
        dec_driver(1);
        tag_driver(1);
        begin wait (enc_out_beats >= exp_beats); sh_src_done = 1; end
      join
      wait_dec(exp_pkts, "D");
      enc_meas_en = 0; shadow_en = 0; dec_chk_en = 0;
      report_meas("TC-TP-2", "ENC", 1'b0, enc_bytes, gen_bytes, enc_t0c, enc_t1c, enc_t0o, enc_t1o);
      $display("XOR-CHK phase=D mismatch=%0d cmp_bytes=%0d", xor_err - xor0, xor_cmp_bytes);
    end

    // ---- 汇总 ----
    $display("==== TP SUMMARY dist=%s seed=%0d ====", dist_str, seed_in);
    $display("XOR_RESULT: %s (mismatch=%0d cmp_bytes=%0d)",
             (xor_err == 0) ? "PASS" : "FAIL", xor_err, xor_cmp_bytes);
    $display("ERR-PULSE total=%0d verify_fail=%0d timeout=%0d byte_err=%0d dup_err=%0d",
             err_pulse_cnt, vfy_fail_cnt, timeout_err, byte_err, dup_err);
    $display("E3-DEC pulse=%0d sticky_cyc=%0d", e3_dec_pulse, e3_dec_sticky);
    if (judged_pass && xor_err == 0 && timeout_err == 0 && byte_err == 0 &&
        err_pulse_cnt == 0 && vfy_fail_cnt == 0)
      $display("TB_RESULT: PASS");
    else
      $display("TB_RESULT: FAIL");
    $finish;
  end

  // 全局超时保护
  initial begin
    #50_000_000;   // 50ms 仿真时长上限
    $display("[TP-TIMEOUT] 全局超时 50ms");
    $display("TB_RESULT: FAIL");
    $finish;
  end
endmodule
