# 名字前缀 heritage 项的调用与可选链续读

- **做什么**：`interface I extends makeBase() { x: number }` 与
  `class C implements ns?.B { m() {} }` 保留完整的 `CallExpression` /
  `ChainExpression`、接口或类及 body，并报告 heritage 项限制诊断；
  `class C implements A, makeBase(), B { m() {} }` 的列表中间项也保住。
  连续后缀（`makeBase()().x`、`ns?.B.c`、`makeBase()!`）按完整链保留。
- **为什么**：heritage 的受限名字表达式在 `makeBase` / `ns` 后停住，父代码
  在 no-comma 出口已经完成 heritage parent，外层再遇到 `(` / `?.` 就丢整个
  声明。本项只把 `finishHeritage` 延迟到无逗号出口之后，使已读前缀能在同一
  owner 的续读中走完。

## 与当前正式 4352 的合成

- 当前 4352 的 `parseHeritageExpression` 在 `/re/` 起点用 `misplaced` 标记并
  已通过 `parseLeftHandSideExpression` 读取完整 LHS。本重放保留这一路径：
  `parseHeritageClause` 局部循环收到 `misplaced` 时在 `parseTypeArguments` 前
  继续报一次既有 2499/2500；续读条件带 `!misplaced`，因此不会在 regex 上再次
  续读、重复报告或改变范围/顺序。
- 只从没有 `has_type_arguments`（读 typeargs 前保存
  `types.isAngleOpen` 的结果；不能用失败返回的 `.null` 反推）、当前 token
  为 `(` 或 `?.` 的合法名字前缀续读。`A<T>.B`、`A<T>()`、括号/`new` 起点、
  未闭接口边界和空下标都保持当前 4352 行为，不扩这些范围。

## 边界

- 只接 heritage 没有 type arguments 的调用/optional-chain 续读；不实现
  invalid-start 恢复或 typearg continuation，不称 R10 已完成。
- `parseHeritageClause` 局部循环先做原 `eat(.comma)`：有逗号立即 finish
  当前项并继续，不在每个合法项前加 continuation 判断。续读完成后再
  `eat(.comma)` 可继续下一项，所以列表中间项也走同一所有权。
- LHS 后缀循环从 `parseLeftHandSideExpression` 抽出为
  `parseLeftHandSideContinuation`（一份实现，普通入口仍 always_inline）；
  heritage 入口只作一次向前续读，不 checkpoint、不回卷、不返回前缀重读；
  没有伪造节点。续读失败停在当前消费位置，由 owner 返回；后续合法声明仍可
  继续解析。
- 续读成功报告旧有 heritage 限制诊断：interface code 2499，class
  implements code 2500；`TSInterfaceHeritage` / `TSClassImplements` 字段注释
  说明 expression 也可是完整 call/chain。合法身份前缀/typeargs/其他诊断不变。

## 验法

`test/parser/misc/ts/heritage-call-continuation.ts` 覆盖调用、可选链、列表中段、
连续后缀、不支持的 typeargs/起点，以及同一列表 `/re/ + makeBase() + ns?.B +
Base<T>` 后接 `enum E { #x = 1, y = 2 }` / `const afterHeritage = 1`；
`test/parser/native.test.ts` 比较 native/wasm；`test/codegen/print.test.ts`
覆盖 print、detached `structuredClone` 与 reparse。当前对 4352 的回归对照
（含当前全部 regexp heritage sources、typeargs/失败、未闭接口边界与空下标的 96 项 mode 比对）全部相等；原 runner
347/347，TS fixture 148/148。短定向 analyzer scopes 17 pass、Native/Wasm
5 pass/1 skip、codegen 3 pass；`zig build test`、typecheck 通过。未跑全量或
性能基准。

## 父提交

`435217d603c2ad275e760f9bc47be3ab8be98ba9`（从旧已验 A′
`08beba04a8da6b3490dc753faf45e273e93ae6d9` 重放）
