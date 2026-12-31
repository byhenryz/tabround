# tabround

[![CI](https://github.com/byhenryz/tabround/actions/workflows/ci.yml/badge.svg)](https://github.com/byhenryz/tabround/actions/workflows/ci.yml)

**tabround** 是一个纯 MoonBit 实现的**二维表格受控舍入（Controlled Rounding）**库与 Native CLI。它在逐格取相邻网格值的同时严格满足行列合计与锁定约束，通过非负容量整数最小费用最大流精确最小化非锁定格的 $L_1$ 舍入误差，并附带独立核验与残量最小割无解诊断。

- **Package Registry**: [z2823253773-p/tabround on mooncakes.io](https://mooncakes.io/docs/z2823253773-p/tabround)
- **GitHub Repository**: [https://github.com/byhenryz/tabround](https://github.com/byhenryz/tabround)
- **Toolchain**: MoonBit `moonc >= 1.0.0-rc3` · 零外部 Mooncakes 依赖（仅依赖 `moonbitlang/core`）· `MIT`

例如，两行都是 `[1.4, 1.6]`：逐格四舍五入会得到列合计 `[2, 4]`；若两列各需合计为 `3`，`tabround` 会精确求得满足全部约束的最优解 `[[1, 2], [2, 1]]`（精确 $L_1 = 2.0$）。当约束无法同时满足时，给出局部缺口、总额缺口或残量最小割可达行列与缺口诊断。

## 安装方式

### 作为 MoonBit 库引入

```bash
moon add z2823253773-p/tabround
```

在 `moon.pkg` 中引入根门面包 `"z2823253773-p/tabround"`（或按需直接引入子包 `model` / `flow` / `solver` / `io`）。

### 从源码构建 Native CLI

安装 MoonBit 工具链（`moonc >= 1.0.0-rc3`，[下载说明](https://www.moonbitlang.com/download)）后构建：

```bash
git clone https://github.com/byhenryz/tabround.git
cd tabround
moon build --target native --release --deny-warn
```

构建产物位于 `_build/native/release/build/cmd/main/main.exe`（也可通过 `moon run --target native src/cmd/main -- <args>` 直接运行）。

## 功能矩阵

| 类别 | 能力范围 |
| :--- | :--- |
| **精确整数建模 (`model`)** | 支持 `0..4` 位小数、正负数精确 `Int64` 定点刻度（`q / 1_000_000`）、零保护（`preserve_zero`）、单元格锁定、显式成对边际与自动边际、独立零信任 `verify` / `verify_values` |
| **最小费用流引擎 (`flow`)** | 标准非负容量二分图最小费用最大流（Bellman–Ford 初始化 Johnson 势能 + Dijkstra 增广），全程 `Int64` 算术、确定性平局规则与残量网络最小割可达集提取 |
| **受控舍入与诊断 (`solver`)** | 基于 floor/锁定基准的单位容量进位规约，自动模式行列进位预算节点建模，覆盖 `LocalConflict` / `TotalConflict` / `MinCut` 三类无解诊断 |
| **纯 MoonBit CSV 与薄 CLI (`io` / `cmd/main`)** | 支持纯数值与带行列标签 CSV（LF/CRLF、UTF-8 校验）、固定小数位格式化、同文件（路径/inode/realpath）保护、`SIGPIPE` 断管返回退出码 `2` |

## MoonBit 库快速上手（可执行示例）

以下示例由 `moon test` 直接编译并执行验证：

```mbt check
///|
test "tabround quickstart: solve conflict table, lock cells, and verify CSV round-trip" {
  // 1. 直接以结构化 API 求解经典冲突表
  let a = @tabround.parse_raw("1.4").unwrap()
  let b = @tabround.parse_raw("1.6").unwrap()
  let opts = @tabround.default_options(
    row_totals=Some([3L, 3L]),
    col_totals=Some([3L, 3L]),
  )
  let spec = @tabround.table_spec([[a, b], [a, b]], options=opts)
  let result = @tabround.solve(spec).unwrap()
  assert_eq(result.row_totals, [3L, 3L])
  assert_eq(result.col_totals, [3L, 3L])
  inspect(result.error, content="2000000")
  assert_true(@tabround.verify(spec, result) is Ok(_))

  // 2. 端到端带标签 CSV 舍入 + 单元格锁定 + 独立核验
  let csv =
    #|,Col1,Col2
    #|Row1,1.4,1.6
    #|Row2,1.4,1.6
    #|
  let locked_opts = @tabround.default_options(
    row_totals=Some([3L, 3L]),
    col_totals=Some([3L, 3L]),
    locks=[@tabround.locked_cell(0, 0, 2L)],
  )
  let (rounded_csv, locked_res) = @tabround.round_csv(csv, options=locked_opts).unwrap()
  inspect(
    rounded_csv,
    content=(
      #|,Col1,Col2
      #|Row1,2,1
      #|Row2,1,2
      #|
    ),
  )
  let verified = @tabround.verify_csv(csv, rounded_csv, options=locked_opts).unwrap()
  assert_eq(verified, locked_res)
}
```

## CLI 使用与可复现样例

退出码约定：`0` = 求解或核验成功；`1` = 约束不可行、离网值、标签错位或核验失败；`2` = 参数错误、非法规格、CSV 语法/UTF-8 错误、输入输出同文件或读写/断管失败。

以下四组样例覆盖显式合计、自动百分比、锁定格与最小割无解诊断：

```bash
moon build --target native --release --deny-warn
TABROUND=./_build/native/release/build/cmd/main/main.exe
example_dir=$(mktemp -d)

"$TABROUND" --version

# 1. 经典冲突表（显式行列目标均为 3,3；舍入并独立核验 -> 退出码 0）
"$TABROUND" round examples/conflict.csv --out "$example_dir/conflict.csv" --row-totals 3,3 --col-totals 3,3
"$TABROUND" verify examples/conflict.csv "$example_dir/conflict.csv" --row-totals 3,3 --col-totals 3,3

# 2. 百分比交叉表（保留 2 位小数、保护零格、自动边际合计精确为 100.00 -> 退出码 0）
"$TABROUND" round examples/percent.csv --out "$example_dir/percent.csv" --decimals 2 --preserve-zero
"$TABROUND" verify examples/percent.csv "$example_dir/percent.csv" --decimals 2 --preserve-zero

# 3. 锁定单元格（锁定 (0,0)=2，唯一解为 [[2,1],[1,2]] -> 退出码 0）
"$TABROUND" round examples/locked.csv --out "$example_dir/locked.csv" --row-totals 3,3 --col-totals 3,3 --lock 0,0,2
"$TABROUND" verify examples/locked.csv "$example_dir/locked.csv" --row-totals 3,3 --col-totals 3,3 --lock 0,0,2

# 4. 不可行约束诊断（退出码 1，不写输出文件，stderr 输出最小割可达行 [0, 1]、可达列 [0]、缺口 1）
"$TABROUND" round examples/infeasible.csv --out "$example_dir/infeasible.csv" \
  --row-totals 1,1,1 --col-totals 1,1,1 \
  --lock 0,1,0 --lock 0,2,0 --lock 1,1,0 --lock 1,2,0
```

## 架构概览

| 包路径 | 职责 | 目标后端 |
| :--- | :--- | :--- |
| `src/`（根门面 `z2823253773-p/tabround`） | 面向 `moon add` 用户的统一高层 API、端到端 CSV 辅助函数与可执行文档示例 | Wasm / Wasm-GC / JS / Native |
| `src/model` | 定点数缩放、问题与结果类型、输入校验与独立零信任核验器 | Wasm / Wasm-GC / JS / Native |
| `src/flow` | 非负容量整数最小费用最大流与最终残量图可达集提取 | Wasm / Wasm-GC / JS / Native |
| `src/solver` | 单位容量进位网络构造、自动边际预算节点与三类无解诊断 | Wasm / Wasm-GC / JS / Native |
| `src/io` | 纯 MoonBit CSV 解析/格式化、标签比对与诊断渲染 | Wasm / Wasm-GC / JS / Native |
| `src/cmd/main` | 薄 Native CLI（`round`/`verify`/`--version`）、退出码映射与 POSIX `file_io.c` | Native |

## 完整验证与外部 OR-Tools 对拍

```bash
moon version --all
moon fmt && moon info && git diff --exit-code
moon check --target all --deny-warn
moon test --target all --deny-warn
moon test --target all --release --deny-warn
moon build --target native --release --deny-warn

# 外部 Google OR-Tools CP-SAT 独立整数变量建模对拍（30 组大表 + 11 项 CLI 端到端）
oracle_env=$(mktemp -d)
python3 -m venv "$oracle_env"
"$oracle_env/bin/python" -m pip install -r scripts/requirements-oracle.txt
"$oracle_env/bin/python" scripts/oracle_ortools.py --bin ./_build/native/release/build/cmd/main/main.exe
```

实测结果（`moonc v1.0.0-rc3+59b6157b9`）：
- **全后端检查与单测（debug & `--release`，`--deny-warn`）**：`wasm`、`wasm-gc`、`js` 各 **33/33**，`native` **37/37** 全部零警告通过（含 192 组小表穷举最优对照、500 组固定种子自动模式性质测试、CSV/CLI 单元测试及 `README.mbt.md` / 根门面可执行文档测试）。
- **外部 OR-Tools CP-SAT 对拍**：`30/30` 组大表（`20 OPTIMAL` 整数目标值完全一致，`10 INFEASIBLE` 判定完全一致）+ `11/11` 项 CLI 端到端场景（含 `SIGPIPE` 断管、同文件保护与无解不落盘）全通过。

GitHub Actions 工作流（[.github/workflows/ci.yml](.github/workflows/ci.yml)）在 `ubuntu-24.04` 与 `macos-latest` 上自动校验 `moonc >= 1.0.0-rc3`、格式与 `.mbti` 接口一致性、全后端 debug/release 单测、Native release 构建、四组 CLI 样例以及完整 OR-Tools 对拍。

## 性能实测

```bash
moon build --target native --release --deny-warn
python3 scripts/benchmark.py --bin ./_build/native/release/build/cmd/main/main.exe
```

脚本仅用 Python 标准库，固定种子 `20261130` 生成含正负数的二维表，以两位小数运行自动边际模式（1 次预热 + 7 次计时中位数，包含进程启动与 CSV 读写），并从输出 CSV 独立重算精确整数 `L1`（单位 `0.00000001`）。

实测环境为 macOS arm64、MoonBit `moonc v1.0.0-rc3+59b6157b9`、Native `--release` 构建：

| 表格 | round 耗时（ms） | verify 耗时（ms） | round（格/秒） | verify（格/秒） | 精确 L1（整数单位） |
| --- | ---: | ---: | ---: | ---: | ---: |
| 10x10 | 3.25 | 3.04 | 30,817 | 32,861 | 25,100,000 |
| 20x20 | 3.46 | 2.32 | 115,653 | 172,646 | 102,500,000 |
| 30x30 | 5.93 | 2.53 | 151,738 | 355,322 | 231,900,000 |
| 50x50 | 21.06 | 3.24 | 118,724 | 772,648 | 633,700,000 |

## 许可证与引用

- 本项目采用 [MIT 许可证](LICENSE)（OSI 认可）。
- 受控舍入网络流建模参考 Cox 与 Ernst（1982）[Controlled Rounding](https://doi.org/10.1080/03155986.1982.11731877)。
- 外部对拍使用 Apache-2.0 许可的 Google OR-Tools，仅在开发与 CI 验收阶段安装，运行核心库与 CLI 不依赖任何外部包。[OR-Tools 许可证](https://github.com/google/or-tools/blob/stable/LICENSE)

## 文档

- [参赛项目说明](PROPOSAL.md) · [需求与验收标准](PRD.md) · [技术方案](TECH_DESIGN.md) · [实施路线图](ROADMAP.md) · [验收记录](REVIEW.md) · [协作规则](AGENTS.md)
