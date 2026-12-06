# MoonBit 作为后端 / 前端 / 股票数据分析语言的评估报告

> 实验日期：2026-12-05 · 机器：Arch Linux x86_64，16 核，32GB 内存
> 工具链：`moon 0.1.20261126` / `moonc v1.0.0-rc1 (2026-11-26)` · 对照：Node 22.12.0、Python 3.14.7（pandas / numpy / aiohttp 3.14）
> 原则：所有工具安装在项目目录内，**未修改任何系统配置**（见 §2、§10）。

---

## 0. TL;DR

| 场景 | 结论（本次实测） |
|---|---|
| **后端 HTTP 服务** | 性能与模型 ≈ Node.js：单线程事件循环，50 并发 ~124k RPS（Node ~111k，aiohttp ~47k），p99 更低，**峰值 RSS 2.8MB vs Node 90MB**；可编译为只依赖 libc/libm 的 1.3MB 原生二进制 |
| **前端** | 官方推荐的 Elm 风格框架 rabbita + warren 可用：自选股小应用 **20.5KB gzip**，热更新 ~0.25s，Chromium 中行为正确；但框架很年轻，模板锁定的旧版本在 RC 工具链下**编译失败**，需手动升级 |
| **股票数据分析** | 200 万行分钟 K 线：指标 + 回测计算 **187ms（numpy/pandas 313ms）**，含读文件/解析的整个进程 0.33s（Python 1.5s）；可绑定 DuckDB（2M 行聚合 ~95ms，多线程）；同一份代码跑在 wasm-gc/JS 后端慢 2.7～3.2× |
| **主要短板** | **单线程**；**1.0 尚未 GA**（目标 2027-02-18），`core/async`/`core/archive` 仍可能变；生态包与 RC 工具链存在兼容断裂；标准库细节（float 格式化、错误处理、字面量语法）仍显粗糙 |

**建议**：小而快的服务、Wasm 场景、单文件分发的数据工具可以现在就用；核心业务系统建议等 1.0 正式版（2027-02）之后再评估。详细优劣见 §7。

---

## 1. 背景调研（官方信息）

- **版本状态**：最新稳定版 v0.10.19（2026-11-05）；2026-11-26 发布 **1.0 RC**，官方称编译器已冻结只修 bug，正式版目标 **2027-02-18**，核心库除 `moonbitlang/core/async`、`moonbitlang/core/archive` 外已稳定。来源：[1.0 RC 博客](https://www.moonbitlang.com/blog/moonbit-1-0-rc)
- **后端**：两个一级后端（Native、Wasm）+ 面向浏览器的 JS 后端；另有实验性 LLVM 后端。新的 Native 后端 2026-06 起在 macOS/AArch64 直接输出目标文件，2026-07 起支持 x86-64 Linux 与 Windows；**release 构建仍走生成 C 再由 gcc/clang 编译**。来源：[Native build configuration](https://moonbitlang.github.io/moon/native.html)
- **并发模型**：单线程 async（`core/async`：fs / socket / http / tls / websocket / process 等）。官方把**多线程**列为 1.0 之后的三项优先事项之一（另两项：文档与书籍、形式化验证 `moon prove`）。
- **内存管理**：GC 语言；Wasm / C 后端为引用计数，wasm-gc 与 JS 交给宿主 GC；引用环回收为实验特性（`MOON_COLLECT_REF_CYCLE=1`，默认关）。
- **生态**：mooncakes.io 约 3.6 万个包（官方口径），但其中大量为 2026 年 hackathon 产物；数据库驱动集中在社区组织 `moonbitstack`（moondb / moonorm / moonpostgres / moonmysql / moonsqlite / moonredis）；数据分析相关有 `moonbitlang/x/decimal`（精确小数）、`ihb2032/MoonFrame`（DataFrame + Parquet）、`mizchi/parquet`、`mizchi/duckdb`（DuckDB 绑定）；前端框架 `moonbit-community/rabbita`（曾名 Rabbit-TEA），mooncakes.io 与 moonbitlang.com 官网即用它构建。
- **代码风格**：受 OCaml / Rust / Swift / ReScript 影响；ADT + 模式匹配、trait、无 null（`Option`）、`raise` 错误、`///|` 块结构、后缀方法调用。

---

## 2. 环境搭建（不碰系统配置）

官方安装脚本 `https://cli.moonbitlang.com/install/unix.sh` 默认会：安装到 `~/.moon`、把 tarball 写到 `$HOME/moonbit.tar.gz`、向 `~/.bashrc`/`~/.zshrc` 追加 `PATH`。本实验**手动复刻脚本步骤**，全部落在项目目录：

```bash
# 在项目根目录执行；等价于官方脚本，但 MOON_HOME 指向项目内，且不改 rc 文件
export MOON_HOME="$PWD/.moon"
mkdir -p "$MOON_HOME/lib"
curl -fsSL -o $MOON_HOME/moonbit.tar.gz https://cli.moonbitlang.com/binaries/latest/moonbit-linux-x86_64.tar.gz
tar xf $MOON_HOME/moonbit.tar.gz -C $MOON_HOME && rm $MOON_HOME/moonbit.tar.gz
ln -sfn moon $MOON_HOME/bin/moonx && chmod +x $MOON_HOME/bin/* $MOON_HOME/bin/internal/tcc
curl -fsSL -o $MOON_HOME/lib/core.tar.gz https://cli.moonbitlang.com/cores/core-latest.tar.gz
tar xf $MOON_HOME/lib/core.tar.gz -C $MOON_HOME/lib && rm $MOON_HOME/lib/core.tar.gz
PATH=$MOON_HOME/bin:$PATH moon -C $MOON_HOME/lib/core bundle --warn-list -a --all
PATH=$MOON_HOME/bin:$PATH moon -C $MOON_HOME/lib/core bundle --warn-list -a --target wasm-gc --quiet
```

其他本地工具：Node 22.12.0 解压到 `./.node`（后端对照基线 + 前端构建/运行）；DuckDB 1.4.4 解压到 `./.tools/duckdb`（构建时由 `./.tools/cc-duckdb.sh` 注入 `-I/-L/-Wl,-rpath`，包配置只写 `-lduckdb`；不 `ldconfig`）；uv 缓存指向 `./.uvcache`（`UV_CACHE_DIR`）；Rust 压测客户端由系统已有 cargo 构建。

每次实验前 `source env.sh`（会话级环境变量）：

```bash
# env.sh 基于自身所在目录计算路径，可在任意工作目录下 source
_MB_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" && pwd)"
export MOON_HOME="$_MB_ROOT/.moon"
export PATH="$_MB_ROOT/.moon/bin:$_MB_ROOT/.node/bin:$PATH"
export UV_CACHE_DIR="$_MB_ROOT/.uvcache"
export UV_PYTHON_DOWNLOADS=never
unset _MB_ROOT
```

安装耗时 ~27s，工具链占 121MB（含后续 `moon install` 的 warren 后为 234MB）。

---

## 3. 实验一：后端 HTTP 服务

**代码**：`bench-server/`（MoonBit，`moonbitlang/core/async` 的 `@http.Server`）、`bench-server/baselines/server.mjs`（Node 内置 http）、`bench-server/baselines/server.py`（aiohttp）、`bench-server/baselines/loadgen/`（Rust std 实现的 50 线程 keep-alive 压测客户端，支持 chunked 解析）、脚本 `bench-server/run_bench.sh`。

三条路由：`/`（文本）、`/json`（结构体序列化）、`/fib/30`（CPU 型）。所有服务行为等价。

### 3.1 结果（50 并发长连接，每项 6s × 2 轮，预热 1s）

| | `GET /` 文本 | `GET /json` | `GET /fib/30` | p99 延迟 | 峰值 RSS |
|---|---|---|---|---|---|
| **MoonBit native release** | 125.7k / 123.2k RPS | 117.6k / 118.5k | 124.2k / 122.6k | 0.41～0.45 ms | **2.8 MB** |
| Node 22.12 内置 http | 112.1k / 110.6k | 108.1k / 110.3k | 108.3k / 103.3k | 0.55～0.66 ms | 90 MB |
| Python 3.14 aiohttp 3.14 | 47.9k / 45.7k | 41.2k / 38.8k | 40.0k / 40.3k | 1.1～1.37 ms | 88 MB |

单连接 / 8 连接（`GET /`）：

| | 1 连接 | 8 连接 |
|---|---|---|
| MoonBit | 83.8k RPS，p50 11µs | 129k RPS，p50 62µs |
| Node | 81.3k RPS，p50 11µs | 115k RPS，p50 59µs |
| aiohttp | 36.5k RPS，p50 26µs | 41.6k RPS，p50 192µs |

200 并发压 4s 期间的进程 CPU：MoonBit **100%**，Node 102% —— 两者都只能用满 **1 个核**（16 核机器）。

### 3.2 构建数据

| 项 | 数值 |
|---|---|
| 冷构建 release（首次需把 core 经 C 编译） | 9.6s |
| 增量 release | 1.3s |
| 增量 debug | 0.6～0.75s |
| 二进制 | 1.28MB，`ldd` 仅 libc / libm |
| Hello World 产物 | native 冷构建 0.9s；JS 105 字节；wasm-gc 730 字节 |

### 3.3 开发体验与踩坑（均为本次实际遇到）

- handler 内 `raise` 的错误**默认直接断开连接**而不是返回 500：`/fib/abc` 解析失败时客户端收到空响应，需自己 `try?` / `try-catch`。
- 回应用 `Transfer-Encoding: chunked`；Node 若先 `writeHead` 再 `end` 也会 chunked（第一版压测客户端只认 Content-Length，Node 数据作废，重写后才有上表数据）。
- 传给 `run_forever` 的回调要显式标注参数类型（`@http.RequestHeader`, `@http.ServerConnection`），或用 `(a, b) => {}` 箭头语法；`fn(a, b) {}` 会触发"async 效果推断已弃用"警告。
- `send_response(...)` 返回 `Unit`，不能链式 `.end_response()`，要用管道语法 `conn..send_response(404, "Not Found").end_response()`。
- 核心包需在**每个包的 `moon.pkg`** 里 `import`（不是 `moon.mod`）；`moon.mod` 的 `import` 只接受带版本的注册表依赖。
- 1.0 中 `strconv` 已内化：`@string.parse_int64` / `parse_double` 等。
- 绑定地址建议 `reuse_addr=true`，否则进程重启时端口 TIME_WAIT 会报 `Address already in use`。

---

## 4. 实验二：前端（rabbita + warren）

**代码**：`frontend/`。`warren` 通过 `moon install moonbit-community/warren` 安装（源码编译 106 个任务，40s）。

### 4.1 流程与结果

1. `warren new frontend` 生成模板（rabbita@0.15.2）→ `warren build` **失败**：模板目录是 `main/` 而默认入口是 `cmd/browser`，需 `--browser-entry main`；加上后编译失败——依赖的 `moonbitlang/async` 在 RC 核心库下报 `PipeRead has no method _get_internal_buffer`。
2. `moon.mod` 中把 rabbita 升到 **0.18.0** → 构建成功 2.4s，`dist/index.js` 72KB（16.2KB gzip）。
3. 写了一个更接近实际的自选股应用 `frontend/main/main.mbt`：`create_pure_state` 单一状态结构体、`SetFilter` / `Refresh` 两种消息、按代码前缀 / 名称子串过滤的表格、派生的平均涨幅、LCG 模拟刷新、受控 `<input>`。产物 85KB（**20.5KB gzip**）。
4. `warren dev --browser-entry main`：改一行标题后约 **0.25s** 新 bundle 已被服务（含 100ms 轮询粒度）。
5. Playwright + Chromium 实测：初始 5 行、"60" → 2 行、"平安" → 2 行、刷新后 5 个价格全部变化、刷新后输入框值保持、"300" → 1 行；console 0 错误（仅 favicon 404）。

### 4.2 体验

- 优点：Elm 架构（`Val` 响应式 + `cell` / `create_pure_state`），HTML 元素全是带类型参数的函数（`div(class=..., [...])`），`on_click=emit(Msg)` / `on_input=emit.map(f)` 事件即消息，类型约束严格；产物极小；无需 npm 生态即可构建。
- 不足：框架 0.18 很年轻；模板/CLI 默认值不一致；`thead <| tr <| [...]` 这种连续 `<|` 不行（左结合），要写成 `thead([tr([...])])`；核心库没有小数位格式化（自写 `fmt2`）；DOM 绑定仅 JS 后端；keyed 列表需用 `@vector` + `Val::assoc`（本次未用，表格是整体重渲染）。

---

## 5. 实验三：股票数据分析

**数据**：`analysis/gen_data.py` 生成 200 万行合成分钟 K 线（几何随机游走，close 100 → 245），CSV 51MB，数值保留两位小数：`ts,open,high,low,close,volume`。

**代码**：
- `analysis/analyze.py`：pandas 读 CSV + numpy/pandas 向量化（`rolling` / `ewm(adjust=False)` / `sliding_window_view`）。
- `analysis/stock/cmd/main/main.mbt`：MoonBit，手写 CSV 解析（`FixedArray[Double]`，按字节扫描），同样的指标与回测。
- `analysis/stock/cmd/compute/main.mbt`：纯计算版本（程序内 LCG 生成数据），用于跨后端对比。
- `analysis/duck/cmd/main/main.mbt`：`mizchi/duckdb` 绑定跑 SQL。

计算内容（两边语义一致）：log 收益、SMA20/50/200、滚动 std20 与布林 z 值、EMA12/26 → MACD / signal / hist、RSI(14)（Wilder 平滑）、滚动 60 根最高价（朴素 O(n·w) 双重循环，~1.2 亿次比较）、SMA50/200 金叉死叉多头策略回测（信号滞后一根；总收益、CAGR、年化波动、Sharpe、最大回撤、换手次数）。

### 5.1 MoonBit vs Python（读 CSV + 计算）

| | 读文件 | 解析 CSV | 计算 | 进程总耗时 |
|---|---|---|---|---|
| **MoonBit native release** | ~40 ms | ~100 ms | **~187 ms** | **0.33 s** |
| Python pandas/numpy | — | 65 ms（pandas C 解析器） | 313 ms | 1.5 s（含 import） |

- 指标末值一致到 ~1e‑12 相对误差（sma20 245.621、z −1.28596、macd −0.336875、rsi 36.8704、hh60 248.68）。
- 回测因均线相等处的浮点比较差 2 笔交易（12799 vs 12797），总收益 −0.0503 vs −0.0515；Sharpe 0.0584 vs 0.0582；最大回撤 0.6616 一致。
- debug 构建的 MoonBit 慢 ~3.5×（解析 672ms、计算 531ms），**开发循环用 debug，跑数必须 release**。

### 5.2 同一份 MoonBit 源码跨后端（纯计算，200 万行）

| 后端 | 生成数据（ln/exp/cos 密集） | 计算 |
|---|---|---|
| native release | 178 ms | **190 ms** |
| wasm-gc（moon run → V8） | 165～189 ms | 561～637 ms |
| JS（moon run → Node） | 385～400 ms | 515～533 ms |

`moon run --target wasm-gc|js` 开箱即用（本机需 `node` 在 PATH）；文件 IO 在 wasm-gc 后端不可用（`core/async` 不支持 wasm-gc），所以纯计算版本改为内部生成数据。

### 5.3 DuckDB（`mizchi/duckdb@0.6.6`，native）

| SQL | 耗时 |
|---|---|
| 全表 `count/avg/min/max/sum`（`read_csv` 2M 行） | 92～97 ms |
| 按日 `GROUP BY` + `arg_min/arg_max`，取最近 3 天 | 125～126 ms |
| 月度收益（CTE + `lag() OVER` 窗口函数） | 106～116 ms |

DuckDB 内部多线程（进程 user 时间 2.2s / wall 0.35s），是绕开 MoonBit 单线程限制的现实路径。

**接入代价**：依赖包 `src/moon.pkg` 里的 legacy 链接参数（`-L/usr/lib … -lduckdb`）没有被 RC 工具链传递到可执行文件的最终链接命令；系统 `/usr/lib` 还有一个 2024 年的旧 `libduckdb.so`（缺 `duckdb_value_boolean`）。解决：`.tools/cc-duckdb.sh` 是一个 gcc 包装脚本，基于自身位置算出 DuckDB 目录并前置 `-I/-L/-Wl,-rpath`（头文件、链接、运行时查找都指向项目内）；可执行包 `moon.pkg` 只写 `cc-link-flags: "-lduckdb"`；构建时传 `MOON_CC=../../.tools/cc-duckdb.sh MOON_AR="$(command -v ar)"`（设置 `MOON_CC` 后 moon 会去其同目录找 `ar`，需一并指定）。wasm / wasm-gc 目标该库不支持（stub 实现）。

---

## 6. 语言 / 工具链 / 生态踩坑清单（均为 1.0 RC 下实际遇到）

**语法与标准库**
- `1e-10` 不是合法字面量（必须 `1.0e-10`），报错位置和原因都很费解。
- `var` 是保留字；`w - 1..<n` 要写成 `(w - 1)..<n`（范围运算符与 `-` 优先级歧义，编译器会提示）。
- 函数参数不支持 `mut`（`fn f(mut i : Int)` 解析失败），需返回新下标或用 `Ref`。
- `Byte` 没有 `to_int32()`，是 `to_int()`；`Double` 没有 `.cos()`，用 `@math.cos`。
- 没有 printf 风格格式化：`\{x:.2f}` 不可用，小数位要自己写；`Array` 没有 `take`/`join`。
- 第三方错误类型（`DuckDBError`）可能既不实现 `Show` 也不实现 `Debug`，要 `match` 取 payload。
- `@bench.monotonic_clock_end()` 返回**微秒**（不是秒），第一版计时输出差了 1000 倍。

**工具链**
- `moon.pkg.json` 已不被接受，统一为 `moon.pkg` DSL；模板结构为 `cmd/main/`、`moon.mod`、`AGENTS.md`、`.github/workflows/stable_check.yml`。
- `moon build -- <链接参数>` 的透传在当前版本不可用（被当作包过滤器）。
- 设置 `MOON_CC` 时需同时设置 `MOON_AR`（否则去编译器同目录找 `ar`）。
- 偶发：8 次 `moon check` 在报错场景下留下了 ~41MB 的 `core.<pid>`（抽查的一个 `file` 显示来自 `moon check` 进程；时间点分别对应 3 个项目的首次报错构建），简单类型错误与依赖解析失败均未能稳定复现；已删除这些文件。
- `moon install` 从源码编译工具（warren 40s），依赖与工具链版本耦合紧：本次 rabbita 0.15.2 模板与 duckdb 链接配置两处均因 RC 变更失效。
- 好的方面：编译错误定位精确、每条弃用警告都带迁移提示（如 `trim_space` → `trim`，`to_string` → `to_owned`）、`moon fmt` 稳定、`moon check` 增量极快。

---

## 7. 结论：优劣与建议

### 优势（有数据支撑）
1. **原生后端 ≈ Node 吞吐、更低尾延迟、内存小 30 倍**，单二进制分发（1.3MB，仅 libc/libm）。
2. **编译极快**：增量 < 1.5s，前端热更新 0.25s；报错精确且带修复建议。
3. **一份代码多后端**：native / wasm-gc / JS；前端产物 20KB 级 gzip。
4. **类型系统扎实**：ADT + 模式匹配 + 无 null，结构化数据（K 线、消息、JSON 形状）表达自然。
5. **逐行 / 滚动型数值计算快于 numpy 向量化**（187ms vs 313ms），并可借 DuckDB 获得多线程与 SQL。

### 劣势
1. **单线程**：HTTP 与数值计算都只能用 1 核；多线程是官方 1.0 之后的事项。
2. **1.0 未 GA**：编译器冻结但 `core/async` / `core/archive` 仍可能改 API；生态包普遍落后工具链（本次两个依赖在 RC 下失效）。
3. **标准库细节不足**：无 float 格式化、无 `mut` 参数、字面量语法意外、HTTP handler 异常不自动 500。
4. **生态薄弱且分散**：无官方 Web 框架 / ORM / 数据栈；包数量 ≠ 可用性；关键库多为个人维护。
5. **工具链成熟度**：偶发 core dump、`--` 透传失效、legacy 配置静默丢失、模板与 CLI 默认值不一致。
6. **分发与 IDE**：绑定 VS Code 插件 + `moon`；无 Homebrew / crates 分发；安装脚本默认改 rc 文件（本次已绕开）。文档与社区偏中文。

### 适用性判断

| 任务 | 现在是否推荐 | 理由 |
|---|---|---|
| 后端：小型 API / 内部服务 / 边缘与 Wasm 场景 | ✅ 可以 | 性能够、资源省、单文件部署；需自己补中间件、鉴权、DB 层 |
| 后端：核心业务系统 | ⚠️ 观望 | 单线程、1.0 未 GA、生态与工具链仍在变 |
| 前端：轻量应用 / 嵌入式 widget | ✅ 可以 | 产物极小、类型安全、HMR 快；接受年轻框架与手写 glue |
| 前端：大型 SPA | ⚠️ 观望 | 路由 / 状态 / 组件生态远不及 React/Vue 系 |
| 数据分析：计算型脚本、单文件分发的数据工具 | ✅ 可以 | 比 Python 快且免环境；配合 DuckDB 补 SQL 与多线程 |
| 数据分析：探索式分析 / 研究 | ❌ 不推荐 | 没有 Jupyter、pandas 级别的交互与可视化生态，Python 仍是更好的选择 |
| **对 AI coding agent** | 编译器报错 ≈ 修复指令、`.mbti` 接口文件可 grep、模板自带 `AGENTS.md`、增量检查 <1s：本次 4 个程序在首次通过编译后都一次跑通；代价是训练语料里的旧 API 全部失效，每一步都要查接口文件（详见 §8） |

---

## 8. 主观使用感受：MoonBit 对 AI coding agent 意味着什么

> 本节是评价而非测量。依据是本次会话里我（AI 助手）**没有任何 1.0 版本的经验**、只靠工具链与文档从零上手的过程：四个 MoonBit 程序（HTTP 服务、rabbita 应用、指标 + 回测、DuckDB 查询）从空白文件到跑通，各用了 2～5 轮 `moon check` → 修改的循环，合计约 15 轮，每轮增量检查都在 1s 内。

### 8.1 一个值得记录的数据点

四个程序在**首次通过编译后都一次跑通**，没有一个需要运行时调试：

| 程序 | 首次编译通过后的表现 |
|---|---|
| HTTP 服务 | 5 条路由全部正确；`/fib/abc` 解析失败时断开连接是观察到的设计问题，不是逻辑 bug |
| rabbita 自选股 | Playwright 的 7 项交互断言全部通过，0 条 console 错误 |
| 指标 + 回测 | 与 numpy/pandas 的结果一致到 ~1e-12 |
| DuckDB 查询 | 三条 SQL 首次链接成功即正确 |

这当然有程序小的因素，但对比我写 Python 时的典型体验（编译通过只意味着语法通过，类型、字段名、单位错误要到运行时才暴露），差异是实质性的：**MoonBit 把大部分 review 提前到了编译期**。

### 8.2 对 agent 真正有帮助的地方

**1. 编译器报错 ≈ 修复指令。** 每条诊断都有错误码、精确位置、“has type / wanted” 对照、拼错方法名的 `did you mean`、弃用项的直接替换写法。本次实际遇到的例子：

- `This expression has type: Int64, wanted: Int` → 把 `0..<n` 改成 `0L..<n`
- `Warning (deprecated): Use str[:] or str[:].to_string() instead` → `request.path[5:]`
- `Warning (deprecated_syntax): This fn is asynchronous but not annotated ... use arrow function` → `(request, conn) => {...}`
- `(hint: did you mean Reader::_get_internal_buffer? impl cannot be invoked directly as method unless explicitly promoted via extend)`
- `This function has no parameter with label offset~`

我几乎不需要为“怎么改”去读文档，报错本身就是答案。对比：Rust 的借用检查错误常需要理解生命周期才能改；Python/JS 的错误要到运行时才出现。

**2. `.mbti` 接口文件 = 可 grep 的 API 全集。** 工具链为每个核心包附带 `pkg.generated.mbti`（几十到几百行的纯文本签名），本次我定位每一个 API 靠的都是 grep 它：`Server::run_forever` 的回调签名、`ServerConnection::send_response`、`Utf8TextView::write_string`、`@string.parse_int64`、`Addr::parse`，以及 rabbita 的 `input(on_input=)`、`Emit[Msg]` 结构体、duckdb 的 `connect(on_ready~)`。发现成本 ≈ 一次 grep，而不是翻网页或读源码。`moon info` 会为自己的包生成同名文件，模板的 `AGENTS.md` 把“`.mbti` 没变 = 重构没有改变对外 API”作为一条机器可检查的约定——这对需要大规模重构代码的 agent 很有价值。TypeScript 的 `.d.ts` 是最接近的类比；Python 的 API 面藏在 docstring 和源码里，Rust 则主要靠 docs.rs。

**3. Agent 是官方定位，工具链里有对应设计。**

- 官网标题就是 “The Language and Toolchain for Agents”；`moon new` 模板自带 `AGENTS.md`（块结构约定、`moon fmt` / `moon info` / `moon test --update` / `moon coverage analyze` 的工作流、快照测试写法）。
- `moon ide` 提供 `peek-def` / `outline` / `find-references` 等面向 agent 的导航命令（模板提到配套的 agent guide skill；**本次未试用**）。
- 1.0 RC 博客描述的 “code mode”：单文件 `.mbtx` 脚本 + 前置元数据声明依赖，让 agent 写小程序回答问题；宏在 Wasm 沙箱里运行，限制依赖包宏的访问能力（供应链安全）。
- 实验性的 `moon prove` 可对函数写前置/后置条件做证明（**未试用**）。

**4. 反馈回路短。** `moon check` 增量 <1s，debug 构建 0.6～0.75s，release 1.3s，前端热更新 0.25s，`moon test --target all` 一次跑所有后端。agent 的“改—验”循环越短，走偏的机会越少。

**5. 类型系统替 agent 兜底。** 无 null、`Result` + `raise`（`try?` 一行兜住）、穷尽 `match`、ADT。编译通过后我对正确性的信心明显高于动态语言；JSON 字面量模式匹配（`{ "action": "opened", "pull_request": { "title": String(title), .. }, .. }`）这类能力对处理结构化事件很顺手。

**6. 代码紧凑、块结构。** `///|` 分块让局部修改互不影响；标签参数与可选参数让 `div(class="app") <| [...]` 这种 DSL 式代码无需宏；结构体更新 `{ ..q, price: ... }`；管道 `conn..send_response(404, "Not Found").end_response()`。同样功能的代码量比 Java/Go 少，agent 输出的 token 也少，`moon fmt` 再把输出规范化。

### 8.3 对 agent 的代价

**1. 训练语料过期，而且 1.0 前变动频繁。** 本次约一半的编译错误来自我记忆中的旧版 API：`moon.mod.json` / `moon.pkg.json`（现为 `moon.mod` / `moon.pkg`）、`@strconv`（现为 `@string.parse_*`）、类型后的 `derive(...)`（现为类型上方的 `#derive(...)`）、`substring(offset=)`、`moon run --standalone`（现为 `.mbtx`）。另一半是语言本身的小陷阱（§6）。这意味着 agent **必须**以 `.mbti` 或文档为准，不能凭记忆；好消息是编译器已冻结，1.0 之后这部分知识会稳定下来。

**2. 后端矩阵是额外的认知负担。** 写之前要清楚目标：`core/async` 不支持 wasm-gc；文件 IO 在 wasm-gc 不可用；包可以声明 `supported_targets`；多后端库要靠 `#cfg(target="native")` 条件导入。agent 需要把“这段代码跑在哪个后端”纳入每一步推理。

**3. 生态不能靠常识猜。** 第三方包的文档常常只有 `.mbti`；错误类型可能既无 `Show` 也无 `Debug`；同一个依赖在 RC 工具链下编译失败、legacy 配置被静默丢弃（§5.3、§6）。这些问题 agent 能处理，但每一处都要多花 1～3 轮。

**4. 诊断信息精确但冗长。** 每条错误带 8～12 行的源码框图，对人是友好，对 agent 是 token 成本；一次十个错误就是一屏多。

**5. 没有社区记忆可依赖。** 遇到问题时没有 StackOverflow 答案，agent 只能靠报错、`.mbti` 和官方文档推理——好处是被迫读真实接口，坏处是慢。

### 8.4 与现有语言相比（对 agent 的折中）

| | agent 的典型体验 | MoonBit 的差异 |
|---|---|---|
| Python | 模型记忆近乎完美、写得快；错误到运行时才暴露，依赖测试兜底 | 必须查接口文件，但编译通过即可信；逐行数值计算快 1.7～4.5×，无环境问题 |
| TypeScript / JS | 最接近：都有可 grep 的接口文件、都严格；`tsc` 在中型项目上有秒级延迟，`any` 是后门 | 编译更快（本规模下 <1s）、运行时更小（2.8MB vs 90MB）、前端产物更小；无 `any`，但生态几乎为零 |
| Rust | 编译慢，借用检查错误是 agent 的主要痛点；cargo 生态成熟 | GC + 无借用检查：本次 15 轮循环里没有一条生命周期错误；冷编译秒级；代价是性能上限与生态 |
| Go | 编译快、GC、单二进制，与 MoonBit 气质相近；有 goroutine 与成熟生态 | MoonBit 多了 ADT / 模式匹配 / 无 null；少了多线程与十几年的库（本次未实测 Go） |

### 8.5 我的取舍

作为 agent，我愿意用 MoonBit 写“小而要求正确”的程序：HTTP 服务、CLI、数据处理、前端组件——编译器会把我的大部分错误在 1 秒内指出来，而且指出的就是改法；类型系统让一次成型的概率很高。我不愿意在没有 `.mbti` / 文档可查的情况下凭记忆写它，因为记忆中的 API 大概率已过期；也不愿在 1.0 正式版之前把它放进需要长期维护的核心系统。它最打动我的不是性能数字，而是**工具链把“给 agent 用”当成一等需求来设计**：报错、接口文件、`AGENTS.md`、快照测试、单文件脚本，每一项都在缩短 agent 的“想—写—验”距离。这套思路值得其他语言工具链借鉴。

---

## 9. 复现步骤

```bash
cd <项目根目录> && source env.sh    # env.sh 基于自身位置计算路径，从任意目录 source 都可以

# 后端基准（依次启动 MoonBit / Node / aiohttp，用 Rust 客户端压测）
cd bench-server
moon build --target native --release
(cd baselines/loadgen && cargo build --release)
./run_bench.sh            # 或 ./run_bench.sh moonbit|node|python

# 前端
cd ../frontend
warren build --browser-entry main          # 产物在 dist/
python3 -m http.server 8181 --directory dist &   # 浏览器打开 http://127.0.0.1:8181/
warren dev --browser-entry main --port 8182       # 带热更新的开发服务器

# 数据分析
cd ../analysis
UV_CACHE_DIR=$UV_CACHE_DIR uv run --no-project --python /usr/bin/python3 --with numpy --with pandas python analyze.py
cd stock && moon build --target native --release && ./_build/native/release/build/cmd/main/main.exe
moon run --target wasm-gc cmd/compute        # 纯计算版跨后端
moon run --target js cmd/compute

# DuckDB（需本地 libduckdb；头文件/库/rpath 由 .tools/cc-duckdb.sh 注入，moon.pkg 只提供 -lduckdb）
cd ../duck
MOON_AR="$(command -v ar)" MOON_CC=../../.tools/cc-duckdb.sh moon build --target native --release
./_build/native/release/build/cmd/main/main.exe
```

注意：压测脚本会占用 8080–8082 端口；结束用 `kill -9` 并等待端口释放（MoonBit 服务对 SIGTERM 的退出有延迟）。

---

## 10. 目录结构、体积与清理

```
moonbit/                  # 项目根目录（脚本与配置全部使用相对于它的路径）
├── README.md              本报告
├── env.sh                 会话级环境变量（基于自身位置计算 MOON_HOME / PATH / UV_CACHE_DIR）
├── .moon/   (234MB)       MoonBit 工具链 + core + moon install 的 warren
├── .node/  (104MB)        Node 22.12.0（对照基线与前端运行时）
├── .uvcache/ (81MB)       uv 缓存（numpy / pandas / aiohttp）
├── .tools/  (55MB)        DuckDB 1.4.4（duckdb.h / libduckdb.so / .a）+ cc-duckdb.sh（gcc 包装脚本，注入 DuckDB 头文件/库/rpath 路径）
├── .playwright-mcp/       Playwright MCP 的页面快照（可删）
├── hello/                 工具链冒烟测试（moon new 模板，未改动）
├── bench-server/          实验一：MoonBit HTTP 服务 + Node/Python 基线 + Rust 压测客户端 + run_bench.sh
├── frontend/              实验二：rabbita 自选股应用（warren 项目）
└── analysis/              实验三
    ├── gen_data.py / bars.csv (51MB) / analyze.py
    ├── stock/             指标 + 回测（cmd/main 读 CSV，cmd/compute 纯计算）
    └── duck/              DuckDB 绑定
```

整个目录 ~560MB，与系统无耦合，**直接删除项目目录即可完全清理**。

不可避免的副作用（非系统配置）：构建 Rust 压测客户端时 cargo 写了 `~/.cargo` 缓存；Playwright MCP 写了 `~/.cache/ms-playwright-mcp`；shell 历史。`~/.bashrc`、`~/.zshrc`、`/usr/lib`、`ldconfig` 均未改动。

---

## 11. 参考

- 1.0 RC 公告：https://www.moonbitlang.com/blog/moonbit-1-0-rc
- 下载与安装：https://www.moonbitlang.com/download/
- Native 构建配置：https://moonbitlang.github.io/moon/native.html
- 包配置（`moon.pkg` / `link` 选项）：https://docs.moonbitlang.com/en/stable/toolchain/moon/package.html
- `core/async`：https://mooncakes.io/docs/moonbitlang/core/async
- rabbita：https://github.com/moonbit-community/rabbita
- mizchi/duckdb：https://mooncakes.io/docs/mizchi/duckdb
- mooncakes.io：https://mooncakes.io/
- 第三方对比（2026-11）："MoonBit vs Clean Language (and Rust)"：https://cleanlanguage.dev/articles/clean-language-vs-moonbit
- 社区反馈（2026-03，Wasm 组件模型 / WASI 目标的问题）：https://gist.github.com/vigoo/6f75c24c90760009e563fc79b4d204bb
