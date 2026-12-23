# 配对空下标保 computed member

- **做什么**：`obj[]` 与可选链 `a?.[]` 中，`[` 后紧接配对 `]` 时保留
  computed `MemberExpression`，property 用零宽空名 `IdentifierReference` 占位；
  打印仍为 `obj[]` / `a?.[]`，重解析得到同一占位结构。赋值、更新、`delete`、
  括号和数组中的表达式均保留。
- **为什么**：旧实现在 `[` 后调用完整表达式解析，遇到 `]` 就报缺表达式并丢掉
  整个成员访问及所在语句。

## 契约与边界

- 只在 `[` 后当前 token 恰为配对的 `]` 时恢复：沿用既有
  `Expected an expression, but found ']'` 诊断与跨度，占位在该 `]` 的 start，
  **不消费** `]`（随后按原路径消费闭合括号）。
- 仅处理配对 `[]`。缺 `]` 的 `A[` 接外层 `}`/EOF 保持既有非配对失败，不造
  `]`；外层 `}` 是否被通用 `recover` 吞掉是独立跟踪的语句恢复边界，不在本笔。
- 占位不建名字引用：`file.references` 只含对象 `obj`（成员赋值/更新写的是
  成员而非对象绑定），`file.bindings` 与导出不出现空名；复用
  `binder.isEmptyExpressionPlaceholder` 的 `addReferences` guard。
- 类型位置 `type T = A[]` 走 `ts/types.zig` 的数组类型路径，不变；可选链
  保留 `optional = true`；TSX/JSX 表达式容器走普通表达式入口；数组/对象
  字面量转模式时沿用既有规则（`[a[]] = x` 是赋值目标，`const [a[]] = x` 会
  报成员表达式不允许出现在绑定模式）。
- 注释：`obj[ /*c*/ ]` 的注释是占位 property 的前导注释，print/reparse 稳定；
  pretty/minify/sourceMap 均产出。
- 未触碰：enum 缺名、缺初值、缺默认导出、空括号、逗号表达式缺操作数、接口
  heritage（阶段 5 另行复用）、公开类型与 codec。

## 最小例

```ts
obj[] = 1;
a?.[];
type T = A[];
```

## 验法（可复现）

`bun test/parser/run.ts` 比对 fixture 快照（`test/parser/misc/ts/`、`js/`、
`jsx/` 与 `comments/` 的 `empty-subscript`；TSX 为
`ts/empty-subscript-tsx.tsx`）；`bun test
test/analyzer/references.test.ts`（无空名引用、对象读取标志与类型位置
`A[]`）；`bun test test/codegen/print.test.ts`（print/reparse、注释与 TSX）；
`bun test test/parser/native.test.ts -t "empty computed indexes"`（native/WASM
经 reanalyze 与 print 一致）；`zig build test`、`bun run typecheck`。实现侧
双后端 detached 探针与证据见 `<local-review-artifact>`，不入本
提交。

## 父提交

`478a1149a3e6bc5cecd0027b0cee9333f1191d46`（R11 已验收后 FF 的父提交）。
