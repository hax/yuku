# 仅在唯一缺口是函数体右括号时保留 EOF 部分函数体

- **做什么**：函数、函数表达式或块箭头已经消费函数体 `{`，读到 EOF 仍没有对应
  `}`，且到达该 `{` 前的解析没有任何诊断、读取 `{` 后 token 和函数体期间也没
  有新增诊断时，保留已解析语句、`function_body` 节点与函数作用域，并报告原来
  的缺右括号诊断。此前声明会退化为无体的 `TSDeclareFunction`，箭头/函数表达
  式会丢函数体或整个外层。
- **为什么**：`parseBlockFunctionBody` 在 `Parser.parseBody` 读到 EOF 后把
  `expect(.right_brace)` 的失败一律变成 `null`，调用方把它当作“没有写函数
  体”。但只在这个右括号是函数体唯一缺口时才能把已读部分当作函数体，其它坏
  体必须保留父结果。

## 严格 U1 子集契约

- 唯一入口是 `functions.parseBlockFunctionBody`。进入时记下解析诊断数，先经
  原来的 `expect(.left_brace)` 消费 `{`（其 `advance` 取到 body 首 token 的
  lexer 错误也计入），再用 `parseBody(.right_brace, .function)` 读到 EOF。
  只有进入时诊断数为 0、body 期间未新增诊断、随后原 `expect(.right_brace)`
  在 EOF 报告缺 `}` 时才 finish `function_body`。因此全文前面已有解析诊断
  或参数/箭头头部已有诊断也会保守地保留父的无体结果；不是完整 U1。
- `expect` 非 EOF 的失败仍返回 `null`；合法体和已经闭合的体完全沿用父路径。
  无体形态不变：合法 TS `function f();`、`declare function f();`、class/
  interface method signature 仍无函数体，`const f = () => 1;` 仍是表达式箭头；
  合法 overload 与实现共存不变。
- 已读部分体里的合法语句、`use strict` 指令、`const`/`let` 绑定和函数体
  scope 保留；缺 `}` 只使用原
  `Expected '}' to close the function body, but found end of file` 诊断。
  `function f() {` 得到带空 `BlockStatement` 的 `FunctionDeclaration`，不是
  `TSDeclareFunction`。
- 以下情况都保持父结果（**不截断诊断、不 rewind/checkpoint、不预扫、不改
  parseBody 或整个语句列表**）：
  - body 解析期间新增诊断：`return (`、未闭字符串、分号后未闭注释、未闭的
    `let x =` 尾项、子块/子函数缺 `}`、坏语句等；父的 `TSDeclareFunction`
    和全部诊断保留，不造函数体或 `if` 节点。
  - 参数等其他头部在进入 body 前已经报告的诊断也保留父结果，例如
    `function f(a =) {`；这是本子集的保守边界，不在本笔扩大恢复。
  - 完整闭合的函数体即使内部有诊断也完全走原路径，不在本笔改变。
- **方法仍不宣称交付**：`class C { m() { ... EOF` 与
  `const o = { m() { ... EOF` 经这个体入口后，外层 `class_body` / object
  literal 仍缺自己的 `}`，整棵外层仍不可达、顶层仍为空。相对父，它保留原
  function-body 诊断并多出外层缺 `}` 诊断（class `Expected '}' to close the
  class body, but found end of file`；object `Expected ',' or '}' in the
  object, but found end of file`）；这不是 method 恢复。
- 打印会为已恢复的干净部分体补上缺失的 `}`（如
  `function f() {\n  const x = 1;\n}`），重新解析没有缺括号诊断。这是 #96
  记录的打印差异，不是源码原样往返。公开类型、codec、诊断文本未改。

## 最小例

```ts
function f() {
  const x = 1;
  let y = 2;
```

EOF 处保留 `FunctionDeclaration`、两条语句与 `f`/`x`/`y` 绑定，唯一诊断是
EOF 处缺函数体 `}`。`function f() {\n  return (` 不是这个切片：仍保持父的
`TSDeclareFunction` 和两条原诊断。

## 验法（可复现）

新 fixture：`test/parser/misc/ts/partial-function-body*.ts`（合法 declaration /
overload + declaration / expression / arrow / directive / method boundary /
nested error / bad tail / lexer error / unclosed initializer）与
`function-body-complete-error.ts`、`test/parser/misc/js/partial-function-body.js`。
`test/parser/native.test.ts` 比较 native/WASM；`test/analyzer/scopes.test.ts`
验证函数体绑定及每个坏尾保留 `TSDeclareFunction`；
`test/codegen/print.test.ts` 验证补 `}` 与父打印。全量
`bun test test/parser`、`bun test test/analyzer`（仅父版已有两个 corpus
失败）、`bun run test:codegen`、`bun run typecheck`、`zig build test` 通过。

## 父提交

`650322082494b0b691da2e7702b5c487a61151f2`（decisions:43 的 U1 严格子集）。
