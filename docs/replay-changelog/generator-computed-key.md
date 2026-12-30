# TS 无修饰 generator 的计算键：丢掉非法类型注解，保住方法

- **做什么**：仅 TS/TSX 类中无装饰器、无其它修饰的普通 generator 方法
  `*[x: string](a: number): Iterable<number> { yield a; yield x; }`：
  它是一个 computed generator method，只是计算键里的 `: string` 位置不对。
  保留整个 `MethodDefinition`（`computed: true`、`value.generator: true`、
  正常参数/返回类型/函数体及 `yield`），key 是 `x` 的真实
  `IdentifierReference`；只移除冒号后的 `string` 类型。后继 `tail` 仍属类，
  `after` 仍属外层函数作用域。等价转义（`\u0078` 与非转义 `x`）由普通绑定
  解析合法解码后转成 reference，不按转义作分支。
- **诊断**：在真实冒号上报告 `A computed property name cannot have a type
  annotation`（span 只覆盖冒号）。原 index-signature 解释产生的
  `Index signatures only accept ...` 与 `An index signature must have ...`
  两条属于被放弃的解释，只有本次恢复确证时才换掉它们；句法错误、
  lexical 错误、类型内非致命诊断和待发 cover 状态都先保留并拒绝恢复。
- **路径**：只对 plain generator（decorator 为空，且除 `generator` 外所有
  modifier 均为默认）走这个候选。先照 650 的
  `parseIndexSignatureElement` / `ts.parseIndexSignature` 尝试原解释：
  - 原解释成功，例如 `*[x: string]: number;`，原样返回原来的
    `TSIndexSignature` 与诊断（类、tail、已有 `x` 绑定都不变）；
  - 仅当 `parseIndexSignature` 在真实消费 `]` 后因缺 value-type colon
    失败、游标正在方法头 `(`/`<`、期间只多出上述两条诊断、`parser.state`
    未变时，才回退该次尝试产生的 nodes/extras/state，保留 lexer 位置、
    comments、tokens 与诊断。该失败点局部回传已解析 `BindingIdentifier`
    的解码 name、原标识符 span 和真实冒号位置（不扫 type 子树）；按这些值
    创建真实 `IdentifierReference` key 后，在同一正常路径继续解析
    parameters/return type/body。
  - 其它失败（缺 `]`、缺类型、类型里多出诊断/lexical/cover 状态，或 key 在
    `BindingIdentifier` 位置就被上下文拒绝）都不恢复，原失败留在原处。
    `this`/`super`、`x.y` 等非本切片名（尤其 generator 里的 `yield`、
    async/module 里的 `await`）不猜 tag，交回 650 父路径。
- **编译期门**：如果构建时编入了 dialect 的 `expression` 或 `operator` hook，
  不进入本恢复，直接走 650 原 index-signature 分支（不试读/重放 hook；即使
  运行时 `options.dialect` 为 false，只要 hook 编入也如此）。普通计算名入口可能
  被 hook 解成非 Identifier 节点，不能在此手造 key。因此“只删 `:T` 后与普通
  computed expression 相同”的 oracle 只适用于恢复实际启用的路径（无此两类
  hook 且以下条件全部成立）；有 hook 的原文必须与该配置下 650 父的原文完全
  相同。
- **depth**：普通单标识符 computed name 的 `parseAssignment` 会经过
  `parseExpressionFrom` 的一次 `descend` 深度门；本路径在尝试恢复前已经实际解析成功完整 `:T`，
  类型本身至少通过同一边界的深度门（含 `parsePrimaryType`），不是不花深度即
  造 leaf。低 `max_depth` 下先被类型解析挡住、保持 650 原文失败；Zig 测试
  遍历无前缀/嵌套类型并断言：只要发生恢复，只删 `:T` 的 `*[x]` oracle 在同
  depth 必成功。未额外盲加 `descend`；`max_depth=1` 时 annotated 的
  `NestedTooDeeply` 锚在类型（与650原文同），oracle 锚在 key。
- **池与不可达节点**：unreachable 的 type nodes/extras 不留在树里：成功前把
  `nodes`/`extras`/`ParserState` 收回到成员起点，序列化 node/extra 数与同长
  空白对照完全一致，也无 refs/绑定。string pool 是另一类内部缓存：650 的
  `Checkpoint`/rewind 从不回退 `tree.strings.extra`/dedup（有既有未引用池
  字节实例），所以 4fc60 的 pool-length 准入已去掉；不截断池、不改 dedup。
  临时解出的 key/type string 继续保持有效 `ast.String` offset，断言语义只看
  nodes/extras/可见 AST、bindings/references、tokens/comments 和真实
  roundtrip，不要求未引用 pool 字节与空白 oracle 相等。
- **不越界**：合法 index signature（无 `*`）、合法 computed generator
  `*[x]()`、条件表达式/对象字面量/箭头参数中的冒号、static/async/装饰器
  generator、`this`/`super.x`/`x.y`/`x+y`/字面量 key 与 JS/JSX 都不走恢复。
  失败形态 `*[x: string(): ...`、`*[x: string[]() ...` 等保持父失败，不把
  内层 `]` 当外层；`*[x, y: T]` 等也不恢复。
- **表示/接口**：不改公开 AST、wire schema、printer 或 binder。仅新增一个
  Parser 内部一次性失败事实槽（缺值冒号时局部回传 name/span/colon），不改变
  `parseIndexSignature` 的参数/返回 ABI。最终 key 是 `IdentifierReference`；
  `x` 不是新绑定，`yield x` 按方法体正常作用域解析。

## 验法

新增 `test/analyzer/generator-computed-key.test.ts`（MethodDefinition 形状、
key/body x 的外层绑定、无 type 引用、序列化 node/extra 数与空白对照一致、
原始 token、comment 保留、父路径负控、TSX、detached print/edit/reparse；并覆盖
无前缀/同值预热/异值预热/未转义同值四种 pool 前缀、转义 key 与后续同值字符串
复用）。
新增 `test/parser/misc/ts/generator-computed-key.ts`、`...-tsx.tsx` 与
`test/parser/misc/js/generator-computed-key.js` fixture，由原 runner 生成
旧 650 时 snapshot：TS 148/148、JS 93/93（reviewer 核对的 distinct case 数是
192，早先口头说的 193 是行数计数误差）。本次 67f3 重放后原 runner 重生为
351/351，TS 151/151、JS 93/93、JSX 11/11。

## 当前 67f3 重放与 A′ heritage owner 组合

- 唯一父 `67f3a83fbdadf82d955a822ecb417e89ea354ae8`；旧已验切片
  `e5c6f5bd2e3969a21a35a53a2875416dedf07bf9` 正常回放，未带 889f/85ba、
  冷路实验或 G2。源码仍只改 parser.zig/class.zig/ts/types.zig 的原切片；
  `comptime dialect.has(.expression) or dialect.has(.operator)` hook 排除、
  depth/无越界条件与旧候选相同。
- 当前 A′ 允许 `class C implements makeBase()` 进入类体后，新增
  `test/analyzer/generator-computed-key.test.ts` 场景：
  `function outer() { class C implements makeBase() { *[x: string]() { yield x; }
  tail = 2; } let after = 3; } enum E { #p = 1 } const afterEnum = 4;`。
  TS 与 TSX 都保留外层 FunctionDeclaration、类 C、generator MethodDefinition
  与 tail、函数内 after、顶层 enum/afterEnum。诊断顺序为既有继承 2500、
  computed-name 注解诊断、enum 18024；x 不是新 binding（两处 x 为 free
  references），makeBase 为 heritage reference。tail/after 不被吞。
- “只删非法注解” oracle：把 `: string` 换成同长空格或真正删掉后，与 67f3 formal
  对照 Program、bindings/references、print、node/extra 计数一致（仅少一条
  annotation 诊断）。当前候选与 pristine67f3 的 12 项比较全部通过，日志
  `<local-review-artifact>`。
- 新增同场景 fixture `test/parser/misc/ts/generator-computed-key-heritage.ts`
  （runner 生成 snapshot）及 Native+Wasm 专用 parity case。完整旧
  `test/analyzer/generator-computed-key.test.ts` 为 **7 pass / 194 expects**
  （原 6 条 + 本轮 1 条），Native+Wasm targeted **1 pass / 1 skip / 5 expects**；
  原 runner **351/351**（TS 151/151、JS 93/93、JSX 11/11）。`zig build test`、
  正常 package/JS build、typecheck、fmt check 通过。未跑 full/性能基准。
