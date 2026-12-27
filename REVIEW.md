# tabround 验收审查记录（REVIEW）

> 本文件仅由**策划/方向/验收对话（Antigravity）**维护，作为与实现对话（Codex）之间的唯一验收放行与返工清单。

## Gate 0：立项前审查（PROPOSAL + PRD）

- **状态**：通过（2026-11-29）。放行实现对话启动 M0–M3。
- **申报口径**：按官方的一页项目说明准备 `PROPOSAL.md`，覆盖四项季度评分维度及各自对应的验收证据。项目按原创数据处理项目申报，拟采用 MIT。报名表仍需填写有效公开仓库链接，建仓属于 M0；报名、审核和验收以官方通知为准。[赛事规则](https://moonbitlang.github.io/Hackathon2026/)
- **名称查重**：2026-11-29 查询 Mooncakes 公开模块全量接口，核对 4,139 条模块记录。未发现以 `tabround` 为模块名的记录，以模块名、关键词和描述检索 `controlled rounding`、`balanced rounding` 和 `受控舍入` 未发现直接同类。拟使用 `z2823253773-p/tabround`，以发布时复查为准。[Mooncakes 模块索引](https://mooncakes.io/api/v0/modules/all)
- **需求复核**：`R1–R6` 已定义输入、动作和可判定结果。显式边际成对提供；自动边际共同求解并固定整表最近刻度；锁定、超精度与溢出、局部与全局无解、相同配置核验均有明确契约。小表最优值和 OR-Tools 对拍按精确整数比较。
- **实现交接**：`TECH_DESIGN.md` `2` 仍含早期通用带下界循环流描述。实现以 `AGENTS.md`、`PRD.md` 和技术方案 `3–4` 的平移规约为准。锁上界的格以锁定值作基准。自动模式可通过两个额外的进位预算节点满足行列区间与固定总流量，沿用标准非负容量最小费用最大流。M0 同步技术方案与 CLI 约定。Gate 1、Gate 2 按实测结果判定。

## Gate 1：核心算法闭环审查（M3 结束后）

- **状态**：通过（2026-11-29），放行 M4。
- **审查基线**：提交 `9d7050a022ff2d00b3670c39836cd7d673ee3789`。从该提交导出干净快照，在独立临时目录运行 `moon check && moon test`。Moon CLI 版本为 `0.1.20260713`，Native 检查通过，测试 `19/19` 通过。
- **独立对照**：另以 Python 枚举 240 组固定种子小表（种子 `413997`，矩阵为 `2×2` 至 `3×4`），覆盖显式及自动边际、正负原值、锁定上下界及偏移后的显式目标。168 组可行表的输出矩阵、行列合计和整数目标值均与穷举最优解一致；72 组无解表均返回 `Infeasible`。

| 验收项 | 判定 | 复核证据 |
| --- | --- | --- |
| R1 | 通过 | 逐格舍入列合计为 `[2, 4]`，指定行列目标后均为 `[3, 3]`，误差精确为 `2.0`，重复求解一致。[求解测试](src/solver/solver_test.mbt#L1) |
| R2 | 通过 | 自动百分比表保留零格、合计精确为 `100.00`，通过独立核验。解析测试覆盖带符号十进制、超精度、`Int64` 端点及溢出。[百分比测试](src/solver/solver_test.mbt#L33) · [模型测试](src/model/model_test.mbt#L1) |
| R3 | 通过 | 锁定 `(0, 0) = 2` 后唯一结果为 `[[2, 1], [1, 2]]`。越界、重复、非相邻锁定及篡改锁定结果均被拒绝。[求解测试](src/solver/solver_test.mbt#L23) · [锁定与核验测试](src/model/model_test.mbt#L59) |
| R4 | 通过 | 显式最小割为可达行 `[0, 1]`、可达列 `[0]`、缺口 `1`。另验证自动模式最小割、行列局部缺口、整表缺口、总额不等及边际缺失的错误分类。[诊断测试](src/solver/solver_test.mbt#L50) |
| R5 | 通过 | 仓库内 192 组小表的可行性及精确最优值与穷举一致，500 组固定种子无锁表全部可行并通过 `verify`。单行单列、正负半刻度、最近值边际冲突、两原始单位的费用差和可行次优解核验均有断言。[穷举与性质测试](src/solver/oracle_test.mbt#L102) · [边界测试](src/solver/solver_test.mbt#L140) |

- **实现审查**：以 floor 或锁定值为基准，只为可变格建立单位容量边。自动模式的预算边使满流同时满足行列区间与整表总额。费用、容量、势能和距离均以 `Int64` 运算，平局由确定的节点和边顺序处理。`verify` 重新检查约束和摘要，且独立于流求解。包结构符合四个核心包和薄 CLI 的分工，核心依赖为 MoonBit 标准库。[求解器](src/solver/solver.mbt) · [流算法](src/flow/flow.mbt) · [核验器](src/model/model.mbt#L183)
- **交接**：实现对话可启动 M4。CLI、CSV 端到端和 OR-Tools 30 组对拍纳入 Gate 2。

## Gate 2：最终交付模拟评审（M4 结束后）

- **状态**：通过（2026-11-30）。R6 达标，放行将实现和本验收记录提交并推送到公开仓库。
- **审查基线**：`1651c757a71a49cf18f7ca77662c2c83172ef92f` 的干净导出快照。环境为 macOS arm64、Moon CLI `0.1.20260713`、OR-Tools `9.15.6755`。
- **构建与测试**：`moon check` 通过，`moon test --target native` 通过 27/27，`moon test --target js` 和 `moon test --target wasm-gc` 各通过 24/24，`moon build --target native` 通过。Native CLI 和三后端核心库的复现入口见 [README.md](README.md)。
- **R6 CLI**：从构建产物独立运行 4 组样例。经典冲突表行列合计均为 `[3, 3]`、精确 `L1 = 2.0`；百分比表保留零格和两位小数，总额精确为 `100.00`；锁定表输出唯一矩阵 `[[2, 1], [1, 2]]`。这三组均用相同选项完成 `round → verify`（退出码 0）。无解表退出码为 1，最小割可达行 `[0, 1]`、可达列 `[0]`、缺口 `1`，确认不会创建新输出或改写已有输出。篡改锁定值、标签顺序错位和偏离网格均返回 1；坏 CSV、非法 UTF-8、错误参数、读写失败及输入输出同文件均返回 2。另实测 UTF-8 标签和 CRLF 输入。
- **R6 外部基线**：`/tmp/tabround-ortools-venv/bin/python scripts/oracle_ortools.py` 完整通过，固定种子 `20261130` 的 30 组 `10×10`–`30×30` 表中，20 组 `OPTIMAL` 的整数目标值完全一致，10 组 `INFEASIBLE` 的判定完全一致且均未生成结果。脚本附带的 CLI 检查通过 9/9。CP-SAT 用整数明细变量、绝对误差约束和行列和直接建模。另从实际 CSV 独立重算 20 组可行结果的网格、锁定、边际与整数误差，均与对拍记录一致。[对拍脚本](scripts/oracle_ortools.py)
- **交付状态**：GitHub 仓库可公开访问，验收时远端 `main` 位于 `9d7050a`，M4 实现和本地验收记录可随本次交付一并推送。[公开仓库](https://github.com/z2823253773-p/tabround)

### 季度赛模拟评分

按官方四项各 25 分标准作内部模拟评分，合计 **89/100**。[赛事评分标准](https://moonbitlang.github.io/Hackathon2026/)

| 官方维度 | 模拟分 | 证据与判断 |
| --- | ---: | --- |
| 工程深度与实现强度 | 23/25 | 纯库与 Native CLI 贯通，四组样例、错误退出和结果核验可复现。Native 运行证据覆盖 macOS arm64。 |
| 技术贡献与攻关 | 23/25 | 将带锁定的二维舍入转化为单位容量的进位分配，用整数费用处理负数和近似平局，用残量最小割解释全局冲突。技术说明记录了原理和首版边界。 |
| 生态增量 | 20/25 | 提供 MoonBit 可复用的二维受控舍入、独立校验与冲突诊断接口，核心库经三后端验证。外部证据已验证正确性，应用证据目前以报表示例为主。 |
| 开发与验证能力 | 23/25 | 提交、路线图和两轮独立审查可追踪。小表穷举、固定种子性质测试、三后端回归、真实 CLI 和 CP-SAT 构成多层验证，当前由命令行复跑。 |

MIT 许可证与方法来源均已随仓库提供。[许可证](LICENSE) · [项目说明](PROPOSAL.md)

## 12 月验收准备复核（2026-12-27，`moonc >= 1.0.0-rc3`）

- **工具链升级**：全仓升级至 `moon 0.1.20261218` / `moonc v1.0.0-rc3+59b6157b9`，`moon.mod` 配置 `source = "src"`、`readme = "README.mbt.md"`、`keywords` 与 `z2823253773-p/tabround` 命名空间（对齐绑定至 `byhenryz` 的 Mooncakes 账号），新增 `.moonignore` 与全包 `pkg.generated.mbti`。
- **根门面与文档测试**：新增 `src/tabround.mbt` 根门面包与 `README.mbt.md` 可执行 `mbt check` 示例，CLI 补充 `--version`/`-V`。
- **四端全量验证**：`moon fmt && moon info` 干净，`moon check --target all --deny-warn`、`moon test --target all --deny-warn` 与 `moon test --target all --release --deny-warn` 全绿（`wasm`/`wasm-gc`/`js` 各 33/33，`native` 37/37），`moon build --target native --release --deny-warn` 与双平台 CI（`ubuntu-24.04` + `macos-latest`）配置完成。
