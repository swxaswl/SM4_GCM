// =============================================================================
// 文件：sim/selfproof/tb_m5_stream_throttle_selfproof.sv（自证工具，非项目验证环境）
// 模块：tb_m5_stream_throttle_selfproof —— M5 流级节流行为自证（D-2026-12-07-15）
// 依据：doc/m6_gcm_ctl_concurrency_conflict_2026-12-07.md §4（stride-3 共享 y_acc 对齐
//       证明形态：同流间隔恰 3 拍 ⇒ 前窗 Y' 恰时落入折叠点；3 流轮转可满 4 块/拍；
//       4 流直排对齐破坏〔§4〕）；rtl/ghash_core/ghash_core.sv 流级节流（w_win_gap）。
// 性质：**自证工具**（无记分板/无参考模型/期望值零手工）：只观测真实发射门/流级间隔/
//       y_acc 折叠时序，不承载 TC 判定；项目验证环境归小孙（本文件不在 sim/filelist）。
// 激励形态：拍接口为包级原子契约（TUSER 仅 SOP 采样），窗口级多流交错无法经拍接口
//       驱动〔§4-2〕；故在拍间隙层次化存款 w_asm_cnt/w_pkt_sid_r（发射门/间隔计数/流水/
//       y_acc 全部为 DUT 真实逻辑运行），分别以 MODE=1/2/3 三种流序观测发射节奏：
//   MODE=1 单流基线（sid=0）     ：期望 1 窗/3 拍（同流 II=3 强制，4 块/3 拍）；
//   MODE=2 stride-3 轮转(0,1,2) ：期望 1 窗/拍（每拍 4 块、0 空隙）+ 折叠对齐全对；
//   MODE=3 4 流直排(0,1,2,3)    ：期望发射仍 1 窗/拍但折叠对齐**破坏**（§4 预言：
//       e'=e+4 取到他流 Y'）——反向印证「调度必须 stride-3、同流间隔恰 3 拍」契约。
// 判据（[SUMMARY] 行）：MODE=2 空隙=0、val_mismatch=0、stride3_violation=0 ⇒ PASS；
//       MODE=3 val_mismatch>0 ⇒ EXPECTED-FAIL（§4 论证复现，非 RTL 缺陷）。
// 编制：小豪（RTL 设计）| 日期：2026-12-07
// =============================================================================
`timescale 1ns/1ps

module tb_m5_stream_throttle_selfproof;
    import sm4_gcm_pkg::*;

    logic clk_data = 1'b0;
    logic rst_data_n;
    always #2.5 clk_data = ~clk_data;   // 200MHz

    // ---- DUT 端口（本自证不走拍接口/Tag/J0，输入全置 0）----
    logic                  i_h_we;
    logic [BLK_W-1:0]      i_h_wdata;
    logic [SID_W-1:0]      i_h_sid;
    logic                  i_blk_adv;
    logic [4*BLK_W-1:0]    i_blk_data;
    logic [3:0]            i_blk_valid;
    logic                  i_tlast;
    logic [TUSER_W-1:0]    i_tuser;
    logic [BLK_W-1:0]      i_y_init;
    logic                  o_blk_ready;
    logic [STREAM_NUM-1:0] o_blk_ready_strm;
    logic [BLK_W-1:0]      i_j0_enc;
    logic                  i_j0_valid;
    logic [SID_W-1:0]      i_j0_sid;
    logic [BLK_W-1:0]      o_y_acc;
    logic [BLK_W-1:0]      o_tag_calc;
    logic                  o_tag_valid;
    logic [1:0]            o_phase;
    logic [BLK_W-1:0]      i_tag_exp;
    logic                  i_tag_exp_valid;
    logic                  o_tag_match;
    logic                  o_tag_match_valid;

    ghash_core u_dut (
        .clk_data(clk_data), .rst_data_n(rst_data_n),
        .i_h_we(i_h_we), .i_h_wdata(i_h_wdata), .i_h_sid(i_h_sid),
        .i_blk_adv(i_blk_adv), .i_blk_data(i_blk_data), .i_blk_valid(i_blk_valid),
        .i_tlast(i_tlast), .i_tuser(i_tuser), .i_y_init(i_y_init),
        .o_blk_ready(o_blk_ready), .o_blk_ready_strm(o_blk_ready_strm),
        .i_j0_enc(i_j0_enc), .i_j0_valid(i_j0_valid), .i_j0_sid(i_j0_sid),
        .o_y_acc(o_y_acc), .o_tag_calc(o_tag_calc), .o_tag_valid(o_tag_valid),
        .o_phase(o_phase),
        .i_tag_exp(i_tag_exp), .i_tag_exp_valid(i_tag_exp_valid),
        .o_tag_match(o_tag_match), .o_tag_match_valid(o_tag_match_valid)
    );

    // ---- 环形历史（发射决策/采样值）----
    localparam int HIST = 64;
    int     hist_issue [0:HIST-1];   // 决策号（-1=未发射）
    int     hist_sid   [0:HIST-1];
    int     hist_k     [0:HIST-1];
    logic [BLK_W-1:0] hist_s3  [0:HIST-1]; // 该拍 w_s3_sum 采样
    logic [BLK_W-1:0] hist_y   [0:HIST-1]; // 该拍 w_y_acc 采样（折叠读值）

    localparam logic [BLK_W-1:0] Y_SEED =
        128'h0123_4567_89AB_CDEF_FEDC_BA98_7654_3210; // Y 链种子（=y_acc 初值，边界期望值）

    int mode_i, n_cyc, issues, empty_slots, val_mism, s3_viol, t, g;
    int sid_next;
    logic [SID_W-1:0] sid_now;
    logic [BLK_W-1:0] y_exp;
    bit val_ok, strd3_ok;

    initial begin
        if (!$value$plusargs("MODE=%d", mode_i)) mode_i = 2;
        if (!$value$plusargs("CYC=%d", n_cyc))   n_cyc  = 40;
        issues = 0; empty_slots = 0; val_mism = 0; s3_viol = 0;
        for (int i = 0; i < HIST; i++) begin
            hist_issue[i] = -1; hist_sid[i] = -1; hist_k[i] = 0;
            hist_s3[i] = '0; hist_y[i] = '0;
        end

        // 复位 + H 幂表存款（每流不同非零常数 ⇒ Y' 链可观测；H 预计算 FF 未启动无竞争）
        i_h_we = 0; i_h_wdata = '0; i_h_sid = '0;
        i_blk_adv = 0; i_blk_data = '0; i_blk_valid = 0; i_tlast = 0; i_tuser = '0;
        i_y_init = '0; i_j0_enc = '0; i_j0_valid = 0; i_j0_sid = '0;
        i_tag_exp = '0; i_tag_exp_valid = 0;
        rst_data_n = 1'b0;
        repeat (5) @(negedge clk_data);
        rst_data_n = 1'b1;
        repeat (2) @(negedge clk_data);
        // H 幂表：经**真实 i_h_we/i_h_* 端口**写入（M5 内部串行预计算 H²~H⁴ 真实逻辑，
        // 128 拍/次 ×3；w_h_pow 为 memory，VCS 禁 force memory word——端口写入为正道）
        for (int s = 0; s < STREAM_NUM; s++) begin
            @(negedge clk_data);
            i_h_we    = 1'b1;
            i_h_wdata = {32'h5EED_0000 + 32'(s), 32'h1111_0000,
                         32'h2222_0000 + 32'(s), 32'h3333_0000};
            i_h_sid   = SID_W'(s);
            @(negedge clk_data);
            i_h_we = 1'b0;
            repeat (400) @(negedge clk_data);   // H²/H³/H⁴ 预计算（3×128 拍 + 裕量）
        end
        // Y 链种子（scalar force/release 瞬时存款——使 Y'=Y·H4 链非零可观测；
        // VCS 允许 scalar force，仅 memory word 受限）；其后 y_acc 链为 DUT 真实递推
        force u_dut.w_y_acc = Y_SEED;
        #0.5;
        release u_dut.w_y_acc;
        // 组装缓冲恒满（scalar force，w_asm_blk 保持复位 0：窗口 X=0 ⇒ Y'=Y·H4 流相关链）
        force u_dut.w_asm_cnt = 4'd8;
        $display("[THR] MODE=%0d（1=单流基线 2=stride-3 轮转 3=4 流直排）CYC=%0d", mode_i, n_cyc);

        // ---- 主循环：首拍随 force 即采（不空等一拍，防暖机空拍漏计）；其后每拍间隙 ----
        for (t = 0; t < n_cyc; t++) begin
            if (t > 0) @(negedge clk_data);
            // ① 流号轮转（force 更新：w_pkt_sid_r 的 FF 仅 SOP 写、本自证无拍激励）
            case (mode_i)
                1:       sid_next = 0;
                3:       sid_next = t % 4;
                default: sid_next = t % 3;
            endcase
            force u_dut.w_pkt_sid_r = SID_W'(sid_next);
            #0.2;
            // ② 采样：本拍（决策 t）的发射/间隔/读值
            hist_issue[t % HIST] = u_dut.w_win_issue ? t : -1;
            hist_sid  [t % HIST] = sid_next;
            hist_k    [t % HIST] = u_dut.w_win_issue ? int'(u_dut.w_win_k) : 0;
            hist_s3   [t % HIST] = u_dut.w_s3_sum;
            hist_y    [t % HIST] = u_dut.w_y_acc;
            if (u_dut.w_win_issue) issues++;
            else                   empty_slots++;
            $display("[THR][t=%0d] issue=%0d sid=%0d k=%0d gap=[%0d %0d %0d %0d] strm_ready=%0b y_rd=%032x s3=%032x",
                     t, u_dut.w_win_issue, sid_next,
                     u_dut.w_win_issue ? int'(u_dut.w_win_k) : 0,
                     u_dut.w_win_gap[0], u_dut.w_win_gap[1],
                     u_dut.w_win_gap[2], u_dut.w_win_gap[3],
                     o_blk_ready_strm, u_dut.w_y_acc, u_dut.w_s3_sum);
            // ③ 对齐检查：决策 t-1 的窗口在本拍折叠读 w_y_acc（Y' 于决策 g+3 后一拍落位
            //    w_y_acc，恰为同流后窗折叠点〔§4〕）；期望 = **本流**最近前窗 g ≤ t-4 的
            //    s3 采样（g+3 拍）——共享 y_acc 下取到他流 Y' 即对齐破坏（MODE=3 预言）
            if (t >= 1) begin
                g = -1;
                for (int u = t - 4; u >= 0; u--)
                    if ((hist_issue[u % HIST] == u) && (hist_sid[u % HIST] == hist_sid[(t - 1) % HIST])) begin
                        g = u; break;
                    end
                y_exp  = (g >= 0) ? hist_s3[(g + 3) % HIST] : Y_SEED; // 无前窗：期望=种子（边界）
                val_ok = (hist_y[t % HIST] == y_exp);
                strd3_ok = (g >= 0) && ((t - 1 - g) == 3);
                if (hist_issue[(t - 1) % HIST] == (t - 1)) begin
                    if (!val_ok)               val_mism++;
                    if (!strd3_ok && (g >= 0)) s3_viol++;
                    $display("[ALIGN][t=%0d] win(t=%0d sid=%0d) fold y_rd=%032x y_exp_own=%032x src_g=%0d val=%s stride3=%s",
                             t, t - 1, hist_sid[(t - 1) % HIST], hist_y[t % HIST], y_exp, g,
                             val_ok ? "MATCH(本流Y')" : "MISMATCH(他流Y'?)",
                             (g < 0) ? "N/A(首窗)" : (strd3_ok ? "OK(恰3拍)" : "VIOL(非恰3/他流)"));
                end
            end
        end

        // ---- 汇总（判据见文件头）----
        $display("[SUMMARY] MODE=%0d cycles=%0d issues=%0d empty_slots=%0d rate=%0d.%02d blocks/cyc val_mismatch=%0d stride3_violation=%0d",
                 mode_i, n_cyc, issues, empty_slots,
                 (issues * 4) / n_cyc, (((issues * 4) % n_cyc) * 100) / n_cyc,
                 val_mism, s3_viol);
        if (mode_i == 2)
            $display("[JUDGE] %s（3 流 stride-3：空隙=%0d、每拍 4 块、折叠对齐 mismatch=%0d）",
                     (empty_slots == 0 && val_mism == 0 && s3_viol == 0) ? "PASS" : "FAIL",
                     empty_slots, val_mism);
        else if (mode_i == 3)
            $display("[JUDGE] %s（4 流直排对齐破坏复现〔§4 预言，非 RTL 缺陷〕：val_mismatch=%0d）",
                     (val_mism > 0) ? "EXPECTED-FAIL-CONFIRMED" : "UNEXPECTED-PASS", val_mism);
        else
            $display("[JUDGE] %s（单流基线：1 窗/3 拍、折叠对齐 mismatch=%0d）",
                     (val_mism == 0 && s3_viol == 0) ? "PASS" : "FAIL", val_mism);
        $finish;
    end

endmodule
