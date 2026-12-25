# 回收固定一元形状的括号 heritage 项

- **做什么**：`interface I extends (typeof A) { x: number }` 和
  `class C implements (typeof A) { m() {} }` 保住括号这一元表达式、声明、
  body 与后继，并按 expression 范围报告 TS2499 / TS2500。`preserveParens:false`
  时仍保留这对外层根括号；普通后续括号照旧剥离。
- **为什么**：继承项入口在 `(` 处调用 identifier 解析，只报告后仍消费括号，
  下一 token 便让接口/类 owner 报缺 body。本项在既有首 token 分派处只接
  固定五 token 的窄形状。

## 入口与边界

- 仅当前 token 为 `(` 时，用 `beginPeek` 固定读四个 token：一个**未转义**
  内置 unary tag、一个**未转义**普通 `.identifier`、`)`、`,` 或 `{`。
  `isUnaryOperator()` 统一覆盖 `+ - ! ~ typeof delete void`（不为 `typeof`
  特判）；无循环、无任意长链、无二次解析/回滚。不匹配时一个 token 也不消费，
  原样回落旧 identifier 路径，保留 c7a 后继行为（例如
  `interface I extends (A\ninterface Next ...` 仍保住 Next）。
- 接收集合有意允许固定形状后的列表逗号（如 `(typeof A), B`），但不接收
  `(A)`、`(A, B)`、`(A), B`、嵌套括号、`this`/字面量操作数、点链、多 unary、
  类型参数、调用/下标/中心/赋值等后缀。它也不接受 escaped keyword；
  `typ\u0065of` / `th\u0069s` 保持旧失败。
- 有 `dialect.has(.expression)` 或 `.operator` 的编译时情况下整条新入口禁用；
  不将 token 形状外推为其他 dialect 的解析保证。没有 diagnostics 长度或
  `cover_init_names` 断言，也不在消费后靠诊断/形状拒绝（那会因 owner 失败后
  游标前移吞掉后继）。命中后只调用既有 `parseParenthesizedExpression`。

## pp:false 与原括号

没有改 printer：c7a 对编辑后的 Public `TSInterfaceHeritage.expression =
UnaryExpression` 会打印不带括号的 `typeof A`，若按 shape 补括号就会改变来源
无关的既有 AST 输出（TSClassImplements 同样），因此不采用 shape printer。

保留 v1 的最终树标记路径：接受后复用既有
`ParserState.has_recovery_parens = true`（无新字段/wire）进入原有 strip 慢
分支；该分支对最终 `tree.nodes` 做一次 O(nodes) pass，只检查
`ts_interface_heritage` / `ts_class_implements` 的直接 expression 子节点，并
在首个子节点是 ParenthesizedExpression 时惰性分配 `[]bool` 标记（普通合法
parse 不发生分配，也不多一遍扫描）。strip 对 Paren 先 O(1) 读标记；保留根
括号，既有的 `()` / `(a,)` 占位保护不动，其他正常括号照旧 unwrap。
临时 mark 用 `tree.allocator()`（tree arena），`defer` 释放；没有持久 state、
新 AST/wire、printer 或新 worktree。

## 验法

- 固定五 token 覆盖 7 个内置 unary（含 module 严格模式下
  `delete A` 的真实解析诊断先于语义诊断）；`(typeof A), B`、class implements、
  后继 `(B)` 的 pp 行为、函数体外层 binding scope 与 reanalyze。
- 负控/合法父对照含 `(A)`/`(A, B)`/`(A),B`、后缀/赋值/类型实参/二元、嵌套、
  escaped keyword、unterminated、换行后继、`A as {...}`、`typeof A` 旧失败；
  合法 class extends、regexp、普通名字/typeargs 与 c7a 相同。
- 新增 Zig 门：深度边界、节点后序、所有 allocation failure；完整的节点/内存/
  detached/reparse/reanalyze 与 native/wasm × pp true/false probe 160 checks。
  `zig build test` 13/13 steps、135/135 tests；parser 87 pass/1 skip，
  analyzer 320 pass/18 skip，ast 36 pass/4 skip，codegen 131 pass/13 skip；
  typecheck/sourcemap/runtime exit 0。TS misc 147/147、pp:false suite 2/2。
- 额外 codegen 回归固定“手工编辑 UnaryExpression 进 heritage 仍按旧形状打印”
  （不调用 shape-only printer）；#352/普通合法 AST、class extends 与
  `()`/`(a,)` 原恢复均由现有全套及 native/wasm probe 覆盖。
- low-depth 断言首次写错：新路径从 parseStatement → parenthesized assignment
  → unary operand 共三层，candidate 在 `max_depth=2` 正确报
  `Code is nested too deeply to parse`，不是 bug；更正为 depth 1/2 nested、
  depth 3 正常，重新全绿。没有放宽 max_depth 或跨深度恢复。

## 父提交

`c7a740839a61fff5c15f02f7b022370185dfbcf0`
