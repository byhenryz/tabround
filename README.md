# tabround

**tabround** 是一个用 MoonBit 实现的二维表格受控舍入（Controlled Rounding）库与 Native CLI。它面向报表脚本和数据开发者，在逐格取相邻网格值的同时满足行列合计与锁定约束，并精确最小化非锁定格的绝对舍入误差之和。

例如，两行都是 `[1.4, 1.6]`。逐格四舍五入会得到列合计 `[2, 4]`；若两列各需合计为 `3`，可将结果舍入为 `[[1, 2], [2, 1]]`。当约束无法同时满足时，工具给出相关行列与差额。

## 功能概览（v0.1）

1. **纯 MoonBit 库（零外部包依赖）**：支持 `0..4` 位小数、负数、零保护、锁定格、显式成对边际与自动边际，以及局部/总额/最小割无解诊断。核心库包（`src/model`、`src/flow`、`src/solver`、`src/io`）仅依赖 `moonbitlang/core`，可在 Native、JS 与 Wasm-GC 下编译和测试。
2. **Native CLI**：`round` 处理纯数值或带行列标签 CSV 并输出结果，`verify` 使用同一输入契约与约束独立核验输出标签、网格与合计；退出码为 `0`（成功）、`1`（不可行或核验失败）、`2`（参数、CSV 或文件读写错误）。
3. **验证套件**：内置 192 组小表穷举最优对照、500 组固定种子自动模式性质测试、CSV/CLI 单元测试，以及独立的 Google OR-Tools（CP-SAT 整数变量建模）30 组 `10×10`–`30×30` 大表对拍脚本（OR-Tools 仅用于外部验收）。

## 构建与测试

```bash
moon check
moon test
moon build --target native
# 可选：验证纯库包在其他后端通过测试
moon test --target js
moon test --target wasm-gc
```

构建完成后 Native 可执行文件位于 `_build/native/debug/build/src/cmd/main/main.exe`（下称 `TABROUND`）。

## CLI 运行样例

仓库 `examples/` 下提供 4 个最小复现样例：

```bash
TABROUND=./_build/native/debug/build/src/cmd/main/main.exe

# 1. 经典冲突表（显式行列目标均为 3,3；舍入并独立核验）
$TABROUND round examples/conflict.csv --out /tmp/conflict_out.csv --row-totals 3,3 --col-totals 3,3
$TABROUND verify examples/conflict.csv /tmp/conflict_out.csv --row-totals 3,3 --col-totals 3,3

# 2. 百分比交叉表（保留 2 位小数、保护零格、自动边际合计精确为 100.00）
$TABROUND round examples/percent.csv --out /tmp/percent_out.csv --decimals 2 --preserve-zero
$TABROUND verify examples/percent.csv /tmp/percent_out.csv --decimals 2 --preserve-zero

# 3. 锁定单元格（锁定 (0,0)=2，唯一解为 [[2,1],[1,2]]）
$TABROUND round examples/locked.csv --row-totals 3,3 --col-totals 3,3 --lock 0,0,2

# 4. 不可行约束诊断（退出码 1，不写输出文件，stderr 输出最小割可达行 [0, 1]、可达列 [0]、缺口 1）
$TABROUND round examples/infeasible.csv --out /tmp/infeasible_out.csv \
  --row-totals 1,1,1 --col-totals 1,1,1 \
  --lock 0,1,0 --lock 0,2,0 --lock 1,1,0 --lock 1,2,0
```

## 外部 OR-Tools 对拍复现（R6）

在已安装 Python `ortools` 的环境中运行：

```bash
python3 scripts/oracle_ortools.py
```

该脚本使用 OR-Tools CP-SAT 直接对每个单元格建立整数变量和行列和约束（独立于网络流规约），对 30 组固定种子的 `10×10` 至 `30×30` 表核对可行性与精确整数 `L1` 目标值，并运行 11 项 CLI 端到端及错误退出码检查。

## 实测验证摘要（v0.1）

- `moon check`：0 warnings, 0 errors。
- `moon test`（Native）：`34/34` 通过（含 192 组小表穷举最优对照、500 组自动模式性质测试、CSV 解析/格式化与 CLI 参数/工作流测试）。
- `moon test --target js` / `moon test --target wasm-gc`：各 `30/30` 通过。
- `scripts/oracle_ortools.py`：`30/30` 通过（`20 OPTIMAL` 整数目标值完全一致，`10 INFEASIBLE` 判定完全一致）+ CLI 端到端 `11/11` 通过。

## MoonBit 核心库用法

在本仓库的调用包中，设置 `moon.pkg` 如下。其他模块可先将本仓库配置为依赖，再用相同的导入路径。

```text
import {
  "z2823253773-p/tabround/src/model",
  "z2823253773-p/tabround/src/solver",
}

pkgtype(kind: "executable")
```

以下示例将两行明细舍入到整数，并要求行合计、列合计分别为 `[3, 3]`。输入通过 `parse_raw` 转成定点单位，目标和输出使用整数刻度。

```moonbit
fn main {
  let a = @model.parse_raw("1.4", 0).unwrap()
  let b = @model.parse_raw("1.6", 0).unwrap()
  let spec = @model.TableSpec::new([[a, b], [a, b]], options={
    ..@model.RoundOptions::default(),
    row_totals: Some([3L, 3L]),
    col_totals: Some([3L, 3L]),
  })
  let result = @solver.solve(spec).unwrap()
  @model.verify(spec, result).unwrap()
  println(result.error) // 2000000，相当于原始单位上的 2.0
}
```

## 性能实测

```bash
moon build --target native --deny-warn
python3 scripts/benchmark.py
```

脚本仅用 Python 标准库。固定种子 `20261130` 生成含正负数的二维表，以两位小数运行自动边际模式。每个尺寸预热 1 次后测 7 次，表中为包含进程启动与 CSV 读写的耗时中位数。吞吐按单元格数除以耗时计算，`L1` 由输出 CSV 重新计算，单位为 `0.00000001`。

实测环境为 macOS 26.4 arm64、Moon CLI `0.1.20260713`、Python 3.14.6，Native 默认调试构建。

| 表格 | round 耗时（ms） | verify 耗时（ms） | round（格/秒） | verify（格/秒） | 精确 L1（整数单位） |
| --- | ---: | ---: | ---: | ---: | ---: |
| 10x10 | 2.38 | 2.06 | 42,085 | 48,577 | 25,100,000 |
| 20x20 | 4.54 | 2.38 | 88,115 | 167,812 | 102,500,000 |
| 30x30 | 11.07 | 2.89 | 81,303 | 311,715 | 231,900,000 |
| 50x50 | 52.71 | 4.54 | 47,429 | 550,449 | 633,700,000 |

## 文档

- [参赛项目说明](PROPOSAL.md)
- [需求与验收标准](PRD.md)
- [技术方案](TECH_DESIGN.md)
- [实施路线图](ROADMAP.md)
- [验收记录](REVIEW.md)
- [协作规则](AGENTS.md)
