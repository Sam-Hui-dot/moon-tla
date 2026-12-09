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

## 2. 当前边界

1. **模块与证明**。支持普通公式的 `THEOREM`。证明脚本、`ASSUME/PROVE`、内嵌模块及部分具有专用语法或 Java 覆盖的社区模块仍未覆盖。缺失的自定义模块需要提供源码。
2. **算子与值**。仅支持有限可枚举的状态。实际求值时遇到未覆盖的无界 `CHOOSE` 会报错，需要在 `.cfg` 赋模型值。通用递归函数值、对任意高阶算子继续传递高阶参数、模块限定 `.cfg` 覆盖和无限集运算仍有限制。数值采用 64 位整数。
3. **时序与配置**。`ALIAS`、`POSTCONDITION`、时序量化 `\AA` 和 `\EE`、部分嵌入复杂 LTL 的动作公式仍未覆盖。`VIEW` 需要保留被检查性质关心的状态和可达行为。丢失这些信息的投影不能用于推断原状态空间中的性质。
4. **搜索资源**。引擎采用单线程、内存状态图。在 Init 枚举原始候选和 BFS 存入新状态时实行资源上限。表达式中仍可能物化有限集合，并受到相关枚举上限约束。
5. **跨实现检查**。安全违例的计数描述发现第一个反例前的探索前缀。多解 `CHOOSE` 或多条等长反例可能因枚举顺序而产生不同的有效结果。上游套件逐项对拍 verdict、distinct states、generated states、search depth、最短安全反例长度和活性见证形状。全套均匹配状态计数与搜索深度。既有的 `StabilityBuggy` 和 `ComplexLtlBuggy` 输出长度不同的有效 lasso。
