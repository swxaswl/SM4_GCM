// =============================================================================
// 文件：rtl/sm4_gcm_top/sm4_gcm_top.sv（M1 顶层集成——设计门收口件）
// 模块：sm4_gcm_top（纯结构集成 + 复位派生 + 集成胶合，无状态机〔微架构 §2 M1〕）
// 功能：M2~M10 实例化接线；双工两套数据通路（ENC/DEC）+ 共享 cfg 侧；
//       双时钟域划分（clk_data 200M / clk_cfg 100M，CDC 全在 M9）；
//       异步低有效复位 + 软复位全核（C4，M9 出软复位同步释放，M1 组合）。
// 依据：doc/icd_draft_v0.1.md v0.5（IF-1~IF-10、§2 信号表、§3 TUSER、§5 错误端口、
//       §7 寄存器映射；双工=方案 A 双独立 512b 端口组〔D-2026-12-04-6〕；
//       Tag 口 valid+ready+data〔U-2/U-3〕）；
//       doc/decision_log.md：D-2026-12-07-22 ①（IF-4 Tag 口源=M7 Tag FIFO 出口、
//       ready 反压链完整〔U-3〕；M6 o_tag_* 转 ILA 三源对拍观测，R-M6-2/D-18 对拍
//       验证价值保留）；D-21 遗留③（M7 perf_byte 无生产者口→集成接线
//       提案，不擅改 M7）；doc/naming_dictionary.md v1.8。
// 时钟域：S/M_AXIS、Tag 口、M2~M7/M10 data 侧 = clk_data；S_AXI_LITE、M8、M9 cfg 侧
//       = clk_cfg；跨域连线仅存在于 M9 内部（含 M10 C6 快照回读口，D-20），
//       M1 无绕过 M9 的跨域连线。
// 复位：i_rst_n 异步断言、各域同步释放（释放点 M1 复位树）；软复位经 M9 同步释放后
//       与硬复位组合出 rst_data_n/rst_cfg_n（M9 只接硬复位，避免软复位自锁死）。
// 提案（集成接线提案，报经理/接口评审，不擅改子模块）：
//   P-1 M7 无 o_perf_byte_enc/dec 口 → M1 由 M_AXIS 已交付拍字节增量派生（§D 胶合），
//       建议 M7 补口后删除胶合；
//   P-2 M5 无 o_tag_sid/o_match_sid 口 → i_gh_tag_sid/i_tag_match_sid 用 M6 o_pkt_sid
//       回环（单包串行语义下精确），建议 M5 补口后直连；
//   P-3 M8 无 ERR_FLAG W1C 清零输出 → M6 i_vf_clr 暂接 0（M6 粘滞镜像仅复位/软复位清，
//       ICD 粘滞载体=ERR_FLAG[3] 由 M8 内部 W1C 实现，判据不受影响），建议 M8 补口；
//   P-4 M9 i_busy/i_enc_active/i_dec_active/i_ctx_busy/i_cur_iv_low/i_dbg_last_* /
//       i_dbg_fsm_state 无子模块生产者口 → M1 胶合派生（§D），语义见各行注释；
//       i_dbg_fsm_state 13b(M6)→8b(M9) 编码映射见 §D，ICD 0x48 编码未冻结。
// =============================================================================
module sm4_gcm_top #(
    // ---- 参数化清单〔②-14〕：顶层 parameter 透传 ----
    parameter int DATA_W             = 512,   // 数据通路位宽〔答 3.1〕（ICD 冻结 512；
                                              //   子模块取 sm4_gcm_pkg::DATA_W，改动须整核同步）
    parameter int STREAM_NUM         = 4,     // 流数 N=4〔②-22〕→ M2/M3/M4/M6
    parameter int RK_NUM             = 32,    // SM4 流水级数=轮数〔标准〕→ M2/M3
    parameter int ENC_LAT            = 33,    // M3 流水延迟（捕获 1+轮 32）→ M6
    parameter int BEAT_FIFO_DEPTH    = 8,     // M6 载荷等待 FIFO 深度〔微架构〕→ M6
    parameter int KS_FIFO_DEPTH      = 16,    // M6 keystream 组 FIFO 深度〔微架构〕→ M6
    parameter int MAX_PKT_BYTES      = 65536, // 最大包长 64KB〔D-2026-12-04-8〕→ M6
    parameter int SKID_DEPTH         = 2,     // M7 输入 skid 级数〔微架构 M7 缓冲①〕→ M7
    parameter int IN_FIFO_DEPTH      = 8,     // M7 输入弹性 FIFO 深度〔缓冲②〕→ M7
    parameter int BUF_AW             = 10,    // M7 存转 RAM 地址位宽（1024×64B=64KB〔D-8〕）→ M7
    parameter int DESC_DEPTH         = 16,    // M7 包描述符 FIFO 深度〔缓冲③〕→ M7
    parameter int TAG_FIFO_DEPTH_ENC = 4,     // M7 ENC Tag FIFO〔缓冲④〕→ M7
    parameter int TAG_FIFO_DEPTH_DEC = 8,     // M7 DEC 期望 Tag FIFO〔缓冲④〕→ M7
    parameter int CNT_NUM            = 8      // C6 计数器快照组数 → M9/M10
) (
    // ---- IF-9：时钟〔答 3.1/3.5〕----
    input  logic                    i_clk_data,          // 数据域时钟 200MHz
    input  logic                    i_clk_cfg,           // 配置域时钟 100MHz

    // ---- IF-10：全局复位（异步低有效、同步释放〔答 3.4〕；软复位经寄存器〔②-12〕，内部）----
    input  logic                    i_rst_n,

    // ---- IF-1：S_AXIS_ENC（加密方向输入：明文+AAD 流）〔方案 A 双独立端口组〕----
    input  logic [DATA_W-1:0]       i_s_axis_enc_tdata,
    input  logic [DATA_W/8-1:0]     i_s_axis_enc_tkeep,
    input  logic [DATA_W/8-1:0]     i_s_axis_enc_tstrb,
    input  logic [sm4_gcm_pkg::TUSER_W-1:0] i_s_axis_enc_tuser, // 48b（ICD §3）
    input  logic                    i_s_axis_enc_tlast,
    input  logic                    i_s_axis_enc_tvalid,
    output logic                    o_s_axis_enc_tready,

    // ---- IF-2：S_AXIS_DEC（解密方向输入：密文+AAD 流）----
    input  logic [DATA_W-1:0]       i_s_axis_dec_tdata,
    input  logic [DATA_W/8-1:0]     i_s_axis_dec_tkeep,
    input  logic [DATA_W/8-1:0]     i_s_axis_dec_tstrb,
    input  logic [sm4_gcm_pkg::TUSER_W-1:0] i_s_axis_dec_tuser,
    input  logic                    i_s_axis_dec_tlast,
    input  logic                    i_s_axis_dec_tvalid,
    output logic                    o_s_axis_dec_tready,

    // ---- IF-3：M_AXIS_ENC（加密方向输出：密文流，双向存转包尾交付）----
    output logic [DATA_W-1:0]       o_m_axis_enc_tdata,
    output logic [DATA_W/8-1:0]     o_m_axis_enc_tkeep,
    output logic [DATA_W/8-1:0]     o_m_axis_enc_tstrb,  // 与 tkeep 同值〔ICD §2.2〕
    output logic [sm4_gcm_pkg::TUSER_W-1:0] o_m_axis_enc_tuser,
    output logic                    o_m_axis_enc_tlast,
    output logic                    o_m_axis_enc_tvalid,
    input  logic                    i_m_axis_enc_tready,

    // ---- IF-4：Tag 输出独立端口（ENC，valid+ready+data〔U-3〕；源=M7 Tag FIFO 出口〔D-22〕）----
    output logic                    o_tag_enc_valid,
    output logic [sm4_gcm_pkg::TAG_W-1:0]  o_tag_enc_data,   // 128b ICV
    output logic [sm4_gcm_pkg::SID_W-1:0]  o_tag_enc_sid,
    input  logic                    i_tag_enc_ready,

    // ---- IF-5：M_AXIS_DEC（解密方向输出：明文流；verify 失败不出明文）----
    output logic [DATA_W-1:0]       o_m_axis_dec_tdata,
    output logic [DATA_W/8-1:0]     o_m_axis_dec_tkeep,
    output logic [DATA_W/8-1:0]     o_m_axis_dec_tstrb,
    output logic [sm4_gcm_pkg::TUSER_W-1:0] o_m_axis_dec_tuser,
    output logic                    o_m_axis_dec_tlast,
    output logic                    o_m_axis_dec_tvalid,
    input  logic                    i_m_axis_dec_tready,

    // ---- IF-6 / E4：o_verify_fail（解密方向 Tag 验证失败，高有效单拍脉冲；
    //      粘滞=ERR_FLAG[3] W1C〔ICD §5 统一约定〕）----
    output logic                    o_verify_fail,

    // ---- IF-7：Tag 输入独立端口（DEC 期望 Tag，valid+ready+data〔U-2/U-3〕）----
    input  logic                    i_tag_dec_valid,
    input  logic [sm4_gcm_pkg::TAG_W-1:0]  i_tag_dec_data,
    input  logic [sm4_gcm_pkg::SID_W-1:0]  i_tag_dec_sid,
    output logic                    o_tag_dec_ready,

    // ---- IF-8：S_AXI_LITE（配置/状态/计数器，DATA=32b ADDR=12b〔答 3.3〕）----
    input  logic [sm4_gcm_pkg::CFG_ADDR_W-1:0] s_axi_awaddr,
    input  logic                    s_axi_awvalid,
    output logic                    s_axi_awready,
    input  logic [sm4_gcm_pkg::CFG_DATA_W-1:0] s_axi_wdata,
    input  logic [sm4_gcm_pkg::CFG_DATA_W/8-1:0] s_axi_wstrb,
    input  logic                    s_axi_wvalid,
    output logic                    s_axi_wready,
    output logic [1:0]              s_axi_bresp,
    output logic                    s_axi_bvalid,
    input  logic                    s_axi_bready,
    input  logic [sm4_gcm_pkg::CFG_ADDR_W-1:0] s_axi_araddr,
    input  logic                    s_axi_arvalid,
    output logic                    s_axi_arready,
    output logic [sm4_gcm_pkg::CFG_DATA_W-1:0] s_axi_rdata,
    output logic [1:0]              s_axi_rresp,
    output logic                    s_axi_rvalid,
    input  logic                    s_axi_rready,

    // ---- §5 错误端口组（E1/E2/E3/E5/E7；E4=IF-6；E6 输入侧语义无输出口）----
    output logic                    o_err_len_overflow,  // E1 高有效脉冲
    output logic                    o_err_len_mismatch,  // E2 高有效脉冲
    output logic                    o_err_aad_zero,      // E3 高有效脉冲
    output logic                    o_err_sid_invalid,   // E5 高有效脉冲（N<4 生效）
    output logic                    o_err_any            // E7 聚合脉冲（中断挂接）
);
  import sm4_gcm_pkg::*;   // 全局参数集中〔规则 §3〕（module 显式 parameter 优先于导入名）

  // RK_W 为 M2/M3 模块参数（pkg 未含〔标准〕），M1 透传同源定义
  localparam int RK_W = 32;   // 轮密钥位宽〔标准〕

  // ---- 位宽局部引用（pkg 集中，模块内不再重复定义）----
  // DATA_W(512) TUSER_W(48) TAG_W(128) SID_W(2) PKT_LEN_W(36) BLK_W(128) KEY_W(128)
  // IV_W(96) RK_W(32) CNT32_W(32) CFG_ADDR_W(12) CFG_DATA_W(32)

  // ===========================================================================
  // §A 复位派生（微架构 M1：异步断言、各域同步释放〔答 3.4/②-12〕；释放点 M1）
  //   硬复位：i_rst_n → 各域 2FF 同步释放 → w_rst_hard_{data,cfg}_n；
  //   软复位：M9 o_rst_*_soft_n（C4 同步释放）→ 与硬复位组合出 rst_data_n/rst_cfg_n；
  //   M9 自身只接硬复位（若接组合复位，软复位会把 M9 内部释放同步链自锁，死锁）。
  // ===========================================================================
  logic [1:0] w_rst_sync_data_q, w_rst_sync_cfg_q;

  always_ff @(posedge i_clk_data or negedge i_rst_n) begin
    if (!i_rst_n) w_rst_sync_data_q <= 2'b00;
    else          w_rst_sync_data_q <= {w_rst_sync_data_q[0], 1'b1};
  end

  always_ff @(posedge i_clk_cfg or negedge i_rst_n) begin
    if (!i_rst_n) w_rst_sync_cfg_q <= 2'b00;
    else          w_rst_sync_cfg_q <= {w_rst_sync_cfg_q[0], 1'b1};
  end

  wire w_rst_hard_data_n = w_rst_sync_data_q[1];   // data 域硬复位（同步释放）
  wire w_rst_hard_cfg_n  = w_rst_sync_cfg_q[1];    // cfg 域硬复位（同步释放）

  wire w_soft_data_n;   // M9 o_rst_data_soft_n（C4 软复位，data 域同步释放）
  wire w_soft_cfg_n;    // M9 o_rst_cfg_soft_n（C4 软复位，cfg 域同步释放）

  wire rst_data_n = w_rst_hard_data_n & w_soft_data_n; // → 全部 data 侧模块
  wire rst_cfg_n  = w_rst_hard_cfg_n  & w_soft_cfg_n;  // → M8 / M9 cfg 侧

  // ===========================================================================
  // §B 共享侧网络（M8↔M9 cfg 总线；M9→M2/M4/M6 data 侧配置下发）
  // ===========================================================================
  // -- B1 M8↔M9 cfg 侧（w_cfg_* 命名区分 cfg 域对象）--
  wire                        w_cfg_ctrl_mode;      // M8 o_ctrl_mode  → M9 i_ctrl_mode
  wire                        w_cfg_ctrl_core_en;   // M8 o_ctrl_core_en → M9 i_ctrl_core_en
  wire                        w_cfg_soft_rst_req;   // M8 o_soft_rst_req → M9 i_soft_rst_req
  wire [5:0]                  w_cfg_err_mask;       // M8 o_err_mask   → M9 i_err_mask
  wire                        w_cfg_snap_trig;      // M8 o_snap_trig  → M9 i_snap_trig
  wire [STREAM_NUM-1:0]       w_cfg_key_valid;      // M8 o_key_valid  → M9 i_key_valid
  wire [STREAM_NUM*KEY_W-1:0] w_cfg_key_data;       // M8 o_key_data   → M9 i_key_data
  wire [STREAM_NUM-1:0]       w_cfg_iv_init_valid;  // M8 o_iv_init_valid → M9 i_iv_init_valid
  wire [STREAM_NUM*IV_W-1:0]  w_cfg_iv_init;        // M8 o_iv_init    → M9 i_iv_init
  wire                        w_cfg_busy;           // M9 o_busy       → M8 i_busy
  wire                        w_cfg_enc_active;     // M9 o_enc_active → M8 i_enc_active
  wire                        w_cfg_dec_active;     // M9 o_dec_active → M8 i_dec_active
  wire [STREAM_NUM-1:0]       w_cfg_ctx_busy;       // M9 o_ctx_busy   → M8 i_ctx_busy
  wire [STREAM_NUM*4-1:0]     w_cfg_cur_iv_low;     // M9 o_cur_iv_low → M8 i_cur_iv_low
  wire [SID_W-1:0]            w_cfg_dbg_last_sid;   // M9 → M8 DBG_LAST_SID
  wire [31:0]                 w_cfg_dbg_last_len;   // M9 → M8 DBG_LAST_LEN
  wire [7:0]                  w_cfg_dbg_fsm_state;  // M9 → M8 DBG_FSM_STATE（0x048）
  wire                        w_cfg_enc_pkt_inc;    // M9 o_enc_pkt_inc → M8 i_enc_pkt_inc
  wire                        w_cfg_dec_pkt_inc;    // M9 o_dec_pkt_inc → M8 i_dec_pkt_inc
  wire [5:0]                  w_cfg_err_pulse;      // M9 o_err_pulse  → M8 i_err_pulse
  wire [7:0]                  w_cfg_perf_byte_add;  // M9 o_perf_byte_add → M8 i_perf_byte_add

  // -- B2 M9 data 侧配置下发（共享）--
  wire                        w_ctrl_mode;          // M9 o_ctrl_mode    → M6×2 i_cfg_mode
  wire                        w_ctrl_core_en;       // M9 o_ctrl_core_en → M6×2 i_cfg_core_en
  wire                        w_soft_rst;           // M9 o_soft_rst     → M6×2/M7 i_soft_rst
  wire [SID_W-1:0]            w_key_sid;            // M9 o_key_sid  → M2 i_key_sid
  wire [KEY_W-1:0]            w_key_data;           // M9 o_key_data → M2 i_key_data
  wire                        w_key_wr;             // M9 o_key_wr   → M2 i_key_wr
  wire                        w_key_ack;            // M2 o_key_ack  → M9 i_key_ack
  wire [SID_W-1:0]            w_iv_sid;             // M9 o_iv_sid   → M4×2 i_iv_sid（广播）
  wire [IV_W-1:0]             w_iv_init;            // M9 o_iv_init  → M4×2 i_iv_init（广播）
  wire                        w_iv_wr;              // M9 o_iv_wr    → M4×2 i_iv_wr（广播，每流
                                                    //   IV_RELOAD 双方向同寄存器口径〔ICD §7.2〕）
  wire [5:0]                  w_err_mask;           // M9 o_err_mask → M10 i_err_mask
  wire                        w_cnt_freeze;         // M9 o_cnt_freeze → M10 i_cnt_freeze
  wire [CNT_NUM*CNT32_W-1:0]  w_snap_cnt;           // M9 o_snap_cnt → M10 i_snap_cnt（D-20）
  wire                        w_snap_valid;         // M9 o_snap_valid → M10 i_snap_valid

  // -- B3 M2 轮密钥装载/广播（全核共享 1 套 M2，两方向 M3 广播）--
  wire                        w_rk_load_valid;      // M2 → M3×2 i_rk_load_valid
  wire [SID_W-1:0]            w_rk_load_sid;        // M2 → M3×2 i_rk_load_sid
  wire                        w_rk_load_bank;       // M2 → M3×2 i_rk_load_bank
  wire [4:0]                  w_rk_load_addr;       // M2 → M3×2 i_rk_load_addr
  wire [RK_W-1:0]             w_rk_load_data;       // M2 → M3×2 i_rk_load_data
  wire                        w_sm4_rdy_enc;        // M3(ENC) o_rk_load_ready
  wire                        w_sm4_rdy_dec;        // M3(DEC) o_rk_load_ready
  wire                        w_rk_load_ready;      // = 两 M3 ready 与 → M2 i_rk_load_ready
  wire [STREAM_NUM-1:0]       w_rk_bank_sel;        // M2 → M3×2/M6×2 i_rk_bank_sel
  wire [STREAM_NUM-1:0]       w_rk_valid;           // M2 → M6×2 i_rk_valid（每流 KEY_VALID）
  wire                        w_h_we;               // M2 → M5×2 i_h_we（H 写脉冲）
  wire [BLK_W-1:0]            w_h_wdata;            // M2 → M5×2 i_h_wdata
  wire [SID_W-1:0]            w_h_sid;              // M2 → M5×2 i_h_sid
  wire [STREAM_NUM-1:0]       w_ctx_idle_enc;       // M6(ENC) o_ctx_idle
  wire [STREAM_NUM-1:0]       w_ctx_idle_dec;       // M6(DEC) o_ctx_idle
  wire [STREAM_NUM-1:0]       w_ctx_idle;           // = 双方向与 → M2 i_ctx_idle
  // ===========================================================================
  // §C 双工数据通路网络（ENC/DEC 两套；命名=方向前缀 + 子模块端口词干〔词典 v1.8〕）
  // ===========================================================================
  // -- C1 M7 核心侧分发口 ↔ M6 包控（w_core_{enc,dec}_* 端口同名镜像）--
  wire [DATA_W-1:0]       w_core_enc_tdata,      w_core_dec_tdata;
  wire [DATA_W/8-1:0]     w_core_enc_tkeep,      w_core_dec_tkeep;
  wire [DATA_W/8-1:0]     w_core_enc_tstrb,      w_core_dec_tstrb;
  wire                    w_core_enc_tlast,      w_core_dec_tlast;
  wire [TUSER_W-1:0]      w_core_enc_tuser,      w_core_dec_tuser;
  wire                    w_core_enc_sop,        w_core_dec_sop;
  wire [PKT_LEN_W-1:0]    w_core_enc_pkt_byte_cnt, w_core_dec_pkt_byte_cnt;
  wire                    w_core_enc_valid,      w_core_dec_valid;
  wire                    w_core_enc_tready,     w_core_dec_tready;  // M6 o_blk_tready

  // -- C2 M6 包控 ↔ M4 计数器（w_{dir}_ctr_*）--
  wire                    w_enc_ctr_pkt_start,   w_dec_ctr_pkt_start;
  wire [SID_W-1:0]        w_enc_ctr_pkt_sid,     w_dec_ctr_pkt_sid;
  wire [PKT_LEN_W-1:0]    w_enc_ctr_payload_blocks, w_dec_ctr_payload_blocks;
  wire                    w_enc_ctr_blk_adv,     w_dec_ctr_blk_adv;
  wire                    w_enc_ctr_blk_last,    w_dec_ctr_blk_last;
  wire [BLK_W-1:0]        w_enc_ctr_j0,          w_dec_ctr_j0;
  wire                    w_enc_ctr_j0_valid,    w_dec_ctr_j0_valid;
  wire [4*BLK_W-1:0]      w_enc_ctr_blocks,      w_dec_ctr_blocks;
  wire [3:0]              w_enc_ctr_valid,       w_dec_ctr_valid;
  wire [SID_W-1:0]        w_enc_ctr_sid,         w_dec_ctr_sid;
  wire                    w_enc_ctr_err_len,     w_dec_ctr_err_len;  // M4 E1 兜底

  // -- C3 M6 包控 ↔ M3 SM4 流水（w_{dir}_sm4_* 下行 / w_{dir}_ks_* 回收）--
  wire                    w_enc_sm4_blk_adv,     w_dec_sm4_blk_adv;
  wire [4*BLK_W-1:0]      w_enc_sm4_blk_data,    w_dec_sm4_blk_data;
  wire [3:0]              w_enc_sm4_blk_valid,   w_dec_sm4_blk_valid;
  wire [SID_W-1:0]        w_enc_sm4_sid,         w_dec_sm4_sid;
  wire [BLK_W-1:0]        w_enc_sm4_j0_data,     w_dec_sm4_j0_data;
  wire                    w_enc_sm4_j0_valid,    w_dec_sm4_j0_valid;
  wire [SID_W-1:0]        w_enc_sm4_j0_sid,      w_dec_sm4_j0_sid;
  wire [4*BLK_W-1:0]      w_enc_ks_blocks,       w_dec_ks_blocks;    // M3 o_enc_blocks
  wire [3:0]              w_enc_ks_valid,        w_dec_ks_valid;
  wire [SID_W-1:0]        w_enc_ks_sid,          w_dec_ks_sid;
  wire [BLK_W-1:0]        w_enc_ks_j0,           w_dec_ks_j0;        // M3 o_j0_enc
  wire                    w_enc_ks_j0_valid,     w_dec_ks_j0_valid;
  wire [SID_W-1:0]        w_enc_ks_j0_sid,       w_dec_ks_j0_sid;

  // -- C4 M6 包控 ↔ M5 GHASH（w_{dir}_gh_*；J0 经 M6 转发〔M6 :530〕）--
  wire                    w_enc_gh_blk_adv,      w_dec_gh_blk_adv;
  wire [4*BLK_W-1:0]      w_enc_gh_blk_data,     w_dec_gh_blk_data;
  wire [3:0]              w_enc_gh_blk_valid,    w_dec_gh_blk_valid;
  wire                    w_enc_gh_tlast,        w_dec_gh_tlast;
  wire [TUSER_W-1:0]      w_enc_gh_tuser,        w_dec_gh_tuser;
  wire [BLK_W-1:0]        w_enc_gh_y_init,       w_dec_gh_y_init;
  wire                    w_enc_gh_ready,        w_dec_gh_ready;      // M5 o_blk_ready
  wire [STREAM_NUM-1:0]   w_enc_gh_strm_ready,   w_dec_gh_strm_ready; // M5 流级发射许可〔D-15〕
  wire [BLK_W-1:0]        w_enc_gh_j0_enc,       w_dec_gh_j0_enc;
  wire                    w_enc_gh_j0_valid,     w_dec_gh_j0_valid;
  wire [SID_W-1:0]        w_enc_gh_j0_sid,       w_dec_gh_j0_sid;
  wire [BLK_W-1:0]        w_enc_gh_tag_calc,     w_dec_gh_tag_calc;
  wire                    w_enc_gh_tag_valid,    w_dec_gh_tag_valid;
  wire [1:0]              w_enc_gh_phase,        w_dec_gh_phase;
  wire [BLK_W-1:0]        w_enc_tag_exp,         w_dec_tag_exp;       // M6 o_tag_exp → M5
  wire                    w_enc_tag_exp_valid,   w_dec_tag_exp_valid;
  wire                    w_enc_tag_match,       w_dec_tag_match;     // M5 → M6
  wire                    w_enc_tag_match_valid, w_dec_tag_match_valid;

  // -- C5 M6 结果口 ↔ M7 存转出口（w_{dir}_res_*）--
  wire [DATA_W-1:0]       w_enc_res_tdata,       w_dec_res_tdata;
  wire [DATA_W/8-1:0]     w_enc_res_tkeep,       w_dec_res_tkeep;
  wire                    w_enc_res_tlast,       w_dec_res_tlast;
  wire                    w_enc_res_valid,       w_dec_res_valid;
  wire                    w_enc_res_tready,      w_dec_res_tready;    // M7 o_res_*_tready
  wire                    w_enc_res_concl,       w_dec_res_concl;
  wire [TAG_W-1:0]        w_enc_res_tag;         // ENC：M7 i_res_enc_tag（M7 缓存路径〔D-18〕）
  wire [SID_W-1:0]        w_enc_res_sid,         w_dec_res_sid;

  // -- C6 Tag 出口（IF-4）：源=M7 Tag FIFO 出口〔D-22/U-3〕（o_tag_enc_* 由 u_axis_if
  //      端口直驱，§F6）；M6 o_tag_* 转 ILA 三源对拍观测（§G，R-M6-2）--
  wire                    w_enc_tag_valid;       // M6(ENC) o_tag_* → 对拍观测①〔D-22〕
  wire [TAG_W-1:0]        w_enc_tag_data;
  wire [SID_W-1:0]        w_enc_tag_sid;
  wire                    w_dec_tag_valid;       // M6(DEC) o_tag_*（原 stub）→ 对拍观测〔D-22〕
  wire [TAG_W-1:0]        w_dec_tag_data;
  wire [SID_W-1:0]        w_dec_tag_sid;

  // -- C7 M7 期望 Tag 口（IF-7 → M7 FIFO → M6(DEC)）--
  wire                    w_exp_tag_dec_valid;   // M7 o_exp_tag_dec_valid → M6(DEC) i_exp_tag_valid
  wire [TAG_W-1:0]        w_exp_tag_dec_data;
  wire [SID_W-1:0]        w_exp_tag_dec_sid;
  wire                    w_exp_tag_dec_ready;   // M6(DEC) o_exp_tag_ready → M7

  // -- C8 M6 错误/状态输出（分线进 M10 用）--
  wire                    w_enc_err_len_overflow, w_dec_err_len_overflow; // M6 E1（M4 兜底+零载荷）
  wire                    w_enc_err_len_mismatch, w_dec_err_len_mismatch; // E2
  wire                    w_enc_err_aad_zero,     w_dec_err_aad_zero;     // E3
  wire                    w_enc_verify_fail,      w_dec_verify_fail;      // E4（DEC 生效）
  wire                    w_enc_err_sid_invalid,  w_dec_err_sid_invalid;  // E5
  wire [12:0]             w_enc_dbg_fsm_state;    // M6(ENC) o_dbg_fsm_state（{phase,ST 独热 11b}）
  // -- C9 M7 汇聚错误口（M7 口未分方向，双向注入 M10，同拍合并 1 脉冲〔D-13〕不重复计数）--
  wire                    w_err_len_overflow_m7;  // M7 o_err_len_overflow（入口拒包类）
  wire                    w_err_upstream_m7;      // M7 o_err_upstream（E6）

  // ===========================================================================
  // §D 集成胶合（无状态机；P-1~P-4 接线提案的派生实现，子模块零触碰）
  // ===========================================================================
  // -- D1 字节增量（P-1：M7 无 perf 口，按「M_AXIS 字节增量」语义由已交付拍派生）--
  function automatic logic [7:0] f_keep_bytes(input logic [DATA_W/8-1:0] keep);
    f_keep_bytes = 8'd0;
    for (int k = 0; k < DATA_W/8; k++) if (keep[k]) f_keep_bytes = f_keep_bytes + 8'd1;
  endfunction

  wire [7:0] w_perf_byte_enc = (o_m_axis_enc_tvalid && i_m_axis_enc_tready)
                               ? f_keep_bytes(o_m_axis_enc_tkeep) : 8'd0;
  wire [7:0] w_perf_byte_dec = (o_m_axis_dec_tvalid && i_m_axis_dec_tready)
                               ? f_keep_bytes(o_m_axis_dec_tkeep) : 8'd0;

  // -- D2 完成包事件（res 路 TLAST 交付且 concl=1：M6 o_res_valid/o_res_tready/o_res_tlast/
  //      o_res_concl 同拍；→ M10 i_enc_pkt_inc/i_dec_pkt_inc + DBG_LAST 提升）--
  wire w_res_done_enc = w_enc_res_valid && w_enc_res_tready && w_enc_res_tlast && w_enc_res_concl;
  wire w_res_done_dec = w_dec_res_valid && w_dec_res_tready && w_dec_res_tlast && w_dec_res_concl;

  // -- D3 STATUS 派生（P-4）：o_ctx_idle=1 表示该流无在途包〔M6 契约〕--
  wire w_enc_active = |(~w_ctx_idle_enc);
  wire w_dec_active = |(~w_ctx_idle_dec);
  wire w_busy       = w_enc_active | w_dec_active;

  // -- D4 CTX_BUSY 派生（P-4）：换钥请求电平保持至 ack〔T-L1〕∪ 轮密钥装载流--
  logic [STREAM_NUM-1:0] w_ctx_busy;
  generate
    for (genvar gi = 0; gi < STREAM_NUM; gi++) begin : g_ctx_busy
      assign w_ctx_busy[gi] = (w_key_wr && (w_key_sid == SID_W'(gi)))
                              || (w_rk_load_valid && (w_rk_load_sid == SID_W'(gi)));
    end
  endgenerate

  // -- D5 CUR_IV_LOW 派生（P-4）：IV 重载回执低 4b（M9 语义）；ICD「当前 IV 计数低位」
  //      精确回执需 M4 补口（提案），当前按重载值保持 --
  logic [STREAM_NUM*4-1:0] w_cur_iv_low_q;
  always_ff @(posedge i_clk_data or negedge rst_data_n) begin
    if (!rst_data_n)      w_cur_iv_low_q <= '0;
    else if (w_iv_wr)     w_cur_iv_low_q[w_iv_sid*4 +: 4] <= w_iv_init[3:0];
  end

  // -- D6 DBG_LAST 派生（P-4）：最近完成包 SID/长度（ICD §7.1 语义=完成包）--
  //      包长在 SOP 拍取 TUSER.PKT_LEN 低 32b〔M8 口径〕，完成拍提升到 last。
  logic [31:0]           w_pkt_len_enc_q, w_pkt_len_dec_q;
  logic [SID_W-1:0]      w_dbg_last_sid_q;
  logic [31:0]           w_dbg_last_len_q;
  always_ff @(posedge i_clk_data or negedge rst_data_n) begin
    if (!rst_data_n) begin
      w_pkt_len_enc_q  <= 32'd0;
      w_pkt_len_dec_q  <= 32'd0;
      w_dbg_last_sid_q <= '0;
      w_dbg_last_len_q <= 32'd0;
    end else begin
      if (w_enc_ctr_pkt_start) w_pkt_len_enc_q <= w_core_enc_tuser[35:4];
      if (w_dec_ctr_pkt_start) w_pkt_len_dec_q <= w_core_dec_tuser[35:4];
      if (w_res_done_enc) begin          // ENC 优先（同拍双完成的观测口径）
        w_dbg_last_sid_q <= w_enc_res_sid;
        w_dbg_last_len_q <= w_pkt_len_enc_q;
      end else if (w_res_done_dec) begin
        w_dbg_last_sid_q <= w_dec_res_sid;
        w_dbg_last_len_q <= w_pkt_len_dec_q;
      end
    end
  end

  // -- D7 DBG_FSM_STATE 映射（P-4）：M6 13b {i_gh_phase, ST 独热 11b} → M9/M8 8b；
  //      编码= {phase[1:0], 独热位序[3:0], 2'b00}（ICD 0x48 编码未冻结【AI 提案】；
  //      单口回读以加密方向为准，解密方向 FSM 经 ILA 观测口预留）--
  function automatic logic [3:0] f_fsm_idx(input logic [10:0] onehot);
    f_fsm_idx = 4'd0;
    for (int k = 0; k < 11; k++) if (onehot[k]) f_fsm_idx = 4'(k);
  endfunction

  wire [7:0] w_dbg_fsm_state = {w_enc_dbg_fsm_state[12:11],
                                f_fsm_idx(w_enc_dbg_fsm_state[10:0]), 2'b00};

  // ===========================================================================
  // §E 顶层输出汇聚
  // ===========================================================================
  // -- E1 IF-4 Tag 出口：源=M7 Tag FIFO 出口（u_axis_if.o_tag_enc_* 端口直驱，§F6）〔D-22〕；
  //      i_tag_enc_ready→M7 Tag FIFO 出队门控，ready 反压链完整（U-3 反压不吞数据）；
  //      M6 o_tag_* 转 ILA 三源对拍观测（§G1，R-M6-2 保留）--

  // -- E2 §5 错误端口组：统一取 M10 合并脉冲〔D-13 两方向同拍合并 1 脉冲〕--
  wire [5:0] w_err_pulse;   // M10 o_err_pulse（E1..E6 = bit[0..5]）
  wire       w_err_any;     // M10 o_err_any（E7）
  assign o_err_len_overflow = w_err_pulse[0];
  assign o_err_len_mismatch = w_err_pulse[1];
  assign o_err_aad_zero     = w_err_pulse[2];
  assign o_verify_fail      = w_err_pulse[3];   // IF-6/E4：单拍脉冲（粘滞=ERR_FLAG[3] W1C）
  assign o_err_sid_invalid  = w_err_pulse[4];
  assign o_err_any          = w_err_any;

  // -- E3 M10 错误输入分线（位序 E1..E6〔M8 i_err_pulse 口径〕；M7 双向注入不重复计数）--
  wire [5:0] w_err_pulse_enc = {w_err_upstream_m7,
                                w_enc_err_sid_invalid,
                                w_enc_verify_fail,
                                w_enc_err_aad_zero,
                                w_enc_err_len_mismatch,
                                w_enc_err_len_overflow | w_err_len_overflow_m7};
  wire [5:0] w_err_pulse_dec = {w_err_upstream_m7,
                                w_dec_err_sid_invalid,
                                w_dec_verify_fail,
                                w_dec_err_aad_zero,
                                w_dec_err_len_mismatch,
                                w_dec_err_len_overflow | w_err_len_overflow_m7};
  // ===========================================================================
  // §F 模块实例化（M2~M10 共 13 实例 / 9 模块；子模块内部零触碰）
  // ===========================================================================
  // -- F0 集成杂项网络与汇聚 --
  wire                      w_byp_enc, w_byp_dec;   // M6 o_bypass → M7 i_byp_*（包边界生效）
  wire                      w_enc_pkt_inc, w_dec_pkt_inc; // M10 C7 还原事件 → M9
  wire [7:0]                w_perf_byte_add;        // M10 o_perf_byte_add → M9
  wire [CNT_NUM*CNT32_W-1:0] w_cnt_data;            // M10 o_cnt_data → M9 i_cnt_data

  assign w_rk_load_ready = w_sm4_rdy_enc & w_sm4_rdy_dec; // 两 M3 缓存就绪与（本版恒 1）
  assign w_ctx_idle      = w_ctx_idle_enc & w_ctx_idle_dec; // 双方向均空闲该流才可换钥

  // -- F1 M2 sm4_key_exp（密钥扩展+H 预计算，全核共享 1 套）--
  sm4_key_exp #(
      .STREAM_NUM (STREAM_NUM), .SID_W(SID_W), .KEY_W(KEY_W),
      .BLK_W(BLK_W),  .RK_W(RK_W),  .RK_NUM(RK_NUM)
  ) u_key_exp (
      .clk_data        (i_clk_data),
      .rst_data_n      (rst_data_n),
      .i_key_sid       (w_key_sid),
      .i_key_data      (w_key_data),
      .i_key_wr        (w_key_wr),
      .o_key_ack       (w_key_ack),
      .i_ctx_idle      (w_ctx_idle),
      .o_rk_load_valid (w_rk_load_valid),
      .o_rk_load_sid   (w_rk_load_sid),
      .o_rk_load_bank  (w_rk_load_bank),
      .o_rk_load_addr  (w_rk_load_addr),
      .o_rk_load_data  (w_rk_load_data),
      .i_rk_load_ready (w_rk_load_ready),
      .o_rk_bank_sel   (w_rk_bank_sel),
      .o_rk_valid      (w_rk_valid),
      .o_h_we          (w_h_we),
      .o_h_wdata       (w_h_wdata),
      .o_h_sid         (w_h_sid)
  );

  // -- F2 M3 sm4_enc_core ×2（ENC/DEC 双方向；解密=同一流水，轮密钥逆序由集成侧地址倒序
  //      供给〔微架构 M3〕；轮密钥装载通道 M2 广播）--
  /* verilator lint_off PINCONNECTEMPTY */ // 〔lint清零 D-2026-12-08-7〕ILA 预留观测口空接，豁免见 lint_waiver_D-2026-12-08-7
  sm4_enc_core #(
      .STREAM_NUM(STREAM_NUM), .SID_W(SID_W), .BLK_W(BLK_W), .RK_W(RK_W), .RK_NUM(RK_NUM)
  ) u_enc_core_enc (
      .clk_data        (i_clk_data),
      .rst_data_n      (rst_data_n),
      .i_rk_load_valid (w_rk_load_valid),
      .i_rk_load_sid   (w_rk_load_sid),
      .i_rk_load_bank  (w_rk_load_bank),
      .i_rk_load_addr  (w_rk_load_addr),
      .i_rk_load_data  (w_rk_load_data),
      .o_rk_load_ready (w_sm4_rdy_enc),
      .i_rk_bank_sel   (w_rk_bank_sel),
      .i_blk_adv       (w_enc_sm4_blk_adv),
      .i_blk_data      (w_enc_sm4_blk_data),
      .i_blk_valid     (w_enc_sm4_blk_valid),
      .i_sid           (w_enc_sm4_sid),
      .i_j0_data       (w_enc_sm4_j0_data),
      .i_j0_valid      (w_enc_sm4_j0_valid),
      .i_j0_sid        (w_enc_sm4_j0_sid),
      .o_enc_blocks    (w_enc_ks_blocks),
      .o_enc_valid     (w_enc_ks_valid),
      .o_blk_valid     (),                 // 拍级冗余标志，ILA 预留观测口
      .o_sid           (w_enc_ks_sid),
      .o_j0_enc        (w_enc_ks_j0),
      .o_j0_valid      (w_enc_ks_j0_valid),
      .o_j0_sid        (w_enc_ks_j0_sid)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  /* verilator lint_off PINCONNECTEMPTY */ // 〔lint清零 D-2026-12-08-7〕ILA 预留观测口空接
  sm4_enc_core #(
      .STREAM_NUM(STREAM_NUM), .SID_W(SID_W), .BLK_W(BLK_W), .RK_W(RK_W), .RK_NUM(RK_NUM)
  ) u_enc_core_dec (
      .clk_data        (i_clk_data),
      .rst_data_n      (rst_data_n),
      .i_rk_load_valid (w_rk_load_valid),
      .i_rk_load_sid   (w_rk_load_sid),
      .i_rk_load_bank  (w_rk_load_bank),
      .i_rk_load_addr  (w_rk_load_addr),
      .i_rk_load_data  (w_rk_load_data),
      .o_rk_load_ready (w_sm4_rdy_dec),
      .i_rk_bank_sel   (w_rk_bank_sel),
      .i_blk_adv       (w_dec_sm4_blk_adv),
      .i_blk_data      (w_dec_sm4_blk_data),
      .i_blk_valid     (w_dec_sm4_blk_valid),
      .i_sid           (w_dec_sm4_sid),
      .i_j0_data       (w_dec_sm4_j0_data),
      .i_j0_valid      (w_dec_sm4_j0_valid),
      .i_j0_sid        (w_dec_sm4_j0_sid),
      .o_enc_blocks    (w_dec_ks_blocks),
      .o_enc_valid     (w_dec_ks_valid),
      .o_blk_valid     (),                 // ILA 预留观测口
      .o_sid           (w_dec_ks_sid),
      .o_j0_enc        (w_dec_ks_j0),
      .o_j0_valid      (w_dec_ks_j0_valid),
      .o_j0_sid        (w_dec_ks_j0_sid)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  /* verilator lint_off PINCONNECTEMPTY */ // 〔lint清零 D-2026-12-08-7〕ILA 预留观测口空接（o_y_acc 双向）
  // -- F3 M4 gcm_ctr ×2（J0/计数器；IV 初值 M9 广播〔每流 IV 单寄存器口径，ICD §7.2〕）--
  gcm_ctr #(
      .STREAM_NUM(STREAM_NUM), .SID_W(SID_W), .IV_W(IV_W), .CNT_W(CNT_W),
      .BLK_W(BLK_W), .BLK_CNT_W(PKT_LEN_W)
  ) u_ctr_enc (
      .clk_data          (i_clk_data),
      .rst_data_n        (rst_data_n),
      .i_iv_sid          (w_iv_sid),
      .i_iv_init         (w_iv_init),
      .i_iv_wr           (w_iv_wr),
      .i_pkt_start       (w_enc_ctr_pkt_start),
      .i_sid             (w_enc_ctr_pkt_sid),
      .i_payload_blocks  (w_enc_ctr_payload_blocks),
      .i_blk_adv         (w_enc_ctr_blk_adv),
      .i_blk_last        (w_enc_ctr_blk_last),
      .o_j0              (w_enc_ctr_j0),
      .o_j0_valid        (w_enc_ctr_j0_valid),
      .o_ctr_blocks      (w_enc_ctr_blocks),
      .o_ctr_valid       (w_enc_ctr_valid),
      .o_sid             (w_enc_ctr_sid),
      .o_err_len_overflow(w_enc_ctr_err_len)
  );

  gcm_ctr #(
      .STREAM_NUM(STREAM_NUM), .SID_W(SID_W), .IV_W(IV_W), .CNT_W(CNT_W),
      .BLK_W(BLK_W), .BLK_CNT_W(PKT_LEN_W)
  ) u_ctr_dec (
      .clk_data          (i_clk_data),
      .rst_data_n        (rst_data_n),
      .i_iv_sid          (w_iv_sid),
      .i_iv_init         (w_iv_init),
      .i_iv_wr           (w_iv_wr),
      .i_pkt_start       (w_dec_ctr_pkt_start),
      .i_sid             (w_dec_ctr_pkt_sid),
      .i_payload_blocks  (w_dec_ctr_payload_blocks),
      .i_blk_adv         (w_dec_ctr_blk_adv),
      .i_blk_last        (w_dec_ctr_blk_last),
      .o_j0              (w_dec_ctr_j0),
      .o_j0_valid        (w_dec_ctr_j0_valid),
      .o_ctr_blocks      (w_dec_ctr_blocks),
      .o_ctr_valid       (w_dec_ctr_valid),
      .o_sid             (w_dec_ctr_sid),
      .o_err_len_overflow(w_dec_ctr_err_len)
  );
  // -- F4 M5 ghash_core ×2（GHASH/GF 乘法；H 幂经 M2 写入后内部预计算〔R-M2-3〕）--
  ghash_core u_ghash_enc (
      .clk_data         (i_clk_data),
      .rst_data_n       (rst_data_n),
      .i_h_we           (w_h_we),
      .i_h_wdata        (w_h_wdata),
      .i_h_sid          (w_h_sid),
      .i_blk_adv        (w_enc_gh_blk_adv),
      .i_blk_data       (w_enc_gh_blk_data),
      .i_blk_valid      (w_enc_gh_blk_valid),
      .i_tlast          (w_enc_gh_tlast),
      .i_tuser          (w_enc_gh_tuser),
      .i_y_init         (w_enc_gh_y_init),
      .o_blk_ready      (w_enc_gh_ready),
      .o_blk_ready_strm (w_enc_gh_strm_ready),
      .i_j0_enc         (w_enc_gh_j0_enc),
      .i_j0_valid       (w_enc_gh_j0_valid),
      .i_j0_sid         (w_enc_gh_j0_sid),
      .o_y_acc          (),                 // ILA 预留观测口（y_acc 直出）
      .o_tag_calc       (w_enc_gh_tag_calc),
      .o_tag_valid      (w_enc_gh_tag_valid),
      .o_phase          (w_enc_gh_phase),
      .i_tag_exp        (w_enc_tag_exp),
      .i_tag_exp_valid  (w_enc_tag_exp_valid),
      .o_tag_match      (w_enc_tag_match),
      .o_tag_match_valid(w_enc_tag_match_valid)
  );

  ghash_core u_ghash_dec (
      .clk_data         (i_clk_data),
      .rst_data_n       (rst_data_n),
      .i_h_we           (w_h_we),
      .i_h_wdata        (w_h_wdata),
      .i_h_sid          (w_h_sid),
      .i_blk_adv        (w_dec_gh_blk_adv),
      .i_blk_data       (w_dec_gh_blk_data),
      .i_blk_valid      (w_dec_gh_blk_valid),
      .i_tlast          (w_dec_gh_tlast),
      .i_tuser          (w_dec_gh_tuser),
      .i_y_init         (w_dec_gh_y_init),
      .o_blk_ready      (w_dec_gh_ready),
      .o_blk_ready_strm (w_dec_gh_strm_ready),
      .i_j0_enc         (w_dec_gh_j0_enc),
      .i_j0_valid       (w_dec_gh_j0_valid),
      .i_j0_sid         (w_dec_gh_j0_sid),
      .o_y_acc          (),                 // ILA 预留观测口
      .o_tag_calc       (w_dec_gh_tag_calc),
      .o_tag_valid      (w_dec_gh_tag_valid),
      .o_phase          (w_dec_gh_phase),
      .i_tag_exp        (w_dec_tag_exp),
      .i_tag_exp_valid  (w_dec_tag_exp_valid),
      .o_tag_match      (w_dec_tag_match),
      .o_tag_match_valid(w_dec_tag_match_valid)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  /* verilator lint_off PINCONNECTEMPTY */ // 〔lint清零 D-2026-12-08-7〕ILA 预留观测口空接（o_exp_tag_ready/o_tag_exp_sid/o_verify_fail_sticky/o_ctx_sw/o_res_tag(dec)/o_dbg_fsm_state(dec)）
  // -- F5 M6 gcm_ctl ×2（DIR_DEC=0/1；每方向 1 个包控）--
  gcm_ctl #(
      .STREAM_NUM(STREAM_NUM), .MAX_PKT_BYTES(MAX_PKT_BYTES), .DIR_DEC(0),
      .ENC_LAT(ENC_LAT), .BEAT_FIFO_DEPTH(BEAT_FIFO_DEPTH), .KS_FIFO_DEPTH(KS_FIFO_DEPTH)
  ) u_ctl_enc (
      .clk_data            (i_clk_data),
      .rst_data_n          (rst_data_n),
      .i_soft_rst          (w_soft_rst),
      .i_blk_tdata         (w_core_enc_tdata),
      .i_blk_tkeep         (w_core_enc_tkeep),
      .i_blk_tstrb         (w_core_enc_tstrb),
      .i_blk_tlast         (w_core_enc_tlast),
      .i_blk_tuser         (w_core_enc_tuser),
      .i_blk_sop           (w_core_enc_sop),
      .i_blk_pkt_byte_cnt  (w_core_enc_pkt_byte_cnt),
      .i_blk_valid         (w_core_enc_valid),
      .o_blk_tready        (w_core_enc_tready),
      .o_res_tdata         (w_enc_res_tdata),
      .o_res_tkeep         (w_enc_res_tkeep),
      .o_res_tlast         (w_enc_res_tlast),
      .o_res_valid         (w_enc_res_valid),
      .i_res_tready        (w_enc_res_tready),
      .o_res_concl         (w_enc_res_concl),
      .o_res_tag           (w_enc_res_tag),
      .o_res_sid           (w_enc_res_sid),
      .i_exp_tag_valid     (1'b0),          // ENC 无期望 Tag〔IF-7 仅 DEC〕
      .i_exp_tag_data      ('0),
      .i_exp_tag_sid       ('0),
      .o_exp_tag_ready     (),              // ILA 预留观测口
      .o_pkt_start         (w_enc_ctr_pkt_start),
      .o_pkt_sid           (w_enc_ctr_pkt_sid),
      .o_pkt_payload_blocks(w_enc_ctr_payload_blocks),
      .o_ctr_blk_adv       (w_enc_ctr_blk_adv),
      .o_ctr_blk_last      (w_enc_ctr_blk_last),
      .i_ctr_j0            (w_enc_ctr_j0),
      .i_ctr_j0_valid      (w_enc_ctr_j0_valid),
      .i_ctr_blocks        (w_enc_ctr_blocks),
      .i_ctr_valid         (w_enc_ctr_valid),
      .i_ctr_sid           (w_enc_ctr_sid),
      .i_ctr_err_len       (w_enc_ctr_err_len),
      .o_enc_blk_adv       (w_enc_sm4_blk_adv),
      .o_enc_blk_data      (w_enc_sm4_blk_data),
      .o_enc_blk_valid     (w_enc_sm4_blk_valid),
      .o_enc_sid           (w_enc_sm4_sid),
      .o_j0_data           (w_enc_sm4_j0_data),
      .o_j0_valid          (w_enc_sm4_j0_valid),
      .o_j0_sid            (w_enc_sm4_j0_sid),
      .i_enc_blocks        (w_enc_ks_blocks),
      .i_enc_valid         (w_enc_ks_valid),
      .i_enc_sid           (w_enc_ks_sid),
      .i_j0_enc            (w_enc_ks_j0),
      .i_j0_enc_valid      (w_enc_ks_j0_valid),
      .i_j0_enc_sid        (w_enc_ks_j0_sid),
      .o_gh_blk_adv        (w_enc_gh_blk_adv),
      .o_gh_blk_data       (w_enc_gh_blk_data),
      .o_gh_blk_valid      (w_enc_gh_blk_valid),
      .o_gh_tlast          (w_enc_gh_tlast),
      .o_gh_tuser          (w_enc_gh_tuser),
      .o_gh_y_init         (w_enc_gh_y_init),
      .i_gh_blk_ready      (w_enc_gh_ready),
      .o_gh_j0_enc         (w_enc_gh_j0_enc),
      .o_gh_j0_valid       (w_enc_gh_j0_valid),
      .o_gh_j0_sid         (w_enc_gh_j0_sid),
      .i_gh_tag_calc       (w_enc_gh_tag_calc),
      .i_gh_tag_valid      (w_enc_gh_tag_valid),
      .i_gh_phase          (w_enc_gh_phase),
      .o_tag_exp           (w_enc_tag_exp),
      .o_tag_exp_valid     (w_enc_tag_exp_valid),
      .o_tag_exp_sid       (),              // ILA 预留（M5 无期望 Tag sid 口，P-2）
      .i_tag_match         (w_enc_tag_match),
      .i_tag_match_valid   (w_enc_tag_match_valid),
      .i_tag_match_sid     (w_enc_ctr_pkt_sid), // P-2 回环（单包串行下=比对包 SID）
      .i_gh_tag_sid        (w_enc_ctr_pkt_sid), // P-2 回环
      .i_gh_strm_ready     (w_enc_gh_strm_ready),
      .i_rk_bank_sel       (w_rk_bank_sel),
      .i_rk_valid          (w_rk_valid),
      .o_ctx_idle          (w_ctx_idle_enc),
      .i_cfg_mode          (w_ctrl_mode),
      .i_cfg_core_en       (w_ctrl_core_en),
      .o_tag_valid         (w_enc_tag_valid),  // → ILA 三源对拍观测①〔D-22〕
      .o_tag_data          (w_enc_tag_data),
      .o_tag_sid           (w_enc_tag_sid),
      .o_err_len_overflow  (w_enc_err_len_overflow),
      .o_err_len_mismatch  (w_enc_err_len_mismatch),
      .o_err_aad_zero      (w_enc_err_aad_zero),
      .o_verify_fail       (w_enc_verify_fail),
      .o_verify_fail_sticky(),              // ILA 预留（E4 粘滞镜像，P-3）
      .o_err_sid_invalid   (w_enc_err_sid_invalid),
      .i_vf_clr            (1'b0),          // P-3：M8 无 W1C 清零输出，暂接 0
      .o_bypass            (w_byp_enc),
      .o_ctx_sw            (),              // ILA 预留观测口
      .o_dbg_fsm_state     (w_enc_dbg_fsm_state)
  );

  gcm_ctl #(
      .STREAM_NUM(STREAM_NUM), .MAX_PKT_BYTES(MAX_PKT_BYTES), .DIR_DEC(1),
      .ENC_LAT(ENC_LAT), .BEAT_FIFO_DEPTH(BEAT_FIFO_DEPTH), .KS_FIFO_DEPTH(KS_FIFO_DEPTH)
  ) u_ctl_dec (
      .clk_data            (i_clk_data),
      .rst_data_n          (rst_data_n),
      .i_soft_rst          (w_soft_rst),
      .i_blk_tdata         (w_core_dec_tdata),
      .i_blk_tkeep         (w_core_dec_tkeep),
      .i_blk_tstrb         (w_core_dec_tstrb),
      .i_blk_tlast         (w_core_dec_tlast),
      .i_blk_tuser         (w_core_dec_tuser),
      .i_blk_sop           (w_core_dec_sop),
      .i_blk_pkt_byte_cnt  (w_core_dec_pkt_byte_cnt),
      .i_blk_valid         (w_core_dec_valid),
      .o_blk_tready        (w_core_dec_tready),
      .o_res_tdata         (w_dec_res_tdata),
      .o_res_tkeep         (w_dec_res_tkeep),
      .o_res_tlast         (w_dec_res_tlast),
      .o_res_valid         (w_dec_res_valid),
      .i_res_tready        (w_dec_res_tready),
      .o_res_concl         (w_dec_res_concl),
      .o_res_tag           (),              // DEC 无 Tag 口，可悬空〔M6 自审 §13〕
      .o_res_sid           (w_dec_res_sid),
      .i_exp_tag_valid     (w_exp_tag_dec_valid), // IF-7 期望 Tag（M7 FIFO→M6）
      .i_exp_tag_data      (w_exp_tag_dec_data),
      .i_exp_tag_sid       (w_exp_tag_dec_sid),
      .o_exp_tag_ready     (w_exp_tag_dec_ready),
      .o_pkt_start         (w_dec_ctr_pkt_start),
      .o_pkt_sid           (w_dec_ctr_pkt_sid),
      .o_pkt_payload_blocks(w_dec_ctr_payload_blocks),
      .o_ctr_blk_adv       (w_dec_ctr_blk_adv),
      .o_ctr_blk_last      (w_dec_ctr_blk_last),
      .i_ctr_j0            (w_dec_ctr_j0),
      .i_ctr_j0_valid      (w_dec_ctr_j0_valid),
      .i_ctr_blocks        (w_dec_ctr_blocks),
      .i_ctr_valid         (w_dec_ctr_valid),
      .i_ctr_sid           (w_dec_ctr_sid),
      .i_ctr_err_len       (w_dec_ctr_err_len),
      .o_enc_blk_adv       (w_dec_sm4_blk_adv),
      .o_enc_blk_data      (w_dec_sm4_blk_data),
      .o_enc_blk_valid     (w_dec_sm4_blk_valid),
      .o_enc_sid           (w_dec_sm4_sid),
      .o_j0_data           (w_dec_sm4_j0_data),
      .o_j0_valid          (w_dec_sm4_j0_valid),
      .o_j0_sid            (w_dec_sm4_j0_sid),
      .i_enc_blocks        (w_dec_ks_blocks),
      .i_enc_valid         (w_dec_ks_valid),
      .i_enc_sid           (w_dec_ks_sid),
      .i_j0_enc            (w_dec_ks_j0),
      .i_j0_enc_valid      (w_dec_ks_j0_valid),
      .i_j0_enc_sid        (w_dec_ks_j0_sid),
      .o_gh_blk_adv        (w_dec_gh_blk_adv),
      .o_gh_blk_data       (w_dec_gh_blk_data),
      .o_gh_blk_valid      (w_dec_gh_blk_valid),
      .o_gh_tlast          (w_dec_gh_tlast),
      .o_gh_tuser          (w_dec_gh_tuser),
      .o_gh_y_init         (w_dec_gh_y_init),
      .i_gh_blk_ready      (w_dec_gh_ready),
      .o_gh_j0_enc         (w_dec_gh_j0_enc),
      .o_gh_j0_valid       (w_dec_gh_j0_valid),
      .o_gh_j0_sid         (w_dec_gh_j0_sid),
      .i_gh_tag_calc       (w_dec_gh_tag_calc),
      .i_gh_tag_valid      (w_dec_gh_tag_valid),
      .i_gh_phase          (w_dec_gh_phase),
      .o_tag_exp           (w_dec_tag_exp),
      .o_tag_exp_valid     (w_dec_tag_exp_valid),
      .o_tag_exp_sid       (),              // ILA 预留（P-2）
      .i_tag_match         (w_dec_tag_match),
      .i_tag_match_valid   (w_dec_tag_match_valid),
      .i_tag_match_sid     (w_dec_ctr_pkt_sid), // P-2 回环
      .i_gh_tag_sid        (w_dec_ctr_pkt_sid), // P-2 回环
      .i_gh_strm_ready     (w_dec_gh_strm_ready),
      .i_rk_bank_sel       (w_rk_bank_sel),
      .i_rk_valid          (w_rk_valid),
      .o_ctx_idle          (w_ctx_idle_dec),
      .i_cfg_mode          (w_ctrl_mode),
      .i_cfg_core_en       (w_ctrl_core_en),
      .o_tag_valid         (w_dec_tag_valid),  // → ILA 对拍观测（原 stub 转观测）〔D-22〕
      .o_tag_data          (w_dec_tag_data),
      .o_tag_sid           (w_dec_tag_sid),
      .o_err_len_overflow  (w_dec_err_len_overflow),
      .o_err_len_mismatch  (w_dec_err_len_mismatch),
      .o_err_aad_zero      (w_dec_err_aad_zero),
      .o_verify_fail       (w_dec_verify_fail),  // IF-6 源（经 M10 合并出顶层口）
      .o_verify_fail_sticky(),              // ILA 预留（P-3）
      .o_err_sid_invalid   (w_dec_err_sid_invalid),
      .i_vf_clr            (1'b0),          // P-3
      .o_bypass            (w_byp_dec),
      .o_ctx_sw            (),              // ILA 预留观测口
      .o_dbg_fsm_state     ()               // ILA 预留（解密方向 FSM；0x48 回读以 ENC 为准）
  );
  /* verilator lint_on PINCONNECTEMPTY */

  // -- F6 M7 gcm_axis_if（双工 S/M_AXIS、Tag 口、存转缓冲，1 实例管两方向）--
  //     Tag 出口〔D-22〕：o_tag_enc_* = IF-4 对外出口（M7 Tag FIFO 出口，U-3 契约源）；
  //     i_tag_enc_ready → Tag FIFO 出队门控，ready 反压链完整（反压不吞数据）。
  gcm_axis_if #(
      .SKID_DEPTH(SKID_DEPTH), .IN_FIFO_DEPTH(IN_FIFO_DEPTH), .BUF_AW(BUF_AW),
      .DESC_DEPTH(DESC_DEPTH), .TAG_FIFO_DEPTH_ENC(TAG_FIFO_DEPTH_ENC),
      .TAG_FIFO_DEPTH_DEC(TAG_FIFO_DEPTH_DEC)
  ) u_axis_if (
      .clk_data               (i_clk_data),
      .rst_data_n             (rst_data_n),
      .i_soft_rst             (w_soft_rst),
      .i_s_axis_enc_tdata     (i_s_axis_enc_tdata),
      .i_s_axis_enc_tkeep     (i_s_axis_enc_tkeep),
      .i_s_axis_enc_tstrb     (i_s_axis_enc_tstrb),
      .i_s_axis_enc_tuser     (i_s_axis_enc_tuser),
      .i_s_axis_enc_tlast     (i_s_axis_enc_tlast),
      .i_s_axis_enc_tvalid    (i_s_axis_enc_tvalid),
      .o_s_axis_enc_tready    (o_s_axis_enc_tready),
      .i_s_axis_dec_tdata     (i_s_axis_dec_tdata),
      .i_s_axis_dec_tkeep     (i_s_axis_dec_tkeep),
      .i_s_axis_dec_tstrb     (i_s_axis_dec_tstrb),
      .i_s_axis_dec_tuser     (i_s_axis_dec_tuser),
      .i_s_axis_dec_tlast     (i_s_axis_dec_tlast),
      .i_s_axis_dec_tvalid    (i_s_axis_dec_tvalid),
      .o_s_axis_dec_tready    (o_s_axis_dec_tready),
      .o_m_axis_enc_tdata     (o_m_axis_enc_tdata),
      .o_m_axis_enc_tkeep     (o_m_axis_enc_tkeep),
      .o_m_axis_enc_tstrb     (o_m_axis_enc_tstrb),
      .o_m_axis_enc_tuser     (o_m_axis_enc_tuser),
      .o_m_axis_enc_tlast     (o_m_axis_enc_tlast),
      .o_m_axis_enc_tvalid    (o_m_axis_enc_tvalid),
      .i_m_axis_enc_tready    (i_m_axis_enc_tready),
      .o_tag_enc_valid        (o_tag_enc_valid), // Tag FIFO 出口 → IF-4〔D-22/U-3〕
      .o_tag_enc_data         (o_tag_enc_data),
      .o_tag_enc_sid          (o_tag_enc_sid),
      .i_tag_enc_ready        (i_tag_enc_ready), // U-3 ready 反压链回 M7 Tag FIFO（出队门控）
      .o_m_axis_dec_tdata     (o_m_axis_dec_tdata),
      .o_m_axis_dec_tkeep     (o_m_axis_dec_tkeep),
      .o_m_axis_dec_tstrb     (o_m_axis_dec_tstrb),
      .o_m_axis_dec_tuser     (o_m_axis_dec_tuser),
      .o_m_axis_dec_tlast     (o_m_axis_dec_tlast),
      .o_m_axis_dec_tvalid    (o_m_axis_dec_tvalid),
      .i_m_axis_dec_tready    (i_m_axis_dec_tready),
      .i_tag_dec_valid        (i_tag_dec_valid),
      .i_tag_dec_data         (i_tag_dec_data),
      .i_tag_dec_sid          (i_tag_dec_sid),
      .o_tag_dec_ready        (o_tag_dec_ready),
      .o_core_enc_tdata       (w_core_enc_tdata),
      .o_core_enc_tkeep       (w_core_enc_tkeep),
      .o_core_enc_tstrb       (w_core_enc_tstrb),
      .o_core_enc_tlast       (w_core_enc_tlast),
      .o_core_enc_tuser       (w_core_enc_tuser),
      .o_core_enc_sop         (w_core_enc_sop),
      .o_core_enc_pkt_byte_cnt(w_core_enc_pkt_byte_cnt),
      .o_core_enc_valid       (w_core_enc_valid),
      .i_core_enc_tready      (w_core_enc_tready),
      .o_core_dec_tdata       (w_core_dec_tdata),
      .o_core_dec_tkeep       (w_core_dec_tkeep),
      .o_core_dec_tstrb       (w_core_dec_tstrb),
      .o_core_dec_tlast       (w_core_dec_tlast),
      .o_core_dec_tuser       (w_core_dec_tuser),
      .o_core_dec_sop         (w_core_dec_sop),
      .o_core_dec_pkt_byte_cnt(w_core_dec_pkt_byte_cnt),
      .o_core_dec_valid       (w_core_dec_valid),
      .i_core_dec_tready      (w_core_dec_tready),
      .i_res_enc_tdata        (w_enc_res_tdata),
      .i_res_enc_tkeep        (w_enc_res_tkeep),
      .i_res_enc_tlast        (w_enc_res_tlast),
      .i_res_enc_valid        (w_enc_res_valid),
      .o_res_enc_tready       (w_enc_res_tready),
      .i_res_enc_concl        (w_enc_res_concl),
      .i_res_enc_tag          (w_enc_res_tag),   // M7 缓存路径〔D-18〕
      .i_res_enc_sid          (w_enc_res_sid),
      .i_res_dec_tdata        (w_dec_res_tdata),
      .i_res_dec_tkeep        (w_dec_res_tkeep),
      .i_res_dec_tlast        (w_dec_res_tlast),
      .i_res_dec_valid        (w_dec_res_valid),
      .o_res_dec_tready       (w_dec_res_tready),
      .i_res_dec_concl        (w_dec_res_concl),
      .i_res_dec_sid          (w_dec_res_sid),
      .o_exp_tag_dec_valid    (w_exp_tag_dec_valid),
      .o_exp_tag_dec_data     (w_exp_tag_dec_data),
      .o_exp_tag_dec_sid      (w_exp_tag_dec_sid),
      .i_exp_tag_dec_ready    (w_exp_tag_dec_ready),
      .i_byp_enc              (w_byp_enc),
      .i_byp_dec              (w_byp_dec),
      .o_err_len_overflow     (w_err_len_overflow_m7),
      .o_err_upstream         (w_err_upstream_m7)
  );

  // -- F7 M8 gcm_regs（AXI-Lite 寄存器块，clk_cfg 单域）--
  gcm_regs u_regs (
      .clk_cfg         (i_clk_cfg),
      .rst_cfg_n       (rst_cfg_n),
      .s_axi_awaddr    (s_axi_awaddr),
      .s_axi_awvalid   (s_axi_awvalid),
      .s_axi_awready   (s_axi_awready),
      .s_axi_wdata     (s_axi_wdata),
      .s_axi_wstrb     (s_axi_wstrb),
      .s_axi_wvalid    (s_axi_wvalid),
      .s_axi_wready    (s_axi_wready),
      .s_axi_bresp     (s_axi_bresp),
      .s_axi_bvalid    (s_axi_bvalid),
      .s_axi_bready    (s_axi_bready),
      .s_axi_araddr    (s_axi_araddr),
      .s_axi_arvalid   (s_axi_arvalid),
      .s_axi_arready   (s_axi_arready),
      .s_axi_rdata     (s_axi_rdata),
      .s_axi_rresp     (s_axi_rresp),
      .s_axi_rvalid    (s_axi_rvalid),
      .s_axi_rready    (s_axi_rready),
      .o_ctrl_mode     (w_cfg_ctrl_mode),
      .o_ctrl_core_en  (w_cfg_ctrl_core_en),
      .o_soft_rst_req  (w_cfg_soft_rst_req),
      .o_err_mask      (w_cfg_err_mask),
      .o_snap_trig     (w_cfg_snap_trig),
      .o_key_valid     (w_cfg_key_valid),
      .o_key_data      (w_cfg_key_data),
      .o_iv_init_valid (w_cfg_iv_init_valid),
      .o_iv_init       (w_cfg_iv_init),
      .i_busy          (w_cfg_busy),
      .i_enc_active    (w_cfg_enc_active),
      .i_dec_active    (w_cfg_dec_active),
      .i_ctx_busy      (w_cfg_ctx_busy),
      .i_cur_iv_low    (w_cfg_cur_iv_low),
      .i_dbg_last_sid  (w_cfg_dbg_last_sid),
      .i_dbg_last_len  (w_cfg_dbg_last_len),
      .i_dbg_fsm_state (w_cfg_dbg_fsm_state),
      .i_enc_pkt_inc   (w_cfg_enc_pkt_inc),
      .i_dec_pkt_inc   (w_cfg_dec_pkt_inc),
      .i_err_pulse     (w_cfg_err_pulse),
      .i_perf_byte_add (w_cfg_perf_byte_add)
  );

  // -- F8 M9 gcm_cfg_cdc（全核唯一 CDC 落点〔③-7〕；rst 只接硬复位，防软复位自锁）--
  gcm_cfg_cdc #(.CNT_NUM(CNT_NUM)) u_cfg_cdc (
      .clk_cfg          (i_clk_cfg),
      .rst_cfg_n        (w_rst_hard_cfg_n),
      .clk_data         (i_clk_data),
      .rst_data_n       (w_rst_hard_data_n),
      .i_ctrl_mode      (w_cfg_ctrl_mode),
      .i_ctrl_core_en   (w_cfg_ctrl_core_en),
      .i_soft_rst_req   (w_cfg_soft_rst_req),
      .i_err_mask       (w_cfg_err_mask),
      .i_snap_trig      (w_cfg_snap_trig),
      .i_key_valid      (w_cfg_key_valid),
      .i_key_data       (w_cfg_key_data),
      .i_iv_init_valid  (w_cfg_iv_init_valid),
      .i_iv_init        (w_cfg_iv_init),
      .o_busy           (w_cfg_busy),
      .o_enc_active     (w_cfg_enc_active),
      .o_dec_active     (w_cfg_dec_active),
      .o_ctx_busy       (w_cfg_ctx_busy),
      .o_cur_iv_low     (w_cfg_cur_iv_low),
      .o_dbg_last_sid   (w_cfg_dbg_last_sid),
      .o_dbg_last_len   (w_cfg_dbg_last_len),
      .o_dbg_fsm_state  (w_cfg_dbg_fsm_state),
      .o_enc_pkt_inc    (w_cfg_enc_pkt_inc),
      .o_dec_pkt_inc    (w_cfg_dec_pkt_inc),
      .o_err_pulse      (w_cfg_err_pulse),
      .o_perf_byte_add  (w_cfg_perf_byte_add),
      .o_snap_cnt       (w_snap_cnt),
      .o_snap_valid     (w_snap_valid),
      .o_key_sid        (w_key_sid),
      .o_key_data       (w_key_data),
      .o_key_wr         (w_key_wr),
      .i_key_ack        (w_key_ack),
      .o_iv_sid         (w_iv_sid),
      .o_iv_init        (w_iv_init),
      .o_iv_wr          (w_iv_wr),
      .o_err_mask       (w_err_mask),
      .o_ctrl_mode      (w_ctrl_mode),
      .o_ctrl_core_en   (w_ctrl_core_en),
      .o_soft_rst       (w_soft_rst),
      .o_rst_cfg_soft_n (w_soft_cfg_n),
      .o_rst_data_soft_n(w_soft_data_n),
      .o_cnt_freeze     (w_cnt_freeze),
      .i_busy           (w_busy),
      .i_enc_active     (w_enc_active),
      .i_dec_active     (w_dec_active),
      .i_ctx_busy       (w_ctx_busy),
      .i_cur_iv_low     (w_cur_iv_low_q),
      .i_dbg_last_sid   (w_dbg_last_sid_q),
      .i_dbg_last_len   (w_dbg_last_len_q),
      .i_dbg_fsm_state  (w_dbg_fsm_state),
      .i_enc_pkt_inc    (w_enc_pkt_inc),
      .i_dec_pkt_inc    (w_dec_pkt_inc),
      .i_err_pulse      (w_err_pulse),
      .i_perf_byte_add  (w_perf_byte_add),
      .i_cnt_data       (w_cnt_data)
  );

  /* verilator lint_off PINCONNECTEMPTY */ // 〔lint清零 D-2026-12-08-7〕ILA 预留观测口空接（o_dbg_err_flag/o_dbg_cnt_freeze/o_dbg_snap_valid/o_dbg_snap_cnt）
  // -- F9 M10 gcm_err_obs（错误观测/计数，C6 对接〔D-20〕）--
  gcm_err_obs #(.CNT_NUM(CNT_NUM)) u_err_obs (
      .clk_data        (i_clk_data),
      .rst_data_n      (rst_data_n),
      .clk_cfg         (i_clk_cfg),
      .rst_cfg_n       (rst_cfg_n),
      .i_err_pulse_enc (w_err_pulse_enc),
      .i_err_pulse_dec (w_err_pulse_dec),
      .i_enc_pkt_inc   (w_res_done_enc),
      .i_dec_pkt_inc   (w_res_done_dec),
      .i_perf_byte_enc (w_perf_byte_enc),   // P-1：M1 胶合派生
      .i_perf_byte_dec (w_perf_byte_dec),
      .i_err_mask      (w_err_mask),
      .i_cnt_freeze    (w_cnt_freeze),
      .i_snap_cnt      (w_snap_cnt),
      .i_snap_valid    (w_snap_valid),
      .o_err_pulse     (w_err_pulse),
      .o_err_any       (w_err_any),
      .o_enc_pkt_inc   (w_enc_pkt_inc),
      .o_dec_pkt_inc   (w_dec_pkt_inc),
      .o_perf_byte_add (w_perf_byte_add),
      .o_cnt_data      (w_cnt_data),
      .o_dbg_err_flag  (),                  // ILA 预留（M10 自审 §7 探针清单）
      .o_dbg_cnt_freeze(),                  // ILA 预留
      .o_dbg_snap_valid(),                  // ILA 预留
      .o_dbg_snap_cnt  ()                   // ILA 预留
  );
  /* verilator lint_on PINCONNECTEMPTY */

  // ===========================================================================
  // §G ILA 三源对拍观测（D-22：原 stub 改为对拍观测；R-M6-2/D-18 对拍验证价值保留；
  //   本版仅引出观测网+cover 事件，不例化 ILA 核）
  //   Tag 三源对拍（同一 ICV 两路径一致性，联调后接口评审终裁〔R-M6-2〕）：
  //     ① M6(ENC) 直出 w_enc_tag_valid/data/sid（u_ctl_enc.o_tag_*，原 IF-4 源）
  //     ② M7 缓存入端 w_enc_res_tag（u_axis_if.i_res_enc_tag，随 res 流入）
  //     ③ M7 缓存出口 = 顶层 IF-4 o_tag_enc_valid/data/sid（u_axis_if.o_tag_enc_*）
  //   DEC 侧对拍观测：w_dec_tag_valid/data/sid（u_ctl_dec.o_tag_*，原悬空 stub 转观测）。
  //   ①③ 经 (* keep *) 引出为 ILA 探针网；cover 事件同时消费观测网（lint UNUSED=0），
  //   cover 仅记录不判分（比对判分在 TB/ILA 侧，规则 §2 边界）。
  (* keep = "true" *) wire        w_ila_tag_m6e_vld = w_enc_tag_valid;
  (* keep = "true" *) wire [TAG_W-1:0] w_ila_tag_m6e_dat = w_enc_tag_data;
  (* keep = "true" *) wire [SID_W-1:0] w_ila_tag_m6e_sid = w_enc_tag_sid;
  (* keep = "true" *) wire        w_ila_tag_m6d_vld = w_dec_tag_valid;
  (* keep = "true" *) wire [TAG_W-1:0] w_ila_tag_m6d_dat = w_dec_tag_data;
  (* keep = "true" *) wire [SID_W-1:0] w_ila_tag_m6d_sid = w_dec_tag_sid;

`ifndef SYNTHESIS
  // 对拍观测 cover（仿真侧；三源事件+DEC 侧 Tag 事件，供 TB/联调对拍挂钩）
  always_ff @(posedge i_clk_data) begin
    cover (w_ila_tag_m6e_vld && (|w_ila_tag_m6e_dat));   // ① M6 直出 Tag 事件
    cover (w_ila_tag_m6e_vld && (|w_ila_tag_m6e_sid));
    cover (o_tag_enc_valid && i_tag_enc_ready && (|o_tag_enc_data)); // ③ 缓存出口=IF-4 交付事件
    cover (o_tag_enc_valid && i_tag_enc_ready && (|o_tag_enc_sid));
    cover (w_enc_res_valid && w_enc_res_tready && (|w_enc_res_tag)); // ② 缓存入端 Tag 事件
    cover (w_ila_tag_m6d_vld && (|w_ila_tag_m6d_dat));   // DEC 侧 Tag 观测事件
    cover (w_ila_tag_m6d_vld && (|w_ila_tag_m6d_sid));
  end
`endif

  //   联调挂探针清单（XDC mark_debug / ILA 插入时启用）：
  //   1) Tag 三源对拍：w_ila_tag_m6e_*（M6 直出①）vs u_axis_if.i_res_enc_tag（缓存入②）
  //                    vs o_tag_enc_*（缓存出口③=IF-4）—— 观测「同一 ICV 两路径一致性」；
  //   2) M5 o_y_acc（双方向）、M3 o_blk_valid（双方向）—— 数据通路观测；
  //   3) u_ctl_dec.o_verify_fail_sticky / u_ctl_*.o_ctx_sw / o_dbg_fsm_state(dec) —— 状态观测；
  //   4) u_err_obs.o_dbg_err_flag / o_dbg_cnt_freeze / o_dbg_snap_valid / o_dbg_snap_cnt
  //      / o_cnt_data —— 错误与计数观测（M10 §7 清单 1~7）；
  //   5) w_ila_tag_m6d_* —— M6(DEC) Tag 观测（原 stub 转观测〔D-22〕）。
  //   2)~4) 各口本版显式悬空（.port()），无功能消费者；探针启用时改为 (* keep *) 引出。
  // ===========================================================================
endmodule : sm4_gcm_top
