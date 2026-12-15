# moon-tla 0.7.0 · 12 月验收评审导览

**489/489 = 436 TLA+ + 53 PlusCal**，其中 144 组 TLA+ 完整状态图匹配。0.7.0 已在 Mooncakes 正式发布，包含 [T12 高阶折叠与轨迹仿真](conformance.md#t12) 和 [T13 浏览器确定性仿真与社区库扩展](conformance.md#t13)。[GitHub Actions CI](https://github.com/Sam-Hui-dot/moon-tla/actions/workflows/ci.yml) · [GitHub Pages Studio](https://sam-hui-dot.github.io/moon-tla/)

## 第 1 分钟 · 看一次双重投票

在 [Web Studio](https://sam-hui-dot.github.io/moon-tla/) 选择 **Raft Leader Election (Safe)**，确认 **PASS**，点击 **Inject Bug**。在 SVG 上定位 **3 → 4** 的 `GrantVote(n1, n2)`。第 1 任期内，n1 已投给自己，又改投 n2，最终两人都获得多数票，违反 `ElectionSafety`。点 **Switch to Safe** 再看判定。

[T10 动态类型因果反例诊断](conformance.md#t10-反例因果诊断) 从轨迹中的带类型值提取证据，还能定位两阶段提交过早和进程饥饿。未识别的模式仅展示摘要和原轨迹。[三组对照与修复条件](../README.md#diagnose-three-protocol-failures)

[纯 MoonBit 根库](../moon.pkg) 只导入标准库，第三方依赖为零。[CLI](../cmd/main/moon.pkg) 另用 `moonbitlang/async`。PlusCal 经翻译进入同一条 TLA+ 解析、配置、求值和检验管线。安全检查以 128 位指纹去重，BFS 恢复最短反例。LTL 活性检查用广义 Büchi 自动机和公平性分析找回环。浏览器本地运行，支持 Action Coverage 源码定位、Linter、单步调试、ITF 导出与 [Trace Replay](conformance.md#8-itf-json-与轨迹验真)。

## 第 2 分钟 · 对照结果与计量口径

| 核验项 | 可复核结果 |
| --- | --- |
| [Java TLC v1.7.4](../demo/verify_tlc.py) 单 worker | 436/436 组判定、唯一态、生成态和深度一致。含 405 组上游配置，MCCRDT 有 1 组使用有限等价 Java 参考关系。 |
| [官方 `pcal.trans` 现场翻译](conformance.md#3-pluscal-端到端对拍) | 11 个算法，53/53 组四路判定一致。上游预译、官方新译、MoonBit 新译均交给 TLC，MoonBit 新译也交给本机引擎。 |
| [完整图清单](../demo/oracle_cases.json) | 144/144 组逐项比较状态赋值、初态和有向边。含 [T11 的 10 组精化检查](conformance.md#t11-refinement)，其中 EWD840 的 N=4 有 1,566 个状态、1,024 个初态和 9,928 条边。 |
| [CI 双分片](conformance.md#ci-分片) | 两片各跑 218 组 TLA+，另跑 27 和 26 组 PlusCal，合计 245 + 244。每片含 72 组完整图，不另计入总数。 |
| [Studio 烟测](../demo/build_web.py) | CI 独立构建 JS，在 Node.js 中逐项检查 23 个预设（22 个模型检验、1 个仿真），覆盖 SVG、三类因果诊断、Action Coverage 与 ITF 回放。 |

483 组的搜索计数和见证指标完全一致。[其余 6 组](../demo/verify_tlc.py) 判定一致，其中 5 组允许不同的有效回环，N-Queens 的 `NoSolutions` 搜索前缀不同，四路均找到 5 状态最短反例。

### T13 · 在 Studio 复现 24 个资源管理器的违例

选择 **[Simulate] Two-Phase Commit (24 RMs, Early Commit)**，预设会自动用 50 条轨迹、深度 64、seed 42 运行。点击 **Root** 跳到高亮的 `TMCommit`，展开查看变量变化。**Action Coverage** 展示采到的动作，**Replay trace** 直接用当前规约验真，**Download ITF** 可保存这条反例。回放在索引 17 报告 `TCConsistent` 失败。修改参数后按 **Ctrl+Enter** 重跑，`SAMPLED` 只表示采样内未见违例。

[本轮新增 48 组上游对拍](../demo/specs/upstream/README.md#t13-additions) 覆盖分配器精化、并发屏障、FLASH 活性、投票共识、Multi-Paxos 等。20 组核对了完整图。另有 [18 个社区算子的等价与边界测试](../t13_extensions_test.mbt)，独立于对拍总数。

在源码根目录运行以下命令。24 个资源管理器中，只有两个确认准备就绪，事务管理器就发出了提交消息。第 1 条轨迹在第 17 次转移出现提交与中止并存。JSON 的 `diagnosis.root_step` 指向第 17 个状态的提前提交，违例出现在第 18 个状态。

```bash
moon run --target native cmd/main -- simulate demo/specs/TwoPhaseBuggy.tla \
  --cfg demo/specs/TwoPhaseBuggyLarge.cfg --traces 50 --depth 64 --seed 42 \
  --coverage --format json --itf-out bug.itf.json --exit-zero
```

[专项回归](../demo/test_t12.py) 用原配置复现末态违例，再保留类型不变量复验整条路径。它还将高阶折叠与固定的 CommunityModules 原文交给 Java TLC 对照。专项测试独立于 489 组对拍。仿真通过只能说明采样范围内未发现错误。

### 大状态空间安全 BFS

[同机 T4 历史基准](conformance.md#5-大状态空间检验)，Windows 11、Core Ultra 9 275HX。每格为 5 次独立进程的墙钟耗时中位数（含启动）和峰值工作集中位数。native 关闭图预览，Java 使用单 worker。

| 负载 | 唯一态 / 生成态 | moon-tla native（T4） | Java TLC v1.7.4 |
| --- | ---: | ---: | ---: |
| Grid 1000 × 1000 | 1,000,000 / 2,000,001 | 758.5 ms / 86.9 MiB | 1,500.8 ms / 492.8 MiB |
| RaftLogScale（4 任期、5 条目） | 337,069 / 1,950,310 | 2,032.3 ms / 45.7 MiB | 4,195.5 ms / 1,302.7 MiB |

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
python3 -u demo/verify_fuzz_tlc.py --expressions 108 --machines 36
python3 -u demo/verify_diagnostics.py
python3 demo/build_web.py  # 另需 Node.js
```

在 `demo/out/` 查看 `tlc-oracle-summary.md` 和 `pcal-oracle-summary.md`。单跑现场翻译可加 `--pluscal-only`。去掉 [确定性差分](conformance.md#6-确定性差分-harness) 的两个数量参数可跑默认档。

**边界**　单线程内存搜索面向有限可枚举模型，采用 64 位整数并假定状态指纹无碰撞。未覆盖时序量化 `\AA`、`\EE`、一般证明检查和官方翻译器全部选项。ITF 回放只验证给定执行的安全语义。详见[支持范围与非目标](conformance.md#2-当前边界)和 [ENABLED 无法判定的情形](conformance.md#enabled-的边界)。

**包与合规**　[Mooncakes 已发布版本](https://mooncakes.io/docs/Sam-Hui-dot/moon-tla) · [0.7.0 发版回执](release-verification.json) · [0.7.0 模块清单](../moon.mod) · [LICENSE](../LICENSE) · [NOTICE](../NOTICE) · [Studio LICENSE](LICENSE) · [Studio NOTICE](NOTICE) · [第三方声明](../THIRD_PARTY_NOTICES.md) · [示例许可](../demo/specs/LICENSE)
