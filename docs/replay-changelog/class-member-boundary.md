# 坏 computed 类方法保类体及外层作用域

- **做什么**：`function f() { class C { *[x: string]() {} tail = 2; } let after = 3; }`
  中 `tail` 仍是 `C` 的 `PropertyDefinition`，`after` 仍在 `f` 体内；类体、
  外层函数不再因为这一个坏成员一起消失。generator/accessor 的 `[x: T]`
  仍按 computed name 报 `Expected ']' to close the computed property name,
  but found ':'`，不再误报成索引签名或吃掉后续成员。
- **为什么**：86e7 的 `parseClassElement` 在 `*` 还没有判断成员种类时先用
  `isIndexSignatureStart` 进入索引签名 parser；`[x: string]` 被读成索引签名
  参数，失败后 `parseClassBody` 把整个类返回为 null。外层 `parseBody` 的
  `recover(.right_brace)` 停在坏方法体自己的 `}`，于是后面的字段被当外层
  语句、函数余下声明一并丢失。

## 契约与边界

- `*`、`get`、`set` 已经确定成员种类后，`[x: T]` 是 computed key；只有
  普通方法（`kind == .method` 且不是 generator）才走 index signature。
  合法索引签名、generator/accessor 自己的 computed key 沿用原路径。
- 恢复只在 computed key 已在 `:` 处报告缺 `]`、且该成员属于 generator 或
  accessor（含其字段尾）时尝试。先用既有 `ts.parseType` / 参数 / 返回类型 /
  方法体 parser 读闭合 `]` 和该方法尾；无方法体的 `(): any;` 走同一方法的
  optional body / semicolon；无 `(` 的 `: any` 字段尾用 type annotation、
  可选 initializer 和 semicolon。整条尾都必须能解析完成，才接受。
- 不接受时 `rewind` 到原来的失败点并保留原行为；不按 token 猜下一个
  `{`、不配平任意后续花括号、不伪造 `]` 或 MethodDefinition。接受后丢弃
  这次坏成员已建的 nodes/extras 并恢复 `parser.state`，通过局部
  `skipped` 信号让 `parseClassBody` 只继续成员循环，不把 null 变成通用恢复。
- 合法字段、方法、索引签名、generator、accessor 的 AST/诊断不变；只有
  这个带 `[x: T]` 的非法 generator/accessor 成员会恢复类体和其后作用域。
  `tail` 是 `C` 的字段；`after` 的真实 binding 仍在 `f` 的 function body
  scope，不在 module/top level。

## 最小例

```ts
function f() { class C { *[x: string]() {} tail = 2; } let after = 3; }
```

## 验法

`test/parser/misc/ts/class-member-boundary.ts`（含 primary、无 body、下一
方法、字段对象、嵌套块、bad-last、合法索引签名/generator/accessor）；
`test/parser/native.test.ts` 比较 native/wasm 的 AST、诊断、tokens、分析；
`test/codegen/print.test.ts` 覆盖 print、detached（structuredClone）和
reparse；`test/analyzer/bindings.test.ts` 检查 `after` 的 scope parent 是
`f`。实测 `CI=1 bun test/parser/run.ts`（TS fixture 141/141）、
`bun test test/parser`（82 pass/1 skip）、`bun run test:codegen`（121 pass/
13 skip）、`bun test test/analyzer`（306 pass/18 skip）、
`zig build test`（130/130）全绿；`bun run typecheck`、`test/sourcemap/run.ts`
和 `test:runtime` exit 0。`class-boundary-probe.mjs` 88 项边界探针也全过。

## 父提交

`86e7d258de9138a47faa30022712d984fdaf5e03`
