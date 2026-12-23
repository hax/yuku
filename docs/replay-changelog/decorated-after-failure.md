# 失败语句后保留装饰声明

- **做什么**：一条语句解析失败后，通用语句恢复若前进到带真实换行的行首 `@`，
  或失败返回时当前 token 已经是这样的 `@`，就把 `@` 原样交回正常语句入口，
  由它读取完整的装饰声明。`throw ;` 后换行的 `@dec class C {}` 不再被恢复器
  连同装饰器吞掉，`@dec export class C {}` 也走同一个入口。switch 的 case
  consequent 也使用同一套语句列表恢复：`throw ;` 失败后的 `@dec class C {}`、
  `break` 和第二个 `case` 留在原来的 case/SwitchStatement 内，不再把 token
  提升到函数体或程序顶层。
- **为什么**：`recover` 只把行首 keyword 当语句起点，会跳过 `@`，并把后面
  整条装饰声明及其类体一起吞掉；函数体随之丢失，打印为空函数并留下额外的
  `}` 表达式诊断。表达式本身已经结束、只是上一条语句失败，不应连带丢掉
  明确开始的下一项声明。

## 契约与边界

- 边界只认“当前层语句恢复”能看到、且 `hasLineTerminatorBefore()` 为真的
  `@`。同一行的 `@` 不因本项变成语句分隔；没有换行的输入保持原来的失败路径。
  `@` 不在这里消费或重解析，交回正常 `parseStatement` 的 `.at` 入口，因此
  `@dec class`、`@dec export class`、带参装饰器表达式及合法装饰器的语法全由
  原路径决定。
- “当前 token 已在 `@`”与“恢复扫描中遇到 `@`”分开处理。`parseBody` 记住
  每次尝试前的 token 位置：失败后若已经越过失败 token（例如 `throw\n@dec` 把
  游标留在 `@`，或 `throw ;\n@dec` 从 `;` 扫到 `@`），可以把 `@` 原地交回。
  若刚在行首 `@` 上失败且 token 没有前进（例如坏 `@#`），不允许再次原地停止，
  `recover` 必须前进；否则同一个 `@` 会无限重试。
- switch case 的 consequent 是独立语句列表。`parseStatement` 在那里失败后
  不再直接 `break` 出整个 case，但恢复只在能确认下一项仍是同一 consequent
  的装饰声明时继续：当前位置已前进且当前 token 已是行首 `@`，或当前是 `;`
  且下一个 token 是行首 `@`（只跳过这个分号）。其余失败仍按父提交的
  `orelse break` 退出，不扫描跨过被失败语句留下/跳过的 nested `{` 或开关，
  也不把内层 `case`/`default` 当本层边界。`case 1: throw ;\n@dec class C {}\n
  break;` 的 `SwitchStatement`、类、`break` 和后续 `const` 因此留在原处。
- **失败的 case 头部**（`case` 表达式或冒号未读成功）不能认领 `@`：它的恢复
  沿用父提交的“扫描到行首旧 keyword”路径，只是不把 `@` 当停止点；没有新增
  case/default 同步策略。坏 header 后的内层 `switch` 的 `case`（不在行首时）、
  `obj.default` 属性以及行首 `case` 均按父提交原有方式恢复，不生成假
  `default:` 子句。坏 header 后的 `@dec class` 不会升级成外层合法声明。
  这类完全损坏的 header 语法本身不在本笔修复范围。
- 本笔**没有**添加“当前 token 等于 `}` 就返回”或任何通用终止符入口检查。
  外层 `}` 的所属层证明/重复打开深度机制仍是独立后续项；本笔只让 `@` 这个
  明确的行首语句起点在语句列表恢复中保留，不改变 block/switch 的 `}` 归属。
- 合法装饰器（类、方法、类成员与带参数表达式）和合法 ASI（`return`、`throw x`、
  普通表达式后的换行）不进入失败恢复，行为不变。嵌套块、`if` 块、顶层和
  `@dec export` 模块输入走同一规则，不为 `throw`、模块或某一种 `@` 写分支。
- 未解决的原有边界：坏 `@` 后续若是普通 token，恢复仍按既有 keyword/`@`
  快照前进；若坏 `@` 恰好把失败游标留在同一个 token 上，本笔记的进度判断
  负责强制前进。缺少 `]`、缺表达式和其他终止符恢复不在本项。

## 最小例

```ts
function f() {
    throw ;
    @dec class C {}
}
```

改动前函数体为空、`C` 和装饰器都丢，且后续 `}` 被级联报成表达式错误；改动后
函数体保留带 `@dec` 的 `ClassDeclaration C`，只保留原来 `throw ;` 的缺表达式
诊断。`throw\n@dec class D {}`（当前 token 已是行首 `@`）同样保留完整的装饰器。
`@#` 这样的坏 `@` 不原地循环，并继续解析后面的 `let`。

```ts
function f() {
    switch (k) {
        case 1:
            throw ;
            @dec class C {}
            break;
    }
    const after = 1;
}
```

switch 的上述输入现在保留 `SwitchStatement`，`case 1` 内的装饰类和 `break`
仍在原处，`after` 留在函数体内；第二个 case 与嵌套 switch 也保持对应归属。
损坏的 `case )` header 仍按父提交恢复，不会把内层 `switch` 的 `case 2`、
`obj.default` 属性或外层 `@dec class` 错认成本层子句/声明。

## 验证

- `bun test/parser/run.ts --update-snapshots` 生成 TS/JS/JSX/TSX 与模块 export 的
  `decorated-after-failure*` 快照和 result 文件；不带更新再跑：完整固定语料
  **58,160** 个输入，失败路径与父提交相同的 **192** 条；misc JS 93/93、JSX 11/11、
  TS 142/142、comments 57/57，0 mismatch。新增 switch consequent 与坏 case
  头部 control fixture 的快照都由 runner 生成。
- `bun test test/parser`：80 pass，0 fail；`bun test test/ast` 40 pass；
  `bun run test:codegen` 125 pass；`bun run test:sourcemap` 54,045/54,045；
  `zig build test --summary all` 13/13 steps、127/127 tests；`bun run typecheck`、
  `bun run test:runtime` 通过。`bun test test/analyzer` 为 332 pass / 2 fail，
  仍是父提交已有的 `test/analyzer/utils/differential.ts:84:26` 两处失败。
- 独立双后端探针对 native 与 WASM 比较了 16 个场景（含 TS/JS/JSX/TSX、扫描中
  遇 `@`、当前已在 `@`、坏 `@`、嵌套块、switch 失败、模块 export、合法 ASI）：
  程序、诊断、作用域/引用、print 输出与重解析结果一致，32 个 reanalyze/reprint
  检查全通过；`bun test test/parser/native.test.ts -t "decorated statements after a failure"`
  新增 1 pass、18 expect（含两个 switch 源），native/WASM 经 reanalyze 与 print 一致。
- 对固定外部语料 57,824 输入做父子差分：47,706 个通过区输入零变化；
  **6** 个差异全在 `js/fail`，无 TS/TSX/JSX 通过区变化。三个 `value |>
  new (@classDecorator class Thing ...)` 输入的类从裸 `class` 变成把已写装饰器
  一并保留（诊断不变）；两个对象字面量中的 `@foo` 与一个 class 内失败后的
  后续 `@(...)` 只在原有错误输入上多报了“Expected 'class'”/“Expected an
  expression”，程序仍为空/不变。缩小后的 case-header/ consequent 规则没有
  再改变这六个之外的外部输入；这些差异均为错误输入上的意图变化，不改变合法
  输入。
- 证据与完整日志在 `<local-review-artifact>`（不入本提交）。
- 性能正式 B0→exact bench 留给 reviewer；本实现侧未跑标准门禁，也没有重复性能 run。

## 父提交

`9df9d8b9be1a0ae9b2e9cd9469708d2cfa5c0793`（空下标恢复验收后 FF 的正式线）。
