//-----------------------------------------------------------------------------
// 模块：gcm_ctl（M6）— 包级控制状态机（每方向 1 个实例）
// 文件：rtl/gcm_ctl/gcm_ctl.sv
// 依据：doc/microarch_v0.3.md §2 M6；doc/decision_log.md D-2026-12-07-12/13/14；
//       doc/m6_gcm_ctl_concurrency_conflict_2026-12-07.md（M7 端口核对/E 落位/stride-3 论证）；
//       接口基准 = rtl/gcm_axis_if/gcm_axis_if.sv（M7）、rtl/ghash_core/ghash_core.sv（M5，
//       小豪 BUG-M5-A~D 修复后形态，块序 i_blk_data[m*128 +: 128]=块 m〔R-M6-4〕）、
//       rtl/gcm_ctr/gcm_ctr.sv（M4）、rtl/sm4_enc_core/sm4_enc_core.sv（M3）。
// 职责：① SOP/包长/TLAST 边界管理 + E2（PKT_LEN 一致性）/E3/E5/verify_fail 脉冲（本模块）；
//       ② AAD→载荷切段（TUSER.AAD_LEN，8b≤255B〔D-7〕）；
//       ③ Tag 发射（ENC）/比对与 verify_fail 门控（DEC，失败不出明文）；
//       ④ 旁路直通（包边界采样〔②-8〕）；⑤ 上下文包边界生效（旧钥 bank〔②-6〕）；
//       ⑥ 多流交错调度：stride-3 窗口组轮转 + M5 流级节流预留口（R-M6-1 待裁决，
//          降级态=包原子处理+stride-3 节流，见自审 §7）【设计提案】；
//       ⑦ E_K(J0) 空闲槽调度（R-6①：数据优先、J0 顺延、电平保持至注入）；
//       ⑧ M7 描述符接口：结果流+TLAST 结论（concl/tag/sid）〔D-2026-12-07-13〕。
// 命名：doc/naming_dictionary.md v1.4；状态常量 ST_ 前缀；常量全大写。
//-----------------------------------------------------------------------------


module gcm_ctl
  // 〔lint清零 D-2026-12-08-7〕显式导入（排除 STREAM_NUM/MAX_PKT_BYTES）：
  //   避免与本模块同名 parameter 形成 VARHIDDEN；模块参数语义不变（顶层透传覆盖）
  import sm4_gcm_pkg::AAD_LEN_W, sm4_gcm_pkg::BLK_W, sm4_gcm_pkg::DATA_W,
         sm4_gcm_pkg::PKT_LEN_W, sm4_gcm_pkg::SID_W, sm4_gcm_pkg::TAG_W,
         sm4_gcm_pkg::TUSER_W;
#(
    parameter int STREAM_NUM    = 4,     // 流数 N=4〔②-22〕
    parameter int MAX_PKT_BYTES = 65536, // 最大包长 64KB〔D-2026-12-04-8〕
    parameter int DIR_DEC       = 0,     // 0=ENC 实例，1=DEC 实例（每方向 1 个〔微架构 §1.2〕）
    parameter int ENC_LAT       = 33,    // M3 流水延迟（捕获 1+轮 32）
    parameter int BEAT_FIFO_DEPTH = 8,   // 载荷等待 FIFO（吸收 KS 延迟）
    parameter int KS_FIFO_DEPTH   = 16   // keystream 组 FIFO
) (
    input  logic                    clk_data,       // 数据域时钟 200MHz
    input  logic                    rst_data_n,     // 异步低有效、同步释放
    input  logic                    i_soft_rst,     // C4 软复位（同步后，高有效）

    // ================= M7 块流输入（o_core_* → 本模块）〔M7 对内接口〕 =================
    input  logic [DATA_W-1:0]       i_blk_tdata,
    input  logic [DATA_W/8-1:0]     i_blk_tkeep,
    input  logic [DATA_W/8-1:0]     i_blk_tstrb,
    input  logic                    i_blk_tlast,
    input  logic [TUSER_W-1:0]      i_blk_tuser,    // 48b（ICD §3，仅 SOP 拍有效）
    input  logic                    i_blk_sop,
    input  logic [PKT_LEN_W-1:0]    i_blk_pkt_byte_cnt, // M7 字节累计（E2 比对用）
    input  logic                    i_blk_valid,
    output logic                    o_blk_tready,   // 反压 M7（不吞数据〔规则 §4.5〕）

    // ============ M7 结果流/描述符接口（i_res_* ← 本模块）〔D-2026-12-07-13〕 ============
    // 描述符 = {起址,字节数,拍数}（M7 写侧内部生成）+ {SID,concl,Tag}（本模块 @TLAST 供）
    output logic [DATA_W-1:0]       o_res_tdata,
    output logic [DATA_W/8-1:0]     o_res_tkeep,
    output logic                    o_res_tlast,
    output logic                    o_res_valid,
    input  logic                    i_res_tready,
    output logic                    o_res_concl,    // TLAST 拍：1=放行 0=丢弃
    output logic [TAG_W-1:0]        o_res_tag,      // TLAST 拍（ENC，GHASH 完成）
    output logic [SID_W-1:0]        o_res_sid,      // TLAST 拍：包 SID（i_res_*_sid）

    // ============ M7 期望 Tag 流（DEC：o_exp_tag_dec_* → 本模块 → M5）〔U-2/U-3〕 ============
    input  logic                    i_exp_tag_valid,
    input  logic [TAG_W-1:0]        i_exp_tag_data,
    input  logic [SID_W-1:0]        i_exp_tag_sid,
    output logic                    o_exp_tag_ready, // sid 不匹配=迟到/早到时反压

    // ================= M4 gcm_ctr 接口 =================
    output logic                    o_pkt_start,
    output logic [SID_W-1:0]        o_pkt_sid,
    output logic [PKT_LEN_W-1:0]    o_pkt_payload_blocks, // 载荷块数（PKT_LEN-AAD_LEN 换算）
    output logic                    o_ctr_blk_adv,
    output logic                    o_ctr_blk_last,
    input  logic [BLK_W-1:0]        i_ctr_j0,
    input  logic                    i_ctr_j0_valid,
    input  logic [4*BLK_W-1:0]      i_ctr_blocks,
    input  logic [3:0]              i_ctr_valid,
    input  logic [SID_W-1:0]        i_ctr_sid,
    input  logic                    i_ctr_err_len,  // M4 E1 兜底脉冲（汇 M10）

    // ================= M3 sm4_enc_core 接口 =================
    output logic                    o_enc_blk_adv,
    output logic [4*BLK_W-1:0]      o_enc_blk_data,
    output logic [3:0]              o_enc_blk_valid,
    output logic [SID_W-1:0]        o_enc_sid,
    output logic [BLK_W-1:0]        o_j0_data,      // J0 插槽注入（电平保持至注入）
    output logic                    o_j0_valid,
    output logic [SID_W-1:0]        o_j0_sid,
    input  logic [4*BLK_W-1:0]      i_enc_blocks,   // keystream（ENC_LAT 拍后）
    input  logic [3:0]              i_enc_valid,
    input  logic [SID_W-1:0]        i_enc_sid,
    input  logic [BLK_W-1:0]        i_j0_enc,       // E_K(J0) 回收
    input  logic                    i_j0_enc_valid,
    input  logic [SID_W-1:0]        i_j0_enc_sid,

    // ================= M5 ghash_core 接口 =================
    output logic                    o_gh_blk_adv,
    output logic [4*BLK_W-1:0]      o_gh_blk_data,
    output logic [3:0]              o_gh_blk_valid,
    output logic                    o_gh_tlast,
    output logic [TUSER_W-1:0]      o_gh_tuser,
    output logic [BLK_W-1:0]        o_gh_y_init,
    input  logic                    i_gh_blk_ready,
    output logic [BLK_W-1:0]        o_gh_j0_enc,
    output logic                    o_gh_j0_valid,
    output logic [SID_W-1:0]        o_gh_j0_sid,
    input  logic [BLK_W-1:0]        i_gh_tag_calc,
    input  logic                    i_gh_tag_valid,
    input  logic [1:0]              i_gh_phase,
    output logic [BLK_W-1:0]        o_tag_exp,
    output logic                    o_tag_exp_valid,
    output logic [SID_W-1:0]        o_tag_exp_sid,   // §4：期望 Tag 按流标签（M5 流级改造）
    input  logic                    i_tag_match,
    input  logic                    i_tag_match_valid,
    input  logic [SID_W-1:0]        i_tag_match_sid,
    input  logic [SID_W-1:0]        i_gh_tag_sid,    // Tag 计算完成的流标签（§4）
    // R-M6-1 预留：M5 流级节流（裁决 a 后接 o_blk_ready_strm；裁决 b 时顶层接全 1）
    input  logic [STREAM_NUM-1:0]   i_gh_strm_ready,

    // ================= M2 上下文/bank =================
    input  logic [STREAM_NUM-1:0]   i_rk_bank_sel,
    input  logic [STREAM_NUM-1:0]   i_rk_valid,
    output logic [STREAM_NUM-1:0]   o_ctx_idle,

    // ================= 配置（C3 双 FF 后，包边界采样〔②-8〕） =================
    input  logic                    i_cfg_mode,     // 0=GCM 1=旁路
    input  logic                    i_cfg_core_en,

    // ================= Tag 发射（R-M6-2：三线保留，接口评审待裁决） =================
    output logic                    o_tag_valid,
    output logic [TAG_W-1:0]        o_tag_data,
    output logic [SID_W-1:0]        o_tag_sid,

    // ================= 错误输出（E2/E3/E5/verify_fail 脉冲在 M6〔分工〕） =================
    output logic                    o_err_len_overflow, // E1：M4 兜底转发 + R-M6-3 零载荷拒包
    output logic                    o_err_len_mismatch, // E2
    output logic                    o_err_aad_zero,     // E3
    output logic                    o_verify_fail,      // E4 脉冲
    output logic                    o_verify_fail_sticky,// E4 粘滞
    output logic                    o_err_sid_invalid,  // E5（仅 N<4 生效〔U-4〕）
    input  logic                    i_vf_clr,           // M8 W1C 清粘滞

    // ================= 观测/联动 =================
    output logic                    o_bypass,
    output logic                    o_ctx_sw,
    output logic [12:0]             o_dbg_fsm_state // {i_gh_phase, ST 独热 11b}（ICD 0x48 预留）
);

    // =====================================================================
    // 常量：TUSER 位域（ICD §3）+ FSM 独热编码（微架构 §2 M6 状态名）
    // =====================================================================
    localparam int TU_SOP_LSB  = 0;
    localparam int TU_ERR_LSB  = 1;
    localparam int TU_SID_LSB  = 2;
    localparam int TU_PLEN_LSB = 4;
    localparam int TU_ALEN_LSB = 40;

    localparam logic [10:0] ST_CTL_IDLE    = 11'h001;
    localparam logic [10:0] ST_CTL_SOP     = 11'h002;
    localparam logic [10:0] ST_CTL_AAD     = 11'h004;
    localparam logic [10:0] ST_CTL_PAYLOAD = 11'h008;
    localparam logic [10:0] ST_CTL_FLUSH   = 11'h010;
    localparam logic [10:0] ST_CTL_TAG     = 11'h020;
    localparam logic [10:0] ST_CTL_CMP     = 11'h040;
    localparam logic [10:0] ST_CTL_DONE    = 11'h080;
    localparam logic [10:0] ST_CTL_REJ     = 11'h100;
    localparam logic [10:0] ST_CTL_DROP    = 11'h200;
    localparam logic [10:0] ST_CTL_BYP     = 11'h400;

    // BEAT_FIFO/keystream 缓冲参数（时序逻辑 B 使用；DEF-2026-12-09-6 声明序前置）
    localparam int BF_AW = 6;                  // BEAT_FIFO 深 64（≥ENC_LAT 在途余量）
    localparam int KS_AW = 12;                 // keystream 字节缓冲 4KB（33 拍在途）

    // =====================================================================
    // TUSER 解码（仅 SOP 拍采样〔ICD §3〕）
    // =====================================================================
    wire                  w_tu_err  = i_blk_tuser[TU_ERR_LSB];
    wire [SID_W-1:0]      w_tu_sid  = i_blk_tuser[TU_SID_LSB +: SID_W];
    wire [PKT_LEN_W-1:0]  w_tu_plen = i_blk_tuser[TU_PLEN_LSB +: PKT_LEN_W];
    wire [AAD_LEN_W-1:0]  w_tu_alen = i_blk_tuser[TU_ALEN_LSB +: AAD_LEN_W];

    // 拍接受（反压不吞数据：仅握手成功拍推进）
    wire w_acc = i_blk_valid && o_blk_tready;

    // SOP 入口检查组合量〔微架构 §2 M6 异常路径〕
    wire w_j_rej   = (w_tu_plen > PKT_LEN_W'(MAX_PKT_BYTES))  // >64KB（M7 首报，防御纵深）
                  || w_tu_err                                  // TUSER.err=1（M7 首报）
                  || (w_tu_plen == {{(PKT_LEN_W-AAD_LEN_W){1'b0}}, w_tu_alen}); // 零载荷〔R-M6-3〕
    wire w_j_e1z   = (w_tu_plen == {{(PKT_LEN_W-AAD_LEN_W){1'b0}}, w_tu_alen}); // 零载荷归 E1 类
    wire w_j_e3    = (w_tu_alen == '0);                        // AAD_LEN=0〔②-3〕
    wire w_j_e5    = (STREAM_NUM < 4) && (w_tu_sid >= SID_W'(STREAM_NUM)); // E5 条件化〔U-4〕
    wire w_j_byp   = i_cfg_mode || !i_cfg_core_en;             // 旁路/未使能→直通〔②-8〕

    // =====================================================================
    // 控制字寄存（每方向 2 组：当前包 + 已锁旧钥在途包〔②-6〕）
    // 字段：SID / PKT_LEN / AAD_LEN / bypass / 旧钥 bank 号
    // =====================================================================
    logic [SID_W-1:0]     w_cur_sid;
    logic [PKT_LEN_W-1:0] w_cur_plen;
    logic [AAD_LEN_W-1:0] w_cur_alen;
    logic                 w_cur_byp;
    logic                 w_cur_bank, w_old_bank;  // 旧钥 bank 号〔②-6〕
    logic                 w_cur_drop;   // 本包丢弃标记（E2/E3/E5 任一置位）

    // 切段字节计数（AAD 8b 收窄〔D-7〕；载荷 36b）
    logic [AAD_LEN_W-1:0]  w_aad_left;

    logic [PKT_LEN_W-1:0]  w_pl_blkcnt;   // 载荷块数（含尾块）
    // DEF-2026-12-08-5 ③域复核：载荷块数组合直算（SOP 拍 TUSER 现算）。
    // M4 在 i_pkt_start 同拍采样 i_payload_blocks（gcm_ctr:132），而 w_pl_blkcnt
    // 同拍才装载（:387）晚 1 拍→M4 锁存旧值（首包=0）→w_blk_rem=0→o_ctr_valid=0
    // →M3 零接收〔sm4_enc_core:501〕→w_ks_cnt=0→w_head_ok 恒 0。
    wire [PKT_LEN_W-1:0]   w_pl_blkcnt_n = (w_tu_plen
                                 - {{(PKT_LEN_W-AAD_LEN_W){1'b0}}, w_tu_alen}
                                 + {{(PKT_LEN_W-4){1'b0}}, 4'd15}) >> 4;

    // 错误脉冲寄存（1 拍脉冲；E4 粘滞）
    logic w_e1_r, w_e2_r, w_e3_r, w_e4_r, w_e5_r;
    logic w_vf_sticky_r;

    // 上下文 bank 变更检测（o_ctx_sw：换钥/上下文切换事件〔②-6〕）
    logic [STREAM_NUM-1:0] w_bank_q, w_vld_q;
    // 每流在途包计数（o_ctx_idle 用）
    logic [1:0] w_infl [0:STREAM_NUM-1];
    // DEF-2026-12-09-6 C1-a：收口拍应保留的「下一包已入账组」字节数 + SOP epoch 打标
    logic [KS_AW:0] w_ks_keep;
    logic           w_ks_ep;
    logic           w_bf_ep [0:(1<<BF_AW)-1];

    // FSM
    logic [10:0] w_state, w_state_n;
    // SOP 拍分支锁存（ST_CTL_SOP 态译码用〔微架构 §2 M6〕）
    logic w_br_rej, w_br_e3, w_br_e5, w_br_byp, w_br_last;

    // 整改①②：本拍生效控制量（SOP 拍取 TUSER 现值，非 SOP 拍取锁存值）
    // —— 发射/接纳路径禁用锁存旧值，消除 SOP 拍旧包竞态；SOP 接纳不再被
    //    IDLE 态调度门控封死（w_eff_sid 使 w_sched_ok 在 IDLE+SOP 拍可成立）
    wire [SID_W-1:0] w_eff_sid  = i_blk_sop ? w_tu_sid : w_cur_sid;
    wire             w_eff_byp  = i_blk_sop ? w_j_byp  : w_cur_byp;
    wire             w_eff_rej  = i_blk_sop ? w_j_rej  : (w_state == ST_CTL_REJ);
    wire             w_eff_drop = i_blk_sop ? (w_j_e3 || w_j_e5) : w_cur_drop;
    // 整改⑤：E2 命中组合量（含单拍包；TLAST 拍结论正确性依赖）
    wire             w_e2_hit   = w_acc && i_blk_tlast && !w_eff_rej && !w_eff_byp
                                  && (i_blk_pkt_byte_cnt
                                      != (i_blk_sop ? w_tu_plen : w_cur_plen));
    // GHASH 保持寄存器（整改①②：接纳/发射解耦 + 随拍控制量锁存）
    logic [DATA_W-1:0]   w_hold_data;
    logic [DATA_W/8-1:0] w_hold_keep;
    logic                w_hold_tlast;
    logic [TUSER_W-1:0]  w_hold_tuser;
    logic                w_hold_valid;
    logic [SID_W-1:0]    w_hold_sid;   // 锁存 sid（调度判定用，避免组合环）
    logic                w_hold_load;  // 本拍装载
    logic w_sched_ok;     // 该流在其相位槽 + M5 流级许可
    wire w_gh_fire   = w_hold_valid && w_sched_ok && i_gh_blk_ready; // 发射拍
    wire w_hold_room = !w_hold_valid || w_gh_fire;                    // 保持寄存器空位
    wire w_eff_sopdrop = i_blk_sop ? (w_j_e3 || w_j_e5) : (w_br_e3 || w_br_e5);
    wire w_hold_need   = !w_eff_byp && !w_eff_rej && !w_eff_sopdrop;

    // Tag/比对事件（sid 级，多流在途就绪〔R-M6-1〕）
    logic [TAG_W-1:0]  w_tag_reg [0:STREAM_NUM-1];
    logic [STREAM_NUM-1:0] w_tag_vld;
    logic [STREAM_NUM-1:0] w_tag_rdy;   // R1：Tag 提交令牌（置=i_gh_tag_valid/清=包尾弹出）
    logic [STREAM_NUM-1:0] w_match_vld, w_match_res;
    // stride-3 调度（chunk C 驱动）
    logic w_gh_grant;
    logic [STREAM_NUM-1:0] w_idle_vec;

    // =====================================================================
    // FSM：ST_CTL_IDLE→SOP→AAD→PAYLOAD→FLUSH→TAG/CMP→DONE + REJ/DROP/BYP
    // 独热 + default；全态异步复位回 IDLE〔规则 §4.3〕
    // =====================================================================
    always_comb begin
        w_state_n = w_state;
        case (w_state)
            ST_CTL_IDLE: begin
                if (w_acc && i_blk_sop) w_state_n = ST_CTL_SOP;
            end
            ST_CTL_SOP: begin    // 采样 TUSER、入口检查、上下文锁定、旁路判定〔微架构〕
                // DEF-2026-12-08-1 DEF-A：SOP=TLAST 单拍包在 SOP 态按分支终端直接
                // 收口（复用各分支 TLAST 退出目标），防 FSM 滞留 BYP/DROP/REJ
                if (w_br_rej)                    w_state_n = w_br_last ? ST_CTL_DONE : ST_CTL_REJ;
                else if (w_br_e3 || w_br_e5)     w_state_n = w_br_last ? ST_CTL_DONE : ST_CTL_DROP;
                else if (w_br_byp)               w_state_n = w_br_last ? ST_CTL_DONE : ST_CTL_BYP;
                else if (w_br_last)              w_state_n = ST_CTL_FLUSH;
                else if (w_cur_alen != '0)       w_state_n = ST_CTL_AAD;
                else                             w_state_n = ST_CTL_PAYLOAD;
            end
            ST_CTL_AAD: begin
                if (w_acc) begin
                    if (i_blk_tlast)                  w_state_n = ST_CTL_FLUSH;
                    // DEF-2026-12-08-2 ①（条件错修复）：w_aad_left=本拍消耗后剩余 AAD
                    // 字节；剩余 <128B（不足 2 拍）→ 下一拍必含载荷字节，转 PAYLOAD
                    else if (w_aad_left <= AAD_LEN_W'(127)) w_state_n = ST_CTL_PAYLOAD;
                end
            end
            ST_CTL_PAYLOAD: begin
                if (w_acc && i_blk_tlast) w_state_n = ST_CTL_FLUSH;
            end
            ST_CTL_FLUSH: begin   // 尾窗/长度块冲刷（M5 内部收口〔BUG-M5-C〕，单拍过桥）
                w_state_n = (DIR_DEC != 0) ? ST_CTL_CMP : ST_CTL_TAG;
            end
            ST_CTL_TAG: begin     // ENC：登记 Tag 发射（sid 级事件，见 §4）
                if (w_tag_vld[w_cur_sid]) w_state_n = ST_CTL_DONE;
            end
            ST_CTL_CMP: begin     // DEC：等期望 Tag 比对事件
                if (w_match_vld[w_cur_sid]) w_state_n = ST_CTL_DONE;
            end
            ST_CTL_DONE:   w_state_n = ST_CTL_IDLE;
            ST_CTL_REJ: begin     // 吞掉至 TLAST（不入库不输出）
                if (w_acc && i_blk_tlast) w_state_n = ST_CTL_DONE;
            end
            ST_CTL_DROP: begin    // 数据继续流转，包尾 concl=0（不入 GHASH、不产生 Tag〔TC-AAD-2〕）
                // DEF-2026-12-08-1 DEF-C 连带：drop 拍不进 GHASH 无 Tag/Match 事件，
                // TLAST 直达 DONE 回收（原 FLUSH→TAG/CMP 会永久等待）
                if (w_acc && i_blk_tlast) w_state_n = ST_CTL_DONE;
            end
            ST_CTL_BYP: begin     // 原文直通至 TLAST 包尾交付，不出 Tag
                if (w_acc && i_blk_tlast) w_state_n = ST_CTL_DONE;
            end
            default: w_state_n = ST_CTL_IDLE;
        endcase
    end

    // =====================================================================
    // 时序逻辑 A：控制字寄存 / 切段计数 / 错误脉冲 / 上下文 bank / 在途计数
    // =====================================================================
    // E4 粘滞置位组合预告（供 W1C 优先级）
    logic w_e4_r_next;
    always_comb begin
        w_e4_r_next = i_tag_match_valid && (i_tag_match_sid == w_cur_sid)
                      && !i_tag_match && (w_state == ST_CTL_CMP);
    end

    integer si;
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_cur_sid  <= '0;
            w_cur_plen <= '0;
            w_cur_alen <= '0;
            w_cur_byp  <= 1'b0;
            w_cur_bank <= 1'b0; w_old_bank <= 1'b0;
            w_cur_drop <= 1'b0;
            w_br_rej <= 1'b0; w_br_e3 <= 1'b0; w_br_e5 <= 1'b0;
            w_br_byp <= 1'b0; w_br_last <= 1'b0;
            w_aad_left <= '0;
            w_pl_blkcnt <= '0;
            w_e1_r <= 1'b0; w_e2_r <= 1'b0; w_e3_r <= 1'b0;
            w_e4_r <= 1'b0; w_e5_r <= 1'b0;
            w_vf_sticky_r <= 1'b0;
            for (si = 0; si < STREAM_NUM; si++) begin
                w_infl[si]    <= 2'd0;
                w_tag_reg[si] <= '0;
            end
            w_tag_vld   <= '0;
            w_tag_rdy   <= '0;
            w_match_vld <= '0;
            w_match_res <= '0;
            w_ks_ep     <= 1'b0;   // DEF-2026-12-09-6 C1-a：与 :403 翻转同块统一驱动
            w_state     <= ST_CTL_IDLE;
        end
        else if (i_soft_rst) begin
            w_state     <= ST_CTL_IDLE;
            w_ks_ep     <= 1'b0;   // DEF-2026-12-09-6 C1-a：与 :403 翻转同块统一驱动
            w_cur_drop  <= 1'b0;
            w_aad_left  <= '0;
            w_e1_r <= 1'b0; w_e2_r <= 1'b0; w_e3_r <= 1'b0;
            w_e4_r <= 1'b0; w_e5_r <= 1'b0;
            w_vf_sticky_r <= 1'b0;
            w_tag_vld   <= '0;
            w_tag_rdy   <= '0;
            w_match_vld <= '0;
            for (si = 0; si < STREAM_NUM; si++)
                w_infl[si] <= 2'd0;
        end
        else begin
            w_state <= w_state_n;

            w_e1_r <= 1'b0;
            w_e2_r <= 1'b0;
            w_e3_r <= 1'b0;
            w_e4_r <= 1'b0;
            w_e5_r <= 1'b0;

            // E4 粘滞（W1C：i_vf_clr 优先）〔IF-6〕
            if (i_vf_clr)         w_vf_sticky_r <= 1'b0;
            else if (w_e4_r_next) w_vf_sticky_r <= 1'b1;

            // DEF-2026-12-08-2 ①（递减缺失修复）：AAD 字节计数按拍消耗递减
            // （64B/拍，饱和归零）；w_aad_left 语义=本拍消耗后剩余 AAD 字节，
            // SOP 拍由下方控制字锁存装载覆盖（装载值已含 SOP 拍消耗）
            if (w_acc && (w_aad_left != '0))
                w_aad_left <= (w_aad_left > AAD_LEN_W'(64)) ?
                              (w_aad_left - AAD_LEN_W'(64)) : '0;

            // SOP 拍：控制字锁存 + 入口检查〔微架构 §2 M6〕
            if (w_acc && i_blk_sop && (w_state == ST_CTL_IDLE)) begin
                w_old_bank <= w_cur_bank;   // 在途包按旧钥〔②-6〕
                w_cur_sid  <= w_tu_sid;
                w_cur_plen <= w_tu_plen;
                w_cur_alen <= w_tu_alen;
                w_cur_byp  <= w_j_byp;
                w_cur_bank <= i_rk_bank_sel[w_tu_sid];
                // DEF-2026-12-08-2 ①：装载值含 SOP 拍消耗（64B/拍，饱和）
                w_aad_left <= (w_tu_alen > AAD_LEN_W'(64)) ?
                              (w_tu_alen - AAD_LEN_W'(64)) : '0;

                w_pl_blkcnt <= w_pl_blkcnt_n;   // DEF-2026-12-08-5 ③域复核：与组合直算同源
                w_ks_ep     <= ~w_ks_ep;        // DEF-2026-12-09-6 C1-a：epoch 翻转（BF 拍随写打标）
                w_cur_drop <= w_j_e3 || w_j_e5;
                w_br_rej   <= w_j_rej;
                w_br_e3    <= w_j_e3;
                w_br_e5    <= w_j_e5;
                w_br_byp   <= w_j_byp;
                w_br_last  <= i_blk_tlast;
                if (w_j_e1z) w_e1_r <= 1'b1;   // 零载荷 REJ〔R-M6-3〕
                if (w_j_e3)  w_e3_r <= 1'b1;
                if (w_j_e5)  w_e5_r <= 1'b1;
            end

            // E2：TLAST 拍 PKT_LEN 与字节累计一致性〔②-7〕
            // 整改⑤：单拍包（SOP=TLAST）同检——比较值取本拍生效 PKT_LEN
            if (w_e2_hit) begin
                w_e2_r     <= 1'b1;
                w_cur_drop <= 1'b1;
            end

            // E4：DEC 比对失败事件
            if (w_e4_r_next) w_cur_drop <= 1'b1;

            // M4 超限兜底脉冲转发（E1 汇 M10）
            if (i_ctr_err_len) w_e1_r <= 1'b1;

            // Tag/比对事件按流锁存（R-M6-1 流级）
            // R1（DEF-2026-12-09-6 §13）：包尾弹出清提交令牌；置位语句在后（同拍
            // 置>清），防 byp/drop 同拍弹出吞掉本拍新提交令牌
            if (o_res_valid && i_res_tready && o_res_tlast)
                w_tag_rdy[o_res_sid] <= 1'b0;   // 弹出项 sid=o_res_sid（声明序免前移）
            if (i_gh_tag_valid) begin
                w_tag_reg[i_gh_tag_sid] <= i_gh_tag_calc;
                w_tag_vld[i_gh_tag_sid] <= 1'b1;
                w_tag_rdy[i_gh_tag_sid] <= 1'b1;   // R1：GHASH 提交置位
            end
            if (i_tag_match_valid) begin
                w_match_vld[i_tag_match_sid] <= 1'b1;
                w_match_res[i_tag_match_sid] <= i_tag_match;
            end
            if (w_state == ST_CTL_DONE) begin
                w_tag_vld[w_cur_sid]   <= 1'b0;
                w_match_vld[w_cur_sid] <= 1'b0;
            end

            // 每流在途包计数
            if (w_acc && i_blk_sop && (w_state == ST_CTL_IDLE))
                w_infl[w_tu_sid] <= w_infl[w_tu_sid] + 2'd1;
            if (w_state == ST_CTL_DONE)
                w_infl[w_cur_sid] <= w_infl[w_cur_sid] - 2'd1;
        end
    end

    // =====================================================================
    // 时序逻辑 B：M4/M3 数据通路 + E_K(J0) 空闲槽调度（R-6①）+ 结果流
    // =====================================================================
    // ---- J0 空闲槽调度（R-6①：同拍数据优先、J0 顺延、电平保持至注入）----
    logic              w_j0_pend;      // J0 待注入
    logic [BLK_W-1:0]  w_j0_r;
    logic [SID_W-1:0]  w_j0_sid_r;
    // 本拍 M3 数据接收（数据优先判定）
    wire w_m3_data = o_enc_blk_adv && (o_enc_blk_valid != 4'b0);
    // J0 注入拍：J0 待发且本拍无数据 → M3 侧注入（其契约：非数据拍 + i_j0_valid=1）
    wire w_j0_inject = w_j0_pend && !w_m3_data;

    // ---- 结果流：BEAT_FIFO + keystream 字节流（载荷字节按序 XOR）----
    // BF_AW/KS_AW 已前置声明（常量区，DEF-2026-12-09-6 声明序）
    logic [DATA_W-1:0]     w_bf_data [0:(1<<BF_AW)-1];
    logic [DATA_W/8-1:0]   w_bf_keep [0:(1<<BF_AW)-1];
    logic [DATA_W/8-1:0]   w_bf_mask [0:(1<<BF_AW)-1];    // 1=载荷字节（需 XOR）
    logic                  w_bf_last [0:(1<<BF_AW)-1];
    logic                  w_bf_drop [0:(1<<BF_AW)-1];
    logic                  w_bf_byp  [0:(1<<BF_AW)-1];
    logic [SID_W-1:0]      w_bf_sid  [0:(1<<BF_AW)-1];
    logic [BF_AW:0]        w_bf_cnt;
    logic [BF_AW-1:0]      w_bf_wp, w_bf_rp;

    logic [7:0]            w_ks_mem [0:(1<<KS_AW)-1];
    logic [KS_AW-1:0]      w_ks_wp, w_ks_rp;
    logic [KS_AW:0]        w_ks_cnt;

    logic [PKT_LEN_W-1:0]  w_pkt_pos;          // 包内字节偏移（段切分基准）

    // 载荷字节掩码（流字节序 = 块 m 字节 b = tdata[m*128+(15-b)*8]，同 M5〔R-M6-4〕）
    function automatic logic [DATA_W/8-1:0] f_pay_mask(
        input logic [PKT_LEN_W-1:0] base,
        input logic [AAD_LEN_W-1:0] alen,
        input logic [PKT_LEN_W-1:0] plen,
        input logic                 byp
    );
        logic [DATA_W/8-1:0] v_m;
        logic [PKT_LEN_W-1:0] v_pos;
        v_m = '0;
        for (int m = 0; m < 4; m++) begin
            for (int b = 0; b < 16; b++) begin
                v_pos = base + PKT_LEN_W'(m*16) + PKT_LEN_W'(b);
                v_m[m*16 + b] = !byp && (v_pos >= {{(PKT_LEN_W-AAD_LEN_W){1'b0}}, alen})
                                && (v_pos < plen);
            end
        end
        return v_m;
    endfunction

    function automatic logic [6:0] f_pop64(input logic [DATA_W/8-1:0] v);
        logic [6:0] c;
        c = '0;
        for (int k = 0; k < 64; k++) c = c + 7'(v[k]);
        return c;
    endfunction

    // DEF-2026-12-08-4（res 写出侧零气泡）：载荷拍推进口径——含载荷字节的收拍在任意态
    // （AAD 混合段拍、alen≤64 后的纯载荷拍）均推进 M4/M3。原口径限定 ST_CTL_PAYLOAD，
    // 零气泡 2 拍包（alen=64）载荷拍落 AAD 态被收→0 推进→0 keystream→w_head_ok 恒 0→
    // BF 队头永卡、res 断流（OBSERVED res=1/res_tlast=0）。与 BF 掩码（f_pay_mask）同口径：
    // 字节区间 [base,base+64) 与 [alen,plen) 有交且非 byp/drop/rej。
    wire [PKT_LEN_W-1:0] w_eff_base = (i_blk_sop && (w_state == ST_CTL_IDLE))
                                      ? PKT_LEN_W'(0) : w_pkt_pos;
    wire [PKT_LEN_W-1:0] w_eff_plen = i_blk_sop ? w_tu_plen : w_cur_plen;
    wire [AAD_LEN_W-1:0] w_eff_alen = i_blk_sop ? w_tu_alen : w_cur_alen;
    wire w_beat_pay = !(w_eff_byp || w_eff_drop || w_eff_rej)
                      && (w_eff_base < w_eff_plen)
                      && ((w_eff_base + PKT_LEN_W'(64))
                          > {{(PKT_LEN_W-AAD_LEN_W){1'b0}}, w_eff_alen});
    // DEF-2026-12-08-5 ③（ADV-SOP 同拍契约）：adv 推迟 2 拍再发 M4——SOP 接纳拍含载荷
    // （1≤alen<64/单拍包）时 adv 与 pkt_start 同拍落 M4 IDLE 态被丢、last 同丢（单拍包
    // M4 滞留 RUN）；M4 契约 pkt_start@T→J0@T+1→RUN@T+2（gcm_ctr.sv :18），推迟 2 拍后
    // adv 恒落 RUN 态。②混合拍（alen%64≠0）adv 原落 J0 态被丢→KS 组生成缺 4 块域同修。
    // ①发射与推迟 adv 同拍脉冲（M3 接收拍=adv&&valid〔sm4_enc_core:501〕），消除
    // w_beat_pay 电平在停顿/气泡拍重复发射同一 CTR 组（b_j 消费 b_{j-1} 组错位）。
    logic w_adv_q1, w_adv_q2;            // adv 推迟 +1/+2 拍
    logic w_adv_last_q1, w_adv_last_q2;  // 随 adv 推迟的 tlast 标记
    wire  w_adv_in  = w_acc && w_beat_pay;
    wire  w_adv_out = w_adv_q2;

    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_j0_pend  <= 1'b0;
            w_j0_r     <= '0;
            w_j0_sid_r <= '0;
        end
        else if (i_soft_rst) begin
            w_j0_pend <= 1'b0;
        end
        else begin
            // ---- J0 捕获/注入（数据优先，J0 顺延，电平保持至注入〔R-6①〕）----
            if (i_ctr_j0_valid && !w_j0_pend) begin
                w_j0_pend  <= 1'b1;
                w_j0_r     <= i_ctr_j0;
                w_j0_sid_r <= w_cur_sid;
            end
            else if (w_j0_inject) begin
                w_j0_pend <= 1'b0;   // 本拍无数据 = 注入拍，撤销保持
            end
        end
    end

    // =====================================================================
    // 组合：M4/M3/M5 接口驱动
    // =====================================================================
    // ---- M4 gcm_ctr：包启动 + 载荷块数 + 块消费 ----
    assign o_pkt_start         = w_acc && i_blk_sop && (w_state == ST_CTL_IDLE)
                                 && !w_j_rej && !w_j_e3 && !w_j_e5 && !w_j_byp
                                 && i_rk_valid[w_tu_sid];
    assign o_pkt_sid           = (i_blk_sop && (w_state == ST_CTL_IDLE))
                                 ? w_tu_sid : w_cur_sid;  // DEF-2026-12-09-4 ①：SOP 拍组合直算
                                 // 采样（同 :555 ③先例），消除包 2+ 旧锁存 sid 致 w_ks_push 全拒
    // DEF-2026-12-08-5 ③域复核：pkt_start 同拍输出组合值（M4 同拍采样），
    // 其余拍回退寄存值（w_pl_blkcnt 自 T+1 起同值，仅供观察/保持 ICD 口径）
    assign o_pkt_payload_blocks= (i_blk_sop && (w_state == ST_CTL_IDLE))
                                 ? w_pl_blkcnt_n : w_pl_blkcnt;
    assign o_ctr_blk_adv       = w_adv_out;  // DEF-2026-12-08-5 ③：w_beat_pay 判据保留（DEF-4 口径），
                                             // 发射推迟 2 拍恒落 M4 RUN 态（原同拍 accept 发射落 IDLE/J0 被丢）
    assign o_ctr_blk_last      = o_ctr_blk_adv && w_adv_last_q2;  // last 随 adv 同拍推迟（单拍包不丢）

    // ---- M3 sm4_enc_core：CTR 块转发（M4→M3）+ J0 插槽 + sid ----
    assign o_enc_blk_adv   = o_ctr_blk_adv;
    assign o_enc_blk_data  = i_ctr_blocks;
    assign o_enc_blk_valid = w_adv_out ? i_ctr_valid : 4'b0;  // DEF-2026-12-08-5 ①：与推迟 adv 同拍脉冲
                                             // （原 w_beat_pay 电平：停顿/气泡拍重复发射同一 CTR 组→KS 流多 64B 错位）
    assign o_enc_sid       = i_ctr_sid;
    assign o_j0_data       = w_j0_r;
    assign o_j0_valid      = w_j0_pend;   // 电平保持直至注入〔R-6①〕
    assign o_j0_sid        = w_j0_sid_r;

    // ---- M5 ghash_core：块流发射（整改①②：经 GHASH 保持寄存器，接纳与
    //      调度解耦——SOP 接纳仅依赖保持寄存器空位，不依赖调度就绪；
    //      sid/byp/drop/tuser 随拍锁存于保持寄存器，消除 SOP 旧包竞态）----
    // 块序契约 [m*128 +: 128]=块 m〔R-M6-4〕
    assign o_gh_blk_adv   = w_gh_grant;
    assign o_gh_blk_data  = w_hold_data;
    assign o_gh_blk_valid = w_hold_valid ?
                            {|w_hold_keep[48 +: 16], |w_hold_keep[32 +: 16],
                             |w_hold_keep[16 +: 16], |w_hold_keep[ 0 +: 16]} : 4'b0;
    assign o_gh_tlast     = w_hold_tlast;
    assign o_gh_tuser     = w_hold_tuser;
    assign o_gh_y_init    = '0;           // 每包 Y=0〔标准〕
    assign o_gh_j0_enc    = i_j0_enc;     // E_K(J0) 回收转发（M3→M5）
    assign o_gh_j0_valid  = i_j0_enc_valid;
    assign o_gh_j0_sid    = i_j0_enc_sid;

    // ---- DEC 期望 Tag 转发（M7 → M5）----
    assign o_tag_exp      = i_exp_tag_data;
    assign o_tag_exp_valid= i_exp_tag_valid;
    assign o_tag_exp_sid  = i_exp_tag_sid;
    assign o_exp_tag_ready= 1'b1;         // 直通（M5 侧锁存由其比对契约承担）

    // =====================================================================
    // 组合：结果流输出级（BEAT_FIFO 队头 ⊕ keystream 字节流，按序取）
    // =====================================================================
    logic [DATA_W-1:0]   w_res_xor;
    logic [6:0]          w_head_need;   // 队头载荷字节数
    logic                w_head_ok;     // keystream 字节足够
    logic [KS_AW-1:0]    w_ks_rp_next;

    always_comb begin
        w_head_need = f_pop64(w_bf_mask[w_bf_rp]);
        w_head_ok   = (w_bf_cnt != '0)
                      && ((KS_AW+1)'({1'b0, w_head_need}) <= w_ks_cnt
                          || (w_head_need == '0));
        w_res_xor   = w_bf_data[w_bf_rp];
        w_ks_rp_next = w_ks_rp;
        // 队头拍逐字节：掩码位=1 的字节按序取 keystream 流字节 XOR
        for (int m = 0; m < 4; m++) begin
            for (int b = 0; b < 16; b++) begin
                if (w_bf_mask[w_bf_rp][m*16 + b]) begin
                    w_res_xor[m*128 + (15-b)*8 +: 8] =
                        w_bf_data[w_bf_rp][m*128 + (15-b)*8 +: 8] ^ w_ks_mem[w_ks_rp_next];
                    w_ks_rp_next = w_ks_rp_next + KS_AW'(1);
                end
            end
        end
    end

    assign o_res_tdata  = w_res_xor;
    assign o_res_tkeep  = w_bf_keep[w_bf_rp];
    assign o_res_tlast  = w_bf_last[w_bf_rp];
    // R1（DEF-2026-12-09-6 §13）：非 byp/drop 包尾（Tag 字段拍）须待本包
    // i_gh_tag_valid 提交令牌后放行，消除读出先于写入的 per-sid 残留竞态；
    // byp/drop 包不出 Tag（旁路 '0/concl=0）不设闸不置令牌，恒零等待
    wire w_tag_wait = w_bf_last[w_bf_rp] && !w_bf_byp[w_bf_rp]
                      && !w_bf_drop[w_bf_rp] && !w_tag_rdy[w_bf_sid[w_bf_rp]];
    assign o_res_valid  = w_head_ok && !w_tag_wait;
    // 结论：丢弃标记 或 DEC 比对失败包尾 = 0〔描述符结论〕
    assign o_res_concl  = !(w_bf_drop[w_bf_rp]
                            || ((DIR_DEC != 0) && w_bf_last[w_bf_rp]
                                && !w_match_res[w_bf_sid[w_bf_rp]]));
    assign o_res_tag    = w_bf_byp[w_bf_rp] ? '0 : w_tag_reg[w_bf_sid[w_bf_rp]]; // 旁路不出 Tag〔②-8〕
    assign o_res_sid    = w_bf_sid[w_bf_rp];     // i_res_*_sid〔D-13 会签〕

    // =====================================================================
    // 组合：观测/联动输出
    // =====================================================================
    // 整改①：SOP 接纳路径不依赖调度就绪——仅依赖保持寄存器空位（REJ 吞噬恒收）
    // DEF-2026-12-08-1 DEF-A：下一包 SOP 仅在 IDLE 态接纳（DONE→IDLE 回收后再接
    // 下一包），防新包 SOP 拍被旧包收口过程吞掉不锁存
    assign o_blk_tready = (w_state == ST_CTL_REJ) ? 1'b1 :
                          ((w_bf_cnt != (BF_AW+1)'(1<<BF_AW))  // DEF-2026-12-09-1 修复A：BF 空位检查取代 i_res_tready，破冷启动互锁（首拍接纳不依赖下游 grant）
                           && (!w_hold_need || w_hold_room)
                           && (w_state != ST_CTL_SOP)  // DEF-2026-12-08-4：SOP 译码拍不收任何拍（零气泡第 2 拍防吞/防孤儿）
                           && (!i_blk_sop || (w_state == ST_CTL_IDLE)));
    // 次生②返工〔D-2026-12-09-13〕：o_bypass=纯配置源 w_j_byp〔②-8 i_byp_*「旁路配置」口径〕。
    // M7 在其输入 FIFO pop 侧 SOP 拍锁存（该拍=M6 SOP 接纳拍，同拍同源，零窗口一致）；
    // 原 w_eff_byp 驱动在 M7 push 拍=M6 上一包锁存值（滞后一包）已废。
    assign o_bypass     = w_j_byp;
    assign o_ctx_idle   = w_idle_vec;   // chunk C 组合
    assign o_verify_fail        = w_e4_r;
    assign o_verify_fail_sticky = w_vf_sticky_r;
    assign o_err_len_overflow   = w_e1_r;
    assign o_err_len_mismatch   = w_e2_r;
    assign o_err_aad_zero       = w_e3_r;
    assign o_err_sid_invalid    = w_e5_r;
    assign o_dbg_fsm_state      = {i_gh_phase, w_state};

    // ---- Tag 发射三线（R-M6-2：暂保留，接口评审待裁决）----
    assign o_tag_valid = (w_state == ST_CTL_TAG) && w_tag_vld[w_cur_sid];
    assign o_tag_data  = w_tag_reg[w_cur_sid];
    assign o_tag_sid   = w_cur_sid;

    // ---- o_ctx_sw：bank 变更/换钥事件脉冲 ----
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_bank_q <= '0;
            w_vld_q  <= '0;
        end
        else begin
            w_bank_q <= i_rk_bank_sel;
            w_vld_q  <= i_rk_valid;
        end
    end
    assign o_ctx_sw = |((w_bank_q ^ i_rk_bank_sel) | (w_vld_q ^ i_rk_valid))
                      | (w_old_bank ^ w_cur_bank);

    // =====================================================================
    // 时序逻辑 C：BEAT_FIFO/keystream 写入、M4 发射节奏、stride-3 调度器
    // 【设计提案，D-12 / R-M6-1 裁决 A / P1-P2 契约】
    //   调度硬契约（P2）：同流窗口发射间隔恰 3 拍（相位槽固定）；
    //   缺窗时该槽整段留空、不得他流填入（宁空勿填）；
    //   第 4 流仅在前三流整段空闲（无在途包）时轮入空槽（stride-3 轮转）。
    // =====================================================================

    logic [1:0]       w_slot;         // 相位槽 0..2 自由轮转（P2 相位基准）

    // 装载判定：块流拍装载（REJ/BYP 拍不进 GHASH，不装载）
    // DEF-2026-12-08-1 DEF-C：E3/E5 drop 包整包不进 GHASH（含多拍：非 SOP 拍经
    // w_br_e3/w_br_e5 排除），与 w_hold_need 同口径〔TC-AAD-2〕
    always_comb begin
        w_hold_load = w_acc && !w_eff_byp && !w_eff_rej && !w_eff_sopdrop;
    end

    // 相位槽→流映射：流 s 固定槽 s（s<3）；流 3 借用整段空闲流的槽（stride-3 轮转）
    // 整改①②：判定基于保持寄存器锁存 sid（组合环 free；SOP 接纳不被调度封死）
    always_comb begin
        w_sched_ok  = 1'b0;
        if (w_hold_valid) begin
            if (w_hold_sid < SID_W'(STREAM_NUM-1)) begin
                // 流 0..2：固定相位槽 = sid，间隔恰 3〔P2〕
                w_sched_ok = (w_slot == 2'(w_hold_sid)) && i_gh_strm_ready[w_hold_sid];
            end
            else begin
                // 流 3：仅前三流整段空闲（无在途包）时轮入当前槽〔stride-3〕
                w_sched_ok = (w_infl[0] == 2'd0) && (w_infl[1] == 2'd0)
                             && (w_infl[2] == 2'd0)
                             && i_gh_strm_ready[w_hold_sid];
            end
        end
    end

    // GHASH 发射（缺窗宁空勿填：不满足即空槽，不切他流）
    // 整改①②：发射源=保持寄存器（随拍锁存），接纳仅依赖保持寄存器空位

    assign w_gh_grant = w_gh_fire;
    // 保持寄存器空位（本拍发出即空）
    // 需要 GHASH 通道的拍（REJ 吞噬/SOP 拍 E3/E5 整包不进 GHASH〔TC-AAD-2〕）

    // 每流在途空闲向量（M2 换钥排队用）
    always_comb begin
        for (int s = 0; s < STREAM_NUM; s++) begin
            w_idle_vec[s] = (w_infl[s] == 2'd0)
                            && !(w_acc && i_blk_sop && (w_tu_sid == SID_W'(s)));
        end
    end

    // keystream 写入（回流按记录 sid 认领；字序同 [m*128] 块序〔R-M6-4〕）
    logic w_ks_push;
    always_comb begin
        // DEF-2026-12-09-6 C1-b：在途组放宽——M3 回流带记录 sid，除当前包外，
        // BF 队头在排包（收口包）的在途回流同样放行（串行 FSM 下回流序=BF 写序，
        // 恒与消费序对齐）；原仅收 w_cur_sid 丢收口包尾组（每包 3~5 组）。
        w_ks_push = (i_enc_valid != 4'b0)
                    && ((i_enc_sid == w_cur_sid)
                        || ((w_bf_cnt != '0) && (i_enc_sid == w_bf_sid[w_bf_rp])));
    end
    // 下一包组判定（epoch 不同于 BF 队头拍 = 晚于收口包 SOP 的回流）+ 含同拍有效量
    wire w_ks_push_new = w_ks_push && (w_bf_cnt != '0) && (w_ks_ep != w_bf_ep[w_bf_rp]);
    wire [KS_AW:0] w_ks_keep_nx = w_ks_keep + (w_ks_push_new ? (KS_AW+1)'(64) : (KS_AW+1)'(0));

    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_bf_cnt <= '0; w_bf_wp <= '0; w_bf_rp <= '0;
            w_ks_wp <= '0; w_ks_rp <= '0; w_ks_cnt <= '0;
            w_ks_keep <= '0;   // DEF-2026-12-09-6 C1-a（w_ks_ep 复位移至状态块统一驱动，消 ICPD 双驱动）
            w_pkt_pos <= '0;
            w_adv_q1 <= 1'b0; w_adv_q2 <= 1'b0;
            w_adv_last_q1 <= 1'b0; w_adv_last_q2 <= 1'b0;
            w_slot <= 2'd0;
            w_hold_valid <= 1'b0;
            w_hold_data <= '0; w_hold_keep <= '0;
            w_hold_tlast <= 1'b0; w_hold_tuser <= '0;
            w_hold_sid <= '0;
        end
        else if (i_soft_rst) begin
            w_bf_cnt <= '0; w_bf_wp <= '0; w_bf_rp <= '0;
            w_ks_wp <= '0; w_ks_rp <= '0; w_ks_cnt <= '0;
            w_ks_keep <= '0;   // DEF-2026-12-09-6 C1-a（w_ks_ep 复位移至状态块统一驱动，消 ICPD 双驱动）
            w_pkt_pos <= '0;
            w_adv_q1 <= 1'b0; w_adv_q2 <= 1'b0;
            w_adv_last_q1 <= 1'b0; w_adv_last_q2 <= 1'b0;
            w_hold_valid <= 1'b0;
        end
        else begin
            w_slot   <= (w_slot == 2'd2) ? 2'd0 : (w_slot + 2'd1); // 相位槽轮转

            // DEF-2026-12-08-5 ③：adv/tlast 推迟 2 拍（≥pkt_start+2=RUN 态，M4 恒可收）
            w_adv_q1 <= w_adv_in;
            w_adv_q2 <= w_adv_q1;
            w_adv_last_q1 <= w_adv_in && i_blk_tlast;
            w_adv_last_q2 <= w_adv_last_q1;

            // ---- GHASH 保持寄存器（整改①②）：装载/发射，sid 随拍锁存 ----
            if (w_hold_load) begin
                w_hold_data  <= i_blk_tdata;
                w_hold_keep  <= i_blk_tkeep;
                w_hold_tlast <= i_blk_tlast;
                w_hold_tuser <= i_blk_tuser;
                w_hold_sid   <= w_eff_sid;
                w_hold_valid <= 1'b1;
            end
            else if (w_gh_fire) begin
                w_hold_valid <= 1'b0;
            end

            // ---- BEAT_FIFO 写入（REJ 吞噬拍不写〔微架构〕）----
            // DEF-2026-12-08-2 ③：改本拍生效量 w_eff_rej——REJ 包首拍（SOP 拍，
            // state=IDLE）同样不写 BF，防孤儿拍破坏 res 流 framing
            if (w_acc && !w_eff_rej) begin
                w_bf_data[w_bf_wp] <= i_blk_tdata;
                w_bf_keep[w_bf_wp] <= i_blk_tkeep & i_blk_tstrb; // 有效字节=TKEEP&TSTRB〔ICD §2.2 同值〕
                w_bf_mask[w_bf_wp] <= f_pay_mask(
                        (i_blk_sop && (w_state == ST_CTL_IDLE))
                        ? PKT_LEN_W'(0) : w_pkt_pos,  // DEF-2026-12-08-2 ②：SOP 拍基址=0，不用旧包 w_pkt_pos
                        (i_blk_sop ? w_tu_alen : w_cur_alen),
                        (i_blk_sop ? w_tu_plen : w_cur_plen),
                        w_eff_byp || w_eff_drop || w_eff_rej);  // DEF-B：本拍生效值
                w_bf_last[w_bf_wp] <= i_blk_tlast;
                w_bf_drop[w_bf_wp] <= w_eff_drop || w_e2_hit;  // 整改②：本拍生效值
                w_bf_byp[w_bf_wp]  <= w_eff_byp;               // 整改②：本拍生效值
                w_bf_sid[w_bf_wp]  <= (i_blk_sop && (w_state == ST_CTL_IDLE))
                                      ? w_tu_sid : w_cur_sid;
                w_bf_ep[w_bf_wp]  <= (i_blk_sop && (w_state == ST_CTL_IDLE))
                                      ? ~w_ks_ep : w_ks_ep;  // DEF-2026-12-09-6 C1-a
                w_bf_wp   <= w_bf_wp + 1;
                if (!(o_res_valid && i_res_tready && (w_bf_cnt != '0)))
                    w_bf_cnt <= w_bf_cnt + 1;
            end

            // ---- 包内字节偏移推进（掩码基准）----
            if (w_acc) begin
                if (i_blk_sop && (w_state == ST_CTL_IDLE))
                    w_pkt_pos <= PKT_LEN_W'(64);
                else
                    w_pkt_pos <= w_pkt_pos + PKT_LEN_W'(64);
            end

            // ---- keystream 写入（每有效 lane 16B，块序流字节序）----
            if (w_ks_push) begin
                for (int m = 0; m < 4; m++) begin
                    if (i_enc_valid[m]) begin
                        for (int b = 0; b < 16; b++) begin
                            w_ks_mem[w_ks_wp + KS_AW'(m*16 + b)] <=
                                i_enc_blocks[m*BLK_W + (15-b)*8 +: 8];
                        end
                    end
                end
                w_ks_wp   <= w_ks_wp + KS_AW'(64);
            end

            // ---- DEF-2026-12-09-6 C1-a：下一包已入账组计数（收口拍保留量）----
            if (o_res_valid && i_res_tready && o_res_tlast) w_ks_keep <= '0;
            else if (w_ks_push_new)                         w_ks_keep <= w_ks_keep_nx;

            // ---- BF 弹出（结果流被 M7 收走）----
            if (o_res_valid && i_res_tready) begin
                w_bf_rp   <= w_bf_rp + 1'b1;
                w_ks_rp   <= w_ks_rp_next;
                // DEF-2026-12-09-2 根因：同拍 push+pop 时上方 push 侧被 !pop 门控不加、本侧却恒减
                // → w_bf_cnt 净 -1 系统性低估 → o_blk_tready(:638) 满判据失效 → BF 物理溢出覆写
                //   w_bf_last → res 流丢 TLAST → M7 ST_OUT_CHECK 不可达 → 描述符不 push → 读侧不出队
                //   → 存转缓冲涨满冻结（in_beats=1024+8+2=1034，out_beats=0）。
                // 修复：同拍 push（w_acc && !w_eff_rej）时抑制本侧递减，占用数同拍净 0。
                if ((w_bf_cnt != '0) && !(w_acc && !w_eff_rej)) w_bf_cnt <= w_bf_cnt - 1;
                if (o_res_tlast) begin
                    // 包尾收口：残留 keystream（尾块填充）清零〔按序流契约〕
                    // DEF-2026-12-08-5 ①（同拍 push 归零域）：同拍 push 的新包首组写在
                    // 旧 wp（上方写口），收口基址改跟随写入址——原固定 wp=64/cnt=64 假定
                    // 写在 0..63，读侧归零后从 0 读到旧包残留（新包首组错位）；非同拍全零
                    // DEF-2026-12-09-6 C1-a：清零改「在途组入账后再清」——仅丢旧包残留
                    // （R=cnt-keep），已入账的下一包组保留（rp=新组起点、cnt=keep、wp 随写口）；
                    // keep=0（下一包未入账）退化为原全清语义（DEF-4 ② 包尾联动域不动）
                    w_ks_cnt <= w_ks_keep_nx;
                    w_ks_rp  <= w_ks_wp + (w_ks_push ? KS_AW'(64) : KS_AW'(0))
                                - KS_AW'(w_ks_keep_nx);
                    w_ks_wp  <= w_ks_push ? (w_ks_wp + KS_AW'(64)) : w_ks_wp;
                end
                else begin
                    // DEF-2026-12-08-5 ①：KS 消费入账（原 cnt 只加不减，w_head_ok 恒松，
                    // 弹出可超前在写域读旧值→KS 缺失/值不符）；净入账=同拍 push-消费
                    // DEF-2026-12-09-4 ②：结存累加正确式（原 64-need 丢旧结存，包尾 ~4 拍
                    // 饿死→TLAST 不弹→out_beats=0；同拍 push 用累加而非置数，位宽显式扩展）
                    w_ks_cnt <= ((KS_AW+1)'(w_ks_cnt)
                                 + (w_ks_push ? (KS_AW+1)'(64) : (KS_AW+1)'(0))
                                 - (KS_AW+1)'(w_head_need));
                end
            end
            else if (w_ks_push) begin
                w_ks_cnt <= w_ks_cnt + (KS_AW+1)'(64);
            end
        end
    end
endmodule
