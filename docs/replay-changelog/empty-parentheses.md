# 空括号表达式保声明与括号

- **做什么**：表达式位置里的 `()` 不再让所在声明/语句消失；保留真实的
  `ParenthesizedExpression`，其 `expression` 是位于 `)` 起点的零宽空名
  `IdentifierReference` 占位。`let x = ();`、调用实参 `f(())`、数组 `[()]`、
  `return ();`、语句 `();`、TSX/JSX 容器里的 `()` 和赋值/更新里的括号都保留。
- **为什么**：旧实现从 `coverToParenthesizedExpression` 的 `elements.len == 0`
  直接 `fail`，丢掉整条声明/语句；而占位不能是 `null`，否则打印会连写出的括号
  一起抹掉。`() => 1` 等合法箭头在此之前已经离开该入口。

## 契约与边界

- 只在 `parseBracketed` 读到 0 个元素、且已经确认不是箭头之后恢复；沿用原来的
  `Empty parentheses are only allowed as arrow function parameters` 诊断与
  span。不消费 `)`，占位放在 `)` 的 start、`start == end`，恢复树保留括号 span。
- 复用 a1cd 的零宽空名 `identifier_reference` 占位及 binder 共享 guard；不建
  空名 reference/binding。`isSimpleAssignmentTarget` 也不把该占位当可写目标，
  所以 `() = x`、`()++`、`++()` 仍报非法赋值/更新目标。
- `preserveParens: false` 只去掉冗余括号：`stripParenthesizedNodes` 在遍历括号
  链时，若某个 `ParenthesizedExpression` 直接包着空名占位，就在该处停止展开，
  保留这对恢复必需括号；其余外层冗余括号照常剥除。`let x = ();`、`f(())`、
  `[()]`、JSX `{()}` 在 pp:false 都不丢括号，不伪造单元素 `SequenceExpression`。
  这条保护只在本次解析确实恢复过空括号（以及后续的 `(a,)` 缺右操作数）后启用；
  普通合法树的 strip 仍走原循环，不会对每层 Paren 多做检查。赋值目标的普通
  identifier 也先用已载入的非空 name 直接通过，只有空名候选才验零宽占位。
- 合法箭头 `() => 1`、调用尾逗号 `f(a,)`、合法数组 `[a,]`、真实 sequence
  `(a,b)` 及各 `()=>`/TS 类型化箭头不变；本项不恢复逗号表达式缺操作数 `(a,)`。
- 注释 `let x = (/*c*/);` 等保留；print 与 sourceMap 不抛错，占位不造名字引用。

## 最小例

```js
let x = ();
f(());
[()];
function r() {
  return ();
}
```

## 验法

fixtures：`test/parser/misc/{js,jsx,ts,comments}/empty-parentheses*`；pp:false
fixture：`test/parser/misc/js/preserve-parens-disabled/empty-parentheses.js`。
主题测试：`test/parser/native.test.ts`、`test/analyzer/bindings.test.ts`、
`test/codegen/print.test.ts`。公开选项说明在
`docs/content/javascript/parse.smd`、`docs/content/parser/index.smd` 与生成物
`docs/assets/llms-full.txt`。实现侧运行命令与日志在
`<local-review-artifact>`，不进入提交。

## 父提交

`633f12a8d154fa069933cb5c80ec52962a2df08c`（已有 `addMissingExpressionAt`）。
