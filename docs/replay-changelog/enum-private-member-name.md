# 枚举成员名保留私有键

- **做什么**：`enum E { #x = 1, y = 2 }` 的直接私有成员名保为 `TSEnumMember.id` 的
  `PrivateIdentifier`（`name` 不含 `#`，打印加回 `#`），保住两个成员、初值和后续
  内容；同时报 TS18024 `An enum member cannot be named with a private identifier.`。
  公开 `TSEnumMemberName` 和 wire schema 接受这一恢复形状。
- **为什么**：旧实现把 `#x` 当普通非法枚举成员，报 `Expected an enum member` 并丢
  掉成员/枚举体；它既不是普通局部绑定，也不是可用的类私有成员，而是应保真的
  恢复键。
- **边界**：只处理裸、未转义的直接 `#x` 冷路径；转义私名未裁，保持父级 generic
  failure。`enum E { [#x] = 1 }` 的 computed 源路径和诊断不扩大；私有成员不建普通
  符号，不进入 bindings/references，不改变类私有引用、普通 enum 热路或 JS enum
  可达性。不引入旧 with-body checker 状态或级联消音；`reanalyze` 不重跑 parser，
  不凭编辑 AST 新造 TS18024。
- **表示与生成物**：`TSEnumMember.id` 的 schema 接受集合增加 `private_identifier`，
  公开 `TSEnumMemberName` 增加 `PrivateIdentifier`；`npm/yuku/core/encode.js` 的
  `_TSEnumMember` mask 由 schema 生成（预期为 `MASK_45_33_40_43`），decoder/walk/
  TAGS/WORDS 不变。指南 `docs/content/javascript/parse.smd` 与 `docs:llms` 同步。
- **验收**：parse/print/reparse、真正 detached `structuredClone` 编辑（普通 enum
  的 id 改为 `PrivateIdentifier{name:"x"}` 后 print 得 `#x`）、native/WASM
  `agrees`、binder 无 `#x`/`x` ghost 且 `E`/`y` 保留、Zig 层 TS18024 数值 code。
