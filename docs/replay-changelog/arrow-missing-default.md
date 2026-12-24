# 已确认箭头缺默认值保形

- **做什么**：`const f = (a, x: number = ) => x;` 中，箭头已由同一行的
  `)=>` 确认、参数已有完整类型且真实写到 `=` 时，保留 `x` 的绑定、类型注解和
  `AssignmentPattern`；右侧在 `)` 位置放既有零宽空名 `IdentifierReference`
  占位，原 `Expected an expression, but found ')'` 诊断与 span 不变。
- **为什么**：父版 `parseFormalParameter` 在缺省表达式解析失败后返回 null，
  外层仍能形成箭头，但丢掉该参数、完整类型和 `=`。`() =>`、普通括号和
  `function` 参数不是这项确认范围。

## 契约与边界

- 默认值先走父版 `expressions.parseAssignment`；成功时完全沿原路径，不比较
  arrow kind/右括号。只有它返回 null、`=` 后 `prev_token_end` 未动、当前是
  `)`、`)` 后同一行是 `=>`、已建 pattern 带完整 type annotation，且只多出原
  一条诊断时，才把占位包成 AssignmentPattern。OOM / depth 等错误由 `try`
  继续传播，不吞。不重报诊断，不建 checkpoint / 全局 ticket。
- 类型缺失 `(x:)` 不属于本项；无类型 `(a, x = )`、部分右侧
  `= a + )`、带返回类型 `(a, x: number = ): T => x`、逗号后还有参数
  `=, y`、纯括号和普通 `function` 参数的父行为保持不变。嵌套/箭头试读依赖
  既有 checkpoint；箭头试读失败时恢复随 rewind 丢弃。
- 方言的 `expression` claim 先于普通表达式入口。为不改变带该 hook 的构建
  相对父版的语义，`comptime dialect.has(.expression)` 时本恢复不启用；没有
  expression hook 的构建照常。合法 typed default 不进入新增分支；无
  public AST/字段、wire、printer 或 docs API 改动。
- 注释在 `=` 与 `)` 之间按既有 comment attach 保留；fixtures 覆盖 block/line
  comment 及部分 RHS/无类型/返回类型/无箭头边界。

## 验法

fixtures：`test/parser/misc/ts/arrow-missing-default.ts`、
`test/parser/misc/comments/arrow-missing-default.ts` 及 runner snapshots /
results。主题测试：`test/analyzer/bindings.test.ts`、
`test/codegen/print.test.ts`、`test/parser/native.test.ts`。

## 父提交

`86e7d258de9138a47faa30022712d984fdaf5e03`。
