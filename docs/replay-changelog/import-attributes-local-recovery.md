# import attributes 局部末项恢复

- **范围**：仅普通 import/export 或 ambient module 的 `with`/`assert` 属性列表中，
  有合法 prior attribute、失败落在真实 `}` 的单一坏末项：缺 colon、缺 value 或
  单一 numeric/bigint value。保留已解析合法属性、当前声明及后继语句/ambient body。
  普通 statement 没有 prior 合法属性时保持父行为。
- **诊断**：保留原 primary 诊断（缺 `:` 或 value 必须 string literal）；不重报、不
  新增 schema。保留的合法重复属性仍由既有 checker 报 `Duplicate import attribute`。
- **边界**：无效属性本身不进入 AST；不改写 numeric 为 string；不接 comma/semicolon/
  newline 边界、缺 brace、EOF、escaped key/value、任意表达式 value 或非末项；动态
  import options 保持普通表达式路径。
- **#96 已知缺口**：坏末项不打印；普通 statement 全坏属性无法保 `with {}` presence
  的情况保持父；仅末项真实 `}` 恢复，不是完整错误往返。

- **既有规范化**：同一行 legacy `assert { ... }` 与 `with { ... }` 共用同一属性入口；
  合法 assert 在 c7a 就打印为 `with`，恢复时沿用同一输出，不新增 assert 关键字保真
  承诺。恢复保留的 ambient `"pkg"` 非 `*` 模式仍得到既有 #357 模式诊断；全坏末项
  导致 `attributes=[]` 时内部 `has_attributes` 仍为 true，checker 仍按既有模式规则
  报诊断，不新增 `.d.ts`/`declare` 语义门。
