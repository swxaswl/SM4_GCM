// =============================================================================
// 文件：rtl/gcm_axis_if/gcm_axis_if.sv（一文件一模块）
// 模块：gcm_axis_if —— M7：AXI-Stream 接口与缓冲（双向单模块：ENC/DEC 各 1 套，
//       64KB/方向×2 存转缓冲〔D-2026-12-04-8〕；落地决策 LD-M7-1 见自审清单）
// 依据：doc/microarch_v0.3.md §2 M7；doc/icd_draft_v0.1.md（ICD v0.4 §2/§3/§5）；
//       doc/naming_dictionary.md v1.2；D-2026-12-04-8（双向存转+最大包长 64KB）。
// 功能：
//   输入侧（每方向）：AXI-S 握手 → skid(2 级) → 弹性 FIFO(深 8) → TUSER 解析与
//     入口检查（PKT_LEN>64KB→E1、TUSER.err→E6+E1 双重报错〔D-8〕），拒包吞掉至
//     TLAST（不入库不输出）；36b 字节计数（对 PKT_LEN 校验供 M6）；
//   输出侧（每方向）：存转缓冲 = 数据 RAM 512b×1024 深（64KB，双口行为级推断
//     BRAM〔②-13 禁原语〕）+ 包描述符 FIFO{起址 10b/字节数 36b/SID 2b/结论/Tag}；
//     包尾交付（结论=放行才出数）/丢弃路径（ST_OUT_DISCARD 读指针跳过整包、
//     0 输出拍，TC-PKT-2/TC-VER-1 零放宽）；旁路直通与 GCM 数据路在存转缓冲
//     入口 2:1 选通（旁路包同样经存转包尾交付、不出 Tag〔②-8〕）；
//   Tag 口缓冲：ENC Tag 输出 FIFO（深 4，随描述符出队发射）、DEC 期望 Tag FIFO
//     （深 8，早到/迟到均不阻塞〔U-2/U-3〕）。
// 时钟/复位：clk_data 200MHz 单时钟域；rst_data_n 异步低有效、同步释放；
//   i_soft_rst=C4 软复位（M9 落地，同步释放后有效）：清 skid/FIFO/指针/描述符/
//   状态（RAM 内容不复位、指针归零逻辑清空，R3.4 在途数据不出）。
// 跨域：本模块内无跨域（全 clk_data 域；软复位已由 M9 同步）。
// 段 1 交付范围：完整端口表+参数+状态机框架+输入侧；输出侧框架见段 2 落地。
// =============================================================================
module gcm_axis_if
  import sm4_gcm_pkg::*;
#(
    // ---- AXI-S/TUSER 位宽（与 sm4_gcm_pkg / ICD §2/§3 对齐）----
    parameter int SKID_DEPTH   = 2,     // 输入 skid 级数〔微架构 M7 缓冲①〕
    parameter int IN_FIFO_DEPTH = 8,    // 输入弹性 FIFO 深度〔微架构 M7 缓冲②〕
    parameter int BUF_AW       = 10,    // 存转 RAM 地址位宽（1024×64B=64KB〔D-8〕）
    parameter int DESC_DEPTH   = 16,    // 包描述符 FIFO 深度〔微架构 M7 缓冲③（估算）〕
    parameter int TAG_FIFO_DEPTH_ENC = 4, // ENC Tag 输出 FIFO〔微架构 M7 缓冲④〕
    parameter int TAG_FIFO_DEPTH_DEC = 8  // DEC 期望 Tag FIFO〔微架构 M7 缓冲④〕
) (
    input  logic                    clk_data,       // 数据域时钟 200MHz
    input  logic                    rst_data_n,     // 异步低有效、同步释放
    input  logic                    i_soft_rst,     // C4 软复位（同步后，高有效）

    // ---- IF-1 S_AXIS_ENC（ICD §2.1，512b；TID/TDEST 不引出〔③-5〕）----
    input  logic [DATA_W-1:0]       i_s_axis_enc_tdata,
    input  logic [DATA_W/8-1:0]     i_s_axis_enc_tkeep,
    input  logic [DATA_W/8-1:0]     i_s_axis_enc_tstrb,
    input  logic [TUSER_W-1:0]      i_s_axis_enc_tuser,   // 48b（ICD §3）
    input  logic                    i_s_axis_enc_tlast,
    input  logic                    i_s_axis_enc_tvalid,
    output logic                    o_s_axis_enc_tready,

    // ---- IF-2 S_AXIS_DEC（ICD §2.1）----
    input  logic [DATA_W-1:0]       i_s_axis_dec_tdata,
    input  logic [DATA_W/8-1:0]     i_s_axis_dec_tkeep,
    input  logic [DATA_W/8-1:0]     i_s_axis_dec_tstrb,
    input  logic [TUSER_W-1:0]      i_s_axis_dec_tuser,
    input  logic                    i_s_axis_dec_tlast,
    input  logic                    i_s_axis_dec_tvalid,
    output logic                    o_s_axis_dec_tready,

    // ---- IF-3 M_AXIS_ENC（ICD §2.2，密文输出）----
    output logic [DATA_W-1:0]       o_m_axis_enc_tdata,
    output logic [DATA_W/8-1:0]     o_m_axis_enc_tkeep,
    output logic [DATA_W/8-1:0]     o_m_axis_enc_tstrb,   // 与 tkeep 同值〔ICD §2.2〕
    output logic [TUSER_W-1:0]      o_m_axis_enc_tuser,
    output logic                    o_m_axis_enc_tlast,
    output logic                    o_m_axis_enc_tvalid,
    input  logic                    i_m_axis_enc_tready,

    // ---- IF-4 Tag 输出独立端口（ICD §2.3，valid+ready+data〔U-3〕）----
    output logic                    o_tag_enc_valid,
    output logic [TAG_W-1:0]        o_tag_enc_data,
    output logic [SID_W-1:0]        o_tag_enc_sid,
    input  logic                    i_tag_enc_ready,

    // ---- IF-5 M_AXIS_DEC（ICD §2.4，明文输出；verify 失败 0 拍〔TC-VER-1〕）----
    output logic [DATA_W-1:0]       o_m_axis_dec_tdata,
    output logic [DATA_W/8-1:0]     o_m_axis_dec_tkeep,
    output logic [DATA_W/8-1:0]     o_m_axis_dec_tstrb,
    output logic [TUSER_W-1:0]      o_m_axis_dec_tuser,
    output logic                    o_m_axis_dec_tlast,
    output logic                    o_m_axis_dec_tvalid,
    input  logic                    i_m_axis_dec_tready,

    // ---- IF-7 Tag 输入独立端口（ICD §2.5，解密方向期望 Tag〔U-2/U-3〕）----
    input  logic                    i_tag_dec_valid,
    input  logic [TAG_W-1:0]        i_tag_dec_data,
    input  logic [SID_W-1:0]        i_tag_dec_sid,
    output logic                    o_tag_dec_ready,

    // ---- 对内：M7 → M6（输入侧块流 + 派生控制；M6 输入口径 i_sop/i_tlast/
    //      i_tuser/i_pkt_byte_cnt〔微架构 §2 M6〕；内部接口提案，随 M6 对齐）----
    output logic [DATA_W-1:0]       o_core_enc_tdata,
    output logic [DATA_W/8-1:0]     o_core_enc_tkeep,
    output logic [DATA_W/8-1:0]     o_core_enc_tstrb,     // TSTRB 随块流透传〔③-5〕
    output logic                    o_core_enc_tlast,
    output logic [TUSER_W-1:0]      o_core_enc_tuser,     // SOP 拍原样透传
    output logic                    o_core_enc_sop,
    output logic [PKT_LEN_W-1:0]    o_core_enc_pkt_byte_cnt, // 实际字节累计〔微架构 M6〕
    output logic                    o_core_enc_valid,
    input  logic                    i_core_enc_tready,
    output logic [DATA_W-1:0]       o_core_dec_tdata,
    output logic [DATA_W/8-1:0]     o_core_dec_tkeep,
    output logic [DATA_W/8-1:0]     o_core_dec_tstrb,
    output logic                    o_core_dec_tlast,
    output logic [TUSER_W-1:0]      o_core_dec_tuser,
    output logic                    o_core_dec_sop,
    output logic [PKT_LEN_W-1:0]    o_core_dec_pkt_byte_cnt,
    output logic                    o_core_dec_valid,
    input  logic                    i_core_dec_tready,

    // ---- 对内：M6 → M7（结果流 + 包尾结论；ENC 附计算 Tag）----
    input  logic [DATA_W-1:0]       i_res_enc_tdata,
    input  logic [DATA_W/8-1:0]     i_res_enc_tkeep,
    input  logic                    i_res_enc_tlast,
    input  logic                    i_res_enc_valid,
    output logic                    o_res_enc_tready,
    input  logic                    i_res_enc_concl,      // TLAST 拍：1=放行 0=丢弃
    input  logic [TAG_W-1:0]        i_res_enc_tag,        // TLAST 拍（GHASH 完成）
    input  logic [SID_W-1:0]        i_res_enc_sid,        // TLAST 拍：包 SID〔②-22〕
    input  logic [DATA_W-1:0]       i_res_dec_tdata,
    input  logic [DATA_W/8-1:0]     i_res_dec_tkeep,
    input  logic                    i_res_dec_tlast,
    input  logic                    i_res_dec_valid,
    output logic                    o_res_dec_tready,
    input  logic                    i_res_dec_concl,      // TLAST 拍（比对结论）
    input  logic [SID_W-1:0]        i_res_dec_sid,        // TLAST 拍：包 SID

    // ---- 对内：M7 → M6（DEC 期望 Tag 流，IF-7 FIFO 出口）----
    output logic                    o_exp_tag_dec_valid,
    output logic [TAG_W-1:0]        o_exp_tag_dec_data,
    output logic [SID_W-1:0]        o_exp_tag_dec_sid,
    input  logic                    i_exp_tag_dec_ready,

    // ---- 对内：旁路配置（寄存器配置经 M9，包边界生效〔②-8〕）----
    input  logic                    i_byp_enc,
    input  logic                    i_byp_dec,

    // ---- 错误（E1/E6 由 M7 入口检查触发〔微架构 M7 异常路径〕；E2/E3/E5/
    //      verify_fail 归 M6〔微架构 M6 错误路径总控〕）----
    output logic                    o_err_len_overflow,   // E1 1 拍脉冲
    output logic                    o_err_upstream        // E6 1 拍脉冲
);

    // =========================================================================
    // 常量（localparam 大写〔规则 §3〕）
    // =========================================================================
    // ---- 入口检查边界〔D-2026-12-04-8：最大包长 64KB=65536B〕----
    localparam logic [PKT_LEN_W-1:0] MAX_PKT_LEN = PKT_LEN_W'(MAX_PKT_BYTES);

    // ---- TUSER 位段（ICD §3，与 sm4_gcm_pkg 注释一致）----
    localparam int TUSER_SOP_LSB     = 0;
    localparam int TUSER_ERR_LSB     = 1;
    localparam int TUSER_SID_LSB     = 2;
    localparam int TUSER_PKT_LEN_LSB = 4;
    localparam int TUSER_AAD_LEN_LSB = 40;

    // ---- 输入侧状态常量 ST_ 前缀〔规则 §3〕----
    localparam logic [1:0] ST_IN_IDLE = 2'd0; // 空闲/包间，等待 SOP 拍
    localparam logic [1:0] ST_IN_DATA = 2'd1; // 正常包转发（skid→FIFO）
    localparam logic [1:0] ST_IN_REJ  = 2'd2; // 入口拒包：吞掉至 TLAST（不入库）

    // ---- 输出侧状态常量（写侧/读侧各一 FSM，并发〔微架构 M7〕）----
    localparam logic [2:0] ST_OUT_IDLE    = 3'd0; // 空闲
    localparam logic [2:0] ST_OUT_FILL    = 3'd1; // 写数据 RAM+字节计数
    localparam logic [2:0] ST_OUT_CHECK   = 3'd2; // 包尾结论落描述符登记
    localparam logic [2:0] ST_OUT_DRAIN   = 3'd3; // 描述符出队、读出包尾交付
    localparam logic [2:0] ST_OUT_DISCARD = 3'd4; // 存转后整包丢弃（读指针跳过）

    // ---- 描述符位域（ENC 带 Tag；DEC 不带〔期望 Tag 走 IF-7 FIFO〕）----
    // {tag[TAG_W](仅 ENC), byp, concl, sid[SID_W], byte_cnt[PKT_LEN_W], start[BUF_AW]}
    localparam int DESC_ENC_W = TAG_W + 2 + SID_W + PKT_LEN_W + (BUF_AW + 1) + BUF_AW;
    localparam int DESC_DEC_W =       2 + SID_W + PKT_LEN_W + (BUF_AW + 1) + BUF_AW;

    // =========================================================================
    // 内部信号（w_ 前缀〔规则 §3〕；段 1：输入侧；段 2：输出侧补全）
    // =========================================================================
    // ---- 输入拍打包（skid/FIFO 存储单元：{last,user,strb,keep,data}）----
    localparam int BEAT_DATA_LSB = 0;
    localparam int BEAT_KEEP_LSB = DATA_W;
    localparam int BEAT_STRB_LSB = DATA_W + DATA_W/8;
    localparam int BEAT_USER_LSB = DATA_W + 2*(DATA_W/8);
    localparam int BEAT_LAST_LSB = DATA_W + 2*(DATA_W/8) + TUSER_W;
    localparam int SKID_BEAT_W   = BEAT_LAST_LSB + 1;
    // FIFO 拍附加段：{累计字节 cnt[PKT_LEN_W], 旁路 byp, skid 拍}
    localparam int BEAT_BYP_LSB  = SKID_BEAT_W;
    localparam int BEAT_CNT_LSB  = SKID_BEAT_W + 1;
    localparam int FIFO_BEAT_W   = BEAT_CNT_LSB + PKT_LEN_W;

    // ---- ENC 输入侧 ----
    logic [1:0]                  w_in_enc_state;
    logic [SKID_BEAT_W-1:0]      w_skid_enc_beat [SKID_DEPTH];
    logic [$clog2(SKID_DEPTH+1)-1:0]     w_skid_enc_cnt;
    logic [FIFO_BEAT_W-1:0]      w_fifo_enc_beat [IN_FIFO_DEPTH];
    logic [$clog2(IN_FIFO_DEPTH)-1:0]    w_fifo_enc_rd_ptr;
    logic [$clog2(IN_FIFO_DEPTH)-1:0]    w_fifo_enc_wr_ptr;
    logic [$clog2(IN_FIFO_DEPTH+1)-1:0]  w_fifo_enc_cnt;
    logic [PKT_LEN_W-1:0]        w_in_enc_byte_cnt;
    logic                        w_in_enc_byp;      // 本包旁路标记（SOP 锁定）〔次生②返工后仅供 FIFO 字写入，读侧不消费〕
    logic                        w_out_enc_byp_r;   // pop 侧 byp 随包锁存〔次生②返工〕
    logic [FIFO_BEAT_W-1:0]      w_fifo_enc_out;
    logic                        w_fifo_enc_out_valid;
    logic                        w_fifo_enc_pop;
    logic                        w_byp_enc_ready;   // 存转入口旁路支路接收（段 2 驱动）

    // ---- DEC 输入侧（同构）----
    logic [1:0]                  w_in_dec_state;
    logic [SKID_BEAT_W-1:0]      w_skid_dec_beat [SKID_DEPTH];
    logic [$clog2(SKID_DEPTH+1)-1:0]     w_skid_dec_cnt;
    logic [FIFO_BEAT_W-1:0]      w_fifo_dec_beat [IN_FIFO_DEPTH];
    logic [$clog2(IN_FIFO_DEPTH)-1:0]    w_fifo_dec_rd_ptr;
    logic [$clog2(IN_FIFO_DEPTH)-1:0]    w_fifo_dec_wr_ptr;
    logic [$clog2(IN_FIFO_DEPTH+1)-1:0]  w_fifo_dec_cnt;
    logic [PKT_LEN_W-1:0]        w_in_dec_byte_cnt;
    logic                        w_in_dec_byp;
    logic                        w_out_dec_byp_r;   // pop 侧 byp 随包锁存〔次生②返工〕
    logic [FIFO_BEAT_W-1:0]      w_fifo_dec_out;
    logic                        w_fifo_dec_out_valid;
    logic                        w_fifo_dec_pop;
    logic                        w_byp_dec_ready;   // 存转入口旁路支路接收（段 2 驱动）

    // ---- 输出侧（段 2 落地：存转 RAM/描述符 FIFO/读侧 FSM/Tag FIFO）----
    logic [2:0]                  w_out_enc_wr_state;
    logic [2:0]                  w_out_enc_rd_state;
    logic [2:0]                  w_out_dec_wr_state;
    logic [2:0]                  w_out_dec_rd_state;

    // =========================================================================
    // 字节计数函数：TKEEP 1 的个数（尾块字节使能→字节数，〔微架构 M7 ②〕）
    // =========================================================================
    function automatic logic [PKT_LEN_W-1:0] f_keep_bytes(
        input logic [DATA_W/8-1:0] keep
    );
        logic [PKT_LEN_W-1:0] cnt;
        cnt = '0;
        for (int keep_idx = 0; keep_idx < DATA_W/8; keep_idx = keep_idx + 1) begin
            if (keep[keep_idx]) begin
                cnt = cnt + PKT_LEN_W'(1);
            end
        end
        return cnt;
    endfunction

    // =========================================================================
    // 段 1：输入侧（ENC/DEC 同构）
    //   skid(2 级，valid 不依赖 ready) → 弹性 FIFO(深 8) → 入口检查 → 核
    //   拒包路径 ST_IN_REJ：吞掉至 TLAST、不入 FIFO、E1/E6 报错
    // =========================================================================
    // ---- ENC skid（2 级寄存队列，1b 指针环形；o_ready 不依赖 i_valid〔规则 §4.5〕）----
    logic                        w_skid_enc_push;
    logic                        w_skid_enc_pop;
    logic                        w_skid_enc_out_valid;
    logic [SKID_BEAT_W-1:0]      w_skid_enc_out;
    logic                        w_skid_enc_in_ready;
    logic                        w_fifo_enc_in_ready;
    logic                        w_skid_enc_rd_ptr;
    logic                        w_skid_enc_wr_ptr;

    // ---- ENC 弹性 FIFO（深 8，全 FF 行为级推断）----
    // ---- ENC 入口检查（SOP 拍）：PKT_LEN>64KB→E1；err→E6+E1 双重〔D-8〕----
    logic                        w_pkt_enc_start;
    logic                        w_pkt_enc_rej;
    logic                        w_in_enc_accept;
    logic [PKT_LEN_W-1:0]        w_enc_beat_bytes;
    logic                        w_err_len_enc;
    logic                        w_err_up_enc;

    assign w_skid_enc_push = i_s_axis_enc_tvalid && w_skid_enc_in_ready;
    assign w_skid_enc_in_ready = (w_skid_enc_cnt < $bits(w_skid_enc_cnt)'(SKID_DEPTH))
                                 || w_skid_enc_pop;
    assign w_skid_enc_out_valid = (w_skid_enc_cnt != '0);
    assign w_skid_enc_out = w_skid_enc_beat[w_skid_enc_rd_ptr];
    assign w_fifo_enc_in_ready = (w_fifo_enc_cnt < $bits(w_fifo_enc_cnt)'(IN_FIFO_DEPTH));
    assign w_skid_enc_pop = w_skid_enc_out_valid && w_fifo_enc_in_ready;
    assign w_fifo_enc_out = w_fifo_enc_beat[w_fifo_enc_rd_ptr];
    assign w_fifo_enc_out_valid = (w_fifo_enc_cnt != '0);
    assign o_s_axis_enc_tready = w_skid_enc_in_ready;

    // FIFO 出口侧：非旁路拍→M6 核；旁路拍→存转入口旁路支路（段 2 接 w_byp_enc_ready）
    // 次生②返工：byp 判定移至 pop 侧 SOP 拍（与 M6 SOP 接纳拍同拍、同源 i_byp_enc
    // =o_bypass=w_j_byp 纯配置值），随包锁存 w_out_enc_byp_r；废除 push 侧
    // BEAT_BYP_LSB 滞后读点（FIFO 字内该段保留不消费）
    wire w_fifo_enc_sop    = w_fifo_enc_out_valid &&
                             w_fifo_enc_out[BEAT_USER_LSB + TUSER_SOP_LSB];
    wire w_out_enc_byp_eff = w_fifo_enc_sop ? i_byp_enc : w_out_enc_byp_r;
    assign w_fifo_enc_pop = w_fifo_enc_out_valid &&
                            (w_out_enc_byp_eff ? w_byp_enc_ready
                                               : i_core_enc_tready);

    // M6 口径块流（tuser 原样透传；sop 拍采样〔ICD §3〕；36b 字节计数=本拍累计）
    assign o_core_enc_tdata        = w_fifo_enc_out[BEAT_DATA_LSB +: DATA_W];
    assign o_core_enc_tkeep        = w_fifo_enc_out[BEAT_KEEP_LSB +: DATA_W/8];
    assign o_core_enc_tstrb        = w_fifo_enc_out[BEAT_STRB_LSB +: DATA_W/8];
    assign o_core_enc_tuser        = w_fifo_enc_out[BEAT_USER_LSB +: TUSER_W];
    assign o_core_enc_tlast        = w_fifo_enc_out[BEAT_LAST_LSB];
    assign o_core_enc_sop          = w_fifo_enc_out_valid &&
                                     w_fifo_enc_out[BEAT_USER_LSB + TUSER_SOP_LSB];
    assign o_core_enc_pkt_byte_cnt = w_fifo_enc_out[BEAT_CNT_LSB +: PKT_LEN_W];
    assign o_core_enc_valid        = w_fifo_enc_out_valid &&
                                     !w_out_enc_byp_eff;

    assign w_pkt_enc_start = (w_in_enc_state == ST_IN_IDLE) && w_skid_enc_pop;
    assign w_pkt_enc_rej   = w_pkt_enc_start &&
                             ((w_skid_enc_out[BEAT_USER_LSB+TUSER_PKT_LEN_LSB +: PKT_LEN_W] > MAX_PKT_LEN) ||
                              (w_skid_enc_out[BEAT_USER_LSB+TUSER_ERR_LSB]));
    assign w_in_enc_accept = w_skid_enc_pop && (w_in_enc_state != ST_IN_REJ) && !w_pkt_enc_rej;
    assign w_enc_beat_bytes = f_keep_bytes(w_skid_enc_out[BEAT_KEEP_LSB +: DATA_W/8]);

    // 入口报错：err 双重报错〔D-8 R-5：err（E6）+E1〕；超限仅 E1
    assign w_err_len_enc = w_pkt_enc_rej &&
                           ((w_skid_enc_out[BEAT_USER_LSB+TUSER_PKT_LEN_LSB +: PKT_LEN_W] > MAX_PKT_LEN) ||
                            (w_skid_enc_out[BEAT_USER_LSB+TUSER_ERR_LSB]));
    assign w_err_up_enc  = w_pkt_enc_rej && w_skid_enc_out[BEAT_USER_LSB+TUSER_ERR_LSB];

    // ENC 输入侧时序：skid 队列 + 弹性 FIFO + 入口 FSM + 36b 字节计数
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_in_enc_state    <= ST_IN_IDLE;
            w_skid_enc_cnt    <= '0;
            w_skid_enc_rd_ptr <= 1'b0;
            w_skid_enc_wr_ptr <= 1'b0;
            w_fifo_enc_rd_ptr <= '0;
            w_fifo_enc_wr_ptr <= '0;
            w_fifo_enc_cnt    <= '0;
            w_in_enc_byte_cnt <= '0;
            w_in_enc_byp      <= 1'b0;
            w_out_enc_byp_r   <= 1'b0;
            for (int idx = 0; idx < SKID_DEPTH; idx = idx + 1) begin
                w_skid_enc_beat[idx] <= '0;
            end
            for (int idx = 0; idx < IN_FIFO_DEPTH; idx = idx + 1) begin
                w_fifo_enc_beat[idx] <= '0;
            end
        end
        else if (i_soft_rst) begin
            // C4 软复位：清 skid/FIFO/指针/计数（在途数据不出〔R3.4〕）
            w_in_enc_state    <= ST_IN_IDLE;
            w_skid_enc_cnt    <= '0;
            w_skid_enc_rd_ptr <= 1'b0;
            w_skid_enc_wr_ptr <= 1'b0;
            w_fifo_enc_rd_ptr <= '0;
            w_fifo_enc_wr_ptr <= '0;
            w_fifo_enc_cnt    <= '0;
            w_in_enc_byte_cnt <= '0;
            w_in_enc_byp      <= 1'b0;
            w_out_enc_byp_r   <= 1'b0;
        end
        else begin
            // ---- skid 队列（1b 指针环形 2 深；进出同拍不丢）----
            if (w_skid_enc_push) begin
                w_skid_enc_beat[w_skid_enc_wr_ptr] <= {i_s_axis_enc_tlast,
                                                       i_s_axis_enc_tuser,
                                                       i_s_axis_enc_tstrb,
                                                       i_s_axis_enc_tkeep,
                                                       i_s_axis_enc_tdata};
                w_skid_enc_wr_ptr <= w_skid_enc_wr_ptr + 1'b1;
            end
            if (w_skid_enc_pop) begin
                w_skid_enc_rd_ptr <= w_skid_enc_rd_ptr + 1'b1;
            end
            case ({w_skid_enc_push, w_skid_enc_pop})
                2'b10:   w_skid_enc_cnt <= w_skid_enc_cnt + 2'd1;
                2'b01:   w_skid_enc_cnt <= w_skid_enc_cnt - 2'd1;
                default: w_skid_enc_cnt <= w_skid_enc_cnt;
            endcase

            // ---- 弹性 FIFO 写侧（拒包拍不入 FIFO〔微架构 M7 异常路径〕；
            //      附加段=本拍累计字节数+旁路标记，随拍流转）----
            if (w_in_enc_accept) begin
                w_fifo_enc_beat[w_fifo_enc_wr_ptr] <= {
                    (w_pkt_enc_start ? w_enc_beat_bytes :
                                       (w_in_enc_byte_cnt + w_enc_beat_bytes)),
                    (w_pkt_enc_start ? i_byp_enc : w_in_enc_byp),
                    w_skid_enc_out};
                w_fifo_enc_wr_ptr <= w_fifo_enc_wr_ptr + $bits(w_fifo_enc_wr_ptr)'(1);
            end
            if (w_in_enc_accept && w_fifo_enc_pop) begin
                w_fifo_enc_cnt <= w_fifo_enc_cnt;
            end
            else if (w_in_enc_accept) begin
                w_fifo_enc_cnt <= w_fifo_enc_cnt + $bits(w_fifo_enc_cnt)'(1);
            end
            else if (w_fifo_enc_pop) begin
                w_fifo_enc_cnt <= w_fifo_enc_cnt - $bits(w_fifo_enc_cnt)'(1);
            end

            // ---- FIFO 读指针 ----
            if (w_fifo_enc_pop) begin
                w_fifo_enc_rd_ptr <= w_fifo_enc_rd_ptr + $bits(w_fifo_enc_rd_ptr)'(1);
            end

            // 次生②返工：pop 侧 byp 随包锁存（SOP pop 拍采样配置源，非 SOP 拍沿用）
            if (w_fifo_enc_pop && w_fifo_enc_sop) begin
                w_out_enc_byp_r <= i_byp_enc;
            end

            // ---- 入口 FSM + TUSER 解析 + 36b 字节计数 ----
            case (w_in_enc_state)
                ST_IN_IDLE: begin
                    if (w_skid_enc_pop) begin
                        // SOP 拍采样 TUSER〔ICD §3：非 SOP 拍不采样〕
                        w_in_enc_byp <= i_byp_enc;   // 旁路包边界生效〔②-8〕
                        if (w_pkt_enc_rej) begin
                            // 入口拒包：吞掉至 TLAST、不入库不输出
                            w_in_enc_state    <= ST_IN_REJ;
                            w_in_enc_byte_cnt <= '0;
                        end
                        else begin
                            w_in_enc_state    <= ST_IN_DATA;
                            w_in_enc_byte_cnt <= w_enc_beat_bytes;
                        end
                    end
                end

                ST_IN_DATA: begin
                    if (w_skid_enc_pop) begin
                        if (w_skid_enc_out[BEAT_LAST_LSB]) begin
                            w_in_enc_state    <= ST_IN_IDLE;
                            w_in_enc_byte_cnt <= '0;
                        end
                        else begin
                            // 实际字节累计（供 M6 i_pkt_byte_cnt 与描述符字节数）
                            w_in_enc_byte_cnt <= w_in_enc_byte_cnt + w_enc_beat_bytes;
                        end
                    end
                end

                ST_IN_REJ: begin
                    // 拒包吞掉：skid 消费但不入 FIFO，至 TLAST 回空闲
                    if (w_skid_enc_pop && w_skid_enc_out[BEAT_LAST_LSB]) begin
                        w_in_enc_state    <= ST_IN_IDLE;
                        w_in_enc_byte_cnt <= '0;
                    end
                end

                default: begin
                    w_in_enc_state <= ST_IN_IDLE;
                end
            endcase
        end
    end

    // =========================================================================
    // 段 1：输入侧 DEC —— skid(2) → 弹性 FIFO(8) → 入口检查/拒包/字节计数（同构）
    // =========================================================================
    logic                        w_skid_dec_push;
    logic                        w_skid_dec_pop;
    logic                        w_skid_dec_rd_ptr;
    logic                        w_skid_dec_wr_ptr;
    logic                        w_skid_dec_out_valid;
    logic [SKID_BEAT_W-1:0]      w_skid_dec_out;
    logic                        w_skid_dec_in_ready;
    logic                        w_fifo_dec_in_ready;
    logic                        w_pkt_dec_start;
    logic                        w_pkt_dec_rej;
    logic                        w_in_dec_accept;
    logic [PKT_LEN_W-1:0]        w_dec_beat_bytes;
    logic                        w_err_len_dec;
    logic                        w_err_up_dec;

    assign w_skid_dec_push = i_s_axis_dec_tvalid && w_skid_dec_in_ready;
    assign w_skid_dec_in_ready = (w_skid_dec_cnt < $bits(w_skid_dec_cnt)'(SKID_DEPTH))
                                 || w_skid_dec_pop;
    assign w_skid_dec_out_valid = (w_skid_dec_cnt != '0);
    assign w_skid_dec_out = w_skid_dec_beat[w_skid_dec_rd_ptr];
    assign w_fifo_dec_in_ready = (w_fifo_dec_cnt < $bits(w_fifo_dec_cnt)'(IN_FIFO_DEPTH));
    assign w_skid_dec_pop = w_skid_dec_out_valid && w_fifo_dec_in_ready;
    assign w_fifo_dec_out = w_fifo_dec_beat[w_fifo_dec_rd_ptr];
    assign w_fifo_dec_out_valid = (w_fifo_dec_cnt != '0);
    assign o_s_axis_dec_tready = w_skid_dec_in_ready;

    // 次生②返工：DEC 同构——byp 判定移至 pop 侧 SOP 拍，随包锁存 w_out_dec_byp_r
    wire w_fifo_dec_sop    = w_fifo_dec_out_valid &&
                             w_fifo_dec_out[BEAT_USER_LSB + TUSER_SOP_LSB];
    wire w_out_dec_byp_eff = w_fifo_dec_sop ? i_byp_dec : w_out_dec_byp_r;
    assign w_fifo_dec_pop = w_fifo_dec_out_valid &&
                            (w_out_dec_byp_eff ? w_byp_dec_ready
                                               : i_core_dec_tready);

    assign o_core_dec_tdata        = w_fifo_dec_out[BEAT_DATA_LSB +: DATA_W];
    assign o_core_dec_tkeep        = w_fifo_dec_out[BEAT_KEEP_LSB +: DATA_W/8];
    assign o_core_dec_tstrb        = w_fifo_dec_out[BEAT_STRB_LSB +: DATA_W/8];
    assign o_core_dec_tuser        = w_fifo_dec_out[BEAT_USER_LSB +: TUSER_W];
    assign o_core_dec_tlast        = w_fifo_dec_out[BEAT_LAST_LSB];
    assign o_core_dec_sop          = w_fifo_dec_out_valid &&
                                     w_fifo_dec_out[BEAT_USER_LSB + TUSER_SOP_LSB];
    assign o_core_dec_pkt_byte_cnt = w_fifo_dec_out[BEAT_CNT_LSB +: PKT_LEN_W];
    assign o_core_dec_valid        = w_fifo_dec_out_valid &&
                                     !w_out_dec_byp_eff;

    assign w_pkt_dec_start = (w_in_dec_state == ST_IN_IDLE) && w_skid_dec_pop;
    assign w_pkt_dec_rej   = w_pkt_dec_start &&
                             ((w_skid_dec_out[BEAT_USER_LSB+TUSER_PKT_LEN_LSB +: PKT_LEN_W] > MAX_PKT_LEN) ||
                              (w_skid_dec_out[BEAT_USER_LSB+TUSER_ERR_LSB]));
    assign w_in_dec_accept = w_skid_dec_pop && (w_in_dec_state != ST_IN_REJ) && !w_pkt_dec_rej;
    assign w_dec_beat_bytes = f_keep_bytes(w_skid_dec_out[BEAT_KEEP_LSB +: DATA_W/8]);

    assign w_err_len_dec = w_pkt_dec_rej &&
                           ((w_skid_dec_out[BEAT_USER_LSB+TUSER_PKT_LEN_LSB +: PKT_LEN_W] > MAX_PKT_LEN) ||
                            (w_skid_dec_out[BEAT_USER_LSB+TUSER_ERR_LSB]));
    assign w_err_up_dec  = w_pkt_dec_rej && w_skid_dec_out[BEAT_USER_LSB+TUSER_ERR_LSB];

    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_in_dec_state    <= ST_IN_IDLE;
            w_skid_dec_cnt    <= '0;
            w_skid_dec_rd_ptr <= 1'b0;
            w_skid_dec_wr_ptr <= 1'b0;
            w_fifo_dec_rd_ptr <= '0;
            w_fifo_dec_wr_ptr <= '0;
            w_fifo_dec_cnt    <= '0;
            w_in_dec_byte_cnt <= '0;
            w_in_dec_byp      <= 1'b0;
            w_out_dec_byp_r   <= 1'b0;
            for (int idx = 0; idx < SKID_DEPTH; idx = idx + 1) begin
                w_skid_dec_beat[idx] <= '0;
            end
            for (int idx = 0; idx < IN_FIFO_DEPTH; idx = idx + 1) begin
                w_fifo_dec_beat[idx] <= '0;
            end
        end
        else if (i_soft_rst) begin
            w_in_dec_state    <= ST_IN_IDLE;
            w_skid_dec_cnt    <= '0;
            w_skid_dec_rd_ptr <= 1'b0;
            w_skid_dec_wr_ptr <= 1'b0;
            w_fifo_dec_rd_ptr <= '0;
            w_fifo_dec_wr_ptr <= '0;
            w_fifo_dec_cnt    <= '0;
            w_in_dec_byte_cnt <= '0;
            w_in_dec_byp      <= 1'b0;
            w_out_dec_byp_r   <= 1'b0;
        end
        else begin
            // ---- skid 队列（1b 指针环形 2 深；进出同拍不丢）----
            if (w_skid_dec_push) begin
                w_skid_dec_beat[w_skid_dec_wr_ptr] <= {i_s_axis_dec_tlast,
                                                       i_s_axis_dec_tuser,
                                                       i_s_axis_dec_tstrb,
                                                       i_s_axis_dec_tkeep,
                                                       i_s_axis_dec_tdata};
                w_skid_dec_wr_ptr <= w_skid_dec_wr_ptr + 1'b1;
            end
            if (w_skid_dec_pop) begin
                w_skid_dec_rd_ptr <= w_skid_dec_rd_ptr + 1'b1;
            end
            case ({w_skid_dec_push, w_skid_dec_pop})
                2'b10:   w_skid_dec_cnt <= w_skid_dec_cnt + 2'd1;
                2'b01:   w_skid_dec_cnt <= w_skid_dec_cnt - 2'd1;
                default: w_skid_dec_cnt <= w_skid_dec_cnt;
            endcase

            // ---- 弹性 FIFO 写侧 ----
            if (w_in_dec_accept) begin
                w_fifo_dec_beat[w_fifo_dec_wr_ptr] <= {
                    (w_pkt_dec_start ? w_dec_beat_bytes :
                                       (w_in_dec_byte_cnt + w_dec_beat_bytes)),
                    (w_pkt_dec_start ? i_byp_dec : w_in_dec_byp),
                    w_skid_dec_out};
                w_fifo_dec_wr_ptr <= w_fifo_dec_wr_ptr + $bits(w_fifo_dec_wr_ptr)'(1);
            end
            if (w_in_dec_accept && w_fifo_dec_pop) begin
                w_fifo_dec_cnt <= w_fifo_dec_cnt;
            end
            else if (w_in_dec_accept) begin
                w_fifo_dec_cnt <= w_fifo_dec_cnt + $bits(w_fifo_dec_cnt)'(1);
            end
            else if (w_fifo_dec_pop) begin
                w_fifo_dec_cnt <= w_fifo_dec_cnt - $bits(w_fifo_dec_cnt)'(1);
            end

            if (w_fifo_dec_pop) begin
                w_fifo_dec_rd_ptr <= w_fifo_dec_rd_ptr + $bits(w_fifo_dec_rd_ptr)'(1);
            end

            // 次生②返工：pop 侧 byp 随包锁存（SOP pop 拍采样配置源，非 SOP 拍沿用）
            if (w_fifo_dec_pop && w_fifo_dec_sop) begin
                w_out_dec_byp_r <= i_byp_dec;
            end

            // ---- 入口 FSM + TUSER 解析 + 36b 字节计数 ----
            case (w_in_dec_state)
                ST_IN_IDLE: begin
                    if (w_skid_dec_pop) begin
                        w_in_dec_byp <= i_byp_dec;
                        if (w_pkt_dec_rej) begin
                            w_in_dec_state    <= ST_IN_REJ;
                            w_in_dec_byte_cnt <= '0;
                        end
                        else begin
                            w_in_dec_state    <= ST_IN_DATA;
                            w_in_dec_byte_cnt <= w_dec_beat_bytes;
                        end
                    end
                end

                ST_IN_DATA: begin
                    if (w_skid_dec_pop) begin
                        if (w_skid_dec_out[BEAT_LAST_LSB]) begin
                            w_in_dec_state    <= ST_IN_IDLE;
                            w_in_dec_byte_cnt <= '0;
                        end
                        else begin
                            w_in_dec_byte_cnt <= w_in_dec_byte_cnt + w_dec_beat_bytes;
                        end
                    end
                end

                ST_IN_REJ: begin
                    if (w_skid_dec_pop && w_skid_dec_out[BEAT_LAST_LSB]) begin
                        w_in_dec_state    <= ST_IN_IDLE;
                        w_in_dec_byte_cnt <= '0;
                    end
                end

                default: begin
                    w_in_dec_state <= ST_IN_IDLE;
                end
            endcase
        end
    end

    // =========================================================================
    // 段 2：输出侧存转缓冲（64KB/方向×2）+ 旁路 2:1 选通 + Tag FIFO
    //   写侧/读侧各一 FSM（ST_OUT_* 同常量）经双口 RAM 并发〔微架构 M7〕
    // =========================================================================
    localparam int BUF_WORDS = 1 << BUF_AW;

    // ---- 描述符位域（ENC：{tag,byp,concl,sid,字节数,字数,起址}；
    //      字数=写入拍数（11b，交付拍数权威值）；字节数供尾拍掩码/TUSER）----
    localparam int DESC_START_LSB = 0;
    localparam int DESC_WORDS_LSB = BUF_AW;
    localparam int DESC_CNT_LSB   = BUF_AW + (BUF_AW + 1);
    localparam int DESC_SID_LSB   = DESC_CNT_LSB + PKT_LEN_W;
    localparam int DESC_CONCL_LSB = DESC_SID_LSB + SID_W;
    localparam int DESC_BYP_LSB   = DESC_CONCL_LSB + 1;
    localparam int DESC_TAG_LSB   = DESC_BYP_LSB + 1;

    // =========================================================================
    // ENC 输出侧
    // =========================================================================
    // ---- 数据 RAM（512b×1024 深=64KB，双口行为级推断 BRAM〔②-13 禁原语〕；
    //      内容不复位，指针归零逻辑清空〔R3.4〕）----
    logic [DATA_W-1:0]           w_buf_enc_ram [BUF_WORDS];
    logic [BUF_AW:0]             w_buf_enc_wr_ext;   // 11b 扩展写指针（单调）
    logic [BUF_AW:0]             w_buf_enc_rd_ext;   // 11b 扩展读指针
    logic [BUF_AW-1:0]           w_buf_enc_start;    // 当前写包起址（首拍锁存）
    logic [BUF_AW:0]             w_buf_enc_used;     // 占用字数 = wr_ext - rd_ext
    logic [PKT_LEN_W-1:0]        w_wr_enc_byte_cnt;
    logic [BUF_AW:0]             w_wr_enc_words_cnt;
    logic [1:0]                  w_wr_enc_owner;     // 包级互斥：0=空 1=core 2=byp

    // ---- 包描述符 FIFO（深 16〔微架构 M7 缓冲③（估算）〕）----
    logic [DESC_ENC_W-1:0]       w_desc_enc_fifo [DESC_DEPTH];
    logic [$clog2(DESC_DEPTH)-1:0]   w_desc_enc_rd_ptr;
    logic [$clog2(DESC_DEPTH)-1:0]   w_desc_enc_wr_ptr;
    logic [$clog2(DESC_DEPTH+1)-1:0] w_desc_enc_cnt;
    logic [DESC_ENC_W-1:0]       w_desc_enc_head;
    logic                        w_desc_enc_push;
    logic                        w_desc_enc_pop;

    // ---- 描述符锁存寄存（TLAST 拍 → ST_OUT_CHECK 登记）----
    logic [BUF_AW-1:0]           w_desc_enc_start_r;
    logic [BUF_AW:0]             w_desc_enc_words_r;
    logic [PKT_LEN_W-1:0]        w_desc_enc_cnt_r;
    logic [SID_W-1:0]            w_desc_enc_sid_r;
    logic                        w_desc_enc_concl_r;
    logic                        w_desc_enc_byp_r;
    logic [TAG_W-1:0]            w_desc_enc_tag_r;

    // ---- 写侧仲裁（旁路 2:1 入口选通；保包序：旁路等 core 在途包=0）----
    logic                        w_res_enc_grant;
    logic                        w_byp_enc_grant;
    logic                        w_wr_enc_accept;
    logic [DATA_W-1:0]           w_wr_enc_data;
    logic [DATA_W/8-1:0]         w_wr_enc_keep;
    logic                        w_wr_enc_last;
    logic                        w_wr_enc_byp;
    logic                        w_wr_enc_concl;
    logic [TAG_W-1:0]            w_wr_enc_tag;
    logic [SID_W-1:0]            w_wr_enc_sid;
    logic [PKT_LEN_W-1:0]        w_wr_enc_beat_bytes;
    logic [IN_FIFO_DEPTH:0]      w_inflight_enc;     // 已进核未写完的 GCM 包数
    logic                        w_res_enc_pkt_done; // core 流 TLAST 握手

    // ---- 读侧（DRAIN/DISCARD + 输出寄存 + M_AXIS）----
    logic [BUF_AW:0]             w_rd_enc_left;      // 剩余待发拍数
    logic [BUF_AW-1:0]           w_rd_enc_addr;
    logic [PKT_LEN_W-1:0]        w_rd_enc_byte_cnt;
    logic [SID_W-1:0]            w_rd_enc_sid;
    logic                        w_rd_enc_sop_pend;
    logic                        w_rd_enc_issue;
    logic                        w_rd_enc_deq;
    logic                        w_rd_enc_discard;
    logic [BUF_AW:0]             w_rd_enc_words;
    logic [DATA_W-1:0]           w_m_axis_enc_data;
    logic [DATA_W/8-1:0]         w_m_axis_enc_keep;
    logic [TUSER_W-1:0]          w_m_axis_enc_user;
    logic                        w_m_axis_enc_valid;
    logic                        w_m_axis_enc_last;

    // ---- ENC Tag 输出 FIFO（深 4〔微架构 M7 缓冲④〕）----
    logic [TAG_W+SID_W-1:0]      w_tag_enc_fifo [TAG_FIFO_DEPTH_ENC];
    logic [$clog2(TAG_FIFO_DEPTH_ENC)-1:0]   w_tag_enc_rd_ptr;
    logic [$clog2(TAG_FIFO_DEPTH_ENC)-1:0]   w_tag_enc_wr_ptr;
    logic [$clog2(TAG_FIFO_DEPTH_ENC+1)-1:0] w_tag_enc_cnt;
    logic                        w_tag_enc_push;

    // ---- 尾拍字节掩码（byte_cnt 残量 → TKEEP）----
    function automatic logic [DATA_W/8-1:0] f_tail_keep(
        input logic [5:0] bytes6
    );
        if (bytes6 == 6'd0) begin
            return {(DATA_W/8){1'b1}};
        end
        else begin
            return ((DATA_W/8)'(1) << bytes6) - (DATA_W/8)'(1);
        end
    endfunction

    // ---- 写侧组合：2:1 入口选通 + 互斥仲裁 ----
    // DEF-2026-12-09-3②：CHECK 拍可登记 1 拍包（在途 push 于本拍），满判据须计入防 desc 溢出
    wire w_desc_enc_room = ((w_desc_enc_cnt + $bits(w_desc_enc_cnt)'(w_out_enc_wr_state == ST_OUT_CHECK))
                            < $bits(w_desc_enc_cnt)'(DESC_DEPTH));
    assign w_buf_enc_used = w_buf_enc_wr_ext - w_buf_enc_rd_ext;
    assign w_res_enc_pkt_done = i_res_enc_valid && i_res_enc_tlast && w_res_enc_grant;
    assign w_res_enc_grant = i_res_enc_valid &&
                             (w_wr_enc_owner != 2'd2) && (w_buf_enc_used != (BUF_AW+1)'(BUF_WORDS)) &&
                             (!i_res_enc_tlast || w_desc_enc_room);
    assign w_byp_enc_grant = w_fifo_enc_out_valid && w_out_enc_byp_eff &&
                             (w_wr_enc_owner != 2'd1) &&
                             ((w_wr_enc_owner == 2'd2) || (w_inflight_enc == '0)) &&
                             (w_buf_enc_used != (BUF_AW+1)'(BUF_WORDS)) &&
                             (!w_fifo_enc_out[BEAT_LAST_LSB] || w_desc_enc_room) &&
                             !(i_res_enc_valid && (w_wr_enc_owner == 2'd0));
    assign w_wr_enc_accept   = w_res_enc_grant || w_byp_enc_grant;
    assign w_wr_enc_data     = w_res_enc_grant ? i_res_enc_tdata
                                               : w_fifo_enc_out[BEAT_DATA_LSB +: DATA_W];
    assign w_wr_enc_keep     = w_res_enc_grant ? i_res_enc_tkeep
                                               : w_fifo_enc_out[BEAT_KEEP_LSB +: DATA_W/8];
    assign w_wr_enc_last     = w_res_enc_grant ? i_res_enc_tlast
                                               : w_fifo_enc_out[BEAT_LAST_LSB];
    assign w_wr_enc_byp      = w_byp_enc_grant;
    assign w_wr_enc_concl    = w_res_enc_grant ? i_res_enc_concl : 1'b1; // 旁路包恒放行〔②-8〕
    assign w_wr_enc_tag      = w_res_enc_grant ? i_res_enc_tag : {TAG_W{1'b0}};
    assign w_wr_enc_sid      = w_res_enc_grant ? i_res_enc_sid
                                               : w_fifo_enc_out[BEAT_USER_LSB+TUSER_SID_LSB +: SID_W];
    assign w_wr_enc_beat_bytes = f_keep_bytes(w_wr_enc_keep);
    assign o_res_enc_tready  = w_res_enc_grant;
    assign w_byp_enc_ready   = w_byp_enc_grant;

    // ---- 描述符头（组合读）----
    assign w_desc_enc_head = w_desc_enc_fifo[w_desc_enc_rd_ptr];

    // ---- 读侧组合（放行=concl&&!byp；丢弃=其余（含 0 拍包跳过）；
    //      放行包 Tag FIFO 满时等待，不误入丢弃）----
    logic                        w_rd_enc_pass_ok;
    logic                        w_rd_enc_gate_ok;
    assign w_rd_enc_pass_ok = w_desc_enc_head[DESC_CONCL_LSB] ||
                              w_desc_enc_head[DESC_BYP_LSB];  // 旁路包直通放行〔D-2026-12-09-9 次生①：微架构「旁路包经存转包尾交付/原文直出」〕
    assign w_rd_enc_gate_ok = !w_rd_enc_pass_ok || (w_tag_enc_cnt != $bits(w_tag_enc_cnt)'(TAG_FIFO_DEPTH_ENC));
    assign w_rd_enc_deq = (w_out_enc_rd_state == ST_OUT_IDLE) && (w_desc_enc_cnt != '0) &&
                          (w_desc_enc_head[DESC_WORDS_LSB +: (BUF_AW+1)] != '0) &&
                          w_rd_enc_pass_ok && w_rd_enc_gate_ok;
    assign w_rd_enc_discard = (w_out_enc_rd_state == ST_OUT_IDLE) && (w_desc_enc_cnt != '0) &&
                              !((w_desc_enc_head[DESC_WORDS_LSB +: (BUF_AW+1)] != '0) &&
                                w_rd_enc_pass_ok && w_rd_enc_gate_ok);
    assign w_desc_enc_pop = w_rd_enc_deq || w_rd_enc_discard;
    assign w_rd_enc_issue = (w_out_enc_rd_state == ST_OUT_DRAIN) && (w_rd_enc_left != '0) &&
                            (!w_m_axis_enc_valid || i_m_axis_enc_tready);
    assign w_tag_enc_push = w_rd_enc_deq && w_desc_enc_head[DESC_CONCL_LSB] &&
                            !w_desc_enc_head[DESC_BYP_LSB];

    // ---- M_AXIS_ENC 输出寄存（段 2：输出 skid 1 级寄存，valid 不依赖 ready）----
    assign o_m_axis_enc_tdata  = w_m_axis_enc_data;
    assign o_m_axis_enc_tkeep  = w_m_axis_enc_keep;
    assign o_m_axis_enc_tstrb  = w_m_axis_enc_keep;   // 与 tkeep 同值〔ICD §2.2〕
    assign o_m_axis_enc_tuser  = w_m_axis_enc_user;
    assign o_m_axis_enc_tlast  = w_m_axis_enc_last;
    assign o_m_axis_enc_tvalid = w_m_axis_enc_valid;

    // ---- ENC Tag 口（FIFO 出口，valid 不依赖 ready〔U-3〕）----
    assign o_tag_enc_valid = (w_tag_enc_cnt != '0);
    assign o_tag_enc_data  = w_tag_enc_fifo[w_tag_enc_rd_ptr][TAG_W-1:0];
    assign o_tag_enc_sid   = w_tag_enc_fifo[w_tag_enc_rd_ptr][TAG_W+SID_W-1:TAG_W];

    // ---- ENC 写侧时序：RAM 写入 + 指针/计数 + 包级互斥 + 写 FSM ----
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_buf_enc_wr_ext   <= '0;
            w_buf_enc_start    <= '0;
            w_wr_enc_byte_cnt  <= '0;
            w_wr_enc_words_cnt <= '0;
            w_wr_enc_owner     <= 2'd0;
            w_inflight_enc     <= '0;
            w_out_enc_wr_state <= ST_OUT_IDLE;
            w_desc_enc_start_r <= '0;
            w_desc_enc_words_r <= '0;
            w_desc_enc_cnt_r   <= '0;
            w_desc_enc_sid_r   <= '0;
            w_desc_enc_concl_r <= 1'b0;
            w_desc_enc_byp_r   <= 1'b0;
            w_desc_enc_tag_r   <= '0;
        end
        else if (i_soft_rst) begin
            w_buf_enc_wr_ext   <= '0;
            w_wr_enc_byte_cnt  <= '0;
            w_wr_enc_words_cnt <= '0;
            w_wr_enc_owner     <= 2'd0;
            w_inflight_enc     <= '0;
            w_out_enc_wr_state <= ST_OUT_IDLE;
        end
        else begin
            // 在途 GCM 包计数（进核 TLAST − 结果写完；旁路保包序互锁用）
            if (w_fifo_enc_pop && !w_out_enc_byp_eff &&
                w_fifo_enc_out[BEAT_LAST_LSB] && !w_res_enc_pkt_done) begin
                w_inflight_enc <= w_inflight_enc + 1'b1;
            end
            else if (!(w_fifo_enc_pop && !w_out_enc_byp_eff &&
                       w_fifo_enc_out[BEAT_LAST_LSB]) && w_res_enc_pkt_done) begin
                w_inflight_enc <= w_inflight_enc - 1'b1;
            end

            // 包级互斥（旁路 2:1 入口选通，同包独占写口至 TLAST）
            if (w_wr_enc_accept) begin
                if (w_wr_enc_last) begin
                    w_wr_enc_owner <= 2'd0;
                end
                else if (w_res_enc_grant) begin
                    w_wr_enc_owner <= 2'd1;
                end
                else begin
                    w_wr_enc_owner <= 2'd2;
                end
            end

            // RAM 写入 + 写指针/字节/拍计数（双口：写读并发 512b/拍）
            if (w_wr_enc_accept) begin
                w_buf_enc_ram[w_buf_enc_wr_ext[BUF_AW-1:0]] <= w_wr_enc_data;
                w_buf_enc_wr_ext   <= w_buf_enc_wr_ext + 1'b1;
                w_wr_enc_byte_cnt  <= w_wr_enc_byte_cnt + w_wr_enc_beat_bytes;
                w_wr_enc_words_cnt <= w_wr_enc_words_cnt + 1'b1;
            end

            // 写 FSM：ST_OUT_IDLE → ST_OUT_FILL → ST_OUT_CHECK → ST_OUT_IDLE
            // DEF-2026-12-09-3①②：CHECK 拍与 IDLE 同权受理新包首拍（start 随 accept 锁存），
            //   不再吞拍/不泄 byte_cnt·words_cnt（TLAST 拍误并入下一包登记即此空洞）；
            //   ③ words_r 改累计拍数（含 CHECK 拍），不再恒 1
            case (w_out_enc_wr_state)
                ST_OUT_IDLE, ST_OUT_CHECK: begin
                    if (w_wr_enc_accept) begin
                        w_buf_enc_start <= w_buf_enc_wr_ext[BUF_AW-1:0];
                        if (w_wr_enc_last) begin
                            w_out_enc_wr_state <= ST_OUT_CHECK;
                            w_desc_enc_start_r <= w_buf_enc_wr_ext[BUF_AW-1:0];
                            w_desc_enc_words_r <= w_wr_enc_words_cnt + 1'b1;
                            w_desc_enc_cnt_r   <= w_wr_enc_byte_cnt + w_wr_enc_beat_bytes;
                            w_desc_enc_sid_r   <= w_wr_enc_sid;
                            w_desc_enc_concl_r <= w_wr_enc_concl;
                            w_desc_enc_byp_r   <= w_wr_enc_byp;
                            w_desc_enc_tag_r   <= w_wr_enc_tag;
                            w_wr_enc_byte_cnt  <= '0;
                            w_wr_enc_words_cnt <= '0;
                        end
                        else begin
                            w_out_enc_wr_state <= ST_OUT_FILL;
                        end
                    end
                    else begin
                        w_out_enc_wr_state <= ST_OUT_IDLE;  // CHECK 无受理拍即回 IDLE（防重复 push）
                    end
                end

                ST_OUT_FILL: begin
                    if (w_wr_enc_accept && w_wr_enc_last) begin
                        w_out_enc_wr_state <= ST_OUT_CHECK;
                        w_desc_enc_start_r <= w_buf_enc_start;
                        w_desc_enc_words_r <= w_wr_enc_words_cnt + 1'b1;
                        w_desc_enc_cnt_r   <= w_wr_enc_byte_cnt + w_wr_enc_beat_bytes;
                        w_desc_enc_sid_r   <= w_wr_enc_sid;
                        w_desc_enc_concl_r <= w_wr_enc_concl;
                        w_desc_enc_byp_r   <= w_wr_enc_byp;
                        w_desc_enc_tag_r   <= w_wr_enc_tag;
                        w_wr_enc_byte_cnt  <= '0;
                        w_wr_enc_words_cnt <= '0;
                    end
                end

                default: begin
                    w_out_enc_wr_state <= ST_OUT_IDLE;
                end
            endcase
        end
    end

    // ---- ENC 读侧时序：读 FSM（DRAIN/DISCARD）+ BRAM 读口/输出寄存 ----
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_buf_enc_rd_ext   <= '0;
            w_rd_enc_left      <= '0;
            w_rd_enc_addr      <= '0;
            w_rd_enc_byte_cnt  <= '0;
            w_rd_enc_sid       <= '0;
            w_rd_enc_sop_pend  <= 1'b0;
            w_rd_enc_words   <= '0;
            w_out_enc_rd_state <= ST_OUT_IDLE;
            w_m_axis_enc_data     <= '0;
            w_m_axis_enc_keep     <= '0;
            w_m_axis_enc_user     <= '0;
            w_m_axis_enc_valid    <= 1'b0;
            w_m_axis_enc_last     <= 1'b0;
        end
        else if (i_soft_rst) begin
            w_buf_enc_rd_ext   <= '0;
            w_rd_enc_left      <= '0;
            w_out_enc_rd_state <= ST_OUT_IDLE;
            w_m_axis_enc_valid    <= 1'b0;
            w_rd_enc_sop_pend  <= 1'b0;
        end
        else begin
            // BRAM 读口（读使能=issue，输出寄存即 M_AXIS 打拍级；写读并发）
            if (w_rd_enc_issue) begin
                w_m_axis_enc_data  <= w_buf_enc_ram[w_rd_enc_addr];
                w_m_axis_enc_keep  <= (w_rd_enc_left == (BUF_AW+1)'(1)) ?
                                   f_tail_keep(w_rd_enc_byte_cnt[5:0]) :
                                   {(DATA_W/8){1'b1}};
                w_m_axis_enc_last  <= (w_rd_enc_left == (BUF_AW+1)'(1));
                w_m_axis_enc_user  <= w_rd_enc_sop_pend ?
                                   {8'h0, w_rd_enc_byte_cnt, w_rd_enc_sid, 1'b0, 1'b1} :
                                   {TUSER_W{1'b0}};
                w_m_axis_enc_valid <= 1'b1;
                w_rd_enc_sop_pend <= 1'b0;
            end
            else if (i_m_axis_enc_tready) begin
                w_m_axis_enc_valid <= 1'b0;
            end

            if (w_rd_enc_issue) begin
                w_rd_enc_addr    <= w_rd_enc_addr + 1'b1;
                w_rd_enc_left    <= w_rd_enc_left - 1'b1;
                w_buf_enc_rd_ext <= w_buf_enc_rd_ext + 1'b1;
            end

            // 读 FSM：ST_OUT_IDLE → ST_OUT_DRAIN / ST_OUT_DISCARD → IDLE
            case (w_out_enc_rd_state)
                ST_OUT_IDLE: begin
                    if (w_rd_enc_deq) begin
                        w_out_enc_rd_state <= ST_OUT_DRAIN;
                        w_rd_enc_addr      <= w_desc_enc_head[DESC_START_LSB +: BUF_AW];
                        w_rd_enc_left      <= w_desc_enc_head[DESC_WORDS_LSB +: (BUF_AW+1)];
                        w_rd_enc_byte_cnt  <= w_desc_enc_head[DESC_CNT_LSB +: PKT_LEN_W];
                        w_rd_enc_sid       <= w_desc_enc_head[DESC_SID_LSB +: SID_W];
                        w_rd_enc_sop_pend  <= 1'b1;
                    end
                    else if (w_rd_enc_discard) begin
                        w_out_enc_rd_state <= ST_OUT_DISCARD;
                        w_rd_enc_words   <= w_desc_enc_head[DESC_WORDS_LSB +: (BUF_AW+1)];
                    end
                end

                ST_OUT_DRAIN: begin
                    // 包尾交付：末拍 issue 后回空闲
                    if (w_rd_enc_issue && (w_rd_enc_left == (BUF_AW+1)'(1))) begin
                        w_out_enc_rd_state <= ST_OUT_IDLE;
                    end
                end

                ST_OUT_DISCARD: begin
                    // 存转后整包丢弃：读指针跳过整包、0 输出拍〔TC-PKT-2/TC-VER-1〕
                    w_buf_enc_rd_ext   <= w_buf_enc_rd_ext + w_rd_enc_words;
                    w_out_enc_rd_state <= ST_OUT_IDLE;
                end

                default: begin
                    w_out_enc_rd_state <= ST_OUT_IDLE;
                end
            endcase
        end
    end

    // ---- ENC 包描述符 FIFO（深 16，全 FF 行为级）----
    assign w_desc_enc_push = (w_out_enc_wr_state == ST_OUT_CHECK);
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_desc_enc_rd_ptr <= '0;
            w_desc_enc_wr_ptr <= '0;
            w_desc_enc_cnt    <= '0;
        end
        else if (i_soft_rst) begin
            w_desc_enc_rd_ptr <= '0;
            w_desc_enc_wr_ptr <= '0;
            w_desc_enc_cnt    <= '0;
        end
        else begin
            if (w_desc_enc_push) begin
                w_desc_enc_fifo[w_desc_enc_wr_ptr] <= {w_desc_enc_tag_r,
                                                       w_desc_enc_byp_r,
                                                       w_desc_enc_concl_r,
                                                       w_desc_enc_sid_r,
                                                       w_desc_enc_cnt_r,
                                                       w_desc_enc_words_r,
                                                       w_desc_enc_start_r};
                w_desc_enc_wr_ptr <= w_desc_enc_wr_ptr + 1'b1;
            end
            if (w_desc_enc_pop) begin
                w_desc_enc_rd_ptr <= w_desc_enc_rd_ptr + 1'b1;
            end
            if (w_desc_enc_push && !w_desc_enc_pop) begin
                w_desc_enc_cnt <= w_desc_enc_cnt + 1'b1;
            end
            else if (!w_desc_enc_push && w_desc_enc_pop) begin
                w_desc_enc_cnt <= w_desc_enc_cnt - 1'b1;
            end
        end
    end

    // ---- ENC Tag 输出 FIFO（深 4；随描述符出队发射，每包 1 拍〔ICD §2.3〕）----
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_tag_enc_rd_ptr <= '0;
            w_tag_enc_wr_ptr <= '0;
            w_tag_enc_cnt    <= '0;
        end
        else if (i_soft_rst) begin
            w_tag_enc_rd_ptr <= '0;
            w_tag_enc_wr_ptr <= '0;
            w_tag_enc_cnt    <= '0;
        end
        else begin
            if (w_tag_enc_push) begin
                w_tag_enc_fifo[w_tag_enc_wr_ptr] <= {w_desc_enc_head[DESC_SID_LSB +: SID_W],
                                                     w_desc_enc_head[DESC_TAG_LSB +: TAG_W]};
                w_tag_enc_wr_ptr <= w_tag_enc_wr_ptr + 1'b1;
            end
            if (o_tag_enc_valid && i_tag_enc_ready) begin
                w_tag_enc_rd_ptr <= w_tag_enc_rd_ptr + 1'b1;
            end
            if (w_tag_enc_push && !(o_tag_enc_valid && i_tag_enc_ready)) begin
                w_tag_enc_cnt <= w_tag_enc_cnt + 1'b1;
            end
            else if (!w_tag_enc_push && (o_tag_enc_valid && i_tag_enc_ready)) begin
                w_tag_enc_cnt <= w_tag_enc_cnt - 1'b1;
            end
        end
    end

    // =========================================================================
    // 入口报错输出（E1/E6，ENC/DEC 或合并脉冲〔ICD §5 单端口口径〕）
    // =========================================================================
    assign o_err_len_overflow = w_err_len_enc | w_err_len_dec;
    assign o_err_upstream     = w_err_up_enc  | w_err_up_dec;

    // =========================================================================
    // DEC 输出侧（与 ENC 对称；无 Tag 输出，期望 Tag 走 IF-7 FIFO→M6）
    // =========================================================================
    logic [DATA_W-1:0]           w_buf_dec_ram [BUF_WORDS];
    logic [BUF_AW:0]             w_buf_dec_wr_ext;
    logic [BUF_AW:0]             w_buf_dec_rd_ext;
    logic [BUF_AW-1:0]           w_buf_dec_start;
    logic [BUF_AW:0]             w_buf_dec_used;
    logic [PKT_LEN_W-1:0]        w_wr_dec_byte_cnt;
    logic [BUF_AW:0]             w_wr_dec_words_cnt;
    logic [1:0]                  w_wr_dec_owner;
    logic [DESC_DEC_W-1:0]       w_desc_dec_fifo [DESC_DEPTH];
    logic [$clog2(DESC_DEPTH)-1:0]   w_desc_dec_rd_ptr;
    logic [$clog2(DESC_DEPTH)-1:0]   w_desc_dec_wr_ptr;
    logic [$clog2(DESC_DEPTH+1)-1:0] w_desc_dec_cnt;
    logic [DESC_DEC_W-1:0]       w_desc_dec_head;
    logic                        w_desc_dec_push;
    logic                        w_desc_dec_pop;
    logic [BUF_AW-1:0]           w_desc_dec_start_r;
    logic [BUF_AW:0]             w_desc_dec_words_r;
    logic [PKT_LEN_W-1:0]        w_desc_dec_cnt_r;
    logic [SID_W-1:0]            w_desc_dec_sid_r;
    logic                        w_desc_dec_concl_r;
    logic                        w_desc_dec_byp_r;
    logic                        w_res_dec_grant;
    logic                        w_byp_dec_grant;
    logic                        w_wr_dec_accept;
    logic [DATA_W-1:0]           w_wr_dec_data;
    logic [DATA_W/8-1:0]         w_wr_dec_keep;
    logic                        w_wr_dec_last;
    logic                        w_wr_dec_byp;
    logic                        w_wr_dec_concl;
    logic [SID_W-1:0]            w_wr_dec_sid;
    logic [PKT_LEN_W-1:0]        w_wr_dec_beat_bytes;
    logic [IN_FIFO_DEPTH:0]      w_inflight_dec;
    logic                        w_res_dec_pkt_done;
    logic [BUF_AW:0]             w_rd_dec_left;
    logic [BUF_AW-1:0]           w_rd_dec_addr;
    logic [PKT_LEN_W-1:0]        w_rd_dec_byte_cnt;
    logic [SID_W-1:0]            w_rd_dec_sid;
    logic                        w_rd_dec_sop_pend;
    logic                        w_rd_dec_issue;
    logic                        w_rd_dec_deq;
    logic                        w_rd_dec_discard;
    logic                        w_rd_dec_pass_ok;
    logic [BUF_AW:0]             w_rd_dec_words;
    logic [DATA_W-1:0]           w_m_axis_dec_data;
    logic [DATA_W/8-1:0]         w_m_axis_dec_keep;
    logic [TUSER_W-1:0]          w_m_axis_dec_user;
    logic                        w_m_axis_dec_valid;
    logic                        w_m_axis_dec_last;

    // ---- DEC 期望 Tag FIFO（深 8〔微架构 M7 缓冲④〕；早到/迟到均不阻塞）----
    logic [TAG_W+SID_W-1:0]      w_tag_dec_fifo [TAG_FIFO_DEPTH_DEC];
    logic [$clog2(TAG_FIFO_DEPTH_DEC)-1:0]   w_tag_dec_rd_ptr;
    logic [$clog2(TAG_FIFO_DEPTH_DEC)-1:0]   w_tag_dec_wr_ptr;
    logic [$clog2(TAG_FIFO_DEPTH_DEC+1)-1:0] w_tag_dec_cnt;

    // ---- DEC 写侧组合（旁路 2:1 入口选通 + 互斥仲裁）----
    // DEF-2026-12-09-3②：同 ENC，满判据计入 CHECK 拍在途 push
    wire w_desc_dec_room = ((w_desc_dec_cnt + $bits(w_desc_dec_cnt)'(w_out_dec_wr_state == ST_OUT_CHECK))
                            < $bits(w_desc_dec_cnt)'(DESC_DEPTH));
    assign w_buf_dec_used = w_buf_dec_wr_ext - w_buf_dec_rd_ext;
    assign w_res_dec_pkt_done = i_res_dec_valid && i_res_dec_tlast && w_res_dec_grant;
    assign w_res_dec_grant = i_res_dec_valid &&
                             (w_wr_dec_owner != 2'd2) && (w_buf_dec_used != (BUF_AW+1)'(BUF_WORDS)) &&
                             (!i_res_dec_tlast || w_desc_dec_room);
    assign w_byp_dec_grant = w_fifo_dec_out_valid && w_out_dec_byp_eff &&
                             (w_wr_dec_owner != 2'd1) &&
                             ((w_wr_dec_owner == 2'd2) || (w_inflight_dec == '0)) &&
                             (w_buf_dec_used != (BUF_AW+1)'(BUF_WORDS)) &&
                             (!w_fifo_dec_out[BEAT_LAST_LSB] || w_desc_dec_room) &&
                             !(i_res_dec_valid && (w_wr_dec_owner == 2'd0));
    assign w_wr_dec_accept   = w_res_dec_grant || w_byp_dec_grant;
    assign w_wr_dec_data     = w_res_dec_grant ? i_res_dec_tdata
                                               : w_fifo_dec_out[BEAT_DATA_LSB +: DATA_W];
    assign w_wr_dec_keep     = w_res_dec_grant ? i_res_dec_tkeep
                                               : w_fifo_dec_out[BEAT_KEEP_LSB +: DATA_W/8];
    assign w_wr_dec_last     = w_res_dec_grant ? i_res_dec_tlast
                                               : w_fifo_dec_out[BEAT_LAST_LSB];
    assign w_wr_dec_byp      = w_byp_dec_grant;
    assign w_wr_dec_concl    = w_res_dec_grant ? i_res_dec_concl : 1'b1;
    assign w_wr_dec_sid      = w_res_dec_grant ? i_res_dec_sid
                                               : w_fifo_dec_out[BEAT_USER_LSB+TUSER_SID_LSB +: SID_W];
    assign w_wr_dec_beat_bytes = f_keep_bytes(w_wr_dec_keep);
    assign o_res_dec_tready  = w_res_dec_grant;
    assign w_byp_dec_ready   = w_byp_dec_grant;

    assign w_desc_dec_head = w_desc_dec_fifo[w_desc_dec_rd_ptr];
    assign w_rd_dec_pass_ok = w_desc_dec_head[DESC_CONCL_LSB] ||
                              w_desc_dec_head[DESC_BYP_LSB];  // 旁路包直通放行〔D-2026-12-09-9 次生①〕
    assign w_rd_dec_deq = (w_out_dec_rd_state == ST_OUT_IDLE) && (w_desc_dec_cnt != '0) &&
                          (w_desc_dec_head[DESC_WORDS_LSB +: (BUF_AW+1)] != '0) &&
                          w_rd_dec_pass_ok;
    assign w_rd_dec_discard = (w_out_dec_rd_state == ST_OUT_IDLE) && (w_desc_dec_cnt != '0) &&
                              !((w_desc_dec_head[DESC_WORDS_LSB +: (BUF_AW+1)] != '0) &&
                                w_rd_dec_pass_ok);
    assign w_desc_dec_pop = w_rd_dec_deq || w_rd_dec_discard;
    assign w_rd_dec_issue = (w_out_dec_rd_state == ST_OUT_DRAIN) && (w_rd_dec_left != '0) &&
                            (!w_m_axis_dec_valid || i_m_axis_dec_tready);

    // ---- M_AXIS_DEC / Tag 输入口 / 期望 Tag 出口 ----
    assign o_m_axis_dec_tdata  = w_m_axis_dec_data;
    assign o_m_axis_dec_tkeep  = w_m_axis_dec_keep;
    assign o_m_axis_dec_tstrb  = w_m_axis_dec_keep;
    assign o_m_axis_dec_tuser  = w_m_axis_dec_user;
    assign o_m_axis_dec_tlast  = w_m_axis_dec_last;
    assign o_m_axis_dec_tvalid = w_m_axis_dec_valid;
    assign o_tag_dec_ready     = (w_tag_dec_cnt != $bits(w_tag_dec_cnt)'(TAG_FIFO_DEPTH_DEC));
    assign o_exp_tag_dec_valid = (w_tag_dec_cnt != '0);
    assign o_exp_tag_dec_data  = w_tag_dec_fifo[w_tag_dec_rd_ptr][TAG_W-1:0];
    assign o_exp_tag_dec_sid   = w_tag_dec_fifo[w_tag_dec_rd_ptr][TAG_W+SID_W-1:TAG_W];

    // ---- DEC 写侧时序 ----
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_buf_dec_wr_ext   <= '0;
            w_buf_dec_start    <= '0;
            w_wr_dec_byte_cnt  <= '0;
            w_wr_dec_words_cnt <= '0;
            w_wr_dec_owner     <= 2'd0;
            w_inflight_dec     <= '0;
            w_out_dec_wr_state <= ST_OUT_IDLE;
            w_desc_dec_start_r <= '0;
            w_desc_dec_words_r <= '0;
            w_desc_dec_cnt_r   <= '0;
            w_desc_dec_sid_r   <= '0;
            w_desc_dec_concl_r <= 1'b0;
            w_desc_dec_byp_r   <= 1'b0;
        end
        else if (i_soft_rst) begin
            w_buf_dec_wr_ext   <= '0;
            w_wr_dec_byte_cnt  <= '0;
            w_wr_dec_words_cnt <= '0;
            w_wr_dec_owner     <= 2'd0;
            w_inflight_dec     <= '0;
            w_out_dec_wr_state <= ST_OUT_IDLE;
        end
        else begin
            if (w_fifo_dec_pop && !w_out_dec_byp_eff &&
                w_fifo_dec_out[BEAT_LAST_LSB] && !w_res_dec_pkt_done) begin
                w_inflight_dec <= w_inflight_dec + 1'b1;
            end
            else if (!(w_fifo_dec_pop && !w_out_dec_byp_eff &&
                       w_fifo_dec_out[BEAT_LAST_LSB]) && w_res_dec_pkt_done) begin
                w_inflight_dec <= w_inflight_dec - 1'b1;
            end

            if (w_wr_dec_accept) begin
                if (w_wr_dec_last) begin
                    w_wr_dec_owner <= 2'd0;
                end
                else if (w_res_dec_grant) begin
                    w_wr_dec_owner <= 2'd1;
                end
                else begin
                    w_wr_dec_owner <= 2'd2;
                end
            end

            if (w_wr_dec_accept) begin
                w_buf_dec_ram[w_buf_dec_wr_ext[BUF_AW-1:0]] <= w_wr_dec_data;
                w_buf_dec_wr_ext   <= w_buf_dec_wr_ext + 1'b1;
                w_wr_dec_byte_cnt  <= w_wr_dec_byte_cnt + w_wr_dec_beat_bytes;
                w_wr_dec_words_cnt <= w_wr_dec_words_cnt + 1'b1;
            end

            case (w_out_dec_wr_state)
                // DEF-2026-12-09-3①②③：同 ENC——CHECK 拍受理新包首拍/不泄计数/words_r 累计
                ST_OUT_IDLE, ST_OUT_CHECK: begin
                    if (w_wr_dec_accept) begin
                        w_buf_dec_start <= w_buf_dec_wr_ext[BUF_AW-1:0];
                        if (w_wr_dec_last) begin
                            w_out_dec_wr_state <= ST_OUT_CHECK;
                            w_desc_dec_start_r <= w_buf_dec_wr_ext[BUF_AW-1:0];
                            w_desc_dec_words_r <= w_wr_dec_words_cnt + 1'b1;
                            w_desc_dec_cnt_r   <= w_wr_dec_byte_cnt + w_wr_dec_beat_bytes;
                            w_desc_dec_sid_r   <= w_wr_dec_sid;
                            w_desc_dec_concl_r <= w_wr_dec_concl;
                            w_desc_dec_byp_r   <= w_wr_dec_byp;
                            w_wr_dec_byte_cnt  <= '0;
                            w_wr_dec_words_cnt <= '0;
                        end
                        else begin
                            w_out_dec_wr_state <= ST_OUT_FILL;
                        end
                    end
                    else begin
                        w_out_dec_wr_state <= ST_OUT_IDLE;  // CHECK 无受理拍即回 IDLE（防重复 push）
                    end
                end

                ST_OUT_FILL: begin
                    if (w_wr_dec_accept && w_wr_dec_last) begin
                        w_out_dec_wr_state <= ST_OUT_CHECK;
                        w_desc_dec_start_r <= w_buf_dec_start;
                        w_desc_dec_words_r <= w_wr_dec_words_cnt + 1'b1;
                        w_desc_dec_cnt_r   <= w_wr_dec_byte_cnt + w_wr_dec_beat_bytes;
                        w_desc_dec_sid_r   <= w_wr_dec_sid;
                        w_desc_dec_concl_r <= w_wr_dec_concl;
                        w_desc_dec_byp_r   <= w_wr_dec_byp;
                        w_wr_dec_byte_cnt  <= '0;
                        w_wr_dec_words_cnt <= '0;
                    end
                end

                default: begin
                    w_out_dec_wr_state <= ST_OUT_IDLE;
                end
            endcase
        end
    end

    // ---- DEC 读侧时序 ----
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_buf_dec_rd_ext   <= '0;
            w_rd_dec_left      <= '0;
            w_rd_dec_addr      <= '0;
            w_rd_dec_byte_cnt  <= '0;
            w_rd_dec_sid       <= '0;
            w_rd_dec_sop_pend  <= 1'b0;
            w_rd_dec_words   <= '0;
            w_out_dec_rd_state <= ST_OUT_IDLE;
            w_m_axis_dec_data     <= '0;
            w_m_axis_dec_keep     <= '0;
            w_m_axis_dec_user     <= '0;
            w_m_axis_dec_valid    <= 1'b0;
            w_m_axis_dec_last     <= 1'b0;
        end
        else if (i_soft_rst) begin
            w_buf_dec_rd_ext   <= '0;
            w_rd_dec_left      <= '0;
            w_out_dec_rd_state <= ST_OUT_IDLE;
            w_m_axis_dec_valid    <= 1'b0;
            w_rd_dec_sop_pend  <= 1'b0;
        end
        else begin
            if (w_rd_dec_issue) begin
                w_m_axis_dec_data  <= w_buf_dec_ram[w_rd_dec_addr];
                w_m_axis_dec_keep  <= (w_rd_dec_left == (BUF_AW+1)'(1)) ?
                                   f_tail_keep(w_rd_dec_byte_cnt[5:0]) :
                                   {(DATA_W/8){1'b1}};
                w_m_axis_dec_last  <= (w_rd_dec_left == (BUF_AW+1)'(1));
                w_m_axis_dec_user  <= w_rd_dec_sop_pend ?
                                   {8'h0, w_rd_dec_byte_cnt, w_rd_dec_sid, 1'b0, 1'b1} :
                                   {TUSER_W{1'b0}};
                w_m_axis_dec_valid <= 1'b1;
                w_rd_dec_sop_pend <= 1'b0;
            end
            else if (i_m_axis_dec_tready) begin
                w_m_axis_dec_valid <= 1'b0;
            end

            if (w_rd_dec_issue) begin
                w_rd_dec_addr    <= w_rd_dec_addr + 1'b1;
                w_rd_dec_left    <= w_rd_dec_left - 1'b1;
                w_buf_dec_rd_ext <= w_buf_dec_rd_ext + 1'b1;
            end

            case (w_out_dec_rd_state)
                ST_OUT_IDLE: begin
                    if (w_rd_dec_deq) begin
                        w_out_dec_rd_state <= ST_OUT_DRAIN;
                        w_rd_dec_addr      <= w_desc_dec_head[DESC_START_LSB +: BUF_AW];
                        w_rd_dec_left      <= w_desc_dec_head[DESC_WORDS_LSB +: (BUF_AW+1)];
                        w_rd_dec_byte_cnt  <= w_desc_dec_head[DESC_CNT_LSB +: PKT_LEN_W];
                        w_rd_dec_sid       <= w_desc_dec_head[DESC_SID_LSB +: SID_W];
                        w_rd_dec_sop_pend  <= 1'b1;
                    end
                    else if (w_rd_dec_discard) begin
                        w_out_dec_rd_state <= ST_OUT_DISCARD;
                        w_rd_dec_words   <= w_desc_dec_head[DESC_WORDS_LSB +: (BUF_AW+1)];
                    end
                end

                ST_OUT_DRAIN: begin
                    if (w_rd_dec_issue && (w_rd_dec_left == (BUF_AW+1)'(1))) begin
                        w_out_dec_rd_state <= ST_OUT_IDLE;
                    end
                end

                ST_OUT_DISCARD: begin
                    // verify 失败/错误包：0 输出拍〔TC-VER-1 零放宽〕
                    w_buf_dec_rd_ext   <= w_buf_dec_rd_ext + w_rd_dec_words;
                    w_out_dec_rd_state <= ST_OUT_IDLE;
                end

                default: begin
                    w_out_dec_rd_state <= ST_OUT_IDLE;
                end
            endcase
        end
    end

    // ---- DEC 包描述符 FIFO ----
    assign w_desc_dec_push = (w_out_dec_wr_state == ST_OUT_CHECK);
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_desc_dec_rd_ptr <= '0;
            w_desc_dec_wr_ptr <= '0;
            w_desc_dec_cnt    <= '0;
        end
        else if (i_soft_rst) begin
            w_desc_dec_rd_ptr <= '0;
            w_desc_dec_wr_ptr <= '0;
            w_desc_dec_cnt    <= '0;
        end
        else begin
            if (w_desc_dec_push) begin
                w_desc_dec_fifo[w_desc_dec_wr_ptr] <= {w_desc_dec_byp_r,
                                                       w_desc_dec_concl_r,
                                                       w_desc_dec_sid_r,
                                                       w_desc_dec_cnt_r,
                                                       w_desc_dec_words_r,
                                                       w_desc_dec_start_r};
                w_desc_dec_wr_ptr <= w_desc_dec_wr_ptr + 1'b1;
            end
            if (w_desc_dec_pop) begin
                w_desc_dec_rd_ptr <= w_desc_dec_rd_ptr + 1'b1;
            end
            if (w_desc_dec_push && !w_desc_dec_pop) begin
                w_desc_dec_cnt <= w_desc_dec_cnt + 1'b1;
            end
            else if (!w_desc_dec_push && w_desc_dec_pop) begin
                w_desc_dec_cnt <= w_desc_dec_cnt - 1'b1;
            end
        end
    end

    // ---- DEC 期望 Tag FIFO（IF-7 入 → M6 比对；反压不吞数据〔U-3〕）----
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_tag_dec_rd_ptr <= '0;
            w_tag_dec_wr_ptr <= '0;
            w_tag_dec_cnt    <= '0;
        end
        else if (i_soft_rst) begin
            w_tag_dec_rd_ptr <= '0;
            w_tag_dec_wr_ptr <= '0;
            w_tag_dec_cnt    <= '0;
        end
        else begin
            if (i_tag_dec_valid && o_tag_dec_ready) begin
                w_tag_dec_fifo[w_tag_dec_wr_ptr] <= {i_tag_dec_sid, i_tag_dec_data};
                w_tag_dec_wr_ptr <= w_tag_dec_wr_ptr + 1'b1;
            end
            if (o_exp_tag_dec_valid && i_exp_tag_dec_ready) begin
                w_tag_dec_rd_ptr <= w_tag_dec_rd_ptr + 1'b1;
            end
            if ((i_tag_dec_valid && o_tag_dec_ready) &&
                !(o_exp_tag_dec_valid && i_exp_tag_dec_ready)) begin
                w_tag_dec_cnt <= w_tag_dec_cnt + 1'b1;
            end
            else if (!(i_tag_dec_valid && o_tag_dec_ready) &&
                     (o_exp_tag_dec_valid && i_exp_tag_dec_ready)) begin
                w_tag_dec_cnt <= w_tag_dec_cnt - 1'b1;
            end
        end
    end

endmodule : gcm_axis_if
