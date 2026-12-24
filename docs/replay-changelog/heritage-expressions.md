# 位置非法的 heritage 表达式恢复

- **做什么**：`interface I extends ...` 与 `class C implements ...` 的继承项改走
  共享 left-hand-side 表达式入口，完整保留调用、可选成员访问、括号内的
  `typeof`、正则、`new` 等表达式，并继续保住接口/类、成员与体。读完后按
  heritage 名字链规则判断是否位置非法：`identifier_reference` /
  `this_expression` / 非计算非 optional 的 `member_expression` 名字链保持合法；
  其余恢复项在完整项（表达式加类型实参）的 span 上报继承项限制，接口为
  TS2499、类 implements 为 TS2500（tsc 6.0.3 semantic 对照，layer 保持 syntax）。
  继承项后的 type arguments 拆回既有 `typeArguments` 槽；合法的
  `A<T>`, `A<T>, B`, `A.B<T>`、多列表项与合并角括号 (`A<<T>...>`) 保持原形状。
- **为什么**：旧 `parseHeritageExpression` 只认 `this`、标识符和普通 `.` 名字链，
  遇到共享 LHS 本就能读的表达式就在 `(` / `?.` / `/` 等处失败，导致整个接口或类
  从树里消失。入口统一后还消掉了原本把 `(`、`/`、`new` 等误吞为伪 identifier
  的名字链路径。
- 合法 `class ... extends` 继续走原有共享 LHS，不改其父行为或括号打印。恢复树
  的 `TSInterfaceHeritage/TSClassImplements.expression` 仍是 `Expression`，无需
  schema/public type 改动；ast 字段注释说明合法名字链与恢复表达式。

## 边界

- **裸 `super`** 仍是独立前置，不在本项恢复：`class C implements super` /
  `interface I extends super` 维持原来的 `Identifier("super")` + reserved-word
  诊断并保住声明；带后缀的 `super()` / `super.x` 由共享 LHS 正常解析为完整
  表达式，再按继承项限制报告（通用裸 super 恢复另立）。
- **坏类成员/成员恢复** 不改；空/重复责任子句、`extends A extends B`、缺失
  基类 `<T>x`（阶段4 另项）不在本项；`interface I extends A.` 的消息随共享 LHS
  变为 `Expected a property name after '.', but found '{'`，snapshot 显式更新。
- TSX 的 JSX 继承项经共享 LHS 保留 JSX 元素并报 JSX 位置/继承项限制；普通
  `class extends` 的括号打印、合法 JSX/TSX 路径不变。
- 新增 fixtures：`heritage-expression-recovery.ts` (调用/optional/括号/正则/
  列表/空下标)、`heritage-typeargs-controls.ts`、`heritage-jsx.tsx` 与
  `heritage-super-boundary.ts`。

## 验证（固定源码/测试快照 `9283c559a45ca9458303d1bc5e18764796224f55`）

以下为实际重跑的稳定事实；其后提交只并入 runner 生成的 snapshots/results 与本
文档。离线执行，未跑 benchmark / 全量外部语料，reviewer 独立门禁另做。

- clean `zig build package` + npm build exit 0；`zig build test --summary all`
  13/13 steps、127/127 tests；typecheck exit 0。
- `bun test/parser/run.ts`（CI=1）327/327 misc、0 snapshot mismatch；新增
  `heritage-*` snapshots 与 `test_parser_misc_ts.txt` 由 runner 真实生成，
  `interface-heritage-dangling-dot.snapshot.json` 实际更新。
- `bun test test/parser` 79 pass / 1 skip / 0 fail；`bun run test:codegen`
  113 pass / 13 skip / 0 fail；`bun test test/ast` 36 pass / 4 skip / 0 fail；
  `bun run test:analyzer` 302 pass / 18 skip / 0 fail；sourcemap/runtime exit 0。
- native/WASM `verify-heritage.mjs` 40 checks exit 0（恢复项与合法类 extends
  对照的 parse/print/reparse 消息与 expression 类型同形）；heritage matrix 对
  9df9 基线与候选的逐例探针日志在 `<local-review-artifact>`。

## 父提交

`9df9d8b9be1a0ae9b2e9cd9469708d2cfa5c0793`（`empty computed member index` 已验父）。
