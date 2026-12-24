# `throw` 缺表达式在本层收尾

## 做什么

- `throw ;`：`throw` 后同一行遇到 `;` 时，在分号处报
  `Expected an expression, but found ';'`，用零宽空名 `IdentifierReference`
  占住缺失参数，保留 `ThrowStatement`；该 `;` 是该 ThrowStatement 的终止符
  （span 包含它）。`parseBody` / switch case consequent 收到正常的
  ThrowStatement 后自然继续读下一项，不依赖下一条以 `@` 开头，也不调用或
  扩展 `recover` 的扫描。
- `throw` 后换行：仍报原来的
  `Line break not permitted after 'throw'`（span 是下一 token）；在 `throw`
  关键字末端放缺参占位并结束本语句。下一个 token 原样留给下一条语句，
  不把 `@dec class`、普通表达式或 case 标签当作 operand 吞掉。
- 同一行 `throw` 后明确结束表达式的位置是 `;`、块结束 `}`、EOF：都报
  `Expected an expression` 并保留 ThrowStatement。其它已经进入表达式解析后
  的失败（例如 `throw 1 + ;`）仍走原失败路径，不发明占位。
- 合法 `throw value;` 保持真实 argument；`return;` 的参数仍是 `null`，没有
  给它造占位。没有新状态或 recovery 分支；binder 既有的零宽空名
  `identifier_reference` guard 使占位不产生空 Reference/空绑定。

## 换行与分号的实际归属

`throw\n;` 里真实分号位于下一行：先报原来的换行错误于该分号，随后这个
ThrowStatement 的 span 包含该分号，不另生成 `EmptyStatement`；这与当前
parser 既有 `return\n;` 将下一行分号收作 ReturnStatement 终止符的行为一致。
打印会规范化成 `throw ;`，重新解析后的诊断是缺表达式；这是 AST 不能保存
原始换行、只保留缺参占位的边界，不要求恢复前后错误文案逐字一致。`throw\n@dec`
的类/装饰器和 `throw\nnext()` 的下一表达式不丢，重分析/打印后只有这条
规范化诊断差异。

`throw` 后换行（或 `throw ;`）再遇到坏 token `@#` 的输入仍会前进并解析后续
`let`；不循环，也没有引入扫描/恢复状态。坏 token 的既有诊断和 next token
保留，虽然 program 现在多保留一个 ThrowStatement。

## 实现与兼容

- `expressions.addMissingExpressionAt(parser, at)` 是在给定位置放零宽空名
  `IdentifierReference` 的公共 helper，`addMissingExpression` 复用它在当前
  token 处放置。如果整合父的 empty-paren 候选已带同签名 helper，直接复用，
  不重复定义。
- 合法路径先走父提交原有的换行检查与 `parseFull`；成功时直接进入原有内联的
  `eatSemicolon` / `tree.addNode` 收尾，不再预先检查 `;`/`}`/EOF。只有
  `parseFull` 返回 null 的冷路径才检查它的 `prev_token_end` 是否仍在 throw
  末端、当前 token 是否还是原边界 `;`/`}`/EOF；满足才复用 `parseFull` 已报
  的缺表达式诊断并补占位，不重复报告，也不把 `throw 1 + ;` 等已消费 token
  的部分表达式失败算成完全缺参。判断“未消费”的本地 `throw_end` 是一个已
  有 `prev_token_end` 标量，不新增 Parser 字段。
- 没有修改 `recover`、`parseBody`、switch case header、全局 delimiter 状态或
  公开 schema。

## 验证（基线 `0fa15f39`）

以下是这个 cold-only 候选的实跑结果，不沿用前一轮 `6a40` 的结果。

- `zig build package` + npm build 与 `bun run typecheck` exit 0；
  `zig build test --summary all`（新鲜本地 cache）13/13 steps、129/129 tests。
- 完整 parser fixture runner（挂固定 corpus）：58148 个输入；192 个失败路径
  与 `0fa15f39` 的 accepted 列表（`<local-review-artifact>
  unicode-escape-final-failures.txt`）逐行相同，无新失败。全部 misc
  snapshots/results 通过；TS misc 134→135。没有运行 benchmark。
- `bun test test/parser` 80 pass；`test/ast` 40 pass；`test:codegen` 130 pass；
  `test:sourcemap` 54045/54045；`test:runtime` 通过。`test/analyzer` 336 pass /
  2 个既有 `utils/differential.ts:84:26` 失败。
- 外部固定语料 57824 输入父/候选 diff：**7 个变化，全部 `js/fail`**；无
  legal pass 变化。7 个输入的 diagnostics 完全不变，只把缺失的 ThrowStatement
  （以及换行后本应留下的下一语句）补回 program。
- native/WASM detached 探针（`<local-review-artifact>
  throw-missing-parity.mjs`）同时覆盖 reanalyze、print↔parse、行列 source map、
  注释、非法 token 进度和无空 Reference；11 个场景、两后端 `ok:true same:true`。
- 新增 fixtures：`test/parser/misc/ts/throw-missing-argument.ts`（及 snapshot/
  result 行）；analyzer、print 与 native 双后端有对应断言。并加入冷路径反例：
  `throw 1 + ;` 不产生占位/ThrowStatement；`throw; 'unterminated` 保留原缺表达式
  诊断，并在分号后推进时得到既有的 unterminated string lexical error；native
  双后端清单也包含这两者。

## 父提交

`0fa15f39ad40906e2d6446fbb52ccde85fb1f51b`。
