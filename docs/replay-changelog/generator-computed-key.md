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
snapshot：TS 148/148、JS 93/93，failure set 与 650 相同。
