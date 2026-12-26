# `moon-tla` 与官方 Java TLC `v1.7.4` 语义对齐矩阵

本文记录 `moon-tla` 当前已发布版本 0.10.1（含 T18）对 TLA+ 语言子集、TLC `.cfg` 配置、对称性约简与时序活性检测的覆盖范围。[12 月评审导览](JUDGING.md) · [上游逐项结果](../README.md#official-java-tlc-v174-differential-oracle)

**650/650 = 589 TLA+ + 61 PlusCal**，其中 287 组 TLA+ 完整状态图匹配。644 组（585 组 TLA+、59 组 PlusCal）搜索计数和见证指标完全一致。另 6 组反例的判定一致，允许有效回环或首次安全违例前的搜索前缀不同，范围限定在 [对拍脚本](../demo/verify_tlc.py) 的 `ALLOWED_DIFFERENCES`。分阶段记录按当时的样本范围统计。

## 1. 支持矩阵

| 类别 | 支持特性 | 覆盖与语义 |
| --- | --- | --- |
| 模块与作用域 | 同目录或源字符串中的自定义 `EXTENDS`，`LOCAL`，命名、非命名、带参数及嵌套 `INSTANCE ... WITH`，`LET Alias[(params)] == INSTANCE Mod [WITH ...]`，内嵌子模块，`CONSTANTS`、`VARIABLES`、`ASSUME` | 递归加载扩展模块与子模块，合并导出的声明与算子，保留各源模块的私有引用，并逐段校验嵌套带参数实例实参个数。局部 `LET` 实例支持作用域遮蔽、外层形参/局部定义捕获与 `.cfg` 覆盖委托。循环依赖会报出模块链。相间位协议、Lamport 互斥、广义水壶问题、内部存储器、CheckpointCoordination、KVsnap 和 DiskSynod 均用原文多模块规约参与对拍。 |
| 算子与函数 | 命名高阶参数 `F(_)`、`F(_, _)`，`LAMBDA` 操作数，内置一元/二元运算符作为高阶算子实参（含 `\intersect`、`\union`、`+`、`*`、`\subseteq`、`<`、`~`、`-.`、`UNION` 等及 `WITH` 替换），`LET`，`RECURSIVE Op(_, _)`，有限函数定义 `F[x \in S] == e` | 可传递命名算子、捕获外层绑定的 `LAMBDA` 以及内置运算符。有限函数按需计算递归分支，整函数取值时枚举有限域。递归重新访问尚未求值完毕的同一函数键时返回错误。算子常量可通过 `.cfg` 用同元数算子赋值。动作求解保留直接状态变量实参的当前和下一状态引用。 |
| 值与标准模块 | `Naturals`、`Integers`、`Sequences`、`FiniteSets`、`Bags`、`TLC` | 支持集合映射和过滤、序列 `SelectSeq`、`SubSeq` 与 `SortSeq`、`Cardinality` 和部分符号化 `IsFiniteSet`、多重集 `(+)` / `\oplus`、`(-)` / `\ominus`、`\sqsubseteq`、`BagOfAll` 与 `SubBag`。支持在 `.cfg` 中为 `Nat`、`Int`、`Seq` 提供有限替代。 |
| TLC 配置 | `INIT`、`NEXT`、`SPECIFICATION`、`INVARIANT(S)`、`PROPERTY / PROPERTIES`、`CONSTANT(S)`、`SYMMETRY`、`CHECK_DEADLOCK`，`CONSTRAINT(S)`、`ACTION_CONSTRAINT(S)`、`VIEW`、`ALIAS`、`POSTCONDITION` | 状态约束检查初始和后继状态，动作约束检查当前与后继状态。排除的候选仍计入 generated states，并参与不变量检查。死锁按原始 `Next` 的后继判定。`VIEW` 对去重指纹投影，搜索保留完整值。ALIAS 在输出时投影反例和单步调试视图。POSTCONDITION 在成功完成模型检验后求值一次，可读最终搜索统计。 |
| 对称性 | `SYMMETRY` 与 `Permutations(S)`，支持多个对称集合 | 对互不相交的置换集合求字典序最小轨道代表。最多 16 个参与置换的模型值，每个状态最多搜索 200,000 个节点。配置含 `PROPERTY` 时保留具体图。[T14 实测与边界](#t14) |
| 安全性与活性 | `UNCHANGED`、`ENABLED`、`[Next]_vars`、`[][Action]_vars`、`WF` / `SF`、嵌套命题 LTL 和顶层有界全称量化 | 确定性 BFS 给出最短安全反例。活性检测使用广义 Büchi 自动机和公平性 SCC 剪枝，并回放具体 lasso。上游对拍比较活性违例的性质、见证状态数及回环起点。 |
| PlusCal | C-syntax / P-syntax、`--algorithm` / `--fair algorithm`、`define`、单进程和集合进程、`fair` / `fair+`、标号公平性、确定和非确定初始化 | 支持并行赋值和函数或记录的下标更新、`skip`、`assert`、`await` / `when`、`print`、`if` / `elsif` / `else`、`either` / `or`、`with`、`while`、`goto`、宏和带栈过程调用。 |

## 2. 当前边界

1. **模块与证明**。原版 Bakery、Voting、Synod 等文件的普通定理、证明步骤与内嵌子模块可随源码加载，模型检验执行规约中的可执行谓词。证明检查、一般 `ASSUME/PROVE` 语法和依赖 Java 覆盖的社区算子仍有限制。自定义模块需要随输入提供。
2. **算子与值**。仅支持有限可枚举的状态。实际求值时遇到未覆盖的无界 `CHOOSE` 会报错，需要在 `.cfg` 赋模型值。函数整体取值要求有限域，递归深度和有限集合枚举有上限。任意高阶参数转传、模块限定 `.cfg` 覆盖和无限集运算（除符号化 `\in` 与 `\subseteq` 场景外）仍有限制。数值采用 64 位整数。
3. **时序与配置**。时序量化 `\AA` 和 `\EE` 支持语法解析（便于加载包含精化定理的模块），但在求值与模型检验时明确拒止。动作时序与公平性见第 11 节。`VIEW` 需要保留被检查性质关心的状态和可达行为。丢失这些信息的投影不能用于推断原状态空间中的性质。
4. **搜索资源**。引擎采用单线程、内存状态图。在 Init 枚举原始候选和 BFS 存入新状态时实行资源上限。表达式中仍可能物化有限集合，并受到相关枚举上限约束。
5. **跨实现检查**。589 组 TLA+ 配置匹配判定、搜索计数和深度，其中 558 组来自 108 个上游入口，含 1 组 MCCRDT 的有限等价 Java 参考关系。287 组配置还比较了完整赋值、初态和有向边，其中 T4 有 82 组，T7、T8 各 8 组，T11 有 10 组，T12 有 16 组，T13 有 20 组，T14 有 32 组，T15 有 22 组，T16 有 35 组，T17 有 40 组，T18 有 14 组。11 份 PlusCal 算法有 61 组现场翻译对拍，合计 650/650 组通过。安全违例的计数到第一个反例为止。上游复制日志原配置的两端都报告 InSync 违例，选择了长度不同的商图 lasso。
6. **PlusCal**。每次翻译接受一个算法注释块。标号写法遵守 PlusCal 的语句边界规则，同一进程或过程内重复的标号、未定义的跳转和调用会报出原始行列。无标号单进程可自动补标号。官方翻译器的 `-label`、`-spec`、校验和与 Toolbox 元数据未复刻。省略变量初值时，在 `.cfg` 中为生成的 `defaultInitValue` 指定模型值。过程调用和打印分别需要源模块引入 `Sequences` 和 `TLC`。本机及浏览器检验器会求值 `print` 的表达式，打印输出由 Java TLC 实现。生成代码使用的 TLA+ 表达式仍受本节所列模型检验边界约束。 [PlusCal C-syntax 用户手册](https://lamport.azurewebsites.net/tla/c-manual.pdf) · [P-syntax 用户手册](https://lamport.azurewebsites.net/tla/p-manual.pdf)

## 3. PlusCal 端到端对拍

固定版本的上游原文件保留作者、原始算法和预翻译。对拍在临时目录剥离预翻译，分别运行 MoonBit 和同一个官方 v1.7.4 JAR 内的 `pcal.trans`，两个新产物均进入 Java TLC。同时运行上游预翻译加 Java TLC，以及 MoonBit 自翻译加自检验。 [样本出处和配置](../demo/specs/upstream/README.md)

| 算法 | 配置数 | MoonBit 翻译 → Java TLC | MoonBit 翻译 → moon-tla | distinct / generated / depth |
| --- | ---: | --- | --- | --- |
| Chang–Roberts | 6 | 选举活性通过，`Termination` 违例 | 同左 | 3、4、5 节点分别为 137/227/10、823/1,791/15、5,455/15,113/21 |
| Dijkstra Mutex | 1 | 通过 | 通过 | 660 / 1,322 / 29 |
| Dining Philosophers | 6 | 全部通过 | 全部通过 | NP 2–7 分别为 11/23/11、19/58/17、35/141/23、67/336/29、131/787/35、259/1,814/41 |
| N-Queens | 3 | 公平终止通过，`NoSolutions` 和无公平假设的 `Termination` 违例 | 同左 | 完整探索 786 / 2,972 / 17。安全违例在不同搜索前缀遇到 |
| Echo | 2 | 全部通过 | 全部通过 | 完全图 75 / 116 / 16，原文的连通图选择 19 / 26 / 14 |
| EWD687a | 4 | 全部通过 | 全部通过 | 队列界 1–4 为 157/664/15、343/1,574/17、601/2,868/19、931/4,546/21 |
| 2PC with BTM | 5 | 全部通过 | 同左 | 原版 1,245/5,841/15。2 RM 下按无故障、仅 TM、仅 RM、两者均可故障依次为 71/218/10、113/354/12、163/460/10、257/738/12 |
| Slush | 4 | 全部通过 | 全部通过 | 迭代 1–4，2,498 至 19,376 个唯一态 |
| Binary Search | 16 | 全部通过 | 全部通过 | 4 种值域大小与 4 种序列长度界，3 至 1,055 个唯一态 |
| Misra Reachable | 2 | 全部通过 | 同左 | 2、3 节点均为 8 / 11 / 6 |
| Misra ParReach | 12 | T8 的 6 组 Termination 和 T11 的 6 组 Refines 全部通过 | 同左 | 1、2、3 个进程分别为 28/34/16、393/747/18、3,993/10,704/21 |

61 组中有 60 组的四路搜索计数和深度一致，其中 59 组的见证指标也完全一致。Chang–Roberts 常规配置还对齐了完整图的 137 个状态赋值、8 个初态和 219 条有向边。N-Queens 的 `NoSolutions` 四路都给出 5 状态最短反例。Chang–Roberts 的 3、4、5 节点终止反例分别有 4、5、6 个状态，均在最后一个状态停顿。N-Queens 的无公平终止检查允许初态无限停顿，模型检验器可以选择不同的有效 lasso。逐组计数和见证记录在 `demo/out/pcal-oracle-results.json` 与 `demo/out/pcal-oracle-summary.md`。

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

### T16 同机性能与内存矩阵

运行 [`python3 demo/benchmark_matrix.py`](../demo/benchmark_matrix.py)。本轮使用 Windows 11、Intel Core Ultra 9 275HX、MoonBit 0.1.20261126 和 Temurin 17.0.10。native release 关闭图预览。Java TLC v1.7.4 校验 JAR 后用单 worker 和 Parallel GC。每轮串行轮换首个执行项，每格独立启动五次。墙钟耗时含启动、解析和输出，不含构建与下载。峰值工作集按子进程读取，包含 JVM，非堆占用。Windows 读取 PeakWorkingSetSize，POSIX 读取 wait4 的 ru_maxrss。两项分别取中位数。

| 负载 | 对称约简 | 唯一态 | 生成态 | 深度 | 压缩比 | T15 native ms / MiB | T16 native ms / MiB | TLC 1.7.4 ms / MiB |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Grid 1000×1000 | - | 1,000,000 | 2,000,001 | 1999 | - | 1,149.7 / 86.0 | 707.2 / 87.0 | 1,390.3 / 493.8 |
| RaftLogScale | - | 29,923 | 143,953 | 22 | - | 176.3 / 13.5 | 131.4 / 13.5 | 1,154.7 / 357.8 |
| RaftLogScale（4 任期、5 条目） | - | 337,069 | 1,950,310 | 32 | - | 2,060.7 / 45.8 | 1,577.3 / 45.9 | 3,776.3 / 1,313.4 |
| SimpleRegular P7 | - | 57,964 | 265,757 | 22 | - | 3,015.0 / 20.5 | 384.7 / 18.3 | 1,254.7 / 407.9 |
| TwoPhase RM6 | - | 50,816 | 402,306 | 20 | - | 1,630.4 / 18.7 | 1,035.7 / 18.8 | 1,231.2 / 364.5 |
| SimpleAllocator C6R1 | 关 | 256 | 1,057 | 8 | - | 35.1 / 9.7 | 13.6 / 9.7 | 716.2 / 125.0 |
| SimpleAllocator C6R1 | 开 | 13 | 64 | 8 | 19.69× | 24.7 / 9.6 | 11.7 / 9.7 | 748.3 / 146.6 |
| SimpleAllocator C6R2 | 关 | 65,536 | 434,689 | 9 | - | 8,695.9 / 24.7 | 777.3 / 21.2 | 1,943.7 / 794.9 |
| SimpleAllocator C6R2 | 开 | 275 | 2,136 | 9 | 238.31× | 1,177.8 / 9.7 | 25.7 / 9.7 | 1,252.4 / 467.8 |
| GermanControl N3 | 关 | 27,513 | 109,729 | 27 | - | 846.1 / 12.9 | 385.5 / 13.0 | 1,226.1 / 337.7 |
| GermanControl N3 | 开 | 4,947 | 19,748 | 27 | 5.56× | 772.8 / 9.7 | 191.3 / 9.8 | 901.4 / 240.3 |
| FLASH N2D3 | 关 | 22,716 | 91,680 | 21 | - | 1,348.3 / 15.6 | 463.3 / 15.8 | 1,468.4 / 451.6 |
| FLASH N2D3 | 开 | 2,274 | 9,101 | 21 | 9.99× | 631.1 / 9.9 | 99.1 / 10.0 | 902.6 / 246.5 |
| ACP_SB P3 | 关 | 54,944 | 218,352 | 21 | - | 1,607.9 / 18.6 | 485.4 / 18.7 | 1,333.0 / 346.7 |
| ACP_SB P3 | 开 | 10,100 | 40,208 | 21 | 5.44× | 1,798.3 / 10.2 | 154.5 / 10.3 | 972.6 / 263.6 |

T15 列沿用同机提交 `c8113f9` 的历史中位数，T16 与 Java TLC 为本轮 150 次独立进程的结果。15 行判定、唯一态、生成态与深度均匹配。本轮 native 在 15 行的耗时和峰值工作集都低于 TLC。ACP_SB P3 开启约简后从 485.4 ms 降到 154.5 ms。SimpleRegular P7 与未约简的 SimpleAllocator C6R2 相对 T15 分别提速 7.84 倍和 11.19 倍。T15 与 T16 分次测量，系统负载与进程启动也会影响差值。部分行的 native 峰值较 T15 略高，例如 Grid 从 86.0 MiB 增至 87.0 MiB。

所有行均为 OK。每轮逐项核对判定、唯一态、生成态、深度。初态深度为 1。压缩比为关 / 开的唯一态数。每对配置只增删 `SYMMETRY`，要求 native 实际开启折叠且深度不变。测量为有限模型的同机结果，短任务对进程启动和主机负载敏感。

- Grid 是合成网格，RaftLogScale 为仓库的有界模型。上游 SimpleRegular 用 7 个进程检查并发寄存器，TwoPhase 对 6 个资源管理器检查 TPTypeOK。
- SimpleAllocator 独立置换客户端与资源。GermanControl 对 3 节点检查 TypeOK 和 Coherence，省略单独的 Refinement。FLASH 对 2 节点和 3 个数据值检查原有安全不变量。ACP_SB 对 3 个参与者检查 TypeInv，沿用关闭死锁检查的设置。
- 对称矩阵只测安全搜索，不推断活性、无死锁或无界正确性。基准不额外计入对拍总数。

134 组旧 TLA+ 配置回放了 d5e4954 与 T4 的判定及计数。其中 18 组的结构化反例逐字段一致。

## 6. 确定性差分 Harness

`python -u demo/verify_fuzz_tlc.py` 使用种子 `0x4d4f4f4e`。324 个表达式用例来自九类生成器，每类 36 个，比较每个表达式的整数结果。144 个微型状态机覆盖常规安全检查、状态约束、不变量反例、确定性和非确定性 PlusCal、动作表达式中的带撇命名谓词、Action-LTL 以及动作组合。通过的模型比较初态、完整赋值、有向边和搜索计数，预期失败的模型比较判定和最短反例的状态序列。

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
- T4 的 EWD840 检查原始安全不变量和 Liveness。T11 补充了带 `TDSpec` 的完整时序精化用例。Huang 的权重模型和依赖生成模式及外部 CSV / R 的 SimTokenRing 未进入通过集。EWD998PCal 的两组检查使用上游文件内的预翻译。

## 诊断与活性检查（T5）

T5 新增 7 个入口、33 组配置，逐配置比较 Java TLC v1.7.4 的判定、唯一态、生成态和深度。12 个 TLA+ 源文件和 8 个上游配置逐字节保留，其余配置只改变模型参数。SimpleRegular 原始 8 进程配置因达到 277,726 个状态使用 400,000 状态上限。FlashProtocol 包含原始公平性与进展属性。 [原文和配置清单](../demo/specs/upstream/README.md#t5-additions)

运行 `moon-tla check SPEC.tla --cfg MODEL.cfg --coverage --format json` 获取分支命中次数、生成候选数、新增去重状态数和两项占比。早停时标记部分探索。覆盖率只计 BFS 实际处理的候选。启用覆盖率不改变分支枚举次序，也不把图预览重放计入统计。

运行 `moon-tla lint SPEC.tla --cfg MODEL.cfg --format json` 进行静态诊断。分析以配置选择的 Next 为入口，跟踪顶层分支、可解析的动作调用、简单 primed 等式或成员关系及 UNCHANGED 元组。Linter 对级别、递归、高阶参数、求值依赖的可满足性和运行时不可达性只做有限静态判断。运行时死动作按已完成的有界 BFS 判定。PlusCal 通过 `--pluscal` 检查新翻译，生成段使用生成后的坐标。浏览器将检查器和 Linter 分别接入 **Action Coverage** 和 **Lint** 标签页。

活性检查复用 Tarjan 工作数组，强公平性剪枝只重访保留的顶点，SCC 成员标记避免为每个分量清空全图。公平性准备按源状态缓存目标状态 ID，在简单模型上复用求解计划并增量构造状态指纹。通用 LTL 的 Büchi 乘积在规模允许时使用整数索引，较大的笛卡尔积回退到稀疏索引。基准复用相同的模型、配置和 native release 参数。运行 `python -u demo/benchmark_liveness.py --native-only --baseline-bin PATH_TO_T4_MAIN` 重放。

T5 诊断审计重跑 265 组配置，逐字段比较覆盖率开关前后的判定、搜索统计、图预览和反例，并检查各分支计数之和。500K 和 1M 网格、337K Raft 另行检查覆盖率开关，搜索结果和覆盖率合计均一致。218 组上游 TLA+ 配置和 16 组现场翻译配置中，223 组判定成功，Linter 在这些成功配置上产生 0 条诊断。缺陷单测分别检查漏写 UNCHANGED、未赋值的带撇变量、未用变量／常量／LOCAL、缺失入口、无效 cfg 引用、重复声明、恒假动作、恒真 IF 守卫及未支持语法的行列和规则码。

### T5 实测

同机以 e908fb5 的 native release 为基线。每个基准运行五次，表格记录墙钟中位数，包含进程启动。安全基准关闭覆盖率和图预览，状态计数与 Java TLC v1.7.4 一致。活性基准使用同样的 native 配置检查判定与状态计数。

| 工作负载 | 唯一态 / 生成态 / 深度 | T4 | T5 | Java TLC v1.7.4 |
| --- | ---: | ---: | ---: | ---: |
| Grid 1M | 1,000,000 / 2,000,001 / 1999 | 712.6 ms | 738.0 ms | 1,424.2 ms |
| Raft 337K | 337,069 / 1,950,310 / 32 | 1,951.7 ms | 1,909.8 ms | 3,983.0 ms |

两版峰值工作集在这两个模型上分别为 85.8 MiB 和 45.6 MiB。Grid 五轮中位数增加 3.6%。再交替执行顺序做 15 对纯 native 测量，Grid 的配对耗时差中位数为 −1.94%，95% bootstrap 区间为 [−3.34%, +0.24%]。Raft 的配对耗时差中位数为 −0.16%，95% bootstrap 区间为 [−0.47%, +1.34%]。两项复测均未检出稳定退化。

| 活性负载 | 唯一态 / 生成态 / 深度 | T4 | T5 | 倍速 |
| --- | ---: | ---: | ---: | ---: |
| FlashProtocol，2 节点 / 3 数据值 | 22,716 / 91,680 / 21 | 2,376.0 ms | 2,303.6 ms | 1.03× |
| 8,000 组独立状态的公平性 SCC | 24,000 / 32,000 / 2 | 294.6 ms | 68.6 ms | 4.29× |
| 相同状态图上的广义 Büchi 乘积 | 24,000 / 32,000 / 2 | 863.5 ms | 138.9 ms | 6.22× |

在公平性 SCC 基准中，旧路径为每个多顶点分量分配并复制覆盖整图的布尔数组。强公平性剪枝后又扫描整图寻找下一个 DFS 根。新路径只标记分量成员，并按剩余顶点重跑。Büchi 乘积复用该改动，按状态 ID 与自动机 ID 直接查找小至中等规模的乘积顶点。FlashProtocol 的端到端耗时同时包含 BFS 和公平性求解，因而表中提速小于专门构造的分量与乘积负载。

#### 活性阶段计时

在临时 native release 构建中用 Windows QueryPerformanceCounter 记录公平性准备、SCC 搜索和乘积图构建。每组交替运行 T4 与 T5 各五次，表中为阶段耗时中位数。同一检查阶段可执行多次，先在单次运行内求和。阶段计时与上面的未插桩基准单独采集。

| 负载与阶段 | T4 | T5 |
| --- | ---: | ---: |
| FlashProtocol · 公平性准备 | 1,241.8 ms | 1,220.0 ms |
| FlashProtocol · 公平性 SCC | 100.9 ms | 45.5 ms |
| 8,000 组 · 公平性准备 | 58.2 ms | 27.7 ms |
| 8,000 组 · 公平性 SCC | 215.7 ms | 7.6 ms |
| 广义 Büchi · 乘积图构建 | 79.3 ms | 42.5 ms |
| 广义 Büchi · 乘积图公平性 SCC | 722.3 ms | 25.4 ms |

普通与乘积 SCC 的主要降幅来自去掉逐分量全图初始化和强公平性重扫。乘积构建阶段同时包含谓词匹配、状态索引和边追加。真实 FlashProtocol 的主要活性成本仍是公平性准备中的动作求值。


## 8. ITF JSON 与轨迹验真

用 `check --format itf` 导出安全反例、死锁路径或活性 lasso。用 `step --format itf`、`simulate --format itf` 或工作台调试器导出执行路径。`ALIAS` 只影响交互显示，ITF 保存规约变量的原始值。在活性见证中，ITF 用零起始 `loop` 指向循环入口，最后一态到入口的边由该字段表示。 [ITF 格式规范](https://apalache-mc.org/docs/adr/015adr-trace.html)

运行 `moon-tla replay Spec.tla --cfg Model.cfg --trace execution.itf.json --format json`，或者在工作台打开 **Trace Replay**，把外部系统采集的状态粘贴或上传。工具验证初态、后续动作及每一态的不变量，检查配置的状态和动作约束。`--allow-stutter` 允许没有 `Next` 动作匹配的同态边。用 `--pluscal` 翻译算法源码后验真。返回首个失败的零起始步号、关联动作和候选后继的变量差异。若循环闭合失败，步号等于 ITF 状态数，`loop_target` 指向预期入口。SVG 同时展示轨迹前缀与失败差异。

投影轨迹只声明观测变量。验真器保留能解释整个前缀的隐藏状态候选，在成功时展示其中一个一致的解释。投影 lasso 要求一轮后回到同一个具体隐藏状态。默认每步最多处理 100,000 个完整候选，库调用可调整 `max_candidates`。耗尽预算、遇到不可枚举的隐藏域或遇到不支持的规约语义时返回求值错误。

标准 `#bigint` 以十进制字符串传输，当前求值器接受有符号 64 位范围。`#unserializable` 和超范围整数会报输入错误。支持标准序列、元组、集合、记录、一般函数和常量 `params`。moon-tla 给 TLC 模型值保存位置元数据，以便同名字符串仍然可区分。回放验证给定执行的安全语义。公平性与时序性质由模型检查入口判定。

## 9. T6 社区模块与上游边界

T6 支持 `SequencesExt` 的有限序列、前后缀及公共前缀，`FiniteSetsExt` 的最值、求和、乘积与对称差，`Functions` 的值域、限制函数和单射，以及 `Relation` 的有限关系判定和传递闭包。用户提供的模块源码可补充更多定义。TCP 原配置同时覆盖状态、动作约束与活性。复制日志对拍使用原规约的类型、滞后界和前缀视图。其 `AllExtending` 是带撇动作嵌入时序公式的剩余边界。Binary Search 的官方最大界可能触及有限函数枚举上限，因此对拍采用较小界。依赖动作组合 `\cdot` 的 CRDT、依赖 TLC 可变寄存器的 DieHardest，以及包含内层公平公式的 InnerSerial 在本轮没有对拍通过。 [上游文件及配置说明](../demo/specs/upstream/README.md#t6-additions)


## 10. T6 同机性能

T6 使用改动前保留的 `ba405ef` native release 二进制，每个负载运行五次，表内为中位数。活性脚本交替执行两版。全套安全脚本同时执行 Java TLC v1.7.4，核对判定、唯一态、生成态与深度。对拍结束后，两项大型安全基准再用两版 native 交替复测。

| 负载 | 唯一态 / 生成态 / 深度 | ba405ef | T6 | 峰值 RSS ba405ef / T6 |
| --- | --- | ---: | ---: | ---: |
| FlashProtocol，2 节点 / 3 数据值 | 22,716 / 91,680 / 21 | 2,531.5 ms | 1,239.7 ms | — |
| Fair SCC，8,000 独立分组 | 24,000 / 32,000 / 2 | 72.9 ms | 62.0 ms | — |
| 广义 Büchi，8,000 独立分组 | 24,000 / 32,000 / 2 | 142.3 ms | 130.3 ms | — |
| 网格 1M，native 交替 | 1,000,000 / 2,000,001 / 1,999 | 892.5 ms | 852.1 ms | 86.8 / 86.8 MiB |
| Raft 337K，native 最终交替 | 337,069 / 1,950,310 / 32 | 2,055.3 ms | 2,094.2 ms | 45.7 / 45.7 MiB |

全套安全基准中，网格 1M 为 1,085.3 → 1,098.8 ms，Raft 337K 为 3,852.1 → 3,356.4 ms。原先交替复测的 Raft 为 2,420.2 → 2,470.0 ms。最终交替复测的 wall time 增加 1.9%，进程 CPU 时间从 2,062.5 ms 降到 2,046.9 ms。各轮的 wall time 差异方向不同，两版计数与深度始终一致。原始记录在 `demo/out/t6-benchmark-first.log`、`demo/out/t6-safety-native.log` 和 `demo/out/t6-raft-controlled.log`。

FlashProtocol 对 22,716 个状态准备 9 项公平性义务。旧路径在公平动作求解中为大量未通过守卫的候选分配部分状态，对生成的边重复求值变量元组并计算目标指纹。T6 预编译只读当前状态的守卫，提前筛除不可用分支。变量元组符合条件时直接比较槽位，同一源状态跨义务复用指纹缓存，稀疏邻接行直接匹配真实后继。公平动作的使能仍根据原动作判断，允许探索的公平边仍受状态、动作约束和图邻接关系限制。

独立计时构建在相同负载上交替执行五次。FlashProtocol 使用 `liveness.mbt` 的响应式性质检查和公平 SCC 路径，`buchi.mbt` 的广义 Büchi 入口只在相应合成负载里被调用。

| FlashProtocol 阶段 | ba405ef | T6 |
| --- | ---: | ---: |
| 状态图构建 | 1,161.0 ms | 597.1 ms |
| 公平性准备 | 1,351.1 ms | 407.4 ms |
| 时序性质与 SCC | 202.6 ms | 232.9 ms |

公平性准备提速 3.32×，未加计时的端到端负载提速 2.04×。T5 记录的 2,303.6 ms 为当时的完整 FlashProtocol 负载。计时构建的逐阶段日志保存在 `demo/out/t6-profile-final.log`。

## 11. T7 Action temporal formulas and fairness

广义 Büchi 产品在顶点读取状态谓词，在当前转移读取动作谓词。已支持时序公式内的带撇谓词、`[Action]_vars`、`<<Action>>_vars` 及其与 []、<>、~> 和布尔联结的组合。停顿边以同一具体状态作为两端。VIEW 下使用搜索实际生成的具体后继求边真值，同一商图顶点之间的平行边也保留各自的真值和公平性。见证检查重放产品图的闭合步和公平性条件。VIEW 合并的完整状态可能具有不同的后续行为，得到的 lasso 描述商图执行。需要验真具体 ITF 执行时，应使用保留相应状态及迁移信息的投影。

`A \cdot B` 先枚举满足 A 的中间态，再以中间态作为 B 的当前态。求解器要求中间态的变量均有可枚举的值，支持嵌套、非确定赋值和相对中间状态的 `UNCHANGED`。BFS、调试器和 ITF 回放使用同一动作求解器。固定的 Java TLC v1.7.4 会拒绝执行 `\cdot`，原版 MCCRDT 也需要该发行版缺失的实验特性开关。moon-tla 对 `TLCGet("-Dtlc2.tool.impl.Tool.cdot")` 返回字符串 `"true"`，供规约检测动作组合支持。该兼容分支不读取 JVM 系统属性，也不提供通用的 TLC 可变寄存器。原版 MCCRDT 在 moon-tla 运行，T7 差分用 TLC 执行显式有限中间关系，并比较完整有向图。在 v1.7.4 可接受的时序写法上直接对拍。 [Java TLC v1.7.4 源码](https://github.com/tlaplus/tlaplus/blob/v1.7.4/tlatools/org.lamport.tlatools/src/tlc2/tool/impl/Tool.java) · [实验性动作组合](https://github.com/tlaplus/tlaplus/pull/805)

InnerSerial 的失败来自有限量词下的蕴含式 (oi # oj) => WF_…(Internal …) 被当作初态谓词。现在有限量词和常量守卫可以形成公平义务，复合或否定的 WF / SF 在 Büchi 公式中使用使能状态与已执行的边。原版入口用 Nat 的有限替代进行枚举。发布的测试使用单进程和队列界 1。自由变量仍需有限模型参数，SerialMemory 内的 `\EE` 隐藏量化仍超出当前范围。

| 上游配置 | 判定 | 唯一态 / 生成态 / 深度 |
| --- | --- | --- |
| MCDistributedReplicatedLog.AllExtending | 通过 | 37 / 271 / 4 |
| MCDistributedReplicatedLog 原版 | InSync 活性反例 | 37 / 271 / 4 |
| MCCRDT.TwoNodes（有限 Java 参考关系） | 通过 | 100 / 1,601 / 9 |
| MCInnerSerial.OneProcess | 通过 | 9 / 47 / 3 |
| APTokenRing.Small | 通过 | 27 / 72 / 1 |
| APTokenRing 原版 | 通过 | 46,656 / 248,832 / 1 |
| bcastFolklore.ThreeCorrect | 通过 | 1,000 / 9,788 / 7 |
| cf1s_folklore.ThreeCorrect | 通过 | 3,600 / 26,480 / 16 |
| good 原版锁精化 | 通过 | 9 / 9 / 5 |

原版三节点 MCCRDT 在 moon-tla 通过，计数为 25,000 / 900,001 / 16。两节点差分的完整图含 100 个唯一态和 520 条有向边。复制日志的两组配置各含 37 个唯一态和 196 条有向边。两端的 InSync 反例分别在同一商图上验真，且各自的循环都有一对始终不同步的日志。

默认确定性差分实测通过 324 个表达式和 144 个状态机，轻量档通过 108 个表达式和 36 个状态机。新增 Action-LTL 家族检查公平运行以及无限停顿反例，动作组合家族比较显式有限中间关系。当前 CI 将完整对拍拆为两个任务，与四目标及消费模块检查、工作台构建、轻量差分及诊断共五个矩阵任务，由 `verify` 汇总。[分片规则](#ci-分片)

T7 当时的完整对拍约用 10.1 分钟。对该轮配置重放覆盖率开关，判定、搜索统计、图预览和反例均一致，分支计数之和与总数相同。298 组成功的上游检查中，静态诊断在 cf1s_folklore 给出 1 条 unassigned-prime 警告。工作台的无头 Edge 回归记录 0 条控制台错误、0 条警告和 0 条页面错误。

### T7 同机性能抽检

在同一台 Windows 主机上以 3dd662d 的 native release 为基线。每款负载交替执行两版各五次，关闭图预览。表内为进程墙钟耗时和峰值工作集的中位数。每次运行的判定、状态计数和深度均一致。

| 工作负载 | 唯一态 / 生成态 / 深度 | T6 | T7 | 峰值工作集 T6 / T7 |
| --- | --- | ---: | ---: | ---: |
| Grid 1M | 1,000,000 / 2,000,001 / 1,999 | 1,544.7 ms | 1,532.9 ms | 85.9 / 86.0 MiB |
| Raft 337K | 337,069 / 1,950,310 / 32 | 3,975.0 ms | 3,866.6 ms | 45.7 / 45.7 MiB |
| FlashProtocol，2 节点 / 3 数据值 | 22,716 / 91,680 / 21 | 2,253.3 ms | 2,224.4 ms | 41.9 / 42.0 MiB |
| 公平 SCC，8,000 组 | 24,000 / 32,000 / 2 | 109.6 ms | 102.2 ms | 19.6 / 19.6 MiB |
| 广义 Büchi 产品，8,000 组 | 24,000 / 32,000 / 2 | 241.1 ms | 216.8 ms | 43.8 / 43.9 MiB |

三项实际负载的配对墙钟差中位数分别为 −7.97%、−4.76% 和 −0.38%。各案例的差异受运行波动影响，本次抽检未见明显退化。

## 12. T8 源码覆盖率与协议对拍

### PlusCal 源码位置

`check_pluscal_spec` 开启 `check_options(coverage=true)` 后，`coverage.actions` 的标号行保留生成动作名 `action`，并附带 `source`。翻译器在标号消歧前保存原名，在发射动作时合并该原子步的源码范围。行号从完整输入模块的第 1 行开始，包含首尾行。Queens 的 `nxtQ` 对应 51–64 行。多个分支合并成一个原子步时，区间可能跨过中间的其他标号，覆盖率仍按动作统计。

| 字段 | 含义 |
| --- | --- |
| `label` | 源标号。未显式标号时使用自动分配的 `Lbl_n`。 |
| `process` | 进程声明名。顺序算法使用算法名。过程列出静态可达的调用进程，共享过程合并计数。 |
| `procedure` | 仅过程内的动作包含此字段。 |
| `start_line`、`end_line` | 原始 PlusCal 所在模块中的起止行。 |

集合进程保留量词绑定，在进程和过程定义内部标记各标号分支。同一标号的各个实例共享一行，仍按不同源状态计命中。只有完整 BFS 的零命中行才标记为 DEAD。普通 TLA+、初始化和合成的 `Terminating` 行不附带 `source`。只有原始 PlusCal 翻译入口能提供坐标，直接检查预翻译 TLA+ 时不会猜测来源。

T7 的一般 LTL 兜底路径此前遗漏了 `VIEW` 折叠前的边目标。回归中 `hidden` 从 0 变为 1，投影始终为 0。`[](hidden' = hidden) \/ <>FALSE` 在单一商图顶点上仍有反例。修前错误返回 Ok，修后与其他 GBA 入口一致。

### T8 新增协议与完整图

每个新增入口都选取一组配置，比较原始状态赋值、初态和有向边集合。下表中的生成态计数包含初态和重复候选，图边按端点去重。另有 8 组 Misra 算法现场翻译检查，详见第 3 节。

| 上游入口 | TLA+ 配置数 | 完整图配置 | 唯一态 / 生成态 / 深度 | 初态 / 有向边 |
| --- | ---: | --- | ---: | ---: |
| Raynal 崩溃故障原子提交 nbacc_ray97 | 2 | N1 | 32 / 180 / 4 | 4 / 174 |
| Guerraoui 故障检测原子提交 nbacg_guer01 | 2 | N2 | 551 / 2,288 / 9 | 16 / 1,631 |
| SchedulingAllocator | 8 | C2R2 | 138 / 377 / 6 | 1 / 376 |
| MCGermanCMPWithMutex | 3 | N1 | 145 / 276 / 11 | 1 / 275 |
| MCGermanControl | 2 | N2 | 1,461 / 3,865 / 19 | 1 / 3,864 |
| MCGermanData | 6 | N2D2 | 3,390 / 9,914 / 19 | 2 / 9,912 |
| MCReachable | 2 | N2 | 8 / 11 / 6 | 1 / 10 |
| MCParReach | 6 | N2P2 | 393 / 747 / 18 | 1 / 746 |

新增的 18 份模块和 8 份原配置按固定提交逐字节保留。Raynal 和 CMP 直接运行原配置，其余 6 份原配置留在 `original/`。GermanControl 和 GermanData 的精化检查在两端都关闭对称性约简，保留其原有性质。Misra 的四节点原始函数空间超过枚举上限，有限配置保留原有的 CHOOSE 选图方式。T8 的并行配置检查 Inv 和 Termination，T11 另加 Refines。[文件清单、配置与审计命令](../demo/specs/upstream/README.md#t8-additions)

T8 新增的 39 组对拍均为严格匹配。该轮全部配置的覆盖率开关对比通过。判定、搜索计数、图预览和反例保持一致，生成数和去重数均能按行求和还原。在通过的 337 组上游检查中，`cf1s_folklore.ThreeCorrect` 保留一条 `unassigned-prime` 警告。无头 Edge 回归验证了标号、死分支和普通 TLA+ 的列显示，控制台错误、警告和页面错误均为 0。默认差分档通过 324 个表达式和 144 个状态机，轻量档通过 108 个表达式和 36 个状态机。

### T8 同机性能

Windows 11、Core Ultra 9 275HX、MoonBit 0.1.20261126。以 T7 提交 `f7c03d1` 的 native release 为基线，全部其他验证进程结束后，两版固定在同一逻辑处理器上，关闭图预览，按 AB、BA、AB、BA、AB 顺序执行。每次启动独立进程并断言判定为 OK，唯一态、生成态和深度与预期完全一致。下表给出 5 次中位数。

| 负载 | 唯一态 / 生成态 / 深度 | 墙钟 T7 → T8 | CPU T7 → T8 | 峰值工作集 T7 → T8 |
| --- | --- | ---: | ---: | ---: |
| FlashProtocol 公平活性 | 22,716 / 91,680 / 21 | 1,259.7 → 1,103.6 ms | 1,250.0 → 1,093.8 ms | 41.8 → 41.9 MiB |
| RaftLogScale | 337,069 / 1,950,310 / 32 | 2,451.5 → 2,263.2 ms | 2,421.9 → 2,265.6 ms | 45.7 → 45.7 MiB |

两项负载的 5 对测量均为 T8 更快，墙钟中位数分别下降 12.4% 和 7.7%。FlashProtocol 的 T7 / T8 范围为 1,257.6–1,273.4 / 1,094.5–1,123.6 ms，Raft 为 2,442.7–2,475.3 / 2,258.9–2,282.7 ms。Raft 本轮中位数仍高于第 10 节历史记录。

另在独立构建中插入单调时钟，交替测量 5 轮。FlashProtocol 建图从 651.8 降到 631.0 ms，公平性准备从 470.1 降到 396.2 ms，响应性质求值和 SCC 搜索合计从 193.2 降到 92.5 ms。Raft 搜索从 2,345.7 降到 2,160.4 ms。分阶段中位数来自单独进程，不能直接相加得到上表的墙钟时间。

编译期绑定的函数键和记录字段只缓存位置，读取前检查当前域的键，缺失时沿用原错误路径。动作求解跳过已求值且最多产生一个见证的前置守卫。响应性质在遍历前编译触发和目标谓词，不能编译时仍由通用求值器处理。安全搜索对最多 8 项的标量函数使用 1,024 槽的局部指纹缓存，命中前比较完整函数，索引冲突不会合并不同值。带 VIEW、对称约简和活性图的搜索不启用该缓存。

机器负载会显著影响绝对时间。与验证任务并行时，固定处理器的五轮中位数为 FlashProtocol 1,585.1 → 1,281.9 ms、Raft 3,147.5 → 2,715.0 ms。开发期间高负载下的另一组配对测量中，Raft 为 7,046.1 → 5,898.8 ms，FlashProtocol 为 3,638.3 → 3,686.5 ms，后者墙钟增加 1.3%，CPU 时间下降 7.9%。不把第 10、11 节历史耗时当作本次配对数据。

使用系统默认调度另跑仓库基准。两次分别从 T6（`3dd662d`）和 T7（`f7c03d1`）构建基线，各自与 T8 交替 5 轮。下表列出墙钟中位数，单位为 ms。四组目标负载的配对比较均有改善，1M 网格在两轮中分别慢 0.2% 和 2.5%。每个进程的计数、判定和深度均符合预期。

| 工作负载 | T6 → T8 | T7 → T8 |
| --- | ---: | ---: |
| FlashProtocol | 1,330.1 → 1,253.3 | 1,260.2 → 1,196.8 |
| RaftLogScale 337K | 2,646.2 → 2,201.0 | 2,361.4 → 2,191.8 |
| Grid 1M | 916.1 → 917.8 | 865.3 → 886.8 |
| 公平 SCC，8,000 组 | 70.8 → 66.2 | 62.0 → 56.7 |
| Büchi 乘积，8,000 组 | 158.0 → 137.5 | 137.8 → 133.0 |

复测使用 [README 中的两条命令](../README.md#sprint-t8-same-host-benchmarks)。安全脚本的 `--native-only` 模式跳过 Java，每轮反转两版程序的启动次序。上述时间只代表本机有限模型，不保证其他负载同幅度提速。

## T10 反例因果诊断

[`diagnose_counterexample`](../diagnosis.mbt) 按变量声明顺序读取轨迹中带有动态类型的 `TlaVal`，以相邻状态的实际值变化定位同任期改投、未收齐确认就提交、循环中持续等待三类事件。T15 增加了互斥冲突，T16 增加了[死锁守卫诊断](#t16)。工作台用 `root_step` 标出关键转移的目标状态，初态编号为 1。缺少类型或事件证据时保留通用摘要和原轨迹，不推断修复条件。[五类安全与故障对照](../README.md#diagnose-five-protocol-failures) · [回归测试](../t10_test.mbt)

## T11 refinement

精化映射 `INSTANCE M WITH v <- E` 将 `v'` 解释为在后继状态求整个 `E` 的值。算子体中的自由状态变量随之切换，量词绑定保留原作用域。`UNCHANGED` 对比投影前后的值，允许不同的具体状态映射到同一个抽象状态。检查 `R!Spec` 时分别验证初态、每条实际边上的 `[][R!Next]_R!vars` 和公平性。WF 要求持续启用的动作最终发生，SF 要求反复启用的动作反复发生，只有改变下标值的动作才计入。

### ENABLED 的边界

`ENABLED A` 重新绑定后继，不受当前边、可达性或模型约束限制。求解器枚举可执行的等式赋值、有界成员关系和量词，重试依赖尚未赋值变量的条件。存在性检查允许无约束的槽位，实际生成 Next 状态仍要求完整赋值。

对无法直接反解的派生表达式，求解器尝试用当前值、公平性检查中的可达状态值、单个布尔值翻转或整数相邻值补全空槽，逐项验证延迟条件和非停顿要求。找到一个具体见证即可证明启用。只有穷尽分支并排除所有解或证明所有解均停顿时，才能判定公平动作禁用。没有找到见证且仍有未决条件时，检查报 `ENABLED cannot decide` 并停止。此时可显式给出带撇变量的有限取值域。一般的无界存在量化和任意映射求逆超出支持范围。

### Java TLC v1.7.4 对拍

T11 新增的 16 组均严格匹配，其中 10 组 TLA+ 精化配置全部通过完整图比较。MCParReach 保留原始选图方式，N = 2、3 各运行 P = 1、2、3 的配置。两种节点数在同一进程数下得到相同计数。6 组还进入 PlusCal 现场翻译对拍。四节点原配置仍按原字节保存在 `original/`。

| 性质与边界 | 不同状态 / 生成状态 / 深度 | 初态 / 有向边 |
| --- | ---: | ---: |
| MCParReach Refines，P = 1 | 28 / 34 / 16 | 1 / 33 |
| MCParReach Refines，P = 2 | 393 / 747 / 18 | 1 / 746 |
| MCParReach Refines，P = 3 | 3,993 / 10,704 / 21 | 1 / 10,703 |
| EWD840 TDSpec，N = 1 | 6 / 13 / 2 | 4 / 7 |
| EWD840 TDSpec，N = 2 | 54 / 214 / 6 | 32 / 147 |
| EWD840 TDSpec，N = 3 | 302 / 2,001 / 9 | 192 / 1,349 |
| EWD840 TDSpec，N = 4 | 1,566 / 15,986 / 12 | 1,024 / 9,928 |

<a id="t12"></a>

## T12 高阶折叠与轨迹仿真

### CommunityModules 求值

[固定版源码](../demo/specs/upstream/_libraries) 中的 `MapThenFoldSet` 每次对剩余集合调用 `choose`，将选中元素映射后作为 `op` 的左实参，右实参来自余集的折叠结果。实现先记录映射结果，再逆序组合，避免构造幂集。选择器必须返回余集成员，输入最多 4,096 项。普通 `FoldSet` 直接按规范化集合顺序折叠。对集合、元组和函数等同类复合值，先比较元素个数，再比较各项。例如 `{{1,2},{3}}` 中先取 `{3}`。函数按规范化键顺序读取值，`FoldFunctionOnSet` 仅访问指定键，保留重复值。TLA+ 对一般集合的选择顺序没有可移植保证。依赖次序时应明确指定选择器或使用序列。

`FoldLeft(op,z,<<a,b>>)` 得到 `op(op(z,a),b)`，`FoldRight(op,<<a,b>>,z)` 得到 `op(a,op(b,z))`。`FoldSeq` 采用 `FoldFunction` 的规则。空输入返回基值。命名算子、局部定义、转传的算子参数和捕获外层绑定的 `LAMBDA` 共用求值器。这里支持的是上述有限子集，未实现所有社区模块或 Java 覆盖。

| 算子 | 语义与边界 |
| --- | --- |
| `kSubset(k,S)`、简写 `Ksubsets(S,k)` | 直接按递增下标枚举。k 越界得到空集，k 为 0 得到只含空集的集合。上限为 50,000 个子集及总计 1,000,000 个元素。 |
| `Quantify(S,P)` | 统计使布尔谓词成立的元素个数。 |
| `SelectInSubSeq(seq,from,to,P)` | 闭区间中首个命中的一基下标，无命中或空区间返回 0。非空范围必须在序列域内。二参数简写与 `SelectInSeq(seq,P)` 均查找全序列。 |
| `ReplaceAt`、`Remove` | 前者替换一处，域外整数下标保留原序列。后者删除全部相等项并保留相对顺序。 |
| `SetToSeqs(S)` | 每个元素恰好出现一次的所有序列。空集产生唯一的空序列，最多接受 8 个元素。 |

[MoonBit 测试](../t12_folds_test.mbt) 将内建算子与显式递归定义、子集过滤和单射函数集合对照。[专项测试](../demo/test_t12.py) 让 Java TLC v1.7.4 加载固定社区库，moon-tla 使用内建算子，检查同一个五状态规约。

### 确定性采样

`simulate_spec` 接受解析后的模块和配置，`simulate_from_sources` 可直接读取 TLA+ 或现场翻译 PlusCal。用 `simulation_options` 设置轨迹数、转移深度、种子、死锁开关、覆盖率和每次枚举的候选上限。默认值依次为 1、20、1、沿用 cfg、关闭、100,000。初态先去重，每一步从满足状态与动作约束的具体后继中采样。各轨迹连续使用同一 xorshift32 随机流。相同输入和 seed 可复现，Java TLC 的 `-simulate` 使用自己的随机流和动作选择方式。

每个采样状态均检查不变量，包括初态和达到深度上限的末态。仅在尝试继续且原始 Next 没有后继时报告死锁，候选被约束全部排除时只结束该轨迹。发现错误立即保留首条失败路径，否则保留最后一条。返回的 `result` 可用于 T10 诊断、SVG 与 ITF。路径无需最短。采样不检查时序性质、公平性或后置条件，不按 VIEW 或对称性合并状态。成功表示这些样本内未发现问题。

`states_generated` 统计所有采样状态（含每条初态），`transitions` 统计实际走过的转移，`distinct_states` 统计跨轨迹的不同原始状态指纹，`diameter` 为最长样本的状态数。保留当前轨迹、初态集合、当前步候选及累计去重指纹，仍要求每步可有限枚举。覆盖率只归因于采到的分支，始终标为不完整，未命中不能推断为死分支。

[24 个资源管理器的故障 2PC](../demo/specs/TwoPhaseBuggyLarge.cfg) 取 `--traces 50 --depth 64 --seed 42`。第 1 条轨迹的第 17 个状态已经提交，实际只收到了 r17 和 r21 的确认。第 18 个状态出现 r22 已提交、r3 已中止，触发 `TCConsistent`。ITF 回放保留 TypeOK 时全部 18 个状态合法，加回 TCConsistent 后在索引 17 重现失败。

### 上游对拍与诊断

[固定提交新增的 8 个入口](../demo/specs/upstream/README.md#t12-additions) 提供 44 组配置，含 Paxos 的抽象共识层、BOSCO、单步共识、陈旧视图收缩、时钟及存储器的精化与活性。16 组还比对完整图。专项折叠和仿真测试不计入对拍总数。

<a id="t13"></a>
## T13 浏览器仿真与社区库

### Studio 操作与结果

在 **Simulate** 模式下，设置轨迹数、最大转移深度和有符号 32 位种子，按 **Ctrl+Enter** 运行。选中 **Two-Phase Commit (24 RMs, Early Commit)** 会自动切到仿真并开启覆盖率，复现上文的第 18 个状态。事务管理器做决定前，24 个资源管理器各自可处于工作、准备或中止三种状态，仅这些组合就有 3²⁴ 种。这里验证的是一条具体路径。

`MoonTla.simulateSpec(tla, cfg, { traces: 50, maxDepth: 64, seed: 42, coverage: true })` 与检验器共用结果视图。可传 `pluscal: true` 保留生成源码和动作标号映射，省略 `checkDeadlock` 时沿用 cfg。也接受 `max_depth`、`check_deadlock`。返回的 `result` 附带 `seed`、`traces_run`、`sampled_states`、`distinct_states` 和 `longest_depth`。后者以转移为单位，等于 `diameter - 1`。界面与导出的 SVG 将采样成功标为 **SAMPLED**，不绘制全状态图。

`diagnosis`、`trace_svg` 和 `trace_itf` 与 `result` 同级。点击根因可跳转到图中对应的状态，**Replay trace** 会将 ITF 填入回放面板并立即按编辑器中的规约和配置验真。**Download ITF** 保存同一份 JSON。覆盖率始终为部分覆盖。27 个预设的 Node 烟测还覆盖空深度、死锁覆盖参数、确定性复跑和 PlusCal 源码映射。

### 18 个新增算子

依据[仓库固定的 CommunityModules 源码](../demo/specs/upstream/_libraries) 实现。该版本用 `SumSet` 表示集合求和，没有单独定义 `Mean`、`Sum` 或通用 `Exists`。

| 模块 | 语义与规模边界 |
| --- | --- |
| FiniteSetsExt | `ReduceSet(op,S,z)` 交换后两项调用 `FoldSet(op,z,S)`。`MapThenSumSet(f,S)` 保留不同输入映射得到的重复值，空集返回 0。`FlattenSet(S)` 等价于一层 `UNION S`。 |
| SequencesExt | `InsertAt` 允许在 1 到长度加一的位置插入。`RemoveAt` 按两个 `SubSeq` 拼接，索引 0 和长度加一返回原序列。`ReplaceAll` 替换全部相等项。`SelectLastInSeq` 和 `SelectLastInSubSeq` 返回最后命中的一基下标，未命中返回 0。 |
| SequencesExt | `Suffixes` 包含空序列，`SubSeqs` 仅枚举连续片段并去重。生成的序列元素总量上限为 1,000,000，按去重前计。已有的 `TupleOf(S,n)` 与 `[1..n -> S]` 一致，n ≤ 0 时只有空函数，正长度配空值域得到空集。 |
| Functions | `Inverse(f,S,T)` 对每个目标按 TLC 顺序选取首个原像，目标不在值域时选 S 首项，无见证时报错。`AntiFunction(f)` 取定义域和值域作为 S、T。 |
| Functions | `Injection`、`Surjection`、`Bijection` 只枚举可行前缀，最多 50,000 个函数。单元素值域的满射最多 1,000,000 项。`ExistsInjection`、`ExistsSurjection`、`ExistsBijection` 用有限基数判定，非空集到空集没有满射，两个空集间存在唯一双射。 |

[MoonBit 单测](../t13_extensions_test.mbt) 比较显式定义和枚举结果，覆盖空域、非单射、重复投影和超限拒绝。[Java 专项测试](../demo/test_t12.py) 让 TLC 直接加载固定版模块，与内建算子检查同一规约。

### 上游对拍与诊断

[8 个新增入口](../demo/specs/upstream/README.md#t13-additions) 共 48 组，20 组比较完整图。异步拜占庭模型仅核对无故障情形。MCVoting 的多个接收者配多个轮次时，候选配置的生成态数仍有差异，例如 A2V2B2 为 91 和 99，未计入对拍。

<a id="t14"></a>
## T14 对称约简与上游诊断

### 轨道代表如何选取

旧实现对至多 120 个置换逐一比较，超过后直接按首次出现顺序重命名。若状态是按节点索引的函数，先遍历哪个键由原名决定。例如八个键中只有一个值为真，按键顺序重命名可能保留八种表示。按本库的字典序，唯一的真值应落在最后一个键上。

[新实现](../symmetry.mbt)先用首次出现顺序构造可行代表，再按目标名从小到大分配原名。尚未分配的原名暂时共用本组最小的剩余目标，得到每个后续完整置换的下界。集合排序时保留重复项，函数按键、值依次排序，避免临时同名导致条目丢失。下界无法改进当前结果时停止该分支。两个候选原名只有在互换后整个状态保持相同时才共用一条分支。最终只采用完整双射的结果。

`Permutations(A) \cup Permutations(B)` 支持独立置换。相同集合去重，部分重叠会报配置错误。非平凡集合合计最多 16 个模型值，单个状态最多搜索 200,000 个节点。超限会显式报错，避免将未完成的搜索当作规范化结果。普通表达式直接求值 `Permutations(S)` 仍限五个元素。声明对称性时，模型和待查不变量应在重命名下保持语义。`PROPERTY` 或 `PROPERTIES` 会关闭折叠，保留公平性与回环检查所需的具体边。

[单测](../symmetry_wbtest.mbt)逐一核对 12、120、144、720 个置换下的嵌套集合、函数和元组。六至八客户端的完成标记模型分别从 64、128、256 个具体状态折叠到 7、8、9 个状态。加上活性性质后仍在具体图上检出无限停顿。全量对拍还断言折叠开关，覆盖已有的 6 组 MCFlashWithMutex、3 组 MCGermanCMPWithMutex 和 3 组本地对称模型。其中 FLASH 的单节点单数据值配置与 German 的单节点配置只有恒等置换，因而报告未启用折叠。

### 六客户端分配器

[SimpleAllocator 原文](../demo/specs/upstream/SimpleAllocator/SimpleAllocator.tla)中每个客户端可以请求、分批获得和归还资源。两端均检查 `TypeInvariant` 和 `ResourceMutex`，每对配置仅切换 `SYMMETRY Symmetry`。Java TLC v1.7.4 与 moon-tla 的判定均为 OK，两端的唯一态、生成态和深度逐项一致。[T16 五轮实测](#5-大状态空间检验)包含一资源的 720 个置换和两资源的 1,440 个置换。一资源的两组配置列入清单，两资源的六客户端测量独立于总数。

### 新增上游配置

[固定提交的 8 个新入口](../demo/specs/upstream/README.md#t14-additions)提供 32 组完整图，覆盖 Disruptor 单写和多写环形缓冲区、GermanData 精化及请求进展、German 和 FLASH 的 CMP 抽象、FLASH 具体协议、Lamport 互斥与电梯调度。另有 4 组 SimpleAllocator，包括双集合 5 × 2 和 4 × 3。Disruptor 需要判断 `UNION {[0..LastIndex -> Int \union {NULL}]}` 的成员关系。求值器按显式集合族逐项判断成员关系，无须枚举整数集。SPMC 的活性结论仅覆盖限制发布次数后的图。

### 上游拼写缺陷与诊断对照

在历史提交 `e248372` 上，[`python3 -u demo/verify_diagnostics.py`](../demo/verify_diagnostics.py) 对 630 组配置开关覆盖率回放，判定、搜索统计、图预览和反例均一致。582 组成功的上游检查（含现场翻译）中，只有 `cf1s_folklore.ThreeCorrect` 产生一条 `unassigned-prime` 警告。其余 581 组没有诊断，观察到的误报为 0。

[固定原文第 53–55 行](../demo/specs/upstream/cf1s_folklore/cf1s_folklore.tla#L53-L55)中，`Faulty(i)` 第 53 行已约束 `nSnt0F'`。第 54 行的 `IF pc[i] = "V1" THEN nSnt0F' = nSnt1F + 1` 把左值 `nSnt1F'` 误写成了 `nSnt0F'`。第 55 行的 `UNCHANGED` 也没有包含 `nSnt1F`，因此该分支漏赋 `nSnt1F'`。Linter 在动作入口 [`Next` 第 96 行](../demo/specs/upstream/cf1s_folklore/cf1s_folklore.tla#L96)报告这条警告。

[ThreeCorrect.cfg](../demo/specs/upstream/cf1s_folklore/ThreeCorrect.cfg) 设 `F = 0`，从初值 0 开始，`nFaulty < F` 不成立，所以动态检查通过。诊断脚本保留原件，只在临时副本中把第 54 行的左值改为 `nSnt1F'`。同一配置再次静态检查时警告消失，确认原警告命中了真实的上游拼写缺陷。

<a id="t15"></a>
## T15 互斥冲突与上游完整图

[带类型诊断](../diagnosis.mbt)在 `MutualExclusion` 失败时，检查同域的 `pc` 和布尔 `flag`。要求观察到进入者从 idle 到 checked，随后另一进程从 checked 到 cs 并持续持旗，最后进入者也从 checked 到 cs。根因指向第二次进入的目标状态。动作名和展示文本仅用于呈现。域变化、非布尔标志、同时进入或缺失检查证据时仅保留摘要和原轨迹。该模式描述可见状态上的冲突，无法推断不可见的读操作。

`check` 与 `simulate` 的 JSON 均返回 `diagnosis`，没有反例时为 `null`。`mutex_stale_check` 的 `mutex` 包含先进入者、后进入者和旧检查的状态编号。三进程 [Safe](../demo/specs/SharedGate.tla) 与 [Buggy](../demo/specs/SharedGateBuggy.tla) 共用配置，只改变 Acquire 进入时的复查。示例独立于上游清单。Studio 通过解析器定位主模块内动作声明，PlusCal 使用原算法标签位置。编辑后需重新运行才能跳转。[白盒](../t15_wbtest.mbt) · [黑盒](../t15_test.mbt) · [Node 交互回归](../demo/test_studio.cjs)

[新增 26 组](../demo/specs/upstream/README.md#t15-additions)全部比较状态赋值、初态与有向边。新增 22 组 TLA+ 包括 14 组凭证生命周期、签发、转移、兑付、注销，以及各 4 组 FIFO、顺序存储器。仅签发协议额外检查对生命周期的精化。另有 4 组双 RM 的 2PCwithBTM 现场翻译。禁止主 TM 故障时，备用 TM 持续等待 hidden，这两组只检查类型与一致性，关闭死锁检查。原三 RM 和新增四组均核对三个 Java 图与 MoonBit 图，加上 Chang–Roberts 共 6 组 PlusCal 完整图，独立于 273 组 TLA+ 完整图。

筛选时曾遇到的三项语言缺口（`LET CC == INSTANCE ...`、内置运算符作为高阶实参及带参数的模块实例）已在 [T18](#t18) 解决并纳入对拍。bcastByz 的证明含无界全称量化；MCReplicatedLog 的动作组合依赖新版 TLC，未引入替代关系；这两项仍未计入通过集。

<a id="t16"></a>
## T16 死锁守卫、对称约简与安全 BFS

### 第 5 类因果诊断

安全 BFS 或仿真在穷尽 `Next` 且没有生成任何候选时才会判定死锁。约束过滤掉全部候选不会触发死锁。对非空死锁轨迹，[诊断器](../deadlock.mbt)用变量声明顺序对应的末态 `TlaVal` 和原始求值环境，展开顶层析取、命名动作和有界存在量词。每个实例按合取顺序记录首个为假的当前态守卫。动态下标解析为实际键。展示别名和格式化文本不参与判定。

若遇到无法展开的分支、空域、守卫前的未解析后继约束、求值错误、超过 32 层展开或 4,096 个实例，整条诊断退回通用摘要。初态即死锁时没有入边。`root_step` 标识死锁末态，不推断此前某个加锁动作必然有错。`diagnosis.kind` 为 `deadlock_guard`，`diagnosis.deadlock.blocked_actions` 中的 `action`、`instance`、`guard_condition`、`observed` 同时用于 JSON、Markdown、SVG 和 Studio。

在 [LockOrder](../demo/specs/LockOrder.tla) 点 **Inject Bug**，进程从统一先拿锁 1 改成各自先拿同号锁。状态 3 中 `TakeSecond(1)` 要求 `owner[2] = 0`，实际为 2。`TakeSecond(2)` 的 `owner[1] = 0` 也为假，实际为 1。其余 4 个实例被程序位置阻塞。**Action Coverage** 可跳到定义，ITF 回放验证路径，故障版通过而安全版拒绝。该对照独立于上游计数。另见[正反例](../t16_test.mbt)和 [Studio 交互回归](../demo/test_studio.cjs)。

### 热路径与等价性

- 对称组预索引模型值槽位，子树仅在重命名时复制，按状态分量提前截断下界比较。组内只出现一个原子时可直接映射到最小名。若原子只作为固定遍历顺序中的完整函数域出现，首个函数的值决定行序，后续函数依次消除并列。第二个独立组有两个元素时枚举其两种置换，分别排好行再取较小者。嵌套无序集合、交叉引用等情况回到分支定界。原有穷举之外，[单测](../symmetry_wbtest.mbt)再对两类各 48 个重命名及稀疏域逐项比较。
- [动作编译](../search_action.mbt)支持动态集合中的单见证写入，每个元素分别执行后续赋值，保留次序和重复生成。动作蕴含式前件为真时，求解器继续展开后件的所有见证。Voting 两个接受者、两个轮次、三个值时，81 个状态有 126 条不同有向边，却生成 139 个状态（含初态）。
- [求值路径](../search_eval.mbt)预编译小区间量词、有限函数和记录类型谓词，复用静态键位置并逐次校验。集合交集判空、子集检查和单路径 EXCEPT 可以跳过中间集合或重复查键。无法编译时沿用通用求值。
- [35 组新增上游配置](../demo/specs/upstream/README.md#t16-additions)全部核对完整赋值、初态和边。[热点图专项](../demo/verify_hot_graphs.py)另核对 SimpleRegular P7 及五对开关配置，共 11 张图。关闭对称时直接比较具体赋值。开启时两端可能保留同一轨道的不同成员，专项脚本独立穷举每个完整置换群，再逐项比较商图。专项不增加清单计数，图导出不进入计时。

运行 `python3 -u demo/verify_hot_graphs.py` 可复核下表。边按起点和终点去重，故不同见证产生的重复后继只算一条边。每格依次为唯一态、初态、不同有向边。

| 负载 | 具体图 | 对称商图 |
| --- | ---: | ---: |
| SimpleRegular P7 | 57,964 / 1 / 265,756 | — |
| SimpleAllocator C6R1 | 256 / 1 / 1,056 | 13 / 1 / 23 |
| SimpleAllocator C6R2 | 65,536 / 1 / 434,688 | 275 / 1 / 1,167 |
| GermanControl N3 | 27,513 / 1 / 109,728 | 4,947 / 1 / 18,768 |
| FLASH N2D3 | 22,716 / 6 / 90,054 | 2,274 / 1 / 8,641 |
| ACP_SB P3 | 54,944 / 8 / 201,630 | 10,100 / 4 / 35,324 |

<a id="t17"></a>
## T17 活性、公平性与反例回环

40 组新配置复用固定修订的 8 个上游入口，均含时序性质，逐项对拍状态赋值、初态集合和有向边。另有 4 组 Chang–Roberts 现场翻译检查。独立性能基准不计入 630 组。

### 同机五轮对照

同一份配置分别运行 T16、T17 和 Java TLC，均为冷进程和 5 轮交错顺序。Java 使用单 worker、固定 JAR 和独立元数据目录。Windows 从各子进程读取 PeakWorkingSetSize。T17 的 Termination5 反例为 6 个见证状态并在第 6 个停顿。

| 负载 | 判定 | 唯一态 | 生成态 | 深度 | T16 ms / MiB | T17 ms / MiB | TLC 1.7.4 ms / MiB | T16 ÷ T17 | TLC ÷ T17 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| FLASH N2D3 | OK | 22,716 | 91,680 | 21 | 1,177.4 / 42.0 | 924.3 / 33.2 | 26,654.5 / 1,347.5 | 1.27× | 28.84× |
| FairComponents Terminates | OK | 24,000 | 32,000 | 2 | 66.9 / 19.6 | 49.0 / 14.6 | 1,364.3 / 269.6 | 1.36× | 27.82× |
| FairComponents Settles | OK | 24,000 | 32,000 | 2 | 163.0 / 43.9 | 86.8 / 20.2 | 2,062.5 / 220.0 | 1.88× | 23.76× |
| SimpleAllocator LiveC4R2 | OK | 2,304 | 11,457 | 7 | 96.2 / 10.8 | 99.2 / 9.9 | 8,510.0 / 1,311.8 | 0.97× | 85.82× |
| GermanData N2D3 | OK | 5,787 | 18,633 | 19 | 1,192.0 / 15.5 | 1,237.2 / 13.3 | 4,755.9 / 657.0 | 0.96× | 3.84× |
| TokenRing N5M5 | OK | 3,125 | 13,750 | 1 | 54.2 / 11.2 | 45.4 / 10.2 | 933.1 / 180.9 | 1.19× | 20.57× |
| EWD840 NoMessagesN4 | OK | 1,566 | 15,986 | 12 | 136.5 / 14.5 | 102.1 / 10.9 | 1,058.4 / 263.9 | 1.34× | 10.37× |
| MCChangRoberts Termination5 | Termination 6@6 | 5,455 | 15,113 | 21 | 142.3 / 14.2 | 127.1 / 11.7 | 1,267.0 / 278.2 | 1.12× | 9.97× |

本轮 T17 在 8 项上的耗时和峰值工作集都低于 TLC。与 T16 相比，8 项峰值均下降，6 项耗时缩短。SimpleAllocator 和 GermanData 的耗时分别增加约 3.1% 和 3.8%。

图存储使用按源点连续的偏移、目标和标签数组。公平性按每条具体边记录位图，动作启用仍保留独立求值。GBA 使用稠密索引缓存状态匹配，Tarjan 弹出分量后立即检查并复用缓冲。大乘积图仍受内存限制。SimpleAllocator 与 GermanData 的端到端耗时小幅回退，说明通用结构优化会受模型分支和系统调度影响。

<a id="t18"></a>
## T18 局部/带参模块实例、内嵌子模块与内置运算符实参

本阶段（纳入 `0.10.1` 发布）补齐了 T15 筛选时记录的三项通用 TLA+ 语言语义缺口，打通 `MCCheckpointCoordination`、`MCKVsnap` 与 `MC_HDiskSynod` 三组工业分布式协议原文，对拍矩阵从 630/630 扩展到 **650/650**（589 TLA+ + 61 PlusCal，含 **287** 组 TLA+ 完整状态图）：

- **局部模块实例 `LET Alias[(params)] == INSTANCE Mod [WITH ...]`**（[parser.mbt](../parser.mbt)、[instance.mbt](../instance.mbt)、[eval.mbt](../eval.mbt)）：在 `LET` 作用域内展开局部命名/匿名/带参数模块实例，保留外层 `LET` 绑定与算子形参捕获，按调用点做可达性裁剪并降级为词法 `LetIn`。支持局部别名遮蔽顶层同名实例、`.cfg` 覆盖委托原模块算子且不产生递归；拒绝循环引用、缺失模块与同块重复别名。内层同名实例和量词变量不会重绑定外层引用。`WITH` 的左侧必须为目标模块声明的常量或变量，且不得重复。展开时校验算子常量的显式替换元数，支持以 `LAMBDA` 替换。同时修复了 `local_ops` 遮蔽顶层 `consts` 缓存时的词法优先级，并扩展 `TlaModule::referenced_modules()` 使 CLI 自动发现 `LET ... == INSTANCE` 依赖模块。
- **内置二元/一元运算符作为高阶算子实参**（[parser.mbt](../parser.mbt)、[eval.mbt](../eval.mbt)）：在实参位置与 `INSTANCE ... WITH` 替换右侧，将 `\intersect`/`\cap`、`\union`/`\cup`、`\`、`+`、`-`、`*`、`\div`、`%`、`^`、`..`、`\subseteq`、`\subset`、`\in`、`\notin`、`\o`、`\X`、`=`、`#`/`/=`、`<`、`<=`、`>`、`>=`、`/\`、`\/`、`=>`、`<=>`、`:>`、`@@`、`(+)`/`\oplus`、`(-)`/`\ominus`、`\sqsubseteq` 及一元 `~`、`-.`、`UNION`、`SUBSET`、`DOMAIN` 解析为对应高阶算子符号，在 `operator_arg` 与 `eval_builtin_call` 中按真实元数绑定与求值，拒绝错误元数和非法中缀序列。高阶动作转发普通状态实参时，保留后继态求值所需的表达式。
- **带参数嵌套模块实例链、内嵌子模块与符号化 `\subseteq`**（[parser.mbt](../parser.mbt)、[instance.mbt](../instance.mbt)、[eval.mbt](../eval.mbt)）：保留 `QualifiedCall` 分段结构并在展开阶段逐段校验每一级实例形参个数（支持 `A(x)!B(y)!Op(z)` 及捕获避免）；支持模块内嵌套 `---- MODULE Inner ---- ... ====` 子模块（同一父模块内的 `INSTANCE` 和 `EXTENDS` 优先解析先声明的兄弟子模块，跨父模块按前缀隔离）；按 `.cfg` 覆盖后的定义选择 `SPECIFICATION` 入口。选中的规约或 `PROPERTY` 引用 `\AA`/`\EE` 时明确拒绝，即使仅在规约合取项中使用且未配置性质也会报错。未引用的精化定义和定理仍可随 `Synod.tla` 等依赖加载；为 `\subseteq` 补充符号化成员归约（覆盖 `SetFilter`、`FuncSet`、`RecordSet`、`Seq(S)` 等），避免 `DiskSynod.tla` 的 `ASSUME Ballot(p) \subseteq {n \in Nat : n > 0}` 触发无限集枚举错误。
- **独立回归与上游对拍**：[t18_regression_test.mbt](../t18_regression_test.mbt)、[t18_wbtest.mbt](../t18_wbtest.mbt) 与 [t18_test.mbt](../t18_test.mbt) 覆盖上述边界与错误路径；[20 组 T18 上游配置](../demo/specs/upstream/README.md#t18-additions)（含 14 组完整图、5 组对称约简、1 组 `SafetyInvariant` 反例）全部与官方 Java TLC v1.7.4 逐项一致。原上游超预算 `.cfg` 已按规范保留于各目录 `original/` 下。

### CI 分片

省略 `--shard` 时，`python demo/verify_tlc.py` 单次运行全部 650 组并保留原输出路径。CI 的 `tlc-oracle-1` 和 `tlc-oracle-2` 分别使用 `--shard 1/2`、`--shard 2/2`。先核对完整清单。TLA+ 先排完整图组，再排其余组，各组内忽略 `upstream/` 前缀按名称排序，同名按完整 ID 排序，连续轮询分配。PlusCal 按 ID 排序轮询，两个套件数量均为奇数时，将最后一组 PlusCal 分给 TLA+ 较少的一片。第一片 295 组 TLA+（144 组完整图，含 T18 10 组 / 7 图）与 30 组 PlusCal，第二片 294 组 TLA+（143 组完整图，含 T18 10 组 / 7 图）与 31 组 PlusCal，每片合计 325 组。运行结束后按分片清单核对结果，漏项、额外项和重复项都会失败。两路报告分别写入 `demo/out/shard-1-of-2/` 和 `demo/out/shard-2-of-2/`。`verify` 仍要求整个矩阵成功。
