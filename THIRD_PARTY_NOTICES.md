# 第三方资料与版权说明 / Third-party notices

## 研究资料与实现

本项目独立研究 Taalas HC1 / HC2 架构。厂商名称、公开论文及原始资料归各自权利人。引用本仓库的 RTL、编译器或测量结果时，请标明使用的提交及实验配置。有关硬件架构的外部资料见[文献核查记录](docs/TAALAS_120SOURCES_AND_ULTRA_UVM_BIBLE.md)。

## 模型、语料与实验输入

- [Stories260K 复现说明](docs/stories260k_rtl.md)给出了 [Karpathy 的检查点与分词器](https://huggingface.co/karpathy/tinyllamas/tree/main/stories260K)和 [TinyStories 验证语料](https://huggingface.co/datasets/roneneldan/TinyStories/blob/main/TinyStories-valid.txt)的来源。检查点、分词器、语料和由其生成的权重数据需分别核对上游条款。
- [编译器生成的示例 ROM](compiler/generated/taalas_compiled_rom_llama31_8b.sv)在文件头中将目标标为合成工作负载。引用时请区分合成数据与预训练模型的实验结果。
- [外部输入说明](docs/portability.md)列出了历史实验所需的模型与环境。复现时请记录实际加载的检查点、分词器及版本。

## 工艺与验证

[ASAP7](pnr/asap7/README.md) 与 [IHP SG13G2](pnr/ihp-sg13g2/stories/README.md) 流程使用外部工艺视图。[FakeRAM 仿真封装](uvm_tb/vcs/stories_rtl/asap7_fakeram_sim.sv)依赖 [OpenROAD-flow-scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts) 的模型。封装、仿真结果和网表不授予相应宏、工艺文件或商业工具的使用权。

The [MIT license](LICENSE) covers the project's own implementation.
Checkpoints, validation text, vendor publications, cell libraries and
third-party tools retain their respective terms. The [portability guide](docs/portability.md)
identifies external inputs. Cite the specific model and library versions used.
