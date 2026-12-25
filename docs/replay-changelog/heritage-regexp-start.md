# 从正则开始读 heritage 继承项

- **做什么**：`interface I extends /re/ {}` 和
  `class C implements /re/ { m() {} }` 保住 regexp literal、声明及 body，
  并在继承项范围报告 TS2499 / TS2500。`/=` 开头、转义斜线、flags、注释、
  列表中段及 LHS 后缀由同一路径读取。
- **为什么**：继承项名字读取在 `/` 处先报告却仍把它当 identifier 消费，
  caller 接着在 `re` 处报缺少接口/类 body，整个声明和 body 丢失。继承项是
  表达式位；在首 token 是 `/` 或 `/=` 时调用已有 `parseLeftHandSideExpression`
  入口，让既有 literal 路径重扫 regex lexer mode，而不是另造 regex 分支。

## 边界

- 只在当前继承项首 token 为 `/` 或 `/=` 时改走表达式入口；正常名字与 `this`
  仍走原路径。没有输入扫描或 lookahead，也没有 checkpoint/回卷；但每个
  heritage item 仍执行一次 tag 比较并初始化/读取 `misplaced`，这项新增判断
  有真实成本、未测，不宣称零成本。
- 表达式读完仍走原 `types.parseTypeArguments` 与继承项 finish，再由
  `parseHeritageClause` / 接口或类 owner 处理逗号和 body。`/re/` 后接
  `, B` 是两项；列表中段和接口成员保留。失败直接在当前消费点返回，不把
  identifier 路径作为二次尝试。
- 合法 `class C extends /re/ {}` 仍走原有 superClass 表达式入口，不变。
  `pp:false` 和 detached 打印不另改；regexp literal 不需要括号保护。
  `parseLeftHandSideExpression` 会接收部分后缀；已对 `.source`、`?.x`、`()`、
  `!`、`[0]`、模板、`?.()`、`<T>()`、`<T>`、`?.x()`、`![0]` 在 native/wasm ×
  pp true/false 下断言 detached print/reparse 与原树等价；未验证的组合不作覆盖
  声明，若后续出现打印加括号导致重解析失败须阻断或收窄。
- 未完成：`interface I extends (typeof A)` 的括号起点仍为 c738 原失败路径；
  本 slice 不新增公开 AST 表示或 wire 字段，也不改通用 strip/printer。

## 负控

- 未终止 regex：`interface I extends /re { x: number }` 与跨行 `/re\n{}`
  由既有 regexp lexical error 返回失败，报告 lexical diagnostic，不 fallback
  为 identifier；后续独立语句仍可恢复。未把它当恢复成功。
- `/re/z`、`/re/gg` 保留既有 invalid-flag 诊断以及继承项 2499/2500，
  声明与 body 保留。
- 既有合法名字、`class extends`、`this`、`A<T>`、`typeof`、括号旧失败路径
  均与 c738 parent 对照。

## 验法

`test/parser/misc/ts/heritage-regexp-start.ts` 钉 regex 主体、`/=`、flags、
注释、列表、后缀、class implements、合法后续与两个 invalid 负例；
`test/parser/native.test.ts` 比较 native/wasm 的 AST/诊断/tokens、print 与
reanalysis；`test/codegen/print.test.ts` 覆盖 `preserveParens:false` 的 print、
detached `structuredClone` 和 reparse；`test/analyzer/scopes.test.ts` 检查
恢复项后的 `after` binding 仍在 `functionBody` 并 reanalyze。
原 runner 生成新 fixture snapshot；TS fixture 143/143。完整结果：parser 84
pass/1 skip，analyzer 309 pass/18 skip，ast 36 pass/4 skip，codegen 127 pass/13
skip，`zig build test` 13/13 steps 130/130；typecheck/sourcemap/runtime exit 0。
同一 `heritage-regexp-start-probe.mjs` 的 112 项在 native/wasm × pp true/false
通过，包含后缀 gate。未测性能。

## 父提交

`c738b204fdd282591c93e509a569b33af9fcebed`
