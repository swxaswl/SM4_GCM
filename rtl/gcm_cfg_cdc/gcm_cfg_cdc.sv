// =============================================================================
// 文件：rtl/gcm_cfg_cdc/gcm_cfg_cdc.sv（一文件一模块）
// 模块：gcm_cfg_cdc —— M9：配置跨域同步（clk_cfg 100MHz ↔ clk_data 200MHz）
// 依据：③-7 裁决（D-2026-12-07-1）五类同步结构；
//       doc/microarch_v0.3.md §2 M9 / §5 CDC 落点表 C1~C8；
//       doc/m8_gcm_regs_rtl_selfcheck.md §1（M8→M9 侧带/回读接口提案，逐信号对齐）；
//       doc/icd_draft_v0.1.md v0.5 §5（E1~E6）/§7（计数器 32b 回绕〔②-5〕）；
//       constr/sm4_gcm_top.xdc C1~C8 约束口径（D-2026-12-07-3 已签）；
//       doc/naming_dictionary.md v1.6。
// 功能（③-7 五类同步结构逐类落地，结构与 XDC C1~C8 一一对应）：
//   ① 多比特握手（req/ack + 数据保持寄存器，FSM：ST_HS_IDLE→REQ→SYNC→ACK→IDLE）：
//      C1 密钥 128b×4 流、C2 IV 初值 96b×4 流、ERR_MASK 6b（C1~C8 表外控制多比特，
//      归本类结构【出入报经理】）；
//   ② 控制单比特双 FF：C3 MODE/CORE_EN（data 侧两级同步，包边界采样生效〔②-8〕）；
//   ③ 状态回读双 FF+影子：C5 STATUS/DBG_*、C7 事件回执、C8 换钥/包边界回执
//      （data 侧影子寄存器同拍捕获 → 影子→cfg 双 FF）；
//   ④ 计数器握手快照：C6（cfg 触发 → data 侧单拍原子捕获〔读时冻结〕→ 数据保持
//      握手回 cfg，读值精确一致〔③-7，TC-OBS-1 偏差=0〕）；C7 事件脉冲不直接跨域
//      （防单拍丢失）：data 侧累积事件增量 → 握手帧（数据保持）→ cfg 侧按增量还原脉冲；
//   ⑤ 软复位：C4 异步断言+同步释放（两域各自复位同步器、释放沿双 FF〔②-12〕）。
// 时钟/复位：clk_cfg 100MHz / clk_data 200MHz，两域异步、无固定相位关系〔事实表〕；
//       rst_cfg_n/rst_data_n 异步低有效。软复位全核〔②-12〕：两域握手状态同复位归位，
//       在途握手不悬空（req/ack 同时清零，见各通道复位分支）。
// 接口契约：
//   - cfg 侧信号名/位宽逐一对齐 gcm_regs §1 提案接口（电平语义同 M8）；
//     触发类侧带（i_key_valid/i_iv_init_valid/i_snap_trig）为电平：每次断言（上升沿）
//     触发一次事务，重新触发需先撤销再置位（M9↔M8 契约【提案，报经理】）；
//   - data 侧密钥装载对齐 M2 装载口：o_key_wr 电平保持至 i_key_ack〔T-L1~T-L7〕，
//     o_key_sid/o_key_data 装载期稳定〔数据保持〕；换钥包边界生效〔②-6 / D-14 A 时延
//     语义〕由 M2/M6 bank 机制保证，M9 只做配置传递；
//   - data 侧 IV 装载对齐 M4 gcm_ctr 装载口：o_iv_wr 单拍写脉冲（含 IV_RELOAD 语义）；
//   - C7 事件还原脉冲精确性前提：事件增量不使 data 侧待传增量计数器饱和（自审风险项）。
// =============================================================================

module gcm_cfg_cdc
  import sm4_gcm_pkg::*;
#(
    parameter int CNT_NUM = 8   // C6 计数器快照组数（ENC/DEC/TAG_FAIL/OVF/MIS/AAD0/SID/PERF）
)(
    // ---- 时钟 / 复位 ----
    input  logic                        clk_cfg,           // 配置域时钟 100MHz
    input  logic                        rst_cfg_n,         // 异步低有效、同步释放
    input  logic                        clk_data,          // 数据域时钟 200MHz
    input  logic                        rst_data_n,        // 异步低有效、同步释放

    // ---- cfg 侧入（M8 侧带，对齐 gcm_regs §1 提案接口）----
    input  logic                        i_ctrl_mode,       // CTRL[0]（C3）
    input  logic                        i_ctrl_core_en,    // CTRL[2]（C3）
    input  logic                        i_soft_rst_req,    // CTRL[1] 单拍脉冲（C4）
    input  logic [5:0]                  i_err_mask,        // ERR_MASK[5:0]（C1 类）
    input  logic                        i_snap_trig,       // DBG_SNAP_TRIG[0]（C6）
    input  logic [STREAM_NUM-1:0]       i_key_valid,       // CTX_CTRL[n].KEY_VALID（C1）
    input  logic [STREAM_NUM*KEY_W-1:0] i_key_data,        // 流 n 密钥 128b（C1）
    input  logic [STREAM_NUM-1:0]       i_iv_init_valid,   // CTX_CTRL[n].IV_RELOAD（C2）
    input  logic [STREAM_NUM*IV_W-1:0]  i_iv_init,         // 流 n IV 初值 96b（C2）

    // ---- cfg 侧出（→M8，对齐 gcm_regs §1 提案接口）----
    output logic                        o_busy,            // STATUS[0]（C5）
    output logic                        o_enc_active,      // STATUS[1]（C5）
    output logic                        o_dec_active,      // STATUS[2]（C5）
    output logic [STREAM_NUM-1:0]       o_ctx_busy,        // CTX_STATUS[n][0]（C5/C8）
    output logic [STREAM_NUM*4-1:0]     o_cur_iv_low,      // CTX_STATUS[n][7:4]（C5/C8）
    output logic [SID_W-1:0]            o_dbg_last_sid,    // DBG_LAST_SID（C5）
    output logic [31:0]                 o_dbg_last_len,    // DBG_LAST_LEN（C5）
    output logic [7:0]                  o_dbg_fsm_state,   // DBG_FSM_STATE（C5）
    output logic                        o_enc_pkt_inc,     // ENC_PKT_CNT +1 脉冲（C7 还原）
    output logic                        o_dec_pkt_inc,     // DEC_PKT_CNT +1 脉冲（C7 还原）
    output logic [5:0]                  o_err_pulse,       // E1~E6 合并脉冲〔D-2026-12-07-13〕（C7 还原）
    output logic [7:0]                  o_perf_byte_add,   // PERF 字节增量（0=无事件）（C7 还原）
    output logic [CNT_NUM*CNT32_W-1:0]  o_snap_cnt,        // C6 快照回读数据（M8 §1 无对应口【出入报经理】）
    output logic                        o_snap_valid,      // C6 快照回读数据有效（1 拍）

    // ---- data 侧出（M2/M4/M6/M10 落点）----
    output logic [SID_W-1:0]            o_key_sid,         // C1 → M2 装载口目标流
    output logic [KEY_W-1:0]            o_key_data,        // C1 → M2 装载口密钥（数据保持）
    output logic                        o_key_wr,          // C1 → M2 req（电平保持至 i_key_ack〔T-L1〕）
    input  logic                        i_key_ack,         // C1 ← M2 o_key_ack（1 拍脉冲）
    output logic [SID_W-1:0]            o_iv_sid,          // C2 → M4 装载口目标流
    output logic [IV_W-1:0]             o_iv_init,         // C2 → M4 IV 初值（数据保持）
    output logic                        o_iv_wr,           // C2 → M4 单拍写脉冲
    output logic [5:0]                  o_err_mask,        // C1 类 → M10 错误屏蔽
    output logic                        o_ctrl_mode,       // C3 → M6（包边界采样生效〔②-8〕）
    output logic                        o_ctrl_core_en,    // C3 → M6
    output logic                        o_soft_rst,        // C4 → M6（data 域同步后高有效）
    output logic                        o_rst_cfg_soft_n,  // C4 软复位同步释放（cfg 域）→ M1 组合
    output logic                        o_rst_data_soft_n, // C4 软复位同步释放（data 域）→ M1 组合
    output logic                        o_cnt_freeze,      // C6 快照捕获指示（1 拍）→ M10

    // ---- data 侧入（M6/M10 状态、事件、计数器）----
    input  logic                        i_busy,            // C5
    input  logic                        i_enc_active,      // C5
    input  logic                        i_dec_active,      // C5
    input  logic [STREAM_NUM-1:0]       i_ctx_busy,        // C5/C8（换钥/装载忙回执）
    input  logic [STREAM_NUM*4-1:0]     i_cur_iv_low,      // C5/C8（IV 重载回执低 4b）
    input  logic [SID_W-1:0]            i_dbg_last_sid,    // C5
    input  logic [31:0]                 i_dbg_last_len,    // C5
    input  logic [7:0]                  i_dbg_fsm_state,   // C5
    input  logic                        i_enc_pkt_inc,     // C7 加密完成包 +1 脉冲
    input  logic                        i_dec_pkt_inc,     // C7 解密完成包 +1 脉冲
    input  logic [5:0]                  i_err_pulse,       // C7 E1~E6 合并脉冲
    input  logic [7:0]                  i_perf_byte_add,   // C7 PERF 字节增量（0=无事件）
    input  logic [CNT_NUM*CNT32_W-1:0]  i_cnt_data         // C6 计数器组（M10）
);

    // -------------------------------------------------------------------------
    // 0. 公共编码/常量（微架构 §2 M9：每握手通道一套 ST_HS 链）
    // -------------------------------------------------------------------------
    localparam logic [1:0] ST_HS_IDLE = 2'b00;   // 空闲
    localparam logic [1:0] ST_HS_REQ  = 2'b01;   // 数据保持 + req 翻转
    localparam logic [1:0] ST_HS_SYNC = 2'b10;   // 等待对端 ack 双 FF 采样回程
    localparam logic [1:0] ST_HS_ACK  = 2'b11;   // req 复归、等 ack 清除

    localparam int SOFT_HOLD_W = 4;
    localparam logic [SOFT_HOLD_W-1:0] SOFT_HOLD_CYC = 4'd8;  // 软复位展宽（cfg 域 8 拍=80ns）

    // C7 事件增量帧位宽：enc 16b / dec 16b / perf 24b / err 6×4b
    localparam int EVT_ENC_W  = 16;
    localparam int EVT_DEC_W  = 16;
    localparam int EVT_PERF_W = 24;
    localparam int EVT_ERR_W  = 24;
    localparam int EVT_W      = EVT_ENC_W + EVT_DEC_W + EVT_PERF_W + EVT_ERR_W;

    // C5 影子总线布局（低位在前）：busy/enc_active/dec_active/ctx_busy/cur_iv_low/
    //                            dbg_last_sid/dbg_last_len/dbg_fsm_state
    localparam int SHD_BUSY_POS = 0;
    localparam int SHD_ENC_POS  = 1;
    localparam int SHD_DEC_POS  = 2;
    localparam int SHD_CTXB_POS = 3;
    localparam int SHD_IVLW_POS = SHD_CTXB_POS + STREAM_NUM;
    localparam int SHD_SIDS_POS = SHD_IVLW_POS + STREAM_NUM*4;
    localparam int SHD_LEN_POS  = SHD_SIDS_POS + SID_W;
    localparam int SHD_FSM_POS  = SHD_LEN_POS + 32;
    localparam int STAT_W       = SHD_FSM_POS + 8;

    // -------------------------------------------------------------------------
    // 1. C4 软复位：异步断言 + 同步释放（XDC C4：复位同步器输出 false_path -to
    //    各寄存器；恢复/移除检查按 UG903 常规〔③-7 C4〕）
    //    - cfg 侧 i_soft_rst_req 单拍脉冲〔M8 自清零〕→ 展宽为 w_soft_act；
    //    - w_soft_act 对两域均为异步断言源（对 clk_data 无固定相位）→ 各域复位
    //      同步器异步断言；释放沿经双 FF 同步（同步释放〔②-12〕）；
    //    - 释放顺序：两域各自释放；数据域清流水后 STATUS.BUSY=0 由 M6 保证（C4 落点）。
    // -------------------------------------------------------------------------
    logic [SOFT_HOLD_W-1:0] w_soft_hold_q;
    logic                   w_soft_act;
    logic [1:0]             w_rst_cfg_sync_q;
    logic [1:0]             w_rst_data_sync_q;
    wire                    w_arst_cfg_n  = rst_cfg_n  & ~w_soft_act;
    wire                    w_arst_data_n = rst_data_n & ~w_soft_act;

    always_ff @(posedge clk_cfg or negedge rst_cfg_n) begin
        if (!rst_cfg_n)               w_soft_hold_q <= '0;
        else if (i_soft_rst_req)      w_soft_hold_q <= SOFT_HOLD_CYC;
        else if (w_soft_hold_q != '0) w_soft_hold_q <= w_soft_hold_q - {{SOFT_HOLD_W-1{1'b0}}, 1'b1};
    end

    assign w_soft_act = (w_soft_hold_q != '0);

    always_ff @(posedge clk_cfg or negedge w_arst_cfg_n) begin
        if (!w_arst_cfg_n) w_rst_cfg_sync_q <= 2'b00;
        else               w_rst_cfg_sync_q <= {w_rst_cfg_sync_q[0], 1'b1};
    end

    always_ff @(posedge clk_data or negedge w_arst_data_n) begin
        if (!w_arst_data_n) w_rst_data_sync_q <= 2'b00;
        else                w_rst_data_sync_q <= {w_rst_data_sync_q[0], 1'b1};
    end

    assign o_rst_cfg_soft_n  = w_rst_cfg_sync_q[1];
    assign o_rst_data_soft_n = w_rst_data_sync_q[1];
    assign o_soft_rst        = ~w_rst_data_sync_q[1];   // data 域同步后高有效（→M6 i_soft_rst）

    // -------------------------------------------------------------------------
    // 2. C3 控制单比特双 FF（XDC C3：双 FF 首级 false_path〔③-7 C3〕）
    //    MODE/CORE_EN 电平，data 侧两级同步后输出，包边界采样生效〔②-8〕由 M6 裁决。
    // -------------------------------------------------------------------------
    (* ASYNC_REG = "TRUE" *) logic [1:0] w_mode_sync_q;
    (* ASYNC_REG = "TRUE" *) logic [1:0] w_core_en_sync_q;

    always_ff @(posedge clk_data or negedge w_arst_data_n) begin
        if (!w_arst_data_n) begin
            w_mode_sync_q    <= 2'b00;
            w_core_en_sync_q <= 2'b00;
        end else begin
            w_mode_sync_q    <= {w_mode_sync_q[0],    i_ctrl_mode};
            w_core_en_sync_q <= {w_core_en_sync_q[0], i_ctrl_core_en};
        end
    end

    assign o_ctrl_mode    = w_mode_sync_q[1];
    assign o_ctrl_core_en = w_core_en_sync_q[1];

    // =========================================================================
    // 3. ① 多比特握手通道（③-7：req/ack + 数据保持寄存器；慢→快/快→慢均安全）
    //    发起侧 FSM：ST_HS_IDLE→ST_HS_REQ→ST_HS_SYNC→ST_HS_ACK→ST_HS_IDLE
    //    （微架构 §2 M9；default 分支、非法态回 IDLE〔规则 §4.3〕）。
    //    数据保持寄存器在 req 断言~ack 完成期间稳定（XDC C1/C2 数据总线
    //    set_max_delay -datapath_only 口径的结构前提〔③-7 C1〕）。
    // =========================================================================

    // ---- 3.1 C1 密钥装载通道（cfg→data，落点 M2 装载口，T-L1~T-L7 对齐）----
    // XDC C1：req/ack false_path（双 FF 首级）；128b 数据总线 set_max_delay
    //         （半周期量级）-datapath_only（数据保持期稳定）。
    logic [1:0]              w_key_state_q;
    logic                    w_key_req_q;
    logic [STREAM_NUM-1:0]   w_key_done_q;       // 每流一次性触发（断言期只发一次）
    logic [SID_W-1:0]        w_key_sid_hold_q;   // 数据保持寄存器
    logic [KEY_W-1:0]        w_key_data_hold_q;
    logic                    w_key_sel_valid;
    logic [SID_W-1:0]        w_key_sel;
    logic                    w_key_ack_q;
    (* ASYNC_REG = "TRUE" *) logic [1:0] w_key_ack_meta_q;
    logic                    w_key_ack_sync;

    // ack 回程双 FF（data→cfg）
    always_ff @(posedge clk_cfg or negedge w_arst_cfg_n) begin
        if (!w_arst_cfg_n) w_key_ack_meta_q <= 2'b00;
        else               w_key_ack_meta_q <= {w_key_ack_meta_q[0], w_key_ack_q};
    end
    assign w_key_ack_sync = w_key_ack_meta_q[1];

    // 低编号优先仲裁（多流同拍置位时串行化送 M2 单装载口）
    always_comb begin
        w_key_sel_valid = 1'b0;
        w_key_sel       = '0;
        for (int s = STREAM_NUM - 1; s >= 0; s--) begin
            if (i_key_valid[s] && !w_key_done_q[s]) begin
                w_key_sel_valid = 1'b1;
                w_key_sel       = SID_W'(s);
            end
        end
    end

    // cfg 侧发起 FSM
    always_ff @(posedge clk_cfg or negedge w_arst_cfg_n) begin
        if (!w_arst_cfg_n) begin
            w_key_state_q     <= ST_HS_IDLE;
            w_key_req_q       <= 1'b0;
            w_key_sid_hold_q  <= '0;
            w_key_data_hold_q <= '0;
            for (int s = 0; s < STREAM_NUM; s++) w_key_done_q[s] <= 1'b0;
        end else begin
            // 触发语义=断言（上升沿）一次事务，撤销后重新武装
            for (int s = 0; s < STREAM_NUM; s++) begin
                if (!i_key_valid[s])             w_key_done_q[s] <= 1'b0;
                else if (w_key_state_q == ST_HS_IDLE && w_key_sel_valid &&
                         (w_key_sel == SID_W'(s))) w_key_done_q[s] <= 1'b1;
            end
            case (w_key_state_q)
                ST_HS_IDLE: begin
                    if (w_key_sel_valid) begin
                        w_key_sid_hold_q  <= w_key_sel;
                        w_key_data_hold_q <= i_key_data[w_key_sel*KEY_W +: KEY_W];
                        w_key_req_q       <= 1'b1;      // req 翻转（数据同拍锁存保持）
                        w_key_state_q     <= ST_HS_REQ;
                    end
                end
                ST_HS_REQ:  w_key_state_q <= ST_HS_SYNC;
                ST_HS_SYNC: if (w_key_ack_sync)  w_key_state_q <= ST_HS_ACK;
                ST_HS_ACK: begin
                    w_key_req_q <= 1'b0;
                    if (!w_key_ack_sync) w_key_state_q <= ST_HS_IDLE;
                end
                default: begin
                    w_key_req_q   <= 1'b0;
                    w_key_state_q <= ST_HS_IDLE;
                end
            endcase
        end
    end

    // data 侧应答：req 双 FF 采样 → o_key_wr 电平保持至 i_key_ack
    //〔T-L1：M2 i_key_wr=req 电平保持至 o_key_ack；数据/sid 装载期稳定〕
    (* ASYNC_REG = "TRUE" *) logic [1:0] w_key_req_meta_q;
    logic                    w_key_busy_q;

    always_ff @(posedge clk_data or negedge w_arst_data_n) begin
        if (!w_arst_data_n) begin
            w_key_req_meta_q <= 2'b00;
            w_key_ack_q      <= 1'b0;
            w_key_busy_q     <= 1'b0;
            o_key_wr         <= 1'b0;
        end else begin
            w_key_req_meta_q <= {w_key_req_meta_q[0], w_key_req_q};
            if (!w_key_busy_q) begin
                if (w_key_req_meta_q[1]) begin
                    w_key_busy_q <= 1'b1;
                    o_key_wr     <= 1'b1;           // 电平保持至 i_key_ack
                end
            end else if (o_key_wr) begin
                if (i_key_ack) begin                // M2 o_key_ack（1 拍脉冲）
                    o_key_wr    <= 1'b0;
                    w_key_ack_q <= 1'b1;            // ack 回程（电平，req 复归后清除）
                end
            end else if (!w_key_req_meta_q[1]) begin
                w_key_ack_q  <= 1'b0;
                w_key_busy_q <= 1'b0;
            end
        end
    end

    assign o_key_sid  = w_key_sid_hold_q;   // 数据保持期稳定（XDC C1 数据总线口径）
    assign o_key_data = w_key_data_hold_q;

    // ---- 3.2 C2 IV 初值装载通道（cfg→data，落点 M4 gcm_ctr 装载口）----
    // XDC C2：同 C1 模板（req/ack false_path；96b 数据总线 set_max_delay
    //         -datapath_only）。data 侧 o_iv_wr 单拍写脉冲（M4 i_iv_wr 语义）。
    logic [1:0]              w_iv_state_q;
    logic                    w_iv_req_q;
    logic [STREAM_NUM-1:0]   w_iv_done_q;
    logic [SID_W-1:0]        w_iv_sid_hold_q;
    logic [IV_W-1:0]         w_iv_data_hold_q;
    logic                    w_iv_sel_valid;
    logic [SID_W-1:0]        w_iv_sel;
    logic                    w_iv_ack_q;
    (* ASYNC_REG = "TRUE" *) logic [1:0] w_iv_ack_meta_q;
    logic                    w_iv_ack_sync;

    always_ff @(posedge clk_cfg or negedge w_arst_cfg_n) begin
        if (!w_arst_cfg_n) w_iv_ack_meta_q <= 2'b00;
        else               w_iv_ack_meta_q <= {w_iv_ack_meta_q[0], w_iv_ack_q};
    end
    assign w_iv_ack_sync = w_iv_ack_meta_q[1];

    always_comb begin
        w_iv_sel_valid = 1'b0;
        w_iv_sel       = '0;
        for (int s = STREAM_NUM - 1; s >= 0; s--) begin
            if (i_iv_init_valid[s] && !w_iv_done_q[s]) begin
                w_iv_sel_valid = 1'b1;
                w_iv_sel       = SID_W'(s);
            end
        end
    end

    always_ff @(posedge clk_cfg or negedge w_arst_cfg_n) begin
        if (!w_arst_cfg_n) begin
            w_iv_state_q     <= ST_HS_IDLE;
            w_iv_req_q       <= 1'b0;
            w_iv_sid_hold_q  <= '0;
            w_iv_data_hold_q <= '0;
            for (int s = 0; s < STREAM_NUM; s++) w_iv_done_q[s] <= 1'b0;
        end else begin
            for (int s = 0; s < STREAM_NUM; s++) begin
                if (!i_iv_init_valid[s])           w_iv_done_q[s] <= 1'b0;
                else if (w_iv_state_q == ST_HS_IDLE && w_iv_sel_valid &&
                         (w_iv_sel == SID_W'(s)))  w_iv_done_q[s] <= 1'b1;
            end
            case (w_iv_state_q)
                ST_HS_IDLE: begin
                    if (w_iv_sel_valid) begin
                        w_iv_sid_hold_q  <= w_iv_sel;
                        w_iv_data_hold_q <= i_iv_init[w_iv_sel*IV_W +: IV_W];
                        w_iv_req_q       <= 1'b1;
                        w_iv_state_q     <= ST_HS_REQ;
                    end
                end
                ST_HS_REQ:  w_iv_state_q <= ST_HS_SYNC;
                ST_HS_SYNC: if (w_iv_ack_sync)  w_iv_state_q <= ST_HS_ACK;
                ST_HS_ACK: begin
                    w_iv_req_q <= 1'b0;
                    if (!w_iv_ack_sync) w_iv_state_q <= ST_HS_IDLE;
                end
                default: begin
                    w_iv_req_q   <= 1'b0;
                    w_iv_state_q <= ST_HS_IDLE;
                end
            endcase
        end
    end

    (* ASYNC_REG = "TRUE" *) logic [1:0] w_iv_req_meta_q;
    logic                    w_iv_busy_q;
    logic                    w_iv_wr_q;

    always_ff @(posedge clk_data or negedge w_arst_data_n) begin
        if (!w_arst_data_n) begin
            w_iv_req_meta_q <= 2'b00;
            w_iv_ack_q      <= 1'b0;
            w_iv_busy_q     <= 1'b0;
            w_iv_wr_q       <= 1'b0;
        end else begin
            w_iv_req_meta_q <= {w_iv_req_meta_q[0], w_iv_req_q};
            if (!w_iv_busy_q) begin
                if (w_iv_req_meta_q[1]) begin
                    w_iv_busy_q <= 1'b1;
                    w_iv_wr_q   <= 1'b1;            // 单拍写脉冲（M4 i_iv_wr 语义）
                end
            end else if (w_iv_wr_q) begin
                w_iv_wr_q  <= 1'b0;
                w_iv_ack_q <= 1'b1;                 // 脉冲已发，ack 回程
            end else if (!w_iv_req_meta_q[1]) begin
                w_iv_ack_q  <= 1'b0;
                w_iv_busy_q <= 1'b0;
            end
        end
    end

    assign o_iv_sid  = w_iv_sid_hold_q;
    assign o_iv_init = w_iv_data_hold_q;
    assign o_iv_wr   = w_iv_wr_q;

    // ---- 3.3 C1 类 ERR_MASK 通道（cfg→data，落点 M10）----
    // C1~C8 表外信号（ERR_MASK 未列落点表）：按 ③-7「控制多比特=握手」归 C1 结构类，
    // 变化触发一次握手帧；约束按 C1 数据总线模板【出入报经理】。
    logic [1:0]              w_mask_state_q;
    logic                    w_mask_req_q;
    logic [5:0]              w_mask_hold_q;
    logic                    w_mask_ack_q;
    (* ASYNC_REG = "TRUE" *) logic [1:0] w_mask_ack_meta_q;
    logic                    w_mask_ack_sync;

    always_ff @(posedge clk_cfg or negedge w_arst_cfg_n) begin
        if (!w_arst_cfg_n) w_mask_ack_meta_q <= 2'b00;
        else               w_mask_ack_meta_q <= {w_mask_ack_meta_q[0], w_mask_ack_q};
    end
    assign w_mask_ack_sync = w_mask_ack_meta_q[1];

    always_ff @(posedge clk_cfg or negedge w_arst_cfg_n) begin
        if (!w_arst_cfg_n) begin
            w_mask_state_q <= ST_HS_IDLE;
            w_mask_req_q   <= 1'b0;
            w_mask_hold_q  <= '0;
        end else begin
            case (w_mask_state_q)
                ST_HS_IDLE: begin
                    if (i_err_mask != w_mask_hold_q) begin
                        w_mask_hold_q  <= i_err_mask;   // 数据保持
                        w_mask_req_q   <= 1'b1;
                        w_mask_state_q <= ST_HS_REQ;
                    end
                end
                ST_HS_REQ:  w_mask_state_q <= ST_HS_SYNC;
                ST_HS_SYNC: if (w_mask_ack_sync) w_mask_state_q <= ST_HS_ACK;
                ST_HS_ACK: begin
                    w_mask_req_q <= 1'b0;
                    if (!w_mask_ack_sync) w_mask_state_q <= ST_HS_IDLE;
                end
                default: begin
                    w_mask_req_q   <= 1'b0;
                    w_mask_state_q <= ST_HS_IDLE;
                end
            endcase
        end
    end

    (* ASYNC_REG = "TRUE" *) logic [1:0] w_mask_req_meta_q;
    logic                    w_mask_busy_q;

    always_ff @(posedge clk_data or negedge w_arst_data_n) begin
        if (!w_arst_data_n) begin
            w_mask_req_meta_q <= 2'b00;
            w_mask_ack_q      <= 1'b0;
            w_mask_busy_q     <= 1'b0;
            o_err_mask        <= '0;
        end else begin
            w_mask_req_meta_q <= {w_mask_req_meta_q[0], w_mask_req_q};
            if (!w_mask_busy_q) begin
                if (w_mask_req_meta_q[1]) begin
                    w_mask_busy_q <= 1'b1;
                    o_err_mask    <= w_mask_hold_q; // 锁存保持数据（数据保持期稳定）
                end
            end else if (!w_mask_ack_q) begin
                w_mask_ack_q <= 1'b1;
            end else if (!w_mask_req_meta_q[1]) begin
                w_mask_ack_q  <= 1'b0;
                w_mask_busy_q <= 1'b0;
            end
        end
    end

    // =========================================================================
    // 4. ③ C5/C7/C8 影子 + 双 FF（XDC C5：双 FF 首级 false_path〔③-7 C5〕）
    //    C5：data 侧影子寄存器同拍捕获全部状态字段（同拍一致）→ 影子→cfg 双 FF；
    //    C7/C8：换钥/包边界事件回执（i_ctx_busy/i_cur_iv_low）经同一影子路径回读
    //    （脉冲不直接跨域，事件脉冲走 §6 增量帧；粘滞/状态类经本节回读〔③-7 C7/C8〕）。
    // =========================================================================
    logic [STAT_W-1:0] w_shd_stat_q;
    (* ASYNC_REG = "TRUE" *) logic [STAT_W-1:0] w_stat_meta_q;
    (* ASYNC_REG = "TRUE" *) logic [STAT_W-1:0] w_stat_sync_q;

    always_ff @(posedge clk_data or negedge w_arst_data_n) begin
        if (!w_arst_data_n) w_shd_stat_q <= '0;                 // 影子寄存器（同拍一致）
        else w_shd_stat_q <= {
            i_dbg_fsm_state,                                    // [SHD_FSM_POS +: 8]
            i_dbg_last_len,                                     // [SHD_LEN_POS +: 32]
            i_dbg_last_sid,                                     // [SHD_SIDS_POS +: SID_W]
            i_cur_iv_low,                                       // [SHD_IVLW_POS +: STREAM_NUM*4]
            i_ctx_busy,                                         // [SHD_CTXB_POS +: STREAM_NUM]
            i_dec_active, i_enc_active, i_busy                  // [2]/[1]/[0]
        };
    end

    always_ff @(posedge clk_cfg or negedge w_arst_cfg_n) begin
        if (!w_arst_cfg_n) begin
            w_stat_meta_q <= '0;
            w_stat_sync_q <= '0;
        end else begin
            w_stat_meta_q <= w_shd_stat_q;                      // 双 FF 首级（XDC C5 false_path）
            w_stat_sync_q <= w_stat_meta_q;
        end
    end

    assign o_busy          = w_stat_sync_q[SHD_BUSY_POS];
    assign o_enc_active    = w_stat_sync_q[SHD_ENC_POS];
    assign o_dec_active    = w_stat_sync_q[SHD_DEC_POS];
    assign o_ctx_busy      = w_stat_sync_q[SHD_CTXB_POS +: STREAM_NUM];
    assign o_cur_iv_low    = w_stat_sync_q[SHD_IVLW_POS +: STREAM_NUM*4];
    assign o_dbg_last_sid  = w_stat_sync_q[SHD_SIDS_POS +: SID_W];
    assign o_dbg_last_len  = w_stat_sync_q[SHD_LEN_POS  +: 32];
    assign o_dbg_fsm_state = w_stat_sync_q[SHD_FSM_POS  +: 8];

    // =========================================================================
    // 5. ④ C6 计数器握手快照（XDC C6：快照 req/ack false_path；快照数据
    //    set_max_delay -datapath_only〔③-7 C6〕）
    //    cfg 触发（i_snap_trig 上沿一次事务）→ req 握手至 data 侧 → 单拍原子捕获
    //    i_cnt_data（全部计数器同一 clk_data 沿锁存=读时冻结快照，o_cnt_freeze
    //    指示 M10）→ 数据保持握手回 cfg → o_snap_cnt/o_snap_valid。
    //    读值精确一致〔③-7，TC-OBS-1 偏差=0〕说明：捕获同拍原子（无撕裂）、保持期
    //    稳定（无采样错位）、回读值=捕获拍冻结值（捕获后计数器继续计数不丢失事件）。
    // =========================================================================
    logic [1:0]                 w_snap_state_q;
    logic                       w_snap_req_q;
    logic                       w_snap_trig_d;
    logic [CNT_NUM*CNT32_W-1:0] w_snap_hold_q;      // data 侧捕获（数据保持寄存器）
    logic                       w_snap_ack_q;
    (* ASYNC_REG = "TRUE" *) logic [1:0] w_snap_ack_meta_q;
    logic                       w_snap_ack_sync;

    always_ff @(posedge clk_cfg or negedge w_arst_cfg_n) begin
        if (!w_arst_cfg_n) w_snap_ack_meta_q <= 2'b00;
        else               w_snap_ack_meta_q <= {w_snap_ack_meta_q[0], w_snap_ack_q};
    end
    assign w_snap_ack_sync = w_snap_ack_meta_q[1];

    always_ff @(posedge clk_cfg or negedge w_arst_cfg_n) begin
        if (!w_arst_cfg_n) begin
            w_snap_state_q <= ST_HS_IDLE;
            w_snap_req_q   <= 1'b0;
            w_snap_trig_d  <= 1'b0;
            o_snap_cnt     <= '0;
            o_snap_valid   <= 1'b0;
        end else begin
            w_snap_trig_d <= i_snap_trig;
            o_snap_valid  <= 1'b0;
            case (w_snap_state_q)
                ST_HS_IDLE: begin
                    if (i_snap_trig && !w_snap_trig_d) begin  // 上沿触发一次事务
                        w_snap_req_q   <= 1'b1;
                        w_snap_state_q <= ST_HS_REQ;
                    end
                end
                ST_HS_REQ:  w_snap_state_q <= ST_HS_SYNC;
                ST_HS_SYNC: begin
                    if (w_snap_ack_sync) begin
                        o_snap_cnt     <= w_snap_hold_q;      // 保持数据已稳定，锁存
                        o_snap_valid   <= 1'b1;
                        w_snap_state_q <= ST_HS_ACK;
                    end
                end
                ST_HS_ACK: begin
                    w_snap_req_q <= 1'b0;
                    if (!w_snap_ack_sync) w_snap_state_q <= ST_HS_IDLE;
                end
                default: begin
                    w_snap_req_q   <= 1'b0;
                    w_snap_state_q <= ST_HS_IDLE;
                end
            endcase
        end
    end

    (* ASYNC_REG = "TRUE" *) logic [1:0] w_snap_req_meta_q;
    logic                    w_snap_busy_q;

    always_ff @(posedge clk_data or negedge w_arst_data_n) begin
        if (!w_arst_data_n) begin
            w_snap_req_meta_q <= 2'b00;
            w_snap_ack_q      <= 1'b0;
            w_snap_busy_q     <= 1'b0;
            w_snap_hold_q     <= '0;
            o_cnt_freeze      <= 1'b0;
        end else begin
            w_snap_req_meta_q <= {w_snap_req_meta_q[0], w_snap_req_q};
            o_cnt_freeze      <= 1'b0;
            if (!w_snap_busy_q) begin
                if (w_snap_req_meta_q[1]) begin
                    w_snap_busy_q <= 1'b1;
                    w_snap_hold_q <= i_cnt_data;    // 单拍原子捕获（同拍冻结快照）
                    o_cnt_freeze  <= 1'b1;          // 捕获指示（1 拍）→ M10
                end
            end else if (!w_snap_ack_q) begin
                w_snap_ack_q <= 1'b1;
            end else if (!w_snap_req_meta_q[1]) begin
                w_snap_ack_q  <= 1'b0;
                w_snap_busy_q <= 1'b0;
            end
        end
    end

    // =========================================================================
    // 6. ④ C7 事件增量帧（data→cfg，XDC C7：同 C5 归类口径〔③-7 C7〕）
    //    「脉冲不直接跨域」：data 侧事件脉冲先累积为增量（防止单拍丢失/亚稳采样），
    //    经握手帧（req/ack + 数据保持，结构同 C1）转移；cfg 侧按增量逐拍还原脉冲
    //    （M8 计数语义：+1/拍、PERF +i_perf_byte_add/拍，总账精确）。
    //    精确性前提：待传增量计数器不饱和（自审风险项：事件率 ≤ cfg 还原速率）。
    // =========================================================================
    // ---- data 侧增量累积（饱和加，防回绕污染）----
    logic [EVT_ENC_W-1:0]  w_pend_enc_q;
    logic [EVT_DEC_W-1:0]  w_pend_dec_q;
    logic [EVT_PERF_W-1:0] w_pend_perf_q;
    logic [EVT_ERR_W-1:0]  w_pend_err_q;            // 6×4b，每错误位一增量计数

    wire [EVT_ENC_W:0]  w_enc_sum  = {1'b0, w_pend_enc_q}  + {{EVT_ENC_W{1'b0}}, i_enc_pkt_inc};
    wire [EVT_DEC_W:0]  w_dec_sum  = {1'b0, w_pend_dec_q}  + {{EVT_DEC_W{1'b0}}, i_dec_pkt_inc};
    wire [EVT_PERF_W:0] w_perf_sum = {1'b0, w_pend_perf_q} + {16'b0, i_perf_byte_add};

    logic [EVT_ENC_W-1:0]  w_enc_sat;
    logic [EVT_DEC_W-1:0]  w_dec_sat;
    logic [EVT_PERF_W-1:0] w_perf_sat;
    logic [EVT_ERR_W-1:0]  w_err_sat;

    always_comb begin
        w_enc_sat  = w_enc_sum[EVT_ENC_W]   ? {EVT_ENC_W{1'b1}}  : w_enc_sum[EVT_ENC_W-1:0];
        w_dec_sat  = w_dec_sum[EVT_DEC_W]   ? {EVT_DEC_W{1'b1}}  : w_dec_sum[EVT_DEC_W-1:0];
        w_perf_sat = w_perf_sum[EVT_PERF_W] ? {EVT_PERF_W{1'b1}} : w_perf_sum[EVT_PERF_W-1:0];
        for (int b = 0; b < 6; b++) begin
            if ((w_pend_err_q[b*4 +: 4] == 4'hF) ||
                (w_pend_err_q[b*4 +: 4] == 4'hE && i_err_pulse[b]))
                w_err_sat[b*4 +: 4] = 4'hF;                     // 饱和
            else
                w_err_sat[b*4 +: 4] = w_pend_err_q[b*4 +: 4] + {3'b0, i_err_pulse[b]};
        end
    end

    // ---- data 侧发起 FSM（增量帧数据=饱和增量，保持至 ack 完成）----
    logic [1:0]        w_evt_state_q;
    logic              w_evt_req_q;
    logic [EVT_W-1:0]  w_evt_hold_q;
    logic              w_evt_ack_q;
    (* ASYNC_REG = "TRUE" *) logic [1:0] w_evt_ack_meta_q;
    logic              w_evt_ack_sync;

    wire w_evt_any = (w_enc_sat != '0) || (w_dec_sat != '0) ||
                     (w_perf_sat != '0) || (w_err_sat != '0);

    always_ff @(posedge clk_data or negedge w_arst_data_n) begin
        if (!w_arst_data_n) w_evt_ack_meta_q <= 2'b00;
        else                w_evt_ack_meta_q <= {w_evt_ack_meta_q[0], w_evt_ack_q};
    end
    assign w_evt_ack_sync = w_evt_ack_meta_q[1];

    always_ff @(posedge clk_data or negedge w_arst_data_n) begin
        if (!w_arst_data_n) begin
            w_evt_state_q <= ST_HS_IDLE;
            w_evt_req_q   <= 1'b0;
            w_evt_hold_q  <= '0;
            w_pend_enc_q  <= '0;
            w_pend_dec_q  <= '0;
            w_pend_perf_q <= '0;
            w_pend_err_q  <= '0;
        end else begin
            case (w_evt_state_q)
                ST_HS_IDLE: begin
                    if (w_evt_any) begin
                        w_evt_hold_q  <= {w_err_sat, w_perf_sat, w_dec_sat, w_enc_sat};
                        w_pend_enc_q  <= '0;        // 增量已入帧，清零待传
                        w_pend_dec_q  <= '0;
                        w_pend_perf_q <= '0;
                        w_pend_err_q  <= '0;
                        w_evt_req_q   <= 1'b1;      // req 翻转（帧数据同拍保持）
                        w_evt_state_q <= ST_HS_REQ;
                    end else begin
                        w_pend_enc_q  <= w_enc_sat;
                        w_pend_dec_q  <= w_dec_sat;
                        w_pend_perf_q <= w_perf_sat;
                        w_pend_err_q  <= w_err_sat;
                    end
                end
                ST_HS_REQ:  w_evt_state_q <= ST_HS_SYNC;
                ST_HS_SYNC: if (w_evt_ack_sync) w_evt_state_q <= ST_HS_ACK;
                ST_HS_ACK: begin
                    w_evt_req_q <= 1'b0;
                    if (!w_evt_ack_sync) w_evt_state_q <= ST_HS_IDLE;
                end
                default: begin
                    w_evt_req_q   <= 1'b0;
                    w_evt_state_q <= ST_HS_IDLE;
                end
            endcase
            // 转移期间新事件继续累积（不丢；饱和上限见自审风险项）
            if (w_evt_state_q != ST_HS_IDLE) begin
                w_pend_enc_q  <= w_enc_sat;
                w_pend_dec_q  <= w_dec_sat;
                w_pend_perf_q <= w_perf_sat;
                w_pend_err_q  <= w_err_sat;
            end
        end
    end

    // ---- cfg 侧应答 + 增量还原脉冲（M8 计数语义逐拍还原，总账精确）----
    (* ASYNC_REG = "TRUE" *) logic [1:0] w_evt_req_meta_q;
    logic                    w_evt_busy_q;
    logic [EVT_ENC_W-1:0]    w_drain_enc_q;
    logic [EVT_DEC_W-1:0]    w_drain_dec_q;
    logic [EVT_PERF_W-1:0]   w_drain_perf_q;
    logic [EVT_ERR_W-1:0]    w_drain_err_q;

    assign o_enc_pkt_inc   = (w_drain_enc_q != '0);
    assign o_dec_pkt_inc   = (w_drain_dec_q != '0);
    assign o_perf_byte_add = (w_drain_perf_q >= 24'd255) ? 8'd255
                             : w_drain_perf_q[7:0];

    genvar evt_b;
    generate
        for (evt_b = 0; evt_b < 6; evt_b++) begin : g_err_pulse
            assign o_err_pulse[evt_b] = (w_drain_err_q[evt_b*4 +: 4] != 4'd0);
        end
    endgenerate

    wire w_evt_frame_load = w_evt_req_meta_q[1] && !w_evt_busy_q;

    always_ff @(posedge clk_cfg or negedge w_arst_cfg_n) begin
        if (!w_arst_cfg_n) begin
            w_evt_req_meta_q <= 2'b00;
            w_evt_ack_q      <= 1'b0;
            w_evt_busy_q     <= 1'b0;
            w_drain_enc_q    <= '0;
            w_drain_dec_q    <= '0;
            w_drain_perf_q   <= '0;
            w_drain_err_q    <= '0;
        end else begin
            w_evt_req_meta_q <= {w_evt_req_meta_q[0], w_evt_req_q};
            // 增量还原（帧到达同拍入账；还原脉冲逐拍递减，总账精确）
            for (int k = 0; k < 6; k++) begin
                if (w_evt_frame_load)
                    w_drain_err_q[k*4 +: 4] <= w_drain_err_q[k*4 +: 4] -
                        {3'b0, o_err_pulse[k]} +
                        w_evt_hold_q[EVT_ENC_W+EVT_DEC_W+EVT_PERF_W + k*4 +: 4];
                else if (o_err_pulse[k])
                    w_drain_err_q[k*4 +: 4] <= w_drain_err_q[k*4 +: 4] - 4'd1;
            end
            if (w_evt_frame_load)
                w_drain_enc_q <= w_drain_enc_q - {{EVT_ENC_W-1{1'b0}}, o_enc_pkt_inc}
                                 + w_evt_hold_q[0 +: EVT_ENC_W];
            else if (o_enc_pkt_inc)
                w_drain_enc_q <= w_drain_enc_q - {{EVT_ENC_W-1{1'b0}}, o_enc_pkt_inc};
            if (w_evt_frame_load)
                w_drain_dec_q <= w_drain_dec_q - {{EVT_DEC_W-1{1'b0}}, o_dec_pkt_inc}
                                 + w_evt_hold_q[EVT_ENC_W +: EVT_DEC_W];
            else if (o_dec_pkt_inc)
                w_drain_dec_q <= w_drain_dec_q - {{EVT_DEC_W-1{1'b0}}, o_dec_pkt_inc};
            if (w_evt_frame_load)
                w_drain_perf_q <= w_drain_perf_q - {16'b0, o_perf_byte_add}
                                  + w_evt_hold_q[EVT_ENC_W+EVT_DEC_W +: EVT_PERF_W];
            else if (o_perf_byte_add != 8'd0)
                w_drain_perf_q <= w_drain_perf_q - {16'b0, o_perf_byte_add};
            // 帧握手应答（req 双 FF 采样；帧数据在 req 保持期稳定）
            if (!w_evt_busy_q) begin
                if (w_evt_req_meta_q[1]) begin
                    w_evt_busy_q <= 1'b1;
                    w_evt_ack_q  <= 1'b1;
                end
            end else if (!w_evt_req_meta_q[1]) begin
                w_evt_ack_q  <= 1'b0;
                w_evt_busy_q <= 1'b0;
            end
        end
    end

endmodule
