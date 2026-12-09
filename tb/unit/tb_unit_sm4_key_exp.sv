//======================================================================
// tb/unit/tb_unit_sm4_key_exp.sv — M2 sm4_key_exp 单元测试平台（KAT + 双缓冲包边界）
// 状态：TC-ALG-2（轮密钥 32/32 KAT 比对）+ TC-KEY-1 M2 语义（双缓冲 bank 包边界生效）
// 依据：PROJECT_RULES §7（自检/期望值来源/回归）；doc/verification_matrix.md TC-ALG-2/TC-KEY-1；
//       doc/verification_plan_draft_v0.2.md §3（M2 sm4_key_exp 用例条目）；
//       doc/m2_sm4_key_exp_rtl_selfcheck.md §7（M2↔M3 会签表 + 装载时序契约 T-L1~T-L7
//       〔D-2026-12-07-7〕）/§8（包边界生效语义〔②-6〕）；
//       tools/golden/vectors/sm4_block_kat_v0.txt（GB/T 32907-2016 附录 A.1：KEY/CT/RK 标准值）；
//       tools/golden/vectors/gcm_vectors_v0.txt（GCM-D05：第二把钥 KEY/RK 标准值，换钥用）。
// 红线（§7.3）：期望值只来自 golden/KAT 文件（KEY/RK/CT 均取文件字段），采样输出端口
//       o_rk_load_{valid,sid,bank,addr,data}/o_rk_bank_sel/o_rk_valid 比对，禁止读 DUT
//       内部信号生成期望。
// 接口（D-2026-12-07-7 改后）：原 o_rk_data 全表并行读口已删除；轮密钥经**装载通道**字自描述
//       传输（valid/ready 握手），TB 模拟 M3 装载侧：i_rk_load_ready 恒 1〔T-L7〕+ 读出缓存
//       替身（装载字→影子缓存→bank_sel 读选通视图，行为与 M3 读出缓存一致）；RK 比对
//       双口径：①装载通道逐字 vs golden RK（端口直采）②读出视图整表 vs golden RK（原 o_rk_data
//       切片判据的替身口径，布局/语义不变）。
// 用例矩阵：
//   TC-ALG-2 : 写入 KAT 密钥（4 流各一次）→ 装载批 32 字逐字 + 读出视图 RK[0..31] 逐个与
//              sm4_block_kat_v0.txt 标准 RK 比对；判据=不一致数 0（128 处视图比对 + 128 字）。
//   TC-KEY-1 : 换钥序列（M2 语义部分，按 T-L1~T-L7 + A 时延语义〔D-2026-12-07-14〕
//              重锚定）：sid1 在途包（i_ctx_idle[1]=0）时换 GCM-D05 密钥，换钥全程=
//              EXPAND→LOAD 32 拍→COMMIT〔T-L7〕，全程装载/等待期视图保持旧钥（装载只写
//              非活跃 bank〔T-L1/T-L5〕、在途包按旧钥〔②-6〕）。生效判据（裁决定稿）：
//              写钥后约 579 拍（换钥全程）内包边界不切换（按旧钥完成），之后首个包边界
//              生效——窗口内包边界观测 A1~A3 必须旧钥，时延过后首边界观测 B1 原子、
//              B2/B3 新钥；其余流切片不受影响。
//              随行 T-L1/T-L2/T-L4/T-L6 端口级契约检查（addr 顺序/批 32 字/翻转条件）+
//              T-L7 反压/分批抽测窗口 A/B/C（ready=0 源端暂停：待发字保持稳定、不丢不重）。
// PASS 标记（§6）：ALL TESTS PASSED / TB_RESULT: PASS
// 编制：小孙（仿真验证）| 日期：2026-12-07（R-M2-8 适配：装载通道 + T-L1~T-L7 重锚定）
//======================================================================
`timescale 1ns / 1ps

module tb_unit_sm4_key_exp;

  import tb_utils_pkg::*;
  import golden_file_pkg::*;

  //--------------------------------------------------------------------
  // 常量（与 sm4_key_exp 默认参数一致）
  //--------------------------------------------------------------------
  localparam int STREAM_NUM = 4;
  localparam int RK_NUM     = 32;
  localparam int RK_W       = 32;
  localparam int KEY_W      = 128;

  //--------------------------------------------------------------------
  // golden 文件（plusarg 可覆盖）
  //--------------------------------------------------------------------
  string kat_file;    // SM4-BLOCK-KAT（GB32907-A1/A2：KEY/PT/CT/RK）
  string gcm_file;    // SM4-GCM 向量（GCM-D05：换钥用 KEY/RK）
  string lock_file;   // GmSSL 版本锁定文件（D4 指纹对账）

  //--------------------------------------------------------------------
  // DUT 接口信号（M2 sm4_key_exp，接口契约见 rtl 头注释 + 自审 §7 会签表〔D-2026-12-07-7〕）
  //--------------------------------------------------------------------
  logic               clk_data;
  logic               rst_data_n;
  logic [1:0]         i_key_sid;
  logic [KEY_W-1:0]   i_key_data;
  logic               i_key_wr;
  logic               o_key_ack;
  logic [STREAM_NUM-1:0] i_ctx_idle;
  // 装载通道（TB 模拟 M3 装载侧：i_rk_load_ready 恒 1〔T-L7〕）
  logic               o_rk_load_valid;
  logic [1:0]         o_rk_load_sid;
  logic               o_rk_load_bank;
  logic [4:0]         o_rk_load_addr;
  logic [RK_W-1:0]    o_rk_load_data;
  logic               i_rk_load_ready;
  logic [STREAM_NUM-1:0] o_rk_bank_sel;
  logic [STREAM_NUM-1:0] w_rk_valid;
  logic               o_h_we;
  logic [KEY_W-1:0]   o_h_wdata;

  // DUT 实例（红线：不改 RTL、不读 DUT 内部信号）
  sm4_key_exp u_dut (
    .clk_data         (clk_data),
    .rst_data_n       (rst_data_n),
    .i_key_sid        (i_key_sid),
    .i_key_data       (i_key_data),
    .i_key_wr         (i_key_wr),
    .o_key_ack        (o_key_ack),
    .i_ctx_idle       (i_ctx_idle),
    .o_rk_load_valid  (o_rk_load_valid),
    .o_rk_load_sid    (o_rk_load_sid),
    .o_rk_load_bank   (o_rk_load_bank),
    .o_rk_load_addr   (o_rk_load_addr),
    .o_rk_load_data   (o_rk_load_data),
    .i_rk_load_ready  (i_rk_load_ready),
    .o_rk_bank_sel    (o_rk_bank_sel),
    .o_rk_valid       (w_rk_valid),
    .o_h_we           (o_h_we),
    .o_h_wdata        (o_h_wdata)
  );

  // 驱动信号初始化（防 X 传播进激励口）
  initial begin
    i_key_sid      = '0;
    i_key_data     = '0;
    i_key_wr       = 1'b0;
    i_rk_load_ready = 1'b1;               // TB 模拟 M3 装载侧：本版恒 1〔T-L7〕
    i_ctx_idle     = {STREAM_NUM{1'b1}};  // 复位后默认全空闲
  end

  //--------------------------------------------------------------------
  // 时钟/复位（clk_data 200MHz；rst_data_n 异步低有效）
  //--------------------------------------------------------------------
  initial clk_data = 1'b0;
  always #2.5 clk_data = ~clk_data;

  initial begin
    rst_data_n = 1'b0;
    #100;
    rst_data_n = 1'b1;
  end

  //--------------------------------------------------------------------
  // 自检记分板（§7.2：PASS/FAIL + 错误计数 + 首个不匹配位置）
  //--------------------------------------------------------------------
  tb_scoreboard sb;
  int unsigned  n_tc_pass;
  int unsigned  n_tc_fail;

  //--------------------------------------------------------------------
  // TB 侧 M3 读出缓存替身〔D-2026-12-07-7〕：装载通道握手字→影子缓存（行为与
  // M3 读出缓存 w_rk_cache 一致，只写非活跃 bank），读出口视图=o_rk_bank_sel
  // 选通（组合直用、不打拍〔T-L3〕）。只观察输出端口，不读 DUT 内部信号。
  //--------------------------------------------------------------------
  logic [RK_W-1:0] rk_shadow [0:1][0:STREAM_NUM-1][0:RK_NUM-1];

  always @(posedge clk_data) begin
    if (rst_data_n === 1'b1 && o_rk_load_valid === 1'b1 && i_rk_load_ready === 1'b1) begin
      rk_shadow[o_rk_load_bank][o_rk_load_sid][o_rk_load_addr] <= o_rk_load_data;
    end
  end

  //--------------------------------------------------------------------
  // 装载通道监视器（端口级 T-L1/T-L2/T-L4/T-L6 契约检查 + 传输记录队列）
  // 观察输出端口 o_rk_load_*/o_rk_bank_sel 与 i_ctx_idle，不读 DUT 内部。
  //--------------------------------------------------------------------
  typedef struct {
    logic [1:0]      sid;
    logic            bank;
    logic [4:0]      addr;
    logic [RK_W-1:0] data;
  } ld_rec_t;

  ld_rec_t     ld_q[$];               // 全部装载握手记录（批数据比对用）
  int unsigned stall_cycles;          // 反压抽测占用拍数（T-L7 换钥全程拍数核算用）
  int unsigned ld_addr_exp;           // 批内下一期望 addr（0..31 循环）〔T-L1〕
  int unsigned ld_in_batch;           // 当前批已握手字数〔T-L1/T-L2〕
  logic [1:0]  ld_batch_sid;          // 批内 sid 恒定〔T-L1〕
  int unsigned ld_words_sid [0:STREAM_NUM-1]; // 自上次 bank 翻转/复位以来该流装载字数
  logic [STREAM_NUM-1:0] bank_sel_q;

  initial begin
    ld_addr_exp = 0;
    ld_in_batch = 0;
    ld_batch_sid = '0;
    foreach (ld_words_sid[i]) ld_words_sid[i] = 0;
    bank_sel_q = '0;
  end

  always @(posedge clk_data) begin
    if (rst_data_n !== 1'b1) begin
      ld_addr_exp = 0;
      ld_in_batch = 0;
      foreach (ld_words_sid[i]) ld_words_sid[i] = 0;
      bank_sel_q  = '0;
      if (o_rk_load_valid === 1'b1)                     // T-L6：复位期不得发射
        sb.fail("T-L6", "o_rk_load_valid=1 during reset");
    end
    else begin
      // ---- T-L1：valid&&ready 完成 1 字握手；addr=0..31 顺序、批 32 字、批内 sid 恒定；
      //      目标 bank=写侧非活跃 bank（T-L5：活跃 bank/旧钥不被写）----
      if (o_rk_load_valid === 1'b1 && i_rk_load_ready === 1'b1) begin
        ld_rec_t r;
        r.sid  = o_rk_load_sid;
        r.bank = o_rk_load_bank;
        r.addr = o_rk_load_addr;
        r.data = o_rk_load_data;
        ld_q.push_back(r);
        if (int'(o_rk_load_addr) != ld_addr_exp)
          sb.fail("T-L1", $sformatf("load addr exp=%0d act=%0d (expect 0..31 sequential)",
                                    ld_addr_exp, o_rk_load_addr));
        if (ld_in_batch == 0)      ld_batch_sid = o_rk_load_sid;
        else if (o_rk_load_sid !== ld_batch_sid)
          sb.fail("T-L1", $sformatf("sid changed within batch: %0d -> %0d",
                                    ld_batch_sid, o_rk_load_sid));
        if (o_rk_load_bank !== ~o_rk_bank_sel[o_rk_load_sid])
          sb.fail("T-L1", $sformatf("sid%0d load bank=%b but active bank=%b (must write non-active [T-L5])",
                                    o_rk_load_sid, o_rk_load_bank, o_rk_bank_sel[o_rk_load_sid]));
        ld_words_sid[o_rk_load_sid] = ld_words_sid[o_rk_load_sid] + 1;
        ld_addr_exp = (ld_addr_exp + 1) % RK_NUM;
        ld_in_batch = (ld_in_batch + 1) % RK_NUM;
      end
      // ---- T-L2/T-L4：bank 翻转仅在该流零在途（i_ctx_idle=1）拍发生，且翻转前该流
      //      恰完成 32 字装载（预装载 bank 必然完整）----
      for (int s = 0; s < STREAM_NUM; s++) begin
        if (o_rk_bank_sel[s] !== bank_sel_q[s]) begin
          if (i_ctx_idle[s] !== 1'b1)
            sb.fail("T-L2", $sformatf("bank flip for sid%0d while i_ctx_idle=0 (在途包冲突)", s));
          if (ld_words_sid[s] != RK_NUM)
            sb.fail("T-L2", $sformatf("bank flip for sid%0d after %0d load words (exp 32)",
                                      s, ld_words_sid[s]));
          ld_words_sid[s] = 0;
        end
      end
      bank_sel_q = o_rk_bank_sel;
    end
  end

  //--------------------------------------------------------------------
  // 写钥接受后拍数计数（A 时延语义生效观察锚点〔D-2026-12-07-14〕：
  // 写钥后约 579 拍〔换钥全程，T-L7〕内包边界不切换，之后首个包边界生效）
  //--------------------------------------------------------------------
  int unsigned c_ack;    // 自 o_key_ack 观察拍起的拍数
  bit          ack_run;  // 计数使能（TC-KEY-1 装载返回后置 1）

  initial begin
    c_ack   = 0;
    ack_run = 1'b0;
  end

  always @(negedge clk_data) if (ack_run) c_ack++;

  //--------------------------------------------------------------------
  // golden 期望值装载（只读 golden 文件字段）
  //--------------------------------------------------------------------
  // KAT 记录扫描：golden_file_pkg.commit_kat 只校验不落库，本任务取出
  // want_id 记录的 KEY/PT/CT/RK 字段（期望值来源=sm4_block_kat_v0.txt）
  task automatic kat_scan(input string path, input string want_id,
                          output logic [KEY_W-1:0] o_key,
                          output logic [KEY_W-1:0] o_pt,
                          output logic [KEY_W-1:0] o_ct,
                          output logic [31:0]      o_rk[0:31]);
    int           fd, ci;
    string        line, nm, vl;
    string        words[$];
    string        cur_id;
    logic [KEY_W-1:0] t_key, t_pt, t_ct;
    logic [31:0]      t_rk[0:31];
    bit           in_rec, got;
    o_key = '0; o_pt = '0; o_ct = '0;
    foreach (o_rk[i]) o_rk[i] = '0;
    t_key = '0; t_pt = '0; t_ct = '0;
    foreach (t_rk[i]) t_rk[i] = '0;
    in_rec = 0; got = 0; cur_id = "";
    fd = $fopen(path, "r");
    if (fd == 0) begin
      sb.fail("kat_scan", {"cannot open golden KAT file ", path});
      return;
    end
    while (fget_line(fd, line)) begin
      if (line.len() == 0) continue;
      if (line == "[VECTOR]") begin
        in_rec = 1; cur_id = "";
        t_key = '0; t_pt = '0; t_ct = '0;
        foreach (t_rk[i]) t_rk[i] = '0;
        continue;
      end
      if (line == "[END]") begin
        if (in_rec && cur_id == want_id && !got) begin
          o_key = t_key; o_pt = t_pt; o_ct = t_ct;
          foreach (t_rk[i]) o_rk[i] = t_rk[i];
          got = 1;
        end
        in_rec = 0;
        continue;
      end
      if (!in_rec) continue;
      if (line.substr(0, 0) == "#") continue;
      ci = str_find_byte(line, ":");
      if (ci <= 0) continue;
      nm = strip(line.substr(0, ci - 1));
      vl = strip(line.substr(ci + 1, line.len() - 1));
      case (nm)
        "ID":  cur_id = vl;
        "KEY": if ($sscanf(vl, "%h", t_key) != 1) sb.fail("kat_scan", {"bad KEY hex: ", vl});
        "PT":  if ($sscanf(vl, "%h", t_pt)  != 1) sb.fail("kat_scan", {"bad PT hex: ", vl});
        "CT":  if ($sscanf(vl, "%h", t_ct)  != 1) sb.fail("kat_scan", {"bad CT hex: ", vl});
        "RK": begin
          split_ws(vl, words);
          if (words.size() != 32)
            sb.fail("kat_scan", $sformatf("%s.RK: expect 32 words, got %0d", cur_id, words.size()));
          else
            foreach (words[i])
              if ($sscanf(words[i], "%h", t_rk[i]) != 1)
                sb.fail("kat_scan", {"bad RK word: ", words[i]});
        end
        default: ;   // TYPE/SOURCE/STREAM/ITER 非本 TB 字段
      endcase
    end
    $fclose(fd);
    if (!got) sb.fail("kat_scan", {"KAT record not found: ", want_id});
  endtask

  // 16B 字节队列 → 128b（golden hex 大端：首字节在最高位）
  function automatic logic [KEY_W-1:0] bytes2blk(byte_q_t q);
    logic [KEY_W-1:0] r;
    int i;
    r = '0;
    for (i = 0; i < 16; i++) r = {r[119:0], q[i]};
    return r;
  endfunction

  // 按 ID 查 GCM golden 记录
  function automatic golden_vec find_vec(golden_parser p, string id);
    foreach (p.vecs[i])
      if (p.vecs[i].id == id) return p.vecs[i];
    return null;
  endfunction

  //--------------------------------------------------------------------
  // 读出视图访问（M3 读出缓存读出口替身：影子缓存 + o_rk_bank_sel 读选通；
  // 原 o_rk_data 切片判据的替身口径，布局/语义不变〔T-L3〕）
  //--------------------------------------------------------------------
  function automatic logic [RK_W-1:0] rk_view(input int sid, input int k);
    return rk_shadow[o_rk_bank_sel[sid]][sid][k];
  endfunction

  // 整表逐项比对（TC-ALG-2 判据：不一致数=0；失败打 ID+RK 序号+期望/实际）
  task automatic check_rk_table(input string tc, input int sid,
                                input logic [31:0] exp_rk[0:31],
                                ref int unsigned mism);
    logic [RK_W-1:0] act;
    for (int k = 0; k < RK_NUM; k++) begin
      act = rk_view(sid, k);
      if (act !== exp_rk[k]) begin
        mism++;
        sb.fail(tc, $sformatf("sid=%0d RK[%0d] exp=%08x act=%08x", sid, k, exp_rk[k], act));
      end
    end
  endtask

  // 匹配计数（包边界原子性判读用）
  function automatic int count_match(input int sid, input logic [31:0] exp_rk[0:31]);
    int n;
    n = 0;
    for (int k = 0; k < RK_NUM; k++)
      if (rk_view(sid, k) === exp_rk[k]) n++;
    return n;
  endfunction

  //--------------------------------------------------------------------
  // 装载批逐字比对（装载通道端口直采字 vs golden RK；批=32 字〔T-L1/T-L2〕）
  //--------------------------------------------------------------------
  task automatic check_load_batch(input string tc, input int mark, input int sid,
                                  input logic [31:0] exp_rk[0:31],
                                  ref int unsigned mism);
    int unsigned n;
    n = ld_q.size() - mark;
    if (n != RK_NUM) begin
      mism++;
      sb.fail(tc, $sformatf("sid=%0d load batch words=%0d (exp 32) [T-L2]", sid, n));
      return;
    end
    for (int i = 0; i < RK_NUM; i++) begin
      ld_rec_t r;
      r = ld_q[mark + i];
      if (r.data !== exp_rk[int'(r.addr)]) begin
        mism++;
        sb.fail(tc, $sformatf("sid=%0d LOAD RK[%0d] exp=%08x act=%08x",
                              sid, r.addr, exp_rk[int'(r.addr)], r.data));
      end
    end
  endtask

  //--------------------------------------------------------------------
  // M2 装载握手驱动（C1：req 保持至 ack；ack=1 拍脉冲；negedge 驱动/采样）
  //--------------------------------------------------------------------
  task automatic t_key_load(input logic [1:0] sid, input logic [KEY_W-1:0] key);
    int guard;
    @(negedge clk_data);
    i_key_sid  = sid;
    i_key_data = key;
    i_key_wr   = 1'b1;
    guard = 0;
    forever begin
      @(negedge clk_data);
      if (o_key_ack === 1'b1) break;
      guard++;
      if (guard > 1024) begin  // 守卫 200→1024〔T-L7 换钥全程实测 579 拍+裕量；排队换钥时 ack 可等在途全程〕
        sb.fail("t_key_load", $sformatf("no o_key_ack for sid=%0d within 1024 cycles", sid));
        break;
      end
    end
    i_key_wr = 1'b0;   // ack 后立即撤 req，防回 IDLE 后重复接受
  endtask

  // 首次装载后等 KEY_VALID（复位后 0→1）
  task automatic t_wait_rk_valid(input int sid);
    int guard;
    guard = 0;
    while (w_rk_valid[sid] !== 1'b1) begin
      @(negedge clk_data);
      guard++;
      if (guard > 1024) begin  // 守卫 200→1024〔T-L7 换钥全程=EXPAND→H_CALC→LOAD→COMMIT 含 512 拍固定等待，实测 579 拍+裕量〕
        sb.fail("t_wait_rk_valid", $sformatf("o_rk_valid[%0d] not set within 1024 cycles", sid));
        return;
      end
    end
  endtask

  // T-L7 反压暂停抽测：ready=0 期间源端暂停——待发字（valid&&载荷）须保持稳定、
  // 握手不得完成（契约 T-L1「valid 可间断/分批」+ T-L7「若拉低则暂停发射并保持」）
  task automatic t_rk_stall_hold(input string tc, input int n_cyc);
    logic    armed;
    ld_rec_t r0;
    int unsigned q0;
    armed = (o_rk_load_valid === 1'b1);
    r0.sid  = o_rk_load_sid;
    r0.bank = o_rk_load_bank;
    r0.addr = o_rk_load_addr;
    r0.data = o_rk_load_data;
    q0 = ld_q.size();
    i_rk_load_ready = 1'b0;
    for (int c = 0; c < n_cyc; c++) begin
      @(negedge clk_data);
      if (armed) begin
        if (o_rk_load_valid !== 1'b1 || o_rk_load_sid !== r0.sid || o_rk_load_bank !== r0.bank
            || o_rk_load_addr !== r0.addr || o_rk_load_data !== r0.data)
          sb.fail(tc, $sformatf("T-L7 stall: offered word not held stable (ready=0), cyc=%0d", c));
      end
      else if (o_rk_load_valid === 1'b1) begin
        armed   = 1'b1;
        r0.sid  = o_rk_load_sid;
        r0.bank = o_rk_load_bank;
        r0.addr = o_rk_load_addr;
        r0.data = o_rk_load_data;
      end
    end
    if (ld_q.size() != q0)
      sb.fail(tc, "T-L7 stall: handshake completed while ready=0");
    i_rk_load_ready = 1'b1;
    stall_cycles = stall_cycles + n_cyc;
  endtask

  //--------------------------------------------------------------------
  // 主流程
  //--------------------------------------------------------------------
  initial begin
    golden_parser  p, pg;
    golden_vec     vd5;
    logic [KEY_W-1:0] kat_key, kat_pt, kat_ct;
    logic [31:0]      kat_rk[0:31];
    logic [KEY_W-1:0] d05_key;
    logic [31:0]      d05_rk[0:31];
    int unsigned mism_alg2, mism_key1;
    int unsigned m_sid, m_batch;
    int unsigned mark;                 // 装载记录队列批起点
    int unsigned c_wait;               // 换钥全程拍数观测（T-L7）
    bit          stall_b, stall_c;     // T-L7 反压抽测窗口一次性触发
    int          n_old, n_new;
    int          sid;

    sb        = new();
    n_tc_pass = 0;
    n_tc_fail = 0;

    if (!$value$plusargs("KAT_FILE=%s", kat_file))
      kat_file = "../tools/golden/vectors/sm4_block_kat_v0.txt";
    if (!$value$plusargs("GCM_FILE=%s", gcm_file))
      gcm_file = "../tools/golden/vectors/gcm_vectors_v0.txt";
    if (!$value$plusargs("LOCK_FILE=%s", lock_file))
      lock_file = "../tools/golden/gmssl.version.lock";

    $display("================================================================");
    $display("TB_UNIT_SM4_KEY_EXP：M2 密钥扩展 KAT（TC-ALG-2）+ 双缓冲包边界（TC-KEY-1 M2）");
    $display("  kat_file  = %s", kat_file);
    $display("  gcm_file  = %s", gcm_file);
    $display("  lock_file = %s", lock_file);
    $display("================================================================");

    //------------------------------------------------------------------
    // 0) golden 文件格式自检 + 版本指纹对账（D4；对账不过禁止判 RTL 缺陷）
    //------------------------------------------------------------------
    p = new(sb);
    p.parse_file(kat_file);
    p.check_fingerprint(lock_file);
    pg = new(sb);
    pg.parse_file(gcm_file);
    if (sb.err_cnt != 0) begin
      $display("[GOLDEN] golden 文件自检失败（err=%0d），期望值不可信，终止比对（§2.3）", sb.err_cnt);
      sb.report_first_fail();
      $display("TB_RESULT: FAIL (err=%0d)", sb.err_cnt);
      $finish;
    end

    // KAT GB32907-A1（KEY/PT/CT/RK 标准值，GB/T 32907-2016 附录 A.1）
    kat_scan(kat_file, "GB32907-A1", kat_key, kat_pt, kat_ct, kat_rk);
    // GCM-D05（第二把钥：换钥语义用；KEY/RK 均为 golden 字段）
    vd5 = find_vec(pg, "GCM-D05");
    if (vd5 == null) begin
      sb.fail("TC-KEY-1", "GCM-D05 not found in gcm golden file");
      d05_key = '0;
      foreach (d05_rk[i]) d05_rk[i] = '0;
    end else begin
      d05_key = bytes2blk(vd5.key);
      foreach (d05_rk[i]) d05_rk[i] = vd5.rk[i];
    end
    $display("[GOLDEN] GB32907-A1 : KEY=%032x CT=%032x RK[0]=%08x RK[31]=%08x",
             kat_key, kat_ct, kat_rk[0], kat_rk[31]);
    $display("[GOLDEN] GCM-D05   : KEY=%032x RK[0]=%08x RK[31]=%08x（换钥新钥期望）",
             d05_key, d05_rk[0], d05_rk[31]);

    //------------------------------------------------------------------
    // 复位释放后开始
    //------------------------------------------------------------------
    wait (rst_data_n === 1'b1);
    @(negedge clk_data);

    //------------------------------------------------------------------
    // TC-ALG-2：KAT 密钥扩展 32 轮子密钥逐个比对（判据：不一致数=0）
    // 4 流各装载一次 GB32907-A1 KEY；双口径比对：装载通道逐字 + 读出视图 vs 标准 RK
    //------------------------------------------------------------------
    mism_alg2 = 0;
    sb.check(w_rk_valid === 4'b0, "TC-ALG-2", "o_rk_valid=0 after reset (KEY_VALID 语义 [T-L6])");
    for (sid = 0; sid < STREAM_NUM; sid++) begin
      m_sid = 0;
      m_batch = 0;
      mark = ld_q.size();
      t_key_load(2'(sid), kat_key);
      t_wait_rk_valid(sid);                          // EXPAND→LOAD 32 字→COMMIT〔T-L7〕
      check_load_batch("TC-ALG-2", mark, sid, kat_rk, m_batch);
      check_rk_table("TC-ALG-2", sid, kat_rk, m_sid);
      $display("[KAT] sid=%0d: 装载字 match %0d/32、RK 视图 match %0d/32（期望各 32/32）",
               sid, 32 - m_batch, 32 - m_sid);
      mism_alg2 += m_sid + m_batch;
    end
    $display("[TESTCASE] TC-ALG-2 : %s (mismatch=%0d / 128 处比对)",
             (mism_alg2 == 0) ? "PASS" : "FAIL", mism_alg2);
    if (mism_alg2 == 0) n_tc_pass++;
    else begin n_tc_fail++; sb.report_first_fail(); end

    //------------------------------------------------------------------
    // TC-KEY-1（M2 语义部分）：双缓冲 bank 包边界生效〔②-6〕，按 T-L1~T-L7 +
    // A 时延语义〔D-2026-12-07-14 裁决〕重锚定
    // 场景：sid1 在途包（i_ctx_idle[1]=0）→ 换 GCM-D05 密钥 →
    //   换钥全程=EXPAND(32 拍)→LOAD(32 字)→COMMIT 等待〔T-L7〕，全程视图[sid1] 保持
    //   旧钥（装载只写非活跃 bank〔T-L1/T-L5〕、在途包按旧钥〔②-6〕）→
    //   写钥后约 579 拍内包边界不切换（观测 A1~A3=旧钥），时延过后首个包边界生效
    //   （观测 B1 原子、B2/B3 新钥）→ 其余流切片不变
    //------------------------------------------------------------------
    mism_key1 = 0;
    sid       = 1;
    $display("[KEY1] 阶段1：sid1 在途包（i_ctx_idle[1]=0），换钥 GCM-D05 ...");
    i_ctx_idle = 4'b1101;                 // bit1=0：sid1 无包边界
    // 反压窗口 A〔T-L7〕：无待发字时 ready=0（valid_r=0 组合；源端暂停保持 FSM）
    stall_cycles = 0;
    t_rk_stall_hold("TC-KEY-1", 3);
    stall_cycles = 0;                    // 窗口 A 在换钥全程之外，不计入 EXPAND+LOAD 核算
    mark = ld_q.size();
    t_key_load(2'(sid), d05_key);
    c_ack   = 0;                       // 生效观察锚点=写钥接受拍〔A 时延语义〕
    ack_run = 1'b1;
    // EXPAND 32 拍 → LOAD：等装载批 32 字全部握手完成〔T-L1/T-L2〕，期间逐拍比对旧钥；
    // 反压窗口 B〔T-L1 分批/T-L7〕：中批 ready=0（待发字持有、暂停发射）
    c_wait  = 0;
    stall_b = 0;
    stall_c = 0;
    while (((ld_q.size() - mark) < RK_NUM) && (c_wait < 120)) begin
      @(negedge clk_data);
      check_rk_table("TC-KEY-1", sid, kat_rk, mism_key1);   // 在途包按旧钥〔T-L5〕
      c_wait++;
      if (!stall_b && ((ld_q.size() - mark) >= 10)) begin
        stall_b = 1;
        t_rk_stall_hold("TC-KEY-1", 3);
      end
      // 反压窗口 C〔T-L7〕：addr=31 末字已发射待接收时 ready=0（w_ld_done 组合 + 末字保持）
      if (!stall_c && o_rk_load_valid === 1'b1 && o_rk_load_addr === 5'd31) begin
        stall_c = 1;
        t_rk_stall_hold("TC-KEY-1", 3);
      end
    end
    sb.check((ld_q.size() - mark) == RK_NUM, "TC-KEY-1",
             "装载批 32 字未在 120 拍内完成（T-L2）");
    // T-L7：换钥 EXPAND+LOAD ≥64 拍（EXPAND 32 + LOAD ≥32）；全程含 COMMIT ≥65 拍
    sb.check((c_wait + stall_cycles) >= 64, "TC-KEY-1",
             $sformatf("EXPAND+LOAD 仅 %0d 拍（契约 ≥64，T-L7）", c_wait + stall_cycles));
    $display("[KEY1] 装载批 %0d 字完成，EXPAND+LOAD=%0d 拍（含反压抽测 %0d 拍；T-L7 契约：EXPAND 32+LOAD≥32）",
             ld_q.size() - mark, c_wait + stall_cycles, stall_cycles);
    // ---- 生效观察（D-2026-12-07-14 裁决=A 时延语义，判据按裁决定稿重锚定）----
    // 裁决口径：写钥后约 579 拍（换钥全程〔T-L7〕）内包边界不切换（按旧钥完成），
    // 时延过后的首个包边界生效。观测点重锚定：
    //   A1~A3（窗口内包边界后 +1/+2/+3）：必须整表旧钥——「内包边界不切换」；
    //   B1（时延过后首边界 +1）：整表全旧或全新（生效 T+1 窗口，允许）；
    //   B2/B3（生效后稳定观测）：必须整表新钥——「之后首个包边界生效」；
    // 全程原子性：任一观测整表必须全旧或全新（32/0 或 0/32），禁止混合。
    // ① COMMIT 等待期（i_ctx_idle[1]=0 不得翻转）：持续比对旧钥 + 其余流抽样
    for (int c = 0; c < 20; c++) begin
      @(negedge clk_data);
      check_rk_table("TC-KEY-1", sid, kat_rk, mism_key1);   // 在途包按旧钥
      if (c == 10) begin                                    // 其余流不受影响（抽样）
        check_rk_table("TC-KEY-1", 0, kat_rk, mism_key1);
        check_rk_table("TC-KEY-1", 2, kat_rk, mism_key1);
        check_rk_table("TC-KEY-1", 3, kat_rk, mism_key1);
      end
    end
    // ② 阶段2a：窗口内包边界（写钥后 %0d 拍 << 579）——不切换，观测 A1~A3=旧钥
    $display("[KEY1] 阶段2a：窗口内包边界释放（写钥后 %0d 拍 << 约 579〔T-L7〕），期望不切换 ...", c_ack);
    @(negedge clk_data);
    i_ctx_idle = 4'b1111;                 // 窗口内包边界（非「时延过后首个包边界」）
    for (int c = 0; c < 3; c++) begin     // 观测点 A1/A2/A3（+1/+2/+3）：必须旧钥
      @(negedge clk_data);
      check_rk_table("TC-KEY-1", sid, kat_rk, mism_key1);
    end
    // 时延窗内逐拍监测：<约 579 拍内不得切换（提前切换=A 时延语义违例）
    while (c_ack < 560) begin
      @(negedge clk_data);
      check_rk_table("TC-KEY-1", sid, kat_rk, mism_key1);
      if ((c_ack % 64) == 0) check_rk_table("TC-KEY-1", 0, kat_rk, mism_key1);  // 其余流抽样
    end
    // ③ 阶段2b：置在途包（写钥后 %0d 拍）——时延到期亦不得中途切换〔②-6〕
    $display("[KEY1] 阶段2b：置在途包（写钥后 %0d 拍），旧钥延续至时延过后 ...", c_ack);
    i_ctx_idle = 4'b1101;
    while (c_ack < 590) begin
      @(negedge clk_data);
      check_rk_table("TC-KEY-1", sid, kat_rk, mism_key1);   // 在途包按旧钥
    end
    // ④ 阶段3：时延过后首个包边界（写钥后 %0d 拍 > 约 579〔T-L7〕）→ 生效切换
    $display("[KEY1] 阶段3：时延过后首个包边界（写钥后 %0d 拍），生效切换 ...", c_ack);
    @(negedge clk_data);
    i_ctx_idle = 4'b1111;
    // 观测点 B1（+1）：原子性——整表必须全旧或全新，禁止混合
    @(negedge clk_data);
    n_old = count_match(sid, kat_rk);
    n_new = count_match(sid, d05_rk);
    if (!((n_old == RK_NUM) || (n_new == RK_NUM))) begin
      mism_key1++;
      sb.fail("TC-KEY-1", $sformatf("bank flip not atomic: old-match=%0d new-match=%0d (expect 32/0 or 0/32)",
                                     n_old, n_new));
    end
    else if (n_old == RK_NUM) begin
      $display("[KEY1] 观测点B1 仍为旧钥（生效 T+1 窗口内，允许）；B2 起须为新钥");
    end
    // 观测点 B2/B3：等待式生效观测（参照 t_wait_bank_flip）+ 新钥稳定 2 拍
    begin
      int guard;
      guard = 0;
      while (count_match(sid, d05_rk) != RK_NUM) begin
        @(negedge clk_data);
        guard++;
        if (guard > 1024) begin
          mism_key1++;
          sb.fail("TC-KEY-1", $sformatf("时延过后首边界 1024 拍内未切换新钥（写钥后 %0d 拍，A 时延语义违例）", c_ack));
          break;
        end
      end
      $display("[KEY1] 生效翻转：写钥后 %0d 拍（A 时延语义：>约 579 拍且在包边界生效）", c_ack);
      for (int c = 0; c < 2; c++) begin     // 观测点 B2/B3：新钥稳定
        @(negedge clk_data);
        check_rk_table("TC-KEY-1", sid, d05_rk, mism_key1);
      end
    end
    // 其余流保持旧钥（换钥只翻转目标流）
    check_rk_table("TC-KEY-1", 0, kat_rk, mism_key1);
    check_rk_table("TC-KEY-1", 2, kat_rk, mism_key1);
    check_rk_table("TC-KEY-1", 3, kat_rk, mism_key1);
    // 装载批逐字=新钥 32/32（端口直采 vs GCM-D05 golden RK）
    check_load_batch("TC-KEY-1", mark, sid, d05_rk, mism_key1);
    sb.check(w_rk_valid === 4'b1111, "TC-KEY-1", "o_rk_valid all set after re-key");
    $display("[TESTCASE] TC-KEY-1 : %s (mismatch=%0d)",
             (mism_key1 == 0) ? "PASS" : "FAIL", mism_key1);
    if (mism_key1 == 0) n_tc_pass++;
    else begin n_tc_fail++; sb.report_first_fail(); end

    //------------------------------------------------------------------
    // TC-KEY-2（第二轮 B 类）：多钥 KAT 扫描——8 把不同 golden 钥（KEY/RK 均为
    //   golden 字段）逐把走 EXPAND→H_CALC→LOAD，覆盖 S 盒输入多样性（L116 case
    //   未达条目）与装载握手臂（L555/L528 分支组）；逐字比对装载批=golden RK。
    //   期望值来源：gcm_vectors_v0.txt KEY/RK 字段（无自造）。
    //------------------------------------------------------------------
    begin
      string        kid[8];
      golden_vec    vk;
      logic [KEY_W-1:0] kkey;
      logic [31:0]      krk[0:31];
      int unsigned  mism_key2, mark2, w2;
      mism_key2 = 0;
      kid[0] = "GCM-D01"; kid[1] = "GCM-D03"; kid[2] = "GCM-D05"; kid[3] = "GCM-D07";
      kid[4] = "GCM-D09"; kid[5] = "GCM-D11"; kid[6] = "GCM-R001"; kid[7] = "GCM-R003";
      foreach (kid[i]) begin
        vk = find_vec(pg, kid[i]);
        if (vk == null) begin
          sb.fail("TC-KEY-2", $sformatf("%s not found in gcm golden file", kid[i]));
          continue;
        end
        kkey = bytes2blk(vk.key);
        foreach (krk[j]) krk[j] = vk.rk[j];
        mark2 = ld_q.size();
        t_key_load(2'd0, kkey);
        // 等装载批 32 字全部握手（EXPAND 32 拍 → H_CALC 34 拍 → LOAD）
        w2 = 0;
        while (((ld_q.size() - mark2) < RK_NUM) && (w2 < 300)) begin
          @(negedge clk_data);
          w2++;
        end
        sb.check((ld_q.size() - mark2) == RK_NUM, "TC-KEY-2",
                 $sformatf("%s: 装载批 32 字未在 300 拍内完成", kid[i]));
        check_load_batch("TC-KEY-2", mark2, 2'd0, krk, mism_key2);
        $display("[KEY2] %s: KEY=%032x 装载批比对完成（RK[0]=%08x RK[31]=%08x）",
                 kid[i], kkey, krk[0], krk[31]);
      end
      $display("[TESTCASE] TC-KEY-2 : %s (mismatch=%0d / %0d 钥)",
               (mism_key2 == 0) ? "PASS" : "FAIL", mism_key2, 8);
      if (mism_key2 == 0) n_tc_pass++;
      else begin n_tc_fail++; sb.report_first_fail(); end
    end

    //------------------------------------------------------------------
    // 汇总（§7.2 + §6 PASS 标记）
    //------------------------------------------------------------------
    $display("================================================================");
    $display("用例汇总：total=%0d PASS=%0d FAIL=%0d", n_tc_pass + n_tc_fail, n_tc_pass, n_tc_fail);
    $display("[KAT] TC-ALG-2  : RK 不一致数=%0d（判据=0）", mism_alg2);
    $display("[KEY1] TC-KEY-1 : 不一致数=%0d（判据=0）", mism_key1);
    if (sb.err_cnt == 0) begin
      $display("ALL TESTS PASSED");
      $display("TB_RESULT: PASS");
    end else begin
      sb.report_first_fail();
      $display("TB_RESULT: FAIL (err=%0d)", sb.err_cnt);
      $display("  hint: 比对失败先过 golden 版本指纹对账再判 RTL 缺陷（§2.3/§2.4）");
    end
    $display("================================================================");
    $finish;
  end

endmodule
