# `moon-tla` 与官方 Java TLC `v1.7.4` 语义对齐矩阵

本文记录 `moon-tla` 对 TLA+ 语言子集、TLC `.cfg` 配置、对称性约简与时序活性检测的覆盖范围。当前对拍结果见 [README](../README.md)。

## 1. 支持矩阵

| 类别 | 支持特性 | 覆盖与语义 |
| --- | --- | --- |
| 模块与作用域 | 同目录或源字符串中的自定义 `EXTENDS`，`LOCAL`，命名和非命名 `INSTANCE ... WITH`，`CONSTANTS`、`VARIABLES`、`ASSUME` | 递归加载扩展模块，合并导出的声明与算子，保留各源模块的私有引用。循环依赖会报出模块链。相间位协议、Lamport 互斥、广义水壶问题和内部存储器均用原文多模块规约参与对拍。 |
| 算子与函数 | 命名高阶参数 `F(_)`、`F(_, _)`，`LAMBDA` 操作数，`LET`，`RECURSIVE Op(_, _)`，有限函数定义 `F[x \in S] == e` | 可传递命名算子与捕获外层绑定的 `LAMBDA`。有限函数按需计算递归分支，整函数取值时枚举有限域。递归重新访问尚未求值完毕的同一函数键时返回错误。算子常量可通过 `.cfg` 用同元数算子赋值。动作求解保留直接状态变量实参的当前和下一状态引用。 |
| 值与标准模块 | `Naturals`、`Integers`、`Sequences`、`FiniteSets`、`Bags`、`TLC` | 支持集合映射和过滤、序列 `SelectSeq`、`SubSeq` 与 `SortSeq`、`Cardinality` 和部分符号化 `IsFiniteSet`、多重集 `(+)` / `\oplus`、`(-)` / `\ominus`、`\sqsubseteq`、`BagOfAll` 与 `SubBag`。支持在 `.cfg` 中为 `Nat`、`Int`、`Seq` 提供有限替代。 |
| TLC 配置 | `INIT`、`NEXT`、`SPECIFICATION`、`INVARIANT(S)`、`PROPERTY / PROPERTIES`、`CONSTANT(S)`、`SYMMETRY`、`CHECK_DEADLOCK`，`CONSTRAINT(S)`、`ACTION_CONSTRAINT(S)`、`VIEW`、`ALIAS`、`POSTCONDITION` | 状态约束检查初始和后继状态，动作约束检查当前与后继状态。排除的候选仍计入 generated states，并参与不变量检查。死锁按原始 `Next` 的后继判定。`VIEW` 对去重指纹投影，搜索保留完整值。ALIAS 在输出时投影反例和单步调试视图。POSTCONDITION 在成功完成模型检验后求值一次，可读最终搜索统计。 |
| 对称性 | `SYMMETRY` 与 `Permutations(S)`，支持多个对称集合 | 对 $|G| \le 120$ 计算确定性轨道代表。需要性质检查时采用未按对称性合并的图。 |
| 安全性与活性 | `UNCHANGED`、`ENABLED`、`[Next]_vars`、`[][Action]_vars`、`WF` / `SF`、嵌套命题 LTL 和顶层有界全称量化 | 确定性 BFS 给出最短安全反例。活性检测使用广义 Büchi 自动机和公平性 SCC 剪枝，并回放具体 lasso。上游对拍比较活性违例的性质、见证状态数及回环起点。 |
| PlusCal | C-syntax / P-syntax、`--algorithm` / `--fair algorithm`、`define`、单进程和集合进程、`fair` / `fair+`、标号公平性、确定和非确定初始化 | 支持并行赋值和函数或记录的下标更新、`skip`、`assert`、`await` / `when`、`print`、`if` / `elsif` / `else`、`either` / `or`、`with`、`while`、`goto`、宏和带栈过程调用。 |

## 2. 当前边界

1. **模块与证明**。原版 Bakery、Voting 等文件的普通定理和证明步骤可随源码加载，模型检验执行规约中的可执行谓词。证明检查、一般 `ASSUME/PROVE` 语法、内嵌模块和依赖 Java 覆盖的社区算子仍有限制。自定义模块需要随输入提供。
2. **算子与值**。仅支持有限可枚举的状态。实际求值时遇到未覆盖的无界 `CHOOSE` 会报错，需要在 `.cfg` 赋模型值。函数整体取值要求有限域，递归深度和有限集合枚举有上限。任意高阶参数转传、模块限定 `.cfg` 覆盖和无限集运算仍有限制。数值采用 64 位整数。
3. **时序与配置**。时序量化 `\AA` 和 `\EE`、部分嵌入复杂 LTL 的动作公式仍未覆盖。`VIEW` 需要保留被检查性质关心的状态和可达行为。丢失这些信息的投影不能用于推断原状态空间中的性质。
4. **搜索资源**。引擎采用单线程、内存状态图。在 Init 枚举原始候选和 BFS 存入新状态时实行资源上限。表达式中仍可能物化有限集合，并受到相关枚举上限约束。
5. **跨实现检查**。安全违例的计数描述发现第一个反例前的探索前缀。多解 `CHOOSE` 或多条等长反例可能因枚举顺序而产生不同的有效结果。216 组 TLA+ 配置匹配判定、搜索计数和深度，其中 185 组来自 48 份上游规约。82 组 T4 新配置还逐项比较了完整赋值、初态和有向边。另有 16 组 PlusCal 现场翻译对拍，合计 232 组。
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

动作求解对完整且独立的槽位赋值使用预编译闭包，把常量键、量词绑定和简单读写从每态求值中提取。读取只访问当前状态槽。EXCEPT 沿更新路径复制受影响的容器，相等更新沿用旧值。能静态展开的动作存在量词逐个见证产生后继，保留枚举次序和重复候选。一般约束和动态分支由通用求解器处理。状态值去重沿用 128 位指纹的碰撞假设。宽 BFS 前沿、长反例与大规模活性图仍会增加内存需求。 [同机基准与运行方法](../README.md#performance-and-peak-memory)

客户端 WPR 无法启用系统 CPU 采样策略。改用针对 d5e4954 等价优化构建的进程内指令指针取样。扩大 Raft 配置返回 337,069 个唯一态、1,950,310 个生成态和深度 32。5,792 个样本中有 2,534 个指向可执行文件，下面是该子集的函数自耗时样本，百分比按 2,534 为分母。

| 路径 | 样本数 | 占可执行文件内样本 |
| --- | ---: | ---: |
| 求值分派 `eval_expr` 与全称量词循环 | 559 | 22.1% |
| 引用计数释放 `moonbit_drop_object` | 286 | 11.3% |
| 函数键查找和 EXCEPT 路径更新 | 249 | 9.8% |
| 状态指纹混合、缓存和增量入口 | 263 | 10.4% |
| 指纹索引桶查找 | 143 | 5.6% |
| 动作访问和 BFS 后继回调 | 127 | 5.0% |
| 作用域变量查找和绑定 | 77 | 3.0% |
| 引用数组分配、复制和搬移 | 118 | 4.7% |

对保留的 d5e4954 native release、T4 native release 和单 worker Java TLC v1.7.4 各运行五次。表格每格依次为墙钟耗时中位数、每秒生成状态及峰值工作集中位数。两版 native 都关闭图预览，耗时含进程启动。

| 工作负载 | 唯一态 | 生成态 | 深度 | d5e4954 | T4 | Java TLC v1.7.4 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Grid 100x100 | 10,000 | 20,001 | 199 | 22.6 ms / 885,259 / 9.3 MiB | 20.5 ms / 975,897 / 9.3 MiB | 713.7 ms / 28,025 / 130.9 MiB |
| Grid 200x250 | 50,000 | 100,001 | 449 | 56.3 ms / 1,775,763 / 13.4 MiB | 50.0 ms / 1,999,296 / 13.4 MiB | 825.0 ms / 121,216 / 202.0 MiB |
| Grid 400x250 | 100,000 | 200,001 | 649 | 106.4 ms / 1,879,666 / 18.2 MiB | 83.2 ms / 2,404,803 / 18.0 MiB | 861.7 ms / 232,109 / 217.5 MiB |
| Grid 1000x500 | 500,000 | 1,000,001 | 1499 | 445.3 ms / 2,245,882 / 48.3 MiB | 397.3 ms / 2,517,052 / 48.4 MiB | 1,289.7 ms / 775,347 / 323.4 MiB |
| **Grid 1000x1000** | 1,000,000 | 2,000,001 | 1999 | 876.6 ms / 2,281,639 / 85.9 MiB | 758.5 ms / 2,636,730 / 86.9 MiB | 1,500.8 ms / 1,332,655 / 492.8 MiB |
| RaftLogScale | 29,923 | 143,953 | 22 | 584.8 ms / 246,158 / 13.4 MiB | 159.3 ms / 903,727 / 13.3 MiB | 1,183.2 ms / 121,669 / 340.0 MiB |
| **RaftLogScale (4 terms, 5 entries)** | 337,069 | 1,950,310 | 32 | 8,170.3 ms / 238,709 / 47.3 MiB | 2,032.3 ms / 959,651 / 45.7 MiB | 4,195.5 ms / 464,855 / 1302.7 MiB |

Raft 扩大配置耗时较 d5e4954 下降 75.1%，用时为 Java TLC 的 48.4%。Raft 29K 耗时下降 72.8%，1M 网格耗时下降 13.5%。

134 组旧 TLA+ 配置回放了 d5e4954 与 T4 的判定及计数。其中 18 组的结构化反例逐字段一致。

## 6. 确定性差分 Harness

`python -u demo/verify_fuzz_tlc.py` 使用种子 `0x4d4f4f4e`。324 个表达式用例来自九类生成器，每类 36 个，比较每个表达式的整数结果。108 个微型状态机包含常规安全检查、状态约束、不变量反例、确定性 PlusCal、非确定性 PlusCal 和下一态表达式中的带撇命名谓词。通过的模型比较初态、完整赋值、有向边和搜索计数，预期失败的模型比较判定和最短反例的状态序列。

Harness 对成功范畴输出 `demo/out/fuzz-oracle-results.json`。出现差异时把独立的 `.tla`、`.cfg`、种子和诊断写入 `demo/out/fuzz-failures/`。表达式先按类别批量执行，出错后逐项重试以保留单模型复现。

| 实际发现 | 首个复现种子 | 最小复现要点和修复 |
| --- | --- | --- |
| Bags 标准反斜杠拼法无法解析 | `0x1ab8b2197b758912` | `SetToBag({1}) \oplus SetToBag({1})` 触发词法错误。词法器将 `\oplus` 和 `\ominus` 映射到已有的多重集运算。 |
| 有限域递归函数触发栈溢出 | `0xa6bbea2d013eb5ee` | `LET F[n \in 0..2] == IF n = 0 THEN 1 ELSE F[n-1] + n IN F[2]` 命中旧版每次调用重建整函数的路径。函数应用先按键绑定，递归守卫按需求值，重复进入同一未完成调用时报错。 |
| 部分后继中的带撇命名谓词无法求值 | `0x6d4cd1f8d4fcfc11` | `Ready == x = 1` 和 `Next == x' = 1 /\ y' \in {FALSE, Ready'}` 会误读仍未赋值的 `y'`。带撇表达式现在按需读取已赋值槽。 |

三项均加入 `t4_test.mbt`。PlusCal 差分未发现翻译器缺陷。最终回放还验证了带撇的 `ENABLED` 在完整后继上保持原行为，并增加了独立测试。

## 7. 上游配置与版本边界

- Java TLC v1.7.4 的配置读取器早于 `ALIAS` 和 `POSTCONDITION`。TokenRing 用原始 `Alias` 算子验证 moon-tla 调试视图，Java 对拍使用临时配置核对状态空间。POSTCONDITION 由独立测试检查成功、违反和提前遇到安全错误的路径。终检统计支持 `distinct`、`generated`、`diameter` 和 `queue`。运行时长、模拟统计与高级轨迹 API 仍有待覆盖。
- Voting 的两个双选票配置另行比较过完整图。2 acceptors、1 value、2 ballots 的两端同为 33 态和 54 条边，moon-tla / TLC 生成 55 / 59 态。2 acceptors、2 values、2 ballots 同为 57 态和 90 条边，生成 91 / 99 态。这两组未计入严格对拍。
- T4 的 EWD840 检查原始安全不变量和 Liveness。带 `TDSpec` 的完整时序精化用例、Huang 的权重模型和依赖生成模式及外部 CSV / R 的 SimTokenRing 未进入通过集。EWD998PCal 的两组检查使用上游文件内的预翻译。
