# 继承项里的 `super`

- **做什么**：`class C implements super {}` 和 `interface I extends super {}`
  把继承项的 `expression` 留为既有的 `Super` 节点，不再误收成
  `Identifier("super")`，声明、类体/接口体与后继都在。`super.X` 也通过同一
  共享 super 入口保留，并报告继承项限制。
- **为什么**：继承项入口只接受名字，遇到 `super` 会作为 Identifier 收下且
  报保留字。`super` 本身已有共享的 `parseSuperExpression` 和 Super 节点；
  本改动复用它们，不给 heritage 单造一个 super 分支。

## 共享入口与边界

- `parseSuperExpression` 遇到不是 `(`, `.`, `[` 的后续 token 时，保留既有的
  `"'super' must be followed by an argument list or member access"` 诊断与锚点，
  但不返回空，继续产出既有 Super 节点。于是通用表达式里的
  `super; next();`、`class C extends super {}` 等也能保住后续；
  `super.x` / `super[x]` / `super()` 等原合法分支不变。
- `parseHeritageExpression` 遇到 `.super` 时调用该共享函数，然后照旧走已有
  dotted-name 循环；`types.parseTypeArguments` 仍拥有 `<T>`，因此
  `implements super<T>` 的 `typeArguments` 槽、`implements super.X<T>` 的成员
  与 type arguments 都不改形状。没有把整个 heritage 换成
  `parseLeftHandSideExpression`，也没有开放调用/可选链等其它继承项。
- parseSuperExpression 报告裸 super 的那一支不再叠加 TS2499/2500（避免重复
  诊断）；它接受 `.` / `(` / `[` 时没有报错，继承项这时才置 `misplaced`，由
  既有报告给出 TS2499/TS2500（class implements 为 TS2500 文案）。
  `super.X` 的语义 checker 仍会按其既有规则报告 super 上下文错误；checker
  未改。

## 诊断与验证

- `class C implements super {}`：`Super`、类体保住；仅有 expression 的
  “must be followed...” 诊断，锚在后续 `{`。`implements super<T>` 同一诊断锚
  在 `<`，typeArguments 槽为 T。`class C implements super.X {}`：
  `MemberExpression{object: Super}`，有继承项限制报告和既有 super 上下文
  语义报告。
- `super; next();`：两条 ExpressionStatement 都保住，原诊断及 span 不变。
  `class C extends super {}`：类与 Super 保住在 superClass，原诊断不变。
  合法 class/object method / constructor 的 `super.x`、`super()` 与
  `super-in-class-field-key` 的既有快照通过。
- 初次 source parse 的诊断由 parser 产生；`reanalyze()` 只重建 semantic
  model，不重新运行 parser（干净 AST 手改入 Super 后 `file.diagnostics`
  仍为空，不代表源码诊断）。source parse 的诊断不受此影响。源码/测试均未
  改 checker、codec、printer 或 public 类型（Expression 已含 Super）。

## 既有 corpus

本轮直接父提交 `650322082494b0b691da2e7702b5c487a61151f2` 的现有测试在本
环境下与候选得到相同的既有 corpus 差异（parser runner 192 项、analyzer
differential 2 组）；候选不新增或减少这些差异。新 fixture 的 runner 快照
正常生成并通过。

- 新增 fixture：`test/parser/misc/ts/super-heritage.ts`（146/146 → 147/147）
  和 `test/parser/misc/js/super-recovery.js`（92/92 → 93/93）。
- `bun test test/parser` 88 pass；`bun run test:codegen` 143 pass；原生/Wasm
  `test/parser/native.test.ts` 19 pass；`test/analyzer/references.test.ts`
  33 pass；`bun run typecheck` exit 0。新增 probe 47 checks 覆盖 source
  diagnostics、Super 节点/无普通 reference、source reanalyze 与干净 AST 手改
  后的 edited reanalysis 区别。
- 当前父在 analyzer differential 的两组 corpus 失败（含 6 个 stale 路径）
  与候选输出一致，属于运行环境里共享 corpus 造成的既有差异；候选没有新增
  失败。parser runner 的 192 项也是同一既有失败集合，未修改它们。
