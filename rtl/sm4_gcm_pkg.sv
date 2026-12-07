// =============================================================================
// 文件：rtl/sm4_gcm_pkg.sv（{PKG_FILE} 全局参数包初版）
// 模块：sm4_gcm_pkg（package，非可综合顶层，仅供引用）
// 功能：SM4-GCM 算法核全局参数/常量集中定义〔PROJECT_RULES §3：全局参数集中〕
// 依据：doc/icd_draft_v0.1.md（ICD v0.4）；寄存器映射已签字冻结
//       （D-2026-12-07-1 A：全局区 0x000-0x0FF + 4 流上下文 0x100+n*0x40）；
//       doc/microarch_v0.3.md；doc/SM4-GCM_需求卡_v0.1.md 裁决来源见各行标注。
// 约定：常量名全大写；仅放全局常量，模块私有常量留各模块 localparam。
// =============================================================================
package sm4_gcm_pkg;

  // ---- 全局结构参数〔事实表 / ①-3 / ②-22 / 答 3.1 / U-4〕----
  parameter int STREAM_NUM = 4;    // 流数 N=4〔②-22〕
  parameter int SID_W      = 2;    // TUSER.SID 位宽〔U-4 已签〕
  parameter int DATA_W     = 512;  // 数据通路位宽 512b @200MHz〔答 3.1〕
  parameter int BLK_W      = 128;  // SM4/GCM 分组块宽〔标准〕
  parameter int KEY_W      = 128;  // SM4 密钥位宽〔答 1.5〕
  parameter int IV_W       = 96;   // IV 位宽〔答 1.6〕
  parameter int TAG_W      = 128;  // Tag 位宽（仅 128b）〔答 1.5〕
  parameter int CNT_W      = 32;   // GCM 块计数字段位宽〔标准〕
  parameter int CNT32_W    = 32;   // 统计计数器位宽（32b 回绕）〔②-5 答〕

  // ---- TUSER 位段（总宽 48b〔ICD §3 已签〕）----
  //   [0]     SOP
  //   [1]     err（输入侧语义〔D-2026-12-04-7 已签〕）
  //   [3:2]   SID
  //   [39:4]  PKT_LEN 36b 字节粒度〔D-7 已签关闭〕
  //   [47:40] AAD_LEN 8b（AAD <= 255B〔D-2026-12-04-7〕）
  parameter int TUSER_W   = 48;
  parameter int AAD_LEN_W = 8;
  parameter int PKT_LEN_W = 36;

  // ---- 算法/系统边界〔标准 / 答 1.8 / D-2026-12-04-8〕----
  parameter logic [35:0] MAX_PAYLOAD_BLOCKS = 36'h0_FFFF_FFFE; // 载荷块数上限 2^32-2〔答 1.8〕
  parameter logic [31:0] MAX_PKT_BYTES      = 32'd65536;       // 最大包长 64KB〔D-2026-12-04-8〕
  parameter logic [31:0] MAX_AAD_BYTES      = 32'd255;         // AAD 上限 255B〔D-2026-12-04-7〕

  // ---- 配置通路〔ICD §1 IF-8〕----
  parameter int CFG_ADDR_W = 12;   // AXI-Lite ADDR=12b（D-2026-12-07-1 随寄存器映射生效）
  parameter int CFG_DATA_W = 32;   // AXI-Lite DATA=32b

  // ---- 寄存器地址常量（ICD §7，D-2026-12-07-1 A 签字冻结；改动走变更登记）----
  // 全局区（基址 0x000）
  parameter logic [11:0] ADDR_VERSION        = 12'h000;
  parameter logic [11:0] ADDR_CTRL           = 12'h004;
  parameter logic [11:0] ADDR_STATUS         = 12'h008;
  parameter logic [11:0] ADDR_ERR_FLAG       = 12'h00C;
  parameter logic [11:0] ADDR_ERR_MASK       = 12'h010;
  parameter logic [11:0] ADDR_ENC_PKT_CNT    = 12'h020;
  parameter logic [11:0] ADDR_DEC_PKT_CNT    = 12'h024;
  parameter logic [11:0] ADDR_TAG_FAIL_CNT   = 12'h028;
  parameter logic [11:0] ADDR_ERR_OVF_CNT    = 12'h02C;
  parameter logic [11:0] ADDR_ERR_MIS_CNT    = 12'h030;
  parameter logic [11:0] ADDR_ERR_AAD0_CNT   = 12'h034;
  parameter logic [11:0] ADDR_ERR_SID_CNT    = 12'h038;
  parameter logic [11:0] ADDR_PERF_BYTE_CNT  = 12'h03C;
  parameter logic [11:0] ADDR_DBG_LAST_SID   = 12'h040;
  parameter logic [11:0] ADDR_DBG_LAST_LEN   = 12'h044;
  parameter logic [11:0] ADDR_DBG_FSM_STATE  = 12'h048;
  parameter logic [11:0] ADDR_DBG_SNAP_TRIG  = 12'h04C;

  // 每流上下文区（n = 0..3，基址 0x100 + n*0x40〔②-22〕）
  parameter logic [11:0] ADDR_CTX_BASE       = 12'h100;
  parameter logic [11:0] ADDR_CTX_STRIDE     = 12'h040;
  parameter logic [11:0] CTX_OFF_KEY_W0      = 12'h000; // KEYn_W0..W3：+0x00..+0x0C
  parameter logic [11:0] CTX_OFF_KEY_W1      = 12'h004;
  parameter logic [11:0] CTX_OFF_KEY_W2      = 12'h008;
  parameter logic [11:0] CTX_OFF_KEY_W3      = 12'h00C;
  parameter logic [11:0] CTX_OFF_IV_INIT_W0  = 12'h010; // IV_INITn_W0..W2：+0x10..+0x18〔②-6〕
  parameter logic [11:0] CTX_OFF_IV_INIT_W1  = 12'h014;
  parameter logic [11:0] CTX_OFF_IV_INIT_W2  = 12'h018;
  parameter logic [11:0] CTX_OFF_CTRL        = 12'h01C; // CTX_CTRL：[0]KEY_VALID [1]IV_RELOAD
  parameter logic [11:0] CTX_OFF_STATUS      = 12'h020; // CTX_STATUS

endpackage : sm4_gcm_pkg
