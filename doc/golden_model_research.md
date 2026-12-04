# SM4-GCM 标准文本与开源 golden 模型 调研报告

> 项目：SM4-GCM 算法核（纯 RTL，100G 目标）
> 调研人：小高（算法与建模）｜日期：2026-12-04
> 范围：②-1 国密 SM4-GCM 标准/规范文本候选；②-2/③-4 开源 golden 模型候选；顺带记录国密测评向量获取渠道。
> 边界声明：本报告为纯网络调研产物。**未下载/复制任何第三方代码进仓库**；**未虚构任何标准编号**——凡调研未获得原文的内容一律标注「未获取」，不做推测。

---

## 0. 结论摘要

1. **标准文本**：国内 SM4-GCM 的规范依据呈「1 个模式国标 + N 个协议行标」结构：
   - 模式/机制层：**GB/T 36624-2018《信息技术 安全技术 可鉴别的加密机制》**（修改采用 ISO/IEC 19772:2009，附录数据示例改用 SM4）是 GCM 机制的国标依据；
   - 协议层：**GM/T 0024-2023《SSL VPN 技术规范》**、**GM/T 0022-2023《IPSec VPN 技术规范》**（及 GB/T 38636-2020 TLCP）在协议中引用 SM4-GCM；
   - 业界实现（GmSSL、RFC 8998 生态）的算法内核**实际按 NIST SP 800-38D 的 GCM 规范执行**（RFC 8998 §3.5.1 明文规定），国标 GB/T 36624-2018 为国内合规文本。两者的 GF(2^128) 乘法 bit-order 是否逐字等同**未获取原文，待核验**（见 §1.4 风险）。
2. **golden 模型**：推荐排序（仅供选型参考，**最终由用户拍板**）：
   **① GmSSL（C，Apache-2.0）→ ② emmansun/gmsm（Go，MIT）→ ③ OpenSSL 3.x（C，Apache-2.0）**。
   三者均支持 SM4-GCM 加密+解密+Tag 验证；①为主模型、②③为独立交叉基准的组合可最大化互操作置信度。
3. **测评向量**：公开渠道有限。GB/T 36624-2018 附录（SM4 数据示例）是最接近「国密官方 SM4-GCM 向量」的公开文本来源；正式「国密测评向量」未发现公开下载渠道（见 §3）。

---

## 1. 国密 SM4-GCM 标准/规范文本候选（对应 ②-1 / R1.2）

### 1.1 候选对比表

| # | 标准编号 | 名称 | 发布机构 | 发布/实施年份 | 与 SM4-GCM 的关系 | bit-order / IV-J0 约定获取情况 |
|---|---|---|---|---|---|---|
| S1 | **GB/T 36624-2018** | 信息技术 安全技术 可鉴别的加密机制（ISO/IEC 19772:2009, MOD） | 国家市场监督管理总局、国家标准化管理委员会 | 2018-09-17 发布 / 2019-04-01 实施 | **GCM 机制的国标正文依据**；规定 5 种可鉴别加密机制，附录数据示例改用 SM4 算法 | GF(2^128) 乘法 bit-order 约定：**未获取**（正文未拿到，不推测）；IV/J0 处理：**未获取** |
| S2 | **GM/T 0024-2023** | SSL VPN 技术规范（代替 GM/T 0024-2014） | 国家密码管理局（公告第 45 号） | 2023-12-04 发布 / 2024-06-01 实施 | 协议层引用 SM4-GCM：新增 GCM 密码套件（如 ECC_SM4_GCM_SM3），记录层 AEAD 标注「符合 GB/T 36624-2018」（第三方标准介绍页转述，正文原文未直接核验） | **未获取** |
| S3 | **GM/T 0022-2023** | IPSec VPN 技术规范（代替 GM/T 0022-2014） | 国家密码管理局（同批公告第 45 号） | 2023-12-04 发布 / 2024-06-01 实施 | IPSec ESP 场景 SM4-GCM 用法（公开二手资料称被引用，正文细节未获取） | **未获取** |

配套（非候选，仅登记）：
- SM4 本体：GB/T 32907-2016（≡ GM/T 0002-2012），已在需求 1.1 定案。
- 标识：GM/T 0006-2023《密码应用标识规范》定义 SGD_SM4_GCM = 0x02000400、OID 1.2.156.10197.1.104.10（来源：GM/T 0006-2023 标准文本 PDF 公开节选）。
- GB/T 17964-2021《信息安全技术 分组密码算法的工作模式》**不含 GCM**（其 9 种模式为 ECB/CBC/CFB/OFB/CTR/XTS/HCTR/BC/OFBNLF），GCM 见 GB/T 36624-2018——GM/Y 5001《密码标准使用指南》明确此分工。
- GB/T 38636-2020《信息安全技术 传输层密码协议（TLCP）》中也定义了 GCM 分组加密模式（来源：密码行业标准化技术委员会「密码标准常见问题解释（第 4 期）」官方答复）。

### 1.2 各候选来源链接

- GB/T 36624-2018：
  - 标准信息（英文版样张首页/前言/范围）：https://www.chinesestandard.net/PDF-EN/GBT36624-2018EN-P06P-H5002H-975113.pdf
  - 标准号/采标关系（ISO/IEC 19772:2009, MOD；附录数据示例改用 SM4）出自该样张 Foreword。
  - 目录/备案信息：https://www.tccia.org.cn/488/18675 （序号 151）
- GM/T 0024-2023：
  - 国家密码管理局公告第 45 号（标准清单官方原文）：https://www.oscca.gov.cn/sca/xxgk/2023-12/23/content_1061160.shtml
  - 备案信息（发布/实施日期）：https://std.samr.gov.cn/hb/search/stdHBDetailed?id=1BF26B7AA003FD76E06397BE0A0A81D8
  - 引用 GB/T 36624-2018 的转述：https://www.antpedia.com/standard/en/1665826223.html
- GM/T 0022-2023：同公告第 45 号清单；协议内容转述见 https://gm.okpki.com/wiki/sm4-gcm-authenticated-encryption （二手来源，仅供参考）
- GB/T 32907-2016：https://std.samr.gov.cn/gb/search/gbDetailed?id=71F772D81199D3A7E05397BE0A0AB82A
- GM/T 0002-2012 英译本 PDF（gmbz.org.cn 官方）：http://www.gmbz.org.cn/upload/2025-01-23/1737625646289030731.pdf
- GM/Y 5001-2023《密码标准使用指南》（GCM 归属 GB/T 36624 的官方口径）：http://www.gmbz.org.cn/file/2023-12-12/a5b430b0-30a7-4845-bf32-cad9bb6a2005.pdf
- 密标委 FAQ（GCM 定义于 GB/T 36624-2018 与 GB/T 38636-2020 的官方答复）：http://www.gmbz.org.cn/main/postDetail.html?id=20220726020601

### 1.3 bit-order / IV-J0 约定要点（只记已核实事实）

1. **GF(2^128) 乘法 bit-order**：GB/T 36624-2018 正文中的 GCM 章节原文**未获取**，其 bit-order 表述（是否沿用 NIST SP 800-38D「最高位对应 x^127、块内字节大端」的映射）**待核验**。
   - 唯一的国标级 bit-order 公开线索是 GB/T 17964-2021 对 **XTS/HCTR** 的说明「变量最左侧为其最低位」（GM/Y 5001-2023 转述）——该约定**仅适用于 XTS/HCTR，不可外推到 GCM**。
2. **IV/J0 处理**：
   - 国密侧公开的参数约束线索：GM/T 0125.3-2022《JSON Web 密码应用语法规范 第 3 部分》表 3 规定 SGD_SM4_GCM：IV = 96 bit、Tag T = 128 bit、明文 M ≤ 2^39−256 bit、AAD A ≤ 2^64−1 bit（来源：标准文本 PDF 公开件 https://www.gmbz.org.cn/file/2023-06-21/a34ff879-563b-4e91-96ea-57e4c15c944a.pdf ）。这些限值与 NIST SP 800-38D 一致。
   - 96-bit IV 时 J0 = IV ‖ 0^31 ‖ 1 的构造：在 RFC 8998（TLS_SM4_GCM_SM3）中直接引用 NIST [GCM] 规范（https://www.rfc-editor.org/info/rfc8998 ，§3.5.1 "works as specified in [GCM], using SM4 as the block cipher"）。
3. **与 NIST SP 800-38D 的差异点**：**未获取**任何国密文本中与 SP 800-38D 存在算法级差异的明确描述。已核实的间接事实：GB/T 36624-2018 修改采用 ISO/IEC 19772:2009，差异仅列于规范性引用文件替换（ISO/IEC 18033-3 → GB/T 32907-2016 等）与结构调整、附录示例改 SM4——未见 GCM 运算规则被改动的记载。**但此为前言级信息，不等于逐条比对结论**。

### 1.4 业界实现实际遵循的文本（调研结论）

- **GmSSL**（guanzhi/GmSSL）README 明确支持 TLS_SM4_GCM_SM3 {0x00,0xC6} (RFC 8998)，而 RFC 8998 §3.5.1 规定 AEAD_SM4_GCM 按 NIST [GCM]（即 SP 800-38D）执行、仅把分组密码换成 SM4。
- 因此业界开源实现的 SM4-GCM **算法内核实际以 NIST SP 800-38D 为运算依据**；GB/T 36624-2018 是国内合规/检测依据，GM/T 0024-2023、GM/T 0022-2023 是协议场景依据。
- **给 R1.2 的落地建议（供裁决，不代决）**：验收比对以「SP 800-38D 语义 + 国密向量」双锁定——即 golden 模型与 RTL 都按 SP 800-38D 的 GCM 语义实现，用国密向量（GB/T 36624 附录）回归验证二者一致；若 GB/T 36624 附录向量与 SP 800-38D 语义计算结果不一致，则说明存在实质差异，届时升级为标准正文逐条比对专项。

---

## 2. 开源 golden 模型候选（对应 ②-2 / ③-4 / R1.4）

### 2.1 候选对比表

| # | 项目 | 语言 | 版本/活跃度 | 许可证 | 加密+解密+Tag 验证 | 国密向量兼容性线索 | 来源链接 |
|---|---|---|---|---|---|---|---|
| G1 | **GmSSL**（guanzhi/GmSSL） | C | 1,195 commits，持续活跃（v3.x 线） | **Apache-2.0** | ✅ 全部（sm4_gcm，EVP 流式接口） | 北大主导国密库，对齐 GB/T 32907、RFC 8998、TLCP；含独立 GHASH 实现 | https://github.com/guanzhi/GmSSL |
| G2 | **emmansun/gmsm** | Go | 3,463 commits，v0.45.x（2026-11 仍在发版） | **MIT** | ✅ 全部（cipher.NewGCM + sm4；Seal/Open） | 文档明确参考 GB/T 32907-2016 / GB/T 17964-2021；`SelfTest()` 自测含 SM4-GCM 向量 | https://github.com/emmansun/gmsm |
| G3 | **OpenSSL 3.x** | C | 持续活跃 | **Apache-2.0**（3.x） | ✅（EVP `sm4_gcm`）⚠ 需实际验证默认 provider 可用性 | 完全独立第三方实现，互操作背书强；与国密向量的兼容性**未验证** | https://github.com/openssl/openssl |
| G4 | **GmSSL-Python** | Python（ctypes） | 2.2.2（2023-10-12，PyPI），25 commits | **Apache-2.0** | ✅ 全部（Sm4Gcm 类，taglen 可配） | G1 的 Python 封装，与 G1 **同源非独立**；依赖 GmSSL 动态库 | https://github.com/GmSSL/GmSSL-Python |
| G5 | **Tongsuo-Project/tongsuo-python-sdk**（铜锁） | Python（底层 Tongsuo C 库） | 21 commits，一般 | **Apache-2.0**（仓库含 LICENSE.APACHE/LICENSE.BSD，GitHub 标注 Apache-2.0） | ✅ 全部（sm4_gcm 示例：加解密+AAD+Tag） | OpenSSL 系国密分支生态 | https://github.com/Tongsuo-Project/tongsuo-python-sdk |
| G6 | wolfSSL/wolfsm（+wolfSSL） | C | 73 commits，一般 | **许可不明**（wolfsm 仓库无 LICENSE 文件；宿主 wolfSSL 为 GPLv3/商业双授权，GPL 传染性风险高） | ✅（wolfSSL `--enable-sm4-gcm`） | 含 SM4-GCM 自测 | https://github.com/wolfSSL/wolfsm |

### 2.2 推荐排序与理由（选型由用户拍板，不代决）

| 排序 | 候选 | 排序理由 |
|---|---|---|
| 1 | **G1 GmSSL** | ① Apache-2.0 许可清晰、商用友好；② C 实现，逐块接口（EVP/内部 ghash 函数）容易翻译为 bit-true 模型并输出 GHASH 中间值；③ 国密生态事实标准，与国密向量/标准语义天然对齐；④ 加解密+Tag 验证齐全，可满足 R2.1/R2.2 双向比对 |
| 2 | **G2 emmansun/gmsm** | ① MIT 许可；② **与 G1 独立的第三方实现**，交叉比对价值高；③ 自带 SelfTest 与公开 hex 向量，可直接做冒烟基准；④ 活跃度最高。扣分项：Go→Python/逐块模型移植成本略高 |
| 3 | **G3 OpenSSL 3.x** | ① Apache-2.0；② 完全独立、业界互操作背书最强；③ 扣分项：SM4-GCM 默认可用性未核验（须在选型阶段实测）、内部 GHASH 中间值不易提取，仅适合整包级比对 |
| 4 | G4 GmSSL-Python | 与 G1 同源非独立，仅当需要 Python 快速原型时作 G1 的便捷封装 |
| 5 | G5 tongsuo-python-sdk | 可用但独立性与 Tongsuo 主库绑定；作为备选交叉库 |
| 6 | G6 wolfsm/wolfSSL | **许可不明 + GPLv3 传染风险**，除非商业授权，不建议引入 |

### 2.3 比对形式建议（供 ②-2 裁决参考，不代决）

- 建议「整包比对 + 逐块比对」两者：整包比对密文与 128b Tag；逐块比对 CTR 密钥流（R4.3 已要求前 N≥4 块）与 GHASH 中间值 y（R1.2 要求）。
- 逐块比对需要 golden 模型暴露中间值：G1（C）可通过薄封装导出；G2 可在 Go 侧打桩；G3 不适合。
- 比对激励建议「定向向量 + 随机向量」两者（国密向量定向回归 + 随机包长/AAD 长度覆盖 ②-3 的非对齐 AAD 用例）。

---

## 3. 国密测评向量的公开获取渠道（顺带记录）

| 渠道 | 内容 | 公开性 | 来源 |
|---|---|---|---|
| GB/T 36624-2018 附录（数据示例，**已改为 SM4 举例**） | SM4-GCM/CCM 等机制示例向量 | 标准文本需购买或在线预览（openstd.samr.gov.cn 可看 GB/T 文本）；英文样张见 chinesestandard.net | 样张 Foreword |
| GB/T 32907-2016 附录 A / GM/T 0002-2012 附录 | SM4 单块/密钥扩展示例向量 | 公开（gmbz.org.cn 有 GM/T 0002 英译 PDF） | http://www.gmbz.org.cn/upload/2025-01-23/1737625646289030731.pdf |
| GB/T 17964-2021 附录 B | SM4 各工作模式测试向量（**不含 GCM**） | 国标全文公开系统可在线预览 | https://openstd.samr.gov.cn/bzgk/std/newGbInfo?hcno=4F89D833626340B1F71068D25EAC737D |
| NIST CAVP | **无 SM4-GCM 向量**（未见任何 SM4-GCM 条目） | — | 调研未发现 |
| 商用密码检测中心（密标委，cstc@scctc.org.cn） | 正式「国密测评向量」 | **未发现公开下载渠道**，通常随产品检测由检测机构提供 | gmbz.org.cn 页面业务联系方式 |

> 注：需求 1.3 定「国密测评向量」为验收向量。若正式测评向量无法公开获取，建议以 GB/T 36624-2018 附录 SM4 示例 + GB/T 32907 附录 A 作为公开替代/子集，并向检测机构申请正式向量（此为风险提示，取舍报经理与晓意）。

---

## 4. 与需求条目的对应关系

| 需求条目 | 本报告支撑内容 | 状态 |
|---|---|---|
| R1.2（GCM bit-order 约定） | §1.3/§1.4：业界按 SP 800-38D 语义；GB/T 36624-2018 为国标依据但 bit-order 原文**未获取** | ⚠ 待用户定「以哪份文本的 bit-order 为仲裁」，并补标准正文核验 |
| R1.4（bit-true golden 模型） | §2：6 个候选、许可与能力齐备，推荐排序已给 | ⚠ **待用户拍板选型** |
| R1.3（国密测评向量） | §3：公开渠道清单与替代方案 | ⚠ 正式向量获取路径待用户/检测机构确认 |
| ②-2（比对形式/激励） | §2.3：建议整包+逐块、定向+随机 | ⚠ 待用户确认 |
| ③-4（golden 模型来源） | §2 | ⚠ 与 R1.4 同步待选型 |

---

## 5. 风险与未决项

1. **【高】GB/T 36624-2018 正文未获取**：GCM 章节的 GF(2^128) 乘法 bit-order、J0 构造、len(A)/len(C) 编码等关键约定无法逐条核验。禁止推测，须购买/调阅标准正文，或用「GB/T 36624 附录 SM4 向量 × SP 800-38D 语义计算」交叉实证二者是否一致。
2. **【高】golden 模型选型未拍板**（③-4/②-2/③-4 均系于此），R1.4 验证手段在选型前无法定义比对用例。
3. **【中】正式国密测评向量无公开获取渠道**：可能被迫以标准附录示例为公开向量集，与需求 1.3 的「国密测评向量」存在口径差，需用户确认可接受性。
4. **【中】G3 OpenSSL 的 SM4-GCM 默认可用性未经实测**（本次为纯调研，未搭建环境）；若选它做交叉库需先冒烟。
5. **【低】二手来源可靠性**：GM/T 0022/0024 的部分内容来自标准介绍站与行业 wiki 的转述（已在文中标注），正式引用前应以标准正文为准。
6. **流程性**：本报告不含任何代码引入；后续若选定模型，代码引入方式（子模块/独立环境安装）与许可合规审查建议随选型一并走晓意的 ICD/流程。

---

## 附：本次调研已尝试方案与过程记录

- 检索通道：websearch（关键词：SM4-GCM 国密标准、GM/T 0024-2023 GHASH、GB/T 36624 可鉴别加密机制、github SM4-GCM 实现、emmansun/gmsm license、wolfSSL/wolfsm license 等）+ webfetch 未使用（搜索摘要已含原文节选）。
- 一次 websearch 基础设施故障（tool.execution 报错，2 个查询失败），换用更短关键词后恢复，未超过「同一动作失败 2 次」阈值。
- 所有标准编号均可溯源到官方域名（oscca.gov.cn / std.samr.gov.cn / openstd.samr.gov.cn / gmbz.org.cn）或标准文本样张；无法溯源的均标注「未获取/转述」。
