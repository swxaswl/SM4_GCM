// =============================================================================
// 文件：rtl/gcm_ctr/gcm_ctr.sv（一文件一模块）
// 模块：gcm_ctr —— M4：GCM J0 / CTR 计数器生成（单方向实例，N=4 流上下文）
// 依据：doc/microarch_v0.3.md §2 M4；doc/icd_draft_v0.1.md（ICD v0.4）；
//       ②-6 答（核内 IV 计数器自动递增、初值寄存器配置、每包递增）；
//       答 4.3（CTR 从 J0+1 起递增）；答 1.8（载荷块数 >2^32-2 超限报错 E1）。
// 功能：
//   1) 每流独立 96b IV 计数器（N=4〔②-22〕，初值经 M9 握手写入，每包自动递增）；
//   2) J0 = {IV_ctr, 32'h1}〔标准 SP 800-38D 96b IV 规则〕；
//   3) CTR 块 = J0+1 = {IV_ctr, 32'h2} 起，每拍 4 块并行预递增 {c,c+1,c+2,c+3}〔答 4.3〕；
//   4) 超限检测：载荷块数 > 2^32-2 块 → o_err_len_overflow（E1，1 拍脉冲）〔答 1.8〕；
//      （64KB 最大包长〔D-2026-12-04-8〕生效后该检查恒满足，保留为标准合规兜底；
//       >64KB 拒包检查在 M6/M7 入口，不属本模块）
//   5) 供 M3 keystream 块号输出（o_ctr_blocks = 各 CTR 计数块，M3 加密后得 keystream）。
// 时钟/复位：clk_data 200MHz 单时钟域；rst_data_n 异步低有效、同步释放（释放点在 M1/M9）。
// 跨域：i_iv_* 为 M9 cfg_cdc 握手落地后的 clk_data 域信号〔③-7 C2〕，本模块内无跨域。
// 接口契约：
//   - i_pkt_start 仅在 ST_CTR_IDLE 采样；i_blk_adv 仅在 ST_CTR_RUN 且 o_ctr_valid!=0 时有效；
//   - o_ctr_blocks 为寄存器输出，ST_CTR_J0 拍完成装载，ST_CTR_RUN 起可用（1 拍 J0 登记延迟）；
//   - 布局：o_ctr_blocks[0*128 +: 128]={IV,c}（首个块号），[1*128 +: 128]={IV,c+1}，
//     [2*128 +: 128]={IV,c+2}，[3*128 +: 128]={IV,c+3}；
//   - i_blk_last 与 i_blk_adv 同拍有效，标识载荷末拍（M6 由 TLAST/块数换算）；
//   - i_iv_wr 与同拍同流 i_pkt_start 冲突时：外部重载优先，该包不消耗递增。
// =============================================================================
module gcm_ctr #(
    parameter int STREAM_NUM = 4,   // 流数 N=4〔②-22〕
    parameter int SID_W      = 2,   // SID 位宽〔U-4 已签〕
    parameter int IV_W       = 96,  // IV 位宽〔答 1.6〕
    parameter int CNT_W      = 32,  // GCM 块计数字段〔标准〕
    parameter int BLK_W      = 128, // 块宽〔标准〕
    parameter int BLK_CNT_W  = 36   // 载荷块数位宽（M6 由 PKT_LEN 36b 字节粒度换算〔D-7〕）
) (
    input  logic                        clk_data,          // 数据域时钟 200MHz
    input  logic                        rst_data_n,        // 异步低有效、同步释放

    // ---- IV 初值写入/重载（M9 握手落地，clk_data 域〔③-7 C2〕）----
    input  logic [SID_W-1:0]            i_iv_sid,
    input  logic [IV_W-1:0]             i_iv_init,
    input  logic                        i_iv_wr,           // 单拍写脉冲（含 IV_RELOAD 语义）

    // ---- 包开始（M6 包级 FSM）----
    input  logic                        i_pkt_start,
    input  logic [SID_W-1:0]            i_sid,
    input  logic [BLK_CNT_W-1:0]        i_payload_blocks,  // 载荷块数（含尾块）

    // ---- 载荷块消费推进（M6 调度，供 M3 keystream 流水）----
    input  logic                        i_blk_adv,         // 消费 1 拍 = 4 块
    input  logic                        i_blk_last,        // 与 i_blk_adv 同拍：载荷末拍

    // ---- J0（供 M5 Tag 掩码项 E_K(J0)，R-6 方案① 空闲槽注入调度〔D-2026-12-07-1〕）----
    output logic [BLK_W-1:0]            o_j0,
    output logic                        o_j0_valid,        // 包内有效（ST_CTR_J0/ST_CTR_RUN 高）

    // ---- CTR 块号（供 M3 keystream 生成〔答 4.3：J0+1 起〕）----
    output logic [4*BLK_W-1:0]          o_ctr_blocks,
    output logic [3:0]                  o_ctr_valid,       // 4 块有效掩码（尾拍截断）
    output logic [SID_W-1:0]            o_sid,             // 当前包 SID（随块流转）

    // ---- 错误（E1，M10 计数 / M6 丢包）----
    output logic                        o_err_len_overflow // 1 拍脉冲〔答 1.8〕
);

    // =========================================================================
    // 常量（localparam 大写〔规则 §3〕）
    // =========================================================================
    // 状态常量 ST_ 前缀〔规则 §3〕
    localparam logic [1:0] ST_CTR_IDLE = 2'd0; // 空闲，等待 i_pkt_start
    localparam logic [1:0] ST_CTR_J0   = 2'd1; // J0 登记/发射（1 拍）
    localparam logic [1:0] ST_CTR_RUN  = 2'd2; // 载荷 CTR 块发射（4 块/拍）
    localparam logic [1:0] ST_CTR_OVF  = 2'd3; // 超限报错（E1 脉冲 1 拍）

    // 载荷块数上限 = 2^32-2〔答 1.8〕（首块计数 2、末块计数 2^32-1，32b 计数不回绕）
    localparam logic [BLK_CNT_W-1:0] MAX_PAYLOAD_BLOCKS = 36'h0_FFFF_FFFE;
    // J0/CTR 计数字段常量〔标准〕
    localparam logic [CNT_W-1:0] CNT_J0    = 32'h0000_0001; // J0 计数字段
    localparam logic [CNT_W-1:0] CNT_SLOT0 = 32'h0000_0002; // 首个 CTR 块 = J0+1〔答 4.3〕
    localparam logic [CNT_W-1:0] CNT_SLOT1 = 32'h0000_0003;
    localparam logic [CNT_W-1:0] CNT_SLOT2 = 32'h0000_0004;
    localparam logic [CNT_W-1:0] CNT_SLOT3 = 32'h0000_0005;
    localparam logic [CNT_W-1:0] CNT_STEP  = 32'h0000_0004; // 每拍推进 4 块
    localparam logic [IV_W-1:0]  IV_INC_ONE = {{(IV_W-1){1'b0}}, 1'b1};

    // =========================================================================
    // 内部寄存器（w_ 前缀〔规则 §3〕）
    // =========================================================================
    logic [1:0]              w_state;
    logic [IV_W-1:0]         w_iv_ctr [STREAM_NUM]; // 每流独立 IV 计数器〔②-6〕
    logic [IV_W-1:0]         w_pkt_iv;              // 当前包 IV（SOP 锁定，包内不变）
    logic [CNT_W-1:0]        w_ctr_base;            // 当前拍首块计数字段
    logic [BLK_CNT_W-1:0]    w_blk_rem;             // 本包未发射载荷块数（尾拍掩码用）
    logic [SID_W-1:0]        w_sid;
    logic [BLK_W-1:0]        w_j0;
    logic [4*BLK_W-1:0]      w_ctr_blocks;

    integer idx;

    // =========================================================================
    // 时序逻辑：状态机 + 数据通路寄存（异步低有效复位〔答 3.4〕）
    // =========================================================================
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_state      <= ST_CTR_IDLE;
            w_pkt_iv     <= '0;
            w_ctr_base   <= '0;
            w_blk_rem    <= '0;
            w_sid        <= '0;
            w_j0         <= '0;
            w_ctr_blocks <= '0;
            o_j0         <= '0;
            o_sid        <= '0;
            for (idx = 0; idx < STREAM_NUM; idx = idx + 1) begin
                w_iv_ctr[idx] <= '0;
            end
        end
        else begin
            // IV 初值写入/重载（外部重载为权威值，优先于同拍同流的包启动递增）
            if (i_iv_wr) begin
                w_iv_ctr[i_iv_sid] <= i_iv_init;
            end

            case (w_state)
                // ---------------------------------------------------------
                ST_CTR_IDLE: begin
                    if (i_pkt_start) begin
                        if (i_payload_blocks > MAX_PAYLOAD_BLOCKS) begin
                            // 载荷块数 > 2^32-2：E1 报错拒包〔答 1.8〕，不消耗 IV 编号
                            w_state <= ST_CTR_OVF;
                        end
                        else begin
                            w_state     <= ST_CTR_J0;
                            w_sid       <= i_sid;
                            o_sid       <= i_sid;
                            w_pkt_iv    <= w_iv_ctr[i_sid];
                            // J0 = {IV_ctr, 32'h1}〔标准〕
                            w_j0        <= {w_iv_ctr[i_sid], CNT_J0};
                            o_j0        <= {w_iv_ctr[i_sid], CNT_J0};
                            // 首拍 4 个 CTR 块 = J0+1 起 {2,3,4,5}〔答 4.3〕
                            w_ctr_base  <= CNT_SLOT0;
                            w_blk_rem   <= i_payload_blocks;
                            w_ctr_blocks <= {w_iv_ctr[i_sid], CNT_SLOT3,
                                             w_iv_ctr[i_sid], CNT_SLOT2,
                                             w_iv_ctr[i_sid], CNT_SLOT1,
                                             w_iv_ctr[i_sid], CNT_SLOT0};
                            // 每流 IV 计数器每包自动递增〔②-6〕（同拍同流写入时不递增）
                            if (!(i_iv_wr && (i_iv_sid == i_sid))) begin
                                w_iv_ctr[i_sid] <= w_iv_ctr[i_sid] + IV_INC_ONE;
                            end
                        end
                    end
                end

                // ---------------------------------------------------------
                ST_CTR_J0: begin
                    // J0 登记拍（o_j0 已在包启动拍寄存）；载荷 CTR 块已装载
                    w_state <= ST_CTR_RUN;
                end

                // ---------------------------------------------------------
                ST_CTR_RUN: begin
                    if (i_blk_adv) begin
                        if (i_blk_last) begin
                            w_state   <= ST_CTR_IDLE;
                            w_blk_rem <= '0;
                        end
                        else begin
                            // 推进 4 块/拍：下一拍块号 = {IV, base+4..base+7}
                            w_ctr_base <= w_ctr_base + CNT_STEP;
                            w_blk_rem  <= (w_blk_rem > BLK_CNT_W'(4)) ?
                                          (w_blk_rem - BLK_CNT_W'(4)) :
                                          {BLK_CNT_W{1'b0}};
                            w_ctr_blocks <= {w_pkt_iv, (w_ctr_base + 32'd7),
                                             w_pkt_iv, (w_ctr_base + 32'd6),
                                             w_pkt_iv, (w_ctr_base + 32'd5),
                                             w_pkt_iv, (w_ctr_base + 32'd4)};
                        end
                    end
                end

                // ---------------------------------------------------------
                ST_CTR_OVF: begin
                    // E1 脉冲 1 拍后回空闲（丢包由 M6 总控）
                    w_state <= ST_CTR_IDLE;
                end

                // ---------------------------------------------------------
                default: begin
                    // 非法态自恢复〔规则 §4.3〕
                    w_state <= ST_CTR_IDLE;
                end
            endcase
        end
    end

    // =========================================================================
    // 组合输出（always_comb 全赋值，无锁存〔规则 §4.7〕）
    // =========================================================================
    always_comb begin
        o_j0_valid         = (w_state == ST_CTR_J0) || (w_state == ST_CTR_RUN);
        o_err_len_overflow = (w_state == ST_CTR_OVF);
        // 块号有效掩码：仅 ST_CTR_RUN 发射；尾拍按剩余块数截断
        o_ctr_valid = {((w_state == ST_CTR_RUN) && (w_blk_rem >= BLK_CNT_W'(4))),
                       ((w_state == ST_CTR_RUN) && (w_blk_rem >= BLK_CNT_W'(3))),
                       ((w_state == ST_CTR_RUN) && (w_blk_rem >= BLK_CNT_W'(2))),
                       ((w_state == ST_CTR_RUN) && (w_blk_rem >= BLK_CNT_W'(1)))};
    end

endmodule : gcm_ctr
