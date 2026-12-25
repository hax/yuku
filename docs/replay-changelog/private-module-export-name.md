# TS 模块对外名保留裸私名 `#p`

- **做什么**：TS-family（ts/tsx/dts）的 value 具名 import/export，在显式 `as`
  的对外名位置把 `#p` 保为普通 `identifier_name.name = "#p"`：`import {#p as
  local} from "m"`、`export {local as #p}`（含 `from "m"`）。外部名不建普通
  绑定，打印裸 `#p`；与 `StringLiteral("#p")` 的引号形式保持节点/打印区分。
- **为什么**：旧 `parseModuleExportName` 只收 string literal 或 identifier-like，
  private token 首次名字解析失败，整个 import/export 丢失。
- **范围**：只 TS-family value 且明确非 type-only；JS/JSX 的裸 `#p` 保持父失败，
  quoted 形式照旧合法。import 的本地别名必须仍可作为当前上下文的普通 alias：
  contextual 合法名（如 `from`/`type`/`async`/`of`）可用；`if`/`await`/`let`/
  `static` 等保留 alias 保持父失败，不因新 `#p` 前缀打开原先不可达的绑定路径。
  export 的 `type` 以最终 `parts.kind` 判定：`export {type T as #p}`（含 from）
  保持父失败。无 as shorthand、反向/私有 local、`export * as #p`、转义私名、
  `#p:` 标签/一般标识符等均保持父行为。
- **表示**：无 schema/公开类型/builder/生成 codec 改动；local 仍是普通
  binding_identifier/reference，外部名只进 imports/exports 模块记录。
  detached 普通 identifier_name 改 name 为 `#p` 可 print 回裸 `#p` 并
  reparse/reanalyze；reanalyze 不重跑 parser。
