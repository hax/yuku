# 已确认箭头缺参数类型

- **做什么**：`const f = (x:) => x;` 中，已确认的箭头保留直接绑定参数 `x`、
  真实冒号对应的 `TSTypeAnnotation`，内部用零宽空名 `IdentifierReference` 的
  `TSTypeReference` 占位。`(x) => x` 仍没有 type annotation，也不创建语义引用或绑定。
- **为什么**：父版在冒号后解析不到类型时返回 null，随后的箭头只剩无参箭头，
  丢掉 `x`、冒号和该位置诊断。

## 边界与契约

- 仍先调用原 `parseTypeAnnotation`；只在它失败且没有消费任何类型 token 后，
  对 `kind == .arrow_formal_parameters`、直接 `binding_identifier`、当前 `)`、
  且 `)` 后同一行紧跟 `=>` 的参数启用。原诊断
  `Expected a type, but found ')'` 保留，位置不变；合法 typed arrow 无新增预读。
- 普通无冒号参数、未确认的括号/非箭头、部分类型（如 `x: A<`）、返回类型后的
  箭头（`(x:): T => x`）、普通 `function` 参数、解构和 rest 参数不扩。
  `(x?:) => x` 的 optional 标记与冒号一并保留。
- 不检查点、不深回滚、不扫诊断；现有 `TSTypeReference` 的 `type_name`
  允许 `IdentifierReference`，不新增公开类型、字段、schema 或 wire 布局。
  binder 的 `isEmptyExpressionPlaceholder` 按零宽空名形状跳过引用记录，
  因此不产生语义空名引用。printer 不特判：空名 type name 自然打印为空，
  detached 打印仍区分 `(x:)` 与 `(x)`；真实零宽 `TSUnknownKeyword` 仍打印
  `unknown`。

## 验法

主题测试：`test/analyzer/bindings.test.ts`、`test/codegen/print.test.ts`、
`test/parser/native.test.ts`。fixture：
`test/parser/misc/ts/arrow-missing-param-type.ts` 与 comments 同题 fixture。

## 父提交

`cb3f93af1ea0397aa5ec3b5ec26d9378f2ac838c`。
