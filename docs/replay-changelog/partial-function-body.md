# 直接 program 语句的普通非 async function 在 EOF 缺函数体右括号时保留部分体

这是 U1 的第一小笔，不是完整 U1。只支持**顶层 program 语句列表**里普通、
未导出、非 async 的 `function` 声明（含 generator、合法转义函数名、TS 类型
参数/返回类型、JS/TS）。表达式位置、箭头、所有 export（含
`export const f=function...`）、async、class/object 方法、嵌套非 program 位置
都保持父结果。

- **做什么**：入口 `statements.parseStatement` 的 `.function` 分支仅在已有
  `body == .program` 时，在调用 `functions.parseFunction` 前记录当前
  `(parser.diagnostics.items.len, parser.state.cover_init_names)`，传给该函数及
  函数体收尾。读到 EOF 缺函数体 `}`、原 `expect(.right_brace)` 报出真实缺失
  诊断后，若诊断数恰为起点 `+1` 且 `cover_init_names` 回到起点值，才保留已解析
  语句、`function_body` 节点和函数作用域。否则返回 `null` 保持父的
  `TSDeclareFunction`/无体结果。闭合 body 和其它成功路径不变。
- **为什么**：此前 EOF 缺 `}` 会让顶层函数退化成 `TSDeclareFunction`；
  但若这是函数体自己的唯一缺口才可恢复。入口的 `body == .program` 只在
  `Parser.parse` 根 `parseBody(null, .program)` 传入；其它位置用 `.other` /
  `.function` / `.module_block`，所以只覆盖直接 program 语句。没有全文件空条件，
  不扫描 AST/诊断，不在成功头/体加额外 guard，也不对 type AST 逐个枚举。
- **`cover_init_names` 局部事实**：deferred invalid shorthand（如 body 内的
  `({a=1})` 或默认值里的 `{x=1}`）到 parse 结束才由
  `reportCoverInitializedNames` 上报，不能靠消费瞬间的诊断计数。`object.zig`
  在创建 shorthand assignment 时增加该计数，`grammar.objectToPattern` 在合法
  解构转换时减少；`Parser.checkpoint/rewind` 保存并恢复整个 `ParserState`。
  因此使用**相对相等**而非要求计数为 0：合法 pattern 转换抵消仍可恢复；函数
  之前已有 pending 不影响本函数；本函数头/体遗留的 pending 使计数不等，保持
  父结果。无需扫描树。
- **其它文件不动**：只在 `functions.zig` 增加本地 `EofBodyBaseline` 和内部
  `parseFunctionBodyWithBaseline`，保留旧 `parseFunctionBody` 签名给所有其它
  调用者；只在 `statements.zig` 的 `.function` 入口有阻断条件。未改表达式、
  箭头、modules、class/object 等入口或传其标志。`ambient` d.ts /
  declare / 修饰入口不属于本笔，仍按父报实现不能放在环境上下文等。
- 头部或 body 曾有诊断（类型参数缺 `>`、参数/rest 丢项、`return (`、未闭字符串/
  注释/初始化、nested 缺块等）保持父结果；有错误但闭合的体沿用原路径。
  nested 已闭的函数位于干净外层体内时随外层保留；nested 未闭增加诊断，外层
  也不恢复。旧反例与未支持 owner 均与父逐项对照。
- **当前 67f3 真实新增语法与局部计数的交互**：A′ 的 heritage 限制诊断（如
  `interface I extends makeBase()` 的 2499）和 enum 私名诊断（`#x` 的 18024）
  若已在 function 之前发出，入口基线已包含它们，仍只差缺失 `}` 这一条时保持
  U1 恢复（与只补 `}` 的 67f3 对照程序一致）；若出现在 function 头/体内，它们
  是新的诊断，计数不再等于基线 `+1`，保持父 `TSDeclareFunction`/无体结果，不把
  A′ 或 enum 的恢复语法当作“干净头/体”。`A<T>.B`、`makeBase()` 等旧边界和
  method/arrow/async/export 不扩。
- 打印会补缺失的 `}`（如 `function f() {\n let x=1;\n}`），#96 记录此差异；
  闭合 oracle 的 AST（忽略绝对 span）、scope、bindings/references、语义诊断与
  print 一致。公开 AST/codec/诊断文本不变。

## 验法（可复现）

`test/parser/misc/ts/partial-program-function-*.ts`（typed body、generator、
deferred cover-init、已有 pending、export 排除）与 `js/partial-program-function-body.js`；
`test/parser/native.test.ts` native/WASM；`test/analyzer/scopes.test.ts` 验证
supported clean、前序无关错、heritage/enum 在 function 前与体内、header/body 错误、
cover pending/合法 pattern、闭合 oracle、nested、excluded owner、escaped/ambient；
`test/codegen/print.test.ts` 验证打印与 `structuredClone` 编辑。当前 67f3 重放后原 runner **353/353**（TS **153/153**、JS **93/93**）；短定向 scopes
**27 pass/272 expects**、Native+Wasm **4 pass/1 skip/132 expects**、codegen
**3 pass/25 expects**，`zig build test`、正常 build、typecheck、fmt check 通过。
未跑全量或性能基准。heritage/enum 前缀与体内对照日志见
`<local-review-artifact>`（14 项）。

## 父提交

`67f3a83fbdadf82d955a822ecb417e89ea354ae8`（从旧已验 U1
`b48f49b1557e918184b59aacd3d81b7355b11482` 重放）。
