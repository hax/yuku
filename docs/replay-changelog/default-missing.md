# R11 `export default` 缺默认值

- **做什么**：`export default ;`、`export default`（EOF）、块结束前的缺值导出不再
  整条丢失，保留 `ExportDefaultDeclaration` 与零宽空名
  `IdentifierReference` 占位，并继续报 `Expected an expression, but found ...`
  （`;`/EOF 的原文与原 span 不变）。`;` 并入导出 span 并消费；`}`、EOF 与下一条
  语句的起点不消费。`if (x) export default ; else {}` 的 else 可正常归属；
  `if (x) export default var y; else {}` 中默认导出在 `var` 前结束，`var y;`
  成为独立声明且 `if.alternate` 为 null，不把 else 错挂回去。
- **为什么**：旧 `parseExportDefaultDeclaration` 在默认值解析失败时返回 null，丢掉
  整个导出；下一声明被当成缺值后的标识符或一并丢失。元数据 consumer 也不能
  把恢复出来的错值当合法 default。

## 实现

- 复用 `syntax/ts/expressions.zig:isStartOfExpression`（设为 `pub`，经
  `syntax/expressions.zig` 包装）判断表达式入口；`default` 后的 `function` /
  `class` / `async function` / 装饰类 / TS `abstract class` / `interface` 仍走
  原有声明分支。换行与它们的关系保持原样：`export default\n1`、`\nfunction`/
  `class`、`\nimport(...)`/`import.meta` 都合法。
- `import` 用 lookahead 区分动态 import / `import.meta` / `import.source` /
  `import.defer` 与下一条 import 声明（string、`*`、`{`、可用 declaration 名）；
  `export default import "m";` 为缺值导出 + 后继 import 声明，`import;` 保持旧失败。
- 表达式入口无法开始、但仍为不可作普通标识符的保留字时，视为缺值并**留下当前
  token**；不把它预设为“下一条语句”，由既有 if / switch / try 或普通语句恢复
  认领。非 keyword 的 `,` / `)` / `]` / `:` 等边界暂不恢复，维持旧失败路径。
- contextual 名字的完整声明不丢：`export default let x = 1;`、TS
  `export default type T = number;`（以及 `using`、TS
  `declare class` / `namespace` / `module` / `global` 等已有 statement 入口判定的
  形态）会保留默认导出占位与下一条完整声明。读取时先按普通表达式尝试，
  表达式可完整读出时优先它：`let;`、`let[x];`、`let[x] = y;`、`type;`、
  `type = x;`、`type<T>(x);` 和 `let`/`type` 后换行形成 ASI 分句均保持原父行为；
  已开始但读不完整的表达式仍保留原表达式诊断，不改判为缺值。回退只在仅读出一个
  裸 contextual identifier 时生效：`let[x] y;` 这类已读完整非裸成员表达式的
  缺分隔符诊断不 rewind；真正的 `;` 消费后若 lexer advance 失败（如后续未终止
  字符串）也不回退。`await using ...` 先走 await 表达式路径，不按 contextual
  声明截断。既有 fixture
  `export-default-using` 由“body 为空”变为“缺默认值导出 + using 声明”。
- 缺值占位直接复用 a1cd 的 `expressions.addMissingExpression`；binder 既有
  `isEmptyExpressionPlaceholder` guard 不产生空 reference。没有新增 AST tag、
  schema、public type，也没有修改 `parseIfStatement`、binder、sourceType 或
  with/TS 阶段。
- 测试：JS/TS/comments/JSX fixtures 与 `native` 双后端清单；analyzer 断言
  `export default ;\nconst after = 1;` 保导出、无空 reference、导出记录
  `named default`（local null）、`exportedNames(["default"])` 与零宽占位；
  codegen 断言 print/reparse 与注释。

## 验证（固定源码/测试快照 `1adf3ccd2ce311bc8ecf52b7c1fe1b34bc587953`）

以下为重跑的实际稳定事实；其后提交只并入 runner 生成的 snapshots/results 与本
文档。离线执行，未跑 benchmark/全量外部语料。

- `zig build package` + npm build exit 0；`zig build test --summary all`
  13/13 steps、127/127 tests；`bun run typecheck` exit 0。
- `bun test/parser/run.ts` 318/318 misc passed、0 snapshot mismatch（comments 56、
  js 89、jsx 8、ts 132 各结果文件）；新增
  `export-default-missing-value` / `-clauses` / `-controls` / `-contextual`
  fixtures 的 snapshots 与结果由 runner 真实生成，既有 `export-default-using`
  snapshot 也由 runner 重写。
- `bun test test/parser` 77 pass / 1 skip / 0 fail；codegen 109 pass / 13 skip
  / 0 fail；ast 36 pass / 4 skip / 0 fail；analyzer 300 pass / 18 skip / 0 fail；
  sourcemap 与 runtime 均 exit 0。
- native/WASM 定向验：`verify-r11.mjs` 18 checks、boundary / contextual probe 与
  既有 missing-default probe 双后端一致；覆盖 `;`/EOF/块结束/下一条声明、if/else、
  try/catch/finally、switch case/default、孤立 clause 前进、动态 import、
  import.meta/import 声明、TS `<T>x` / `abstract class` / `interface` / `type` /
  `let`、`let` 成员/换行歧义与 contextual declaration、JSX `<X/>`、注释
  print/reparse、真实 detached Program 改值后的
  `reanalyze()`（无空 reference、exports 仍 named default、本地无关 binding
  保留）。

## 已知边界（不扩）

`export default ,;`、`)`/`]`/`:` 等非 keyword 边界与 bare `import;` 仍走原失败
路径；`try { export default catch {} }` 这类没有块闭合就遇到 clause 的旧畸形
语法可以继续前进并产生既有恢复诊断，但不承诺保住外层 TryStatement；没有为
孤立 else 增加专用状态。

## 父提交

`b5879e77135de1382bfdc5ac26635a170a17a1fe`（#74 已验父；其父
`a1cd28c7` 的缺失表达式 helper 与 binder guard 为本项依赖）。
