# 从权重到布线 · 实验图集
[项目首页](../../README.md) · [固定权重专题与 12 页图册](../fixed/README.md) · [Architecture guide](../architecture.md) · [九页 PDF](taalas-atlas.pdf) · [三页 draw.io 图源](architecture.drawio) · [绘图程序](build.py)

每页回答一个可以回到代码或实验记录核对的问题。页码与 PDF 一致。图中的 GHz、面积和能耗必须与对应电路、工艺、工作负载一起读。ASAP7 是预测性平台，IHP SG13G2 使用开放代工工艺库，两者的结果都来自设计工具。

| 数据来源 | 可以回答的问题 | 不适合据此推断 |
|---|---|---|
| VCS 定点回放与 PyTorch | 同一历史下，RTL 算术是否正确，量化是否改变首选词 | 芯片时钟频率 |
| 两组 RTL 退休周期 | 等频时，扫描方式能省多少拍 | 外部接口阻塞时的端到端吞吐 |
| OpenROAD 布局、时钟树、走线 | 哪个设计到了哪一阶段，时序余量还差多少 | 代工厂签核或实测硅性能 |
| 正式等价检查 | 指定的两份网表是否通过给定比较点 | 换顶层、换参数或换网表之后的等价性 |

## 01 两种权重路径
![同一个检查点的两种电路实现](architecture.svg)

**完整模型走上路。** [解码器](../../rtl_v3/taalas_stories260k_top.sv)从嵌入层开始，复用同一套投影和归一化电路遍历五层。最后一个词表投影有 512 行。贪婪解码时，获胜 ID 回到下一次嵌入查找。

**下路只取第一层查询矩阵的前 16 行。** [硬连线生成器](../../experiments/weight_arch_compare/gen_architectures.py)对 64 个输入做常系数运算。固定为零的乘积可以删除，多行共有的加法可以复用。硬连线实验没有把五层权重全部固化，也没有把 1,024 MAC 的吞吐量换算成整模型 token/s。

[原图](architecture.svg) · [原始架构说明](../architecture.md#public-design-references) · [矩阵实验数据](../../results/taalas_20261218_weight_arch_sg13g2.json)

## 02 一次真实装载与返回
![跨时钟 FIFO 与按顺序返回的八个 token ID](transactions.svg)

在 [SoC 顶层](../../rtl_v3/taalas_stories260k_soc_top.sv) 找到 `u_dma_cdc_fifo`。一条记录由 128 位数据、16 位地址、3 位空间选择和两个 8 位校验域组成，共 163 位。两组 SECDED 分别保护两个 64 位半字。58,905 个 128 位字合计 **942,480 字节**，这是传输中的有效载荷量，包含打包后的表和配置数据，无法据此推导参数位宽。

再沿 `u_logit_cdc_fifo` 和 `u_tok_out_cdc_fifo` 查看返回通路。两条 FIFO 可以独立反压。图中的 ID 是 [VCS 收据](../../results/taalas_soc77_front_20261227.json) 的 `simulation.inference_tokens`，顺序对应返回记录，横坐标没有时间含义。结合[测试平台](../../uvm_tb/vcs/commercial_soc/tb_commercial_soc.sv)可以复查 DMA、错误注入、看门狗与 MBIST。

[原图](transactions.svg) · [寄存器表](../../sw/taalas_csr_map.json) · [主机驱动](../../sw/taalas_driver.py)

## 03 第 511 个间隔省下多少拍
![两条曲线覆盖全部 511 个依赖前一答案的解码间隔](cycles.svg)

第一个输出和相邻输出间隔要分开计数。并行版第一个输出需要 12,142 拍，比原版多 7 拍。此后每层将四组 KV 并行读出，五层合计把每增加一个历史位置的增量从 20 拍降至 5 拍。在位置 p 处节省 **15p − 7** 拍。位置 511 对应 **7,658 拍**。

从仓库根目录运行以下例子即可复算曲线，无需 PDK 或预训练权重。

```sh
python3 -B - <<'PY'
import csv
from pathlib import Path
with Path("docs/benchmark_data/stories_pipeline_cycles.csv").open() as f:
    rows = list(csv.DictReader(f))
assert len(rows) == 511
for p, row in enumerate(rows, 1):
    assert int(row["position"]) == p
    for head in ("int8", "int10"):
        assert int(row["old_" + head + "_cycles"]) == 12135 + 20*p
        assert int(row["new_" + head + "_cycles"]) == 12142 + 5*p
old, new = [sum(int(r[v + "_int10_cycles"]) for r in rows) for v in ("old","new")]
print(f"{old/511:.0f} -> {new/511:.0f} cycles, {old/new:.3f}x")
PY
```

预期输出为 `17255 -> 13422 cycles, 1.286x`。这是总周期数之比，不能用每行加速比的算术平均代替。测量从 BOS 开始，关闭提前停止，主机持续接收输出。

[原图](cycles.svg) · [逐位置 CSV](../benchmark_data/stories_pipeline_cycles.csv) · [流水线实验](../stories_pipeline.md#measured-throughput)

## 04 为什么要分开看两种混合精度
![四种布线方案的面积和周期，以及四种软件量化方式的选词一致率](weights.svg)

| 项目 | 固定投影 | 整模型软件 PTQ |
|---|---|---|
| 输入 | 第 0 层 WQ，16 × 64 | 多个权重张量 |
| 每组 64 个数中保留的 6 位离群值 | 4 个，6.25% | 8 个，12.5% |
| 尺度 | 生成器以基础尺度的四分之一量化离群值 | 基础值和离群值分别取尺度 |
| 评价量 | 比较版裸片面积、每片周期 | 与 FP32 的选词一致率、困惑度 |

实现细节见 [quantize_hc1_3b6b](../../experiments/weight_arch_compare/gen_architectures.py) 和 [quant_hc1_3b6b](../../experiments/quant_benchmark/eval_quant_modes.py)。软件实验记录 1,218 / 1,536 次选词一致，不能当作下方硬连线投影的端到端质量。INT10 软件 PTQ 的 1,526 / 1,536 也应与 [RTL quality 的 1,529 / 1,536](../taalas_engineering_closure_20261218.md) 分列。

比较版本的 CSE 面积为 2.2801 mm²，SS 保持裕量为 −0.2989 ns。后续加固版本的裸片面积为 2.3716 mm²。文档中的单块能耗使用后者的活动数据。两次布线使用不同的物理实现。

[原图](weights.svg) · [软件实验](../../results/taalas_20261218_stories260k_quant_benchmark.json) · [加固与活动分析](../../results/taalas_20261219_commercial_readiness.json)

## 05 看得见的 77 块存储
![按真实坐标绘制的 SRAM 宏与 48 个 Nesterov 采样点](placement.svg)

左图按 [宏坐标](../../pnr/asap7/soc_macros.tsv) 和[原绘图程序中的尺寸](../figures/build.mjs)绘制。逻辑区域没有画标准单元。16 块权重与输出头存储、24 块 KV 与校验存储、21 块表存储组成 61 块推理 SRAM。其余 16 块连接独立的 March C− 测试通路。

在 [综合修复](../taalas_soc77_20261227.md#why-two-banks-vanished) 之前，窄 SRAM 只留下 28 块，目标是 36 块。2 位索引 2 和 3 暴露了符号扩展错误。修复后针对数据选择、最后一组判断和 MAC 选择的 12 个缩小 SAT 检查全部通过。完整 SoC 的逻辑等价仍需单独验证。

右图最后一个定期采样为第 470 次迭代的 0.103。求解器退出值 0.099123 单独列出，避免给它虚构一个迭代编号。

[原图](placement.svg) · [映射](../../results/taalas_soc77_mapped_20261227.json) · [全局布局](../../results/taalas_soc77_gpl_20261227.json) · [SAT 检查](../../pnr/asap7/test_soc_indices.py)

## 06 为什么保留第一轮修复
![同一放置时序模型下基线和两次修复候选的五项比较](repair.svg)

分段运行继承 27 日 GPL 的数据库摘要。每轮修改后重新合法化，在独立进程中应用 [三时钟功能 SDC](../../pnr/asap7/soc.sdc)，采用 SS 逻辑、标称 SRAM 和放置估计 RC。HOST、CORE、TCK 的周期目标分别为 5,000、2,500、20,000 ps，early / late 系数为 0.95 / 1.05。

- 优化器以 +20 ps 为修复目标，两轮都选中了 9,704 个端点。零裕量 STA 的基线是 9,238 个负裕量端点。两个集合的差值不能当作已修复数量。
- 第一轮将最差建立裕量改善约 61.24 ps，总负裕量改善约 183.12 ns。负裕量端点数量没有变化。
- 第二轮另改善最差裕量 39.12 ps，减少 6 个负裕量端点，但总负裕量恶化 29.77 ns。选择规则要求三项均不退化，因此保存第一轮合法化数据库。
- FF 首次全局布线进入消除溢出的额外迭代，进程组 RSS 采样达到 14,680,308 KiB，越过 14,680,064 KiB 的保护线。没有生成该次 GRT 数据库或 guide，后续 Hold 修复、路由后 STA 和 DRT 没有结果。

[分段记录](../../results/taalas_soc77_split_cts_20261228.json)保留各阶段摘要、原始单位和退出状态。出版时核对了日志、时序报告与收据链。外部 ODB 的摘要来自实验当时的记录。分段控制器尚未随仓库发布，[单进程参考脚本](../../pnr/asap7/stories_stage.tcl)不能逐步复现这次资源调度。

[原图](repair.svg) · [较早的 CTS 入口](../../results/taalas_soc77_cts_entry_20261227.json) · [较早的退出记录](../../results/taalas_soc77_cts_stop_20261227.json)

## 07 时序报告要先辨认路径组
![53 宏解码器的内部寄存器路径和单独 MBIST 控制器的建立与复位移除时序](timing.svg)

左图只含 53 宏解码器内部寄存器路径。其时钟目标为 2,500 ps，TT 外部输入到寄存器另有 −93.129 ps 的保持裕量，FF 为 −128.259 ps。48,321 个 Formality 比较点检查的是 mapped 和 GRT 逻辑之间的等价关系，53 个 SRAM 采用黑盒，不能证明时序。

右图为独立的 600 ps MBIST 控制器。SS 数据保持为 +12.4400 ps，异步复位移除为 +10.0816 ps。这解释了为什么汇总最小值与数据保持报告不同。三角采用同一份标称提取网络。15 个未回标驱动是已逐项核对的悬空 CTS 负载输出。

[原图](timing.svg) · [53 宏收据](../../results/taalas_20261220_asap7_7nm_signoff.json) · [MBIST 证据](../taalas_mb600_20261223.md) · [MBIST 收据](../../results/taalas_20261223_mb600.json)

## 08 写到第 65535 行之后
![保留四个起始位置的 KV 地址回绕，四分区间三条链路各完成 1105 次传输](ring.svg)

在[地址管理器](../../rtl_v3/taalas_kv_cache_manager.sv)中，用户基址等于用户编号乘以上下文深度。用户 63 的基址为 64,512。写完槽位 1,023 后，下一次写入回到 4，保留四个初始位置。位置 1,025 写入槽位 5，下一写指针为 6。

测试在末行注入单比特错和双比特错，分别检查纠正、隔离及相邻用户的结果。四分区执行 1,105 × 32 = 35,360 次层操作。[HC2 集群](../../rtl_hc2/taalas_hc2_multichip_cluster_top.sv) 是另一个独立的数字模型。

[原图](ring.svg) · [UVM 与归纳证明](../../results/taalas_20261218_multidie4x8_depth1024.json) · [分区测试平台](../../uvm_tb/vcs/hc1_multidie4x8_depth1024/)

## 09 还剩多少详细布线标记
![两条 IHP 布线历史和各自尚在进行的迭代](routing.svg)

截至 12 月 29 日的日志快照，T6 第 4 轮结束为 523,404 个标记，第 5 轮 70% 为 457,530 个。另一个布局的第 7 轮结束为 344,079 个，第 8 轮 80% 为 305,466 个。百分比只描述当前轮次。没有据此推算收敛日期，也没有把两条布局的结果合并。

[原图](routing.svg) · [12 月 29 日](../../results/taalas_t6_drt_progress_20261229.json) · [12 月 27 日](../../results/taalas_t6_drt_progress_20261227.json) · [T6 全局布线](../../results/taalas_20261218_t6_shift320_grt_baseline.json)

## Rebuild the figures

Run `python3 -B docs/atlas/build.py` from the repository root in a disposable checkout with Python, Matplotlib and NumPy. The generator overwrites these nine SVGs, the PDF and the three-page draw.io document for plates 01, 02 and 08. The published plots used Python 3.8.8 and Matplotlib 3.7.2. Font metrics and PDF encoding can vary across installations. Data assertions check the input hashes, cohort sizes, cycle equations, macro inventory and candidate selection. No external model, EDA tool or process library is needed to redraw the figures.

The [six original architecture drawings](../figures/README.md) remain a separate collection. Their Node.js generator and pinned image URLs are unchanged.
