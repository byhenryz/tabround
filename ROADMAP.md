# tabround 实施路线图（ROADMAP）

> 执行规范：按里程碑顺序推进，每个里程碑先写对应验收测试（红）→ 最小实现（绿）→ 更新本表“状态与证据”→ `git commit`。接手方直接从首个非“已完成”行继续。

| 里程碑 | 前置依赖 | 任务与产出 | PRD 验收项 | 验证方式 | 状态与证据 |
| :--- | :--- | :--- | :---: | :--- | :--- |
| **M0 工程初始化** | 本地已装 `moon`；确认仓库命名 | `moon new` 初始化模块，建立 `src/model`、`src/flow`、`src/solver`、`src/io`、`src/cmd/main` 骨架与 `moon.mod.json` | — | `moon check && moon test` | 已完成。独立 `git init -b main`；4 个核心包和 Native CLI 骨架；`moon check && moon test` 通过（骨架 0 项测试）；`moon build --target native` 通过；已创建公开 GitHub 仓。 |
| **M1 模型与校验器** | M0 | 实现 `TableSpec`、`Int64` 定点刻度缩放（含负数向下取整）、`validate_spec` 与独立校验器 `verify` | R2, R3 | `moon test`（覆盖正负数缩放、锁定校验、行总和 $\neq$ 列总和报错） | 已完成。`moon check && moon test` 通过（5/5）；覆盖精确定点、负数与 Int64 边界、锁定及边际输入、独立核验和篡改摘要。 |
| **M2 最小费用流核心** | M0 | 实现标准最小费用最大流（Johnson 势能 + Dijkstra）与残量网络最小割可达集合提取 | R1, R4 | `moon test`（含负边权、无可行流最大流不足、最小割提取单元测试） | 已完成。`moon check && moon test` 通过（8/8）；新增 3 项流测试，覆盖负费用改派、残量最小割、确定性平局与流量上限。 |
| **M3 受控舍入求解与穷举对拍** | M1, M2 | 实现残差平移规约 `solve`、零保护、锁定单元格、最小割冲突诊断；编写小表穷举最优 Oracle 测试与 500 组随机 Cox–Ernst 性质测试 | R1, R2, R3, R4, R5 | `moon test` 全绿（小表 100% 最优 + 500 随机表零违约） | 已完成。`moon check && moon test` 通过（19/19）；192 组小表与独立穷举的可行性和精确最优值一致；固定种子 500/500 无锁表可行并通过 `verify`；显式与自动最小割、局部和总额缺口通过。JS、Wasm GC 各 19/19，Native 构建通过。 |
| **M4 CSV CLI、OR-Tools 对拍与交付文档** | M3 | 实现极简 CSV 读写与 `round`/`verify` CLI；编写 `scripts/oracle_ortools.py` 对拍 30 组大表；补齐 `README.md` 运行样例与验收记录 | R6 | `moon check && moon test` + `python3 scripts/oracle_ortools.py` 全通过 + CLI 端到端样例通过 | 已完成。`moon check`（0 warning）；`moon test` Native `27/27`、JS `24/24`、Wasm-GC `24/24` 全通过；`moon build --target native` 通过；`scripts/oracle_ortools.py`（OR-Tools CP-SAT 独立整数变量建模）`30/30` 通过（20 OPTIMAL 精确整数目标一致，10 INFEASIBLE 一致）且 CLI 端到端 `9/9` 通过；`examples/` 4 组样例与 `README.md` 复现命令已补齐。 |

## 交付后的维护记录

- **Gate 2 已通过**。基线验收结论及 R6 证据见 [REVIEW.md](REVIEW.md#gate-2最终交付模拟评审m4-结束后)。
- **2026-12-03，验收复现**。对拍直接检查导出的 CSV，并用重算的整数误差对照 OR-Tools。Linux CI 工作流已配置固定版本的依赖和 30 组对拍。README 补齐构建、CSV 格式、CLI 样例、对拍环境与许可证入口。
- **本机验证**。三个后端的 `moon check` 与 `moon test` 均通过 `--deny-warn`，测试分别为 Native 34/34、JS 30/30、Wasm-GC 30/30。Native 构建、README 四组样例、OR-Tools 30/30、CLI 11/11 及四种尺寸 benchmark 均通过。独立环境复跑了 CI 的对拍步骤，并验证了错误小数位、标签和锁定格会被拒绝。

- **2026-12-27，12 月验收标准升级（`moonc >= 1.0.0-rc3` & `mooncakes.io`）**。
  - 修复 `src/flow/flow.mbt` 在 `moonc v1.0.0-rc3` 下的 `pub_struct_all_private` 告警，`moon.mod` 启用 `source = "src"`、补齐 `keywords` 与 `readme = "README.mbt.md"`，新增 `.moonignore` 与全包 `pkg.generated.mbti`。
  - 新增根门面 `src/tabround.mbt`、可执行文档 `README.mbt.md`（`README.md -> README.mbt.md`）与 CLI `--version`/`-V`，CI 升级至 `ubuntu-24.04` + `macos-latest` 双平台矩阵（断言 `moonc >= 1.0.0-rc3`、`moon fmt && moon info`、`--target all` debug/release 全绿与完整 OR-Tools 对拍）。
  - 本机实测（`moonc v1.0.0-rc3+59b6157b9`）：`wasm` / `wasm-gc` / `js` 各 33/33、`native` 37/37（debug & release 均 0 警告），`moon package --list` 打包归档干净。

## 最终交付物及复现入口

- 纯 MoonBit 库包（`moon check && moon test` 零外部依赖一键验证）
- Native CLI（`examples/` 下的典型冲突表、百分比表、锁定表、无解表 4 个样例）
- OR-Tools 外部基线对拍脚本（`scripts/oracle_ortools.py`）与实测报告
