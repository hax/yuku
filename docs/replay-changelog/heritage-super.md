# 继承项根处的 `super`

- **做什么**：`class C implements super {}` 和 `interface I extends super {}`
  把继承项根存为既有的 `Super` 节点，不再误收成 `Identifier("super")`；声明、
  类体/接口体与后继保持。`super.X` / `super.X<T>` 仍由原有 dotted-name 和
  type-argument 语法收尾，`super<T>` 的 `typeArguments` 槽不变。
- **为什么**：继承项入口只接受名字，`super` 会被 `parseIdentifier` 当普通名字。
  本改动只在已有 heritage 声明本已保住的成功名字链上把根的角色改为 Super，
  不新增 super 恢复机制。

## 单次名字链，成功后分类

- 入口先用已有 `peekAhead`（不消费）记录 heritage 是否会继续：只看紧接
  `super` 的 token 是否为 `.`、`,`、`{` 或 TS angle-open（`<`、`<<`）；同时
  要求当前 `super` token 的 `isEscaped` 为 false。这不是只认 `{` 的单例：
  逗号列表项、body、type arguments 和 dotted name 都覆盖。注释和换行由
  lexer 正常跳过。
- escaped `super`（如 `sup\u0065r`、`supe\u0072`）不进入新分类，完整走父的
  `parseIdentifier` 路径；初次 AST、诊断和打印源码均回父。两边打印都会把
  转义拼写正常化为 `super`，所以对打印结果的再解析是对**未转义**源码的
  解析，会落入本切片的目标行为；不是原 escaped 源码的回父断言。
- 允许的根仍然先调用 `literals.parseIdentifier` 和原有 dotted-name 循环
  （不预扫整条名字、不切 LHS、不 checkpoint/重解析）。只有整条名字链成功
  返回后，才把已建成的根部 `identifier_reference` 数据原位改为 `.super`
  （同一 node index/span、节点后序不变）。从 `parseIdentifier` 产生的旧
  reserved-word 诊断按保存的长度截去，再按成功后的形状补回目标诊断：
  - 有 `.` 成员链：`misplaced = true`，交回既有 TS2499/TS2500 继承项限制报告；
  - 纯根：在当前 token 的原裸-super 位置报告共享 message/help。
- 名字链中途失败时直接返回 null，尚未改根节点、已追加的保留字诊断、
  后续错误诊断/顺序/锚点和后继解析全部保持父行为。例如
  `implements super. {}`、`super.X. {}`、`super.X.Y. {}` 均与父逐项相同；
  `super.X` 这类成功链才得到 Super。
- 后续仍由原 dotted-name 循环和 `types.parseTypeArguments` 拥有 `.X`/`<T>`。
  `parseSuperExpression` 对普通表达式和 `class extends` 的行为未改；它和
  heritage 共用裸-super 的 message/help 常量。

## parser 诊断与 checker 诊断

在 `parse(source, { lang: "ts", analyze: true, semanticErrors: true })` 的初次
source 结果中，需区分两层：

- **parser**：`class C implements super {}` / `interface I extends super {}`
  产出 `'super' must be followed by an argument list or member access`，锚在紧随
  super 的 `{`（`super<T>` 锚在 `<`）。`class C implements super.X {}` 时成功
  名字链置 `misplaced`，产出既有的 heritage 限制消息（class 为
  “A class can only implement …”，interface 为 “An interface can only extend …”）。
- **checker**：在 `semanticErrors: true` 下，`class C implements super.X {}`
  额外的 `'super' can only be referenced in members of derived classes or object
  literal expressions` 是原有语义 checker 对 `MemberExpression{object: Super}`
  的报告，不是 parser 诊断。`class C extends super.X {}` 的语法树是合法的
  super member expression，parser 层无诊断；在 derived-class heritage 的上下文里
  是否合法由 checker 判断，`semanticErrors: true` 时才出现同一类 super 上下文
  报告。不要把它说成语法非法，也不要与 `class C extends super {}`（parser 报
  bare-super、父已丢类）混同。

`file.diagnostics` 是这条初次 source parse 的诊断。`reanalyze()` 只重建 semantic
model，不重新运行 parser；source parse 后现有 `file.diagnostics` 仍在。把干净
AST 手动改成含 `Super` 的 heritage expression 后 `reanalyze()`，
`file.diagnostics` 可以仍为空——这不代表源码没有 parser 诊断，不能据此反推
源码合法。

## 与父对照

被父保住而修正根身份的 heritage 根：
- bare `super`（`{`/`,` 后继）、`super<T>`、`super.X`、`super.X<T>`、带注释/
  换行及 fused angle。声明、body 与类型参数槽保持；旧 reserved-word 根诊断改为
  共享 bare-super 诊断（或在成功 `.` 链时改为既有 heritage 限制）。`super.X`
  的 checker 报告是上节所述独立一层。
- `class C implements super<T {}`、`super<T, B {}`、`super, B {}`、`super,, {}`
  等仍保留声明的错误形态：顶层结构与诊断数量、尾部诊断不变；根诊断从旧
  reserved-word 改为共享 bare-super 文案（有 `.` 的 `super.X<T,` 改为 heritage
  限制文案）。
- escaped `super` 的初次 AST/诊断/打印回父；dotted-name 失败链（
  `super. {}`、`super.X. {}`、`super.X.Y. {}`、`super., B {}`）的诊断、顺序、
  锚点、后继都与父相同，不因成功后才分类而丢父的 reserved-word 诊断。

保持父行为：
- 普通表达式：`super; next();`、`super = 1; next();`、`super++; next();`、
  `super?.x; next();`、`super + 1; next();`、`super ? …`、`let x = super;`、
  `class C { m(){ super; next(); } }\nafter();`。
- `class C extends super {}`、`class C extends super; after()`、
  `class C extends super {}\nafter()`、`class C extends super<T> {}`、
  `new super()`：按父的失败/保留方式；`class C extends super.X {}` 的 parser
  无诊断，checker 行为如前。
- 父本来就丢声明的 heritage：`class C implements super()`、`super[0]`、
  `super?.X`、`super + X` 维持父结果。
- 正常 class/object method、constructor 的 `super()`/`super.x` 以及
  `super-in-class-field-key` 的既有测试不变。

## 验证

- 新增 fixture：`test/parser/misc/ts/super-heritage.ts`（TS misc 146→147）
  和 `test/parser/misc/js/super-expression.js`（JS misc 92→93），并新增
  escaped 与 dangling-dot 的源码案例；native/wasm 测试 19 pass，
  references 33 pass，parser 88 pass，codegen 143 pass，
  typecheck/sourcemap/runtime 0，`zig build test` 13/13 steps（132/132 tests）。
- 自定义 narrow probe 130 checks 通过，覆盖父/候选
  逐项源比较、根节点身份、parser 与 checker 诊断、unclosed/逗号多错以及
  source vs edited reanalysis。
- 父与候选的 parser runner 失败集合同为 192 项；full analyzer 348 pass / 2
  fail，同父与既有候选的共享 corpus 失败（同样六个 stale 文件）。这些是当前
  环境已有差异，候选没有新增或减少。未测性能。
