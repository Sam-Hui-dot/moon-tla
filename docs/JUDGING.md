# moon-tla · 12 月验收评审导览

**551/551 = 494 TLA+ + 57 PlusCal**，其中 198 组 TLA+ 完整状态图匹配。此处统计包含 [T15 源码更新](conformance.md#t15)。0.7.0 已在 Mooncakes 正式发布，包含 [T12 高阶折叠与轨迹仿真](conformance.md#t12) 和 [T13 浏览器确定性仿真与社区库扩展](conformance.md#t13)。[GitHub Actions CI](https://github.com/Sam-Hui-dot/moon-tla/actions/workflows/ci.yml) · [GitHub Pages Studio](https://sam-hui-dot.github.io/moon-tla/)

## 30 秒本地验收

在仓库根目录执行 [`python3 demo/quickstart_verify.py`](../demo/quickstart_verify.py)。需 MoonBit、native 编译工具链和 Python 3.10+。脚本用 native 调试版缩短编译时间，本机已备 CLI 依赖，在无 `_build` 的临时副本中实测 5.29 秒，复用构建时 0.56 秒。首次拉取依赖及编译时间因环境而异。无需 Java、Node 或浏览器。

看到 **PASS all local checks** 即完成。Raft BFS 的双投在 3 → 4，固定种子 42 仿真在 9 → 10。24-RM 2PC 在 16 → 17 提前提交。脚本保留类型不变量检查每条 ITF 的完整路径，再恢复原不变量复现末态冲突。最后核对六客户端唯一态从 256 降至 13，深度仍为 8。

## 第 1 分钟 · 看一次双重投票

在 [Web Studio](https://sam-hui-dot.github.io/moon-tla/) 选择 **Raft Leader Election (Safe)**，确认 **PASS**，点击 **Inject Bug**。在 SVG 上定位 **3 → 4** 的 `GrantVote(n1, n2)`。第 1 任期内，n1 已投给自己，又改投 n2，最终两人都获得多数票，违反 `ElectionSafety`。点 **Switch to Safe** 再看判定。

[T10 动态类型因果反例诊断](conformance.md#t10-反例因果诊断) 从轨迹中的带类型值提取证据，还能定位两阶段提交过早、进程饥饿和互斥冲突。未识别的模式仅展示摘要和原轨迹。[四类对照与修复条件](../README.md#diagnose-four-protocol-failures)

[纯 MoonBit 根库](../moon.pkg) 只导入标准库，第三方依赖为零。[CLI](../cmd/main/moon.pkg) 另用 `moonbitlang/async`。PlusCal 经翻译进入同一条 TLA+ 解析、配置、求值和检验管线。安全检查以 128 位指纹去重，BFS 恢复最短反例。LTL 活性检查用广义 Büchi 自动机和公平性分析找回环。浏览器本地运行，支持 Action Coverage 源码定位、Linter、单步调试、ITF 导出与 [Trace Replay](conformance.md#8-itf-json-与轨迹验真)。

## 第 2 分钟 · 对照结果与计量口径

| 核验项 | 可复核结果 |
| --- | --- |
| [Java TLC v1.7.4](../demo/verify_tlc.py) 单 worker | 494/494 组判定、唯一态、生成态和深度一致。含 105 个上游入口的 463 组配置，MCCRDT 有 1 组使用有限等价 Java 参考关系。 |
| [官方 `pcal.trans` 现场翻译](conformance.md#3-pluscal-端到端对拍) | 11 个算法，57/57 组四路判定一致。上游预译、官方新译、MoonBit 新译均交给 TLC，MoonBit 新译也交给本机引擎。 |
| [完整图清单](../demo/oracle_cases.json) | 198/198 组 TLA+ 和另 6 组 PlusCal 逐项比较状态赋值、初态和有向边。含 [T11 的 10 组精化检查](conformance.md#t11-refinement)，其中 EWD840 的 N=4 有 1,566 个状态、1,024 个初态和 9,928 条边。 |
| [CI 双分片](conformance.md#ci-分片) | 两片各跑 247 组 TLA+，另跑 29 和 28 组 PlusCal，合计 276 + 275。每片含 99 组 TLA+ 完整图，不另计入总数。 |
| [Studio 烟测](../demo/build_web.py) | CI 独立构建 JS，在 Node.js 中逐项检查 25 个预设（24 个模型检验、1 个仿真），覆盖 SVG、四类因果诊断、Action Coverage 与 ITF 回放。 |

545 组（490 组 TLA+、55 组 PlusCal）的搜索计数和见证指标完全一致。[其余 6 组](../demo/verify_tlc.py) 判定一致，其中 5 组允许不同的有效回环，N-Queens 的 `NoSolutions` 搜索前缀不同，四路均找到 5 状态最短反例。

### T15 · 两个进程同时进入临界区

在 Studio 选择 **Three-Process Gate (Safe)**，点 **Inject Bug**，再点 **Root**。alpha 在状态 3 看到所有标志为空，beta 在状态 4 进入，alpha 在 4 → 5 仍凭旧结果进入。打开 **Action Coverage**，点 **Acquire** 选中源码定义行。点 **Replay trace** 应在索引 4 复现 `MutualExclusion` 违例。切回安全版可看到进入时的原子复查。

[新增 26 组上游对拍](../demo/specs/upstream/README.md#t15-additions) 覆盖凭证事务、有限 FIFO、顺序存储器和备用事务管理器的四种故障策略。每组都核对完整图。两个禁止主事务管理器故障的用例关闭了死锁检查，备用管理器在这些配置中不会接管。

### T14 · 六客户端对称约简与一处上游拼写错误

[新增的 36 组](../demo/specs/upstream/README.md#t14-additions)全部严格匹配。8 个新入口贡献 32 组完整图，覆盖 Disruptor、German、FLASH、Lamport 互斥和多电梯调度。其余 4 组使用原版 SimpleAllocator，核对六客户端和多集合置换。每片各新增 18 组，其中 16 组比较完整图。

两资源的 SimpleAllocator 置换 6 个客户端和 2 个资源。唯一态由 65,536 降到 275，搜索深度仍为 9。[对称约简的安全边界](conformance.md#t14)

诊断回放中，507 组上游成功检查只有一条 `unassigned-prime`，其余 506 组无诊断。[cf1s_folklore.tla 第 54–55 行](../demo/specs/upstream/cf1s_folklore/cf1s_folklore.tla#L53-L55)有真实拼写缺陷。第 54 行 `IF pc[i] = "V1" THEN nSnt0F' = nSnt1F + 1` 应写入 `nSnt1F'`，第 55 行 `UNCHANGED` 也未覆盖它。Linter 在第 96 行 `Next` 报告漏赋。`ThreeCorrect` 的 `F = 0` 使该动作不可达。[验证脚本](../demo/verify_diagnostics.py)只在临时副本改正左值，警告随之消失。原件保持不变，本轮观察到 0 条误报。

### T13 · 在 Studio 复现 24 个资源管理器的违例

选择 **[Simulate] Two-Phase Commit (24 RMs, Early Commit)**，预设会自动用 50 条轨迹、深度 64、seed 42 运行。点击 **Root** 跳到高亮的 `TMCommit`，展开查看变量变化。**Action Coverage** 展示采到的动作，**Replay trace** 直接用当前规约验真，**Download ITF** 可保存这条反例。回放在索引 17 报告 `TCConsistent` 失败。修改参数后按 **Ctrl+Enter** 重跑，`SAMPLED` 只表示采样内未见违例。

[T13 新增 48 组上游对拍](../demo/specs/upstream/README.md#t13-additions) 覆盖分配器精化、并发屏障、FLASH 活性、投票共识、Multi-Paxos 等。20 组核对了完整图。另有 [18 个社区算子的等价与边界测试](../t13_extensions_test.mbt)，独立于对拍总数。

在源码根目录运行以下命令。24 个资源管理器中，只有两个确认准备就绪，事务管理器就发出了提交消息。第 1 条轨迹在第 17 次转移出现提交与中止并存。JSON 的 `diagnosis.root_step` 指向第 17 个状态的提前提交，违例出现在第 18 个状态。

```bash
moon run --target native cmd/main -- simulate demo/specs/TwoPhaseBuggy.tla \
  --cfg demo/specs/TwoPhaseBuggyLarge.cfg --traces 50 --depth 64 --seed 42 \
  --coverage --format json --itf-out bug.itf.json --exit-zero
```

[专项回归](../demo/test_t12.py) 用原配置复现末态违例，再保留类型不变量复验整条路径。它还将高阶折叠与固定的 CommunityModules 原文交给 Java TLC 对照。专项测试独立于 551 组对拍。仿真通过只能说明采样范围内未发现错误。

### T15 · 同机基准

[运行方法与模型边界](conformance.md#5-大状态空间检验) · [基准脚本](../demo/benchmark_matrix.py)。Windows 11、Core Ultra 9 275HX。native release 关闭图预览，Java TLC v1.7.4 用单 worker。每格为五轮独立进程的中位数，含启动的墙钟毫秒 / 峰值工作集 MiB。两端均为 OK。压缩比按唯一态计算。

| 负载 | 对称约简 | 唯一态 | 生成态 | 深度 | 压缩比 | native ms / MiB | TLC ms / MiB |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Grid 1000×1000 | - | 1,000,000 | 2,000,001 | 1999 | - | 1,149.7 / 86.0 | 1,828.2 / 494.0 |
| RaftLogScale | - | 29,923 | 143,953 | 22 | - | 176.3 / 13.5 | 1,457.2 / 345.6 |
| RaftLogScale（4 任期、5 条目） | - | 337,069 | 1,950,310 | 32 | - | 2,060.7 / 45.8 | 4,678.5 / 1,302.7 |
| SimpleRegular P7 | - | 57,964 | 265,757 | 22 | - | 3,015.0 / 20.5 | 1,646.9 / 402.7 |
| TwoPhase RM6 | - | 50,816 | 402,306 | 20 | - | 1,630.4 / 18.7 | 1,941.6 / 371.2 |
| SimpleAllocator C6R1 | 关 | 256 | 1,057 | 8 | - | 35.1 / 9.7 | 832.7 / 124.4 |
| SimpleAllocator C6R1 | 开 | 13 | 64 | 8 | 19.69× | 24.7 / 9.6 | 874.7 / 145.9 |
| SimpleAllocator C6R2 | 关 | 65,536 | 434,689 | 9 | - | 8,695.9 / 24.7 | 2,342.7 / 793.5 |
| SimpleAllocator C6R2 | 开 | 275 | 2,136 | 9 | 238.31× | 1,177.8 / 9.7 | 1,478.7 / 363.0 |
| GermanControl N3 | 关 | 27,513 | 109,729 | 27 | - | 846.1 / 12.9 | 1,425.2 / 339.6 |
| GermanControl N3 | 开 | 4,947 | 19,748 | 27 | 5.56× | 772.8 / 9.7 | 984.7 / 237.6 |
| FLASH N2D3 | 关 | 22,716 | 91,680 | 21 | - | 1,348.3 / 15.6 | 1,781.3 / 449.4 |
| FLASH N2D3 | 开 | 2,274 | 9,101 | 21 | 9.99× | 631.1 / 9.9 | 1,044.6 / 254.8 |
| ACP_SB P3 | 关 | 54,944 | 218,352 | 21 | - | 1,607.9 / 18.6 | 1,549.3 / 342.2 |
| ACP_SB P3 | 开 | 10,100 | 40,208 | 21 | 5.44× | 1,798.3 / 10.2 | 1,199.9 / 249.1 |

五对配置深度都不变。SimpleAllocator C6R2 下降最明显，native 耗时从 8,695.9 ms 降至 1,177.8 ms。ACP_SB 的状态数减少，native 耗时反而上升约 12%。

## 第 3 分钟 · 本地复现

在仓库根目录用 Bash 启动。需 MoonBit 工具链。外部对拍另需 Python 3.12 和 JDK 17，首次运行会下载并校验官方 JAR。1 分钟用于启动检查，全套对拍需更长时间。

```bash
set -e
moon fmt --check
for t in wasm wasm-gc js native; do
  moon check --target "$t" --deny-warn
  moon test --target "$t" --deny-warn
done
```

```bash
python3 demo/test_oracle.py
python3 demo/test_t12.py
python3 -u demo/verify_tlc.py
python3 -u demo/verify_fuzz_tlc.py
python3 -u demo/verify_diagnostics.py
python3 demo/build_web.py  # 另需 Node.js
python3 demo/benchmark_matrix.py  # 待其余验证结束后运行
```

在 `demo/out/` 查看 `tlc-oracle-summary.md` 和 `pcal-oracle-summary.md`。单跑现场翻译可加 `--pluscal-only`。[确定性差分](conformance.md#6-确定性差分-harness) 默认检查 324 个表达式和 144 个状态机。

**边界**　单线程内存搜索面向有限可枚举模型，采用 64 位整数并假定状态指纹无碰撞。未覆盖时序量化 `\AA`、`\EE`、一般证明检查和官方翻译器全部选项。ITF 回放只验证给定执行的安全语义。详见[支持范围与非目标](conformance.md#2-当前边界)和 [ENABLED 无法判定的情形](conformance.md#enabled-的边界)。

**包与合规**　[Mooncakes 已发布版本](https://mooncakes.io/docs/Sam-Hui-dot/moon-tla) · [0.7.0 发版回执](release-verification.json) · [0.7.0 模块清单](../moon.mod) · [LICENSE](../LICENSE) · [NOTICE](../NOTICE) · [Studio LICENSE](LICENSE) · [Studio NOTICE](NOTICE) · [第三方声明](../THIRD_PARTY_NOTICES.md) · [示例许可](../demo/specs/LICENSE)
