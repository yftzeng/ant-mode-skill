[English](README.md) | 繁體中文 | [简体中文](README.zh-CN.md)

# ant-mode

一個以證據為先的工程實務 Claude Code plugin。在選擇加入的 repo（有 `.ant/config`）裡，SessionStart hook 會把每個跨多個檔案、涉及設計選擇或原因不明的任務導向
`ant-mode` skill；其他地方則等你輸入 `/ant-mode`。skill 會設定等級、修訂有版本的 Gherkin 功能規格，並以 repo gauntlet 的一次全新執行回報
EVIDENCE。能寫成腳本的規則就寫成腳本：skill 的規則表逐條寫出執行該規則的指令，或標上「judgment」。

靈感來自 [old-coder](https://github.com/AmazingAng/old-coder)（SPEC ->
GAUNTLET -> EVIDENCE），並由 `lastline` kit 發展而來（最後一行就是判決，判決就是一個檔案）。量測檢查清單、單一指標迴圈、bug
處理流程與多模型審查改寫自 [pstack](https://github.com/michael-denyer/pstack-claude)（MIT）。每段改寫文字讀取時所依據的上游 commit 記錄在 `UPSTREAM.tsv`；`ant upstream status` 會列出哪些上游之後有更新，並附上比較連結。

## 與 pstack、old-coder 比較

| 項目 | **ant-mode** | pstack | old-coder |
|---|---|---|---|
| 形式 | Claude Code plugin：SessionStart 路由 + skill + `ant` 指令 + vendor 進專案的 kit | 大量 skill、playbook、原則與子 agent（約 34 個 skill、24 條原則、22 個 playbook） | 單一 skill（純 markdown），另附 API 設計 skill |
| 適用工具 | Claude Code（需 bash、git） | 以 Cursor 為主，也支援 Claude Code | Claude Code、Codex CLI、Cursor、Aider 等任何 agent |
| 核心理念 | **Prove it**：每一句「完成／通過／沒問題」都要點名看得見它的檢查，並說明壞掉時它會不會紅 | 「想走得快，先往深處走」；不做事前規劃 | 不讀程式碼，讓它跑過關卡；信任從「檢查」移到「約束」 |
| 依風險分級 | 4 級；第 4 級為信任邊界（認證、授權、金流、租戶隔離、密鑰、稽核） | 未提及 | 3 級（第 3 級：金流、認證、資料遺失、並行、公開 API） |
| 規格（BDD） | Gherkin 功能規格，有版本、情境編號、只能往後加的修訂紀錄；先找現有規格修訂，新增要說明理由；`ant spec lint` 檢查 | 不做事前規格（「最好的規格就是程式碼」） | Gherkin 規格或測試清單，寫程式前由人核准 |
| TDD 紅綠 | 每個情境一個測試，先看它因正確原因失敗；一開始就過的，以變異證明是空的還是本來就有 | 修 bug 時先寫失敗測試（`/tdd`） | 紅 → 綠 → 重構，新測試須先失敗 |
| 驗證關卡 | `ant gauntlet suggest` 依專案建議關卡；`ant gauntlet lint` 擋下會吞掉失敗、不可能紅的關卡 | 未提及固定關卡 | 固定一套關卡（覆蓋率、型別、lint、複雜度、隨機順序等） |
| 變異測試 | `mutants.sh` 證明每個變異真的跑過且已還原；新檢查要先被變異打紅一次才算數 | 未提及 | 有，優先用現成工具，手動為備案 |
| property-based 測試 | 選用 | 未提及 | 有 |
| 多模型審查 | 審查者由專案設定 `.ant/config` 依等級決定（`ant review plan`），作者不能自選；第 3、4 級另加作者自跑、全新 context 的安全審查；有輪數下限與「修了沒驗」紀錄 | 有，`/interrogate` 讓不同模型攻擊 diff | 第 3 級自我對抗；全新 context 的獨立驗證（實驗性，最多兩輪） |
| 證據報告 | `ant evidence`：同一份原始碼、一次全新執行；每個情境須對應到測試；沒跑的關卡要寫明類型 | 無固定格式（原則：對真實產物驗證） | 有：一次全新執行、數字全貼、跳過的關卡附理由 |
| **規則怎麼執行** | **規則表逐條寫出由哪支指令執行，做不到的標「judgment」；同一個錯第二次出現，就改成腳本或守門** | 多數為文字；有「把教訓編進結構」原則，`/correct` 維護規則與執行方式對照表 | 多數為文字；要求關卡腳本 fail-closed 並放入已知會失敗的反例 |
| commit 守門 | `commit.sh`：gate 綠才 commit、只提交列出的路徑；pre-commit hook 擋裸 commit；紅燈 commit 須標 `(red)` | 未提及 | 未提及 |
| 長工作與判決 | `detach.sh`、`logged.sh`：長工作撐過指令逾時，判決寫成檔案；禁止把 gate 接到 `tail` | 未提及 | 未提及 |
| 多 session、共用分支 | `ant push-scope` 列出分支上不是自己做、或沒過 gate 的 commit；commit 只提交自己的路徑 | 有：多 agent 並行、session 接手、worktree 清理等 playbook | spec 中宣告隔離方式（worktree 或分支） |
| 部署後驗證 | `ant post-deploy`：線上跑的就是出貨的 commit 且 post-deploy 檢查通過；`ant stale` 分開「修了沒部署」與「部署了」；緊急修正走 `ant hotfix`，記錄並事後補回 | 有：PR 推到可合併（`babysit`）、自動合併 | 未提及 |
| 紀錄檔 | 5 種互不取代：功能規格、術語表、教訓、決策紀錄、backlog；編號由指令配發，有大小上限與 lint | 決策記成 TSV（`/show-me-your-work`）；規則對照表 | spec 與證據報告 |
| 數字的驗證 | 量到的數字先說出限制因素、跑幾次、範圍，否則標「無定論」 | 有：「解釋這個數字」原則、benchmark 清單 | 未提及 |
| 完成的定義 | 資料 → API → UI 垂直切片、目標角色找得到入口、畫面只顯示後端真的允許的、所有語系、UI 實際走過（否則寫「UI 未驗證」及原因） | 原則：對真實產物證明它能用 | 關卡沒過就不算完成 |
| 互動狀態 | 使用者看得見的變更須涵蓋理想、空白、錯誤、部分、載入、上限、換角色、中斷等狀態 | 未提及 | 動到 UI 時加 UI 關卡（axe、截圖比對、Lighthouse） |
| token 用量 | `ant usage` 偵測突增並可暫停；`ant claude-batch` 為有預算上限的精簡 `claude -p` | 使用者設定推理預算，依角色分配模型 | 依風險調整投入 |
| 引用上游 | `UPSTREAM.tsv` 記錄每段改寫自哪個上游的哪個 commit；`ant upstream status` 檢查上游是否更新 | — | — |
| 安裝 | `/plugin marketplace add yftzeng/ant-mode-skill` | `/plugin marketplace add cursor/plugins` | `npx skills add …` 或複製到 `.claude/skills/` |
| 授權 | MIT | MIT | MIT |

pstack 一欄以 [cursor/plugins](https://github.com/cursor/plugins/tree/main/pstack) 主分支的 README 為準；ant-mode 改寫參考的是 [michael-denyer/pstack-claude](https://github.com/michael-denyer/pstack-claude) 的 Claude Code 版本，0.10.0 起也參考 cursor/plugins 本身（commit 記錄於 `UPSTREAM.tsv`）。old-coder 一欄以 [AmazingAng/old-coder](https://github.com/AmazingAng/old-coder) 的 README、SKILL.md 與 references/gauntlet.md 為準。「未提及」＝該專案文件沒有寫，不代表不能做。比較日期：2026-11-28。

## 安裝

不需要上架任何官方目錄：這個 repo 本身就是自己的 plugin marketplace（`.claude-plugin/marketplace.json`），所以只要它是公開的，以下任一方式都能用。需要 bash 3.2+ 與 git。

**在 Claude Code 中**

```text
/plugin marketplace add yftzeng/ant-mode-skill
/plugin install ant-mode@ant-mode
```

**從終端機**（`--scope user` 為預設值，套用到這台機器上的所有專案；`--scope project` 記錄在 repo 的
`.claude/settings.json`；`--scope local` 記錄在你未納入版本控制的 `.claude/settings.local.json`）

```sh
claude plugin marketplace add yftzeng/ant-mode-skill
claude plugin install ant-mode@ant-mode --scope user
```

**從 clone 安裝**，例如要固定某個 commit 或離線使用

```sh
git clone https://github.com/yftzeng/ant-mode-skill.git
claude plugin marketplace add ./ant-mode-skill
claude plugin install ant-mode@ant-mode
```

**用量守衛是選配。** 同一個 marketplace 的第二個 plugin，會在某個 session、fork 或批次腳本快速消耗 token 時警告。它在每次工具呼叫都執行一個 hook，所以獨立安裝；沒有 ant-mode 也能用：

```sh
claude plugin install ant-usage@ant-mode
```

**不安裝，只試用一個 session**

```sh
git clone https://github.com/yftzeng/ant-mode-skill.git
claude --plugin-dir ./ant-mode-skill
```

更新：先執行 `claude plugin marketplace update ant-mode`，再執行
`claude plugin update ant-mode@ant-mode`；移除：`claude plugin uninstall ant-mode@ant-mode`。由 `ant init` vendor 進 repo 的 kit
會一直留在那裡，直到你刪除它（`ant doctor` 會回報落後於 plugin 的副本）。

repo 以 `.ant/config` 選擇加入，`ant init` 會寫好它。那裡的 session 會收到路由指示與 `ant` 指令的路徑；其他 repo 只會看到一行說明，以該 repo 自己的指示為準。想在所有地方都啟用，就在 `~/.claude/ant-mode/config` 寫入 `routing=always`。在你要處理的 repo 中：

```sh
<plugin>/bin/ant init      # vendor the kit into scripts/, write .ant/config, install the hook
<plugin>/bin/ant doctor    # check the copy, the hook and this machine
```

**釘選 repo 執行的 ant**（選用）。`ant init` 也會 vendor `scripts/ant`：只有當
ant-mode 正是 `.ant/config` 釘選的那一份才執行它——`ant_mode_version=` 須等於它的
`VERSION`，`ant_mode_tree=` 須等於其 payload（ant 載入的檔案：`bin/`、`libexec/`、
`kit/`、`skills/`、`hooks/`、`agents/`、`plugins/`、`.claude-plugin/`、`VERSION`）的雜湊，
所以只改文件的 ant-mode commit 不會移動任何釘選。依序找 `$ANT_HOME`、已安裝的 plugin、
`~/ant-mode-skill`；找不到 exit 127，找到但都不是釘選的那份 exit 126（payload 內新增、修改、
無法讀取的檔案，或其中的連結、FIFO、`.git`、`.gitattributes`、散落的 `.pyc`，以及根目錄的 `.gitattributes` 都算），從不靜默放行。用
`scripts/ant --tree-hash <ant-mode 目錄>` 取得釘選值（stderr 會列出雜湊的集合），
gate 與文件改呼叫 `scripts/ant <cmd>`。自己手寫過啟動器的 repo 改用 vendor 的這份
（`ant init` 不覆寫它沒寫過的檔案並指名它；在你刪掉它並重跑 `ant init` 之前，`ant doctor`
回報為 drift），並更新 `ant_mode_tree=` 一次：舊的整棵樹雜湊與 payload 雜湊不同。

你自己的 `CLAUDE.md` 仍然優先：語言、專案事實與團隊慣例都放在那裡（可以從
`skills/ant-mode/templates/CLAUDE.project.md` 開始）。

## 檔案配置

| 路徑 | 內容 |
|---|---|
| `hooks/` | SessionStart：選擇加入的 repo 印出 `routing.md` + `ant` 的路徑（小於 2 KB），其他地方只印一行；Stop：暫停中的審查，`review_stop_hook=on` 才開 |
| `skills/ant-mode/SKILL.md` | 迴圈、等級、規則，以及每條規則由什麼執行，小於 12.5 KB |
| `skills/ant-mode/templates/` | 一份功能規格、gauntlet.conf、一份專案 CLAUDE.md |
| `skills/ant-mode/references/workflow.md` | 迴圈的細節：目錄配置、一個變更從發現到 commit、原因不明的 bug、兩個開關 |
| `skills/ant-mode/references/orchestration.md` | 以全新 agent 進行長時間工作：每個階段一個並留下狀態檔、超過 `usage_ctx_handoff` 時的交接、外掛的 agent 與其壓縮視窗、兩個 checkout 共用一份記憶 |
| `agents/` | 外掛的 `ant-worker` 與 `ant-reviewer` agent，在交接點壓縮；`ant-finder` 是便宜的唯讀位置搜尋，結果由呼叫者再驗 |
| `bin/ant`, `libexec/` | init、doctor、spec、change、evidence、gauntlet（lint、suggest）、review（setup、plan、usage、decide、resume）、stale、post-deploy、push-scope、record、usage（report、check、ack、statusline-tap）、claude-batch、brief、verdict（tree、record、check、prune）、nightly（status、set、run、schedule、line）、backlog（show、table、timeline、check、config）、status、metrics、pending |
| `.ant/work/`（在你的 repo 中） | 會忽略自己（`ant init` 會寫入它的 `.gitignore`；你的 `.gitignore` 永遠不會被修改）。存放一個變更的 base、核准、略過項目、筆記與 EVIDENCE，以及 kit 寫出的所有紀錄檔（`.ant/work/logs/`，或 `.ant/config` 中的 `logs_dir=`）。功能規格與決策紀錄納入版本控制；`scripts/commit.sh --change <name>` 會把核准、情境、判決與決策附加為 trailer |
| `specs/features/*.md` | ant-mode 自己的 Gherkin 功能規格；測試以 `# @S-<feature>-NNN` 註解標籤標出它們的情境。0.9.3（含）以前的修訂紀錄寫於 ant-mode 搬到這裡之前，它們所依據的決策紀錄沒有一起搬過來。這個 repo 自己的 `.ant/config` 讓 `ant spec lint` 檢查它們，`ci.sh` 會執行 |
| `docs/backlog.md` | ant-mode 自己的 backlog，採 `ant backlog` 讀取的通用格式 |
| `test/mutants/*.list` | 守門機制自己的變異：`kit/scripts/mutants.sh -f test/mutants/libexec.list -- bash test/ant.test.sh`（`mutants-sh.list` 要對一份副本執行；需要幾分鐘，所以不在 `ci.sh` 中） |
| `skills/ant-mode/references/gauntlet.md` | 各生態系的關卡層級（Rust 包含 miri），以及每條 gauntlet 規則由什麼執行 |
| `skills/ant-mode/references/measure.md` | 一個量測數字成為證據之前要回答的七個問題；多輪之間只看一個指標 |
| `skills/ant-mode/references/review.md` | 第 3-4 級審查：由作者以外的模型審同一份 diff、失敗模型、什麼會擋下與什麼被捨棄、註解、主審的五個分類、`review.md`；`ant review setup|plan`；`ant setup` 涵蓋每一項由人決定的設定 |
| `skills/ant-mode/references/nightly.md` | 選用的夜間模組：首次使用的提問、`.ant/nightly.conf`、通知管道與其密鑰 |
| `skills/ant-mode/references/backlog.md` | backlog 排序：Domain / Dependence / Impact、Fastest 與 Optimal、批次切點、表格與費用欄、時間線；每個 repo 特有的寫法都是 `.ant/config` 裡的 `backlog*` 鍵（`ant backlog`） |
| `skills/antchup/` | 進度回報 skill（`/antchup`、「排程?」）：先是各計畫一表（未完成、今天完成、現況；數字來自 `ant backlog show --plans-md`）與接下來的順序，再是什麼在等你、每件交辦的結果、以時間線呈現的排程、只有你能做的決定；事實來自 `ant status`。改編自 pstack 的 ketchup，MIT 授權聲明在其 `NOTICE` |
| `skills/backlog/` | backlog 排序 skill（`/backlog`、「接下來做什麼」）：把 `references/backlog.md` 變成可直接下的指令；方法只在那一份檔裡 |
| `kit/scripts/` | 由 `ant init` vendor 進 repo：commit.sh + hook、logged.sh、detach.sh、mutate-check.sh、mutants.sh、sigpipe-scan.sh、gate-stdout.sh、modelcheck.sh、ui-walk.sh、probe.sh、一個最小的 precommit.sh，以及它們的測試；_backlog_ranking.py 與 _backlog_dangling_shas.py，repo 自己的 lint 也能執行的 backlog 計數與引用檢查 |
| `ci.sh` | 這個 plugin 必須通過的所有檢查；最後一行為 `ant-mode ci: ALL PASS` |

kit 是複製進 repo，而不是從 plugin 執行：repo 的 gate 與 CI 會呼叫這些腳本，而放在 plugin
裡的腳本，會在 plugin 被移除的那天讓每個呼叫端壞掉。

## 0.20.17 的變更

- `ant push-scope` 只在其他 checkout 的 last-gate 紀錄所記的 commit 屬於本 checkout 的歷史(是 HEAD 的祖先)時才採用,所以它跑過的 gate 與背後的檔案都在要推送的內容裡;在 worktree 分支上放寬 gate、又沒進到 HEAD 的紀錄不會放行任何 commit(feature commit,S-commit-020)。被其他 checkout 紀錄放行的 commit 會標出 `-- cleared by <checkout>'s record`。本 checkout 自己的紀錄照舊。
- kit 腳本沒有變:有釘版的 repo 重新釘版,不必重新 vendor。

## 0.20.16 的變更

- `ant push-scope` 讀取同一個 clone 每個 checkout 的 last-gate 紀錄(feature commit,S-commit-020):在另一個 worktree 或主 checkout 通過的 gate,現在不論 push-scope 在哪裡跑,都算數。其他 checkout 的紀錄與本 checkout 的讀法相同(位於該 worktree 內的一般檔案、在那裡沒有被 git 追蹤、最多 4096 bytes),而且只認完整的 commit id;git 舊於 2.36 時不讀其他 checkout,並且明說。
- 沒有 upstream、沒有 `origin/<branch>` 也沒指定 base 時,`ant push-scope` 與 origin 的預設分支比較(`origin/HEAD`,否則 `origin/main`,再否則 `origin/master`,一律是遠端追蹤 ref,不會是 tag),並在單獨一行寫出。指定的 base 解析不到時照舊停下。
- kit 腳本沒有變:有釘版的 repo 重新釘版,不必重新 vendor。

## 0.20.15 的變更

- SubagentStop hook 把卡住的 worker 送回(feature stuck-hook,S-stuck-hook-001..006):`.ant/config` 設 `stuck_hook=on` 時,sub-agent 結束時若它自己的 detach job(它自己 transcript 裡的「detach: started」行)有 `.pid` 沒有 `.rc`,或它第一個提示指定的 status 檔第一行不是 LANDED、BLOCKED 或 READY,就帶著原因送回。harness 會為它自己的背景工作喚醒的 worker 放行。每個 agent 至多送回 `stuck_hook_max` 次(預設 3,上限 10);只讀檔案,不跑任何指令或測試,出錯一律放行。沒設這個 key 時一切照舊。
- `ant workers` 唯讀列出最近結束但沒完成的 worker:status、log 多久沒動、job 是否還在跑(`--hours`、`--dir`)。
- kit 腳本沒有變:有釘版的 repo 重新釘版,不必重新 vendor。

## 0.20.14 的變更

- `ant wt land` 經 `wt_land_cmd=` 整個交給 repo 自己的 land(feature wt,S-wt-009):只讀 main checkout 的 `.ant/config`(worktree 的分支不能指定自己的 land),只在你信任的 repo 執行,拆成字詞、不經 shell,從 main checkout 以 exec 取代 `ant`,所以 pid、訊號、輸出與 exit status 都是 land 的。`land` 之後的字詞原樣傳入,只有 `-F` 後面的相對路徑會依你所在的目錄換成絕對路徑。kit 自己的檢查、claim、套用與 commit 都不跑。沒設這個 key 時一切照舊。
- kit 腳本沒有變:有釘版的 repo 重新釘版,不必重新 vendor。

## 0.20.13 的變更

- `ant wt` 多兩個 key 接 repo 自己的判斷,只在你信任的 repo 裡執行,拆成字詞、不經 shell(feature wt,S-wt-007、S-wt-008):`wt_check_cmd=` 整個取代 `ant wt check`(輸出與 exit status 都是它的);`wt_landed_cmd=` 取代 `rm` 自己的未提交與主線檢查:在名稱與 worktree 檢查之後、刪任何東西之前,以 `<name> <path>`(與 `--force`)執行;exit 0 表示工作已落地(或同意丟棄)且 worktree 已準備好(封存、git 刪不掉的快取),rm 以 `--force` 的方式刪除;1 什麼都不刪,加 `--force` 也一樣;其他 status 為 exit 2。沒設這兩個 key 時一切照舊。
- 規則表要求:改動純粹的解析、排序或金額函式時至少加一個 property test(judgment;S-gauntlet-028)。
- kit 腳本沒有變:有釘版的 repo 重新釘版,不必重新 vendor。

## 0.20.12 的變更

- `ant wt new|check|test|land|rm <name>`(feature wt,docubank `scripts/wt.sh` 的通用部分):一個變更的短期 worktree,位於 `<parent>/<repo>-wt-<name>`、分支 `<name>`。`new` 從主線建立並執行 `wt_setup_cmd=`;`test` 在其中執行 `wt_test_cmd=`;`check` 列出超過 `wt_max_age_hours=`(預設 24)、有未提交改動、落後主線,或已落地可 rm 的 worktree(只警告);`land` 在 `wt_claim=`(預設 `main-busy`)認領下,透過 `scripts/commit.sh --change <name>` 把分支以一個 commit 放上主線,拒絕不是以主線 HEAD 為基底的分支(從不替你 rebase)、有改動的 worktree 或主 checkout,以及改動 `scripts/commit.sh` 或 pre-commit hook 的分支;commit.sh 沒有提交時把主 checkout 還原。`rm` 刪除 worktree 與分支後執行 `wt_teardown_cmd=`;worktree 有改動,或其分支或 detached HEAD 上有內容不在主線、也不在它的某次落地裡的 commit 時拒絕(什麼都不刪;`--force` 丟棄並列出丟棄了什麼)。submodule `ignore=`、diff driver 與 textconv 都不會遮住工作;git 讀不了歷史時 rm 與 check 會明說(exit 2)。各 key 只在你信任的 repo 裡執行,拆成字詞、不經 shell。kit 腳本沒有變:有釘版的 repo 重新釘版,不必重新 vendor。

## 0.20.11 的變更

- `ant batch changes | bisect -- <check...>`(feature batch,從 docubank 的 `scripts/batch.sh` 搬來):主線上的完整 gate 紅了時,批次就是最新一個 tree 帶有 `batch_layer=`(預設 `ci`)通過 `ant verdict` 的 commit 之後的 first-parent commit。`changes` 列出它們與 `batch_trailers=` 指定的 trailer(預設 `Change`);`bisect` 在暫用 worktree `<parent>/<repo>-wt-bisect`(自建自刪,或沿用本 repo 已存在的乾淨 worktree 並放回原處)以二分法跑你指定的檢查,指出第一個失敗的 commit 與要跑的 revert。在 HEAD 通過、或在綠色基準也失敗的檢查會被拒絕並印出最後幾行;某次探測讓 worktree 變髒、exit 124 以上(逾時、無法測、沒跑、被殺),或失敗且有一行符合 `batch_noverdict=`,就停下、不指認任何 commit。每個 repo 同時只有一個 bisect(git common dir 裡的鎖,直接拒絕、不等待);呼叫者匯出的 `GIT_DIR` 會被拿掉。只在你信任的 repo 裡執行;不執行 `.ant/config` 裡的任何指令。kit 腳本沒有變:有釘版的 repo 重新釘版,不必重新 vendor。

## 0.20.10 的變更

- `agents/ant-finder.md`:唯讀靠工具,不靠指示。工具只有 Read、Grep 與 Glob,拿掉 Bash(0.20.9 允許的 `find` 與 `git log`,其 `-exec` 與 `--output=` 會寫檔)。它沒有 shell:檔案時間、git 歷史、行程表、測試、建置、資料庫與網路,一律寫出指令交給呼叫者執行。`test/context-diet.test.sh` 把它的 frontmatter 限定為 name、description、model、tools 與 autoCompactWindow 五個鍵(不得有會加上 Write 與 Edit 的 `memory:`),每行一個 `key: value`,值裡不得有 `---`。kit 腳本沒有變:有釘版的 repo 重新釘版,不必重新 vendor。

## 0.20.9 的變更

- `agents/ant-finder.md`:便宜的唯讀位置搜尋(haiku;只有 Read、Grep、Glob 與 Bash),回答「X 出現在哪裡」,結果是 `path:line`。列出每個查詢與命中數,從不把否定當事實(「上述查詢未找到」),回報 0 筆前先跑一次正對照,並說明沒搜的範圍;結果由呼叫者再驗。不用於稽核,也不用於答案是「沒有」的問題。
- `SKILL.md` 第 9 節(Compaction):保留這個任務打開過哪些 reference 與指引,繼續前重讀一次。

## 0.20.8 的變更

- `scripts/ui-walk.sh`:沒給 `--base-url` 且 `.ant/config` 有 `walk_up_cmd=` 時,runner 用 repo 自己的命令啟動要走查的 app(`<walk_up_cmd> <app>`,stdout 最後一行是 base URL,只接受 `http(s)://<host>[:<port>]`),有 `walk_seed_cmd=` 就跑(印 `<role>=<檔案>` 行,以 `UI_WALK_SEED` 與 `--role` 對應的 `UI_WALK_CREDENTIALS` 交給 walk),走查,並在 up 沒失敗之後的每個結束路徑(含 INT 與 TERM)跑一次 `walk_down_cmd=`。up 或 seed 失敗是跑不起來的走查(INCONCLUSIVE);down 失敗是清理失敗(exit 1)。`<app>` 是 `--app <name>`,否則是 change 名;`--seed <flag>` 傳 seed 旗標。這些鍵只在你信任的 repo 跑(`ant.trustedRepo`,與 `ant status` 相同);其他地方在任何東西執行前就拒絕。給了 `--base-url` 或沒設這些鍵,行為不變。釘版的 repo 要重新 vendor `scripts/ui-walk.sh`。

## 0.20.7 的變更

- `scripts/commit.sh`:`.ant/config` 設 `gate_refuse_pipe=on` 時,stdout 是管線(`| tail`、`| cat`、command substitution)的 commit 會在讀 `-F -` 或跑 gate 之前 exit 2,所以不跑 gate 的 `--red` 或 covered commit 不會把管線的狀態當成自己的結果交回。導向檔案、終端機、`scripts/logged.sh` 與 `scripts/detach.sh` 照舊 commit;stdin 不檢查。這個鍵的其他值會被拒絕並指名。預設關閉。

## 0.20.6 的變更

- `scripts/detach.sh`:送到背景工作 pid 檔的 HUP、INT 或 TERM 現在會停下整個工作,連同它的子程序。工作以自己的 process group leader 啟動,supervisor 把訊號轉送給那個 group(pid 為備援),所以不轉送就結束的 wrapper(例如 `logged.sh`)不再留下仍在執行的子程序。轉送訊號後,`.rc` 要等 group 清空才寫入;過了 `DETACH_TERM_GRACE` 秒(預設 10)仍在的成員會寫進工作 log,再送一次訊號會再轉送。自己結束的工作照舊立刻有 `.rc`。

## 0.20.5 的變更

- `ant evidence --batch` 讓產生的 spec index 通過 moved 檢查:工作中的 `.ant/config` 與成員分岔點設定裡的 `index=` 指向同一路徑,且它在成員的 tree 與 HEAD 的 tree 裡都是一般文字檔時,各自新增 scenario(因而改寫 index)的成員可以合成一批,不再被拒絕為「changed above it in the stack」。其他路徑、連結、或被頂層改動的 `index=` 照舊拒絕。`ant spec index` 寫不進 index 時 exit 1,批次頂層也會拒絕這次執行寫不進或必須改寫的 index。
- `ant backlog`:已宣告的 plan 若未完成項目全是 review LOW、低優先(`backlog_low_pri=`,預設 `P3 P4`)或時間閘門中,在 `show`、`--plans-md` 與 task 標題顯示為 `<name>_low`(`--plans` 多出 `low` 與 `display`),`ant backlog tasks` 把它排在有實際工作的 plan 之後,宣告的排名不變。`backlog_low_re=` 與 `backlog_trust_re=` 可調整比對;信任邊界的項目會讓 plan 維持實際工作。每個讀取端都在下一個標題處結束一個項目,所以後面標題下的時間標記不再擋住上方的項目。

## 0.20.4 的變更

- `scripts/commit.sh` 只在以下條件都成立時才接受 batch land 的 gate cover:`batch_land_env=` 標記等於 main checkout 的 `<logs_dir>/detach` 下 `main-busy.d/owner` 的第一行、該行是 land wrapper 的格式 `wt-land-batch pid <pid> ...`、且 `<pid>` 是這次 commit 正在執行的上層程序。手動取得的 claim、被終止的 land 留下的 claim、連結形式的 `main-busy.d` 或 owner 檔、或未 commit 的 `logs_dir=`(改從 HEAD 的 `.ant/config` 讀取)都不再 cover gate,改為執行 gate。被拒絕的未 commit 設定 key 印出的值不含控制字元或 bidi 字元。
- `ci.sh` 在 probe 與各 suite 前 unset `LOGGED_DIR` 與 `DETACH_DIR`,在 `logged.sh` 或 `detach.sh` 下執行與直接執行得到相同結果。

## 0.20.3 的變更

- kit 的 `scripts/ant` launcher 不會再因 `~/ant-mode-skill` 前進超過 pin 住的版本而讓所有 consumer 停擺:在沒有設 `ANT_MODE_HOME`、預設候選都不符 pin 時,它也會試 clone 已登記的 git worktree(取自 clone 自己的 `git worktree list`,不讀全域或系統 git 設定),執行第一個 VERSION 與 payload hash 都符合 pin 的。worktree 若根目錄或 payload 屬於其他使用者或 group/others 可寫、到 `/` 為止任一上層目錄屬於你與 root 以外的使用者或在沒有 sticky bit 下 group/others 可寫、或路徑含換行,就會略過;其他 VERSION 的 worktree 合併成一行計數。沒有 `.git` 或 `.git` 壞掉的 clone 絕不會列出上層 repository 的 worktree。exit 126 的拒絕訊息最後會給出建立方式:`git -C <clone> worktree add --detach <dir> <pin 住版本的 commit>`,再 `chmod -R go-w <dir>`。注意:umask 0002 的主機上 `git worktree add` 會留下 group 可寫的檔案與上層目錄,要 `chmod go-w` 後才會被接受。

## 0.20.2 的變更

- kit 的 `gate-stdout.test.sh` 不再需要 `scripts/precommit.sh`:`ant doctor` 要求每個 repository vendor 這支測試,但只在 `precommit.sh` 是 gate 時才要求它;0.20.1 的測試無條件複製它,所以 gate 是別的指令(`gate=make precommit`)的 repository 會出現 "cp: cannot stat .../scripts/precommit.sh" 和 5 個失敗案例而變紅。現在測試只在旁邊有 `precommit.sh` 時才跑 S-gate-stdout-003 的案例,否則印一行 `SKIP @S-gate-stdout-003 (5 cases): ...`;`gate-stdout.sh` 的 S-gate-stdout-001/-002 檢查在任何地方都會跑。

## 0.20.1 的變更

- `ant evidence <name> --tier N --hold-to-land`(預設關閉):自己取得 heavy slot 的一次 run 通過後,把 slot 保留成 land hold,直到 land 腳本呼叫 `ant slot release <name>`(land 成功、失敗或放棄之後)或到了期限:HEAD 的 `.ant/config` 的 `land_hold_minutes=`,1-240,預設 30。其他 change 會像等一個執行中的 run 一樣等這個 hold(`--no-wait`:BUSY,exit 75);持有 hold 的 change 從同一個 repo 的任何 worktree 重跑時會立刻接手自己的 hold,所以 land 移動了 main 之後的重跑不用排在佇列後面。一個 batch 只由它的 top 持有一次。`ant slot show` 印出 slot 的狀態;`ant slot release <name> --force "<why>"` 釋放另一個 change 的 land hold,絕不移除執行中 run 的 lock。超過期限、讀不到期限或期限超過 240 分鐘之後的 hold,由下一個 run 接手。主機上較舊的 ant 會忽略 hold(已知限制)。
- batch 的 member 現在可以和它上面的 change 共用一份 feature spec,條件是 member 的範圍與它上面到 HEAD 的所有 commit 對那份 spec 都只在 Revisions 段末尾追加行,以真實 diff 判讀(兩邊都是一般 100644 文字檔、沒有 NUL byte、位於 HEAD 與 member base 兩邊的 `features=` 之下)。對共用 spec 的其他修改仍會拒絕這個 batch,所以每個都只追加一行 Revisions 到同一份 spec 的 change,只要跑一次 evidence,而不是各跑一次。

## 0.20.0 的變更

- `ant claim take|release|show <name>` 寫出 `ant status` 早已在讀的 claim:目錄 `<detach dir>/<name>.d`(DETACH_DIR,否則是主 checkout 的 `<logs_dir>/detach`,所以每個 worktree 看到同一個 claim),裡面是一行的 owner 檔。`mkdir` 是原子的 test-and-set:十二個同時搶,剛好一個成功。`release` 必須用 `--owner` 給出同一行,而且只移除除了 owner 檔外什麼都沒有的 claim(rmdir,絕不 rm -r);`show` 對本機、以 `--pid` 取得且行程已結束的 owner 加上 "owner process gone: ..."。它不等待、不排隊,也不會拆掉過期的 claim。detach 路徑中的連結、離開 repo 的相對 DETACH_DIR 或 `logs_dir=`、不合法的名稱或 owner,都在建立或讀取任何東西之前以 exit 2 拒絕。
- `.ant/config` 的 `commit_msg_conventional=on`(預設 off)讓 `scripts/commit.sh` 在 gate 之前拒絕主旨不是 `<type>[(<scope>)][!]: <description>` 的訊息,type 為 Conventional Commits 的類型(build chore ci docs feat fix perf refactor revert style test);scope 可含空白("fix(a, b): ...")。`commit_msg_subject_allow=<ERE>` 放行 repo 自己的主旨格式(例如它的 merge commit)。兩個 key 都像 `secret_scan=` 一樣要先 commit。固定版本的 repo 要重新 vendor kit(commit.sh)。
- `scripts/gate-stdout.sh <name>`(kit)在 gate 的 stdout 是 pipe 時 exit 2,`gate | tail` 不會再讀成綠燈;`.ant/config` 有 `gate_refuse_pipe=on`(預設 off)時,`scripts/precommit.sh` 會先呼叫它;同一個鍵也讓 `scripts/commit.sh` 在自己的 stdout 是 pipe 時先拒絕,不讀也不提交,`commit.sh --red ... | tail` 也不會讀成綠燈。檔案、終端機、`scripts/logged.sh` 與 `scripts/detach.sh` 都會通過。固定版本的 repo 要重新 vendor kit(gate-stdout.sh、precommit.sh)。
- `kit/scripts/logged.test.sh`:logged.sh 的 exit status、完整 log、摘要、`--progress` 行與有上限的 sink 現在各有一個測試(specs/features/logged.md)。

## 0.19.0 的變更

- 紅燈的 batch 不必多跑一次就會指出紅燈指向哪個變更:`ant evidence <top> --batch ...` 對每個紅燈 layer 印出 `! batch attribution: <layer>: <hint>`,top 的報告多一節 `## Batch attribution`。layer 的紅燈行(沒有對上時改讀 `<path>:<line>` / `File "<path>", line <n>` 位置行)提到 batch 中某個變更在其 stack 範圍內改過的路徑(top 也算)時是 `likely <change> (<path>)`;對上多個時是 `likely one of ...`;某條紅燈行曾在同一個 tree 上先紅後綠(top 或成員的 `runs.tsv`)時是 `flaky-or-unattributed`;其餘是 `unattributed`。只顯示 git 的路徑。它只是提示、不是判決:成員報告、判決與 exit status 都不變。不做 bisect。
- `ant evidence` 的紅燈行(S-evidence-024)先把每行 log 截到 4096 字元,行尾空白改用從尾端掃描移除:舊的寫法遇到長串空白時是平方級(每 4 KB 的空白行約 80 ms,每 MB 要幾分鐘,而且佔著 heavy slot)。
- antchup 的回覆以每個 plan 一列的表格開頭:`ant backlog show --plans-md [--lang en|zh-TW|zh-CN] [--since D]` 印出 Markdown 表格,依排名每個宣告的 plan 一列,再加 `default`(#、plan、未完成、今天完成、留給 agent 填的空白現況欄),數字與 `--plans` 及 DONE 行相同;格內的 `|` 與反斜線會跳脫。接著是接下來的順序,再依原順序接 antchup 既有各節;「since your last message」不再重複每個 plan 的行。用 `--since` 時完成欄寫出該時間範圍。沒有宣告 plan 時只印一行說明,不印表格。

## 0.18.1 的變更

- `scripts/commit.sh --change <member>` 只在最上層變更的報告成立時才替批次成員略過 gate:top tree 必須是本 repo 的 tree,本 repo 的某個 worktree 必須有 top 在該 tree、同一次執行與同一批次的 PASS 報告,並列出此成員與它自己的 tree,且每個 covering layer 都通過;"member k of n" 必須與列出的名字相符。否則印出 `batch cover not taken -- <why>; running the gate` 並執行 gate。新的 `.ant/config` 鍵 `batch_land_env=<VAR>` 讓略過 gate 另外需要該變數有值(land 包裝腳本的標記;與 `gate=` 一樣須已提交)。0.18.0 只看成員自己的那一行,直接提交成員時會在沒有任何 layer 跑過的 tree 上略過 gate。固定版本的 repo 要重新 vendor kit(commit.sh)。

## 0.18.0 的變更

- 批次 evidence:最多 4 個疊起來的變更跑一次 evidence 就能落地。每個成員跑 `ant evidence <member> --tier N --batch-member`:除 layer 外的所有檢查,結尾是 `verdict: BATCH-READY`,它不能提交。接著由最上面的變更跑一次 `ant evidence <top> --tier N --batch <a>,<b>,<c>`(成員的變更目錄,由下而上);通過時每個成員的報告改為 PASS,加上一行 `- batch: member k of n (...) -- layers ran on tree <top tree> ...`,批次紅燈時沒有成員通過。`scripts/commit.sh --change` 依這一行加上 `Evidence-batch:` trailer。成員自己的 tree 沒跑過任何 layer,所以落地必須帶上整疊。固定版本的 repo 要重新 vendor kit(commit.sh)。
- ant 自己的測試:review-lint 速度檢查改量 lint 的 CPU 時間而不是牆鐘時間,主機忙碌時不再變紅。

## 0.17.1 的變更

- `commit_msg_ascii=on` 時,`scripts/commit.sh` 把每個 `--trailer <value>`(或 `--trailer=<value>`)當作 commit message 文字檢查,全是 ASCII 就提交,不再拒絕所有 `--trailer`;含非 ASCII 的值仍不提交。固定版本的 repo 要重新 vendor kit(commit.sh)。

## 0.17.0 的變更

- `.ant/config` 設 `commit_msg_ascii=on` 時,`scripts/commit.sh` 拒絕含任何非 ASCII 位元組的 commit message(預設 off)。固定版本的 repo 要重新 vendor kit(commit.sh)。
- 規則表:兩個站得住的設計只在難以復原之處不同時才停下來給選項;否則採用慣常預設並說出來。
- `ant backlog show` 與 `tasks` 把一段期間內(今天,或 `--since`)在 git 歷史中刪除的條目算成完成。
- 重工作位置先依 plan 排名、再依到達順序:change 在 `.ant/work/<name>/plan` 或用 `ant evidence --rank` 宣告排名。

## 0.16.0 的變更

- `ant evidence` 在第一個 layer 之前取得整台主機唯一的重工作位置;第二個執行會用一行字等待(`--no-wait` 結束碼 75),失效的持有者會被接手。
- `scripts/mutants.sh --copy` 先跑一個把副本弄壞的 canary;測試仍然綠就代表讀的是原 checkout,執行停下(結束碼 3)。被 signal 結束的 canary 不算證明,結束碼 2。固定版本的 repo 要重新 vendor kit。
- backlog 可宣告 plan(`- plan \`name\` rank N -- <檔案>`)並以 `plan:<name>` 標記條目;`ant backlog show` 與 `check` 依 plan 計數,`show --plans` 每個 plan 印一行 PLAN json,antchup 先報 plan。
- `ant doctor --gate-canary` 在連結的 worktree 裡證明 commit gate 檢查的是這個 worktree(`.ant/config` 的 `gate_canary=`)。
- `ant review lint <name> [--tier N]` 一次列出所有紀錄錯誤,附 file:line 與修法,不跑任何 layer。
- `ant pin show | keep-old <dir> | set <dir>` 讓使用端 repo 換 pin 不會紅 gate;對未核准的 change 下 `ant change new <name> --base <rev>` 只移動它的 base。
- `ant backlog tasks` 從 plan 產生 task list 鏡像並附 digest;`ant status` 說明已套用的鏡像是否過期。

## 0.15.1 的變更

- `ant change new <name> --base <rev>` 可從 HEAD 以外的版本開始一個 change(必須是 HEAD 的祖先,記成完整 sha)。沒給 `--base` 而 HEAD 已有 mainline 沒有的 commit 時,`change new` 會說出來,並印出從 merge-base 重新開始的那一行指令。

## 0.15.0 的變更

- `.ant/config` 的 `security_lens_names=` 可指定 repo 自己的安全審查 lens,用於第 3-4 級的安全審查;要先 commit 才算數,相似名稱或空名稱會被拒絕。改動這一行的 commit 需要 `scripts/commit.sh --lens-because "<原因>"`,它會寫入 `Lens-override` trailer,`ant push-scope` 會把這種 commit 列出來給人看(沒有 trailer 就是 FAILED)。不設這個鍵的 repo 維持現有的 lens。釘選的 repo 要重新釘版並重新 vendor `scripts/commit.sh`。

## 0.14.1 的變更

- kit 的 `mutants.test.sh` 只要求 kit 自己的測試(第 2 行 `# Part of the ant-mode kit`)遇到第一個失敗就停。0.14.0 會要求它旁邊的每個 `*.test.sh`,所以 vendor 了 kit 的 repo 會因自己的測試而失敗。釘選的 repo 要重新釘版並重新 vendor `scripts/mutants.test.sh`。

## 0.14.0 的變更

- `scripts/mutants.sh --case '<command>'`（可重複）：多個檔案組成的測試套件以 case 執行。每個 case 在 baseline 時追蹤一次（bash `set -x`，經 `BASH_ENV`）；變異先跑離被改行最近的 case，第一次殺死就停；存活的變異跑過每一個 case，所以分數與整套一樣。判決前一行統計 case 執行次數。在 `test/mutants/review-usage.list`（14 個變異、三套測試）上的量測見 commit 內文。
- 只有在變異下，測試指令才會看到 `MUTANTS_FAIL_FAST=1`；kit 的 bash 測試套件（以及本 repo 的）在第一個失敗的檢查就 exit 1。
- `scripts/mutants.sh --copy`：在開始時取的 checkout 副本上變異（HEAD 加上所有追蹤與未追蹤、未忽略的檔案），審查修正可以同時落在 checkout，也沒有人會讀到變異後的檔案；最後一行寫出它跑的 tree，checkout 之後有變動時也會說明。任何變異之前先跑一次 canary：把副本裡列出的第一個檔案整個換掉再跑測試；測試仍然全綠就表示測試命令沒有讀副本（容器掛載的是 checkout、用了絕對路徑），整次執行以 exit 3 停下。
- `scripts/sigpipe-scan.sh [--allow <file>] <file>...`：在 pipefail 下的測試套件裡，管線接到 `head` 或 `grep -q/-m/-l/-L`（SIGPIPE 141 會讓通過的檢查變紅，或在 `!` 下讓失敗的變綠）。`ci.sh` 以 `test/sigpipe.allow` 掃描本 repo 的測試套件，記下既有的 170 個，數字只能往下調。
- 釘住版本的 repo 要重新釘（`scripts/ant --tree-hash`）並重新 vendor kit（`ant init --force` 更新 `scripts/mutants.sh`、新增 `scripts/sigpipe-scan.sh`）。

## 0.13.7 的變更

- tier 3 的 failure model 多列兩種要考慮的模式：重複投遞（duplicate delivery）與恢復時的突發（a burst on recovery）。SKILL.md 列出它們，`## Modes` 空白時 `ant evidence` 的提示會點名它們，`references/review.md` 說明各由哪一層涵蓋，`references/gauntlet.md` 各有一列（每則訊息投遞兩次的測試；積壓下重啟的測試）。釘住版本的 repo 要重新釘（`scripts/ant --tree-hash`）；kit 不變。

## 0.13.6 的變更

- `ant backlog timeline` 標出 Optimal 方案：第一行是 `Optimal：B0 6 → B1 1、2 → ...`，由 milestones 依序推導，不寫在 plan 裡（時數與條數的標頭接在它後面）。Fastest 改為結構化：`"fastest": {"order": ["5", "1", "2", "3", "4"], "why": "<簡短理由>"}`，畫成 `Fastest：5 → 1 → 2 → 3 → 4、<why>` 或 `Fastest：與 Optimal 相同`；不是 row 的 id、漏掉或重複的 row、順序與 Optimal 不同卻沒有 why、why 重複 Fastest 標籤，都會被拒絕。字串形式仍可畫出並在 stderr 警告，只保留到 0.13.6。schedule 時間軸不變。釘住版本的 repo 要重新釘（`scripts/ant --tree-hash`）。

## 0.13.5 的變更

- 變更在核准前先寫下成果：`ant change new <name> --outcome "<誰能做到或看到什麼>" --not "<不做什麼>"`（或 `ant change outcome <name>`）。tier 2 以上 `ant change approve` 與 `ant evidence` 的自動核准沒有它就拒絕（`--tier 1` 免除）；0.13.5 之前記錄的核准不再檢查。核准後改動成果算漂移。`ant evidence` 需要一行 walk 紀錄 `Outcome: VERIFIED|NOT VERIFIED|INCONCLUSIVE <怎麼走的> [outcome <hash>]`（hash 由 `ant change outcome` 印出；走的是別的成果就失敗）；`scripts/commit.sh --change` 加上 `Outcome`、`Outcome-not`、`Outcome-walk` trailer。原因與用法：`references/workflow.md` 的 "The outcome"。釘住版本的 repo 要重新釘（`scripts/ant --tree-hash`）並重新複製 kit（`ant init`）。
- `.ant/config` 的鍵不論檔案多長都讀得到：`review_tier<N>=` 等鍵原本以管線交給 `grep -q`，它找到就提早結束，在 `pipefail` 下讀取端收到 SIGPIPE，於是 16 KB 的設定被讀成「tier 4 從未設定」，`ant review plan` 改列預設審查者（另一家廠商）。`ant nightly` 與 session-start、stop hook 同樣修正；`test/raw-read.test.sh` 禁止這種寫法。
- `ant record lint`：lessons 計數的每一部分（載入檔標題、索引列、封存檔標題）各有自己的測試。行為不變。

## 0.13.4 的變更

- `ant record lint` 每個 lessons 檔各用一個敘述讀取，所以每個直接讀取都有自己的 `test/raw-read.allow` 條目：以前一條條目同時涵蓋載入檔與封存檔的讀取，封存那一行新加的讀取不會被標出。行為不變。釘住版本的 repo 要重新釘（`scripts/ant --tree-hash`）。

## 0.13.3 的變更

- `ant record lint` 計算紀錄裡實際有的教訓數：載入檔的標題、索引列與封存檔標題中不重複的 id。以前在 `lessons_loaded=index` 下只數載入檔裡的全文，而那裡沒有全文，所以顯示 `0 lessons`。釘住版本的 repo 要重新釘（`scripts/ant --tree-hash`）。

## 0.13.2 的變更

- **`ant record sync` 不再把封存檔清成空白。** 載入的 lessons 檔沒有任何全文時（`lessons_loaded=index` 下只有索引的檔），sync 會把封存檔每一行變成空行，還印出 OK：awk 的 `FNR == NR` 判斷把空的「載入 id 清單」當成封存檔來讀。現在沒有東西要複製時 sync 什麼都不改寫；某一節在載入檔沒有對應全文、卻會少掉一行時，它拒絕並且不寫入。曾在這種形狀下跑過 sync 的 repo，請從 git 還原封存檔。
- 每個 `ant record` 子指令都會拒絕它不接受的參數（exit 2，印出用法）；以前 `ant record sync --check` 會真的執行一次 sync。
- `lessons_loaded=index` 下，索引改用純文字兩欄 `| L-<n> | <title> |`：第三欄永遠只會寫「已封存」。舊格式的索引仍可讀取，寫入時沿用它自己的格式，但 `ant record lint` 會失敗，直到執行 `ant record migrate-index`（試跑，逐行印出會改的內容）再執行 `ant record migrate-index --apply`。釘住版本的 repo 要重新釘（`scripts/ant --tree-hash`）。

## 0.13.1 的變更

- `/backlog` 把 backlog 排序方法變成可直接下的指令，與 `/antchup` 相同；方法仍只在 `references/backlog.md`。釘住版本的 repo 要重新釘（`scripts/ant --tree-hash`）。

## 0.13.0 的變更

- **每個釘選的 repo 都要重新釘選一次。** `ant init` 會 vendor 釘選啟動器 `scripts/ant`，`ant doctor` 像檢查 kit 其他檔案一樣檢查它。它只雜湊 ant 載入的 payload（`bin/`、`libexec/`、`kit/`、`skills/`、`hooks/`、`agents/`、`plugins/`、`.claude-plugin/`、`VERSION`）並列出這個集合，所以之後只改文件的 commit 不會移動釘選；這一版改了雜湊的集合，請執行 `scripts/ant --tree-hash <ant-mode 目錄>`，更新 `ant_mode_version=` 與 `ant_mode_tree=`。手寫的啟動器改用 vendor 的那份。
- **Tier 3-4 的審查檔要寫更多。** review.md 缺 `- load: <假設的負載> (<來源>)` 這一行，或 Act on / Consider 的項目缺四個部分（`does:`、`goes wrong:`、`fix:`、`if skipped:`），`ant evidence` 就失敗；舊檔也一樣，訊息會指出要補哪一行或哪一部分。發現跨組只編一次號，審查者會讀每個改了簽章之處的呼叫端。
- Surgical 有了重用階梯：取第一個站得住的階（不需要、這裡已有、標準函式庫、已安裝的相依、一行、最少的程式碼），但絕不砍掉驗證、防資料遺失、安全或無障礙。任務回覆的最後一行是「沒做 / 沒查 / 風險」，或「none」。
- 失敗帳本：`ant record new failure` 在 `failures=`（預設 `docs/failures.md`）寫入一筆 `I-<n>`（任務、prompt、檢查、觀察到的輸出、值得重跑的條件），只能追加；`ant record rerun` 追加一筆有日期的結果，從不自己執行檢查。
- Backlog 路線：rows.json 的項目可帶 `route`（ready 附 `check`、checks-first 附 `owner`、owner decision）；表格多一欄 Route，時間線拒絕含 checks-first 或 owner decision 項目的 ready 里程碑。
- `ant metrics revert-rate`：兩個相鄰時間窗內，被 revert 的範圍內原始 commit 佔範圍內原始 commit 的比例，以百分點表示變化，分母為零時寫「unavailable」而不是 0；範圍來自 `--scope` 或 `metrics_scope=`。

## 0.12.1 的變更

- 環境裡有 `ANT_HOME` 時（Apache Ant 的使用者與 GitHub 的 runner 都有），session 開始與 Stop 的 hook 不再壞掉：plugin 從自己的檔案找出所在目錄。

## 0.12.0 的變更

- ant-mode 等你開口：只有在有 `.ant/config` 的 repo，session 才會被導向 skill；想在所有地方啟用，就在 `~/.claude/ant-mode/config` 寫 `routing=always`。其他地方 hook 只印一行。
- 用量守衛成為獨立的 plugin `ant-usage`。**更新的人在安裝它之前沒有守衛**（`claude plugin install ant-usage@ant-mode`），session 開始時會提醒。`ant usage` 與 `ant claude-batch` 不需要它也能用。
- 帳號的每週規則改為選配：設定 statusline tap 之前，或寫了 `usage_account=off`，都是關閉。
- 可在原廠 macOS 上執行（bash 3.2、沒有 GNU 工具），缺工具時降級而不是失敗：`ant capabilities` 說明這裡能用什麼，`references/harness.md` 說明在其他 agent 裡怎麼做。

## 0.11.0 的變更

- 證據只算這個變更自己的工作。rebase 之後，變更的 base 會往前移到它與主線的 merge-base（`mainline=`，預設 `main`，否則 `master`；必須是確切的分支，符號 ref 視為它指向的分支），而且只越過分支從主線 first-parent 線取得的 commit；EVIDENCE 標頭寫明用哪個 base、為什麼，`scripts/commit.sh --change` 在合併時沿用這個 base。
- 在變更自己的分支上，級別下限讀取從 base 起的整個 diff（含 WIP commit），也讀 base 的政策；在主幹上仍只讀未提交的檔案。
- `ANT_GATE_ENV_PASS=VAR1,VAR2` 把指定的呼叫端變數傳給單次 `ant evidence` 的各關卡層；載入器、shell 選項與 git 重新定位類變數一律拒絕，名稱寫進報告並隨 commit 帶走。
- `ant nightly`：修復 agent 只在它撤回不了的通知管道下執行（Slack、email 或指令；Discord 與 Telegram 同類）；`ant nightly set` 依一次呼叫留下的值判斷；機密檢查雜湊權限、擁有者、大小與內容，遇到 FIFO 不會卡住；通知檔被改動是獨立的紅燈；紅燈夜晚被跳過的重跑不再重送。
- `ant backlog` 與 `references/backlog.md`：依 Domain、Dependence、Impact 排序 backlog，Fastest 與 Optimal、批次切點、4-6 列的表格與依顯示寬度繪製的時間軸；數量、漂移、有時間閘的項目與懸空的 commit 引用都來自 kit 的 `scripts/_backlog_ranking.py` 與 `_backlog_dangling_shas.py`，repo 自己的 lint 不需 plugin 也能執行；每個 repo 特有的字詞都是 `.ant/config` 裡的 `backlog*` 鍵。已經自有 `scripts/_backlog_ranking.py` 的 repo，要在 `ant init` 前移除它，否則 `ant init` 會回報它與 kit 不同。
- `antchup` skill（改編自 pstack 的 ketchup，MIT）依 `ant status` 幫使用者跟上進度：持有中的 claim、從各自檔案讀出的背景工作、佇列、部署階段（取自你自己的 git config 的指令，逐一 repo 設定；絕不取自 `.ant/config` 或其他 clone 帶來的檔案），以及有人該做的事，一行一個事實，唯讀；repo 文字印出時不帶控制字元或雙向文字字元。
- `ant status`、`ant backlog` 與 `ant stale` 只在你信任的 repo 裡讀取該 repo 自己的設定與檔案、執行它設定的指令，做法同 git 的 safe.directory：`git config --global --add ant.trustedRepo <它的頂層目錄>`（實際路徑，完全比對；linked worktree 隨其主 checkout 受信任）。其他 repo 裡，`ant status` 只印 git 的分支與 HEAD，`ant backlog` 用預設值，各附一行說明如何信任該 repo；clone 或 tarball 都無法設定它。只在你願意自己執行它的 `.ant/config` 時才信任一個 repo：信任後，它的設定決定讀什麼，它的 `deployed_sha_cmd=` 會在「接下來做什麼」時執行；clone 了它不是信任的理由。未信任時，閘門擋的是 clone 帶來的內容（檔案、連結、`.ant/config`、歷史的形狀）。從別處解開的 `.git` 目錄（tarball、zip、共用磁碟）不在範圍內，與 git 自己的模型相同：git 會對你擁有的任何 repo 執行它的設定，所以只在由 git 建立 `.git` 的地方執行 ant（與 git）。
- property layer 要說出它產生了什麼：標 `# property` 的 layer 每個 property 印一行 `property: <name> examples=<n> [max_len=<m>] seed=<s>`，列在 Property runs；沒有、`examples=0` 或沒有 seed 都算失敗。標 `@property` 的 scenario 要有呼叫 property-based 函式庫的測試，或寫 `# no-property: <理由>`（`ant spec lint`）。
- 形式驗證只在其產物存在處建議：`ant gauntlet suggest` 只在 spec、harness 或相依存在時建議 TLC、Quint、Lean、Dafny、Kani、CBMC、JBMC、CrossHair、Gobra、Bombadil、Schemathesis、Porcupine、Elle。`scripts/modelcheck.sh` 在以 digest 固定的容器（jar 以 sha256 固定）中跑 TLC，分清 PASS、VIOLATION、DEADLOCK、TOO SMALL 與 BROKEN；`ant gauntlet lint` 要求狀態下限與同一 spec 的負向對照，spec 必須寫明其抽象。references/gauntlet.md 新增 Formal verification 一節。
- UI walk 有了執行器：`scripts/ui-walk.sh` 以 base URL、角色與旅程執行 walk 腳本，保留截圖或影片，並寫入該旅程的 VERIFIED、FAILED 或 INCONCLUSIVE 行：跑了但失敗的 walk 會讓 `ant evidence` 失敗（旅程壞了）；無法執行的 walk（exit 77、找不到指令，或在第一個步驟前就停下）是 INCONCLUSIVE 的債。設定 `ui_paths=` 時，改到使用者可見檔案的變更需要一個引用其目錄的 walk，或一行 NOT VERIFIED（記錄下的豁免，以 walk debt 帶走）。nightly replay 可讀到 `ANT_NIGHTLY_DIR`。
- `ant metrics`：視窗內的 revert（依 trailer 與主旨）、一週內 commit 的 fixup（估計）與 hotfix；唯讀，從不擋關。
- 由 repo 自行開啟的審查預算（預設沒有）：`review_budget_tier<N>=`，或隨每 1000 行變更增加的 `review_budget_tier<N>_base=`。`ant review plan --change <名稱>` 在每輪前檢查；超出時，只剩低風險且遞減的問題就停止並記入 backlog，其他情況暫停等操作者決定（`ant evidence` 顯示 PAUSED，commit.sh 擋下綠燈 commit），直到 `ant review decide continue|stop|skip`。`ant pending` 列出等待中的項目；Stop hook 預設關閉（`review_stop_hook=on` 才開），每個決定狀態只問一次。
- 教訓從第一次更正起就要指名執行它的檢查：`Enforced by: <路徑>` 或 `judgment: <理由>`（`ant record lint`）；`ant record grandfather` 列出規則之前寫的教訓，該清單只減不增。
- 長時間的 agent 會交接：每次呼叫的 context 超過 `usage_ctx_handoff`（預設 300k tokens）時，用量守衛要 agent 寫下狀態檔（`ant brief --status`）後結束；`usage_mode=block` 會拒絕其他所有呼叫。從 `usage_ctx_warn`（預設 250k）起 context 規則先警示：做完手上這一項，然後交接。poll 規則指出在大 context 上反覆執行的同一個等待或檢查，dupmem 規則指出從第二個 checkout 再次載入的記憶檔；單一一次長時間阻塞等待兩者都不會觸發。
- `ant usage report --attribute`：用量花在哪裡——依角色、依步驟、依呼叫時的 context 大小——重複載入的記憶檔、等待／輪詢的比例與壓縮次數；US$ 只來自你連同來源一起寫下的價格。
- 外掛附帶 `ant-worker` 與 `ant-reviewer` 兩個 agent，在 300k 時壓縮（`autoCompactWindow`），以及 `references/orchestration.md`：每個階段一個全新的 agent 並留下狀態檔，絕不接續一個跑了好幾天的 agent；等待鎖或佇列就結束這次執行。
- `ant doctor` 會指出內容只有 `@import` 的 `.claude/rules` 檔（路徑範圍的規則不會展開它們）。`lessons_loaded=index`：`ant record new lesson` 把全文寫進封存檔，載入的檔案只加一列索引。
- 0.11.0 審查後的強化：審查預算、`ant pending` 與 Stop hook 只把 `.ant/work` 底下的檔案當成本儲存庫的一般檔案讀取（絕不經由連結、最多 1 MiB），並拒絕連結形式的 `.ant` 或 `.ant/work`；記錄的 base 只以 commit id 交給 git；預算追加只認 ant 寫出的格式，並在報告、commit（`Evidence-budget-raise`）與 `ant push-scope` 中列出；`modelcheck.sh` 拒絕 shell 無法比較的下限或狀態數；過了交接點後，唯一的一次等待必須是只由等待與檢查組成的呼叫；VERIFIED 的旅程必須引用自己旅程的 walk；`ant metrics` 只在你信任的儲存庫讀取 hotfix 紀錄；`ant doctor` 與 `ant init` 執行 kit 自己的 `probe.sh` 與 `install-hook.sh`，絕不執行儲存庫內的副本，doctor 只在你信任的儲存庫執行 `allow_list_cmd=`，`ant doctor`、`init`、`status`、`push-scope`、`hotfix`、`brief` 與 session hook 讀取 clone 帶來的每個檔案都經由同一個讀取器（一般檔案、絕不經由連結、有大小上限、位於儲存庫內）；存在卻未被讀取的 `.ant/config`（連結、非一般檔案、超過 1 MiB、位於儲存庫外）絕不被當成空的：每個從它取得政策的指令，以及 kit 的 `scripts/commit.sh`，都會停下並說明原因與修正方法；`ant init`（含它執行的 `ant record grandfather`）與 `ant hotfix start` 絕不經由連結寫入，只在 checkout 內建立目錄，kit 的 `install-hook.sh` 絕不讀寫連結形式或非一般檔案的 hook，也不接受離開工作樹的相對 hooks 目錄；git 追蹤的 hotfix 紀錄或 last-gate 紀錄（在此工作樹的 index 或 HEAD 中、不分大小寫，或位於 submodule 等其他工作樹）不被當作本機的紀錄；`test/raw-read.test.sh` 是針對常見寫法的絆線而非證明，`libexec/` 或 `hooks/` 新增未經讀取器的儲存庫路徑讀取時會失敗，現有的每一處都列出理由。

## 0.10.0 的變更

- `ant verdict tree|record|check|prune`：某一層在某個確切 tree 上的判決，只有在沒有任何疑點時（rc 0、同一個 tree 或建置相同的等價 tree、24 小時內、每個欄位一行）才讓後續步驟沿用。
- 審查：只有使用者會遇到的 bug、失敗的關卡或出貨的錯誤文件才會擋下，且要有一次執行或 file:line 追蹤證明；Dismissed 必須附反證，信任邊界的發現不能由作者自行駁回；新增 Dropped 分類。第 3-4 級寫 `failure-model.md`：變更之所以安全的那一個事實、確定程度與證明它的指令。
- UI 走查以 VERIFIED、NOT VERIFIED 或 INCONCLUSIVE 結束；後兩者成為列管的債，由 `ant push-scope` 列出。報告與 commit 記錄是哪一版 ant 判定的。
- `ant nightly`：選用、只增不減的夜間執行，每晚都有報告（預設關閉；skill 會先詢問）。
- `scripts/mutants.sh --kill-rc / --kill-match`：只有測試執行器的「測試失敗」才算殺死（預設 rc 1）。
- bug 流程：症狀要經真實路徑重現兩次，絕不注入；計畫先追蹤變更觸及的每個系統。

## 用量守衛

hook 由 `ant-usage` plugin 提供（見安裝）。以下指令是 ant-mode 的 `ant usage ...`；只裝 `ant-usage` 時則是 `bash <plugin>/libexec/ant-usage.sh ...`。

用量：批次或長時間的工作在開始前，要先說明每次呼叫的 token 數 x 呼叫次數（先量一次呼叫）；用量守衛會在突增時警告，使用者可以暫停。除此之外沒有任何東西會警告：一個長時間的互動 session 每次呼叫帶著 410-590k token 的
context，就用掉了某個帳號每週用量的 77.9%；而在 repo 內啟動的 316 次
`claude -p` 呼叫，每次載入約 136k token 的專案 context，一天內就增加了 6.4%，並使每週用量超過上限。

分成三層。誤擋很難避免，所以預設由守衛警告、由人決定（2026-11-09）：

1. **警示**（`usage_mode=warn`，預設）。PreToolUse hook 會在每次工具呼叫前執行
   `ant usage check`。它只讀取該 session 的 transcript 自上次呼叫以來新增的內容（最多讀最後 2 MB；在這裡對一份 577 MB 的
   transcript，每次呼叫約 50 ms）。規則觸發時會加入一則以 `⚠ USAGE ALERT` 開頭的 systemMessage，列出數字與補救方式，並要求 agent 在下一個安全的時間點停下來回報。第一次觸發時顯示，之後在條件持續期間每
   `usage_warn_every`（20）次呼叫顯示一次，超過兩倍時每 5 次顯示一次。`ant usage ack` 可讓它安靜一小時。
2. **對話之外。** 規則觸發期間，statusline tap 會在你的 statusline 前面加上紅色的
   `⚠ usage: burn 12.3M/h`；`usage_notify_cmd`（只限你自己的設定）每個事件執行一次，警示內容由 stdin 傳入，以
   detached 方式執行，最多 10 s。
3. **人的停止權。** `ant usage pause --all | --session <id> [--reason
   "..."]` 會拒絕該 session 的每次工具呼叫（或所有 session 的呼叫，以及每次
   `ant claude-batch` 呼叫），直到執行 `ant usage resume --all | --session <id>`。這兩個指令以及 `ack`
   都要在終端機或用 `!` 執行：agent 一個都不能執行。`ant usage report` 會列出 session id。

`usage_mode=block` 恢復以拒絕來暫停：burn、account 與 batch 規則會拒絕每次呼叫，直到執行
`ant usage ack`，而直接執行的 `claude -p` 會被拒絕。repo 可以收緊為 block；放寬只能來自你自己的檔案。

門檻值來自你自己的 `~/.claude/ant-usage/config`（`key=value`；這是唯一可以放寬門檻、設定
`usage_mode=warn` 或 `usage_guard=off`、或提供 `usage_notify_cmd` 的地方），以及 repo 的
`.ant/config`，後者只能讓門檻更嚴格：

| 規則 | 預設值 | 觸發條件 |
|---|---|---|
| context | `usage_ctx_warn=250000` | 最近一次呼叫帶的 context token 數超過此值：做完手上這一項，然後交接 |
| burn | `usage_burn_pause=10000000` | 該 session 最近 60 分鐘用掉的單位超過此值 |
| account | `usage_week_pct_per_hour=5` | 七日用量 % 在最近一小時上升超過此點數，或照此速度會在 `usage_project_hours=5` 內、且在重置前達到 100%；選配：設定 statusline tap 之前，或在你自己的設定檔寫了 `usage_account=off`，都是關閉；設定過但停掉的 tap 會說出來 |
| lean | -- | Bash 中的 `claude -p` 缺少 `--setting-sources user`、`--strict-mcp-config` 或 `--tools`（建議改用 `ant claude-batch`） |
| batch | `usage_batch_pause=5000000` | 最近 60 分鐘內每次 `ant claude-batch` 呼叫（所有工作合計）用掉的單位超過此值 |
| fork | `usage_fork_ctx=100000`、`usage_fork=deny` | 最近一次呼叫帶的 context 超過此值時發出的 `subagent_type: "fork"` 的 `Agent` 呼叫：兩種模式下都會拒絕（設為 `warn` 只警示，`off` 則允許），除非它的 prompt 有一行 `ant-fork-ok: <reason, 20+ characters>`（記錄在 `~/.claude/ant-usage/fork.jsonl`）；替代做法是開一個全新的 agent，讓它的 prompt 指向 `ant brief` 的輸出 |
| handoff | `usage_ctx_handoff=300000` | 最近一次呼叫帶的 context 超過此值：寫下狀態檔（`ant brief --status`）後結束；block 模式拒絕其他所有呼叫（status*.md 檔、`ant brief --status`、回報與一次等待仍允許）；超過後 context 規則不再另外提示 |
| poll | `usage_poll_repeat=3` | 在 context 超過 `usage_ctx_warn` 時，最近 10 次呼叫中同一個等待或檢查出現這麼多次：兩種模式都是警示 |
| dupmem | -- | 從 repo 的第二個 checkout 再次載入的記憶檔：兩種模式都是警示 |

單位是 input token 等價量，依 API 牌價比例估算（input 1、cache write 1.25、cache read 0.1、output 5），不是方案本身的計算方式。

守衛是用來抓出意外的用量暴增，無法阻止以同一使用者身分執行、刻意要繞過它的 agent。在 warn
模式下，唯一會拒絕的情況是：使用者的暫停；agent 自行 ack、暫停、恢復或寫入守衛的狀態（`~/.claude/ant-usage/state`）；以及
fork 規則。寫入使用者設定、已安裝的 plugin 副本（位於 `~/.claude/plugins` 下）或 `~/.claude/settings*.json`，在 warn 模式下會警示，在 block 模式下會被拒絕。檔案一律依解析後的路徑比對，從不依拼寫比對；訊息文字、heredoc
內容與唯讀指令從不讀取：repo 自己的 `.claude/settings.json`、`package.json` 或 `usage_report.csv` 都是一般檔案。repo 內的 plugin 副本仍可編輯，因為那正是開發中的那一份。repo 的
`.ant/config` 最多讀取 64 KB，從不透過 symlink 讀取，也從不在使用者的暫停之前讀取；`usage_notify_cmd`
只從你自己的設定檔執行，且該檔案必須屬於你、不可被群組或所有人寫入。無法涵蓋的：藏在變數、base64、alias 或 function 裡的指令、python/perl one-liner、在內部呼叫 `claude`
的腳本——這些由 `ant claude-batch` 以及 repo 自己對呼叫點的掃描涵蓋，而這兩者仍然是硬性的。

帳號的七日與五小時 % 只能透過 statusline 的輸入傳到 hook。要記錄它們，請包裝你的 statusline 指令：`"command": "<plugin>/bin/ant usage statusline-tap --then '<your command>'"`。tap 會在 `~/.claude/ant-usage/statusline.jsonl` 附加一行快照（超過 1 MB 時修剪），把同樣的輸入交給你的指令，而且絕不會讓
statusline 失敗。沒有它時，account 規則關閉，其他規則照常運作。`ant usage report [--days N] [--session ID]` 會依日期與 session、依批次工作印出單位、呼叫次數與每次呼叫的
context，有快照時也會印出帳號的時間序列。

腳本化的呼叫改用 `ant claude-batch --name <job> --budget-calls N
--budget-tokens T [--tools X] -- <prompt>`，而不是 `claude -p`：它一律以精簡模式從全新的暫存目錄執行，並使用
`--permission-mode dontAsk`（預先允許指定的工具，Read / Glob / Grep 只限各 `--add-dir` 之下），超過
`--timeout`（600 s）的呼叫會被停止，只印出結果文字，把每次呼叫的用量記錄到 `~/.claude/ant-usage/batch.jsonl`，工作預算用完後拒絕下一次呼叫（exit 3，並附上數字），且第一次呼叫超過 20k 單位（`--max-call-tokens`）時停止整個工作：那次呼叫就是量測，而一次精簡呼叫只有幾千；重設被停止的工作需要 `--confirm-halt`。收到訊號或逾時，會殺掉該呼叫的 process group 並結算它的預留額度。每次呼叫的額外開銷約 50 ms。

## 需求

bash 3.2+、git、POSIX awk/sed/grep/find。不需要 jq 或 node。`ant usage` 需要
python3（標準函式庫）；沒有它時，守衛與 tap 會自動停用。`detach.sh`
另外需要為工作建立自己的 session（`setsid`）以及預設的訊號處理（`env --default-signal` 或 perl）；`scripts/probe.sh` 會端到端地實測這台機器，`ant doctor` 會回報結果。

缺少工具不會讓 hook 出錯：沒有 python3、沒有 git、不在 repository 裡，或不在 Claude Code 裡時，需要它的那一層會自動退開，其餘照常運作。`ant capabilities` 列出這裡哪些層可用，以及不可用的層改用什麼做法；它一律以 0 結束。若使用 Claude Code 以外的 agent，`skills/ant-mode/references/harness.md` 對照了 skill 用到的 Claude Code 名稱。
