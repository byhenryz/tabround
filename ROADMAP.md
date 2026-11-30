# tabround 实施路线图（ROADMAP）

> 执行规范：按里程碑顺序推进，每个里程碑先写对应验收测试（红）→ 最小实现（绿）→ 更新本表“状态与证据”→ `git commit`。接手方直接从首个非“已完成”行继续。

| 里程碑 | 前置依赖 | 任务与产出 | PRD 验收项 | 验证方式 | 状态与证据 |
| :--- | :--- | :--- | :---: | :--- | :--- |
| **M0 工程初始化** | 本地已装 `moon`；确认仓库命名 | `moon new` 初始化模块，建立 `src/model`、`src/flow`、`src/solver`、`src/io`、`src/cmd/main` 骨架与 `moon.mod.json` | — | `moon check && moon test` | 已完成。独立 `git init -b main`；4 个核心包和 Native CLI 骨架；`moon check && moon test` 通过（骨架 0 项测试）；`moon build --target native` 通过；已创建公开 GitHub 仓。 |
| **M1 模型与校验器** | M0 | 实现 `TableSpec`、`Int64` 定点刻度缩放（含负数向下取整）、`validate_spec` 与独立校验器 `verify` | R2, R3 | `moon test`（覆盖正负数缩放、锁定校验、行总和 $\neq$ 列总和报错） | 已完成。`moon check && moon test` 通过（5/5）；覆盖精确定点、负数与 Int64 边界、锁定及边际输入、独立核验和篡改摘要。 |
| **M2 最小费用流核心** | M0 | 实现标准最小费用最大流（Johnson 势能 + Dijkstra）与残量网络最小割可达集合提取 | R1, R4 | `moon test`（含负边权、无可行流最大流不足、最小割提取单元测试） | 已完成。`moon check && moon test` 通过（8/8）；新增 3 项流测试，覆盖负费用改派、残量最小割、确定性平局与流量上限。 |
| **M3 受控舍入求解与穷举对拍** | M1, M2 | 实现残差平移规约 `solve`、零保护、锁定单元格、最小割冲突诊断；编写小表穷举最优 Oracle 测试与 500 组随机 Cox–Ernst 性质测试 | R1, R2, R3, R4, R5 | `moon test` 全绿（小表 100% 最优 + 500 随机表零违约） | 待做 |
| **M4 CSV CLI、OR-Tools 对拍与交付文档** | M3 | 实现极简 CSV 读写与 `round`/`verify` CLI；编写 `scripts/oracle_ortools.py` 对拍 30 组大表；补齐 `README.md` 运行样例与验收记录 | R6 | `moon check && moon test` + `python3 scripts/oracle_ortools.py` 全通过 + CLI 端到端样例通过 | 待做 |

## 下一步及阻塞项

- **当前第一步**：进入 M3，验证进位规约、不可行诊断及 R1–R5。
- **阻塞项**：无算法/架构阻塞；执行 M4 的 OR-Tools 对拍脚本时需要本地 Python 安装 `ortools`（仅开发验收阶段使用，不影响 MoonBit 核心构建与 `moon test`）。

## 最终交付物及复现入口

- 纯 MoonBit 库包（`moon check && moon test` 零外部依赖一键验证）
- Native CLI（`examples/` 下的典型冲突表、百分比表、锁定表、无解表 4 个样例）
- OR-Tools 外部基线对拍脚本（`scripts/oracle_ortools.py`）与实测报告
