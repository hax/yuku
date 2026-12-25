# 继承项根处的 `super`
+
+- **做什么**：`class C implements super {}` 和 `interface I extends super {}`
+  把继承项根存为既有的 `Super`，不再误收成 `Identifier("super")`；声明、
+  类体/接口体与后继保持。`super.X` / `super.X<T>` 仍由原有 dotted-name 和
+  type-argument 语法收尾，`super<T>` 的 `typeArguments` 槽不变。
+- **为什么**：继承项入口只接受名字，`super` 会被 `parseIdentifier` 当普通名字。
+  沿用已有 `parseSuperExpression` 的消费、校验和 Super leaf，不新增 super 恢复
+  概念。
+
+## 最窄 admission
+
+- `parseSuperExpression` 增加 comptime policy；普通表达式入口传 `false`，仍是
+  父提交的 `fail`（返回 null），所以 `super; next();`、`super = 1`、`super++`、
+  `super?.x`、`new super`、`class C extends super` 等与 650 完全一样，包括
+  不新增 AssignmentExpression.left=Super、不继续损坏的 class body。
+- 只有 `parseHeritageExpression` 的 `.super` 根调用 policy=true 的共享入口。
+  调用前用已有 `peekAhead` 看紧随 `super` 的 token：只有 heritage 已可继续的
+  后继才进入——`.`、`,`、`{` 或 TS angle-open（`<`、`<<`）。这不是只认 `{`
+  的单例：逗号列表项、body、type args 和 dotted name 都覆盖。其余 `.super`
+  后继（如 `(`、`[`、`?.`、二元 operator）完全回落父的 `literals.parseIdentifier`
+  路径，父的保留字诊断和声明丢失不变。
+- policy=true 时，`parseSuperExpression` 对原会 fail 的非表达式后缀沿用同一
+  message/help，但以 report 代替 fail 并继续建 `.super` leaf。随后仍是原来的
+  dotted-name 循环和 `types.parseTypeArguments`（未切到 LHS）；只有接受 `.`
+  时置 `misplaced`，由既有的 TS2499/TS2500 文案报告非法 heritage 项。裸 super
+  与 `super<T>` 已有共享 expression 诊断，不再叠加 heritage 限制诊断。
+- `super.X` 保留 `MemberExpression{object: Super}`，既有语义 checker 会照旧
+  报告 super 上下文错误（不改 checker）。初次 source parse 的诊断由 parser
+  产生；`reanalyze()` 只重建 semantic model，不重跑 parser。source parse 后
+  `file.diagnostics` 仍在；干净 AST 手改成 Super 的 edited reanalysis 没有
+  parser 诊断，不能反推源码合法。
+- 未改 printer、codec、public AST/wire 或 checker；`Expression` 已包含
+  `Super`。
+
+## 对照与测试
+
+- 被父保住而修正的根身份：bare `super`（`{`/`,` 后继）、`super<T>`、
+  `super.X<T>`、带注释/换行及 fused angle；未闭合 type args、逗号多错仍维持
+  父的结构和后续错误，根诊断改为原 bare-super 文案。
+- 明确保持父：普通表达式 `super;next`、`super =`、`super++`、`super?.x`、
+  `super + 1`；`class C extends super {}`、`class extends super; after()`、
+  `new super`；`class C implements super()`/`super[0]`/`super?.X`/`super + X`
+  （父本来就丢声明，本切片不修）；合法 class/object method、constructor 的
+  `super()`/`super.x` 与 `class extends super.X`。同一源码逐项和 parent 比较
+  通过；未闭合/逗号项剩余诊断与顶层形状相同。
+- 新增 fixture：`test/parser/misc/ts/super-heritage.ts`（146→147）和
+  `test/parser/misc/js/super-expression.js`（92→93）；native/wasm 测试 19
+  pass，references 33 pass，parser 88 pass，codegen 143 pass，
+  typecheck/sourcemap/runtime 0，`zig build test` 13/13 步骤通过。
+- 自定义 probe 99 checks 通过。父与候选的 parser runner 失败集合同为 192 项、
+  analyzer differential 同样 2 组既有共享 corpus 差异；候选未新增/减少。
+  该环境差异不是本候选引入的回归。
*** End Patch
