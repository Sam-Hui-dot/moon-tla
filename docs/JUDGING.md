# moon-tla · T22 评审导览

**T22 676/676 = 615 TLA+ + 61 PlusCal**，其中 310 组 TLA+ 完整状态图匹配。当前已发布版本为 0.11.0（涵盖 T19–T20、[T18 局部/带参模块实例与内置运算符实参](conformance.md#t18) 及 [T16 精确对称约简、安全性 BFS 加速与死锁守卫诊断](conformance.md#t16)）。[GitHub Actions CI](https://github.com/Sam-Hui-dot/moon-tla/actions/workflows/ci.yml) · [GitHub Pages Studio](https://sam-hui-dot.github.io/moon-tla/)

## T22 · 从心跳响应追到活性回环

对照 [KafkaStale 和 KafkaStaleLive](../demo/specs/industrial/README.md#kafka-issue-2-and-the-fairness-witness)。当 `UnknownMemberId` 回应仍在途中，轮询超时使客户端先进入 Stale。第 7 态接收响应后进入 IllegalState。保留公平性并单查收敛，回调在第 8 态结束，此后没有显式后继。查看 `demo/out/industrial-KafkaStaleLive.itf.json`，其中 `loop=7` 从零计数，指向第 8 态。两次完整图各有 355 个状态、749 条边。

[性能与消融](conformance.md#t22)列出两项大负载的栈采样、逐项改动和同机冷进程结果。相对 T21，KafkaOffload 和 LedgerChaining 的墙钟中位数分别下降 18.8% 和 9.6%，均仍慢于单 worker TLC。FLASH N2D3 的中位数增加 0.7%。回执中 `ablation` 是历史实验摘要，`industrial.samples` 和 `liveness_samples` 是最终矩阵的原始样本。

## T21 · 检查一条真实历史反例

在[工业配置表](../demo/specs/industrial/README.md)对照 MergeLegacy 与 MergeHistory。旧行为处理完跳过的删除记录后，`tempPresent` 仍为 TRUE，触发 `SkippedHistoryRetired`。当前行为清理了记录，随后到达没有后继的终止态。两组都保留上游 CFG 的死锁检查。完整图比较另跑一次，避免把提前停止时的 10 个状态当成全部 18 个。

[回执](verification-receipt.json)的 `oracle.industrial` 列出 16 组的计数和图，`industrial.itf_sha256` 对应 7 个导出文件，`industrial.samples` 保留 120 次工业冷进程原始测量。运行对拍后可在 `demo/out/industrial-MergeLegacy.itf.json` 查看原始赋值。[原文来源与边界](conformance.md#t21) · [性能及内存](conformance.md#t22)

## 验证闭环实录：Oracle / 回归实际拦截的代表性缺陷

- **T14（`525f7e2`）上游规约拼写错误。** 该提交的对拍矩阵为 525 组，当前矩阵为 676 组。诊断脚本 `demo/verify_diagnostics.py` 在 `cf1s_folklore.ThreeCorrect` 复现上游 `cf1s_folklore` 规约中的 `nSnt1F'` 左值拼写错误和漏写 `UNCHANGED`。脚本只在临时副本改正左值，警告随之消失，仓库原文保持不变。
- **T15–T18 官方 TLC 严格对拍与回归。** 650/650 组使用官方 Java TLC v1.7.4 对拍，其中 287 组完整状态图逐边比对。T18 打通了 `LET Alias == INSTANCE ...`、内置运算符作为高阶实参、嵌套带参数模块实例与内嵌子模块，接入 `MCCheckpointCoordination`、`MCKVsnap` 与 `MC_HDiskSynod` 共 20 组（含 14 组完整状态图与 1 组 13 状态 `SafetyInvariant` 反例），同时在 `t18_test.mbt` / `t18_wbtest.mbt` 固化了词法遮蔽、分段元数校验和循环实例拒绝回归。`liveness_wbtest.mbt` 与 `demo/verify_tlc.py` 的回归覆盖 `VIEW` 下并行边的序数与公平性、约束剔除边后 `ENABLED` 的存在性语义、对称轨道规范化，以及 PlusCal 原文现场翻译的一致性。
- **T16/T17 缺陷守卫。** `t16_test.mbt`、`deadlock.mbt`、`liveness_wbtest.mbt` 和 `demo/verify_tlc.py` 对死锁守卫、互斥竞态反例、活性回环和逐边对拍进行逐态确认。

## 30 秒本地验收

在仓库根目录执行 [`python3 demo/quickstart_verify.py`](../demo/quickstart_verify.py)。需 MoonBit、native 编译工具链和 Python 3.10+。脚本用 native 调试版缩短编译时间，本机已备 CLI 依赖，在无 `_build` 的临时副本中实测 5.29 秒，复用构建时 0.56 秒。首次拉取依赖及编译时间因环境而异。无需 Java、Node 或浏览器。

看到 **PASS all local checks** 即完成。Raft BFS 的双投在 3 → 4，固定种子 42 仿真在 9 → 10。24-RM 2PC 在 16 → 17 提前提交。脚本保留类型不变量检查每条 ITF 的完整路径，再恢复原不变量复现末态冲突。最后核对六客户端唯一态从 256 降至 13，深度仍为 8。

## 第 1 分钟 · 看一次双重投票

在 [Web Studio](https://sam-hui-dot.github.io/moon-tla/) 选择 **Raft Leader Election (Safe)**，确认 **PASS**，点击 **Inject Bug**。在 SVG 上定位 **3 → 4** 的 `GrantVote(n1, n2)`。第 1 任期内，n1 已投给自己，又改投 n2，最终两人都获得多数票，违反 `ElectionSafety`。点 **Switch to Safe** 再看判定。

[T10 动态类型因果反例诊断](conformance.md#t10-反例因果诊断) 从轨迹中的带类型值提取证据，还能定位两阶段提交过早、进程饥饿、互斥冲突和死锁守卫失效。未识别的模式仅展示摘要和原轨迹。[五类对照与修复条件](../README.md#diagnose-five-protocol-failures)

[纯 MoonBit 根库](../moon.pkg) 只导入标准库，第三方依赖为零。[CLI](../cmd/main/moon.pkg) 另用 `moonbitlang/async`。PlusCal 经翻译进入同一条 TLA+ 解析、配置、求值和检验管线。安全检查以 128 位指纹去重，BFS 恢复最短反例。LTL 活性检查用广义 Büchi 自动机和公平性分析找回环。浏览器本地运行，支持 Action Coverage 源码定位、Linter、单步调试、ITF 导出与 [Trace Replay](conformance.md#8-itf-json-与轨迹验真)。

## 第 2 分钟 · 对照结果与计量口径

| 核验项 | 可复核结果 |
| --- | --- |
| [Java TLC v1.7.4](../demo/verify_tlc.py) 单 worker | 615/615 组判定、唯一态、生成态和深度一致。含 113 个上游入口的 568 组配置，MCCRDT 有 1 组使用有限等价 Java 参考关系。 |
| [官方 `pcal.trans` 现场翻译](conformance.md#3-pluscal-端到端对拍) | 11 个算法，61/61 组四路判定一致。上游预译、官方新译、MoonBit 新译均交给 TLC，MoonBit 新译也交给本机引擎。 |
| [完整图清单](../demo/oracle_cases.json) | 310/310 组 TLA+ 和另 6 组 PlusCal 逐项比较状态赋值、初态和有向边。含 [T11 的 10 组精化检查](conformance.md#t11-refinement) 与 [T18 的 14 组工业协议完整图](conformance.md#t18)，其中 EWD840 的 N=4 有 1,566 个状态、1,024 个初态和 9,928 条边。 |
| [CI 双分片](conformance.md#ci-分片) | 两片各 338 组。第一片 308 组 TLA+、30 组 PlusCal，第二片 307 组 TLA+、31 组 PlusCal。各含 155 组 TLA+ 完整图。 |
| [Studio 烟测](../demo/build_web.py) | CI 独立构建 JS，在 Node.js 中逐项检查 27 个预设（26 个模型检验、1 个仿真），覆盖 SVG、五类因果诊断、Action Coverage 与 ITF 回放。 |

670 组（611 组 TLA+、59 组 PlusCal）的搜索计数和见证指标完全一致。[其余 6 组](../demo/verify_tlc.py) 判定一致，其中 5 组允许不同的有效回环，N-Queens 的 `NoSolutions` 搜索前缀不同，四路均找到 5 状态最短反例。

### 历史记录 · 本机无头 Playwright 验证

在 `127.0.0.1` 上用 Microsoft Edge 无头模式验证本地 T16 构建产物。实测 `console_errors = 0`、`page_errors = 0`、`request_failed = 0`、`non_200 = 0`。覆盖 Model Checker、Simulate、Interactive Debugger，以及 Raft、24-RM 2PC、T15 互斥冲突、T16 死锁守卫、PlusCal 翻译、Action Coverage 源码跳转、ITF 下载和回放。这组数据来自本地验收，线上 GitHub Pages 是单独的入口。[回归脚本](../demo/studio_browser.js) · [自动生成的演示动图](demo.gif)

### T16 · 两把锁为何都拿不到

选择 **Two Locks (Global Order)**，点 **Inject Bug**。状态 3 的表格列出了 6 个动作实例各自第一条为假的守卫。进程 1 等待锁 2，实际 `owner[2] = 2`。进程 2 等待锁 1，实际 `owner[1] = 1`。打开 **Action Coverage** 点 **TakeSecond** 跳到定义。**Replay trace** 验证故障版这条三状态路径合法。切回安全版，两个进程统一先取锁 1，消除循环等待。

[第 5 类诊断](conformance.md#t16) 只在全部分支都有证据时标出死锁末态。CLI JSON 的 `diagnosis.deadlock.blocked_actions`、Markdown 和 SVG 给出相同的守卫与观测值。[新增 35 组配置](../demo/specs/upstream/README.md#t16-additions)均逐项核对完整状态图。另有 11 组热点图专项核验，独立于总数。

### T15 · 两个进程同时进入临界区

在 Studio 选择 **Three-Process Gate (Safe)**，点 **Inject Bug**，再点 **Root**。alpha 在状态 3 看到所有标志为空，beta 在状态 4 进入，alpha 在 4 → 5 仍凭旧结果进入。打开 **Action Coverage**，点 **Acquire** 选中源码定义行。点 **Replay trace** 应在索引 4 复现 `MutualExclusion` 违例。切回安全版可看到进入时的原子复查。

[新增 26 组上游对拍](../demo/specs/upstream/README.md#t15-additions) 覆盖凭证事务、有限 FIFO、顺序存储器和备用事务管理器的四种故障策略。每组都核对完整图。两个禁止主事务管理器故障的用例关闭了死锁检查，备用管理器在这些配置中不会接管。

### T14 · 六客户端对称约简与一处上游拼写错误

[新增的 36 组](../demo/specs/upstream/README.md#t14-additions)全部严格匹配。8 个新入口贡献 32 组完整图，覆盖 Disruptor、German、FLASH、Lamport 互斥和多电梯调度。其余 4 组使用原版 SimpleAllocator，核对六客户端和多集合置换。每片各新增 18 组，其中 16 组比较完整图。

两资源的 SimpleAllocator 置换 6 个客户端和 2 个资源。唯一态由 65,536 降到 275，搜索深度仍为 9。[对称约简的安全边界](conformance.md#t14)

诊断回放中，582 组上游成功检查只有一条 `unassigned-prime`，其余 581 组无诊断。[cf1s_folklore.tla 第 54–55 行](../demo/specs/upstream/cf1s_folklore/cf1s_folklore.tla#L53-L55)有真实拼写缺陷。第 54 行 `IF pc[i] = "V1" THEN nSnt0F' = nSnt1F + 1` 应写入 `nSnt1F'`，第 55 行 `UNCHANGED` 也未覆盖它。Linter 在第 96 行 `Next` 报告漏赋。`ThreeCorrect` 的 `F = 0` 使该动作不可达。[验证脚本](../demo/verify_diagnostics.py)只在临时副本改正左值，警告随之消失。原件保持不变，本轮观察到 0 条误报。

`moon-tla lint` 的 `unassigned-prime` 诊断定位到 `tlaplus/Examples` 中 `Faulty(i)` 第 54 行的赋值错误，默认 `F = 1` 时 Java TLC 少探索了 563,612 个状态且未报错，`F = 2` 时以退出码 75 终止。维护者和原作者在 [#259](https://github.com/tlaplus/Examples/issues/259) 确认了该问题，修复已通过 [#260](https://github.com/tlaplus/Examples/pull/260) 合入 `master`。

### T13 · 在 Studio 复现 24 个资源管理器的违例

选择 **[Simulate] Two-Phase Commit (24 RMs, Early Commit)**，预设会自动用 50 条轨迹、深度 64、seed 42 运行。点击 **Root** 跳到高亮的 `TMCommit`，展开查看变量变化。**Action Coverage** 展示采到的动作，**Replay trace** 直接用当前规约验真，**Download ITF** 可保存这条反例。回放在索引 17 报告 `TCConsistent` 失败。修改参数后按 **Ctrl+Enter** 重跑，`SAMPLED` 只表示采样内未见违例。

[T13 新增 48 组上游对拍](../demo/specs/upstream/README.md#t13-additions) 覆盖分配器精化、并发屏障、FLASH 活性、投票共识、Multi-Paxos 等。20 组核对了完整图。另有 [18 个社区算子的等价与边界测试](../t13_extensions_test.mbt)，独立于对拍总数。

在源码根目录运行以下命令。24 个资源管理器中，只有两个确认准备就绪，事务管理器就发出了提交消息。第 1 条轨迹在第 17 次转移出现提交与中止并存。JSON 的 `diagnosis.root_step` 指向第 17 个状态的提前提交，违例出现在第 18 个状态。

```bash
moon run --target native cmd/main -- simulate demo/specs/TwoPhaseBuggy.tla \
  --cfg demo/specs/TwoPhaseBuggyLarge.cfg --traces 50 --depth 64 --seed 42 \
  --coverage --format json --itf-out bug.itf.json --exit-zero
```

[专项回归](../demo/test_t12.py) 用原配置复现末态违例，再保留类型不变量复验整条路径。它还将高阶折叠与固定的 CommunityModules 原文交给 Java TLC 对照。专项测试独立于 676 组对拍。仿真通过只能说明采样范围内未发现错误。

### T16 · 同机基准

[运行方法与模型边界](conformance.md#5-大状态空间检验) · [基准脚本](../demo/benchmark_matrix.py)。Windows 11、Core Ultra 9 275HX。native release 关闭图预览，Java TLC v1.7.4 用单 worker。每格为五轮独立进程的中位数，含启动的墙钟毫秒 / 峰值工作集 MiB。两端均为 OK。压缩比按唯一态计算。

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

T15 列沿用同机提交 `c8113f9` 的历史中位数，T16 与 Java TLC 为本轮 150 次独立进程的结果。15 行判定、唯一态、生成态与深度均匹配。本轮 native 在 15 行的耗时和峰值工作集都低于 TLC。ACP_SB P3 开启约简后从 485.4 ms 降到 154.5 ms。SimpleRegular P7 与未约简的 SimpleAllocator C6R2 相对 T15 分别提速 7.84 倍和 11.19 倍。

## T20 真实协议与复核

五个新入口共 10 组对拍，9 组还比较完整图。`APspanning` 将孤立节点加入三节点路径后，`Termination` 在第 9 步停顿。恢复连通后通过。`EnvironmentController` 在 `d0=0`、`PHI=0` 时初态死锁，仅将 `PHI` 改为 1 后，4,848 个状态通过。`TLCSailfish1` 在一名拜占庭节点参与的三轮 DAG 中验证一致性，另用 `Falsy1` 找到 7 状态完成路径。`LockHS` 用历史变量和停顿变量精化两种锁，`kvstore` 检查 B 树目录中的抽象键值接口。

核心库仅依赖 `moonbitlang/core`，CLI 工具使用官方 `moonbitlang/async@0.22.4`。Mooncakes 0.11.0 已涵盖 T19–T20。搜索采用单线程内存图和 64 位整数，时序量化 `\AA`、`\EE` 仅能解析。有限配置的通过结论只适用于表中边界。

[验真回执](verification-receipt.json)记录源码提交、工具版本、上游版本、对拍结果和实测中位数。准备 Python 3.11+、MoonBit、Native 编译器、JDK 17 和[固定 ZIP](../demo/specs/upstream/README.md)，并按[工业规约清单](../demo/specs/industrial/README.md)缓存四个 ZIP。在干净检出目录依次运行，基准期间停止其他验证进程。先在单独的 `827014d` 检出目录执行 `moon build --target native --release --deny-warn cmd/main`，将生成的 `_build/native/release/build/cmd/main/main.exe` 保存到仓库外，并将其绝对路径写入 PowerShell 环境变量 `$env:T21_BIN`。回到待验证提交后执行下列命令。

```powershell
python demo/audit_upstream.py demo/.tlc-cache/Examples-efba04f0a2b0bafea3959d7564c0a3d4019b1cea.zip
python demo/verify_tlc.py
python demo/verify_diagnostics.py
python demo/benchmark_liveness.py --industrial --baseline-bin $env:T21_BIN --tlc-workers 1,4 --repeats 5 --save-results
python demo/benchmark_liveness.py --extended --baseline-bin $env:T21_BIN --tlc-workers 1,4 --repeats 5 --save-results
python demo/generate_verification_receipt.py --compare
```

`--compare` 读取本机新证据，对照已提交回执的语义和清单，允许硬件、耗时、峰值内存及合法见证顺序不同。生成本机回执时去掉 `--compare`，再用 `python demo/generate_verification_receipt.py --check` 从同一批产物逐字段复核。回执的 `commit` 指生成时的源码 HEAD，`branch` 记录生成时的分支。快进合并或切换到 detached HEAD 后，`--check` 仍会核对源码提交的祖先关系、验证输入与本机证据。

[逐配置计数、反例定位与消融](conformance.md#t20)

### T20 同机活性基准（历史数据）

Windows 11（26200），Intel Core Ultra 9 275HX，24 个逻辑处理器，Moon 0.1.20261218，moonc v1.0.0-rc3+59b6157b9，OpenJDK 17.0.10，官方 Java TLC v1.7.4。T19 取 `aa221f0`，T20 取历史回执对应的 `7acb0c1`，均为单线程 Native release，关闭图导出。TLC 分别传入 `-workers 1` 和 `-workers 4`，每次核对 TLC 报告的 worker 数。前八项同场比较四端，新增两项只比较 T20 和两种 TLC 设置。

每项串行跑 5 轮，逐轮轮换起始引擎，共 190 个冷进程。每格为含启动开销的墙钟毫秒 / Windows 峰值工作集 MiB，各自取中位数。末两列为 TLC 耗时除以 T20 耗时。各次判定、唯一态、生成态、深度和见证指标均通过核对，MCChangRoberts 均报告 `Termination`，长度 6、锚点 6，其余 9 项均通过。

| 负载 | T19 | T20 | TLC 1 | TLC 4 | TLC 1 ÷ T20 | TLC 4 ÷ T20 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| FLASH N2D3 | 580.0 / 33.4 | 574.9 / 33.4 | 17,234.0 / 1,475.9 | 6,800.9 / 1,466.7 | 29.98× | 11.83× |
| FairComponents Terminates | 31.6 / 14.9 | 32.7 / 14.9 | 970.4 / 270.9 | 1,191.7 / 292.0 | 29.71× | 36.48× |
| FairComponents Settles | 52.7 / 20.3 | 51.5 / 20.3 | 1,551.1 / 312.5 | 1,516.6 / 334.5 | 30.12× | 29.45× |
| SimpleAllocator LiveC4R2 | 49.3 / 10.0 | 48.2 / 10.0 | 4,068.7 / 1,410.9 | 2,352.4 / 1,381.2 | 84.33× | 48.76× |
| GermanData N2D3 | 293.3 / 13.7 | 245.4 / 13.6 | 2,766.8 / 677.9 | 1,944.6 / 657.2 | 11.27× | 7.92× |
| TokenRing N5M5 | 24.0 / 10.4 | 23.5 / 10.4 | 834.3 / 194.0 | 850.2 / 188.6 | 35.52× | 36.20× |
| EWD840 NoMessagesN4 | 76.3 / 10.7 | 75.9 / 10.7 | 1,000.6 / 266.9 | 992.0 / 261.4 | 13.19× | 13.08× |
| MCChangRoberts Termination5 | 62.3 / 11.9 | 60.6 / 11.9 | 1,132.3 / 298.7 | 1,114.3 / 272.6 | 18.67× | 18.38× |
| APspanning | — | 16.8 / 9.8 | 686.9 / 118.1 | 700.5 / 125.2 | 40.92× | 41.73× |
| EnvironmentController.Immediate | — | 1,425.5 / 15.8 | 1,434.2 / 366.0 | 1,202.2 / 340.3 | 1.01× | 0.84× |

同场对比 T19，GermanData 的中位耗时从 293.3 ms 降至 245.4 ms，缩短 16.3%。八项共有负载中，只有 FairComponents Terminates 的中位耗时上升，从 31.6 ms 增至 32.7 ms。短任务计入启动开销，几毫秒的差距容易受系统负载影响。

T20 在九项上快于两种 TLC 设置。EnvironmentController.Immediate 上，T20 与单 worker TLC 的中位耗时只差 8.7 ms，四 worker TLC 最快。结果限于本机和这些有限配置。

## T19 活性性能实测

T19 分支在 8 项负载上的耗时和峰值工作集均低于 T16 与单 worker Java TLC v1.7.4。GermanData 从 1,325.1 ms 降至 389.2 ms，约合每个唯一态 67.3 µs，相对 T16 和 TLC 分别提速 3.40× 和 8.72×。SimpleAllocator 从 106.0 ms 降至 61.2 ms。T19 测量时的发布版本为 `0.10.1`。

T16 取 `aed3805`，与 T19 分别构建 native release。同机串行运行 5 轮，每轮轮换三端起始顺序，合计 120 个冷进程。表中分别取含启动时间的墙钟毫秒和 Windows 峰值工作集 MiB 的中位数，末两列按未舍入耗时计算。每次均校验判定、唯一态、生成态、深度和回环。末行的 `6@6` 表示 6 个见证状态，在第 6 个状态停顿。

| 负载 | 判定 | 唯一态 | 生成态 | 深度 | T16 ms / MiB | T19 ms / MiB | TLC 1.7.4 ms / MiB | T16 ÷ T19 | TLC ÷ T19 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| FLASH N2D3 | OK | 22,716 | 91,680 | 21 | 1,026.4 / 42.1 | 773.5 / 33.4 | 25,492.2 / 1,377.0 | 1.33× | 32.96× |
| FairComponents Terminates | OK | 24,000 | 32,000 | 2 | 68.9 / 19.7 | 40.7 / 14.9 | 1,229.7 / 252.9 | 1.69× | 30.18× |
| FairComponents Settles | OK | 24,000 | 32,000 | 2 | 138.0 / 44.0 | 58.1 / 20.4 | 1,914.5 / 289.4 | 2.37× | 32.94× |
| SimpleAllocator LiveC4R2 | OK | 2,304 | 11,457 | 7 | 106.0 / 10.9 | 61.2 / 10.0 | 6,106.4 / 1,378.6 | 1.73× | 99.78× |
| GermanData N2D3 | OK | 5,787 | 18,633 | 19 | 1,325.1 / 15.6 | 389.2 / 13.6 | 3,395.1 / 694.1 | 3.40× | 8.72× |
| TokenRing N5M5 | OK | 3,125 | 13,750 | 1 | 52.2 / 11.4 | 29.0 / 10.4 | 1,092.8 / 187.4 | 1.80× | 37.69× |
| EWD840 NoMessagesN4 | OK | 1,566 | 15,986 | 12 | 167.0 / 14.6 | 91.2 / 10.6 | 1,186.8 / 239.2 | 1.83× | 13.02× |
| MCChangRoberts Termination5 | Termination 6@6 | 5,455 | 15,113 | 21 | 137.3 / 14.2 | 67.4 / 11.9 | 1,426.6 / 290.6 | 2.04× | 21.16× |

[分阶段剖析、T17 独立复测与复现命令](conformance.md#t19)。官方差分 650/650 通过，其中 644 组计数和见证指标完全一致，6 组按既有反例规则验收。

## T17 活性与公平性基准

同机串行测量 T16（71ff602）、T17 native release 和 Java TLC v1.7.4 单 worker。每项每端启动 5 个独立进程，每轮轮换起始顺序。耗时含进程启动，墙钟毫秒和峰值工作集 MiB 取中位数。大于 1 表示 T17 更快。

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
python3 -u demo/verify_hot_graphs.py
python3 demo/build_web.py  # 另需 Node.js
python3 demo/benchmark_matrix.py  # 待其余验证结束后运行
python3 demo/benchmark_liveness.py
```

在 `demo/out/` 查看 `tlc-oracle-summary.md` 和 `pcal-oracle-summary.md`。单跑现场翻译可加 `--pluscal-only`。[确定性差分](conformance.md#6-确定性差分-harness) 默认检查 324 个表达式和 144 个状态机。

**边界**　单线程内存搜索面向有限可枚举模型，采用 64 位整数并假定状态指纹无碰撞。未覆盖时序量化 `\AA`、`\EE`、一般证明检查和官方翻译器全部选项。ITF 回放只验证给定执行的安全语义。详见[支持范围与非目标](conformance.md#2-当前边界)和 [ENABLED 无法判定的情形](conformance.md#enabled-的边界)。

**包与合规**　[Mooncakes 已发布版本](https://mooncakes.io/docs/Sam-Hui-dot/moon-tla) · [0.11.0 发版回执](release-verification.json) · [0.11.0 模块清单](../moon.mod) · [LICENSE](../LICENSE) · [NOTICE](../NOTICE) · [Studio LICENSE](LICENSE) · [Studio NOTICE](NOTICE) · [第三方声明](../THIRD_PARTY_NOTICES.md) · [示例许可](../demo/specs/LICENSE)
