# tabround Agent 协作规则（AGENTS.md）

## 1. 构建与测试命令

```bash
moon fmt && moon info
moon check --target all --deny-warn
moon test --target all --deny-warn
moon test --target all --release --deny-warn
moon build --target native --release --deny-warn
python3 scripts/oracle_ortools.py --bin ./_build/native/release/build/cmd/main/main.exe
```

## 2. 架构与编码硬约束（反屎山）

- 严格遵守 `TECH_DESIGN.md` 中的 **根门面 + 4 核心模块 + 1 薄 CLI** 划分：`src/`（根门面）/ `model` / `flow` / `solver` / `io` / `cmd/main`，不要拆出额外抽象层。
- **核心化简不要改歪**：受控舍入通过 $y_{ij} = lo_{ij} + \delta_{ij}\ (\delta_{ij} \in \{0,1\})$ 规约为标准非负容量二分图最小费用最大流，禁止手写复杂难调的通用上下界循环流。
- **全程整数算术**：`flow` 与 `solver` 内部严禁使用 `Double` 比较费用或残余容量；仅在输入解析和输出展示边界转换。
- **零外部运行时依赖**：`moon.mod` 核心库禁止引入外部包（标准库 `moonbitlang/core` 除外），CLI 仅使用最小文件/参数读写。
- **先写测试再写实现**：每个里程碑优先补充 PRD 对应验收项（`R1..R6`）测试，拒绝刷无意义代码。

## 3. 双对话分权与三闸门交接规则

- **本目录为独立 Git 仓库**：单独 `git init` 并对接独立公开 GitHub 仓；规划与审查文档一并公开提交。
- **严格读写分权**：
  - **策划验收对话（Antigravity）**：只写 `PROPOSAL.md`、`PRD.md`、`REVIEW.md`、`README.md` 概览；对 `src/`、`scripts/`、`examples/` **严格只读**（只审查并运行验证命令）。
  - **实现落地对话（Codex 优先，额度耗尽由 Antigravity 接棒）**：写 `src/`、`scripts/`、`examples/`、`TECH_DESIGN.md`、`ROADMAP.md`；**严禁私自修改 `PRD.md` 或 `PROPOSAL.md`**。
- **3 个固定验收闸门**：
  - `Gate 0`：策划验收对话定稿 `PROPOSAL.md` 与 `PRD.md` 后，实现对话启动 M0–M3；
  - `Gate 1`（M3 结束）：实现对话更新 `ROADMAP.md` 交卷 → 验收对话审查并写 `REVIEW.md` 放行 M4；
  - `Gate 2`（M4 结束）：实现对话完成 CLI 与 OR-Tools 对拍交卷 → 验收对话终验放行。
- **每里程碑必做**：运行 `moon check && moon test`，把实测命令与结果写入 `ROADMAP.md` 并提交聚焦 commit；接棒方只从首个未完成里程碑续做。
