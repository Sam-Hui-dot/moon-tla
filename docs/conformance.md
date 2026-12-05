# `moon-tla` 与官方 Java TLC `v1.7.4` 语义对齐矩阵

本文记录 `moon-tla` 对 TLA+ 语言子集、TLC `.cfg` 配置、对称性约简与时序活性检测的覆盖范围。当前对拍结果见 [README](../README.md)。

## 1. 已对齐并通过 Java TLC `v1.7.4` 对拍的能力

| 类别 | 支持特性 | 说明与验证依据 |
| --- | --- | --- |
| **模块与声明** | `MODULE`, `EXTENDS` (`Integers`, `Naturals`, `Sequences`, `FiniteSets`, `TLC`), `CONSTANTS`, `VARIABLES`, `ASSUME`, `LOCAL`, `RECURSIVE Op(_, _)` | 支持缩进敏感 `/\` 与 `\/` 列表、多行注释 `(* ... *)` 与单行注释 `\*` |
| **数据与运算符** | 布尔、64 位整数（含 TLA+ 向下取整 `\div` 与正余数 `%`）、字符串、模型值、集合（`UNION`, `SUBSET`, `\cup`, `\cap`, `\`, `\subseteq`, `..`, 集合过滤与映射）、元组/序列（`Len`, `Head`, `Tail`, `Append`, `\o`, `SubSeq`, `SelectSeq`）、函数/记录（`DOMAIN`, `[x \in S |-> e]`, `[S -> T]`, `EXCEPT` 多层路径与 `@`）、`CHOOSE`、`LET ... IN`、`CASE ... OTHER` | 全部值在内部规范化排序后计算 128 位指纹 |
| **动作语义与配置** | `Init`, `Next`, `SPECIFICATION`, `INVARIANT`, `PROPERTY`, `CONSTANT`, `SYMMETRY`, `CHECK_DEADLOCK`, `UNCHANGED`, `ENABLED`, `[Next]_vars` | 单线程确定性 BFS 与官方 TLC 最短反例长度一致 |
| **对称性约简（`0.2.0`）** | `SYMMETRY SymName` + `Permutations(S)`（含多对称集并集） | 对 $|G| \le 120$（如 3–5 个对称节点）计算精确字典序最小轨道规范代表，`TwoPhaseSym` 实测 `288 -> 80` 与 Java TLC `v1.7.4` 逐态一致 |
| **按动作公平性与活性（`0.2.0`）** | 顶层与量化 `WF_v(A)` / `SF_v(A)`（含 `\A p \in S : WF_v(Act(p))`）、`[]P`, `<>P`, `[]<>P`, `P ~> Q`, `[](P => <>Q)`, `\A x \in S : ...` | 采用 Emerson-Lei 迭代 SCC 公平性剪枝算法，与 Java TLC 在 `PetersonLiveness`、`StarvationBuggy`、`TokenRingLiveness` 及 `WF` vs `SF` 单测上 100% 一致 |

## 2. 当前边界

1. **时序公式**。支持命题 LTL 的嵌套时序操作、时序 `IF`、顶层有界全称量化和 `[][Action]_vars`。时序量化符 `\AA`、`\EE` 和混入命题 LTL 内部的动作公式仍有限制。
2. **模块与配置**。CLI 支持同目录的 `INSTANCE M WITH ...`。自定义 `EXTENDS`、高阶算子参数、证明脚本、TLC 状态与动作约束、`VIEW` 和 `ALIAS` 会报错。解析器可读取纯公式的 `THEOREM` 声明。
3. **对称性和资源预算**。有性质检查时使用具体状态图。Init 对去重前的完整候选计数，BFS 对去重后的状态计数。范围、二元笛卡尔积及函数和记录的直接赋值域可流式枚举。表达式内部仍可能物化有限集合。状态图保存在内存中，由单线程遍历。
4. **跨实现对拍**。含多解 `CHOOSE` 的模型可选到不同的合法值。`SingleLaneBridge` 探索样本中，两边选出的初始等待队列顺序不同，报告的搜索深度为 15 和 16，该样本未纳入对拍。安全反例提前结束的模型只记录实际探索前缀。活性见证可以有不同长度。
