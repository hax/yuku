# break/continue 的私名标签保留 `#`

- **做什么**：`break #x` / `continue #x` 在同一行标签位置把 `#x` 保为
  `label_identifier.name`（含 `#`），报 TS18016；不误指普通 `x:` 标签，不建普通
  变量绑定，也不当类私有成员。标签槽仍是普通 `LabelIdentifier`（`Identifier`）。
- **为什么**：旧 `parseLabelIdentifier` 把 private token 的 `#` 静默剥掉，变成普通
  `x` 标签，可能误连已有 `x:`；这里只在 break/continue 的明确同行 label 位置走
  专用冷路径，普通标签解析不变。
- **边界**：不扩 `#x:` 标签定义；不扩转义私名（保持父行为）；一般标识符、import、
  ASI（换行后 `#x` 是下一条表达式）、无标签/合法标签和已有 label resolver 行为
  均不变。`x: { break #x; }` 仍报告找不到 `#x` 标签；binder 不建 label 绑定。
- **表示**：无 schema/公开类型/生成 codec 改动；`LabelIdentifier = Identifier`
  已允许含 `#` 的名字，builder 的 `b.BreakStatement` / `b.ContinueStatement` 用
  `b.Identifier({ name: "#x" })` 即可；printer 直接写 label 名字，detached AST
  打印/重解析稳定。
