# tabround 技术方案与架构

## 包与接口

| 包 | 职责 |
| --- | --- |
| `src/`（根门面 `byhenryz/tabround`） | 面向 `moon add` 用户的统一高层 API、CSV 端到端接口与可执行文档示例 |
| `src/model` | 定点数、问题与结果类型、输入校验、独立核验 |
| `src/flow` | 非负容量整数最小费用流、最终残量图可达集合 |
| `src/solver` | 构造进位网络、还原结果、报告约束缺口 |
| `src/io` | 数值与标签 CSV 的读取、输出与标签比对（M4） |
| `src/cmd/main` | 参数及文件读写、调用库、退出码映射（M4） |

`solver.solve(spec)` 返回 `Result[RoundResult, TabRoundError]`。
`model.verify(spec, result)` 返回 `Result[Unit, VerifyError]`，并独立检查输出及其摘要。核心库仅依赖标准库。

## 精确数值

以输出刻度 q = 10⁻ᵈ 表示目标与舍入值，原始值以 q / 1,000,000 为单位。
`model.parse_raw(text, decimals)` 产生 `TableSpec.values` 所用的原始单位整数。
`model.parse_ticks(text, decimals)` 用于目标、锁定和候选输出，单位为 q。
两者接受可带符号的十进制整数或小数，小数点两侧均须有数字，允许超出精度的尾零。
`RoundResult.values`、行列合计和整表总额均以 q 计，`error` 为原始单位整数。
`model.verify_values` 核验仅含输出矩阵的结果并计算摘要。
负数先求数学 floor，再由非负余数判断能否上取整。
自动模式以锁定前的原始值计算边际和整表总额，整表半刻度向数值较大的一侧取整。

## 进位网络

未锁定格以 floor 为基准，整数格和锁定格固定在各自的合法值。每个可变格向对应列连一条容量 1 的边。
若格点间余量为 f（单位 q / 1,000,000），进位成本为 1,000,000 − 2f。
锁定格的误差排除在目标之外。取回单元边流量即可还原矩阵。

显式模式从每个目标减去该行或列的基准和，得到各自的固定进位数。
自动模式把各行列的原始相邻边际区间与该轴可达区间相交，再减去基准和。
令 K 为整表目标减去整表基准和。源点直连各行的容量是行最小进位量，另外连行预算节点，
容量 K − Σ行最小进位量。行预算节点连各行，容量是该行进位上限与下限的差。
列侧对称接入汇点。送满 K 时两端必须饱和，因而每行列各自满足下限，且上限由预算边限制。
显式模式的区间退化为单点，省略预算节点的连边。

优先报告单行、单列目标与可达区间无交集的缺口，其次报告整表允许区间冲突。
总额区间取行、列可达约束交集。两轴区间不相交时，报告首个排除目标的轴区间，行优先。
若流量不足，从源点遍历正残余容量边，按原索引升序投影可达行列；缺口为 K 减实际流量。
流图入口的正向边形成 DAG。以初始最短距离建立 Johnson 势能，随后以 Dijkstra 找增广路。
节点索引与边插入顺序固定，相同距离保留第一个前驱。

## CLI 约定（M4）

`tabround round <input.csv> [--out out.csv]` 与 `tabround verify <input.csv> <output.csv>` 共用
`--decimals N`、`--preserve-zero`、成对的 `--row-totals` 和 `--col-totals`、可重复的 `--lock row,col,value`。
CSV 支持纯数值、带行列标签、LF 和 CRLF；输出固定小数位且保留标签与顺序。
`src/io` 保持 100% 纯 MoonBit（仅依赖标准库 `moonbitlang/core`），`src/cmd/main` 仅在 Native 后端使用极小 C 文件读写桩 `file_io.c`（`supported_targets = "native"`），零外部 Mooncakes 依赖。
诊断与摘要写到标准错误，退出码为 0（成功）、1（不可行、标签错位、离网输出或核验失败）、2（参数、无效规格、CSV 语法或文件读写错误）。
约束失败时不写结果，输入文件不得作为输出文件（同路径/同 inode 检测）。
