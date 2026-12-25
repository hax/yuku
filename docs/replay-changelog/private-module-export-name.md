# 模块对外名保留裸私名 `#p`

- **做什么**：`import {#p as local} from "m"` 的 imported 外部名与
  `export {local as #p}`（含 `from "m"`）的 exported 外部名保为普通
  `identifier_name.name = "#p"`，打印为裸 `#p`；外部名不建普通绑定。与
  `StringLiteral("#p")` 的引号形式保持节点和打印区分。
- **为什么**：旧 `parseModuleExportName` 只收 string literal 或 identifier-like，
  private token 在首次名字解析失败，整个 import/export 丢失。
- **边界**：只支持非 type-only 的具名 import/export 且显式 `as` 的对外名字：
  import 外部名 `#p` 后必须有 `as` 和普通本地名；export 的 `#p` 只作为 `as` 后的
  对外名。`#p:` 标签、无 as shorthand、反向私有 local、`export * as`、type-only
  或 inline `type` 歧义、转义私名都保持父失败。无 schema/公开类型/builder 改动；
  local 仍是普通 `binding_identifier`，外部名只进入 imports/exports 模块记录。
- **detached**：`structuredClone` 后的普通 identifier_name 改为 `name:"#p"` 可
  print 回裸 `#p` 并 reparse/reanalyze；reanalyze 不重跑 parser。合法 parse/name
  热路只多 comptime 角色分派，不改变普通 identifier/string literal 行为。
