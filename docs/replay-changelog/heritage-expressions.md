# 位置非法的 heritage 表达式恢复

- **做什么**：`interface I extends ...` 与 `class C implements ...` 的继承项改走
  共享 left-hand-side 表达式入口，完整保留调用、可选成员访问、括号内的
  `typeof`、正则、`new` 等表达式，并继续保住接口/类、成员与体。读完后按
  heritage 名字链规则判断是否位置非法：`identifier_reference` /
  `this_expression` 及仅由普通 `identifier_name` 属性组成的非计算、非 optional
  member 链合法；其余恢复项在完整项（表达式加类型实参）的 span 上报继承项限制，
  接口为 TS2499、类 implements 为 TS2500（tsc 6.0.3 semantic 对照，layer 保持
  syntax）。继承项后的 type arguments 拆回既有 `typeArguments` 槽；合法的
  `A<T>`, `A<T>, B`, `A.B<T>`、多列表项与合并角括号 (`A<<T>...>`) 保持原形状。
- **私有名角色**：member 的属性角色必须是普通 `identifier_name`；`private_identifier`
  不算名字链，即使其对象是 `ns` 或 `this`（包括 `ns.A.#x.B` 的嵌套）。因此
  `ns.#x` / `this.#x` 恢复后仍报 2499/2500，而不是零诊断；节点的 `#` 与
  `PrivateIdentifier` 不变，不新增诊断码。
- **保留必需括号**：`preserveParens:false` 只去冗余括号；若去括号会把非法项洗成
  合法名字链或顶层 TSInstantiationExpression、或改变 type arguments 归属/项数，
  保留最外层必要的一层 `ParenthesizedExpression`（内层冗余仍剥）。例如
  `(A)`, `(ns.A)`, `(A<T>)`, `(A)<T>`, `(ns).A` 保留；`((A))` 打为 `(A)`，
  `((ns).A)` 打为 `(ns.A)`。名链判定改迭代，并逐层核 property 角色，合法深点链
  不再递归；必要括号只在真实恢复时记入 Parser 私有列表，Checkpoint 保存长度，
  rewind 时截回，合法输入不扫描全树、不分配保护集合。
- **打印恢复操作数**：heritage 槽的 expression 用独立
  `Ctx{ .prec = Precedence.New }`（16）打印，给 unary/sequence/update 等不能
  直接起 LHS 的 operand 补语法必要括号（`(typeof A)` 与 `(a, b)`），call、
  optional-chain、regex 等不额外包。原样输入的合法规范化不变；普通
  `class ... extends` 仍走原有共享 LHS，括号打印不变。
- **为什么**：旧 `parseHeritageExpression` 只认 `this`、标识符和普通 `.` 名字链，
  遇到共享 LHS 本就能读的表达式就在 `(` / `?.` / `/` 等处失败，导致整个接口或类
  从树里消失。入口统一后还消掉了原本把 `(`、`/`、`new` 等误吞为伪 identifier
  的名字链路径。
- 恢复树与合法树都不新增 schema/public type 字段；ast 字段注释说明合法名字链与
  恢复表达式。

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
  列表/空下标)、`heritage-typeargs-controls.ts`、`heritage-private-names.ts`、
  `heritage-jsx.tsx`、`heritage-super-boundary.ts` 与
  `preserve-parens-disabled/heritage-required-parens.ts`。

## 验证（固定代码/测试快照 `54c5156a3dc4e4d674e7338b56ae3a01ad730b7b`）

以下为实际重跑的稳定事实；其后文档提交只改本文件。离线执行，未跑 benchmark /
全量外部语料，reviewer 独立门禁另做。

- clean `zig build package` + npm build exit 0；`zig build test --summary all`
  13/13 steps、129/129 tests；typecheck exit 0。
- `bun test/parser/run.ts`（CI=1）329/329 misc、0 snapshot mismatch；新增
  `heritage-private-names` / `heritage-required-parens` snapshots 与
  `test_parser_misc_ts.txt` 由 runner 真实生成，`interface-heritage-dangling-dot`
  的 snapshot 实际更新。
- `bun test test/parser` 80 pass / 1 skip / 0 fail；`bun run test:codegen`
  114 pass / 13 skip / 0 fail；`bun test test/ast` 36 pass / 4 skip / 0 fail；
  `bun run test:analyzer` 302 pass / 18 skip / 0 fail；sourcemap/runtime exit 0。
- native/WASM `verify-heritage-final.mjs` 100 checks exit 0：private 角色、两种
  preserveParens 的 expression/typeArguments 形状、打印/重解析诊断与声明保留；
  14 条合法输入 ×2 模式与真实父 0fa15f39 的 parse JSON、printed code 逐字一致。
  大量合法点链/括号/具名继承项（3000 链、1500 括号项、2000 继承项）的扩展探针
  无二次增长；受保护列表为空时 strip 不做全树扫描或分配。日志在
  `<local-review-artifact>`。

## 父提交

`0fa15f39ad40906e2d6446fbb52ccde85fb1f51b`（`stop scanning a braced unicode escape early`）。
