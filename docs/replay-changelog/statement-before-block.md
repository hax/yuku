# 表达式语句缺终止符保留已读语句

- **做什么**：普通表达式语句已经完整读完、后面却跟着一个既不是 `;` 也不能
  换行插入分号的 token 时，仍报告原来的缺终止符诊断，并保留已读表达式语句。
  例如 `x {}` 现在得到 `x` 表达式语句、紧随其后的空块和后续语句，而不是把
  `x`、块以及外层作用域一起丢掉。当前 token 留给下一轮正常语句入口。
- **为什么**：`finishExpressionStatement` 原来调用 `eatSemicolon`，缺终止符时拿到
  `null` 后丢弃整条语句。随后 `recover` 从 `{` 前进到 `}`，若这是在函数体内
  就会把内部块的 `}` 当成函数体的结束，后面的 `let` 被移到外层；嵌套 `if`
  的 `else` 也会因块提前关闭而挂到错误的分支上。表达式本身已经完整，不需要
  缺表达式占位，也不该因一个标点而丢掉整条语句。

## 契约与边界

- 只改变已经读完的普通表达式语句的收尾：真正的分号、换行/`}`/EOF 的合法
  ASI，以及读分号后的转移失败，仍走原来的 `eatSemicolon` 路径。新分支仅在
  既无分号、又 `!canInsertSemicolon()` 时报告一次既有缺终止符诊断，并用
  表达式自身的 end 收尾；不消费当前 token，不新增节点类型或 schema 字段。
- directive prologue 的另一次 `eatSemicolon` 调用保持原样。合法 directive
  （带分号或用换行 ASI）的节点、位置和无诊断行为均不变；本项没有把缺终止符
  的 directive 纳入验收，也没有改变字符串开头的语句语义。
- 缺表达式、缺默认导出值、`for` 头缺项、@ 恢复及孤立 `else` 恢复都不属于
  本项。这里只让已经成功的表达式不再被丢弃；后续语句仍按自己的正常语法
  读取。`else` 的归属只是语句与块恢复正确后的结果，没有新增的前向回看。
- 不吞外层或内部闭合符，也不会为坏 token 停在同一位置：保留的语句之后，
  下一轮要么读正常语句，要么由既有 `recover` 前进。诊断仍锚在当前那个
  不能开始 ASI 的 token 上；该 token 若本身也无法开始语句，会继续得到它
  原有的表达式诊断，但不会循环。合法 ASI、续行表达式（如 `x\n(y)`）和
  合法块结束不报错、不变树。

## 最小例

```ts
function f() { x {}
let a: number; }
```

改动前 `x`、空块和函数体一起丢失，`let a` 回到顶层；改动后函数体内依次是
`ExpressionStatement(x)`、空 `BlockStatement`、`VariableDeclaration(let a)`，
只在 `{` 上保留一条 `Expected ';' after the statement, but found '{'`。

```js
if (a) {
  if (b) {
    x {}
  } else {
    y()
  }
}
```

改动前内层 `if.alternate` 为空、外层 `if.alternate` 错成 `{ y() }`；改动后
`else` 仍归内层 `if`，外层没有备选分支。

## 验证

- `bun test/parser/run.ts --update-snapshots` 由真实 runner 生成四个新
  `statement-before-block*` fixture 的 snapshots 和 JS/TS result 列表，再用
  不带更新的同一 runner 复验：311/311，0 failure、0 mismatch；JS 86/86、
  TS 130/130、comments 55/55。已有 JS 快照只随本规则恢复出的已读语句变化，
  `await using`、`new async` 箭头和箭头后的 `+` 等原丢树用例随同保留。
- 挂载固定语料后再跑完整 `bun test/parser/run.ts`：58,135 个输入，失败路径
  集合与父提交的 192 条完全相同；四个原本通过区组零诊断/零 AST 变化，新增
  差异都在既有的缺表达式语句终止符和有错误的语义区组，且原有那条缺终止符
  诊断全部仍在。
- `bun test test/parser`（77 pass，0 fail，挂载固定语料）、`bun test test/ast`
  （40 pass，0 fail）、`bun run test:codegen`（121 pass，0 fail）、
  `bun run test:sourcemap`（54,045/54,045 往返）、`zig build test --summary all`
  （13/13 steps，127/127 tests）、`bun run typecheck`、`bun run test:runtime`
  均通过。`bun test test/analyzer` 为 325 pass / 2 fail；两项仍是在
  `test/analyzer/utils/differential.ts:84:26` 的已知环境失败，与父提交相同。
- 固定 SHA 的独立探针比较了合法 JS/TS/JSX、ASI 换行、合法 directive、续行
  调用、闭合 `}`、坏 token 进度、嵌套作用域后的符号、print/reparse 与
  `reanalyze()`：合法输入与父提交逐字段相同；修复的输入得到上面两类树并
  保持真实引用/绑定。另对固定外部语料 57,824 个输入做父子差分：47,706 个
  pass 输入零 AST/诊断差异，248 个差异全部位于原本就有缺表达式语句终止符
  诊断的 fail/semantic 输入；未丢失原缺终止符诊断，也没有新增合法输入差异。
- 详细构建、探针、外部差分和可复现日志见
  `<local-review-artifact>`（不入本提交）。

## 父提交

`a1cd28c7f4cd1157369c5d55b46cb8c8ee6539f2`（阶段 4 缺变量初值落地后的正式线）。
