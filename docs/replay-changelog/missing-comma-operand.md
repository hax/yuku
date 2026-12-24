# 逗号表达式缺右操作数保 Sequence

- **做什么**：非箭头括号表达式末尾有逗号、右操作数缺失时（如 `(a,)`），
  不再丢掉整条表达式，而是保留真实的 `SequenceExpression`：已有元素加一个
  在 `)` 起点的零宽空名 `IdentifierReference` 占位。`let x = (a,);`、
  `(a, b,);`、顶层 `(a,);`、`return (a,);`、实参、数组、解构槽与低优先级
  上下文的原括号都保留；真实逗号不会被抹掉，也不退化成 `(a)`。
- **为什么**：旧实现把 `cover.has_trailing_comma` 当无恢复错误，丢掉所在
  声明/语句；但合法箭头 `(a,) => a`、调用 `f(a,)`、数组 `[a,]` 的尾逗号
  由各自入口消费，不能在那个入口恢复。`(a,)` 的括号是恢复必需括号：
  `preserveParens:false` 若剥掉会把语句/返回变成无括号的 `a, ;`，解构槽
  甚至会洗成合法的 `[a, ]` 绑定/赋值模式。

## 契约与边界

- 只在 `coverToParenthesizedExpression` 已确认不是箭头且
  `cover.has_trailing_comma` 时恢复；沿用原
  `A parenthesized expression cannot have a trailing comma` 诊断与 span。
  占位在 `)` 的 start、`start == end`，不消费 `)`；Sequence 的 start 是首个
  元素，end 是占位，真实逗号由 Sequence 的元素分隔打印。
- spread 仍在新的恢复前保留原尾逗号错误：`(...a,)` 不被当作缺右操作数，
  `(a, ...b,)` 同旧路径；`(a,,)` 与未配对的 `(a,` 在更早的括号解析失败，
  不进入本恢复。普通 `(a, b)` 与无括号逗号表达式不经过此恢复入口。
- 合法 controls 不变：`f(a,)`、`[a,]`、`(a,) => a`、TS 泛型
  `f<T>(a,)` / `<T>() => 1`、JSX/TSX 表达式容器及其合法尾逗号列表不产生
  placeholder 或诊断变化。无新增 AST 类型、无 trailing-comma 字段/标记。
- 复用既有零宽空名占位与 binder guard：占位不是名字引用、不建绑定/导出；
  `isSimpleAssignmentTarget` 已有空名检查也不把占位当目标。`a` 等真实名字
  引用保留，`File.references` 无空名。
- `preserveParens:false`：与 `()` 共用 `ParserState.has_recovery_parens` 与
  `stripParenthesizedNodes(..., true)` 骨架，仅在确实解析到本恢复时置 true。
  只有尾项为空占位的 Sequence 的直接 Paren 会保留（嵌套外层 Paren 照旧
  unwrap）；普通合法 AST 仍走原 strip 循环，不逐 Paren 检查，不增加
  checkpoint 字段。故顶层/返回/调用参数/解构/低优先级/模板/JSX 的打印与
  重解析保持同一 shape，不洗成合法目标。
- 注释与 source map：`let x = (a, /*c*/);`、`f((a, /*c*/))` 等注释保留；
  pretty/compact/minify/sourceMap 可产出；detached program 可打印重解析。

## 最小例

```js
let x = (a,);
function f() {
  return (a,);
}
call((a,));
```

## 验法

fixtures：`test/parser/misc/js/missing-comma-operand.js`、
`test/parser/misc/js/preserve-parens-disabled/missing-comma-operand.js`、
`test/parser/misc/ts/missing-comma-operand*.ts*`、
`test/parser/misc/jsx/missing-comma-operand.jsx`、
`test/parser/misc/comments/missing-comma-operand.ts`。
主题测试：`test/analyzer/bindings.test.ts`、`test/codegen/print.test.ts`、
`test/parser/native.test.ts`。运行日志见 `<local-review-artifact>`，
不进入提交。

## 父提交

`6b6bc6a6ce7af89100b65899e9dabc95eba46ce0`。
