# integ/rebuild 重放 changelog

## R01 保留非法位置的私有名

- **做什么**：把出现在类型成员名、对象字面量键、枚举成员名、变量声明名和参数名位置的 `#name` 私有名保成错误节点（`private_identifier` 或恢复用的 `binding_identifier`），并在该名字的 span 上报位置错误，而不是让整个外围结构解析失败。`class` body 内的私有名行为不变，继续静默接受。
- **限定**：变量声明名的恢复只覆盖已经进入声明解析的入口；裸 `let #x = 1` 在新旧两线都被 `isLetIdentifier` 挡在声明解析之外（当前 yuku 报 `[4,6) Expected ';' after the statement, but found '#x'`，不进入私有绑定恢复）。
- **为什么**：此前这些位置遇到 `#foo` 会走通用的「期望标识符 / 属性名 / 枚举成员」失败路径，直接返回 `null`，导致整个类型别名、对象字面量、枚举、声明或参数表被丢弃，声明之后的语句也一起丢失；语义层看不到声明尾，后续检查无法运行。私有名在这些位置仍然是非法语法，但解析器应先保住树、报告位置，再让调用方继续。tsc 本身也保留这些节点并继续检查（`TS18016` / `TS18024` / `TS18029` / `TS18009`）。
- **最小例**：

  ```ts
  type A = { #foo: string; bar: number };
  const after = 1;
  ```

  改动前 `#foo` 触发 `Expected a type member name`，整个 `type A` 失败；改动后私有名留在 AST，报一条位置诊断，`bar: number` 和 `const after = 1` 继续解析。

- **tsc 7.1.1-rc 对照**（可复跑：把每条源串按字面量写入 `.ts` 单文件——保留所有空格与换行，源串用 JSON 字符串记法给出，`\n` 为换行——然后运行 `zsh -ilc 'tsc --noEmit --strict --target esnext --ignoreConfig <file>'`；`~/.local/bin/tsc` 是 7.1.1-rc，仓库内 `node_modules/.bin/tsc` 是 6.0.3，不要拿它冒充 7.1.1-rc。span 为 0-based UTF-16 偏移；tsc 侧按 `getSyntacticDiagnostics`（语法）与 `getBindDiagnostics`/`getSemanticDiagnostics`（语义，CLI 只打印一次）区分；yuku 侧为当前构建 JS API 的 parser 诊断）：

  - `.ts`，源串 `"type A = { #foo: string; bar: number };"`（无尾换行）
    - tsc 语法：无；tsc 语义：`TS18016 [11,15) "#foo" :: Private identifiers are not allowed outside class bodies.`
    - yuku parser：`[11,15) "#foo" :: Private identifiers are not allowed outside class bodies`
  - `.ts`，源串 `"const o = { #foo: 1, bar: 2 };"`（无尾换行）
    - tsc 语法：无；tsc 语义：`TS18016 [12,16) "#foo" :: Private identifiers are not allowed outside class bodies.`
    - yuku parser：`[12,16) "#foo" :: Private identifiers are not allowed outside class bodies`
  - `.ts`，源串 `"enum E { #x, y }"`（无尾换行）
    - tsc 语法：无；tsc 语义：`TS18024 [9,11) "#x" :: An enum member cannot be named with a private identifier.`
    - yuku parser：`[9,11) "#x" :: An enum member cannot be named with a private identifier`
  - `.ts`，源串 `"const #foo = 3;"`（无尾换行）
    - tsc 语法：`TS18029 [6,10) "#foo" :: Private identifiers are not allowed in variable declarations.`；tsc 语义：无
    - yuku parser：`[6,10) "#foo" :: Private identifiers are not allowed in variable declarations`
  - `.ts`，源串 `"class A { setFoo(#foo: string) {} }"`（无尾换行）
    - tsc 语法：`TS18009 [17,21) "#foo" :: Private identifiers cannot be used as parameters.`；tsc 语义：无
    - yuku parser：`[17,21) "#foo" :: Private identifiers cannot be used as parameters`
  - `.ts`，源串 `"class C {\n    #x = 1;\n    #m() { return this.#x; }\n    static #s = 2;\n    has(o: object) { return #x in o; }\n}\nenum E { A, B = 2 }\ntype T = { foo: string; bar(): number };\n"`（多行，末尾有换行）
    - tsc 语法：无；tsc 语义：无；yuku parser：无诊断

  yuku 当前只在 parser 诊断里带消息与 span（尚未带 tsc 错误码）；上述五个非法位置的 span 与 tsc 逐个一致，文案与 tsc 对应句只差句末标点。

- **验证**：`src/parser/testing/cases/recovery.zig` 新增六个用例（五个非法位置各一条，加合法私有名负例），并在 `src/parser/testing/root.zig` 注册。正例除断言 `private_identifier` / `binding_identifier` 节点数量与诊断文本外，还用 `traverser.basic.traverse` 从 `program` 根验证外围声明、兄弟成员和尾语句可达（`ts_type_alias_declaration` / `object_expression` / `ts_enum_declaration` / `variable_declaration` / `class`、`ts_property_signature` / `object_property` / `ts_enum_member` / `method_definition`，以及 `bar`、`y`、`setFoo` 成员名和 `after` 绑定）；负例除了零诊断外还断言 AST 里有 5 个 `private_identifier` 节点且从 `program` 可达，证明合法私有名确实走了 class 私有名分支而不是提前被当成普通标识符吞掉。
- **已知缺口（只记账，不修；归属后续 A04 组）**：恢复出的私有名节点用 `identifierName` 去掉 `#` 后作为普通 `binding_identifier` 交给 binder，开启完整 TS 规则时会产生伪重声明。实测源码 `"const #x = 1;\nconst x = 2;\n"`（`.ts`），调用 `parse(src, { lang: "ts", semanticErrors: true, analyze: true, tsRules: "on" })`（当前 `integ/rebuild` 尚未重放 `tsRules` 开关，传入的额外字段在 JS 侧不生效；同一调用去掉该字段结果相同）：
  - 真实 tsc 7.1.1-rc（用上面的 `.ts` 文件与同一 `zsh -ilc 'tsc --noEmit --strict --target esnext --ignoreConfig <file>'` 命令）：只报 1 条语法诊断 `TS18029 [6,8) "Private identifiers are not allowed in variable declarations."`，不报任何重声明。
  - 旧集成线 `22a3344e`：3 条 —— `[6,8)` 私有名位置诊断、`Cannot redeclare block-scoped variable 'x'.` `[7,8)`、`Cannot redeclare block-scoped variable 'x'.` `[20,21)`。
  - 当前新线：2 条 —— `[6,8)` 私有名位置诊断（`Private identifiers are not allowed in variable declarations`）、`Cannot redeclare block-scoped variable 'x'` `[20,21)`（少的那条来自 T03/T06 尚未重放）。
  根因是 binder 给错误节点造了普通绑定；这一轮不修（提前改会和后续 A04「私有名成为词法 Symbol、错误节点不造绑定」打架）。A04 落地时必须覆盖变量声明名和参数位（它现在的测试只覆盖对象键）。
- **性能**（最终配对，安静窗口，48 轮 `--rounds 48`，A 固定起点 `de90982d`；早期候选 16 轮读数已作废）：
  - `de90982d → 本组提交`（测量时的 SHA 是 `d0475c66`；之后只返工了测试与文档，生产代码与本提交逐字节相同）：
    - A tokens 关：AB `0.18% [-0.56, 0.82]`，AA `-0.30% [-0.83, 0.16]`，`no-regression`
    - A tokens 开：AB `-0.32% [-0.82, -0.06]`，AA `0.16% [-0.40, 0.65]`，`no-regression`
    - B 大文件：AB `0.09% [-0.04, 0.25]`，AA `-0.04% [-0.26, 0.04]`，`no-regression`
- **上游状态**：能提上游。改动仅在私有名 token 的冷分支上，`class` 合法路径不变，恢复行为与 tsc 的 `TS18016`/`TS18024`/`TS18029`/`TS18009` 对齐，适合作为独立 recovery 修复提交上游。
