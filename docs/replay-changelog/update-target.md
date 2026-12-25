# 非法更新目标保节点（`obj?.x++`、`--obj?.x` 等）最小恢复

- **做什么**：非法更新目标（链、调用、字面量、低优先级表达式等）不再让整个表达式
  丢失：报告原有两分支诊断（optional 专用 / 通用，按 unwrapped 判形；跨度、layer、
  code 全部原样）后继续建 `update_expression` 节点；非法操作数按 **as-written** 保留
  括号。合法目标的 unwrap 剥除、前后置语法与换行限制（`a\n++b` 仍是两句）不变。
  打印侧只保证**必要括号**：更新操作数按结合级别补括号（cast 由既有 cast 括号负责、
  不叠加），复杂操作数不成另一棵树；`f()++` 的 `f`、`obj?.x++` 的 `obj` 保持读引用，
  `x++` 的 `x` 仍是写（现有 `isWriteTarget` 判定已满足，测试钉住）。不引入允许写
  可选链的选项。
- **为什么**：`parseUpdateExpression` 原先 `parser.fail` 报错并返回 null，操作数、
  更新节点与所在语句丢失；赋值侧同类非法目标早已「保树并报错」，更新侧对齐该约定。
  诊断本身是对的，丢树才是问题。tsc 7.1.2/6.0.3 在已测样例中一致：同一
  `obj?.x++` 下，`declare const obj: { x: number } | undefined` 给 TS2777 + TS18048，
  `declare const obj: { x: { y: number } } | undefined` 给 TS2356 + TS18048（receiver
  `obj` 两次都是可能 undefined 的对象，变化的是属性 `x` 的类型）；带括号的
  `(obj?.x)++`、`(obj?.x.y)++` 另给 TS2532（并仍有 TS2777）。数值调用/字面量/复合
  与嵌套目标给 TS2357。这只是已测样例的对照，不是所有非法更新目标的语义诊断映射；
  对唯一已测嵌套输入 `((--a)++)--;`，tsc 语义查询为 outer-then-inner，而 yuku
  保留的 parser 为 inner-then-outer。**只登记对照，本项不填码**。

## 最小例

```ts
obj?.x++;
--obj?.x;
(a++)++;
const after = 1;
```

改动前 `obj?.x++` 报 optional 专用诊断后整句丢失；改动后同诊断照报，
`update_expression{argument: chain}` 在树里，`--obj?.x` 同理，`(a++)++` 的嵌套
更新链（operator/prefix/operand）逐层完整，后继语句继续解析。

## 依赖核对（先行确认）

**下游无硬限制**：wire schema 对 `update_expression.argument` 开放（无 fields 覆盖）；
JS 类型 `argument: Expression` 已宽松；printer 经 `emitAssignTarget` 打印（本项仅在
更新路径加结合级括号）；checker 仅 strict eval/arguments 检查，`isWriteTarget` 逐级
上溯在 member/call/chain 父级截止——非法操作数的子引用天然保持读。`ast.zig` 的
`UpdateExpression.argument` 注释写明：合法 operand 是 simple assignment target；
非法更新目标恢复时也可持任意已读表达式（链、调用、字面量等），诊断保留。首句
“简单赋值目标”仅描述合法目标，不是恢复后的 operand 限制。

## 打印与回环（稳定事实与验法）

以下均为行为事实，可按下述验法随时复验：
- `test/parser/misc/ts/update-invalid-targets.ts` 公开 fixture + runner 生成快照；
- `test/codegen/print.test.ts`「an invalid update operand keeps its tree across parens
  modes and formats」：pp 两档 × pretty/compact/minify，嵌套同异号前后置逐例
  astDiffPath 全树比较 + operator/prefix/operand 形状 + 后继语句 + 脱离源码打印；
- Zig `cases/symbol.zig`：非法目标矩阵、更新链全形状递归比较、读写引用归属、
  合法前后置与换行限制。
- 验法：`bun test/parser/run.ts`（fixture 快照）、`bun test test/codegen`、
  `zig build test`。

- pp:true 逐字（含 as-written 括号）；pp:false 补必要括号（`(a + b)++`、`++(a, b)`、
  `(void x)++` 等），`1++`/`f()++`/`obj?.x++` 裸打；箭头参数按打印器规范形
  （`(x) => x`）；cast 操作数单层括号（`(x as T)++`）。
- 打印 ∘ 重解析 ∘ 打印 幂等；操作数形态（tag）逐模式对照，复杂操作数不成另一棵树。
- 脱离源码：清掉 string raw 后打印仍从值还原。
- `++/--` 连续 token（`a + ++b`、`a-- - --b`、`++ +a` 等）pretty/compact 均回环。

## 不变项

赋值族（含 for-in/of 头、解构）行为不动；无语言开关；诊断 code/layer 不填不改；
`1++` 纯字面量等一般非法操作数同样保节点（通用保留）。

## 验收与验法

- 验法（可复跑）：`zig build test`；clean build 后 `bun typecheck`、`bun test/parser/run.ts`、
  `bun test test/{parser,codegen,ast,analyzer}`、`bun run test:{sourcemap,runtime}`；
  语料失败清单与 B0 基线逐条 diff；快照 diff 应只含 runner 生成的本 fixture 新增。
- test:analyzer 的三个 differential（`corpus and projects`）在**无 test/projects 语料**
  环境下稳定失败于 `differential.ts:84` 的 stale-KNOWN 断言，其输出逐条列出未消耗的
  KNOWN 条目路径（webpack/node/svelte 项目 + 6 个被语料仓移类的文件）。归属验法：
  同环境（无项目语料）父对照应得同一 3 项；补齐项目语料后应全绿。本项改动不含
  test/analyzer、KNOWN 与语料布局路径（见 diff）。
- 独立复测与性能门禁由 reviewer 执行，结果以其验收为准。

## 后续问题（独立登记，不共修不阻塞）

赋值侧 `(a + b) = v` 在 `preserveParens: false` 下打印成 `a + b = v`（重解析不同树），
pp:true 逐字无恙；归属 `emitAssignTarget` 非法写目标裸打行为（赋值/解构共用路径）。
