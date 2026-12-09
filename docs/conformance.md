# `moon-tla` 与官方 Java TLC `v1.7.4` 语义对齐矩阵

本文记录 `moon-tla` 对 TLA+ 语言子集、TLC `.cfg` 配置、对称性约简与时序活性检测的覆盖范围。当前对拍结果见 [README](../README.md)。

## 1. 支持矩阵

| 类别 | 支持特性 | 覆盖与语义 |
| --- | --- | --- |
| 模块与作用域 | 同目录或源字符串中的自定义 `EXTENDS`，`LOCAL`，命名和非命名 `INSTANCE ... WITH`，`CONSTANTS`、`VARIABLES`、`ASSUME` | 递归加载扩展模块，合并导出的声明与算子，保留各源模块的私有引用。循环依赖会报出模块链。相间位协议、Lamport 互斥、广义水壶问题和内部存储器均用原文多模块规约参与对拍。 |
| 算子与函数 | 命名高阶参数 `F(_)`、`F(_, _)`，`LAMBDA` 操作数，`LET`，`RECURSIVE Op(_, _)`，有限函数定义 `F[x \in S] == e` | 可传递命名算子与捕获外层绑定的 `LAMBDA`。算子常量可通过 `.cfg` 用同元数算子赋值。动作求解保留直接状态变量实参的当前和下一状态引用。 |
| 值与标准模块 | `Naturals`、`Integers`、`Sequences`、`FiniteSets`、`Bags`、`TLC` | 支持集合映射和过滤、序列 `SelectSeq`、`SubSeq` 与 `SortSeq`、`Cardinality` 和部分符号化 `IsFiniteSet`、多重集 `(+)`、`(-)`、`\sqsubseteq`、`BagOfAll` 与 `SubBag`。支持在 `.cfg` 中为 `Nat`、`Int`、`Seq` 提供有限替代。 |
| TLC 配置 | `INIT`、`NEXT`、`SPECIFICATION`、`INVARIANT(S)`、`PROPERTY / PROPERTIES`、`CONSTANT(S)`、`SYMMETRY`、`CHECK_DEADLOCK`，`CONSTRAINT(S)`、`ACTION_CONSTRAINT(S)`、`VIEW` | 状态约束检查初始和后继状态，动作约束检查当前与后继状态。排除的候选仍计入 generated states，并参与不变量检查。死锁按原始 `Next` 的后继判定。`VIEW` 对去重指纹投影，搜索队列和反例保留完整状态。 |
| 对称性 | `SYMMETRY` 与 `Permutations(S)`，支持多个对称集合 | 对 $|G| \le 120$ 计算确定性轨道代表。需要性质检查时采用未按对称性合并的图。 |
| 安全性与活性 | `UNCHANGED`、`ENABLED`、`[Next]_vars`、`[][Action]_vars`、`WF` / `SF`、嵌套命题 LTL 和顶层有界全称量化 | 确定性 BFS 给出最短安全反例。活性检测使用广义 Büchi 自动机和公平性 SCC 剪枝，并回放具体 lasso。上游对拍比较活性违例的性质、见证状态数及回环起点。 |
| PlusCal | C-syntax / P-syntax、`--algorithm` / `--fair algorithm`、`define`、单进程和集合进程、`fair` / `fair+`、标号公平性、确定和非确定初始化 | 支持并行赋值和函数或记录的下标更新、`skip`、`assert`、`await` / `when`、`print`、`if` / `elsif` / `else`、`either` / `or`、`with`、`while`、`goto`、宏和带栈过程调用。 |

## 2. 当前边界

1. **模块与证明**。支持普通公式的 `THEOREM`。证明脚本、`ASSUME/PROVE`、内嵌模块及部分具有专用语法或 Java 覆盖的社区模块仍未覆盖。缺失的自定义模块需要提供源码。
2. **算子与值**。仅支持有限可枚举的状态。实际求值时遇到未覆盖的无界 `CHOOSE` 会报错，需要在 `.cfg` 赋模型值。通用递归函数值、对任意高阶算子继续传递高阶参数、模块限定 `.cfg` 覆盖和无限集运算仍有限制。数值采用 64 位整数。
3. **时序与配置**。`ALIAS`、`POSTCONDITION`、时序量化 `\AA` 和 `\EE`、部分嵌入复杂 LTL 的动作公式仍未覆盖。`VIEW` 需要保留被检查性质关心的状态和可达行为。丢失这些信息的投影不能用于推断原状态空间中的性质。
4. **搜索资源**。引擎采用单线程、内存状态图。在 Init 枚举原始候选和 BFS 存入新状态时实行资源上限。表达式中仍可能物化有限集合，并受到相关枚举上限约束。
5. **跨实现检查**。安全违例的计数描述发现第一个反例前的探索前缀。多解 `CHOOSE` 或多条等长反例可能因枚举顺序而产生不同的有效结果。134 组 TLA+ 配置均匹配状态计数与搜索深度，其中 103 组来自 33 份上游规约。另有 16 组 PlusCal 现场翻译对拍，合计 150 组。
6. **PlusCal**。每次翻译接受一个算法注释块。标号写法遵守 PlusCal 的语句边界规则，同一进程或过程内重复的标号、未定义的跳转和调用会报出原始行列。无标号单进程可自动补标号。官方翻译器的 `-label`、`-spec`、校验和与 Toolbox 元数据未复刻。省略变量初值时，在 `.cfg` 中为生成的 `defaultInitValue` 指定模型值。过程调用和打印分别需要源模块引入 `Sequences` 和 `TLC`。本机及浏览器检验器会求值 `print` 的表达式，打印输出由 Java TLC 实现。生成代码使用的 TLA+ 表达式仍受本节所列模型检验边界约束。 [PlusCal C-syntax 用户手册](https://lamport.azurewebsites.net/tla/c-manual.pdf) · [P-syntax 用户手册](https://lamport.azurewebsites.net/tla/p-manual.pdf)

## 3. PlusCal 端到端对拍

固定版本的上游原文件保留作者、原始算法和预翻译。对拍在临时目录剥离预翻译，分别运行 MoonBit 和同一个官方 v1.7.4 JAR 内的 `pcal.trans`，两个新产物均进入 Java TLC。同时运行上游预翻译加 Java TLC，以及 MoonBit 自翻译加自检验。 [样本出处和配置](../demo/specs/upstream/README.md)

| 算法 | 配置数 | MoonBit 翻译 → Java TLC | MoonBit 翻译 → moon-tla | distinct / generated / depth |
| --- | ---: | --- | --- | --- |
| Chang–Roberts | 2 | 常规通过，`Termination` 违例 | 同左 | 两组均为 137 / 227 / 10 |
| Dijkstra Mutex | 1 | 通过 | 通过 | 660 / 1,322 / 29 |
| Dining Philosophers | 6 | 全部通过 | 全部通过 | NP 2–7 分别为 11/23/11、19/58/17、35/141/23、67/336/29、131/787/35、259/1,814/41 |
| N-Queens | 3 | 公平终止通过，`NoSolutions` 和无公平假设的 `Termination` 违例 | 同左 | 完整探索 786 / 2,972 / 17。安全违例在不同搜索前缀遇到 |
| Echo | 1 | 通过 | 通过 | 75 / 116 / 16 |
| EWD687a | 1 | 通过 | 通过 | 157 / 664 / 15 |
| 2PC with BTM | 1 | 通过 | 通过 | 1,245 / 5,841 / 15 |
| Slush | 1 | 通过 | 通过 | 2,498 / 9,369 / 26 |

15 组的四路搜索计数和深度一致。Chang–Roberts 常规配置还对齐了完整图的 137 个状态赋值、8 个初态和 219 条有向边。N-Queens 的 `NoSolutions` 四路都给出 5 状态最短反例。Chang–Roberts 的活性反例均为 4 状态，循环从第 4 状态开始。N-Queens 的无公平终止检查允许初态无限停顿，模型检验器可以选择不同的有效 lasso。逐组计数和见证记录在 `demo/out/pcal-oracle-results.json` 与 `demo/out/pcal-oracle-summary.md`。

## 4. 交互式仿真

`simulation_from_sources` 接受 TLA+ 或 PlusCal。`init_states` 列出满足 `Init` 和状态约束的具体初态，`next_steps` 使用现有动作求解器枚举满足 `Next` 和动作约束的具体后继，返回动作名、状态值和变量差异。给定一个按声明顺序排列的状态向量，可直接运行 `eval_in_state` 和 `check_invariants_in_state`。浏览器工作台支持选择初态、分支、回退、跳转和 SVG 导出，CLI 支持可重复的脚本选择和随机种子。

仿真保留具体状态和动作选择。公平性、时序性质、`VIEW` 和对称性约简由模型检验入口处理。初态及后继枚举受选项上限约束。源码中的库依赖需随输入提供，CLI 可自动读取同目录模块。 [CLI 和工作台用法](../README.md#interactive-debugger)

## 5. 大状态空间检验

安全 BFS 使用开放寻址表保存两段 64 位指纹和状态编号。已处理状态在图预览范围之外时可释放状态体。搜索保留父编号、深度与候选序号，发现违例时沿父编号回溯并重放同序候选，恢复最短反例。图预览只重算展示所需的边。涉及活性图分析时保留具体状态和邻接边，以支持公平性和 lasso 回放。

动作求解为可预先解析且完整赋值的确定分支准备专用路径。一般约束与非确定分支继续由通用求解器处理。状态值去重沿用 128 位指纹的碰撞假设。宽 BFS 前沿、长反例与大规模活性图仍会增加内存需求。 [同机基准与运行方法](../README.md#performance-and-peak-memory)

在同一台 Windows 11 机器上对 T2、T3 和单 worker Java TLC v1.7.4 各运行五次。每格依次为耗时中位数、每秒生成状态及峰值工作集的中位数。两版 native 都关闭图预览，耗时含进程启动。

| 工作负载 | MoonBit T2 | MoonBit T3 | Java TLC v1.7.4 |
| --- | ---: | ---: | ---: |
| Grid 400x250 | 280.2 ms / 713,816 / 51.5 MiB | 96.1 ms / 2,081,496 / 17.9 MiB | 877.0 ms / 228,043 / 233.3 MiB |
| Grid 1000x500 | 1,436.2 ms / 696,306 / 224.2 MiB | 417.2 ms / 2,396,744 / 47.4 MiB | 1,145.8 ms / 872,729 / 340.3 MiB |
| Grid 1000x1000 | 2,746.1 ms / 728,303 / 440.0 MiB | 802.2 ms / 2,493,143 / 86.8 MiB | 1,410.1 ms / 1,418,313 / 493.6 MiB |
| RaftLogScale (4 terms, 5 entries) | 14,447.3 ms / 134,995 / 268.2 MiB | 7,778.8 ms / 250,721 / 47.3 MiB | 3,769.6 ms / 517,382 / 1321.6 MiB |

500K 和 1M 网格中，T3 的吞吐分别为 TLC 的 2.75 倍和 1.76 倍。扩大后的 Raft 模型涉及量化守卫及函数更新，T3 的耗时仍为 TLC 的 2.06 倍，峰值工作集为 TLC 的 3.6%。

额外的实现对比关闭已准备动作分支，保留紧凑状态存储和指纹表。100K 网格工作集从 T2 的 51.5 MiB 降至 17.9 MiB，500K 从 224.2 MiB 降至 47.3 MiB。开启当时的动作快路径进一步缩短耗时，工作集接近该对照。该实验使用实现开关衡量影响，未采集 CPU 调用栈采样。
