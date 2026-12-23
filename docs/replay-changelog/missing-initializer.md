# 变量声明缺初值保声明与等号

- **做什么**：`let x = ;`、`let x = , y = 1;`、`let x =`（EOF）和
  `function f() { let x = }`（块结束）中，`=` 后表达式完全缺失时仍保留
  `VariableDeclaration` / `VariableDeclarator` 与 `=`；缺失的值位用零宽空名
  `IdentifierReference` 占住。逗号仍是声明列表的分隔符，后续声明项和后续语句
  不被吞掉；`let x;` 仍没有初始化式，不产生占位。
- **为什么**：旧实现在 `=` 后调用表达式解析，遇到 `;` / `,` / EOF / `}` 就
  失败并丢掉整条变量声明（逗号列表中后面的声明项也一起丢，块结束时连外层
  闭合都可能被级联错误吞掉）。

## 契约与边界

- 只在 `=` 后当前 token 是声明列表/语句的明确结束符时恢复：`;`、`,`、EOF、
  块结束 `}`。占位在该 token 的 start 处、`start == end`，**不消费该 token**：
  `,` 留给声明列表，`;`/`}`/EOF 留给语句或外层块收尾。
- 恢复不制造名字引用：binder 的 `addReferences` 跳过零宽空名
  `identifier_reference`，因此 `file.references`、`file.bindings` 与导出都不出现
  空名；`x`、逗号后的声明项保持真实绑定。`let x;` 的 `init` 仍是 `null`。
- 同一 `;` / `,` 规则也覆盖 for 头的对应形态：
  `for (let x = ;;) {}`、`for (let x = , y = 1;;) {}`；合法 `for...of` /
  `for...in` 不变。for 头直接遇到 `)`（如 `for (let x = ) {}`）以及已经读了
  一部分表达式的失败（如 `let x = 1 + ;`）不在本笔恢复范围，仍走原失败路径，
  不发明占位。
- 打印保留 `=`：pretty `let x = ;`、`let x = , y = 1;`、`let x = ;`（EOF 补
  分号后）与块内 `let x = ;`；minify 与 sourceMap 不抛错。`let x = /*c*/ ;`
  的注释仍是 init 的前导注释，print/reparse 稳定。
- 未触碰：enum 缺名、空括号、逗号表达式缺操作数、空下标、`export default` 缺值
  等其它缺表达式位置，以及公开类型/codec。

## 最小例

```ts
let x = ;
let y = , z = 1;
let plain;
```

## 验法（可复现）

`bun test/parser/run.ts` 比对 fixture 快照（`test/parser/misc/ts/` 与 `js/` 的
`missing-variable-initializer`、`test/parser/misc/comments/` 同名
fixture）；`bun test test/analyzer/bindings.test.ts`（绑定、引用与 `summary()`
快照）；`bun test test/codegen/print.test.ts`（print/reparse 与注释）；
`bun test test/parser/native.test.ts -t "missing initializers"`（native/WASM
经 reanalyze 与 print 一致）；`zig build test`、`bun run typecheck`。实现侧的
双后端 detached 探针与修前/修后证据见 `<local-review-artifact>`，不入
本提交。

## 父提交

`8163e1c13feb2009ed61e034f5bbcd4ad2edf119`（阶段3 完成后 FF 的父提交）。
