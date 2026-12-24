# 绑定位私有名保留 `#`

- **做什么**：变量声明、解构绑定值、已确定的函数/方法形参、函数声明名、具名/命名空间
  import 本地别名把源码中的 `#x` 保留为普通 `binding_identifier` 的名字 `"#x"`，
  仍报告该位置的私有名诊断（变量 TS18029、形参 TS18009、其余 TS18016）。
- **为什么**：旧实现把部分直接 `parseBindingIdentifier` 调用点静默剥成 `x`，其余
  位置直接丢声明或整个参数列表；含 `#` 的名字应与普通 `x` 分开，而不是变成类私有成员。
- **边界**：不改 `parseBindingIdentifier` 的公共调用面；变量入口仍沿用原声明识别
  （裸 `let #x` 不恢复）；箭头/试读括号形参、函数表达式名、类声明名、default import、
  TS 类型位置的声明名/形参、`{#x: local}` 私有键、标签和对象/接口/枚举键保持父行为。
  `#\u0078` 等转义私名不在本笔恢复范围。
- **表示与消费**：节点仍是 `binding_identifier`（`Identifier.name` 字符串可含 `#`），
  wire/schema/public type 不变；binder 建普通 `#x` 符号，不与 `x` 或类私有 `#x` 合并；
  打印、detached print、reanalyze 保留。`#352` 的 type-query 私有名和编辑 AST 接受
  范围不变；普通 `type T = A.#x` 源码仍无效。
