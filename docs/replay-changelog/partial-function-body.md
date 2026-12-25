# 当前函数体无新增诊断且参数列表未丢项时保留 EOF 部分函数体

- **做什么**：函数、函数表达式或块箭头已经消费函数体 `{`，读到 EOF 仍没有对应
  `}`，且当前函数体读取期间没有新增诊断、参数列表也没有丢项时，保留已解析
  语句、`function_body` 节点与函数作用域，并报告原来的缺右括号诊断。此前
  声明会退化为无体的 `TSDeclareFunction`，箭头/函数表达式会丢函数体或外层。
- **为什么**：`parseBlockFunctionBody` 在 `Parser.parseBody` 读到 EOF 后把
  `expect(.right_brace)` 的失败一律变成 `null`，调用方把它当作“没有写函数
  体”。只有当前体的读取没有产生别的诊断且头部没有丢失已读参数时，缺 `}` 才
  是当前体唯一新增的问题。

## 局部契约

- 唯一体入口是 `functions.parseBlockFunctionBody`。在 `expect(.left_brace)`
  前记下当前解析诊断数（也涵盖消费 `{` 时 `advance` 读取 body 首 token 的
  语法/词法错误），`parseBody(.right_brace, .function)` 返回后检查是否新增。
  原 `expect(.right_brace)` 仍在 EOF 报告缺 `}`；只有 `closed` 为 false、停在
  EOF、body 区间无新增诊断且当前 owner 允许 EOF 体时才 finish
  `function_body`，否则返回 `null` 保持父结果。
- 不以整个文件或此前已有诊断是否为空为条件，也不扫诊断列表。较早的合法声明
  或独立可恢复错误（`throw;`、`obj[]`、连父都不能保声明的 `const = 1;`）都不
  否决之后这个 function 的干净体：相同 function 自身 AST（忽略绝对 span）、
  functionBody 绑定、scope 与 print 保持与无前缀时一致；前缀各自保留原诊断/
  绑定。`throw;`/`obj[]` 的 print/reparse 仍保留自己的诊断。
- 当前 owner 从 `functions.parseFormalParameters` 得到局部的 `params_lost`
  事实：`parseFormalParameter(... orelse break)` 丢掉未 append 的参数，或
  binding rest 的 `parseBindingRestElement(... orelse .null)` 返回空时置位。
  这不是按诊断文案/源码形态筛选，也不把合法空参的 `items.len == 0` 当失败；
  已成功 append 的坏默认值参数（带类型的箭头 `(a: number =)`）不会置位。
  `params_lost` 以 owner 局部准入参数传入 `parseFunctionBody`，只阻止 EOF
  部分体恢复；完整闭合的 body 仍走父路径。
  - `function f(a =) {\n return a;` 与
    `function f(ok: number, a =) {\n return a;` 仍有父的
    `TSDeclareFunction`/`function f();` 或 `function f(ok: number);`；没有
    `FunctionDeclaration`、没有函数体绑定，`return a` 不产生引用。
  - rest 丢失路径 `function f(... , a) {\n return a;` 同样保持父声明/绑定。
  - 带坏默认值的 typed arrow `const f = (a: number =) => {\n return a;` 可继续：
    父整项缺失，候选保留参数/诊断/body，print 为
    `const f = (a: number = ) => {\n  return a;\n};`，重解析仍报告原参数错误，
    `a` 的绑定与引用仍在。
- 无体形态不变：合法 TS `function f();`、`declare function f();`、class/
  interface method signature 仍无函数体，`const f = () => 1;` 仍是表达式箭头；
  合法 overload 与实现共存不变。没有改动公开类型、codec、打印器或 AST 字段。
- **函数体自身有其它错误时仍保持父结果**（不截断诊断、不 rewind/checkpoint、
  不预扫、不改 parseBody 或整个语句列表）：body 解析期间新增诊断的
  `return (`、未闭字符串、分号后未闭注释、未闭 `let x =` 尾项、子块/子函数缺
  `}`、坏语句等，父的 `TSDeclareFunction` 与全部诊断保留，不造函数体或 `if`
  节点。完整闭合但内部有错的体走原路径，不变。
- **方法仍不宣称交付**：`class C { m() { ... EOF` 与
  `const o = { m() { ... EOF` 经这个体入口后，外层 `class_body` / object
  literal 仍缺自己的 `}`，整棵外层仍不可达、顶层仍为空。相对父，它保留原
  function-body 诊断并多出外层缺 `}` 诊断（class `Expected '}' to close the
  class body, but found end of file`；object `Expected ',' or '}' in the
  object, but found end of file`）；这不是 method 恢复。
- 打印会为已恢复的干净部分体补上缺失的 `}`（如
  `function f() {\n  const x = 1;\n}`），重新解析没有缺括号诊断。这是 #96
  记录的打印差异，不是源码原样往返。

## 最小例

```ts
function f() {
  const x = 1;
  let y = 2;
```

EOF 处保留 `FunctionDeclaration`、两条语句与 `f`/`x`/`y` 绑定，唯一诊断是
EOF 处缺函数体 `}`。同样 function 放在合法声明、`throw;`、`obj[];` 或
`const = 1;` 之后仍恢复。`function f(a =) {\n return a;` 不在恢复范围：保持
父的无体声明，不能新增有体却丢掉参数的树。

## 验法（可复现）

新 fixture：`test/parser/misc/ts/partial-function-body*.ts`（合法 declaration /
overload + declaration / expression / arrow / directive / method boundary /
nested error / bad tail / lexer error / unclosed initializer / lossy header /
typed-arrow header）与 `function-body-complete-error.ts`、
`test/parser/misc/js/partial-function-body.js`。`test/parser/native.test.ts`
比较 native/WASM；`test/analyzer/scopes.test.ts` 验证 functionBody 绑定、前序
独立错误不阻断、丢项参数保父、typed-arrow 头初建/print/reparse；
`test/codegen/print.test.ts` 验证补 `}` 与父打印。全量
`bun test test/parser`、`bun test test/analyzer`（仅父版已有两个 corpus
失败）、`bun run test:codegen`、`bun run typecheck`、`zig build test`。

## 父提交

`650322082494b0b691da2e7702b5c487a61151f2`（decisions:43 的 U1 局部子集）。
