# 普通非法参数修饰符保序恢复（非箭头参数）

- **做什么**：非构造器的 TypeScript 函数、方法、签名（`formal_parameters`、
  `unique_formal_parameters`、`signature`）普通 binding 参数，如果开头写了
  非法参数属性修饰符（`public` / `private` / `protected` / `readonly` /
  `override`），解析仍保留函数、参数 pattern、类型/默认值，并在参数 pattern
  上给出按源码顺序的 `recoveryModifiers` records（含重复）：
  `{ name, start, end, comments? }`，span 是真实 token 坐标。它不生成
  `TSParameterProperty`，不赋予参数属性或类成员语义；合法参数、合法构造器
  参数属性和把修饰符词当名字的输入没有该字段。
- **为什么**：旧线只报错并把修饰符从树里丢掉，detached 打印会抹掉写过的词；
  直接复用 `TSParameterProperty` 会赋予字段语义且装不下 destructuring/rest。
  这里用只在错误路径出现的 `recovery_parameter` wrapper（`pattern` +
  `identifier_name` modifiers）保留真实 span；JS decoder 解包 wrapper 并挂
  records，public ESTree 不出现新节点类型。合法 AST/wire 不增加字段或新 tag
  编号；新 tag 追加在 NodeData union 末尾。

## 契约与边界

- 只对非构造器、`kind != .arrow_formal_parameters` 的形参列表启用 recovery；
  箭头头（普通/async/泛型/async 泛型/嵌套）全部保持父行为，包括 TSX
  `<T,>(private x: T) => <X/>`；不改箭头分类器，不因试读入口改变范围。
- 仅普通 binding 参数：`this` 是 TS 特殊参数，不扩公开类型或 wrapper 覆盖它；
  修饰符 run 后遇到 `.this` 时回到父 parser 原 token 重解析，合法 `this: T`
  不变；spread 后 `.this` 同样在入口拒绝。解析在 wrapper 建立前失败（例如
  `private ...` 无 binding）在入口前回退父解析，不静默丢词；有效 rest recovery
  保留。已读成的 binding 即使随后类型注解/default 解析失败也保留（不伪造类型；
  `= )` 复用现有零宽 missing-expression + AssignmentPattern 保 `=`）；残缺后缀
  不承诺逐字往返，detached 打印仍因非法修饰符报错。解析入口后失败不跨递归回卷。
- 普通合法参数不新增 token 预扫、list 或 checkpoint；只有已识别 modifier 前缀
  的 cold path 才在局部 const 作用域取 checkpoint/读一次 run，读完按
  spread/普通参数分发；进入参数入口后不保留 checkpoint。
- 诊断沿用旧线文案，span 从 param_start（decorator 或首个 modifier）到参数尾；
  只有 plain binding identifier/其 assignment pattern 且无 decorators 填
  code 2369，rest/destructure/decorator 输入填 code 0，不冒充完整 tsc 匹配。
- 注释/打印：decorators 先于 modifiers 再 pattern；modifier 间注释由真实
  modifier 节点承载，wrapper leading/trailing 注释按位置转移，不丢不复制；
  pretty/compact/minify 的 token 分隔保持；detached `print(program)` 保序，
  source map 首个 modifier 锚点是真实 token（不要求每 modifier 独立 segment）。
- 类型只在 `FunctionParameter` 的参数上下文增加 `ParameterPattern =
  (BindingPattern | RestElement) & RecoveryModifiers`；普通变量名/Identifier
  不暴露字段；binder 只绑定真实参数名，不建成员。
- 公开 `recoveryModifiers` 只出现在恢复参数的 pattern 上；合法节点没有该 own
  property；`TSParameterProperty` 合法路径不变。

## 最小例

```ts
function f(private x: number) {}                 // recovery: ["private"]
function g(public readonly { a }: { a: number }) {} // ObjectPattern records
function h(readonly ...rest: number[]) {}        // RestElement record
class C { constructor(private x: number) {} }    // 合法 TSParameterProperty 不变
function t(private this: T) {}                   // this：父解析诊断，无 wrapper
const a = <T>(private x: T) => x;                // 箭头头：父行为，不 recovery
```

## 验法（稳定事实）

- 原 runner 自生成：`bun test/parser/run.ts --update-snapshots` 生成
  `recovery-parameter-modifiers{,-arrows}` fixtures 的 snapshots 与 results；
  不手改 snapshot。
- `bun test/parser/run.ts`、`bun test test/parser`、native/wasm tests
  （含 TSX 与 preserveParens 两档）、`bun test test/codegen/comments.test.ts`
  `test/codegen/minify.test.ts`、analyzer reanalyze、AST tests、`bun run typecheck`。
- 父对照：`this`/早退 120 组合 0 mismatch；箭头 18 输入 × ts/tsx ×
  preserveParens 两档 0 mismatch；合法形状/合法 codec 与 bfb1 baseline 逐字一致。
  见 `<local-review-artifact>` 与 r3 日志。
- 合法参数热点微基准无明确衰退；未跑全量 benchmark。独立复测由 reviewer 执行。

## 父提交

`bfb1e119bc414f4a8cdbd18b58a0147bee5f4b30`。

## 67f3 重放（当前候选）

- 唯一父 `67f3a83fbdadf82d955a822ecb417e89ea354ae8`；旧已验 a794fa8f（G1+R5）
  原切片回放。没有 post-name/8c30、G2、其他候选变体。
- 回放冲突集中在 functions.zig / ts/types.zig 与 docs、native test、runner
  results。保留 67f3 的 arrow-only missing-type/default 路径与
  `parseFormalParameter(..., kind)`；G1 仍由
  `allow_recovery = is_ts && !allow_parameter_properties &&
  kind != .arrow_formal_parameters` 严格限非箭头、非构造器。G1 类型失败保
  pattern 的 `parsePatternTypeAnnotationMaybe` 是独立小 wrapper，未改
  `parseArrowPatternTypeAnnotation` / `parsePatternTypeAnnotationWith`。
- 合并保留 67f3 的 enum-private-key 正式变更：`TSEnumMemberName` 仍含
  `PrivateIdentifier`，schema enum id 仍含 `private_identifier`，generated
  encode 的 mask 仍包含 43；`zig build package` 和 JS build 重新生成，
  `bun run docs:llms` 重新生成 docs assets，`bun test/parser/run.ts
  --update-snapshots` 真实重生 runner 结果。
- 新最小组合测试在 `test/analyzer/reanalyze.test.ts`：普通 function 的
  `public value: number` 保留 recoveryModifiers（有序 public）、类型与 value
  绑定且仍为 Identifier；同源内嵌箭头 `(a:)` 缺类型与 `(b: number = )` 缺默认
  占位、后继 `enum E { #p = 1 }`、after 均保留。对只删单个 public 的当前父
  oracle：同长空格下 Program 去掉 recoveryModifiers 后全等、仅多第一条
  recovery 诊断，其余诊断/绑定/引用不洗；真删下仅按允许的 span 归一。没有
  public/p 假绑定。组合已加入 Native+Wasm 源列表和新 runner fixture。
- 短验：真实 runner **352/352**（TS 152/152、JS 92/92、JSX 11/11、comments
  62/62）；reanalyze **8 pass / 49 expects**；Native+Wasm targeted
  (arrow missing defaults/types + G1) **3 pass / 1 skip / 94 expects**；此前
  另跑 heritage Native 1 pass。codegen selected（print/comments/minify）
  **119 pass / 1283 expects**；`zig build test`、正常 package/JS build、
  typecheck、fmt check 通过。未跑 full/性能基准。
- 对 pristine 67f3 的只删 public 对照：**14 checks all pass**
  （`<local-review-artifact>`）。
