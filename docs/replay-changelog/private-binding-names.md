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

## 正式 67f3 重放（第 106 轮）

- 唯一父 `67f3a83fbdadf82d955a822ecb417e89ea354ae8`；旧已验 713bffa0 的直接绑定
  v4 原切片单父回放，无对外名 2601、解构或参数切片，无 analyzer 源码改动。
- 3 个冲突文件为 `symbol.zig`、`print.test.ts` 和 TS runner results：保留当前
  67f3 测试/快照后追加旧 v4 测试，结果由真实 runner 重生；`functions.zig`、
  `literals.zig` 自动合并保留当前 arrow/private-label 路径。
- 新增同源实测：`import {p as #local}`、`const #x`、普通 `x`、
  `interface I extends factory(x) {}`、`enum E { #x = 1 }`、
  `class C { #x = 1; }`、`const keep = x;`。候选保 `#local` named import 事实
  （name p / specifier m，local 指向 `#local` binding），`#x` 与 `x` 是不同
  bindings；refs 为 factory=free、heritage 参数 x=free、keep 的值 x 指向普通
  x。该具体输入的 heritage x 在 pristine 67f3 也未绑定；不把它泛化成所有
  heritage 情况。其余 refs 名称/span/binding 名称/写标记逐项与 67f3 formal 相同
  （新增 `#local`/`#x` 绑定导致数值 id 平移，不改变引用目标语义）。
- 旧 let/ambient/escaped/declaration/import 等排除仍在
  `private-binding-names.test.ts` 通过。旧 standalone low-depth probe 临时编入
  Zig test 后恢复入口：90 行 ROW 与旧 v4 已验 candidate 日志逐行相同，OOM 行也
  相同，`zig build test` 91 tests pass；未修改提交内容。
- 当前 runner 真实重生 **349/349**（TS 150/150、JS 92/92、JSX 11/11）。
  `bun test test/analyzer/private-binding-names.test.ts` **11 pass / 77 expects**；
  Native+Wasm targeted **2 pass / 1 skip / 76 expects**；print target 1 pass。
  `zig build test`、normal package/JS build、typecheck、fmt check 通过。
  未跑 full/性能基准。
- 混合源与 pristine67 对照 **8 checks all pass**：
  `<local-review-artifact>`。
