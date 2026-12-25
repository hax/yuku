# TS interface 私有成员键恢复

- **做什么**：仅 TS `interface` 的普通 property/method signature 直接未转义私名键：
  `interface I { #p: number; #m<T>(x: T): T; x: number; }` 保住
  `PrivateIdentifier` 键、完整签名、后继成员和接口体；打印保裸 `#`。键不建普通
  绑定，类型参数/参数/其它成员的既有绑定不变。可包含 `readonly` 前缀
  （`readonly #p` 属性仍保 readonly；`readonly #m` 方法保留既有 readonly 诊断并
  丢该无效前缀）。
- **诊断**：直接成员建成且是 property/method 后由该 interface parser owner 报
  TS18016（`Private identifiers are not allowed outside class bodies`）：property
  锚 key；method 锚完整成员（含 `readonly` 前缀与末尾 `;`/`,` 分隔符）。保留
  原有其它诊断顺序（例如 readonly 诊断仍先于该成员的 18016）。get/set accessor
  本切片不恢复，避免 tsc 不报 18016 的 accessor 被洗成零诊断；`readonly #g`
  若仍是普通 method 签名则按 method 处理，不改变 get/set 判定。
- **边界**：type literal（type alias 内 `{ #p: ... }`）、object literal key/
  method/getter、destructuring binding key、assignment cover、enum、class 全部
  保持父行为；computed `[#x]` 表达式键、合法 class private 和 quoted string
  键保持基线。未改 `parsePropertyKey` 的 class-only 私名接受规则以外位置，仅
  新增 interface-signature owner 局部特化；合法普通 key 不预扫描。
- **表示**：PropertyKey 公开类型已含 PrivateIdentifier；schema/encoder 无需
  改动。原生/WASM、detached print、edited wire/reanalyze、重解析及无新绑定均验收。
