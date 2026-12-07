// =============================================================================
// 文件：rtl/gcm_regs/gcm_regs.sv（一文件一模块）
// 模块：gcm_regs —— M8：寄存器块（S_AXI-Lite 从机，clk_cfg 域）
// 依据：doc/icd_draft_v0.1.md §7（v0.5，寄存器映射已签字冻结 D-2026-12-07-1 A；
//       AXI-Lite 32b 数据/12b 地址随签生效）；§5（E1~E6 错误语义、
//       单错误端口合并计数〔D-2026-12-07-13〕）；
//       doc/decision_log.md ②-5（计数 32b 回绕）/②-6（密钥包边界生效）/
//       ②-8（旁路寄存器包边界生效）/②-22（N=4）/①-1（Tag 失败计数）；
//       doc/microarch_v0.3.md §2 M8；doc/naming_dictionary.md v1.5。
// 功能：
//   1) S_AXI-Lite 从机（32b 数据/12b 地址）：标准 5 通道握手、写响应；
//      状态机 ST_LITE_IDLE → ST_LITE_WR / ST_LITE_RD → ST_LITE_RESP → IDLE；
//      valid 不依赖 ready〔规则 §4.5〕；单 outstanding；
//   2) 寄存器阵列按 ICD §7 冻结映射逐位实现（地址常量集中 sm4_gcm_pkg.sv）；
//      保留地址：写忽略、读 0，bresp/rresp 恒 OKAY〔ICD §7.3 微架构 M8〕；
//   3) 统计计数器 32b 回绕〔②-5〕（自然回绕，无饱和）：ENC/DEC 包计数、
//      TAG_FAIL〔①-1〕、ERR_OVF/MIS/AAD0/SID 分类、PERF 字节；
//      ERR_FLAG W1C 粘滞（同拍置位优先于 W1C 清零，新错误不丢）；
//      VERSION = 32'h0001_0000（编码自定【AI 提案】：[31:16] 主版本 1、[15:0] 次版本 0）；
//   4) 控制寄存器：MODE 旁路〔②-8〕与 CORE_EN 仅出寄存器值（包边界生效时机
//      由 M6/M1 控制，本模块不裁决）；SOFT_RST 写 1 触发 o_soft_rst_req 单拍
//      脉冲（自清零〔②-12〕，同步释放在 M9）；
//   5) IV 初值/密钥装载侧带（cfg 域 valid/数据）：o_key_valid/o_key_data、
//      o_iv_init_valid/o_iv_init，交 M9 跨域〔③-7 C2〕；换钥包边界生效〔②-6〕。
// 时钟/复位：clk_cfg 100MHz 单时钟域；rst_cfg_n 异步低有效、同步释放
//       （释放点在 M1/M9〔②-12/③-7〕）。本模块内无跨域，CDC 全部在 M9。
// 接口契约：
//   - 写地址/写数据可任意先后到达（半部先到进 ST_LITE_WR 等待补齐）；
//   - 同拍 AW+W 齐备直接提交；单 outstanding，RESP 完成前不收新事务；
//   - 读数据在 ST_LITE_RD 拍登记、ST_LITE_RESP 拍输出（rvalid 不依赖 rready）；
//   - WSTRB 按字节生效于 RW 寄存器；W1C/控制位仅 STRB[0] 生效；
//   - E6（i_err_pulse[5]）仅置 ERR_FLAG[5]：§7 冻结映射无对应计数器寄存器，
//     不新增寄存器（冻结件零偏离），差异见自审清单遗留项。
// =============================================================================

module gcm_regs
  import sm4_gcm_pkg::*;
(
    input  logic                        clk_cfg,           // 配置域时钟 100MHz
    input  logic                        rst_cfg_n,         // 异步低有效、同步释放

    // ---- S_AXI_LITE（ICD IF-8：DATA=32b、ADDR=12b〔D-2026-12-07-1 随签〕）----
    input  logic [CFG_ADDR_W-1:0]       s_axi_awaddr,
    input  logic                        s_axi_awvalid,
    output logic                        s_axi_awready,
    input  logic [CFG_DATA_W-1:0]       s_axi_wdata,
    input  logic [CFG_DATA_W/8-1:0]     s_axi_wstrb,
    input  logic                        s_axi_wvalid,
    output logic                        s_axi_wready,
    output logic [1:0]                  s_axi_bresp,
    output logic                        s_axi_bvalid,
    input  logic                        s_axi_bready,
    input  logic [CFG_ADDR_W-1:0]       s_axi_araddr,
    input  logic                        s_axi_arvalid,
    output logic                        s_axi_arready,
    output logic [CFG_DATA_W-1:0]       s_axi_rdata,
    output logic [1:0]                  s_axi_rresp,
    output logic                        s_axi_rvalid,
    input  logic                        s_axi_rready,

    // ---- 控制寄存器值（cfg 域；生效时机由 M6/M1 控制〔②-8/②-6〕）----
    output logic                        o_ctrl_mode,       // CTRL[0]：0=GCM，1=旁路
    output logic                        o_ctrl_core_en,    // CTRL[2]
    output logic                        o_soft_rst_req,    // CTRL[1] 写 1：单拍脉冲（自清零）
    output logic [5:0]                  o_err_mask,        // ERR_MASK[5:0]
    output logic                        o_snap_trig,       // DBG_SNAP_TRIG[0]

    // ---- 密钥/IV 初值装载侧带（cfg 域 valid/数据，交 M9 跨域〔③-7 C2〕）----
    output logic [STREAM_NUM-1:0]       o_key_valid,       // CTX_CTRL[n].KEY_VALID
    output logic [STREAM_NUM*KEY_W-1:0] o_key_data,        // 流 n 密钥 128b
    output logic [STREAM_NUM-1:0]       o_iv_init_valid,   // CTX_CTRL[n].IV_RELOAD
    output logic [STREAM_NUM*IV_W-1:0]  o_iv_init,         // 流 n IV 初值 96b

    // ---- 状态/事件输入（M9 同步后 cfg 域；本模块不做跨域）----
    input  logic                        i_busy,            // STATUS[0]
    input  logic                        i_enc_active,      // STATUS[1]
    input  logic                        i_dec_active,      // STATUS[2]
    input  logic [STREAM_NUM-1:0]       i_ctx_busy,        // CTX_STATUS[n][0]
    input  logic [STREAM_NUM*4-1:0]     i_cur_iv_low,      // CTX_STATUS[n][7:4]
    input  logic [SID_W-1:0]            i_dbg_last_sid,    // DBG_LAST_SID
    input  logic [31:0]                 i_dbg_last_len,    // DBG_LAST_LEN（包长低 32b）
    input  logic [7:0]                  i_dbg_fsm_state,   // DBG_FSM_STATE（gcm_ctl 状态编码）
    input  logic                        i_enc_pkt_inc,     // 加密方向完成包 +1 脉冲
    input  logic                        i_dec_pkt_inc,     // 解密方向完成包 +1 脉冲
    input  logic [5:0]                  i_err_pulse,       // E1~E6 合并单脉冲〔D-2026-12-07-13〕
    input  logic [7:0]                  i_perf_byte_add    // PERF 字节增量（0=无事件）
);

    // ---- 常量（localparam 大写〔规则 §3〕）----
    localparam logic [1:0] ST_LITE_IDLE = 2'd0; // 空闲：收 AW/W/AR（写优先）
    localparam logic [1:0] ST_LITE_WR   = 2'd1; // 写半部等待/提交
    localparam logic [1:0] ST_LITE_RD   = 2'd2; // 读数据登记（1 拍）
    localparam logic [1:0] ST_LITE_RESP = 2'd3; // 写/读响应等待 ready

    // VERSION 编码自定【AI 提案】：[31:16] 主版本=1，[15:0] 次版本=0
    localparam logic [31:0] VERSION_VAL = 32'h0001_0000;

    localparam logic [1:0] RESP_OKAY = 2'b00; // 保留地址也回 OKAY（写忽略/读 0）

    // ---- AXI-Lite 写通道寄存器 ----
    logic [1:0]                  w_state_q;
    logic                        w_aw_got_q;   // AW 半部已捕获
    logic                        w_w_got_q;    // W 半部已捕获
    logic [CFG_ADDR_W-1:0]       w_awaddr_q;
    logic [CFG_DATA_W-1:0]       w_wdata_q;
    logic [CFG_DATA_W/8-1:0]     w_wstrb_q;
    logic [CFG_ADDR_W-1:0]       w_araddr_q;

    // ---- 写事务组合量 ----
    logic                        w_aw_have;
    logic                        w_w_have;
    logic                        w_wr_commit;
    logic [CFG_ADDR_W-1:0]       w_wr_addr;
    logic [CFG_DATA_W-1:0]       w_wr_data;
    logic [CFG_DATA_W/8-1:0]     w_wr_strb;

    // ---- 寄存器阵列 ----
    logic                        w_ctrl_mode_q;
    logic                        w_ctrl_core_en_q;
    logic                        w_soft_rst_q;    // 单拍脉冲（自清零〔②-12〕）
    logic [5:0]                  w_err_mask_q;
    logic [5:0]                  w_err_flag_q;    // W1C 粘滞〔②-4〕
    logic [5:0]                  w_err_w1c;
    logic                        w_snap_trig_q;

    logic [31:0]                 w_enc_pkt_cnt_q;
    logic [31:0]                 w_dec_pkt_cnt_q;
    logic [31:0]                 w_tag_fail_cnt_q;
    logic [31:0]                 w_err_ovf_cnt_q;
    logic [31:0]                 w_err_mis_cnt_q;
    logic [31:0]                 w_err_aad0_cnt_q;
    logic [31:0]                 w_err_sid_cnt_q;
    logic [31:0]                 w_perf_byte_cnt_q;

    logic [31:0]                 w_key_w_q [STREAM_NUM][4]; // KEYn_W0..W3
    logic [31:0]                 w_iv_w_q  [STREAM_NUM][3]; // IV_INITn_W0..W2
    logic [STREAM_NUM-1:0]       w_key_valid_q;             // CTX_CTRL[n][0]
    logic [STREAM_NUM-1:0]       w_iv_reload_q;             // CTX_CTRL[n][1]

    logic [31:0]                 w_rdata_mux;

    // ---- 字节合并（WSTRB 按字节写 RW 寄存器）----
    function automatic logic [31:0] f_strb_merge(
        input logic [31:0] old_v,
        input logic [31:0] new_v,
        input logic [3:0]  strb
    );
        logic [31:0] res_v;
        for (int b = 0; b < 4; b++) begin
            res_v[b*8 +: 8] = strb[b] ? new_v[b*8 +: 8] : old_v[b*8 +: 8];
        end
        return res_v;
    endfunction

    // ---- AXI-Lite 通道 ready/commit（valid 不依赖 ready〔规则 §4.5〕）----
    assign s_axi_awready = (w_state_q == ST_LITE_IDLE) ||
                           ((w_state_q == ST_LITE_WR) && !w_aw_got_q);
    assign s_axi_wready  = (w_state_q == ST_LITE_IDLE) ||
                           ((w_state_q == ST_LITE_WR) && !w_w_got_q);
    // 写优先：IDLE 拍有 AW/W 活动时不收 AR（单 outstanding）
    assign s_axi_arready = (w_state_q == ST_LITE_IDLE) &&
                           !s_axi_awvalid && !s_axi_wvalid;

    assign w_aw_have = w_aw_got_q || (s_axi_awvalid && s_axi_awready);
    assign w_w_have  = w_w_got_q  || (s_axi_wvalid  && s_axi_wready);
    assign w_wr_commit = ((w_state_q == ST_LITE_IDLE) || (w_state_q == ST_LITE_WR)) &&
                         w_aw_have && w_w_have;

    assign w_wr_addr = w_aw_got_q ? w_awaddr_q : s_axi_awaddr;
    assign w_wr_data = w_w_got_q  ? w_wdata_q  : s_axi_wdata;
    assign w_wr_strb = w_w_got_q  ? w_wstrb_q  : s_axi_wstrb;

    assign s_axi_bresp = RESP_OKAY;
    assign s_axi_rresp = RESP_OKAY;

    // ---- 读数据多路（组合；默认 0 = 保留地址读 0〔ICD §7.3〕）----
    always_comb begin
        w_rdata_mux = 32'h0;
        if (w_araddr_q[11:8] == 4'h1) begin
            // 流上下文区 0x100+n*0x40〔②-22〕：n = addr[7:6]，字 = addr[5:2]
            case (w_araddr_q[5:2])
                4'h0, 4'h1, 4'h2, 4'h3:
                    w_rdata_mux = w_key_w_q[w_araddr_q[7:6]][w_araddr_q[3:2]];
                4'h4, 4'h5, 4'h6:
                    w_rdata_mux = w_iv_w_q[w_araddr_q[7:6]][w_araddr_q[3:2]];
                4'h7: // CTX_CTRL：[0] KEY_VALID，[1] IV_RELOAD
                    w_rdata_mux = {30'h0,
                                   w_iv_reload_q[w_araddr_q[7:6]],
                                   w_key_valid_q[w_araddr_q[7:6]]};
                4'h8: // CTX_STATUS：[0] CTX_BUSY，[7:4] CUR_IV_LOW
                    w_rdata_mux = {24'h0,
                                   i_cur_iv_low[w_araddr_q[7:6]*4 +: 4],
                                   3'h0,
                                   i_ctx_busy[w_araddr_q[7:6]]};
                default: w_rdata_mux = 32'h0; // +0x24..+0x3C 保留：读 0
            endcase
        end
        else begin
            case (w_araddr_q)
                ADDR_VERSION:       w_rdata_mux = VERSION_VAL;
                ADDR_CTRL:          w_rdata_mux = {29'h0, w_ctrl_core_en_q,
                                                   1'b0, w_ctrl_mode_q}; // [1] 读 0（自清零）
                ADDR_STATUS:        w_rdata_mux = {29'h0, i_dec_active,
                                                   i_enc_active, i_busy};
                ADDR_ERR_FLAG:      w_rdata_mux = {26'h0, w_err_flag_q};
                ADDR_ERR_MASK:      w_rdata_mux = {26'h0, w_err_mask_q};
                ADDR_ENC_PKT_CNT:   w_rdata_mux = w_enc_pkt_cnt_q;
                ADDR_DEC_PKT_CNT:   w_rdata_mux = w_dec_pkt_cnt_q;
                ADDR_TAG_FAIL_CNT:  w_rdata_mux = w_tag_fail_cnt_q;
                ADDR_ERR_OVF_CNT:   w_rdata_mux = w_err_ovf_cnt_q;
                ADDR_ERR_MIS_CNT:   w_rdata_mux = w_err_mis_cnt_q;
                ADDR_ERR_AAD0_CNT:  w_rdata_mux = w_err_aad0_cnt_q;
                ADDR_ERR_SID_CNT:   w_rdata_mux = w_err_sid_cnt_q;
                ADDR_PERF_BYTE_CNT: w_rdata_mux = w_perf_byte_cnt_q;
                ADDR_DBG_LAST_SID:  w_rdata_mux = {30'h0, i_dbg_last_sid};
                ADDR_DBG_LAST_LEN:  w_rdata_mux = i_dbg_last_len;
                ADDR_DBG_FSM_STATE: w_rdata_mux = {24'h0, i_dbg_fsm_state};
                ADDR_DBG_SNAP_TRIG: w_rdata_mux = {31'h0, w_snap_trig_q};
                default:            w_rdata_mux = 32'h0; // 保留地址读 0
            endcase
        end
    end

    // ---- W1C 掩码（ERR_FLAG 写 1 清零，仅 STRB[0] 生效）----
    assign w_err_w1c = (w_wr_commit && (w_wr_addr == ADDR_ERR_FLAG) && w_wr_strb[0])
                       ? w_wr_data[5:0] : 6'h0;

    // ---- AXI-Lite 状态机 + 读数据登记 ----
    always_ff @(posedge clk_cfg or negedge rst_cfg_n) begin
        if (!rst_cfg_n) begin
            w_state_q    <= ST_LITE_IDLE;
            w_aw_got_q   <= 1'b0;
            w_w_got_q    <= 1'b0;
            w_awaddr_q   <= '0;
            w_wdata_q    <= '0;
            w_wstrb_q    <= '0;
            w_araddr_q   <= '0;
            s_axi_bvalid <= 1'b0;
            s_axi_rvalid <= 1'b0;
            s_axi_rdata  <= '0;
        end
        else begin
            case (w_state_q)
                ST_LITE_IDLE: begin
                    if (w_wr_commit) begin          // AW+W 同拍齐备：直接提交
                        w_aw_got_q   <= 1'b0;
                        w_w_got_q    <= 1'b0;
                        s_axi_bvalid <= 1'b1;
                        w_state_q    <= ST_LITE_RESP;
                    end
                    else if (s_axi_awvalid) begin    // 仅 AW 先到
                        w_awaddr_q <= s_axi_awaddr;
                        w_aw_got_q <= 1'b1;
                        w_state_q  <= ST_LITE_WR;
                    end
                    else if (s_axi_wvalid) begin     // 仅 W 先到
                        w_wdata_q <= s_axi_wdata;
                        w_wstrb_q <= s_axi_wstrb;
                        w_w_got_q <= 1'b1;
                        w_state_q <= ST_LITE_WR;
                    end
                    else if (s_axi_arvalid) begin    // 读请求（写优先，无写活动）
                        w_araddr_q <= s_axi_araddr;
                        w_state_q  <= ST_LITE_RD;
                    end
                end

                ST_LITE_WR: begin                    // 补齐缺失半部并提交
                    if (!w_aw_got_q && s_axi_awvalid) begin
                        w_awaddr_q <= s_axi_awaddr;
                        w_aw_got_q <= 1'b1;
                    end
                    if (!w_w_got_q && s_axi_wvalid) begin
                        w_wdata_q <= s_axi_wdata;
                        w_wstrb_q <= s_axi_wstrb;
                        w_w_got_q <= 1'b1;
                    end
                    if (w_wr_commit) begin
                        w_aw_got_q   <= 1'b0;
                        w_w_got_q    <= 1'b0;
                        s_axi_bvalid <= 1'b1;
                        w_state_q    <= ST_LITE_RESP;
                    end
                end

                ST_LITE_RD: begin                    // 读数据登记（1 拍）
                    s_axi_rdata  <= w_rdata_mux;
                    s_axi_rvalid <= 1'b1;
                    w_state_q    <= ST_LITE_RESP;
                end

                ST_LITE_RESP: begin                  // 等待 bready/rready
                    if (s_axi_bvalid && s_axi_bready) begin
                        s_axi_bvalid <= 1'b0;
                        w_state_q    <= ST_LITE_IDLE;
                    end
                    if (s_axi_rvalid && s_axi_rready) begin
                        s_axi_rvalid <= 1'b0;
                        w_state_q    <= ST_LITE_IDLE;
                    end
                end

                default: w_state_q <= ST_LITE_IDLE;
            endcase
        end
    end

    // ---- 寄存器阵列（写提交 + 事件置位/计数）----
    always_ff @(posedge clk_cfg or negedge rst_cfg_n) begin
        if (!rst_cfg_n) begin
            w_ctrl_mode_q    <= 1'b0;
            w_ctrl_core_en_q <= 1'b0;
            w_soft_rst_q     <= 1'b0;
            w_err_mask_q     <= 6'h0;
            w_err_flag_q     <= 6'h0;
            w_snap_trig_q    <= 1'b0;
            w_enc_pkt_cnt_q    <= 32'h0;
            w_dec_pkt_cnt_q    <= 32'h0;
            w_tag_fail_cnt_q   <= 32'h0;
            w_err_ovf_cnt_q    <= 32'h0;
            w_err_mis_cnt_q    <= 32'h0;
            w_err_aad0_cnt_q   <= 32'h0;
            w_err_sid_cnt_q    <= 32'h0;
            w_perf_byte_cnt_q  <= 32'h0;
            w_key_valid_q    <= '0;
            w_iv_reload_q    <= '0;
            for (int s = 0; s < STREAM_NUM; s++) begin
                for (int w = 0; w < 4; w++) w_key_w_q[s][w] <= 32'h0;
                for (int w = 0; w < 3; w++) w_iv_w_q[s][w]  <= 32'h0;
            end
        end
        else begin
            w_soft_rst_q <= 1'b0;                    // SOFT_RST 自清零：默认单拍

            // ERR_FLAG W1C 粘滞：同拍置位优先于 W1C 清零（新错误不丢）〔②-4〕
            w_err_flag_q <= (w_err_flag_q & ~w_err_w1c) | i_err_pulse;

            // ---- 计数器：32b 自然回绕〔②-5〕，无饱和/无清零口 ----
            if (i_enc_pkt_inc)                    w_enc_pkt_cnt_q <= w_enc_pkt_cnt_q + 32'd1;
            if (i_dec_pkt_inc)                    w_dec_pkt_cnt_q <= w_dec_pkt_cnt_q + 32'd1;
            if (i_err_pulse[0])                   w_err_ovf_cnt_q <= w_err_ovf_cnt_q + 32'd1;   // E1
            if (i_err_pulse[1])                   w_err_mis_cnt_q <= w_err_mis_cnt_q + 32'd1;   // E2
            if (i_err_pulse[2])                   w_err_aad0_cnt_q <= w_err_aad0_cnt_q + 32'd1; // E3
            if (i_err_pulse[3])                   w_tag_fail_cnt_q <= w_tag_fail_cnt_q + 32'd1; // E4〔①-1〕
            if (i_err_pulse[4])                   w_err_sid_cnt_q <= w_err_sid_cnt_q + 32'd1;   // E5
            // E6（i_err_pulse[5]）：§7 无 ERR_UP_CNT 寄存器，不计数（见文件头契约）
            if (i_perf_byte_add != 8'h0)
                w_perf_byte_cnt_q <= w_perf_byte_cnt_q + {24'h0, i_perf_byte_add};

            // ---- AXI 写提交 ----
            if (w_wr_commit) begin
                if (w_wr_addr[11:8] == 4'h1) begin   // 流上下文区 0x100+n*0x40
                    case (w_wr_addr[5:2])
                        4'h0, 4'h1, 4'h2, 4'h3:      // KEYn_W0..W3（+0x00..+0x0C）
                            w_key_w_q[w_wr_addr[7:6]][w_wr_addr[3:2]] <=
                                f_strb_merge(w_key_w_q[w_wr_addr[7:6]][w_wr_addr[3:2]],
                                             w_wr_data, w_wr_strb);
                        4'h4, 4'h5, 4'h6:            // IV_INITn_W0..W2（+0x10..+0x18）
                            w_iv_w_q[w_wr_addr[7:6]][w_wr_addr[3:2]] <=
                                f_strb_merge(w_iv_w_q[w_wr_addr[7:6]][w_wr_addr[3:2]],
                                             w_wr_data, w_wr_strb);
                        4'h7: begin                  // CTX_CTRL（+0x1C）
                            if (w_wr_strb[0]) begin
                                w_key_valid_q[w_wr_addr[7:6]] <= w_wr_data[0];
                                w_iv_reload_q[w_wr_addr[7:6]] <= w_wr_data[1];
                            end
                        end
                        default: ;                   // 保留：写忽略
                    endcase
                end
                else begin                           // 全局区 0x000-0x0FF
                    case (w_wr_addr)
                        ADDR_CTRL: begin             // [0] MODE [1] SOFT_RST [2] CORE_EN
                            if (w_wr_strb[0]) begin
                                w_ctrl_mode_q    <= w_wr_data[0];
                                w_ctrl_core_en_q <= w_wr_data[2];
                                if (w_wr_data[1])  w_soft_rst_q <= 1'b1;
                            end
                        end
                        ADDR_ERR_FLAG: ;             // W1C 经 w_err_w1c（上方统一处理）
                        ADDR_ERR_MASK: begin
                            if (w_wr_strb[0]) w_err_mask_q <= w_wr_data[5:0];
                        end
                        ADDR_DBG_SNAP_TRIG: begin
                            if (w_wr_strb[0]) w_snap_trig_q <= w_wr_data[0];
                        end
                        default: ;                   // RO/保留：写忽略
                    endcase
                end
            end
        end
    end

    // ---- 输出侧带（cfg 域电平，交 M9 跨域〔③-7 C2〕）----
    assign o_ctrl_mode    = w_ctrl_mode_q;
    assign o_ctrl_core_en = w_ctrl_core_en_q;
    assign o_soft_rst_req = w_soft_rst_q;
    assign o_err_mask     = w_err_mask_q;
    assign o_snap_trig    = w_snap_trig_q;

    generate
        for (genvar s = 0; s < STREAM_NUM; s++) begin : g_ctx_out
            assign o_key_valid[s]                        = w_key_valid_q[s];
            assign o_iv_init_valid[s]                    = w_iv_reload_q[s];
            assign o_key_data[s*KEY_W +: KEY_W]          = {w_key_w_q[s][3], w_key_w_q[s][2],
                                                            w_key_w_q[s][1], w_key_w_q[s][0]};
            assign o_iv_init[s*IV_W +: IV_W]             = {w_iv_w_q[s][2], w_iv_w_q[s][1],
                                                            w_iv_w_q[s][0]};
        end
    endgenerate

endmodule : gcm_regs
