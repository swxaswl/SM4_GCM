# GmSSL golden 离线向量环境 搭建与使用说明（golden_env_setup.md）

> 项目：SM4-GCM 算法核｜编制：小高（算法与建模）｜日期：2026-12-04｜状态：**已实测通过（10.10.30.100）**
> 方案：**B 离线向量生成器**（doc/verification_plan_draft_v0.1.md §2 已裁决 2026-04-12；D-2026-12-04-4 解除暂停后落地）
> 需求基线（2026-12-04 冻结）：golden=GmSSL（C/Apache-2.0）；IV 仅 96bit、Tag 仅 128bit、AAD 0 字节不支持、明文 0 字节不覆盖、超限（>2^32-2 块）报错、N=4 流（向量集单流语义）；6 中间值提取点。

---

## 1. 交付物清单与目录结构

```
tools/golden/                        # ← 入 git（GmSSL 源码不入 git）
├── gen_golden_vectors.c             # 向量生成器源码（自研 C，含三层自洽校验）
├── gen_all.sh                       # 一键复现脚本（编译→生成→自洽→两次 diff=0）
├── fetch_gmssl.sh                   # GmSSL 获取脚本（tarball + sha256 校验）
├── gmssl.version.lock               # 版本锁定文件（版本/commit/URL/sha256/许可证）
├── expected_file_format.md          # 期望文件格式定义（6 类中间值字段）
├── vectors/
│   ├── gcm_vectors_v0.txt           # 基线向量集 v0：76 条 SM4-GCM（定向 12 + 随机 64）
│   └── sm4_block_kat_v0.txt         # SM4 单块/密钥扩展 KAT（GB/T 32907-2016 附录 A，2 条）
└── selfcheck/
    └── gen_all_log.txt              # 自验记录（一键流程全量 log）
```

服务器侧（不入 git）：`/home/songwenlong/work/gmssl-build/GmSSL-3.2.0/`（GmSSL 源码+构建）、
`/home/songwenlong/work/SM4_GCM/tools/golden/`（同上目录的服务器副本，生成器在此编译运行）。

## 2. GmSSL 版本锁定

| 项 | 值 |
|---|---|
| 版本 | **GmSSL v3.2.0**（release 日期 2026-06-21） |
| tag / commit | `v3.2.0` → annotated tag `ed20e56a016013ca663a0c202ee5f96edf4bc9ad` → commit **`7c9f02904ef33e59c87b4f16621cc8fd434e7579`** |
| 获取地址 | https://github.com/guanzhi/GmSSL/archive/refs/tags/v3.2.0.tar.gz （GitHub 官方 codeload 渠道） |
| tarball sha256 | `b0bb50f935c1b35c614ff0a7f235b00520b86a3e9a659a681d77be6dadcb5d6b` |
| 许可证 | **Apache-2.0**（宽松许可，符合红线） |
| commit 来源 | GitHub API 查询记录（api.github.com/repos/guanzhi/GmSSL git/ref/tags） |
| 锁定文件 | `tools/golden/gmssl.version.lock`（唯一权威来源） |

## 3. 获取步骤（10.10.30.100 无外网，离线通道）

实测：10.10.30.100 上 `git ls-remote https://github.com/...` 与 `curl https://github.com` 均超时（RC_124/无输出）→ **服务器无外网**。获取流程：

1. **有外网主机**（开发机）执行 `bash tools/golden/fetch_gmssl.sh GmSSL-3.2.0.tar.gz`
   —— 下载 + sha256 当场校验（本次下载 1,217,500 字节，sha256 与锁定值一致）；
2. SFTP（paramiko 密码通道）上传 tarball 至 `/home/songwenlong/work/gmssl-build/`；
3. 服务器端校验+解压（实测 log 摘要）：
   ```
   $ echo "b0bb50f9...d5d6b  GmSSL-3.2.0.tar.gz" | sha256sum -c -
   GmSSL-3.2.0.tar.gz: OK
   $ tar xzf GmSSL-3.2.0.tar.gz
   （解出 GmSSL-3.2.0/{cmake,CMakeLists.txt,include,LICENSE,src,tests,tools,...}）
   ```
   注：GmSSL 源码只落服务器与开发机临时目录，**不入 git 仓库**。

## 4. 编译步骤（10.10.30.100 实测通过，log 摘要）

环境：`sansec / Ubuntu 22.04.5 LTS / gcc 11.2.0 / cmake 3.22.1 / 128 核`。

```bash
# 4.1 编译 GmSSL（一次性）
cd /home/songwenlong/work/gmssl-build/GmSSL-3.2.0
mkdir -p build && cd build
cmake .. -DCMAKE_BUILD_TYPE=Release
make -j$(nproc)

# 4.2 一键复现（编译生成器 + 生成 + 自洽 + 两次 diff，推荐入口）
cd /home/songwenlong/work/SM4_GCM/tools/golden
bash gen_all.sh /home/songwenlong/work/gmssl-build/GmSSL-3.2.0 ./vectors
```

实测 log 摘要（`selfcheck/gen_all_log.txt` 全文归档）：
```
== [1/5] 编译 GmSSL（若已编译则跳过）==
lrwxrwxrwx ... build/bin/libgmssl.so -> libgmssl.so.3
-rwxrwxr-x ... 1954320 build/bin/libgmssl.so.3.2
== [2/5] 编译生成器（链接 GmSSL 共享库，rpath 固化）==
-rwxrwxr-x ... 34304 build/gen_golden_vectors
== [3/5] 生成期望文件（run1）==
GEN OK: 76 GCM vectors + 2 SM4 block KAT written to ./vectors
GEN CROSSCHECK: all vectors verified against GmSSL sm4_gcm_encrypt/decrypt/ghash, mismatch=0
== [4/5] 自洽校验：生成→重读→比对 ==
CHECK: vectors=76, mismatch_vectors=0, mismatch_fields=0
SELFCHECK PASS: 生成→重读→比对 不一致数=0
== [5/5] 两次生成 diff=0 验证 ==
DIFF gcm_vectors_v0: OK (0 差异)
DIFF sm4_block_kat_v0: OK (0 差异)
== ALL PASS ==
```
> 备注：GmSSL 3.2.0 默认只构建共享库 `build/bin/libgmssl.so`（无 .a），生成器以 `-L.../build/bin -lgmssl -Wl,-rpath,...` 链接（第 1 次尝试静态链接路径失败后改为共享库方案，见 §8）。

## 5. 向量生成流程与基线向量集 v0

### 5.1 流程
```
gen_golden_vectors gen <outdir>
  ├─ 定向 12 条（GCM-D01..D12）：覆盖最小包/AAD 1,7,13B 非对齐/尾块非对齐/全 0、全 1 密钥/多块 AAD+PT
  ├─ 随机 64 条（GCM-R001..R064）：xorshift64* 种子 20261204 确定性生成，AAD∈[1,64]B、PT∈[1,128]B
  └─ 每条生成时与 GmSSL 一次性接口交叉校验（CT/Tag/y_final/解密明文 4 重比对，不一致即中止）
gen_golden_vectors check <file>   # 生成→重读→比对自洽校验
```

### 5.2 向量集构成（每条含完整 6 类中间值字段，格式见 expected_file_format.md）
| 集合 | 数量 | 来源标注 | 说明 |
|---|---|---|---|
| GCM-D01..D04, D09, D11 | 6 | GB/T 32907-2016 附录 A.1 **密钥** + IV/AAD/PT 自定（GmSSL 计算期望） | 标准锚定密钥 |
| GCM-D05..D08, D10, D12 | 6 | 自定输入 + GmSSL v3.2.0 计算期望 | 边界覆盖 |
| GCM-R001..R064 | 64 | 自定随机（seed=20261204）+ GmSSL 计算期望 | 随机补覆盖（TC-VEC-2） |
| GB32907-A1 / A2 | 2 | **GB/T 32907-2016 附录 A.1/A.2 期望值直接取自标准**（含 32 轮密钥标准值） | SM4 层 KAT（TC-ALG-1/2） |

### 5.3 随机向量数量估算依据（估算/自定）
- 回归时效口径：TB 读文件比对为纯比对开销，单条向量仿真约数十拍量级（PT≤128B ≈ 1~8 拍数据 + 比对），64 条随机 + 12 条定向在 VCS 上预计 < 1 min（**估算/自定**，无实测 TB 数据，以 INFRA-1 冒烟后修正）；
- 覆盖口径：AAD∈[1,64]B、PT∈[1,128]B 随机散布，配合定向边界（1/7/13B AAD、尾块非对齐），对 §2.2 六提取点全覆盖；如回归预算富余可加倍（改 `NUM_RANDOM` 重生成即可）。

### 5.4 GB/T 36624-2018 附录 SM4 示例：**获取受限**
标准正文/附录 C（数据示例）无公开获取渠道（预览仅前 5 页，附录 C 在 P29 起）——按需求基线预案**标注并以 GB/T 32907-2016 附录 A + GmSSL 自产向量先行**。待正文获取后补录（见 §7 风险 1）。GmSSL issue #1263 曾报告其与 GB/T 36624 协议数据不一致（用户 AAD 用法问题，已 closed），提示补录时须逐项核对输入约定。

## 6. 与 TC 对应关系

| TC | 用途 | 使用的向量/字段 | 状态 |
|---|---|---|---|
| TC-GLD-1 | 逐块比对（密钥流/中间值提取） | 全部 76 条：`KS`（前 N≥4 块，含 J0+1 起点）、`GHASH_Y`（逐块 y）、`RK`、`H` | 就绪 |
| TC-GLD-2 | 随机向量整包比对 | GCM-R001..R064：`CT`+`TAG` 整包 | 就绪 |
| TC-VEC-1 | 标准附录向量集全量回归 | GB32907-A1/A2（标准值直采）+ GCM-D01/D02/D03/D04/D09/D11（标准锚定密钥）；GB/T 36624 附录向量豁免登记（获取受限，§5.4） | 部分就绪（36624 待补） |
| TC-VEC-2 | GmSSL 随机向量补覆盖缺口 | GCM-R001..R064 | 就绪 |
| TC-GCM-2 | GB/T 36624-2018 附录 SM4 示例（bit-order 交叉实证） | **依赖 GB/T 36624 附录向量（获取受限）**；先行替代：GB32907-A1 密钥的 GCM 向量（D01..D04/D09/D11）可先走 Tag 一致比对 | 部分就绪（待补录） |
| TC-ALG-1/2 | SM4 已知答案/轮密钥 | GB32907-A1/A2：`CT`、`RK`（32 轮密钥期望值与标准附录 A.1 一致，生成器内置比对） | 就绪 |
| TC-CTR-1 | CTR 密钥流序列 | 全部 GCM 向量 `KS`（恒 ≥4 块） | 就绪 |
| TC-AAD-1 | AAD 1/7/13 字节非对齐 | GCM-D01(1B)/D02(7B)/D03(13B)/D11(13B) | 就绪 |

## 7. 自验记录与风险

### 7.1 自验结论（证据：`tools/golden/selfcheck/gen_all_log.txt`）
1. **GmSSL 交叉校验**：76 条向量逐条与 `sm4_gcm_encrypt/decrypt/ghash` 一次性接口比对（CT/Tag/y_final/解密明文），mismatch=0；
2. **自洽校验（生成→重读→比对）**：`check` 模式从落盘文件重读输入重算全部字段，vectors=76, mismatch_vectors=0, **mismatch_fields=0**；
3. **确定性**：同输入两次生成，两文件 diff=0（`DIFF ... OK (0 差异)`）；
4. **标准锚定**：KAT-1 单次加密 CT 与 GB/T 32907 附录 A.1 一致、KAT-2（10^6 迭代）CT 与附录 A.2 一致、32 轮密钥与附录 A.1 给出值逐项一致（生成器内置比对，不一致即报错）；
5. **字段完整性**：76/76 条含全部 18 字段（含 6 类中间值），本地抽查缺失=0。

### 7.2 风险与未决项
1. **【高】GB/T 36624-2018 附录 SM4 示例向量获取受限**：TC-GCM-2/TC-VEC-1 的标准向量部分未闭环，当前以 32907 附录 A + GmSSL 自产先行（需求基线预案内）。行动：购买/调阅标准正文后补录向量并重跑 `check`。
2. **【中】随机向量数量为估算/自定**（64 条，§5.3）：回归时效估算无 TB 实测数据支撑，INFRA-1 冒烟后按实际仿真耗时修正。
3. **【低】GmSSL 3.2.0 为共享库构建**：运行生成器依赖 `LD_LIBRARY_PATH`/rpath（gen_all.sh 已固化 rpath）；若换机构建需重跑 cmake。
4. **【低】GmSSL issue #1263 背景**：曾有用户报告 SM4-GCM Tag 与 GB/T 36624 协议数据不一致（根因为 AAD 用法），补录标准向量时须逐项核对输入约定（AAD 长度/IV 长度/Tag 长度）。

## 8. 已尝试方案记录（变更留痕）
| 尝试 | 结果 | 处置 |
|---|---|---|
| 服务器直接 `git clone`/`curl` GitHub | 超时（RC_124），服务器无外网 | 改为开发机下载 + sha256 + SFTP 离线通道（§3） |
| 生成器静态链接 `build/libgmssl.a` | 路径不存在（GmSSL 3.2.0 只构建 .so） | 改链接 `build/bin/libgmssl.so` + rpath（§4 备注），第 2 次通过 |

## 9. 版本与变更
| 版本 | 日期 | 变更 | 作者 |
|---|---|---|---|
| v0.1 | 2026-12-04 | 初版：GmSSL v3.2.0 锁定、10.10.30.100 编译实测、基线向量集 v0（76+2）、自洽校验全通 | 小高 |
