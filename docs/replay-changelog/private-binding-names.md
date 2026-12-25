# 直接绑定入口的私有名保留 `#`

- **做什么**：`const`/`var` 的直接绑定名、函数声明名、具名 import 的 `as` 本地别名和
  命名空间 import 本地别名，把源码 `#x` 保留为普通 `binding_identifier` 的名字
  `"#x"`；分别报告变量 TS18029、其余 TS18016。名字与普通 `x` 及类私有 `#x` 分开。
- **为什么**：旧实现会把部分直接 `parseBindingIdentifier` 调用静默剥成 `x`，其他
  入口直接丢声明或参数列表；含 `#` 的绑定名应保留下来，而不是变成类私有成员。
- **本轮切片**：变量入口只做**非 ambient** 的 `const`/`var` 直接绑定名；`.d.ts`
  以及 `declare const`/`declare var`、`declare module` 内的 `for (const #x ...)`
  等 ambient 变量声明保持父行为（`parser.ts_context.ambient` 判真实作用域，
  不只看 declarator context）。函数声明名、具名/命名空间 import 本地别名按各自
  既定角色：它们在 `.d.ts`、`declare function`、`declare module` 内仍恢复 `#`，
  不套变量 ambient 白名单。解构绑定值、普通/箭头/试读形参、TS signature/type
  位置、类声明名、函数表达式名、default import、私有键、标签、转义私名
  （`#\u0078`、`#x\u0079` 等），以及 `let`（含逗号列表/for-list/export）保持
  父行为。未改 `parseBindingPattern`、`parseFormalParameters`、
  `expressionToPattern` 或诊断数组；不使用按消息删除诊断。
- **表示与消费**：节点仍是 `binding_identifier`（`Identifier.name` 字符串可含 `#`），
  wire/schema/public type 不变；binder 建普通 `#x` 符号，打印、detached print、
  reanalyze 保留。`#352` 的 type-query 私有名和编辑 AST 接受范围不变；普通
  `type T = A.#x` 源码仍无效。
