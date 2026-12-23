# 枚举声明缺名保枚举体

- **做什么**：`enum { A }`、`export enum { A, B = A }` 这类枚举声明缺名时，
  报缺名诊断的 `TSEnumDeclaration` 连同一枚举体与成员保留在树里；名字位用
  零宽空名 `BindingIdentifier` 占位（span 在 `enum` 末尾，start == end），
  不消费 `{`。`declare` / `const enum` 的缺名走同一路径。占位不建符号、
  不占导出名，枚举成员作用域与初值引用归属不变。
- **为什么**：旧实现把 `{` 当名字吞掉后再报缺枚举体，丢掉整条枚举声明、
  成员与导出。

## 契约与边界

- 只有名字位当前 token 是 `{` 时才恢复；`enum 123 {}` 等其它形态仍走
  `parseBindingIdentifier` 的原路径（既有非法名诊断与节点形状不变）。
- 占位按 `binding_identifier` + 空名 + 零宽 span 识别。binder 不建符号，
  也不设置 `body_owner`，并清掉前一个无体 namespace 可能留下的悬留 owner，
  枚举体不会被挂到那个符号上；module record 不把空名记为导出；checker 不把
  占位当作普通绑定进入导出名 / 本地种类表。合法空串导出名
  `export { foo as "" }` 不再因缺名 enum 多报 `Duplicate export ''`。
- 成员作用域独立于枚举名：`B = A` 仍解析到 enum member `A`；合法空串成员
  `enum E { "" = 1 }` 的 `string_literal` 成员绑定不受影响（不是零宽
  `binding_identifier`）。
- 未触碰：缺表达式与缺 enum 成员名的未来项、`addReferences`、rename /
  summary、公开类型与 codec、普通类、enum member 解析。
- 诊断沿用首条 `Expected an identifier, but found '{'`（锚 `{`，code 0）。
  旧实现紧随其后的 "Expected '{' to start the enum body" 因 `{` 不再被吞而
  消失；`enum 123 {}` 的诊断不变。
- 打印：pretty 输出保留 `enum  {` 的双空格，compact 无空格；print 后 reparse
  得到同一零宽占位结构。`enum /*c*/ { A }` 与 `enum // c\n{ A }` 的注释按
  既有 host 归属保留，print/reparse 稳定。

## 最小例

```ts
enum { A, B = A }
export enum { A, B = A };
```

## 验法（可复现）

`bun test/parser/run.ts` 生成并比对 fixture 快照（
`test/parser/misc/ts/enum-declaration-missing-name.module.ts`、
`test/parser/misc/comments/enum-missing-name.ts`）；`bun test
test/analyzer/bindings.test.ts`（占位无空名 binding、无空名导出、`B = A`
引用、合法空串导出名）；`bun test test/codegen/print.test.ts`（print/reparse
与注释）；`bun test test/parser/native.test.ts -t "unnamed enum recovery"`
（native/WASM 在 reanalyze 与 print 上一致）；`zig build test`（Zig
`sem.member` 不把 enum 体挂到无体 namespace）。实现侧定向探针与修前/修后
证据见 `<local-review-artifact>`，不入本提交。

## 父提交

`0d4628dce94beaa2b747e5f10b9260a100dd7fc6`（更新目标已验收）。
