# tabround

**tabround** 是一个用 MoonBit 实现的二维表格受控舍入（Controlled Rounding）库与 Native CLI。它面向报表脚本和数据开发者，在逐格取相邻网格值的同时满足行列合计与锁定约束，并精确最小化非锁定格的绝对舍入误差之和。

例如，两行都是 `[1.4, 1.6]`。逐格四舍五入会得到列合计 `[2, 4]`；若两列各需合计为 `3`，可将结果舍入为 `[[1, 2], [2, 1]]`。当约束无法同时满足时，工具给出相关行列与差额。

## 功能概览（v0.1）

1. **纯 MoonBit 库（零外部包依赖）**：支持 `0..4` 位小数、负数、零保护、锁定格、显式成对边际与自动边际，以及局部/总额/最小割无解诊断。核心库包（`src/model`、`src/flow`、`src/solver`、`src/io`）仅依赖 `moonbitlang/core`，可在 Native、JS 与 Wasm-GC 下编译和测试。
2. **Native CLI**：`round` 处理纯数值或带行列标签 CSV 并输出结果，`verify` 使用同一输入契约与约束独立核验输出标签、网格与合计；退出码为 `0`（成功）、`1`（不可行或核验失败）、`2`（参数、CSV 或文件读写错误）。
3. **验证套件**：内置 192 组小表穷举最优对照、500 组固定种子自动模式性质测试、CSV/CLI 单元测试，以及独立的 Google OR-Tools（CP-SAT 整数变量建模）30 组 `10×10`–`30×30` 大表对拍脚本（OR-Tools 仅用于外部验收）。

## 构建与测试

安装 MoonBit 工具链后，克隆仓库并构建。[工具链安装说明](https://www.moonbitlang.com/download)

```bash
git clone https://github.com/byhenryz/tabround.git
cd tabround
for target in native js wasm-gc; do
  moon check --target "$target" --deny-warn
  moon test --target "$target" --deny-warn
done
moon build --target native --deny-warn
```

构建完成后 Native 可执行文件位于 `_build/native/debug/build/src/cmd/main/main.exe`（下称 `TABROUND`）。

## CLI 运行样例

CSV 可直接写成数值矩阵，也可在第一行和第一列加标签。带标签时左上角留空，各轴标签须非空且唯一。字段用逗号分隔，数值用普通十进制，标签不得包含逗号、引号或换行。运行 `verify` 时沿用 `round` 的精度、目标合计及锁定选项。

以下四组样例覆盖自动与显式合计、锁定和无解诊断。

```bash
TABROUND=./_build/native/debug/build/src/cmd/main/main.exe
example_dir=$(mktemp -d)

# 1. 经典冲突表（显式行列目标均为 3,3；舍入并独立核验）
"$TABROUND" round examples/conflict.csv --out "$example_dir/conflict.csv" --row-totals 3,3 --col-totals 3,3
"$TABROUND" verify examples/conflict.csv "$example_dir/conflict.csv" --row-totals 3,3 --col-totals 3,3

# 2. 百分比交叉表（保留 2 位小数、保护零格、自动边际合计精确为 100.00）
"$TABROUND" round examples/percent.csv --out "$example_dir/percent.csv" --decimals 2 --preserve-zero
"$TABROUND" verify examples/percent.csv "$example_dir/percent.csv" --decimals 2 --preserve-zero

# 3. 锁定单元格（锁定 (0,0)=2，唯一解为 [[2,1],[1,2]]）
"$TABROUND" round examples/locked.csv --out "$example_dir/locked.csv" --row-totals 3,3 --col-totals 3,3 --lock 0,0,2
"$TABROUND" verify examples/locked.csv "$example_dir/locked.csv" --row-totals 3,3 --col-totals 3,3 --lock 0,0,2

# 4. 不可行约束诊断（退出码 1，不写输出文件，stderr 输出最小割可达行 [0, 1]、可达列 [0]、缺口 1）
"$TABROUND" round examples/infeasible.csv --out "$example_dir/infeasible.csv" \
  --row-totals 1,1,1 --col-totals 1,1,1 \
  --lock 0,1,0 --lock 0,2,0 --lock 1,1,0 --lock 1,2,0
```

## 外部 OR-Tools 对拍复现（R6）

先构建 Native CLI，再用独立的 Python 环境运行对拍。Python 3.12 可用。

```bash
oracle_env=$(mktemp -d)
python3 -m venv "$oracle_env"
"$oracle_env/bin/python" -m pip install -r scripts/requirements-oracle.txt
"$oracle_env/bin/python" scripts/oracle_ortools.py
```

OR-Tools CP-SAT 直接对明细格和行列边际建模。脚本用固定种子测试 30 组 `10×10` 至 `30×30` 的表，直接读取输出 CSV 核验标签、精度、相邻取整、锁定格与边际，然后用重算的整数 `L1` 对照 CP-SAT。完整运行还检查 11 项 CLI 端到端场景。Linux CI 同时运行四组冒烟样例和 30 组对拍。[CI 工作流](https://github.com/byhenryz/tabround/actions/workflows/ci.yml)

## 实测验证摘要（v0.1）

- `moon check`：0 warnings, 0 errors。
- `moon test`（Native）：`34/34` 通过（含 192 组小表穷举最优对照、500 组自动模式性质测试、CSV 解析/格式化与 CLI 参数/工作流测试）。
- `moon test --target js` / `moon test --target wasm-gc`：各 `30/30` 通过。
- `scripts/oracle_ortools.py`：`30/30` 通过（`20 OPTIMAL` 整数目标值完全一致，`10 INFEASIBLE` 判定完全一致）+ CLI 端到端 `11/11` 通过。

## MoonBit 核心库用法

在本仓库的调用包中，设置 `moon.pkg` 如下。其他模块可先将本仓库配置为依赖，再用相同的导入路径。

```text
import {
  "byhenryz/tabround/src/model",
  "byhenryz/tabround/src/solver",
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

## 许可证与引用

项目采用 [MIT 许可证](LICENSE)。整数规划对拍使用 Apache-2.0 许可的 OR-Tools，仅在开发验证时安装。受控舍入的建模参考 Cox 与 Ernst 的论文。[Controlled Rounding](https://doi.org/10.1080/03155986.1982.11731877) · [OR-Tools 许可证](https://github.com/google/or-tools/blob/stable/LICENSE)

## 文档

- [参赛项目说明](PROPOSAL.md)
- [需求与验收标准](PRD.md)
- [技术方案](TECH_DESIGN.md)
- [实施路线图](ROADMAP.md)
- [验收记录](REVIEW.md)
- [协作规则](AGENTS.md)
