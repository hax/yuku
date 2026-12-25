# TS interface 私有成员键恢复（无前缀）

- **做什么**：仅 TS `interface` 的普通 property/method signature 直接未转义私名键：
  `interface I { #p: number; #m<T>(x: T): T; x: number; }` 保住
  `PrivateIdentifier` 键、完整签名、后继成员和接口体；打印保裸 `#`。键不建普通
  绑定，类型参数/参数/其它成员的既有绑定不变。
- **诊断**：只从 interface signature 的私名键冷入口携带一个本地 `private_key`
  事实，到成员/分隔符收束后报 TS18016
  （`Private identifiers are not allowed outside class bodies`）：property 锚 key，
  method 锚完整成员（含末尾 `;`/`,`）。不为每个正常 interface member 检查全节点，
  不引入全局状态；原有其它诊断顺序保留。
- **边界**：整个 `readonly` + private 入口保持父失败（包括未转义的 `readonly #p`、
  `readonly #m` 和转义负控），不修改父 `canFollowReadonlyModifier`，不加公开修饰符
  字段；get/set accessor 本切片也不恢复。type literal、object literal key/method/
  getter、destructuring binding key、assignment cover、enum、class 均保持父行为；
  computed `[#x]` 表达式键、合法 class private、quoted string key 保持基线。
- **表示**：PropertyKey 公开类型已含 PrivateIdentifier；schema/encoder 无需改动。
  原生/WASM、detached print、edited wire/reanalyze、重解析及无新绑定均验收。

- **已知缺口（#96）**：`interface I { #m<T(): void; y: number }` 初次 parse 保
  interface、后继 `y` 与两条原始诊断（`Expected '>' to close the type parameter
  list, but found '('`，随后 TS18016）；但 print 会丢 `<T`，reparse 只剩
  TS18016。父普通 `interface I { m<T(): void; y: number }` 同病（print 丢
  `<T`，reparse 少 expected `>`）。本切片不伪造完整 `<T>`、不改 binder/schema；
  这不是完整错误往返。跟踪 [hax/yuku#96](https://github.com/hax/yuku/issues/96)。
