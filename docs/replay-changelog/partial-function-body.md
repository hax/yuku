# 文件末尾缺函数体右括号时保留部分函数体

- **做什么**：函数、函数表达式或块箭头已经消费函数体 `{`，随后语句读到 EOF
  仍没有对应的 `}` 时，保留已经解析的语句、`function_body` 节点和函数作用域，
  同时报告真实的缺右括号诊断。此前声明会退化成无体的 `TSDeclareFunction`，
  箭头/函数表达式会丢函数体或整个外层。
- **为什么**：`parseBlockFunctionBody` 在 `Parser.parseBody` 已读到 EOF 后把
  `expect(.right_brace)` 的失败一律变成 `null`，调用方于是把它当作“没有写
  函数体”。但 `{` 已经消费、其中的语句已读完，不能伪装成 overload 或没有体。

## 契约与边界

- 唯一入口是 `functions.parseBlockFunctionBody`。只有已成功消费函数体 `{`
  且 `parseBody` 停在 EOF、右括号缺失时，才在已发出的缺 `}` 诊断后构造
  `function_body`；`expect` 非 EOF 的失败仍返回 `null`。没有改 class/object
  花括号、static block、普通块或其它 body kind 的收尾。
- 无体形态不变：合法 TS `function f();`、`declare function f();`、class/interface
  method signature 仍是无函数体的声明；`const f = () => 1;` 仍是表达式箭头。
  合法 overload 与实现共存的解析不变；参数/类型等进入 body 之前的失败不产生
  虚构函数体。
- 已解析语句与之前已有的诊断都保留；缺右括号只使用原来
  `Expected '}' to close the function body, but found end of file` 诊断。
  `function f() {` 得到带空 `BlockStatement` 的 `FunctionDeclaration`，不是
  `TSDeclareFunction`。函数体里的 `const`/`let` 绑定照常落在 `functionBody`
  scope。
- **方法只走同一体入口，不宣称已交付**：`class C { m() { ... EOF` 或
  `const o = { m() { ... EOF` 的内层函数体现在可读，其外层 `class_body` /
  object literal 仍同样缺 `}`，所以整棵 class/object 仍不可达，顶层仍为空。
  与父相比诊断多出外层缺 `}` 一条（class：`Expected '}' to close the class
  body, but found end of file`；object：`Expected ',' or '}' in the object, but
  found end of file`），并保留原来的函数体诊断。其它被外层缺括号吞掉的嵌套
  情形同理；这是 U1 的边界，不是已完成 method 恢复。
- 内层其它错误不被修复：例如 `function f() { if (x) { y();`（EOF）现在得到
  `FunctionDeclaration` 与真实函数体节点，但仍保留原来的 block 缺 `}` 与
  function body 缺 `}` 两条诊断；失败的 `if` 语句没有被虚构出来，体里没有
  该语句。
- 打印会补上缺失的 `}`（例如 `function f() {\n  const x = 1;\n}`），因此
  重新解析没有缺括号诊断。这是 #96 记录的打印差异，不是源码原样往返。
  公开 AST 类型/codec/诊断文本未改。

## 最小例

```ts
function f() {
  const x = 1;
  let y = 2;
```

EOF 处保留 `FunctionDeclaration`、两条语句和 `f`/`x`/`y` 绑定，诊断是位置在
EOF 的缺函数体 `}`。

## 验法（可复现）

新 fixture：`test/parser/misc/ts/partial-function-body*.ts`（declaration /
overload + declaration / expression / arrow / nested error / method boundary）
与 `test/parser/misc/js/partial-function-body.js`；`test/parser/native.test.ts`
比较 native/WASM；`test/analyzer/scopes.test.ts` 验证 functionBody 绑定；
`test/codegen/print.test.ts` 验证补 `}` 与 print/reparse。全量
`bun test test/parser`、`bun test test/analyzer`（仅父版已有两个 corpus 失败）、
`bun run test:codegen`、`bun run typecheck`、`zig build test` 均通过。

## 父提交

`650322082494b0b691da2e7702b5c487a61151f2`（decisions:43 U1 所选范围）。
