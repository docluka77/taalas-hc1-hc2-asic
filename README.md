# Taalas HC1 / HC2 模型专用推理芯片复现

[English](README.en.md) · [固定权重图解](docs/fixed/README.md) · [12 页微架构 PDF](docs/fixed/fixed-projections.pdf) · [九页实验图集](docs/atlas/README.md) · [架构与 RTL 索引](docs/architecture.md) · [运行示例](#复算与运行) · [实验记录](results/)

**固定权重怎样改变 Transformer 的数据通路？** 我们用同一份预训练 Stories260K 做两组实验。[五层解码器](rtl_v3/taalas_stories260k_top.sv)从 SRAM 读取权重并生成 token。[固定权重生成器](experiments/weight_arch_compare/gen_architectures.py)把第 0 层 Q、K、V、O 的 **12,288 个系数**编译成 12 个独立的移位加法电路。两种工艺上完成详细布线的是首个查询切片 **Q0**。

![五层解码器与独立投影的实现范围，蓝色为解码器，紫色为已布线的 Q0，虚线为规划](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/projections.svg)

**图 1　投影矩阵怎样分片。** 每片取 64 个输入并产生 16 个行输出。Q 和 O 各 4 片，K 和 V 各 2 片。现有解码器执行 RoPE、KV 缓存、四组 GQA 和残差。下方虚线表示固定投影接入这些模块的计划。[原图](docs/fixed/projections.svg) · [GQA 头映射](docs/fixed/gqa.svg) · [可编辑图源](docs/fixed/architecture.drawio) · [两种电路总览](docs/atlas/architecture.svg)

**逐位验证**　12 片各回放 332 个输入，**63,744 个 24 位点积全部匹配**。加入 INT8 CSD 和 CSE 对照后，共核对 74,368 个输出、297,472 个部分和。O 切片的输入来自参考模型，完整硬连线注意力尚未串接。[12 片统计](docs/fixed/coverage.svg) · [判分器](docs/fixed/replay.py) · [机器可读结果](results/taalas_fixed_projection_20261229.json)

> 本项目依据 [Taalas 公开资料](https://taalas.com/the-path-to-ubiquitous-ai/)独立实现。HC1 和 HC2 是研究参照。这里的模型规模、RTL、四分区拓扑和 PPA 数据只描述本仓库的设计。[公开资料与实现边界](docs/architecture.md#public-design-references)

| 想了解什么 | 已取得的证据 | 从这里开始 |
|---|---|---|
| 完整模型能否正确运行 | 两种词表头分别核对 1,146,880 个 logits，与定点参考逐位一致 | [解码与精度](#解码与精度) |
| 上下文变长为何会变慢 | 511 个依赖前一答案的实测间隔，扫描增量从每位置 20 拍降至 5 拍 | [逐拍分析](#逐拍分析) |
| 固定权重的代价 | 12 片逐位回放，Q0 在两种工艺完成详细布线 | [固定权重与量化](#固定权重与量化) |
| 百万实例设计做到哪一步 | 77 宏 SoC 已保存 CTS，53 宏解码器已有全局布线和门级推理 | [布局与时序](#布局与时序) |
| 多用户 KV 如何回绕 | 64 用户 × 1,024 槽，覆盖末行、纠错、隔离和清除 | [多芯片与缓存](#多芯片与缓存) |

## 解码与精度

### 从主机装载到八个返回值

在 [77 宏 SoC 的 VCS 实验](results/taalas_soc77_front_20261227.json)中，主机写入 **58,905 个 128 位字**，CRC-32 为 `0x0f61720f`。返回的八个 token ID 依次为 **403、407、261、378、432、383、286、261**。主机可以分别暂停读取 token 和 logits。

![三条输入 FIFO 和两条返回 FIFO 跨越主机与核心时钟域，图下方给出真实收据中的返回顺序。](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@ebb85cd4bc55f5e35f90a4583075fe548c5552d8/docs/atlas/transactions.svg)

**图 2　一次推理如何跨时钟域。** 每条 DMA 记录占 163 位，含 128 位数据、16 位地址、3 位空间选择和两组 8 位 SECDED。异步 TCK 单独负责测试控制。[原图](docs/atlas/transactions.svg) · [完整 SoC 框图](docs/figures/soc.svg) · [顶层 RTL](rtl_v3/taalas_stories260k_soc_top.sv) · [驱动](sw/taalas_driver.py)

功能仿真采用 VCS tmerge，T1–T8 通过，35 个 CSR 偏移量与软件一致。两项测试合并后，URG 在测试平台层级报告 **92.41% 行覆盖率**。报告保留了编译期间的宿主 shell 诊断，覆盖率分母、X-Prop 插桩范围和无 SDF 的测试条件见[验证说明](docs/taalas_soc77_20261227.md#what-actually-ran)。

### 走完一层 Transformer

![从 RMSNorm 到 QKV、RoPE、四路 Flash Decode、残差与 SwiGLU，再通过词表输出反馈。](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/decoder.svg)

**图 3　层内依赖与硬件复用。** 四行 MAC 每拍各取 16 个激活值。Q 有 64 个分量，K、V 各 32 个。四组 Flash Decode 各服务两个查询头。前馈层的 172 个有效值补零至 176 个，便于 16 路读取。[原图](docs/figures/decoder.svg) · [可编辑图源](docs/figures/decoder.drawio) · [Flash Decode RTL](rtl_v3/taalas_flash_decode_attention.sv) · [状态机与数据形状](docs/architecture.md#one-token-through-the-machine)

切换 INT8 和 INT10 时，只改变词表输出头的精度。Transformer 内部矩阵均为 INT8。逐位比较检验 RTL 是否忠实执行定点算法。与 FP32 对照则衡量量化对选词的影响。

| 校验口径 | INT8 词表头 | INT10 词表头 |
|---|---:|---:|
| 定点参考，logit 错误数 | 0 / 1,146,880 | 0 / 1,146,880 |
| 全部四组测试，FP32 首选词一致 | 2,215 / 2,240（98.88%） | 2,221 / 2,240（99.15%） |
| 其中 quality 子集，FP32 首选词一致 | 1,523 / 1,536（99.15%） | 1,529 / 1,536（99.54%） |
| quality 子集，logit RMSE | 0.07908 | 0.07249 |

每种精度还核对了 11,200 份层输出和 13,950,720 个内部通道值。独立的 512 位置自回归实验从 BOS 开始，INT10 与 FP32 的共同前缀为 **235 个 token**。[双精度记录](results/taalas_20261218_stories260k_int8_int10.json) · [评测方法](docs/taalas_engineering_closure_20261218.md) · [反馈验证](docs/stories_feedback.md)

## 逐拍分析

四组 KV 并行读数，每拍提供 4 × 256 = 1,024 位。五层依次执行时，历史每增加一个位置，只需多扫描 5 拍。并行版首次输出多花 7 拍，之后每个位置节省的周期随历史长度增长。

![早期与并行 KV 扫描在 511 个位置上的间隔，最后一个间隔分别为 22355 拍和 14697 拍。](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@ebb85cd4bc55f5e35f90a4583075fe548c5552d8/docs/atlas/cycles.svg)

**图 4　同频比较。** 位置 p 的间隔从 `12,135 + 20p` 降至 `12,142 + 5p`。位置 511 节省 **7,658 拍**。全部 511 个间隔按总周期计算加速 **1.286 倍**。测量关闭提前停止，主机持续接收结果，排除装载时间。[原图](docs/atlas/cycles.svg) · [原始 CSV](docs/benchmark_data/stories_pipeline_cycles.csv) · [复算程序](docs/atlas/README.md#03-第-511-个间隔省下多少拍) · [流水线实验](docs/stories_pipeline.md)

## 固定权重与量化

[完整微架构图解](docs/fixed/README.md) · [12 页 PDF](docs/fixed/fixed-projections.pdf) · [8 页 draw.io](docs/fixed/architecture.drawio) · [重绘代码](docs/fixed/build.py)

### 一个权重怎样变成移位和加法

取真实权重 **W_Q[12, 34] = −0.36012733**。BOS 输入经参考模型 RMSNorm 和切片接口量化后，该列为 **+33**，补码 `00100001`。每行幅值最大的 4 个位置使用 6 位，其余 60 个使用 3 位。第 12 行的基础步长为 0.11041652，离群步长为其四分之一。这个权重落在离群位置，编码为 **−13**，补码 `110011`。[量化与裁剪](docs/fixed/quantizer.svg)

![真实系数的 INT8 CSD、INT8 CSE 和混合精度 CSE 三种独立实现](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/digits.svg)

**三种独立实现。** INT8 把该权重编码为 −118。规范有符号数字（CSD）用 `+2 + 8 − 128`，公共子表达式消除（CSE）用 `−128 + 5 × 2`，都得到 −3,894。混合精度改变了系数，采用 `−1 − 3 × 4`，贡献为 **−429**。Q0 有 264 个零码、731 个单项和 29 个双项，生成 789 个有符号项。综合后的门数还取决于共享与优化。[原图](docs/fixed/digits.svg) · [参考模型](uvm_tb/vcs/stories_rtl/reference.py)

![输入 33 的共享三倍值 99 怎样参与六个输出行](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/reuse.svg)

**一列供六行复用。** `m3[34] = (33 << 1) + 33 = 99`。第 12 行取 `−33 − (99 << 2)`。将输入换成第 34 个单位基，整行输出 `0xFFFFF3`，直接读回 −13。[原图](docs/fixed/reuse.svg)

![第 12 行四组 20 位部分和与 24 位最终结果，以及 valid 信号逐拍关系](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/reduction.svg)

**从第 34 列到整行。** 四个有符号部分和为 −12、−422、−1,043、+289。第三组含上面的 −429。E 沿接收输入，E+1 沿寄存分组和，E+2 沿得到 **−1,188**，即 `0xFFFB5C`。流水线填满后每拍可接收一个向量。[原图](docs/fixed/reduction.svg) · [实际门级逻辑锥](docs/fixed/cones.svg) · [布线后的输出反馈](docs/fixed/output.svg)

> **验证范围**　Verilator 5.018 核对的是原始整数码。基础码与离群码点积分别为 −575、−613。现有 RTL 直接相加。若统一到离群步长，须先把基础项乘 4，得到 −2,913，再处理激活与行尺度。[尺度对齐仍属规划](docs/fixed/scales.svg)。本轮 VCS 编译成功，仿真等待许可超时。整模型 PTQ 和历史 SDF 门仿各有独立证据。

### 并行度、布局与能耗

![同一查询切片的四种布线方案与独立的软件量化评测。两种混合精度设置的离群值预算不同。](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@ebb85cd4bc55f5e35f90a4583075fe548c5552d8/docs/atlas/weights.svg)

**图 5　用面积换取并行度。** 掩模 ROM 版占 0.6889 mm²，每 64 拍处理一片。CSE 比较版占 2.2801 mm²，填满后每拍处理一片。左图生成器每组保留 4 个高精度离群值，右图软件量化保留 8 个。两者不能合并成同一份面积与精度结论。[原图](docs/atlas/weights.svg) · [IHP 布线数据](results/taalas_20261218_weight_arch_sg13g2.json) · [整模型 PTQ](results/taalas_20261218_stories260k_quant_benchmark.json) · [量化实现](experiments/quant_benchmark/eval_quant_modes.py)

### 从布线位置到功耗工作点

![130 nm 查询切片实际版图的实例占地和普通网走线密度](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/layout.svg)

**加固前的 IHP 版图。** 对 51,270 个实例和 51,490 条普通网络按 35 µm 网格统计。实例占地峰值在左侧，走线密度峰值在右侧。中心线合计 3,298,396.605 µm，过孔 333,789 个。两图使用同一坐标系。[原图](docs/fixed/layout.svg) · [网格数据](results/taalas_fixed_ihp_grid_20261229.json) · [统计方法](docs/fixed/grid.py)

![Q0 加固后两种工艺的功耗估计和目标周期下三角时序余量](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/ppa.svg)

**加固后的 Q0。** 两种工艺的路由器均报告 0 个 DRC 标记，SS 复位 Recovery 均为负，IHP 还有 544 条天线问题网络。ASAP7 在 1 ns 目标下三个角的 Setup 均为负。功耗来自历史门仿活动和标准单元库，尚无硅片实测。[原图](docs/fixed/ppa.svg) · [时序、PDNSim 与等价性](docs/fixed/README.md)

| 平台 | 加固后裸片面积 | TT 时序门仿活动对应的功耗估计 | 每 MAC 能量 |
|---|---:|---:|---:|
| [IHP SG13G2，130 nm](results/taalas_20261219_commercial_readiness.json) | 2.3716 mm² | 67.8 mW @ 50 MHz | 1.324 pJ |
| [ASAP7，预测性 7 nm](results/taalas_20261220_asap7_7nm_signoff.json) | 0.020612 mm² | 42.9 mW @ 714 MHz | 58.7 fJ |

两行均使用 SDF 门仿产生的 VCD 活动，分别覆盖 49,228 和 41,717 个引脚。能量按功耗除以频率和每拍 1,024 次 MAC 计算。以上结果限于该投影块，整模型生成一个 token 还要执行其他操作。[功耗与时序条件](docs/architecture.md#reading-the-physical-results)

## 布局与时序

三套顶层有不同的 SRAM 数量、接口和验证范围。下表按各自可复核的检查点列出。截至 12 月 29 日的记录，**三个顶层均未取得全片详细布线零违例及完整签核证据**。

| 顶层与工艺 | 已完成 | 尚待验证 |
|---|---|---|
| [77 宏 SoC · ASAP7](results/taalas_soc77_split_cts_20261228.json) | 真实映射、供电网、全局布局、CTS、Setup 修复与合法化 | 首次 GRT 触发内存保护，未保存路由数据库 |
| [53 宏解码器 · ASAP7](docs/taalas_asap7_7nm_physical_signoff_20261220.md) | GRT 后网表 8/8 token、4,096 logits 一致。mapped 到 GRT 逻辑等价通过 48,321 点 | 寄生仍是估算，多组路径有负裕量 |
| [118 宏解码器 · IHP SG13G2](results/taalas_20261218_t6_shift320_grt_baseline.json) | T6 全局布线及三角 STA | 详细布线第 5 轮 70% 时仍有 457,530 个标记 |

### 77 块 SRAM 怎样排布

![1080 微米见方的预测性芯片上，77 块 SRAM 按真实坐标排布。右侧为 Nesterov 全局布局密度收敛曲线。](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@ebb85cd4bc55f5e35f90a4583075fe548c5552d8/docs/atlas/placement.svg)

**图 6　宏位置和密度收敛。** 映射网表包含 1,004,246 个单元。77 块固定宏中，61 块供推理使用，其余 16 块单独运行 March C−。后者没有覆盖全部推理 SRAM。布局结束的 0.099123 衡量单元密度，走线拥塞需另行测量。[原图](docs/atlas/placement.svg) · [宏坐标](pnr/asap7/soc_macros.tsv) · [索引修复与 12 项 SAT 检查](docs/taalas_soc77_20261227.md#why-two-banks-vanished) · [映射收据](results/taalas_soc77_mapped_20261227.json) · [布局收据](results/taalas_soc77_gpl_20261227.json)

### 为什么第二轮少了六个违例却没被采用

![77 宏 SoC 建立时间修复前后对比，第二轮改善最差路径但总负裕量变差。](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@ebb85cd4bc55f5e35f90a4583075fe548c5552d8/docs/atlas/repair.svg)

**图 7　优化目标与验收标准。** 优化器在 +20 ps 裕量目标下选中 9,704 个端点。零裕量 STA 的基线和第一轮均有 9,238 个负裕量端点。第二轮降至 9,232 个，但总负裕量恶化了 29.77 ns。于是保留第一轮的合法化 ODB。其 SS Setup WNS 仍为 −3,002.06 ps。[原图](docs/atlas/repair.svg) · [三时钟约束](pnr/asap7/soc.sdc) · [新 CTS 收据](results/taalas_soc77_split_cts_20261228.json) · [选择规则与 GRT 退出原因](docs/atlas/README.md#06-为什么保留第一轮修复)

### 从全局布线到提取时序

![左侧是 53 宏解码器的内部建立和保持时间，右侧是独立 MBIST 控制器提取后的建立和复位移除时序。](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@ebb85cd4bc55f5e35f90a4583075fe548c5552d8/docs/atlas/timing.svg)

**图 8　区分顶层、路径组和寄生模型。** 53 宏解码器在 2,500 ps 下使用全局布线估算 RC。独立 MBIST 控制器在 600 ps 下完成 OpenRCX 提取，SS 数据保持为 +12.44 ps，复位移除为 +10.08 ps。后者通过 247 个 Formality 比较点。ASAP7 三个逻辑角共用一套标称 SRAM 视图。[原图](docs/atlas/timing.svg) · [MBIST 报告](docs/taalas_mb600_20261223.md) · [提取、SDF 和等价证据](results/taalas_20261223_mb600.json)

IHP 的两项全片实验分别采用不同布局。T6 当前快照为第 5 轮 70%，另一布局为第 8 轮 80%、305,466 个标记。百分比表示该轮进度。[两条详细布线曲线](docs/atlas/routing.svg) · [12 月 29 日数据](results/taalas_t6_drt_progress_20261229.json) · [布线分析](results/taalas_20261218_fullchip_drc_forensics.json)

## 多芯片与缓存

**第 65,535 行写满后，下一次应该写哪里？** 用户 63 的基址为 63 × 1,024 = 64,512。前四个槽保存注意力起始位置，因此地址回绕到第 **64,516** 行。

![用户 63 从槽位 1023 回绕到槽位 4。四个分区各有八个层级，三条链路分别完成 1105 次传输。](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@ebb85cd4bc55f5e35f90a4583075fe548c5552d8/docs/atlas/ring.svg)

**图 9　一次边界地址验证。** 四分区测试共退休 1,105 个 token，完成 35,360 次层操作。末行故障注入验证了单比特纠正、双比特错误隔离和邻近用户不受影响。HC2 的链路、路由和算术是独立测试对象。这里没有测量物理 SerDes，也没有跨四颗芯片运行完整 Stories260K。[原图](docs/atlas/ring.svg) · [地址 RTL](rtl_v3/taalas_kv_cache_manager.sv) · [UVM 与形式证明](results/taalas_20261218_multidie4x8_depth1024.json) · [HC2 集群](rtl_hc2/taalas_hc2_multichip_cluster_top.sv) · [两种拓扑图](docs/figures/fabric.svg)

## 复算与运行

先用 Python 3 和 GNU Make 检查仓库中的证据和主机接口，无需下载模型或 PDK。

```sh
git clone --branch rgsver/token-ring-wrap https://github.com/docluka77/taalas-hc1-hc2-asic.git
cd taalas-hc1-hc2-asic
python3 -B pnr/asap7/check_soc77_receipts.py --sources
make hil-bringup
```

第一项检查覆盖 12 月 27 日归档的 RTL 到 CTS 入口。第二项会重新生成寄存器头文件，预期打印 `EXACT_MATCH` 和 `HIL_BRINGUP_PASS`。默认使用脚本传输，`hil_vcs_pass` 为空表示没有启动仿真器。另可用 `make lint-commercial` 对八个基础设施和链路模块运行 Verilator 检查。

| 继续复现 | 所需输入与入口 |
|---|---|
| 重新生成本页实测图 | [图集与命令](docs/atlas/README.md#rebuild-the-figures) · [绘图程序](docs/atlas/build.py) · [原六张架构图](docs/figures/README.md) |
| 真实模型推理 | [VCS 测试平台](uvm_tb/vcs/stories_rtl/README.md) · [参考模型](golden_model/) · [模型文件与环境变量](docs/portability.md) |
| 主机与 RTL 联调 | [软件栈](sw/README.md) · [ASAP7 仿真入口](pnr/asap7/check_soc_asap7.sh) |
| 验证、扫描与等价性 | [Formal 驱动](formal/run_p1_formal.sh) · [DFT 证据](docs/taalas_commercial_readiness_audit_20261219.md) · [门级与提取](docs/taalas_post_route_20261223.md) |
| 物理实现 | [ASAP7](pnr/asap7/README.md) · [IHP SG13G2](pnr/ihp-sg13g2/stories/README.md) · [SoC 构建步骤](docs/taalas_soc_map_20261224.md#build) |

**下一步**　先让 77 宏 SoC 完成全局布线并复查三角时序，再推进详细布线、寄生提取、门级推理和等价性检查。架构侧先对齐基础码与离群码的尺度，再把固定投影接入完整 Transformer 层，用相同的模型和量化规则重新验证精度与能耗。

[MIT 许可证](LICENSE) · [编译器](compiler/) · [历史工程汇总](https://github.com/docluka77/taalas-hc1-hc2-asic/blob/2c6f83ed969faa42b0b803d1f5342529c74d8f8f/README.md) · [历史稿件](paper/taalas_hc1_arch_verif.pdf)

## 引用本实现

使用[引用信息](CITATION.cff)记录本项目，并注明提交号、RTL 版本、模型输入与量化精度。模型、语料、工艺库和资料出处见[第三方声明](THIRD_PARTY_NOTICES.md)。
