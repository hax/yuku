# TS module 对外名保留裸私名 `#p`

- **做什么**：仅 TS-family、sourceType module（含默认/路径推断的 module）、value
  且非 type-only 的具名 import/export，在显式 `as` 的对外名位置把 `#p` 保为普通
  `identifier_name.name = "#p"`：`import {#p as local} from "m"`、`export {local
  as #p}`（含 `from "m"`）。外部名不建普通绑定，打印裸 `#p`；与
  `StringLiteral("#p")` 的引号形式保持节点/打印区分。
- **为什么**：旧 `parseModuleExportName` 只收 string literal 或 identifier-like，
  private token 首次名字解析失败，整个 import/export 丢失。
- **范围**：JS/JSX 与显式 script/commonjs 的裸 `#p` 保持父失败，quoted 形式照旧。
  import 本地 alias 必须仍是当前上下文的合法未转义 BindingIdentifier：非 ambient
  module 按 strict binding 名（`eval`/`arguments`、strict reserved、`await`/`if`
  等保持父失败）；ambient dts/declare 按父的 ambient 规则（`eval`/`arguments`/
  strict reserved 可用，但 `await`/`if` 仍失败）。contextual 名（`from`/`type`/
  `async`/`of`）可用；转义本地名本切片不恢复。export 的 `type` 以最终
  `parts.kind` 判定：`export {type T as #p}`（含 from）保持父失败。无 as
  shorthand、反向/私有 local、`export * as #p`、转义私名、`#p:` 标签/一般标识符
  等均保持父行为。
- **表示**：无 schema/公开类型/builder/生成 codec 改动；local 仍是普通
  binding_identifier/reference，外部名只进 imports/exports 模块记录。detached
  普通 identifier_name 改 name 为 `#p` 可 print 回裸 `#p` 并 reparse/reanalyze；
  reanalyze 不重跑 parser。
