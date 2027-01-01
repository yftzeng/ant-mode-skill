[English](README.md) | [繁體中文](README.zh-TW.md) | 简体中文

# ant-mode

一个以证据为先的工程实践 Claude Code plugin。在选择加入的仓库（有 `.ant/config`）里，SessionStart hook 会把每个涉及多个文件、需要设计决策或原因不明的任务交给
`ant-mode` skill；其他地方则等你输入 `/ant-mode`。skill 会设定等级、修订有版本的 Gherkin 功能规格，并以仓库 gauntlet 的一次全新运行报告
EVIDENCE。能写成脚本的规则就写成脚本：skill 的规则表逐条写出执行该规则的命令，或标上“judgment”。

灵感来自 [old-coder](https://github.com/AmazingAng/old-coder)（SPEC ->
GAUNTLET -> EVIDENCE），并由 `lastline` kit 发展而来（最后一行就是判决，判决就是一个文件）。测量检查清单、单一指标循环、bug
处理流程与多模型审查改写自 [pstack](https://github.com/michael-denyer/pstack-claude)（MIT）。每段改写文本读取时所依据的上游 commit 记录在 `UPSTREAM.tsv` 中；`ant upstream status` 会列出哪些上游此后有更新，并附上对比链接。

## 与 pstack、old-coder 的比较

| 对比项 | **ant-mode** | pstack | old-coder |
|---|---|---|---|
| 形式 | Claude Code plugin：SessionStart 路由 + skill + `ant` 命令 + vendor 进项目的 kit | 大量 skill、playbook、原则与子 agent（约 34 个 skill、24 条原则、22 个 playbook） | 单一 skill（纯 markdown），另附 API 设计 skill |
| 适用工具 | Claude Code（需要 bash、git） | 以 Cursor 为主，也支持 Claude Code | Claude Code、Codex CLI、Cursor、Aider 等任何 agent |
| 核心理念 | **Prove it**：每一句“完成／通过／没问题”都要点名能看到它的检查，并说明出问题时它会不会变红 | “想走得快，先往深处走”；不做事前规划 | 不读代码，让它跑过关卡；信任从“检查”转移到“约束” |
| 按风险分级 | 4 级；第 4 级为信任边界（认证、授权、支付、租户隔离、密钥、审计） | 未提及 | 3 级（第 3 级：支付、认证、数据丢失、并发、公开 API） |
| 规格（BDD） | Gherkin 功能规格，有版本、场景编号、只能追加的修订记录；先找现有规格修订，新增要说明理由；由 `ant spec lint` 检查 | 不做事前规格（“最好的规格就是代码”） | Gherkin 规格或测试清单，写代码前由人批准 |
| TDD 红绿 | 每个场景一个测试，先看到它因正确的原因失败；一开始就通过的，用变异证明它是空的还是本来就已实现 | 修 bug 时先写失败的测试（`/tdd`） | 红 → 绿 → 重构，新测试必须先失败 |
| 验证关卡 | `ant gauntlet suggest` 按项目建议关卡；`ant gauntlet lint` 拦下会吞掉失败、不可能变红的关卡 | 未提及固定关卡 | 一套固定关卡（覆盖率、类型、lint、复杂度、随机顺序等） |
| 变异测试 | `mutants.sh` 证明每个变异确实跑过且已还原；新检查要先被变异打红一次才算数 | 未提及 | 有，优先用现成工具，手动作为备选 |
| property-based 测试 | 可选 | 未提及 | 有 |
| 多模型审查 | 审查者由项目配置 `.ant/config` 按等级决定（`ant review plan`），作者不能自选；第 3、4 级另加由作者自己运行、全新 context 的安全审查；有轮数下限与“修了没验”记录 | 有，`/interrogate` 让不同模型攻击 diff | 第 3 级自我对抗；全新 context 的独立验证（实验性，最多两轮） |
| 证据报告 | `ant evidence`：同一份源代码、一次全新运行；每个场景必须对应到测试；没跑的关卡要写明类型 | 无固定格式（原则：对真实产物验证） | 有：一次全新运行、数字全部贴出、跳过的关卡附理由 |
| **规则怎么执行** | **规则表逐条写出由哪个命令执行，做不到的标“judgment”；同一个错误第二次出现，就改成脚本或门禁** | 大多为文字；有“把教训编进结构”原则，`/correct` 维护规则与执行方式对照表 | 大多为文字；要求关卡脚本 fail-closed，并放入已知会失败的反例 |
| commit 门禁 | `commit.sh`：gate 绿了才 commit、只提交列出的路径；pre-commit hook 拦截裸 commit；红灯 commit 必须标 `(red)` | 未提及 | 未提及 |
| 长任务与判决 | `detach.sh`、`logged.sh`：长任务能撑过命令超时，判决写成文件；禁止把 gate 接到 `tail` | 未提及 | 未提及 |
| 多 session、共享分支 | `ant push-scope` 列出分支上不是自己做的、或没过 gate 的 commit；commit 只提交自己的路径 | 有：多 agent 并行、session 交接、worktree 清理等 playbook | 在 spec 中声明隔离方式（worktree 或分支） |
| 部署后验证 | `ant post-deploy`：线上运行的就是发布的 commit，且 post-deploy 检查通过；`ant stale` 区分“修了没部署”与“已部署”；紧急修复走 `ant hotfix`，记录下来并事后补回 | 有：把 PR 推到可合并（`babysit`）、自动合并 | 未提及 |
| 记录文件 | 5 种，互不替代：功能规格、术语表、教训、决策记录、backlog；编号由命令分配，有大小上限与 lint | 决策记为 TSV（`/show-me-your-work`）；规则对照表 | spec 与证据报告 |
| 数字的验证 | 测得的数字先说明限制因素、跑了几次、范围，否则标“无定论” | 有：“解释这个数字”原则、benchmark 清单 | 未提及 |
| 完成的定义 | 数据 → API → UI 垂直切片、目标角色能找到入口、界面只显示后端真正允许的、所有语言区域、UI 实际走过一遍（否则写“UI 未验证”及原因） | 原则：对真实产物证明它能用 | 关卡没过就不算完成 |
| 交互状态 | 用户看得见的变更必须覆盖理想、空白、错误、部分、加载、上限、切换角色、中断等状态 | 未提及 | 改动 UI 时加 UI 关卡（axe、截图比对、Lighthouse） |
| token 用量 | `ant usage` 检测突增并可暂停；`ant claude-batch` 是有预算上限的精简版 `claude -p` | 用户设置推理预算，按角色分配模型 | 按风险调整投入 |
| 上游出处 | `UPSTREAM.tsv` 记录每段改写来自哪个上游的哪个 commit；`ant upstream status` 检查上游是否有更新 | — | — |
| 安装 | `/plugin marketplace add yftzeng/ant-mode-skill` | `/plugin marketplace add cursor/plugins` | `npx skills add …` 或复制到 `.claude/skills/` |
| 许可证 | MIT | MIT | MIT |

pstack 一栏以 [cursor/plugins](https://github.com/cursor/plugins/tree/main/pstack) 主分支的 README 为准；ant-mode 改写时参考的是 [michael-denyer/pstack-claude](https://github.com/michael-denyer/pstack-claude) 的 Claude Code 版本，0.10.0 起也参考 cursor/plugins 本身（commit 记录在 `UPSTREAM.tsv` 中）。old-coder 一栏以 [AmazingAng/old-coder](https://github.com/AmazingAng/old-coder) 的 README、SKILL.md 与 references/gauntlet.md 为准。“未提及”表示该项目的文档没有写，不代表不能做。比较日期：2026-11-28。

## 安装

不需要在任何官方目录上架：这个仓库本身就是自己的 plugin marketplace（`.claude-plugin/marketplace.json`），所以只要它是公开的，下面任一方式都能用。需要 bash 3.2+ 和 git。

**在 Claude Code 中**

```text
/plugin marketplace add yftzeng/ant-mode-skill
/plugin install ant-mode@ant-mode
```

**在终端中**（`--scope user` 为默认值，作用于这台机器上的所有项目；`--scope project` 记录在仓库的
`.claude/settings.json` 中；`--scope local` 记录在你未纳入版本控制的 `.claude/settings.local.json` 中）

```sh
claude plugin marketplace add yftzeng/ant-mode-skill
claude plugin install ant-mode@ant-mode --scope user
```

**从 clone 安装**，例如要固定某个 commit 或离线使用

```sh
git clone https://github.com/yftzeng/ant-mode-skill.git
claude plugin marketplace add ./ant-mode-skill
claude plugin install ant-mode@ant-mode
```

**用量守卫是可选的。** 同一个 marketplace 的第二个 plugin，会在某个 session、fork 或批处理脚本快速消耗 token 时告警。它在每次工具调用时都运行一个 hook，所以单独安装；没有 ant-mode 也能用：

```sh
claude plugin install ant-usage@ant-mode
```

**不安装，只试用一个 session**

```sh
git clone https://github.com/yftzeng/ant-mode-skill.git
claude --plugin-dir ./ant-mode-skill
```

更新：先运行 `claude plugin marketplace update ant-mode`，再运行
`claude plugin update ant-mode@ant-mode`；卸载：`claude plugin uninstall ant-mode@ant-mode`。由 `ant init` vendor 进仓库的 kit
会一直留在那里，直到你删除它（`ant doctor` 会报告落后于 plugin 的副本）。

仓库以 `.ant/config` 选择加入，`ant init` 会写好它。那里的 session 会收到路由指令和 `ant` 命令的路径；其他仓库只会看到一行说明，以该仓库自己的指令为准。想在所有地方都启用，就在 `~/.claude/ant-mode/config` 写入 `routing=always`。在你要处理的仓库中：

```sh
<plugin>/bin/ant init      # vendor the kit into scripts/, write .ant/config, install the hook
<plugin>/bin/ant doctor    # check the copy, the hook and this machine
```

**锁定仓库运行的 ant**（可选）。`ant init` 也会 vendor `scripts/ant`：只有当
ant-mode 正是 `.ant/config` 锁定的那一份才运行它——`ant_mode_version=` 须等于它的
`VERSION`，`ant_mode_tree=` 须等于其 payload（ant 加载的文件：`bin/`、`libexec/`、
`kit/`、`skills/`、`hooks/`、`agents/`、`plugins/`、`.claude-plugin/`、`VERSION`）的哈希，
所以只改文档的 ant-mode commit 不会移动任何锁定。依次查找 `$ANT_HOME`、已安装的 plugin、
`~/ant-mode-skill`；找不到 exit 127，找到但都不是锁定的那份 exit 126（payload 内新增、修改、
无法读取的文件，或其中的链接、FIFO、`.git`、`.gitattributes`、散落的 `.pyc`，以及根目录的 `.gitattributes` 都算），从不静默放行。用
`scripts/ant --tree-hash <ant-mode 目录>` 取得锁定值（stderr 会列出哈希的集合），
gate 与文档改为调用 `scripts/ant <cmd>`。自己手写过启动器的仓库改用 vendor 的这份
（`ant init` 不覆盖它没写过的文件并指名它；在你删掉它并重跑 `ant init` 之前，`ant doctor`
报告为 drift），并更新 `ant_mode_tree=` 一次：旧的整棵树哈希与 payload 哈希不同。

你自己的 `CLAUDE.md` 仍然优先：语言、项目事实和团队约定都放在那里（可以从
`skills/ant-mode/templates/CLAUDE.project.md` 开始）。

## 目录结构

| 路径 | 内容 |
|---|---|
| `hooks/` | SessionStart：选择加入的仓库打印 `routing.md` + `ant` 的路径（小于 2 KB），其他地方只打印一行；Stop：暂停中的审查，`review_stop_hook=on` 才开 |
| `skills/ant-mode/SKILL.md` | 循环、等级、规则，以及每条规则由什么执行，小于 12.5 KB |
| `skills/ant-mode/templates/` | 一份功能规格、gauntlet.conf、一份项目 CLAUDE.md |
| `skills/ant-mode/references/workflow.md` | 循环的细节：目录布局、一个变更从发现到 commit、原因不明的 bug、两个开关 |
| `skills/ant-mode/references/orchestration.md` | 以全新 agent 进行长时间工作：每个阶段一个并留下状态文件、超过 `usage_ctx_handoff` 时的交接、插件的 agent 与其压缩窗口、两个 checkout 共用一份记忆 |
| `agents/` | 插件的 `ant-worker` 与 `ant-reviewer` agent，在交接点压缩；`ant-finder` 是便宜的只读位置搜索，结果由调用者再验 |
| `bin/ant`, `libexec/` | init、doctor、spec、change、evidence、gauntlet（lint、suggest）、review（setup、plan、usage、decide、resume）、stale、post-deploy、push-scope、record、usage（report、check、ack、statusline-tap）、claude-batch、brief、verdict（tree、record、check、prune）、nightly（status、set、run、schedule、line）、backlog（show、table、timeline、check、config）、status、metrics、pending |
| `.ant/work/`（在你的仓库中） | 会忽略自身（`ant init` 会写入它的 `.gitignore`；你的 `.gitignore` 永远不会被修改）。存放一个变更的 base、批准、跳过项、笔记与 EVIDENCE，以及 kit 写出的所有日志（`.ant/work/logs/`，或 `.ant/config` 中的 `logs_dir=`）。功能规格与决策记录纳入版本控制；`scripts/commit.sh --change <name>` 会把批准、场景、判决与决策追加为 trailer |
| `specs/features/*.md` | ant-mode 自己的 Gherkin 功能规格；测试用 `# @S-<feature>-NNN` 注释标签标出它们的场景。0.9.3 及以前的修订记录写于 ant-mode 迁移到这里之前，它们所依据的决策记录没有一起迁移过来。这个仓库自己的 `.ant/config` 让 `ant spec lint` 检查它们，`ci.sh` 会运行 |
| `docs/backlog.md` | ant-mode 自己的 backlog，采用 `ant backlog` 读取的通用格式 |
| `test/mutants/*.list` | 守卫机制自己的变异：`kit/scripts/mutants.sh -f test/mutants/libexec.list -- bash test/ant.test.sh`（`mutants-sh.list` 要对一份副本运行；需要几分钟，所以不在 `ci.sh` 中） |
| `skills/ant-mode/references/gauntlet.md` | 各生态的关卡层级（Rust 包含 miri），以及每条 gauntlet 规则由什么执行 |
| `skills/ant-mode/references/measure.md` | 一个测得的数字成为证据之前要回答的七个问题；多轮之间只看一个指标 |
| `skills/ant-mode/references/review.md` | 第 3-4 级审查：由作者以外的模型审同一份 diff、失败模型、什么会拦下与什么被舍弃、注释、主审的五个分类、`review.md`；`ant review setup|plan`；`ant setup` 涵盖每一项由人决定的设置 |
| `skills/ant-mode/references/nightly.md` | 可选的夜间模块：首次使用的提问、`.ant/nightly.conf`、通知渠道及其密钥 |
| `skills/ant-mode/references/backlog.md` | backlog 排序：Domain / Dependence / Impact、Fastest 与 Optimal、批次切点、表格与费用栏、时间线；每个仓库特有的写法都是 `.ant/config` 里的 `backlog*` 键（`ant backlog`） |
| `skills/antchup/` | 进度汇报 skill（`/antchup`、「排程?」）：先是各计划一表（未完成、今天完成、现况；数字来自 `ant backlog show --plans-md`）与接下来的顺序，再是什么在等你、每件交办的结果、以时间线呈现的排程、只有你能做的决定；事实来自 `ant status`。改编自 pstack 的 ketchup，MIT 授权声明在其 `NOTICE` |
| `skills/backlog/` | backlog 排序 skill（`/backlog`、「接下来做什么」）：把 `references/backlog.md` 变成可直接下的指令；方法只在那一份文件里 |
| `kit/scripts/` | 由 `ant init` vendor 进仓库：commit.sh + hook、logged.sh、detach.sh、mutate-check.sh、mutants.sh、sigpipe-scan.sh、gate-stdout.sh、modelcheck.sh、ui-walk.sh、probe.sh、一个最小的 precommit.sh，以及它们的测试；_backlog_ranking.py 与 _backlog_dangling_shas.py，仓库自己的 lint 也能运行的 backlog 计数与引用检查 |
| `ci.sh` | 这个 plugin 必须通过的所有检查；最后一行为 `ant-mode ci: ALL PASS` |

kit 是复制进仓库，而不是从 plugin 运行：仓库的 gate 和 CI 会调用这些脚本，而放在 plugin
里的脚本，会在 plugin 被移除的那天让每个调用方都失效。

## 0.20.17 的变更

- `ant push-scope` 只在其他 checkout 的 last-gate 记录所记的 commit 属于本 checkout 的历史(是 HEAD 的祖先)时才采用,所以它运行过的 gate 与背后的文件都在要推送的内容里;在 worktree 分支上放宽 gate、又没进入 HEAD 的记录不会放行任何 commit(feature commit,S-commit-020)。被其他 checkout 记录放行的 commit 会标出 `-- cleared by <checkout>'s record`。本 checkout 自己的记录照旧。
- kit 脚本没有变:有钉版的仓库重新钉版,不必重新 vendor。

## 0.20.16 的变更

- `ant push-scope` 读取同一个 clone 每个 checkout 的 last-gate 记录(feature commit,S-commit-020):在另一个 worktree 或主 checkout 通过的 gate,现在不论 push-scope 在哪里运行,都算数。其他 checkout 的记录与本 checkout 的读法相同(位于该 worktree 内的普通文件、在那里没有被 git 跟踪、最多 4096 bytes),而且只认完整的 commit id;git 旧于 2.36 时不读其他 checkout,并且明说。
- 没有 upstream、没有 `origin/<branch>` 也没指定 base 时,`ant push-scope` 与 origin 的默认分支比较(`origin/HEAD`,否则 `origin/main`,再否则 `origin/master`,一律是远程跟踪 ref,不会是 tag),并在单独一行写出。指定的 base 解析不到时照旧停下。
- kit 脚本没有变:有钉版的仓库重新钉版,不必重新 vendor。

## 0.20.15 的变更

- SubagentStop hook 把卡住的 worker 送回(feature stuck-hook,S-stuck-hook-001..006):`.ant/config` 设 `stuck_hook=on` 时,sub-agent 结束时若它自己的 detach job(它自己 transcript 里的「detach: started」行)有 `.pid` 没有 `.rc`,或它第一个提示指定的 status 文件第一行不是 LANDED、BLOCKED 或 READY,就带着原因送回。harness 会为它自己的后台工作唤醒的 worker 放行。每个 agent 至多送回 `stuck_hook_max` 次(默认 3,上限 10);只读文件,不跑任何命令或测试,出错一律放行。没设这个 key 时一切照旧。
- `ant workers` 只读列出最近结束但没完成的 worker:status、log 多久没动、job 是否还在跑(`--hours`、`--dir`)。
- kit 脚本没有变:有钉版的仓库重新钉版,不必重新 vendor。

## 0.20.14 的变更

- `ant wt land` 经 `wt_land_cmd=` 整个交给仓库自己的 land(feature wt,S-wt-009):只读 main checkout 的 `.ant/config`(worktree 的分支不能指定自己的 land),只在你信任的仓库执行,拆成字词、不经 shell,从 main checkout 以 exec 取代 `ant`,所以 pid、信号、输出与 exit status 都是 land 的。`land` 之后的字词原样传入,只有 `-F` 后面的相对路径会依你所在的目录换成绝对路径。kit 自己的检查、claim、应用与 commit 都不跑。没设这个 key 时一切照旧。
- kit 脚本没有变:有钉版的仓库重新钉版,不必重新 vendor。

## 0.20.13 的变更

- `ant wt` 多两个 key 接仓库自己的判断,只在你信任的仓库里执行,拆成字词、不经 shell(feature wt,S-wt-007、S-wt-008):`wt_check_cmd=` 整个取代 `ant wt check`(输出与 exit status 都是它的);`wt_landed_cmd=` 取代 `rm` 自己的未提交与主线检查:在名称与 worktree 检查之后、删除任何东西之前,以 `<name> <path>`(与 `--force`)执行;exit 0 表示工作已落地(或同意丢弃)且 worktree 已准备好(归档、git 删不掉的缓存),rm 以 `--force` 的方式删除;1 什么都不删,加 `--force` 也一样;其他 status 为 exit 2。没设这两个 key 时一切照旧。
- 规则表要求:改动纯粹的解析、排序或金额函数时至少加一个 property test(judgment;S-gauntlet-028)。
- kit 脚本没有变:有钉版的仓库重新钉版,不必重新 vendor。

## 0.20.12 的变更

- `ant wt new|check|test|land|rm <name>`(feature wt,docubank `scripts/wt.sh` 的通用部分):一个变更的短期 worktree,位于 `<parent>/<repo>-wt-<name>`、分支 `<name>`。`new` 从主线建立并执行 `wt_setup_cmd=`;`test` 在其中执行 `wt_test_cmd=`;`check` 列出超过 `wt_max_age_hours=`(默认 24)、有未提交改动、落后主线,或已落地可 rm 的 worktree(只警告);`land` 在 `wt_claim=`(默认 `main-busy`)认领下,通过 `scripts/commit.sh --change <name>` 把分支以一个 commit 放上主线,拒绝不是基于主线 HEAD 的分支(从不替你 rebase)、有改动的 worktree 或主 checkout,以及改动 `scripts/commit.sh` 或 pre-commit hook 的分支;commit.sh 没有提交时把主 checkout 还原。`rm` 删除 worktree 与分支后执行 `wt_teardown_cmd=`;worktree 有改动,或其分支或 detached HEAD 上有内容不在主线、也不在它的某次落地里的 commit 时拒绝(什么都不删;`--force` 丢弃并列出丢弃了什么)。submodule `ignore=`、diff driver 与 textconv 都不会遮住工作;git 读不了历史时 rm 与 check 会明说(exit 2)。各 key 只在你信任的仓库里执行,拆成字词、不经 shell。kit 脚本没有变:有钉版的仓库重新钉版,不必重新 vendor。

## 0.20.11 的变更

- `ant batch changes | bisect -- <check...>`(feature batch,从 docubank 的 `scripts/batch.sh` 搬来):主线上的完整 gate 红了时,批次就是最新一个 tree 带有 `batch_layer=`(默认 `ci`)通过 `ant verdict` 的 commit 之后的 first-parent commit。`changes` 列出它们与 `batch_trailers=` 指定的 trailer(默认 `Change`);`bisect` 在临时 worktree `<parent>/<repo>-wt-bisect`(自建自删,或沿用本仓库已存在的干净 worktree 并放回原处)以二分法跑你指定的检查,指出第一个失败的 commit 与要跑的 revert。在 HEAD 通过、或在绿色基准也失败的检查会被拒绝并打印最后几行;某次探测让 worktree 变脏、exit 124 以上(超时、无法测、没跑、被杀),或失败且有一行符合 `batch_noverdict=`,就停下、不指认任何 commit。每个仓库同时只有一个 bisect(git common dir 里的锁,直接拒绝、不等待);调用者导出的 `GIT_DIR` 会被去掉。只在你信任的仓库里执行;不执行 `.ant/config` 里的任何命令。kit 脚本没有变:有钉版的仓库重新钉版,不必重新 vendor。

## 0.20.10 的变更

- `agents/ant-finder.md`:只读靠工具,不靠指示。工具只有 Read、Grep 与 Glob,去掉 Bash(0.20.9 允许的 `find` 与 `git log`,其 `-exec` 与 `--output=` 会写文件)。它没有 shell:文件时间、git 历史、进程表、测试、构建、数据库与网络,一律写出命令交给调用者执行。`test/context-diet.test.sh` 把它的 frontmatter 限定为 name、description、model、tools 与 autoCompactWindow 五个键(不得有会加上 Write 与 Edit 的 `memory:`),每行一个 `key: value`,值里不得有 `---`。kit 脚本没有变:有钉版的仓库重新钉版,不必重新 vendor。

## 0.20.9 的变更

- `agents/ant-finder.md`:便宜的只读位置搜索(haiku;只有 Read、Grep、Glob 与 Bash),回答「X 出现在哪里」,结果是 `path:line`。列出每个查询与命中数,从不把否定当事实(「上述查询未找到」),报告 0 条前先跑一次正对照,并说明没搜的范围;结果由调用者再验。不用于审计,也不用于答案是「没有」的问题。
- `SKILL.md` 第 9 节(Compaction):保留这个任务打开过哪些 reference 与指南,继续前重读一次。

## 0.20.8 的变更

- `scripts/ui-walk.sh`:没给 `--base-url` 且 `.ant/config` 有 `walk_up_cmd=` 时,runner 用 repo 自己的命令启动要走查的 app(`<walk_up_cmd> <app>`,stdout 最后一行是 base URL,只接受 `http(s)://<host>[:<port>]`),有 `walk_seed_cmd=` 就运行(打印 `<role>=<文件>` 行,以 `UI_WALK_SEED` 与 `--role` 对应的 `UI_WALK_CREDENTIALS` 交给 walk),走查,并在 up 没失败之后的每个结束路径(含 INT 与 TERM)运行一次 `walk_down_cmd=`。up 或 seed 失败是跑不起来的走查(INCONCLUSIVE);down 失败是清理失败(exit 1)。`<app>` 是 `--app <name>`,否则是 change 名;`--seed <flag>` 传 seed 标志。这些键只在你信任的 repo 运行(`ant.trustedRepo`,与 `ant status` 相同);其他地方在任何东西执行前就拒绝。给了 `--base-url` 或没设这些键,行为不变。钉版的 repo 要重新 vendor `scripts/ui-walk.sh`。

## 0.20.7 的变更

- `scripts/commit.sh`:`.ant/config` 设 `gate_refuse_pipe=on` 时,stdout 是管道(`| tail`、`| cat`、command substitution)的 commit 会在读 `-F -` 或运行 gate 之前 exit 2,所以不运行 gate 的 `--red` 或 covered commit 不会把管道的状态当成自己的结果交回。重定向到文件、终端、`scripts/logged.sh` 与 `scripts/detach.sh` 照旧 commit;stdin 不检查。这个键的其他值会被拒绝并指名。默认关闭。

## 0.20.6 的变更

- `scripts/detach.sh`:发送到后台作业 pid 文件的 HUP、INT 或 TERM 现在会停止整个作业,连同它的子进程。作业以自己的 process group leader 启动,supervisor 把信号转发给那个 group(pid 为备用),所以不转发就退出的 wrapper(例如 `logged.sh`)不再留下仍在运行的子进程。转发信号后,`.rc` 要等 group 清空才写入;超过 `DETACH_TERM_GRACE` 秒(默认 10)仍存活的成员会写进作业 log,再发一次信号会再转发。自己退出的作业照旧立即有 `.rc`。

## 0.20.5 的变更

- `ant evidence --batch` 让生成的 spec index 通过 moved 检查:工作中的 `.ant/config` 与成员分叉点配置里的 `index=` 指向同一路径,且它在成员的 tree 与 HEAD 的 tree 里都是普通文本文件时,各自新增 scenario(因而改写 index)的成员可以合成一批,不再被拒绝为「changed above it in the stack」。其他路径、链接、或被顶层改动的 `index=` 照旧拒绝。`ant spec index` 写不进 index 时 exit 1,批次顶层也会拒绝这次运行写不进或必须改写的 index。
- `ant backlog`:已声明的 plan 若未完成条目全是 review LOW、低优先级(`backlog_low_pri=`,默认 `P3 P4`)或处于时间闸门中,在 `show`、`--plans-md` 与 task 标题显示为 `<name>_low`(`--plans` 多出 `low` 与 `display`),`ant backlog tasks` 把它排在有实际工作的 plan 之后,声明的排名不变。`backlog_low_re=` 与 `backlog_trust_re=` 可调整匹配;信任边界的条目会让 plan 保持实际工作。每个读取端都在下一个标题处结束一个条目,所以后面标题下的时间标记不再挡住上方的条目。

## 0.20.4 的变更

- `scripts/commit.sh` 只在以下条件都成立时才接受 batch land 的 gate cover:`batch_land_env=` 标记等于 main checkout 的 `<logs_dir>/detach` 下 `main-busy.d/owner` 的第一行、该行是 land wrapper 的格式 `wt-land-batch pid <pid> ...`、且 `<pid>` 是这次 commit 正在运行的上层进程。手动取得的 claim、被终止的 land 留下的 claim、链接形式的 `main-busy.d` 或 owner 文件、或未 commit 的 `logs_dir=`(改从 HEAD 的 `.ant/config` 读取)都不再 cover gate,改为运行 gate。被拒绝的未 commit 配置 key 打印的值不含控制字符或 bidi 字符。
- `ci.sh` 在 probe 与各 suite 前 unset `LOGGED_DIR` 与 `DETACH_DIR`,在 `logged.sh` 或 `detach.sh` 下运行与直接运行得到相同结果。

## 0.20.3 的变更

- kit 的 `scripts/ant` launcher 不会再因 `~/ant-mode-skill` 前进超过 pin 住的版本而让所有 consumer 停摆:在没有设 `ANT_MODE_HOME`、默认候选都不符 pin 时,它也会试 clone 已登记的 git worktree(取自 clone 自己的 `git worktree list`,不读全局或系统 git 配置),执行第一个 VERSION 与 payload hash 都符合 pin 的。worktree 若根目录或 payload 属于其他用户或 group/others 可写、到 `/` 为止任一上层目录属于你与 root 以外的用户或在没有 sticky bit 时 group/others 可写、或路径含换行,就会跳过;其他 VERSION 的 worktree 合并成一行计数。没有 `.git` 或 `.git` 损坏的 clone 绝不会列出上层 repository 的 worktree。exit 126 的拒绝信息最后会给出创建方式:`git -C <clone> worktree add --detach <dir> <pin 住版本的 commit>`,再 `chmod -R go-w <dir>`。注意:umask 0002 的主机上 `git worktree add` 会留下 group 可写的文件与上层目录,要 `chmod go-w` 后才会被接受。

## 0.20.2 的变更

- kit 的 `gate-stdout.test.sh` 不再需要 `scripts/precommit.sh`:`ant doctor` 要求每个 repository vendor 这支测试,但只在 `precommit.sh` 是 gate 时才要求它;0.20.1 的测试无条件复制它,所以 gate 是别的命令(`gate=make precommit`)的 repository 会出现 "cp: cannot stat .../scripts/precommit.sh" 和 5 个失败案例而变红。现在测试只在旁边有 `precommit.sh` 时才跑 S-gate-stdout-003 的案例,否则打印一行 `SKIP @S-gate-stdout-003 (5 cases): ...`;`gate-stdout.sh` 的 S-gate-stdout-001/-002 检查在任何地方都会跑。

## 0.20.1 的变更

- `ant evidence <name> --tier N --hold-to-land`(默认关闭):自己取得 heavy slot 的一次 run 通过后,把 slot 保留成 land hold,直到 land 脚本调用 `ant slot release <name>`(land 成功、失败或放弃之后)或到了期限:HEAD 的 `.ant/config` 的 `land_hold_minutes=`,1-240,默认 30。其他 change 会像等一个运行中的 run 一样等这个 hold(`--no-wait`:BUSY,exit 75);持有 hold 的 change 从同一个仓库的任何 worktree 重跑时会立刻接手自己的 hold,所以 land 移动了 main 之后的重跑不用排在队列后面。一个 batch 只由它的 top 持有一次。`ant slot show` 打印 slot 的状态;`ant slot release <name> --force "<why>"` 释放另一个 change 的 land hold,绝不移除运行中 run 的 lock。超过期限、读不到期限或期限超过 240 分钟之后的 hold,由下一个 run 接手。主机上较旧的 ant 会忽略 hold(已知限制)。
- batch 的 member 现在可以和它上面的 change 共用一份 feature spec,条件是 member 的范围与它上面到 HEAD 的所有 commit 对那份 spec 都只在 Revisions 段末尾追加行,以真实 diff 判读(两边都是普通 100644 文本文件、没有 NUL byte、位于 HEAD 与 member base 两边的 `features=` 之下)。对共享 spec 的其他修改仍会拒绝这个 batch,所以每个都只追加一行 Revisions 到同一份 spec 的 change,只要跑一次 evidence,而不是各跑一次。

## 0.20.0 的变更

- `ant claim take|release|show <name>` 写出 `ant status` 早已在读的 claim:目录 `<detach dir>/<name>.d`(DETACH_DIR,否则是主 checkout 的 `<logs_dir>/detach`,所以每个 worktree 看到同一个 claim),里面是一行的 owner 文件。`mkdir` 是原子的 test-and-set:十二个同时抢,恰好一个成功。`release` 必须用 `--owner` 给出同一行,而且只移除除了 owner 文件外什么都没有的 claim(rmdir,绝不 rm -r);`show` 对本机、以 `--pid` 取得且进程已结束的 owner 加上 "owner process gone: ..."。它不等待、不排队,也不会拆掉过期的 claim。detach 路径中的链接、离开仓库的相对 DETACH_DIR 或 `logs_dir=`、不合法的名称或 owner,都在创建或读取任何东西之前以 exit 2 拒绝。
- `.ant/config` 的 `commit_msg_conventional=on`(默认 off)让 `scripts/commit.sh` 在 gate 之前拒绝主题不是 `<type>[(<scope>)][!]: <description>` 的消息,type 为 Conventional Commits 的类型(build chore ci docs feat fix perf refactor revert style test);scope 可含空格("fix(a, b): ...")。`commit_msg_subject_allow=<ERE>` 放行仓库自己的主题格式(例如它的 merge commit)。两个 key 都像 `secret_scan=` 一样要先 commit。固定版本的仓库要重新 vendor kit(commit.sh)。
- `scripts/gate-stdout.sh <name>`(kit)在 gate 的 stdout 是 pipe 时 exit 2,`gate | tail` 不会再读成绿灯;`.ant/config` 有 `gate_refuse_pipe=on`(默认 off)时,`scripts/precommit.sh` 会先调用它;同一个键也让 `scripts/commit.sh` 在自己的 stdout 是 pipe 时先拒绝,不读也不提交,`commit.sh --red ... | tail` 也不会读成绿灯。文件、终端、`scripts/logged.sh` 与 `scripts/detach.sh` 都会通过。固定版本的仓库要重新 vendor kit(gate-stdout.sh、precommit.sh)。
- `kit/scripts/logged.test.sh`:logged.sh 的 exit status、完整 log、摘要、`--progress` 行与有上限的 sink 现在各有一个测试(specs/features/logged.md)。

## 0.19.0 的变更

- 红灯的 batch 不必多跑一次就会指出红灯指向哪个变更:`ant evidence <top> --batch ...` 对每个红灯 layer 打印 `! batch attribution: <layer>: <hint>`,top 的报告多一节 `## Batch attribution`。layer 的红灯行(没有对上时改读 `<path>:<line>` / `File "<path>", line <n>` 位置行)提到 batch 中某个变更在其 stack 范围内改过的路径(top 也算)时是 `likely <change> (<path>)`;对上多个时是 `likely one of ...`;某条红灯行曾在同一个 tree 上先红后绿(top 或成员的 `runs.tsv`)时是 `flaky-or-unattributed`;其余是 `unattributed`。只显示 git 的路径。它只是提示、不是判决:成员报告、判决与 exit status 都不变。不做 bisect。
- `ant evidence` 的红灯行(S-evidence-024)先把每行 log 截到 4096 字符,行尾空白改用从尾端扫描移除:旧的写法遇到长串空白时是平方级(每 4 KB 的空白行约 80 ms,每 MB 要几分钟,而且占着 heavy slot)。
- antchup 的回复以每个 plan 一行的表格开头:`ant backlog show --plans-md [--lang en|zh-TW|zh-CN] [--since D]` 打印 Markdown 表格,按排名每个声明的 plan 一行,再加 `default`(#、plan、未完成、今天完成、留给 agent 填的空白现况栏),数字与 `--plans` 及 DONE 行相同;格内的 `|` 与反斜杠会转义。接着是接下来的顺序,再按原顺序接 antchup 既有各节;「since your last message」不再重复每个 plan 的行。用 `--since` 时完成栏写出该时间范围。没有声明 plan 时只打印一行说明,不打印表格。

## 0.18.1 的变更

- `scripts/commit.sh --change <member>` 只在最上层变更的报告成立时才替批次成员跳过 gate:top tree 必须是本仓库的 tree,本仓库的某个 worktree 必须有 top 在该 tree、同一次运行与同一批次的 PASS 报告,并列出此成员与它自己的 tree,且每个 covering layer 都通过;"member k of n" 必须与列出的名字相符。否则打印 `batch cover not taken -- <why>; running the gate` 并运行 gate。新的 `.ant/config` 键 `batch_land_env=<VAR>` 让跳过 gate 另外需要该变量有值(land 包装脚本的标记;与 `gate=` 一样须已提交)。0.18.0 只看成员自己的那一行,直接提交成员时会在没有任何 layer 跑过的 tree 上跳过 gate。固定版本的仓库要重新 vendor kit(commit.sh)。

## 0.18.0 的变更

- 批次 evidence:最多 4 个叠起来的变更跑一次 evidence 就能落地。每个成员跑 `ant evidence <member> --tier N --batch-member`:除 layer 外的所有检查,结尾是 `verdict: BATCH-READY`,它不能提交。接着由最上面的变更跑一次 `ant evidence <top> --tier N --batch <a>,<b>,<c>`(成员的变更目录,由下而上);通过时每个成员的报告改为 PASS,加上一行 `- batch: member k of n (...) -- layers ran on tree <top tree> ...`,批次红灯时没有成员通过。`scripts/commit.sh --change` 依这一行加上 `Evidence-batch:` trailer。成员自己的 tree 没跑过任何 layer,所以落地必须带上整叠。固定版本的仓库要重新 vendor kit(commit.sh)。
- ant 自己的测试:review-lint 速度检查改量 lint 的 CPU 时间而不是墙钟时间,主机忙碌时不再变红。

## 0.17.1 的变更

- `commit_msg_ascii=on` 时,`scripts/commit.sh` 把每个 `--trailer <value>`(或 `--trailer=<value>`)当作 commit message 文字检查,全是 ASCII 就提交,不再拒绝所有 `--trailer`;含非 ASCII 的值仍不提交。固定版本的仓库要重新 vendor kit(commit.sh)。

## 0.17.0 的变更

- `.ant/config` 设 `commit_msg_ascii=on` 时,`scripts/commit.sh` 拒绝含任何非 ASCII 字节的 commit message(默认 off)。固定版本的仓库要重新 vendor kit(commit.sh)。
- 规则表:两个站得住的设计只在难以复原之处不同时才停下来给选项;否则采用惯常默认并说出来。
- `ant backlog show` 与 `tasks` 把一段期间内(今天,或 `--since`)在 git 历史中删除的条目算作完成。
- 重任务位置先按 plan 排名、再按到达顺序:change 在 `.ant/work/<name>/plan` 或用 `ant evidence --rank` 声明排名。

## 0.16.0 的变更

- `ant evidence` 在第一个 layer 之前取得整台主机唯一的重任务位置;第二个运行会用一行字等待(`--no-wait` 退出码 75),失效的持有者会被接手。
- `scripts/mutants.sh --copy` 先跑一个把副本弄坏的 canary;测试仍然绿就代表读的是原 checkout,运行停止(退出码 3)。被 signal 结束的 canary 不算证明,退出码 2。固定版本的仓库要重新 vendor kit。
- backlog 可声明 plan(`- plan \`name\` rank N -- <文件>`)并以 `plan:<name>` 标记条目;`ant backlog show` 与 `check` 按 plan 计数,`show --plans` 每个 plan 打印一行 PLAN json,antchup 先报 plan。
- `ant doctor --gate-canary` 在链接的 worktree 里证明 commit gate 检查的是这个 worktree(`.ant/config` 的 `gate_canary=`)。
- `ant review lint <name> [--tier N]` 一次列出所有记录错误,附 file:line 与修法,不运行任何 layer。
- `ant pin show | keep-old <dir> | set <dir>` 让使用端仓库换 pin 不会红 gate;对未核准的 change 执行 `ant change new <name> --base <rev>` 只移动它的 base。
- `ant backlog tasks` 从 plan 生成 task list 镜像并附 digest;`ant status` 说明已套用的镜像是否过期。

## 0.15.1 的变更

- `ant change new <name> --base <rev>` 可从 HEAD 以外的版本开始一个 change(必须是 HEAD 的祖先,记成完整 sha)。没给 `--base` 而 HEAD 已有 mainline 没有的 commit 时,`change new` 会说出来,并打印从 merge-base 重新开始的那一行命令。

## 0.15.0 的变更

- `.ant/config` 的 `security_lens_names=` 可指定仓库自己的安全审查 lens,用于第 3-4 级的安全审查;要先 commit 才算数,相似名称或空名称会被拒绝。改动这一行的 commit 需要 `scripts/commit.sh --lens-because "<原因>"`,它会写入 `Lens-override` trailer,`ant push-scope` 会把这种 commit 列出来给人看(没有 trailer 就是 FAILED)。不设这个键的仓库维持现有的 lens。固定版本的仓库要重新固定并重新 vendor `scripts/commit.sh`。

## 0.14.1 的变更

- kit 的 `mutants.test.sh` 只要求 kit 自己的测试(第 2 行 `# Part of the ant-mode kit`)遇到第一个失败就停。0.14.0 会要求它旁边的每个 `*.test.sh`,所以 vendor 了 kit 的仓库会因自己的测试而失败。固定版本的仓库要重新固定并重新 vendor `scripts/mutants.test.sh`。

## 0.14.0 的变更

- `scripts/mutants.sh --case '<command>'`（可重复）：多个文件组成的测试套件以 case 运行。每个 case 在 baseline 时追踪一次（bash `set -x`，经 `BASH_ENV`）；变异先跑离被改行最近的 case，第一次杀死就停；存活的变异跑过每一个 case，所以分数与整套一样。判决前一行统计 case 运行次数。在 `test/mutants/review-usage.list`（14 个变异、三套测试）上的测量见 commit 正文。
- 只有在变异下，测试命令才会看到 `MUTANTS_FAIL_FAST=1`；kit 的 bash 测试套件（以及本仓库的）在第一个失败的检查就 exit 1。
- `scripts/mutants.sh --copy`：在开始时取的 checkout 副本上变异（HEAD 加上所有跟踪与未跟踪、未忽略的文件），审查修正可以同时落在 checkout，也没有人会读到变异后的文件；最后一行写出它跑的 tree，checkout 之后有变动时也会说明。任何变异之前先跑一次 canary：把副本里列出的第一个文件整个换掉再跑测试；测试仍然全绿就表示测试命令没有读副本（容器挂载的是 checkout、用了绝对路径），整次运行以 exit 3 停下。
- `scripts/sigpipe-scan.sh [--allow <file>] <file>...`：在 pipefail 下的测试套件里，管道接到 `head` 或 `grep -q/-m/-l/-L`（SIGPIPE 141 会让通过的检查变红，或在 `!` 下让失败的变绿）。`ci.sh` 以 `test/sigpipe.allow` 扫描本仓库的测试套件，记下现有的 170 个，数字只能往下调。
- 钉住版本的仓库要重新钉（`scripts/ant --tree-hash`）并重新 vendor kit（`ant init --force` 更新 `scripts/mutants.sh`、新增 `scripts/sigpipe-scan.sh`）。

## 0.13.7 的变更

- tier 3 的 failure model 多列两种要考虑的模式：重复投递（duplicate delivery）与恢复时的突发（a burst on recovery）。SKILL.md 列出它们，`## Modes` 为空时 `ant evidence` 的提示会点名它们，`references/review.md` 说明各由哪一层覆盖，`references/gauntlet.md` 各有一行（每条消息投递两次的测试；积压下重启的测试）。钉住版本的 repo 要重新钉（`scripts/ant --tree-hash`）；kit 不变。

## 0.13.6 的变更

- `ant backlog timeline` 标出 Optimal 方案：第一行是 `Optimal：B0 6 → B1 1、2 → ...`，由 milestones 依序推导，不写在 plan 里（时数与条数的标头接在它后面）。Fastest 改为结构化：`"fastest": {"order": ["5", "1", "2", "3", "4"], "why": "<简短理由>"}`，画成 `Fastest：5 → 1 → 2 → 3 → 4、<why>` 或 `Fastest：与 Optimal 相同`；不是 row 的 id、漏掉或重复的 row、顺序与 Optimal 不同却没有 why、why 重复 Fastest 标签，都会被拒绝。字符串形式仍可画出并在 stderr 警告，只保留到 0.13.6。schedule 时间轴不变。钉住版本的 repo 要重新钉（`scripts/ant --tree-hash`）。

## 0.13.5 的变更

- 变更在批准前先写下成果：`ant change new <name> --outcome "<谁能做到或看到什么>" --not "<不做什么>"`（或 `ant change outcome <name>`）。tier 2 以上 `ant change approve` 与 `ant evidence` 的自动批准没有它就拒绝（`--tier 1` 免除）；0.13.5 之前记录的批准不再检查。批准后改动成果算漂移。`ant evidence` 需要一行 walk 记录 `Outcome: VERIFIED|NOT VERIFIED|INCONCLUSIVE <怎么走的> [outcome <hash>]`（hash 由 `ant change outcome` 打印；走的是别的成果就失败）；`scripts/commit.sh --change` 加上 `Outcome`、`Outcome-not`、`Outcome-walk` trailer。原因与用法：`references/workflow.md` 的 "The outcome"。钉住版本的 repo 要重新钉（`scripts/ant --tree-hash`）并重新复制 kit（`ant init`）。
- `.ant/config` 的键不论文件多长都读得到：`review_tier<N>=` 等键原本以管道交给 `grep -q`，它找到就提早结束，在 `pipefail` 下读取端收到 SIGPIPE，于是 16 KB 的配置被读成「tier 4 从未设置」，`ant review plan` 改列默认审查者（另一家厂商）。`ant nightly` 与 session-start、stop hook 同样修正；`test/raw-read.test.sh` 禁止这种写法。
- `ant record lint`：lessons 计数的每一部分（加载文件标题、索引行、归档文件标题）各有自己的测试。行为不变。

## 0.13.4 的变更

- `ant record lint` 每个 lessons 文件各用一条语句读取，所以每个直接读取都有自己的 `test/raw-read.allow` 条目：以前一条条目同时涵盖加载文件与归档文件的读取，归档那一行新加的读取不会被标出。行为不变。钉住版本的 repo 要重新钉（`scripts/ant --tree-hash`）。

## 0.13.3 的变更

- `ant record lint` 统计记录里实际有的教训数：加载文件的标题、索引行与归档文件标题中不重复的 id。以前在 `lessons_loaded=index` 下只数加载文件里的全文，而那里没有全文，所以显示 `0 lessons`。钉住版本的 repo 要重新钉（`scripts/ant --tree-hash`）。

## 0.13.2 的变更

- **`ant record sync` 不再把归档文件清成空白。** 加载的 lessons 文件没有任何全文时（`lessons_loaded=index` 下只有索引的文件），sync 会把归档文件每一行变成空行，还打印 OK：awk 的 `FNR == NR` 判断把空的“加载 id 列表”当成归档文件来读。现在没有内容要复制时 sync 什么都不改写；某一节在加载文件里没有对应全文、却会少掉一行时，它拒绝并且不写入。曾在这种形状下运行过 sync 的 repo，请从 git 还原归档文件。
- 每个 `ant record` 子命令都会拒绝它不接受的参数（exit 2，打印用法）；以前 `ant record sync --check` 会真的执行一次 sync。
- `lessons_loaded=index` 下，索引改用纯文本两列 `| L-<n> | <title> |`：第三列永远只会写“已归档”。旧格式的索引仍可读取，写入时沿用它自己的格式，但 `ant record lint` 会失败，直到运行 `ant record migrate-index`（试运行，逐行打印会改的内容）再运行 `ant record migrate-index --apply`。钉住版本的 repo 要重新钉（`scripts/ant --tree-hash`）。

## 0.13.1 的变更

- `/backlog` 把 backlog 排序方法变成可直接下的指令，与 `/antchup` 相同；方法仍只在 `references/backlog.md`。钉住版本的 repo 要重新钉（`scripts/ant --tree-hash`）。

## 0.13.0 的变更

- **每个钉选的 repo 都要重新钉选一次。** `ant init` 会 vendor 钉选启动器 `scripts/ant`，`ant doctor` 像检查 kit 其他文件一样检查它。它只哈希 ant 加载的 payload（`bin/`、`libexec/`、`kit/`、`skills/`、`hooks/`、`agents/`、`plugins/`、`.claude-plugin/`、`VERSION`）并列出这个集合，所以之后只改文档的 commit 不会移动钉选；这一版改了哈希的集合，请执行 `scripts/ant --tree-hash <ant-mode 目录>`，更新 `ant_mode_version=` 与 `ant_mode_tree=`。手写的启动器改用 vendor 的那份。
- **Tier 3-4 的审查文件要写更多。** review.md 缺 `- load: <假设的负载> (<来源>)` 这一行，或 Act on / Consider 的条目缺四个部分（`does:`、`goes wrong:`、`fix:`、`if skipped:`），`ant evidence` 就失败；旧文件也一样，信息会指出要补哪一行或哪一部分。发现跨组只编一次号，审查者会读每个改了签名之处的调用方。
- Surgical 有了复用阶梯：取第一个站得住的阶（不需要、这里已有、标准库、已安装的依赖、一行、最少的代码），但绝不砍掉验证、防数据丢失、安全或无障碍。任务回复的最后一行是“没做 / 没查 / 风险”，或“none”。
- 失败账本：`ant record new failure` 在 `failures=`（默认 `docs/failures.md`）写入一条 `I-<n>`（任务、prompt、检查、观察到的输出、值得重跑的条件），只能追加；`ant record rerun` 追加一条带日期的结果，从不自己执行检查。
- Backlog 路线：rows.json 的条目可带 `route`（ready 附 `check`、checks-first 附 `owner`、owner decision）；表格多一列 Route，时间线拒绝含 checks-first 或 owner decision 条目的 ready 里程碑。
- `ant metrics revert-rate`：两个相邻时间窗内，被 revert 的范围内原始 commit 占范围内原始 commit 的比例，以百分点表示变化，分母为零时写“unavailable”而不是 0；范围来自 `--scope` 或 `metrics_scope=`。

## 0.12.1 的变更

- 环境里有 `ANT_HOME` 时（Apache Ant 的用户与 GitHub 的 runner 都有），session 开始与 Stop 的 hook 不再坏掉：plugin 从自己的文件找出所在目录。

## 0.12.0 的变更

- ant-mode 等你开口：只有在有 `.ant/config` 的仓库，session 才会被导向 skill；想在所有地方启用，就在 `~/.claude/ant-mode/config` 写 `routing=always`。其他地方 hook 只打印一行。
- 用量守卫成为独立的 plugin `ant-usage`。**更新的人在安装它之前没有守卫**（`claude plugin install ant-usage@ant-mode`），session 开始时会提醒。`ant usage` 和 `ant claude-batch` 不需要它也能用。
- 账号的每周规则改为可选：设置 statusline tap 之前，或写了 `usage_account=off`，都是关闭。
- 可在原装 macOS 上运行（bash 3.2、没有 GNU 工具），缺工具时降级而不是失败：`ant capabilities` 说明这里能用什么，`references/harness.md` 说明在其他 agent 里怎么做。

## 0.11.0 的变更

- 证据只算这个变更自己的工作。rebase 之后，变更的 base 会往前移到它与主线的 merge-base（`mainline=`，默认 `main`，否则 `master`；必须是确切的分支，符号 ref 视为它指向的分支），而且只越过分支从主线 first-parent 线取得的 commit；EVIDENCE 标头写明用哪个 base、为什么，`scripts/commit.sh --change` 在合并时沿用这个 base。
- 在变更自己的分支上，级别下限读取从 base 起的整个 diff（含 WIP commit），也读 base 的政策；在主干上仍只读未提交的文件。
- `ANT_GATE_ENV_PASS=VAR1,VAR2` 把指定的调用方变量传给单次 `ant evidence` 的各关卡层；加载器、shell 选项与 git 重定位类变量一律拒绝，名称写进报告并随 commit 带走。
- `ant nightly`：修复 agent 只在它撤回不了的通知渠道下运行（Slack、email 或命令；Discord 与 Telegram 同类）；`ant nightly set` 依一次调用留下的值判断；机密检查哈希权限、所有者、大小与内容，遇到 FIFO 不会卡住；通知文件被改动是独立的红灯；红灯夜晚被跳过的重跑不再重发。
- `ant backlog` 与 `references/backlog.md`：按 Domain、Dependence、Impact 排序 backlog，Fastest 与 Optimal、批次切点、4-6 行的表格与按显示宽度绘制的时间轴；数量、漂移、有时间闸的条目与悬空的 commit 引用都来自 kit 的 `scripts/_backlog_ranking.py` 与 `_backlog_dangling_shas.py`，repo 自己的 lint 不需要 plugin 也能运行；每个 repo 特有的词都是 `.ant/config` 里的 `backlog*` 键。已经自有 `scripts/_backlog_ranking.py` 的 repo，要在 `ant init` 前删除它，否则 `ant init` 会报告它与 kit 不同。
- `antchup` skill（改编自 pstack 的 ketchup，MIT）依据 `ant status` 帮用户跟上进度：持有中的 claim、从各自文件读出的后台作业、队列、部署阶段（取自你自己的 git config 的命令，逐个 repo 设置；绝不取自 `.ant/config` 或其他 clone 带来的文件），以及有人该做的事，一行一个事实，只读；repo 文字打印时不带控制字符或双向文本字符。
- `ant status`、`ant backlog` 与 `ant stale` 只在你信任的 repo 里读取该 repo 自己的配置与文件、执行它配置的命令，做法同 git 的 safe.directory：`git config --global --add ant.trustedRepo <它的顶层目录>`（真实路径，完全匹配；linked worktree 随其主 checkout 受信任）。其他 repo 里，`ant status` 只打印 git 的分支与 HEAD，`ant backlog` 用默认值，各附一行说明如何信任该 repo；clone 或 tarball 都无法设置它。只在你愿意自己执行它的 `.ant/config` 时才信任一个 repo：信任后，它的配置决定读取什么，它的 `deployed_sha_cmd=` 会在「接下来做什么」时执行；clone 了它不是信任的理由。未信任时，闸门挡的是 clone 带来的内容（文件、链接、`.ant/config`、历史的形状）。从别处解开的 `.git` 目录（tarball、zip、共享磁盘）不在范围内，与 git 自己的模型相同：git 会对你拥有的任何 repo 执行它的配置，所以只在由 git 建立 `.git` 的地方运行 ant（与 git）。
- property layer 要说出它生成了什么：标 `# property` 的 layer 每个 property 打印一行 `property: <name> examples=<n> [max_len=<m>] seed=<s>`，列在 Property runs；没有、`examples=0` 或没有 seed 都算失败。标 `@property` 的 scenario 要有调用 property-based 库的测试，或写 `# no-property: <理由>`（`ant spec lint`）。
- 形式验证只在其产物存在处建议：`ant gauntlet suggest` 只在 spec、harness 或依赖存在时建议 TLC、Quint、Lean、Dafny、Kani、CBMC、JBMC、CrossHair、Gobra、Bombadil、Schemathesis、Porcupine、Elle。`scripts/modelcheck.sh` 在以 digest 固定的容器（jar 以 sha256 固定）中运行 TLC，分清 PASS、VIOLATION、DEADLOCK、TOO SMALL 与 BROKEN；`ant gauntlet lint` 要求状态下限与同一 spec 的负向对照，spec 必须写明其抽象。references/gauntlet.md 新增 Formal verification 一节。
- UI walk 有了执行器：`scripts/ui-walk.sh` 以 base URL、角色与旅程运行 walk 脚本，保留截图或视频，并写入该旅程的 VERIFIED、FAILED 或 INCONCLUSIVE 行：跑了但失败的 walk 会让 `ant evidence` 失败（旅程坏了）；无法运行的 walk（exit 77、找不到命令，或在第一个步骤前就停下）是 INCONCLUSIVE 的债。设置 `ui_paths=` 时，改到用户可见文件的变更需要一个引用其目录的 walk，或一行 NOT VERIFIED（记录下的豁免，以 walk debt 带走）。nightly replay 可读到 `ANT_NIGHTLY_DIR`。
- `ant metrics`：窗口内的 revert（按 trailer 与主题）、一周内 commit 的 fixup（估计）与 hotfix；只读，从不拦截。
- 由 repo 自行开启的审查预算（默认没有）：`review_budget_tier<N>=`，或随每 1000 行变更增加的 `review_budget_tier<N>_base=`。`ant review plan --change <名称>` 在每轮前检查；超出时，只剩低风险且递减的问题就停止并记入 backlog，其他情况暂停等操作者决定（`ant evidence` 显示 PAUSED，commit.sh 拦下绿灯 commit），直到 `ant review decide continue|stop|skip`。`ant pending` 列出等待中的项目；Stop hook 默认关闭（`review_stop_hook=on` 才开），每个决定状态只问一次。
- 教训从第一次更正起就要指名执行它的检查：`Enforced by: <路径>` 或 `judgment: <理由>`（`ant record lint`）；`ant record grandfather` 列出规则之前写的教训，该清单只减不增。
- 长时间运行的 agent 会交接：每次调用的 context 超过 `usage_ctx_handoff`（默认 300k tokens）时，用量守卫要求 agent 写下状态文件（`ant brief --status`）后结束；`usage_mode=block` 会拒绝其他所有调用。从 `usage_ctx_warn`（默认 250k）起 context 规则先警示：做完手上这一项，然后交接。poll 规则指出在大 context 上反复执行的同一个等待或检查，dupmem 规则指出从第二个 checkout 再次加载的记忆文件；单独一次长时间阻塞等待两者都不会触发。
- `ant usage report --attribute`：用量花在哪里——按角色、按步骤、按调用时的 context 大小——重复加载的记忆文件、等待／轮询的占比与压缩次数；US$ 只来自你连同来源一起写下的价格。
- 插件附带 `ant-worker` 与 `ant-reviewer` 两个 agent，在 300k 时压缩（`autoCompactWindow`），以及 `references/orchestration.md`：每个阶段一个全新的 agent 并留下状态文件，绝不接续一个运行了好几天的 agent；等待锁或队列就结束本次运行。
- `ant doctor` 会指出内容只有 `@import` 的 `.claude/rules` 文件（路径范围的规则不会展开它们）。`lessons_loaded=index`：`ant record new lesson` 把全文写进归档文件，加载的文件只加一行索引。
- 0.11.0 审查后的加固：审查预算、`ant pending` 与 Stop hook 只把 `.ant/work` 下的文件当作本仓库的普通文件读取（绝不经由链接、最多 1 MiB），并拒绝链接形式的 `.ant` 或 `.ant/work`；记录的 base 只以 commit id 交给 git；预算追加只认 ant 写出的格式，并在报告、commit（`Evidence-budget-raise`）与 `ant push-scope` 中列出；`modelcheck.sh` 拒绝 shell 无法比较的下限或状态数；过了交接点后，唯一的一次等待必须是只由等待与检查组成的调用；VERIFIED 的旅程必须引用自己旅程的 walk；`ant metrics` 只在你信任的仓库读取 hotfix 记录；`ant doctor` 与 `ant init` 执行 kit 自己的 `probe.sh` 与 `install-hook.sh`，绝不执行仓库内的副本，doctor 只在你信任的仓库执行 `allow_list_cmd=`，`ant doctor`、`init`、`status`、`push-scope`、`hotfix`、`brief` 与 session hook 读取 clone 带来的每个文件都经由同一个读取器（普通文件、绝不经由链接、有大小上限、位于仓库内）；存在却未被读取的 `.ant/config`（链接、非普通文件、超过 1 MiB、位于仓库外）绝不被当成空的：每个从它获取策略的命令，以及 kit 的 `scripts/commit.sh`，都会停下并说明原因与修正方法；`ant init`（含它运行的 `ant record grandfather`）与 `ant hotfix start` 绝不经由链接写入，只在 checkout 内创建目录，kit 的 `install-hook.sh` 绝不读写链接形式或非普通文件的 hook，也不接受离开工作树的相对 hooks 目录；git 跟踪的 hotfix 记录或 last-gate 记录（在此工作树的 index 或 HEAD 中、不分大小写，或位于 submodule 等其他工作树）不被当作本机的记录；`test/raw-read.test.sh` 是针对常见写法的绊线而非证明，`libexec/` 或 `hooks/` 新增未经读取器的仓库路径读取时会失败，现有的每一处都列出理由。

## 0.10.0 的变更

- `ant verdict tree|record|check|prune`：某一层在某个确切 tree 上的判决，只有在没有任何疑点时（rc 0、同一个 tree 或构建相同的等价 tree、24 小时内、每个字段一行）才让后续步骤沿用。
- 审查：只有用户会遇到的 bug、失败的关卡或发布的错误文档才会拦下，且要有一次运行或 file:line 追踪证明；Dismissed 必须附反证，信任边界的发现不能由作者自行驳回；新增 Dropped 分类。第 3-4 级写 `failure-model.md`：变更之所以安全的那一个事实、确定程度与证明它的命令。
- UI 走查以 VERIFIED、NOT VERIFIED 或 INCONCLUSIVE 结束；后两者成为列管的债，由 `ant push-scope` 列出。报告与 commit 记录是哪一版 ant 判定的。
- `ant nightly`：可选、只增不减的夜间运行，每晚都有报告（默认关闭；skill 会先询问）。
- `scripts/mutants.sh --kill-rc / --kill-match`：只有测试运行器的“测试失败”才算杀死（默认 rc 1）。
- bug 流程：症状要经真实路径重现两次，绝不注入；计划先追踪变更触及的每个系统。

## 用量守卫

hook 由 `ant-usage` plugin 提供（见安装）。以下命令是 ant-mode 的 `ant usage ...`；只装 `ant-usage` 时则是 `bash <plugin>/libexec/ant-usage.sh ...`。

用量：批处理或长时间任务在开始前，要先说明每次调用的 token 数 x 调用次数（先测一次调用）；用量守卫会在突增时发出警告，用户可以暂停。除此之外没有任何东西会警告：一个长时间的交互式 session 每次调用携带 410-590k token 的
context，就用掉了某个账号每周用量的 77.9%；而在仓库内启动的 316 次
`claude -p` 调用，每次加载约 136k token 的项目 context，一天内就增加了 6.4%，并使每周用量超过上限。

分为三层。误拦难以避免，所以默认由守卫警告、由人决定（2026-11-09）：

1. **告警**（`usage_mode=warn`，默认）。PreToolUse hook 会在每次工具调用前运行
   `ant usage check`。它只读取该 session 的 transcript 自上次调用以来新增的内容（最多读最后 2 MB；在这里对一份 577 MB 的
   transcript，每次调用约 50 ms）。规则触发时会加入一条以 `⚠ USAGE ALERT` 开头的 systemMessage，列出数字和补救办法，并要求 agent 在下一个安全的时间点停下来报告。首次触发时显示，之后在条件持续期间每
   `usage_warn_every`（20）次调用显示一次，超过两倍时每 5 次显示一次。`ant usage ack` 可以让它静默一小时。
2. **对话之外。** 规则触发期间，statusline tap 会在你的 statusline 前面加上红色的
   `⚠ usage: burn 12.3M/h`；`usage_notify_cmd`（仅限你自己的配置）每个事件运行一次，告警内容从 stdin 传入，以
   detached 方式运行，最多 10 s。
3. **人的叫停权。** `ant usage pause --all | --session <id> [--reason
   "..."]` 会拒绝该 session 的每次工具调用（或所有 session 的调用，以及每次
   `ant claude-batch` 调用），直到运行 `ant usage resume --all | --session <id>`。这两个命令以及 `ack`
   都要在终端中或用 `!` 运行：agent 一个都不能运行。`ant usage report` 会列出 session id。

`usage_mode=block` 恢复以拒绝来暂停：burn、account 和 batch 规则会拒绝每次调用，直到运行
`ant usage ack`，而直接运行的 `claude -p` 会被拒绝。仓库可以收紧为 block；放宽只能来自你自己的文件。

阈值来自你自己的 `~/.claude/ant-usage/config`（`key=value`；这是唯一可以放宽阈值、设置
`usage_mode=warn` 或 `usage_guard=off`、或提供 `usage_notify_cmd` 的地方），以及仓库的
`.ant/config`，后者只能让阈值更严格：

| 规则 | 默认值 | 触发条件 |
|---|---|---|
| context | `usage_ctx_warn=250000` | 最近一次调用携带的 context token 数超过该值：做完手上这一项，然后交接 |
| burn | `usage_burn_pause=10000000` | 该 session 最近 60 分钟用掉的单位超过该值 |
| account | `usage_week_pct_per_hour=5` | 七日用量 % 在最近一小时上升超过该点数，或按此速度会在 `usage_project_hours=5` 内、且在重置前达到 100%；可选：设置 statusline tap 之前，或在你自己的配置文件写了 `usage_account=off`，都是关闭；设置过但停掉的 tap 会说出来 |
| lean | -- | Bash 中的 `claude -p` 缺少 `--setting-sources user`、`--strict-mcp-config` 或 `--tools`（推荐改用 `ant claude-batch`） |
| batch | `usage_batch_pause=5000000` | 最近 60 分钟内每次 `ant claude-batch` 调用（所有任务合计）用掉的单位超过该值 |
| fork | `usage_fork_ctx=100000`、`usage_fork=deny` | 最近一次调用携带的 context 超过该值时发出的 `subagent_type: "fork"` 的 `Agent` 调用：两种模式下都会拒绝（设为 `warn` 只告警，`off` 则放行），除非它的 prompt 中有一行 `ant-fork-ok: <reason, 20+ characters>`（记录在 `~/.claude/ant-usage/fork.jsonl` 中）；替代做法是开启一个全新的 agent，让它的 prompt 指向 `ant brief` 的输出 |
| handoff | `usage_ctx_handoff=300000` | 最近一次调用携带的 context 超过该值：写下状态文件（`ant brief --status`）后结束；block 模式拒绝其他所有调用（status*.md 文件、`ant brief --status`、汇报与一次等待仍允许）；超过后 context 规则不再另外提示 |
| poll | `usage_poll_repeat=3` | 在 context 超过 `usage_ctx_warn` 时，最近 10 次调用中同一个等待或检查出现这么多次：两种模式都是警示 |
| dupmem | -- | 从 repo 的第二个 checkout 再次加载的记忆文件：两种模式都是警示 |

单位是 input token 等价量，按 API 标价比例估算（input 1、cache write 1.25、cache read 0.1、output 5），不是套餐本身的计量方式。

守卫用来发现意外的用量暴增，无法阻止以同一用户身份运行、有意绕过它的 agent。在 warn
模式下，唯一会拒绝的情况是：用户的暂停；agent 自己 ack、暂停、恢复或写入守卫的状态（`~/.claude/ant-usage/state`）；以及
fork 规则。写入用户配置、已安装的 plugin 副本（位于 `~/.claude/plugins` 下）或 `~/.claude/settings*.json`，在 warn 模式下会告警，在 block 模式下会被拒绝。文件一律按解析后的路径匹配，从不按写法匹配；消息文本、heredoc
内容和只读命令从不读取：仓库自己的 `.claude/settings.json`、`package.json` 或 `usage_report.csv` 都是普通文件。仓库内的 plugin 副本仍可编辑，因为那正是正在开发的那一份。仓库的
`.ant/config` 最多读取 64 KB，从不通过 symlink 读取，也从不在用户的暂停之前读取；`usage_notify_cmd`
只从你自己的配置文件运行，且该文件必须属于你、不能被组或其他所有人写入。覆盖不到的：藏在变量、base64、alias 或 function 里的命令、python/perl 单行程序、在内部调用 `claude`
的脚本——这些由 `ant claude-batch` 以及仓库自己对调用点的扫描来覆盖，而这两者仍然是硬性的。

账号的七日和五小时 % 只能通过 statusline 的输入传到 hook。要记录它们，请包装你的 statusline 命令：`"command": "<plugin>/bin/ant usage statusline-tap --then '<your command>'"`。tap 会在 `~/.claude/ant-usage/statusline.jsonl` 追加一行快照（超过 1 MB 时截断），把同样的输入交给你的命令，而且绝不会让
statusline 失败。没有它时，account 规则关闭，其他规则照常工作。`ant usage report [--days N] [--session ID]` 会按日期和 session、按批处理任务打印单位、调用次数和每次调用的
context，有快照时也会打印账号的时间序列。

脚本化的调用改用 `ant claude-batch --name <job> --budget-calls N
--budget-tokens T [--tools X] -- <prompt>`，而不是 `claude -p`：它总是以精简模式从全新的临时目录运行，并使用
`--permission-mode dontAsk`（预先允许指定的工具，Read / Glob / Grep 仅限各 `--add-dir` 之下），超过
`--timeout`（600 s）的调用会被停止，只打印结果文本，把每次调用的用量记录到 `~/.claude/ant-usage/batch.jsonl`，任务预算用完后拒绝下一次调用（exit 3，并附上数字），且首次调用超过 20k 单位（`--max-call-tokens`）时停止整个任务：那次调用就是测量，而一次精简调用只有几千；重置被停止的任务需要 `--confirm-halt`。收到信号或超时，会杀掉该调用的进程组并结算它的预留额度。每次调用的额外开销约 50 ms。

## 环境要求

bash 3.2+、git、POSIX awk/sed/grep/find。不需要 jq 或 node。`ant usage` 需要
python3（标准库）；没有它时，守卫和 tap 会自动停用。`detach.sh`
另外需要为任务建立独立的 session（`setsid`）以及默认的信号处理（`env --default-signal` 或 perl）；`scripts/probe.sh` 会端到端地实测这台机器，`ant doctor` 会报告结果。

缺少工具不会让 hook 出错：没有 python3、没有 git、不在 repository 里，或不在 Claude Code 里时，需要它的那一层会自动退开，其余照常运行。`ant capabilities` 列出这里哪些层可用，以及不可用的层改用什么做法；它总是以 0 退出。若使用 Claude Code 以外的 agent，`skills/ant-mode/references/harness.md` 对照了 skill 用到的 Claude Code 名称。
