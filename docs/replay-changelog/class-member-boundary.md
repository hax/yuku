# 坏 computed 类方法保类体及外层作用域

- **做什么**：`function f() { class C { *[x: string]() {} tail = 2; } let after = 3; }`
  中 `tail` 仍是 `C` 的 `PropertyDefinition`，`after` 仍在 `f` 体内；类体、
  外层函数不再因为这一个坏成员一起消失。本项不扩成 TS 的 computed-name
  诊断修正：坏成员仍保留 86e7 原 index-signature parser 发出的诊断；它已经
  读完真实 `[x: T]` 前缀并停在真实函数头，才在此处继续。
- **为什么**：86e7 的 `parseClassElement` 在 `*` 还没有判断成员种类时先用
  `isIndexSignatureStart` 进入索引签名 parser；`[x: string]` 被读成索引签名
  参数，失败后 `parseClassBody` 把整个类返回为 null。外层 `parseBody` 的
  `recover(.right_brace)` 停在坏方法体自己的 `}`，于是后面的字段被当外层
  语句、函数余下声明一并丢失。

## 契约与边界

- 本项不改 `[x: T]` 走 index-signature 的既有分类。恢复只接住一个明确的
  本地结果：`ts.parseIndexSignature` 在 `expect(right_bracket)` 真实消费 `]`
  之后，发现缺失 value-type colon 的 `!parser.at(.colon)` 分支。该分支把
  调用方拥有的可选 signal 置 true；开头复位，缺 `]`、参数解析失败、colon
  后 `parseTypeAnnotation` 失败等其他 null 都保持 false。class owner 只凭
  signal + generator/accessor + cursor 确实在函数头（`(` 或泛型 `<`）才行动，
  不从诊断文案、上一字节或位置反推。type-member caller 传 null，行为不变。
- 字段尾 `*[x: T]: any` 仍走原 index-signature 成功路径，本项不扩大字段尾
  恢复；无函数头的形态直接按原 owner 失败。缺 `]` 的 `*[x: string() {} ...`
  以及 colon 后值注解失败（即使 cursor 在某 `(`）都不得恢复。
- 确认后只从函数头向前解析一次：若以 `<` / `<<` 开头，先调用
  `ts.parseTypeParameters`，按其返回 `ast.NodeIndex` 是否 `.null`（不是
  optional 语义）判断；一旦 `.null` 立即在冷分支停止，即使游标已到 `(` 也
  不把它当新的函数头。普通 `()` 不调用 type parameter parser，直接继续。
  随后复用 formal parameter / return type / function body parser，无 body 时
  沿用 method 的 optional body / semicolon；不完整就停在当前消费点让 owner
  失败，不 checkpoint、不回到 `:` 重读，也不按 token 猜下一个 `{` 或配平任意花括号。
- 接受时按**真实成员起点**（`@` 装饰器之前）的 nodes、extras、`parser.state`
  一起收束：装饰器节点与 list 也属于这个被丢弃的成员，不能只截到 key。
  lexer 的 comments 与 token 列表是源码事实，保留；已经发出的 diagnostics
  也保留（含缺 `]` 和确认后向前解析得到的次生诊断），不回卷。合法字段、
  方法、索引签名、generator、accessor 的 AST/诊断不变。
- `tail` 是 `C` 的字段；`after` 的真实 binding 仍在 `f` 的 function body
  scope，不在 module/top level。

## 最小例

```ts
function f() { class C { *[x: string]() {} tail = 2; } let after = 3; }
```

## 验法

`test/parser/misc/ts/class-member-boundary.ts`（含 primary、无 body、下一
方法、字段对象、嵌套块、bad-last、装饰器、合法索引签名/generator/accessor）；
`test/parser/native.test.ts` 比较 native/wasm 的 AST、诊断、tokens、分析；
`test/codegen/print.test.ts` 覆盖 print、detached（structuredClone）和
reparse；`test/analyzer/bindings.test.ts` 检查 `after` 的 scope parent 是
`f`。本修订在当前静态窗口只做了源码修改；d0c 的 field-tail fixture/snapshot
需在下一构建窗口移除并重生成，整套 build/test 留待阶段6重新执行。

## 父提交

`86e7d258de9138a47faa30022712d984fdaf5e03`
