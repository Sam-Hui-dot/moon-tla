# moon-tla

![moon-tla Studio 演示](docs/demo.gif)

[仓库脚本](demo/make_demo_gif.py)驱动真实的本地 Studio 构建自动录制，展示 Raft 双重投票、两把锁的死锁守卫、源码跳转和 ITF 回放。

**[T22 评审导览 · 3 分钟核验 / Judging guide](docs/JUDGING.md)** · v0.11.0 published on [Mooncakes](https://mooncakes.io/docs/Sam-Hui-dot/moon-tla) · [0.11.0 发版回执](docs/release-verification.json)

## 评审 30 秒快速上手

在仓库根目录运行 [`python3 demo/quickstart_verify.py`](demo/quickstart_verify.py)。准备好 MoonBit、native 编译工具链和 Python 3.10+ 即可，无需 Java 或浏览器。Windows 若使用 Conda，可运行 `python demo/quickstart_verify.py`。脚本构建 native 调试版，核对 Raft 双投、24-RM 两阶段提交、ITF 回放与六客户端对称约简，最后打印 **PASS all local checks**。本机在已有 CLI 依赖、无构建缓存时用时 5.29 秒。首次下载及编译时间取决于环境。

[评审导览](docs/JUDGING.md) · [在线 Studio](https://sam-hui-dot.github.io/moon-tla/) · [一键验收脚本](demo/quickstart_verify.py) · [完整对拍](#official-java-tlc-v174-differential-oracle)

## 对照基准速览

[同机五轮实测](docs/conformance.md#5-大状态空间检验) · [复现脚本](demo/benchmark_matrix.py)。每格为含启动的墙钟毫秒 / 峰值工作集 MiB，分别取中位数。两端均为 OK。压缩比为关闭与开启约简时的唯一态之比。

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

T15 列沿用同机提交 `c8113f9` 的历史中位数，T16 与 Java TLC 为本轮 150 次独立进程的结果。15 行判定、唯一态、生成态与深度均匹配。本轮 native 在 15 行的耗时和峰值工作集都低于 TLC。ACP_SB P3 开启约简后从 485.4 ms 降到 154.5 ms。SimpleRegular P7 与未约简的 SimpleAllocator C6R2 相对 T15 分别提速 7.84 倍和 11.19 倍。[计量口径与适用范围](#performance-and-peak-memory)

## Overview

Pure-MoonBit PlusCal compiler and TLA+ model checker with SVG counterexamples and a zero-upload browser studio.

- The root library imports only `moonbitlang/core`. The CLI uses the official `moonbitlang/async@0.22.4`, verified across all four MoonBit targets (`wasm`, `wasm-gc`, `js`, `native`) with `--deny-warn`.
- **Zero JVM dependency**: compiles directly to native binaries and browser JS/Wasm for millisecond-scale startup and interactive exploration.
- **Replay production and simulation traces** from ITF JSON against the same TLA+ or PlusCal model used for checking. Export checker counterexamples with typed state values and replay full traces or selected variables.
- **676/676 configurations passed the Java TLC v1.7.4 oracle** across 615 TLA+ checks (including 310 complete graph matches) and 61 fresh-translation checks against `pcal.trans` across eleven upstream PlusCal algorithms. Of these, 670 match all counters and witness metrics and six are supplemental counterexample checks. The TLA+ count includes one MCCRDT check using an equivalent finite Java reference.
- **Interactive Zero-Upload Browser Studio**: [https://sam-hui-dot.github.io/moon-tla/](https://sam-hui-dot.github.io/moon-tla/) — edit real TLA+ specs in the browser, toggle Symmetry Reduction and switch between safe and faulty models (Raft split-brain, Two-Phase Commit, Peterson Mutex, Fair Starvation Lasso, Two Locks), and inspect native SVG counterexample timelines and state-space graphs without uploading any files.

Try **[Simulate] Two-Phase Commit (24 RMs, Early Commit)** in Studio. The preset opens the [seeded simulation](#seeded-safety-simulation) with coverage enabled. The 27 presets comprise 26 checker examples and this simulation.

## T22 工业规约

本开发分支加入 [16 组工业配置](demo/specs/industrial/README.md)，覆盖 TiDB 在线 DDL、TiKV ResolvedTS、Kafka Consumer Group、BookKeeper 账本切换与 Cosmos DB 单客户端一致性。原 660 组的语义摘要与冻结版相同。新增的 14 张完整图与原有 302 张合计 316 张。

Kafka 上游 Issue #2 在单客户端、两次扰动的边界内复现。第 7 态处理迟到的心跳响应，客户端从 Stale 进入 IllegalState，违反 `NoIllegalState`。改查带弱公平性的 `GroupStabilizes` 后，第 8 态形成停顿回环。两条 ITF 见证均经独立回放，完整图各有 355 态、749 条显式边。[配置出处与双客户端差异](demo/specs/industrial/README.md#kafka-issue-2-and-the-fairness-witness)

在 TiDB 旧版合并逻辑中，一条已跳过的删除记录仍留在临时索引。两端都在第 2 个状态重现 `SkippedHistoryRetired`，发现错误时共生成 10 个状态。移除停止条件后，两端完整图均有 18 个状态、9 个初态、9 条边。另两条回滚历史违例及两个终止态死锁也通过了 ITF 回放。[修复与限制](docs/conformance.md#t21) · [同机基准](docs/conformance.md#t22) · [机器回执](docs/verification-receipt.json)

五轮独立冷启动，含进程启动开销。T22 相对 T21 在 6 项工业负载上耗时均下降。KafkaOffload 从 14,904.9 降至 12,099.8 ms，LedgerChaining 从 14,400.6 降至 13,012.7 ms。活性矩阵 10 项中 4 项小幅回退，含 FLASH N2D3（+0.7%）。Native 在 IndexSmoke、ResolvedTS、KafkaPair、CosmosEventual 上耗时低于两种 TLC 设置。两种 TLC 在 LedgerChaining、KafkaOffload 上均更快。

## T20 真实协议与复核

五个新入口共 10 组对拍，9 组还比较完整图。`APspanning` 将孤立节点加入三节点路径后，`Termination` 在第 9 步停顿。恢复连通后通过。`EnvironmentController` 在 `d0=0`、`PHI=0` 时初态死锁，仅将 `PHI` 改为 1 后，4,848 个状态通过。`TLCSailfish1` 在一名拜占庭节点参与的三轮 DAG 中验证一致性，另用 `Falsy1` 找到 7 状态完成路径。`LockHS` 用历史变量和停顿变量精化两种锁，`kvstore` 检查 B 树目录中的抽象键值接口。

核心库仅依赖 `moonbitlang/core`，CLI 工具使用官方 `moonbitlang/async@0.22.4`。Mooncakes 0.11.0 已涵盖 T19–T20。搜索采用单线程内存图和 64 位整数，时序量化 `\AA`、`\EE` 仅能解析。有限配置的通过结论只适用于表中边界。

[验真回执](docs/verification-receipt.json)记录源码提交、工具版本、上游版本、对拍结果和实测中位数。准备 Python 3.11+、MoonBit、Native 编译器、JDK 17 和[固定 ZIP](demo/specs/upstream/README.md)，并按[工业规约清单](demo/specs/industrial/README.md)缓存四个 ZIP。在干净检出目录依次运行，基准期间停止其他验证进程。先在单独的 `827014d` 检出目录执行 `moon build --target native --release --deny-warn cmd/main`，将生成的 `_build/native/release/build/cmd/main/main.exe` 保存到仓库外，并将其绝对路径写入 PowerShell 环境变量 `$env:T21_BIN`。回到待验证提交后执行下列命令。

```powershell
python demo/audit_upstream.py demo/.tlc-cache/Examples-efba04f0a2b0bafea3959d7564c0a3d4019b1cea.zip
python demo/verify_tlc.py
python demo/verify_diagnostics.py
python demo/benchmark_liveness.py --industrial --baseline-bin $env:T21_BIN --tlc-workers 1,4 --repeats 5 --save-results
python demo/benchmark_liveness.py --extended --baseline-bin $env:T21_BIN --tlc-workers 1,4 --repeats 5 --save-results
python demo/generate_verification_receipt.py --compare
```

`--compare` 读取本机新证据，对照已提交回执的语义和清单，允许硬件、耗时、峰值内存及合法见证顺序不同。生成本机回执时去掉 `--compare`，再用 `python demo/generate_verification_receipt.py --check` 从同一批产物逐字段复核。回执的 `commit` 指生成时的源码 HEAD，`branch` 记录生成时的分支。快进合并或切换到 detached HEAD 后，`--check` 仍会核对源码提交的祖先关系、验证输入与本机证据。

[逐配置计数、反例定位与消融](docs/conformance.md#t20)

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

[分阶段剖析、T17 独立复测与复现命令](docs/conformance.md#t19)。官方差分 650/650 通过，其中 644 组计数和见证指标完全一致，6 组按既有反例规则验收。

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

## Diagnose five protocol failures

The checker diagnoses five patterns from typed values in the execution trace. [Diagnosis logic](diagnosis.mbt) · [Regression tests](t10_test.mbt) · [Mutex tests](t15_test.mbt) · [Deadlock tests](t16_test.mbt)

Run `python demo/build_web.py` and open `docs/index.html`. Select a safe preset below, confirm **PASS**, then click **Inject Bug**. Click a transition above the SVG to jump to its state. Expand the action to inspect the changed variables. **Switch to Safe** restores the reference model and reruns the check.

| Safe → faulty preset | Studio diagnosis (initial state 1) | Reference fix | Java TLC v1.7.4 |
| --- | --- | --- | --- |
| `RaftElection` → `RaftSplitBrainBuggy` | 3 → 4 · `GrantVote(n1, n2)`. In term 1, n1 voted for n1, then n2. n1 and n2 both won majorities in that term. | In `GrantVote`, require `currentTerm[cand] > currentTerm[voter] \/ votedFor[voter] \in {Nil, cand}`. | `OK` → `INVARIANT:ElectionSafety` |
| `TwoPhase` → `TwoPhaseBuggy` | 3 → 4 · TMCommit ran with acknowledgements from {r1} and none from {r2, r3}. r1 committed and r2 aborted. | Require `tmPrepared = RM` in `TMCommit`. | `OK` → `INVARIANT:TCConsistent` |
| `PetersonLiveness` → `StarvationBuggy` | 3 → 4 · `ProcStep(0)`. States 2–8 loop back to state 2. Process 1 stays in wait while 0 takes the lock and enters cs on every cycle. | Both models use weak fairness. Peterson sets the turn and checks `~flag[Other(i)] \/ turn = i` in `EnterCS`. | `OK` → `LIVENESS` |
| `MutexPeterson` → `MutexBuggy` | 4 → 5 · `RaiseAndEnter(1)` uses a stale check after process 0 entered. | Peterson announces intent and breaks ties with `turn`. | `OK` → `INVARIANT:MutualExclusion` |
| `SharedGate` → `SharedGateBuggy` | 4 → 5 · `Acquire(alpha)` overlaps with beta after alpha checked at state 3. | Check `\A j \in Procs : ~flag[j]` atomically with acquisition. | `OK` → `INVARIANT:MutualExclusion` |
| `LockOrder` → `LockOrderBuggy` | At state 3, each worker holds the lock that the other needs. Both `TakeSecond` instances fail. | Acquire lock 1 first in both workers. | `OK` → `DEADLOCK` |

For **Two Locks (Global Order)**, click **Inject Bug**. The table lists all six instances. `TakeSecond(1)` needs `owner[2] = 0` but sees 2. `TakeSecond(2)` needs `owner[1] = 0` but sees 1. Jump to `TakeSecond` in **Action Coverage** and click **Replay trace**. The three states form a legal path under the faulty order. The safe model rejects this path at the third state. Reproduce the six guards at the CLI with the following command. Use `md` or `trace-svg` in place of `json` for the rendered evidence.

```sh
moon-tla check demo/specs/LockOrderBuggy.tla --cfg demo/specs/LockOrder.cfg --coverage --format json --exit-zero
```

The [deadlock analysis](deadlock.mbt) evaluates current-state preconditions on the typed terminal state after the solver finds no successor. CLI JSON exposes `diagnosis.deadlock.blocked_actions`. Markdown and SVG show the same evidence. The highlighted step is the deadlocked state. Unsupported branches, missing evidence and empty witness domains keep the generic summary.

The three-process gate and two-lock pairs are separate Studio examples outside the 676 configurations. Run `python -u demo/verify_tlc.py` for the other pairs. For `StarvationBuggy`, the T11 shard recorded 7 witness states looping to state 2 in moon-tla and 5 looping to state 3 in TLC. The Studio trace includes the closing state. Both witnesses violate `StarvationFree`. For unrecognized failures, Studio keeps the summary and raw trace without suggesting a fix.

![Raft Split-Brain Counterexample Trace](docs/assets/raft-splitbrain-trace.svg)

## Official Java TLC `v1.7.4` Differential Oracle

Run `python -u demo/verify_tlc.py` to build the native release and replay both suites against Java TLC v1.7.4 with one worker. The table gives the representative configuration for each of the 113 Examples entries in the 615-case TLA+ suite. The [16 industrial configurations](demo/specs/industrial/README.md) have a separate table. [Upstream provenance and configuration notes](demo/specs/upstream/README.md)

| Upstream model | Matched configurations | Verdict | Distinct states | Generated states | Depth | Witness states |
| --- | ---: | --- | ---: | ---: | ---: | ---: |
| `MCChangRoberts` | 6/6 | `OK` | 137 | 227 | 10 | — |
| `DijkstraMutex` | 1/1 | `OK` | 660 | 1,322 | 29 | — |
| `TokenRing` | 7/7 | `OK` | 27 | 72 | 1 | — |
| `MissionariesAndCannibals` | 1/1 | `INVARIANT:Solution` | 61 | 225 | 12 | 12 |
| `Barrier` | 1/1 | `OK` | 64 | 194 | 7 | — |
| `GermanControl` | 1/1 | `OK` | 1,461 | 3,865 | 19 | — |
| `SpanTree` | 11/11 | `OK` | 1,236 | 10,278 | 5 | — |
| `ReadersWriters` | 3/3 | `OK` | 21,527 | 59,674 | 13 | — |
| `CoffeeCan` | 1/1 | `OK` | 5,150 | 20,002 | 1 | — |
| `HourClock` | 1/1 | `OK` | 12 | 24 | 1 | — |
| `SimpleAllocator` | 17/17 | `OK` | 400 | 1,633 | 6 | — |
| `CigaretteSmokers` | 4/4 | `OK` | 6 | 15 | 2 | — |
| `DieHard` | 2/2 | `INVARIANT:NotSolved` | 14 | 73 | 7 | 7 |
| `MCDieHarder` | 8/8 | `INVARIANT:NotSolved` | 14 | 73 | 7 | 7 |
| `DiningPhilosophers` | 10/10 | `OK` | 58 | 174 | 6 | — |
| `DiningPhilosophersPCal` | 6/6 | `OK` | 67 | 336 | 29 | — |
| `Chameneos` | 6/6 | `OK` | 34,534 | 104,697 | 13 | — |
| `MCMajority` | 6/6 | `OK` | 2,733 | 3,459 | 6 | — |
| `TCommit` | 5/5 | `OK` | 34 | 94 | 7 | — |
| `TwoPhase` | 5/5 | `OK` | 288 | 1,146 | 11 | — |
| `abstract` | 1/1 | `OK` | 4 | 5 | 3 | — |
| `AsynchInterface` | 5/5 | `OK` | 12 | 30 | 2 | — |
| `Channel` | 5/5 | `OK` | 12 | 30 | 2 | — |
| `ABCorrectness` | 5/5 | `OK` | 20 | 36 | 3 | — |
| `MCAlternatingBit` | 12/12 | `OK` | 80 | 352 | 7 | — |
| `MCInternalMemory` | 6/6 | `OK` | 4,408 | 21,400 | 10 | — |
| `MCLamportMutex` | 6/6 | `OK` | 191 | 384 | 22 | — |
| `ACP_NB_TLC` | 2/2 | `OK` | 4,284 | 23,988 | 19 | — |
| `ACP_SB_TLC` | 3/3 | `OK` | 54,944 | 218,352 | 21 | — |
| `MCInnerFIFO` | 5/5 | `OK` | 3,864 | 9,660 | 11 | — |
| `MC` (Single Lane Bridge) | 1/1 | `OK` | 3,605 | 20,181 | 29 | — |
| `MCInnerSequential` | 5/5 | `OK` | 3,528 | 24,368 | 9 | — |
| `HourClock2` | 1/1 | `OK` | 12 | 24 | 1 | — |
| `Paxos` | 15/15 | `OK` | 5 | 10 | 5 | — |
| `Voting` | 16/16 | `OK` | 3 | 3 | 3 | — |
| `Consensus` | 6/6 | `OK` | 2 | 2 | 2 | — |
| `MCBakery` | 3/3 | `OK` | 84 | 236 | 1 | — |
| `MCBoulanger` | 6/6 | `OK` | 5 | 10 | 4 | — |
| `EWD840` | 12/12 | `OK` | 6 | 13 | 2 | — |
| `SyncTerminationDetection` | 6/6 | `OK` | 3 | 8 | 1 | — |
| `AsyncTerminationDetection` | 4/4 | `OK` | 9 | 20 | 5 | — |
| `EWD998` | 2/2 | `OK` | 6 | 13 | 2 | — |
| `EWD998PCal` | 2/2 | `OK` | 4 | 10 | 2 | — |
| `KeyValueStore` | 8/8 | `OK` | 8 | 21 | 7 | — |
| `Prisoner` | 8/8 | `OK` | 5 | 11 | 3 | — |
| `Prisoners` | 6/6 | `OK` | 22 | 48 | 6 | — |
| `FastPaxos` | 9/9 | `OK` | 4 | 8 | 4 | — |
| `PaxosCommit` | 4/4 | `OK` | 45 | 167 | 9 | — |
| Simple | 5/5 | OK | 723 | 1,842 | 11 | — |
| SimpleRegular | 8/8 | OK | 277,726 | 1,454,776 | 25 | — |
| Lock | 1/1 | OK | 12 | 21 | 5 | — |
| Peterson | 1/1 | OK | 42 | 77 | 11 | — |
| MCTwoPhase | 1/1 | OK | 4 | 5 | 4 | — |
| MCFlashWithMutex | 12/12 | OK | 2,024 | 7,552 | 21 | — |
| MCFindHighest | 5/5 | OK | 742 | 1,523 | 5 | — |
| MCBinarySearch | 16/16 | OK | 1,055 | 1,331 | 5 | — |
| MCDistributedReplicatedLog | 13/13 | LIVENESS:InSync | 37 | 271 | 4 | Varies — |
| MCtcp | 1/1 | OK | 1,182 | 6,322 | 14 | — |
| Queens | 7/7 | OK | 785 | 2,970 | 16 | — |
| MCEcho | 2/2 | OK | 75 | 116 | 16 | — |
| EWD687aPlusCal | 4/4 | OK | 157 | 664 | 15 | — |
| Slush | 4/4 | OK | 2,498 | 9,369 | 26 | — |
| APTokenRing | 2/2 | OK | 46,656 | 248,832 | 1 | — |
| bcastFolklore | 1/1 | OK | 1,000 | 9,788 | 7 | — |
| cf1s_folklore | 1/1 | OK | 3,600 | 26,480 | 16 | — |
| good (lock refinement) | 1/1 | OK | 9 | 9 | 5 | — |
| MCCRDT (finite Java reference) | 1/1 | OK | 100 | 1,601 | 9 | — |
| MCInnerSerial | 1/1 | OK | 9 | 47 | 3 | — |
| nbacc_ray97 (N = 2) | 2/2 | OK | 3,016 | 49,592 | 7 | — |
| nbacg_guer01 (N = 2) | 2/2 | OK | 551 | 2,288 | 9 | — |
| SchedulingAllocator (C3R2) | 8/8 | OK | 1,690 | 5,854 | 7 | — |
| MCGermanCMPWithMutex (N = 2) | 3/3 | OK | 1,107 | 3,281 | 19 | — |
| MCGermanControl (N2) | 2/2 | OK | 1,461 | 3,865 | 19 | — |
| MCGermanData (N2D2) | 6/6 | OK | 3,390 | 9,914 | 19 | — |
| MCReachable (N2) | 2/2 | OK | 8 | 11 | 6 | — |
| MCParReach (RefinesN2P2) | 12/12 | OK | 393 | 747 | 18 | — |
| MCConsensus (Paxos) | 3/3 | OK | 4 | 7 | 1 | — |
| bosco (N2) | 3/3 | OK | 118 | 588 | 5 | — |
| c1cs (N2V2) | 3/3 | OK | 310 | 1,748 | 13 | — |
| LiveHourClock | 1/1 | OK | 12 | 24 | 1 | — |
| StaleShrink (N2R1L1D1) | 10/10 | OK | 160 | 331 | 22 | — |
| MCWriteThroughCache (P1A1V1Q1) | 9/9 | OK | 26 | 68 | 8 | — |
| MCLiveWriteThroughCache (P1A1V1Q1) | 9/9 | OK | 26 | 68 | 8 | — |
| MCLiveInternalMemory (P1A1V1) | 6/6 | OK | 6 | 9 | 4 | — |
| aba_asyn_byz (N2, T = F = 0) | 2/2 | OK | 170 | 1,116 | 15 | — |
| AllocatorImplementation (C2R1) | 6/6 | OK | 49 | 97 | 10 | — |
| AllocatorRefinement (C3R2) | 8/8 | OK | 1,690 | 5,854 | 7 | — |
| Barriers (N2) | 5/5 | OK | 75 | 113 | 29 | — |
| MCFlashWithMutexLive (N2D2) | 6/6 | OK | 8,096 | 30,196 | 21 | — |
| MCVoting (A3V2B1) | 9/9 | OK | 40 | 151 | 6 | — |
| MultiPaxos_MC (N1W1B2) | 3/3 | OK | 23 | 29 | 8 | — |
| SingleLaneBridge (R1L1B2) | 9/9 | OK | 33 | 91 | 11 | — |
| Elevator (P1E2F2) | 4/4 | OK | 418 | 1,068 | 35 | — |
| FlashWithMutex (N1D2) | 4/4 | OK | 16 | 42 | 6 | — |
| FlashWithMutexCMP (N1D2) | 2/2 | OK | 448 | 1,534 | 11 | — |
| GermanCMPWithMutex (N2) | 2/2 | OK | 2,163 | 6,382 | 19 | — |
| GermanData (N2D1) | 6/6 | OK | 1,461 | 4,027 | 19 | — |
| LamportMutex (N2C3) | 6/6 | OK | 191 | 384 | 22 | — |
| MCDisruptor_MPMC (R2S2M3) | 9/9 | OK | 369 | 879 | 19 | — |
| MCDisruptor_SPMC (R2S2M3) | 9/9 | OK | 88 | 185 | 20 | — |
| VoucherLifeCycle | 2/2 | OK | 64 | 193 | 7 | — |
| VoucherIssue | 3/3 | OK | 261 | 948 | 8 | — |
| VoucherCancel | 3/3 | OK | 261 | 948 | 8 | — |
| VoucherRedeem | 3/3 | OK | 261 | 948 | 8 | — |
| VoucherTransfer | 3/3 | OK | 261 | 948 | 8 | — |
| `MCCheckpointCoordination` (N2L2) | 8/8 | `OK` | 968 | 11,769 | 15 | — |
| `MCKVsnap` (K2T2) | 6/6 | `OK` | 2,098 | 3,475 | 9 | — |
| `MC_HDiskSynod` (N2D2I1B1) | 6/6 | `OK` | 3,169 | 21,933 | 30 | — |
| APspanning | 2/2 | OK | 26 | 370 | 9 | — |
| EnvironmentController | 4/4 | OK | 381 | 807 | 33 | — |
| LockHS | 1/1 | OK | 28 | 41 | 10 | — |
| TLCSailfish1 | 2/2 | OK | 904 | 2,688 | 10 | — |
| kvstore | 1/1 | OK | 2,641 | 28,585 | 9 | — |
| **Upstream TLA+ subtotal** | **568/568** | | | | | |

Safety-failure counters describe the search prefix through the first violation. Search depth numbers the initial layer as 1. The Chang–Roberts `Termination` counterexamples at 3, 4 and 5 nodes match on verdict, witness length and anchor (4@4, 5@5 and 6@6). The `BoundedView` fixture matches at 4 distinct states, 14 generated states and depth 4, with state and action constraints and a projected fingerprint.

The verifier writes the TLA+ results to `demo/out/tlc-oracle-summary.md` and `demo/out/tlc-oracle-results.json`. All 615 TLA+ configurations match verdicts and search counters, including 568 configurations across 113 upstream models. The 310 graph checks (82 T4, eight T7, eight T8, ten T11, sixteen T12, twenty T13, thirty-two T14, twenty-two T15, thirty-five T16, forty T17, fourteen T18, nine T20 and twelve T21 and two T22) compare complete assignments, initial states, and directed edges. The original replicated-log configuration checks both AllExtending and InSync. The checkers report the expected InSync violation with different quotient lassos.

Across both suites, 670 cases (611 TLA+ and 59 PlusCal) match all counters and witness metrics. Six counterexample cases allow different valid lassos or different exploration prefixes up to the first safety violation. All 20 [T18 additions](demo/specs/upstream/README.md#t18-additions) (14 complete graphs, 5 symmetry runs, and 1 `SafetyInvariant` counterexample via `LET ... == INSTANCE`) and all 40 [T17 additions](demo/specs/upstream/README.md#t17-additions) match exactly. The four new Chang–Roberts translation checks also match exactly. Six PlusCal graphs (Chang–Roberts and five 2PCwithBTM configurations) are checked separately from the 310 TLA+ graphs.

[The oracle manifest](demo/oracle_cases.json) lists the expected TLA+, PlusCal and graph comparison IDs. Both discovery and completed checks must match those lists, including when a configuration goes missing or a duplicate replaces another case. Only the six IDs in `ALLOWED_DIFFERENCES` in [verify_tlc.py](demo/verify_tlc.py) may differ on the metrics described above. An exact match on any of those cases also passes. CI runs `python demo/verify_tlc.py --shard 1/2` and `--shard 2/2` in parallel. Each has a 30-minute limit. The other matrix jobs have 15 minutes each. The verify gate requires the entire matrix to pass.

The verifier checks discovery against the full manifest before alternating sorted IDs. The T20, T21 and T22 blocks follow the earlier entries to preserve their allocation. Graph runs come first within each block. Within each group, local and upstream models sort together by name without the `upstream/` prefix, with full IDs breaking ties. Both shards run 338 cases. Shard 1 has 308 TLA+ cases (155 graphs, 10 T18 / 7 graphs) and 30 fresh translations. Shard 2 has 307 TLA+ cases (155 graphs, 10 T18 / 7 graphs) and 31 fresh translations. Shard reports go to `demo/out/shard-1-of-2/` and `demo/out/shard-2-of-2/`. For fresh translations alone, use `--pluscal-only` with or without a shard.

The PlusCal oracle removes each vendored translation, reruns official `pcal.trans` and MoonBit on the algorithm comment, and checks both generated files with Java TLC. It checks the original vendored translation in Java and checks MoonBit's translation with the native engine. `--pluscal-only` runs the 61-case compiler suite. Results are in `demo/out/pcal-oracle-summary.md` and `demo/out/pcal-oracle-results.json`. [PlusCal case results](docs/conformance.md#3-pluscal-端到端对拍)

### T16 symmetry and diagnostics

The separate [hot graph check](demo/verify_hot_graphs.py) compares SimpleRegular P7 and ten paired graphs against TLC. It enumerates permutations independently for symmetry runs. Five paired safety workloads use the same specification and change only the SYMMETRY directive. [Reduction limits](docs/conformance.md#t14) · [Measurements](#performance-and-peak-memory)

The [diagnostic replay](demo/verify_diagnostics.py) found one `unassigned-prime` warning from `moon-tla lint` across 582 successful upstream checks. In [cf1s_folklore.tla, Faulty(i), lines 54–55](demo/specs/upstream/cf1s_folklore/cf1s_folklore.tla#L54-L55), the V1 branch writes `nSnt0F'` twice and leaves `nSnt1F'` unassigned. The warning at `Next` disappears when only that target is corrected in a temporary copy. The fault-free configuration cannot execute this branch.

The incorrect assignment on line 54 caused Java TLC to silently explore 563,612 fewer states at the default `F = 1` and exit with code 75 at `F = 2`. The maintainer and original author confirmed the report in [tlaplus/Examples#259](https://github.com/tlaplus/Examples/issues/259), and the fix was merged into `master` in [PR #260](https://github.com/tlaplus/Examples/pull/260).

## ITF trace export and replay

Export a counterexample, or replace `check` with `step` or `simulate` to export a debugger trace. Replay an external trace by pointing the same command at its `.itf.json` file.

```sh
moon-tla check demo/specs/RaftSplitBrainBuggy.tla \
  --cfg demo/specs/RaftSplitBrainBuggy.cfg --format itf --out raft.itf.json --exit-zero

moon-tla replay demo/specs/RaftSplitBrainBuggy.tla --trace raft.itf.json \
  --cfg demo/specs/RaftSplitBrainBuggy.cfg --format svg --out replay.svg
```

Replay checks `Init` at index 0, then matches each edge to an enabled `Next` action. It applies `CONSTRAINT`, `ACTION_CONSTRAINT`, and `INVARIANT` from the optional configuration. `--allow-stutter` permits unchanged states even without a matching `Next` action. Use `--pluscal` for a source that needs translation. Exit codes are `0` for a valid trace, `1` for the first observed rule violation, and `2` for input or evaluation errors. Text is the default. JSON includes actions, state diffs, and candidate successor diffs. SVG shows the prefix and highlights the first failure.

An instrumented system can emit all variables or list only observable ones in `vars`. The latter succeeds when a single concrete hidden-state path explains the whole sequence. For a lasso, the final state must return to the same concrete state at the zero-based `loop` index. Replay validates the transition and state predicates of that witness. Temporal `PROPERTY` and WF/SF obligations remain checker responsibilities.

For a counter instrumented as `x`, an execution that observes two states can use the following input. Every row includes each name in `vars`.

```json
{
  "#meta": { "source": "counter integration test" },
  "vars": ["x"],
  "states": [
    { "x": { "#bigint": "0" } },
    { "x": { "#bigint": "1" } }
  ]
}
```

Library callers can use `export_trace_itf_json(result)`, `Simulation::trace_itf_json()`, `parse_trace_itf_json(json)`, and `validate_trace_sources(tla, json, cfg_source=cfg)`. In the browser studio, download ITF from the checker, simulator or debugger. Open **Trace Replay** to upload a file, paste JSON or use the current checker or simulation trace. The panel uses the TLA+ and cfg editors and keeps the data in the browser.

The encoder preserves raw values with `#bigint`, `#set`, `#tup` and `#map`, including under `ALIAS`. The decoder also accepts ordinary ITF sequences and records, optional `params` and metadata. The TLA+ runtime accepts signed 64-bit integers. Producer-supplied strings remain strings by default. moon-tla records its TLC model values in per-state metadata. Apalache's typed import additionally needs producer-supplied `varTypes`. [Apalache ITF ADR](https://apalache-mc.org/docs/adr/015adr-trace.html)

## Deterministic Differential Harness

Run `python -u demo/verify_fuzz_tlc.py` to compare 324 expression results and 144 finite state machines against the same Java TLC release with seed `0x4d4f4f4e`. The CI preset uses `--expressions 108 --machines 36`. The harness compares complete graphs on successful searches and shortest witnesses on the generated safety failures. It writes results and preserves reproducible failures under `demo/out/`. [Coverage and regression cases](docs/conformance.md#6-确定性差分-harness)

## Action coverage and lint

```sh
moon-tla check demo/specs/TwoPhase.tla --cfg demo/specs/TwoPhase.cfg --coverage --format md
moon-tla check demo/specs/upstream/QueensPluscal/QueensPluscal.tla --pluscal --coverage --cfg demo/specs/upstream/QueensPluscal/QueensPluscal.cfg --format json
moon-tla lint demo/specs/TwoPhase.tla --cfg demo/specs/TwoPhase.cfg --format json
```

Coverage is opt-in. The report lists the initial predicate and the outer alternatives of Init and Next. Named actions group their argument bindings, and branch numbers distinguish repeated names or inline alternatives. A hit means the action yielded at least one candidate from a source state. Init uses one synthetic source. Generated counts include duplicates and candidates rejected by model constraints. Distinct counts belong to the branch that first inserted the state after deduplication, including VIEW and symmetry. The two percentages use the run’s totals as denominators. Zero-hit actions are marked DEAD after a complete BFS. An early violation, deadlock or state limit yields a partial report with inconclusive zero rows.

The MoonBit API uses `check_options(coverage=true)` and `result.coverage`. The CLI supports plain text, Markdown and JSON, where `coverage.actions` contains the rows and the share fields are fractions from zero to one. Studio has an **Action coverage** checkbox and a results tab that highlights zero hits.

With `--pluscal --coverage`, **Action Coverage** shows the original label and inclusive line range alongside each generated action. For example, the Queens preset shows `Queens / nxtQ (L51-64)`. Process sets aggregate bindings for each label. The optional JSON object `coverage.actions[].source` contains `label`, `process`, `start_line`, `end_line` and, inside a procedure, `procedure`. A sequential algorithm uses its algorithm name. Shared procedures list their possible callers. An uncalled procedure has an empty `process` string. Actions split from one macro invocation refer to that call site. Unlabelled statements use the automatic label. Plain TLA+ and synthetic rows such as `Terminating` omit this object. Use `translate_pluscal_mapped` to inspect the translation and map without running a search. Pass both outputs to `check_translated_pluscal` with the configuration to check that same translation.

`lint` and `lint_spec_sources` check next-state assignments and UNCHANGED, unassigned primed reads, unused declarations and LOCAL operators, duplicate declarations, missing entry points and configuration targets, constant actions, unreachable branches and select unsupported syntax. The diagnostics include a code, severity, source, line, column and fix suggestion. Pass `--pluscal` to analyze a fresh translation. Locations inside the translation are marked `generated-tla`. The Studio **Lint** tab checks the current editors independently of model checking. The CLI exits with 0 for no findings, 1 for warnings, and 2 for errors. Use `--exit-zero` when collecting structured findings in bulk.

Run `python -u demo/verify_diagnostics.py` to compare coverage on and off across the TLC corpus and collect lint diagnostics. See [conformance scope and limits](docs/conformance.md).

## Performance and Peak Memory

Run `python3 demo/benchmark_matrix.py` to reproduce the [matrix above](#对照基准速览). Native release disables graph previews. TLC v1.7.4 uses one worker and Parallel GC. The harness rotates the starting process each round and rejects any disagreement in verdict, distinct states, generated states or search depth. Each pair also requires actual symmetry application, fewer states and unchanged depth. The timings include process launch, input parsing and output. They exclude compilation and JAR acquisition. Peak working set includes the JVM. The older sprint comparisons below describe their respective revisions.

### Sprint T5 performance

Five same-host runs compare the T5 release with the T4 release at e908fb5. Coverage is disabled in both BFS benchmarks. Each run must reproduce the expected verdict, counts and depth.

| Workload | T4 median | T5 median | Java TLC v1.7.4 | Peak RSS T4 / T5 |
| --- | ---: | ---: | ---: | ---: |
| Grid 1M states | 712.6 ms | 738.0 ms | 1,424.2 ms | 85.8 / 85.8 MiB |
| Raft 337K states | 1,951.7 ms | 1,909.8 ms | 3,983.0 ms | 45.6 / 45.6 MiB |

An alternating-order native-only rerun checks the timing variance on both large workloads. [Measurements and method](docs/conformance.md#t5-实测)

| Liveness workload | T4 median | T5 median | Speedup |
| --- | ---: | ---: | ---: |
| FlashProtocol, 22,716 states | 2,376.0 ms | 2,303.6 ms | 1.03× |
| Fair SCC, 24,000 states | 294.6 ms | 68.6 ms | 4.29× |
| Generalized Büchi product, 24,000 states | 863.5 ms | 138.9 ms | 6.22× |

### Sprint T6 same-host benchmarks

Each native result is the median of five release runs on the same machine against the preserved `ba405ef` binary. The liveness script alternates engine order. The safety figures below come from an additional alternating-order native-only run after the full three-engine benchmark.

| Workload | Distinct / generated / depth | ba405ef | T6 | Peak RSS ba405ef / T6 |
| --- | --- | ---: | ---: | ---: |
| FlashProtocol fair liveness | 22,716 / 91,680 / 21 | 2,531.5 ms | 1,239.7 ms | — |
| Fair SCC, 8,000 groups | 24,000 / 32,000 / 2 | 72.9 ms | 62.0 ms | — |
| Generalized Büchi, 8,000 groups | 24,000 / 32,000 / 2 | 142.3 ms | 130.3 ms | — |
| Grid 1M | 1,000,000 / 2,000,001 / 1,999 | 892.5 ms | 852.1 ms | 86.8 / 86.8 MiB |
| Raft 337K | 337,069 / 1,950,310 / 32 | 2,055.3 ms | 2,094.2 ms | 45.7 / 45.7 MiB |

FlashProtocol is **2.04×** faster end to end. In the instrumented phase comparison, fairness preparation fell from **1,351.1 ms to 407.4 ms (3.32×)**. The full three-engine benchmark and native-only follow-up matched verdicts and counts. Raft wall time varied in both directions across runs. The final paired run was 1.9% slower in wall time with median process CPU time of 2,062.5 → 2,046.9 ms. [Phase timings and safety measurements](docs/conformance.md#10-t6-同机性能)

### Sprint T8 same-host benchmarks

After the verification jobs finished, five alternating pairs against T7 (`f7c03d1`) used the same logical processor, native release builds and no graph preview. All runs returned OK and matched every counter.

| Workload | Distinct / generated / depth | T7 median | T8 median | Wall time saved |
| --- | --- | ---: | ---: | ---: |
| FlashProtocol fair liveness | 22,716 / 91,680 / 21 | 1,259.7 ms | 1,103.6 ms | 12.4% |
| RaftLogScale | 337,069 / 1,950,310 / 32 | 2,451.5 ms | 2,263.2 ms | 7.7% |

The checker reuses validated key positions, compiles state predicates in response properties and caches fingerprints for small scalar functions during safety search. With default OS scheduling, FlashProtocol fell from 1,330.1 to 1,253.3 ms against T6 and from 1,260.2 to 1,196.8 ms against T7. Raft fell from 2,646.2 to 2,201.0 ms and from 2,361.4 to 2,191.8 ms, respectively. The 1M grid was 0.2% and 2.5% slower. Timing varies with host load. [Phase breakdown, additional runs and limits](docs/conformance.md#t8-同机性能)

Run the paired safety and liveness suites with the host scheduler using the following commands.

```sh
python3 demo/benchmark.py --native-only --baseline-bin PATH_TO_PRIOR_BINARY --repeats 5
python3 demo/benchmark_liveness.py --native-only --baseline-bin PATH_TO_PRIOR_BINARY --repeats 5
```

## Supported TLA+ & TLC Features

See [docs/conformance.md](docs/conformance.md) for the complete TLC semantic conformance matrix and known gaps. Highlights include
- **Custom modules and higher-order operators**: `EXTENDS` loads sibling or supplied modules transitively and preserves `LOCAL` scope. Finite models can use named operator arguments, `LAMBDA`, `SortSeq`, recursive finite function definitions, and additional bag operators.
- **CommunityModules extensions** in T13 include `ReduceSet`, `MapThenSumSet` and `FlattenSet`. Edit sequences with `InsertAt`, `RemoveAt` and `ReplaceAll`, search with `SelectLastInSeq` and `SelectLastInSubSeq`, or enumerate `Suffixes` and contiguous `SubSeqs`. Functions supports `Inverse`, `AntiFunction`, `Injection`, `Surjection`, `Bijection`, `ExistsInjection`, `ExistsSurjection` and `ExistsBijection`. [Definitions and bounds](docs/conformance.md#t13) · [Equivalence tests](t13_extensions_test.mbt)
- **Higher-order folds** in `Folds`, `FiniteSetsExt`, `Functions` and `SequencesExt`. Pass a named operator, a local definition or a capturing `LAMBDA` to `FoldSet`, `FoldFunction`, `FoldFunctionOnSet`, `MapThenFoldSet`, `FoldSeq`, `FoldLeft`, `FoldRight` or `Quantify`. For example, `FoldLeft(LAMBDA a,x: 10*a+x, 0, <<1,2,3>>)` evaluates to 123. The pinned definitions use `kSubset(k,S)` and `SelectInSubSeq(seq,from,to,P)`. The convenience forms `Ksubsets(S,k)` and `SelectInSubSeq(seq,P)` are also available. The latter searches the whole sequence like `SelectInSeq`, returning a one-based index or zero. Other additions include `ReplaceAt`, `Remove` and `SetToSeqs`. [Ordering and enumeration limits](docs/conformance.md#t12)
- **Community extension operators** in `SequencesExt`, `FiniteSetsExt`, `Functions` and `Relation`, including `BoundedSeq`, `LongestCommonPrefix`, `Min`, `Max`, `Range` and finite relation closure. Supplied module sources can extend or replace the built-in subset.
- **TLC state and action constraints and views**: `CONSTRAINT(S)` and `ACTION_CONSTRAINT(S)` restrict explored states and edges. `VIEW` projects the fingerprint while keeping concrete search values. `ALIAS` projects counterexample and debugger display fields. `POSTCONDITION` runs after a completed successful search and can read final counters through `TLCGet`.
- **`INSTANCE ModName [WITH ...]` & Refinement Mapping (`instance.mbt`, `v0.4.1`)**: Named (`TC == INSTANCE TCommit WITH rmState <- rmState`), unnamed, and parameterized module instantiation with same-file multi-module parsing, sibling `.tla` CLI auto-loading, capture-avoiding substitution with `Prime` distribution, and `[][Action]_vars` step-refinement verification (`TwoPhaseRefinement`).
- **General LTL via GPVW Generalized Büchi Automaton (`buchi.mbt`, `v0.4.1`)**: Arbitrary nested propositional LTL (`[]`, `<>`, `~>`, `/\`, `\/`, `=>`, `~`) compiled to NNF and on-the-fly GPVW GBA product graph with Emerson-Lei fair SCC pruning and shortest fair lasso reconstruction (`ComplexLtlNested`, `ComplexLtlBuggy`).
- **Action predicates and fairness inside temporal formulas**. The Büchi product evaluates state predicates at vertices and action predicates on each outgoing transition. It supports primed predicates, `[Action]_vars`, `<<Action>>_vars`, and composed WF/SF obligations inside finite temporal properties and refinement formulas.
- **Finite action composition**. The left action enumerates intermediate states, and the right action reads each intermediate state as its current state. Model checking, debugging and ITF replay share the action solver. Java TLC v1.7.4 rejects \\cdot directly. The differential suite uses an equivalent finite relation for Java and the original MCCRDT source for moon-tla. [T7 conformance and limits](docs/conformance.md#11-t7-action-temporal-formulas-and-fairness)
- **Compile-Time `VarSlot` Direct Addressing & Zero-Copy Lexical Chains (`eval.mbt`, `checker.mbt`, `v0.3.0–0.4.1`)**: Direct array slot resolution for state/primed variables, startup constant pre-evaluation, and persistent `LocalEnv`/`LocalOps` cons-lists.
- **Symmetry reduction** in [symmetry.mbt](symmetry.mbt) searches for the lexicographically least state under independent model-value permutations. It prunes partial assignments using lower bounds and exact swaps that preserve the state. The checker rejects overlapping groups, more than 16 active values or over 200,000 search nodes per state. `PROPERTY` keeps the concrete graph. [Tests and measurements](docs/conformance.md#t14)
- **Per-Action `WF_v(A)` / `SF_v(A)` Emerson-Lei SCC Liveness (`liveness.mbt`)**: Top-level and quantified fairness (`\A p \in S : WF_v(Act(p))` / `SF_v(Act(p))`), `[]<>Q`, `<>[]P`, `[](P => <>[]Q)`, `<>[]P => []<>Q`, and Prefix/Cycle Lasso trace highlighting.
- **`RECURSIVE` Operator Declarations & `EXTENDS Bags`**: Standard `RECURSIVE Op(_, _)` and `Bags` multiset primitives.

- **Parser (`lexer.mbt`, `parser.mbt`, `cfg.mbt`)**:
  - Module headers/footers (`---- MODULE Name ----` / `====`), `EXTENDS`, `CONSTANTS`, `VARIABLES`, `ASSUME`, `LOCAL`, line comments `\*`, nested block comments `(* ... *)`.
  - Indentation-sensitive vertical conjunction (`/\\`) and disjunction (`\\/`) bullet lists.
  - Full expression & action syntax: operator definitions, `LET ... IN`, `IF ... THEN ... ELSE`, `CASE ... [] ... [] OTHER -> ...`, `\A` / `\E` / `CHOOSE` (including multi-variable and `<<x, y>>` tuple patterns), sets (`{...}`, `{x \in S : P}`, `{e : x \in S}`, `SUBSET`, `UNION`, `a..b`, `\cup`, `\cap`, `\`, `\X`), functions & records (`[x \in S |-> e]`, `[S -> T]`, `[a |-> 1]`, `[a : S]`, `DOMAIN`, chained `[f EXCEPT ![k].field = @ + 1]`), tuples/sequences (`<<...>>`, `\o`), primes `x'`, `UNCHANGED`, `ENABLED`, `[Next]_vars`, `WF_vars(Next)`, `SF_vars(Next)`.
  - Standard `.cfg` directives: `SPECIFICATION`, `INIT`, `NEXT`, `INVARIANT`/`INVARIANTS`, `PROPERTY`/`PROPERTIES`, `CONSTANT`/`CONSTANTS` (scalars, model values, sets, `<-` overrides), `CONSTRAINT(S)`, `ACTION_CONSTRAINT(S)`, `VIEW`, `ALIAS`, `POSTCONDITION`, `SYMMETRY`, `CHECK_DEADLOCK`.
- **Evaluator & Standard Modules (`value.mbt`, `eval.mbt`)**:
  - Total-order canonical `TlaVal` with unique normal forms (functions with domain `1..n` unified with sequences/tuples; records unified with string-keyed functions) and 128-bit state fingerprinting.
  - Built-in semantics for `Naturals`, `Integers` (floor/Euclidean `\div` and `%`), `Sequences` (`Len`, `Head`, `Tail`, `Append`, `SubSeq`, `SelectSeq`, `Seq`), `FiniteSets` (`Cardinality`, `IsFiniteSet`), and `TLC` (`:>`, `@@`, `Print`, `PrintT`, `Assert`, `ToString`).
  - Symbolic membership checks for infinite/large domains (`Nat`, `Int`, `STRING`, `BOOLEAN`, `[S -> T]`, `[a : S]`, `SUBSET S`, `Seq(S)`).
- **Model Checker & Liveness (`checker.mbt`, `liveness.mbt`)**:
  - Nondeterministic `Init` / `Next` constraint solver with deferred conjunct resolution and automatic top-level action name attribution.
  - Exact BFS exploration guaranteeing shortest safety/deadlock counterexample traces and TLC-aligned diameter computation.
  - Tarjan strongly connected component (SCC) cycle detection for temporal properties (`[]P`, `<>P`, `P ~> Q`, `[](P => <>Q)`) with lasso counterexample reconstruction.
- **Visualization & Reporting (`viz.mbt`, `report.mbt`)**:
  - Native SVG counterexample sequence timelines (`render_trace_svg`) with per-step variable diffs and lasso loop-back arcs.
  - Layered BFS state-space graph SVGs (`render_state_graph_svg`) with hover state snapshots.
  - Plain-text (TLC-style), Markdown, and structured JSON reports.

## Library Usage (MoonBit)

Version 0.11.0 is available on [Mooncakes](https://mooncakes.io/docs/Sam-Hui-dot/moon-tla). The [0.11.0 发版回执](docs/release-verification.json) records the ZIP checksum and test results for all four targets. Run `moon add Sam-Hui-dot/moon-tla@0.11.0` or add the following import to `moon.mod`.

```moonbit
import {
  "Sam-Hui-dot/moon-tla@0.11.0",
}
```

Check a specification programmatically and render SVG / Markdown diagnostics:

```moonbit
fn main raise {
  let tla =
    #|---- MODULE Counter ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|Init == x = 0
    #|Step == x < 5 /\ x' = x + 1
    #|Next == Step
    #|Bound == x < 3
    #|====
  let cfg = "INIT Init\nNEXT Next\nINVARIANT Bound"
  let result = @moon-tla.check_spec_sources(tla, cfg)
  println(@moon-tla.render_result_text(result))
  let svg = @moon-tla.render_trace_svg(result)
  println("SVG length: \{svg.length()}")
}
```

## Interactive Debugger

Select **Interactive Debugger** in the studio and choose an initial state. Each enabled choice shows its action name and variable changes. **Back** and **Trace step** move through the recorded path. Taking an action from an earlier state replaces the later path. Invariant results reflect the current cursor. **Export trace SVG** previews and downloads the path through that cursor. Enable **PlusCal** before starting a session on raw PlusCal.

The library constructor `simulation_from_sources(tla, cfg, pluscal=true)` translates PlusCal and prepares an inspectable session. Omit `pluscal` for TLA+. `init_states` and `next_steps` enumerate concrete choices, and `eval_in_state` and `check_invariants_in_state` accept state values in declaration order. `select_initial`, `advance` and `jump` use zero-based indexes. Call `back`, `trace`, or `trace_svg` to navigate or export the current path.

The `step` CLI uses one-based choice indexes. Its `enabled` array in JSON lists the indexes for the next `--choose`.

```bash
moon-tla step demo/specs/RaftElection.tla --cfg demo/specs/RaftElection.cfg \
  --initial 1 --choose 1 --format json
moon-tla simulate demo/specs/RaftElection.tla --cfg demo/specs/RaftElection.cfg \
  --seed 42 --steps 10 --format svg --out trace.svg
```

## Seeded safety simulation

In Studio select **Simulate**, set **Traces**, **Depth** (transitions) and **Seed**, then press **Ctrl+Enter**. The 24-RM example has at least 3²⁴ local-state combinations before the transaction manager decides. At seed 42 the timeline marks `TMCommit` at state 17. Only r17 and r21 have acknowledged. At state 18, r22 has committed and r3 has aborted. Check the **Action Coverage** tab, click **Replay trace** to revalidate the current path, or **Download ITF** to keep it. A clean sample displays **SAMPLED**. Run the model checker to cover all reachable states of a tractable finite model.

```js
const sample = MoonTla.simulateSpec(tla, cfg, {
  traces: 50, maxDepth: 64, seed: 42, pluscal: false, coverage: true
});
if (sample.ok) {
  const { seed, traces_run, sampled_states, distinct_states, longest_depth } = sample.result;
  const replay = MoonTla.replayTrace(tla, cfg, sample.trace_itf);
}
```

Omit `checkDeadlock` to respect the configuration. The API also accepts `max_depth` and `check_deadlock`. The result includes the verdict, trace and optional coverage. The response carries `diagnosis`, `trace_svg`, `trace_itf` (JSON string), text and Markdown reports. With `pluscal: true` it includes the translated source and maps coverage back to labels. Sampling produces a timeline without constructing a state-space graph.

Version 0.11.0 includes the T12–T20 verification work, including the [T17 liveness, fairness and counterexample-loop matrix](docs/conformance.md#t17) and [T18 local/parameterized module instances & built-in operator arguments](docs/conformance.md#t18). From the repository root, build the CLI below or run `moon run --target native cmd/main -- simulate ...`. The Node.js CLI uses `process.getBuiltinModule` (tested on Node 24). Both WebAssembly targets use MoonBit's runner.

```bash
moon-tla simulate demo/specs/TwoPhaseBuggy.tla --cfg demo/specs/TwoPhaseBuggyLarge.cfg \
  --traces 50 --depth 64 --seed 42 --coverage --format json --itf-out bug.itf.json --exit-zero
moon-tla replay demo/specs/TwoPhaseBuggy.tla --cfg demo/specs/TwoPhaseBuggyLarge.cfg \
  --trace bug.itf.json --format json
```

With 24 resource managers the first path reaches a split decision after 17 transitions. The manager committed after just two acknowledgements. Replay with the original invariant reports `TCConsistent` at zero-based index 17 and exits 1. [The regression](demo/test_t12.py) also validates every transition with that invariant removed.

Call `simulate_from_sources(source, cfg, options=simulation_options(traces=50, max_depth=64, seed=42, coverage=true))` or `simulate_spec(module_, config, options~)`. The return value contains `seed`, `traces_run` and a standard `result` for diagnosis, SVG and ITF export. CLI JSON exposes the check fields directly alongside `seed`, `traces_run`, `max_depth` and `diagnosis`. Use `--no-deadlock` to override the model setting. A violation or deadlock exits 1 unless `--exit-zero` is set.

The default is one trace, 20 transitions and seed 1. `--steps` remains an alias for `--depth`. The sampler chooses among admissible initial states and concrete Next choices with a single reproducible xorshift32 stream. It retains the first failure or the last sample. Coverage counts sampled choices across all traces. An unvisited branch may still be reachable. A clean run gives bounded safety evidence only. It skips temporal properties, fairness, symmetry reduction, VIEW and postconditions. The seed stream is specific to moon-tla, and a sampled witness can be longer than a BFS counterexample.

## CLI Usage

Build the native CLI:

```bash
moon build --target native --release cmd/main
```

### PlusCal

`translate` emits a complete TLA+ module to stdout or `--out`. It inserts or replaces the `BEGIN TRANSLATION` / `END TRANSLATION` region. Pass the input path as `--out` to rewrite it in place. `check --pluscal` translates in memory and uses `Spec` by default unless the configuration selects another specification or supplies `INIT` / `NEXT`.

```bash
moon-tla translate demo/specs/upstream/QueensPluscal/QueensPluscal.tla --out QueensPluscal.tla
moon-tla check demo/specs/upstream/QueensPluscal/QueensPluscal.tla --pluscal \
  --cfg demo/specs/upstream/QueensPluscal/QueensPluscal.cfg
```

In MoonBit, call `translate_pluscal(source)` or `check_pluscal_spec(source, cfg)`. In the browser studio, choose a PlusCal preset or enable **PlusCal**, then select **Translate and Check**. **Generated TLA+** shows the complete translated module, and the timeline and state graph tabs display the check results. If translation succeeds but checking fails, `MoonTla.checkPlusCal` returns `ok: false`, the error and `translated_tla`. The generated module remains available for inspection.

The compiler supports C- and P-syntax, scalar and set processes, process-local state, weak and strong fairness, nondeterministic initialization, branch and loop statements, parallel updates, macros, and procedure stacks. Translation errors report the source line and column. [Supported constructs and boundaries](docs/conformance.md#2-当前边界)

Run model checking and export reports or SVGs:

```bash
# Terminal summary + shortest counterexample trace
./_build/native/release/build/cmd/main/main check demo/specs/RaftSplitBrainBuggy.tla \
  --cfg demo/specs/RaftSplitBrainBuggy.cfg

# Export native SVG counterexample timeline
./_build/native/release/build/cmd/main/main check demo/specs/RaftSplitBrainBuggy.tla \
  --cfg demo/specs/RaftSplitBrainBuggy.cfg \
  --format trace-svg --out trace.svg --exit-zero

# Export layered BFS state-space graph SVG
./_build/native/release/build/cmd/main/main check demo/specs/TwoPhaseBuggy.tla \
  --cfg demo/specs/TwoPhaseBuggy.cfg \
  --format graph-svg --out graph.svg --exit-zero

# Evaluate a standalone TLA+ expression
./_build/native/release/build/cmd/main/main eval "(-1) % 3"
```

## Development & Verification

```bash
# Format check + 4-target verification
moon fmt --check
for t in wasm wasm-gc js native; do
  moon check --target "$t" --deny-warn
  moon test --target "$t" --deny-warn
done

# Build and V8 smoke-test the zero-upload browser studio
python3 demo/build_web.py

# Check the CommunityModules reference and sampled 24-RM counterexample
python3 demo/test_t12.py

# Compare the 615 TLA+ and 61 freshly translated PlusCal configurations
python3 demo/test_oracle.py
python3 demo/test_receipt.py
python3 -u demo/verify_tlc.py
python3 -u demo/verify_diagnostics.py
python3 -u demo/verify_hot_graphs.py
python3 -u demo/verify_fuzz_tlc.py
python3 demo/benchmark_matrix.py
```

Use Node.js and an installed Microsoft Edge for the headless Studio regression. The script starts and stops its own loopback HTTP server. It exercises Model Checker, Simulate and Interactive Debugger, checks the T15/T16 diagnostics, and verifies source jumps, downloads and Trace Replay. Install the Playwright package locally if needed. Pillow 10.1 or newer is required to regenerate the GIF.

```bash
python3 demo/build_web.py
npm install --prefix demo/out/playwright --no-save playwright@1.66.0
node demo/studio_browser.js

# Regenerate docs/demo.gif after building the Studio
python3 demo/make_demo_gif.py
```

## Current Scope

- `--max-states` (default 200,000) limits complete `Init` candidates before deduplication and distinct states during BFS. `Init` streams branches and selected finite product domains. Predicates that reject candidates can still require scanning the domain, and expressions outside those streaming paths can still materialize finite sets.
- The checker uses single-worker in-memory BFS. Pure safety search retains the frontier and graph prefix, then replays predecessor choices to reconstruct the shortest counterexample. Temporal graph checks retain concrete states and edges. The differential suite uses one TLC worker. T22 industrial and liveness measurements also use four.
- The German refinement runs compare concrete graphs without symmetry. Six bounded MCParReach models check Inv and Termination. Six more check Inv and the original Refines property, including weak fairness. Four EWD840 models also check TDSpec. All ten refinement graphs match Java TLC. [Models and bounds](demo/specs/upstream/README.md#t11-refinement) · [ENABLED limits](docs/conformance.md#t11-refinement)
- The checker has limited proof-script parsing and excludes temporal quantification. TLA+ expressions in a generated module are subject to the checker's existing evaluation limits. [Conformance matrix](docs/conformance.md)

## License

Apache-2.0

## License & Third-Party Notices

- Project license: [Apache-2.0](LICENSE)
- Adapted TLA+ example specifications (`demo/specs/`): derived from [`tlaplus/Examples`](https://github.com/tlaplus/Examples) under the MIT License — see [demo/specs/LICENSE](demo/specs/LICENSE).
- Compiled browser bundle (`docs/moon-tla.js`) & `moonbitlang/core` Apache-2.0 `4(d) notices: see [NOTICE](NOTICE), [docs/NOTICE](docs/NOTICE), and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
