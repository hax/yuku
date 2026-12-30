# 仅已确认 JS cover 箭头恢复 rest 尾逗号

- **做什么**：仅在 JavaScript/JSX 的非 async 箭头已经由 parenthesized cover
  确认之后，接受参数列表最后一个 rest 元素后的真实尾逗号。诊断只报一条
  `A rest parameter cannot have a trailing comma`，位置是真实的 comma
  `[comma, comma+1)`，先于任何 body/后继诊断。之后照 650 解析同一源码只删除
  这一个逗号的路径读 body 与后继。TS、TSX、dts 的 rest 尾逗号箭头全部保持
  650 父路径，整个提交都不恢复它们；编译时 dialect 有 `function_body`
  hook 时，本恢复也整体关闭（见下）。
- **为什么**：650 在 rest 后的尾逗号处直接报错，并从 rest 元素起算 span，丢掉
  整条箭头；此处只把已经确认的 JS cover 箭头接回来，且不会因为恢复把尚未
  确定的 TS 类型参数调用或 async 调用重解释成另一种 AST。

## 契约与边界

- **入选**：JS/JSX source 中，括号表达式已经按 cover 解析且 `=>` 紧跟 `)`、
  同一行、body token 不是 `{` 时，才接受最后 rest 后的真实 comma。
  `const f = (...xs,) => xs.length;` 和带默认值/解构/注释的同类形态只报真实
  comma，并继续解析 body 和兄弟声明。
- **JSX 支持**：是。`parser.tree.isTs()` 对 `.js`/`.jsx` 为 false，因此 JSX
  嵌入表达式、JSX 属性值（如 `<X a={(...xs,)=>xs}/>`）与 JSX children 中的
  同类 JS cover 箭头都走同一入口。`<T>` 等 TSX 语法仍因 `isTs()` 为 true
  保持父路径。真实 `.jsx` fixture 覆盖了这一门。
- **父路径**：TS/TSX/dts 的全部 rest 尾逗号箭头（`.yes`、`.maybe`、async、
  泛型、带返回类型、块体、签名/ambient）都不恢复；例如 TSX 的
  `p<import("pkg",{with:{k:(...xs,)=>xs}})>(0)` 仍与 650 一样解析失败，
  诊断保留 `[25,31)` 的 rest span，不产生 `xs` 绑定，也不会成为关系
  二元表达式。JS async 箭头和 async 调用仍保持父路径：async 试读中的
  cover lookahead 有可回卷的 checkpoint，参数默认值、arguments 和内层
  arrow 都不能借恢复改变外层角色；试读退出后、同一 async 箭头被独立确认
 而重新解析的既有 fallback 中，独立的内层 JS cover 箭头才可按同一规则恢复。
  async 调用实参中的尾逗号箭头保持父失败。
- **试读/状态**：parser 实例上只在 JS 可达的 checkpoint owner 保存并恢复一个
  bool：`tryParseArrow`（所有 async 箭头试读，包含其 body 内嵌套函数）、
  async 失败后的 parenthesized cover lookahead，以及 `export default` 的
  `parseContextualDefaultValue` assignment 试读。状态在 scope 退出时用
  `defer` 恢复，不进 AST、公共 API 或 `Checkpoint`，不是计数。会话中失败的
  试读结束后，下一条独立的已确认 JS cover 箭头仍恢复，诊断本身不污染后继。
- **不重读/不改角色**：不在试读中以新增恢复跨过 comma；原有 AST 语法选择、
  非 arrow 括号、block body、newline-before-arrow、opening/comma 错误保持
  650。完整 runner 后的失败集合与 650 一致。
- **只删 comma 的对照**：允许类在两种对照下均等于 650：同长空格替换 comma
  （先去掉候选的一条 comma 诊断后，Program 与所有 UTF-16 span、诊断、
  binding/引用、打印一致）；以及真实删除一个字符后的重解析。`x[]` 等
  body 失败保留 650 的 body 诊断顺序，兄弟声明不被吞。
- **#96 边界**：恢复后的箭头节点仍处于带错误 comma 的树中；`print` 只丢掉
  这一个 comma，重解析不再有 comma 诊断（body 有效时是合法 rest 参数）。
  若 body 失败且 650 父树已无 body 节点、仅剩兄弟/后继（例如
  `const f=(...xs,)=> ;\nlet y;` 的 print 只有 `let y;`），打印也不能保留
  已无节点的 body 错误。这里保证的是**初次 parse 的有序诊断**（真实 comma
  先，随后是 650 的 body/后继诊断）及与“只删 comma 的 650 父版”自身相同
  的 detached/print 行为；不保证所有 body 诊断在重解析后仍存在。这是已知
  [#96](https://github.com/hax/yuku/issues/96) 错误往返边界，不是完整错误
  保留，不声称保留原非法拼写；不改 printer。不要用 `print→reparse` 无
  comma 诊断作为恢复正确性的唯一证据。
- **方言 / 编译时 `function_body` hook**：若编译进 parser 的 dialect 实现
  `function_body`（`comptime dialect.has(.function_body)` 为 true），本恢复
  整体关闭并保持 650 父行为，不按 `{` 之外的 body token 做新猜测。默认
  无 hook 构建的行为与验证见下。

## 最小例

```ts
// 入选的 JS cover 箭头（无 TS 语法的 JS source / JSX 中同样）
const f = (...xs,) => xs.length;

// TS/TSX 不恢复：下面的格式在 TS/TSX 保持 650 父结果
const g = (a, ...xs,) => xs;

// JS async 调用保持父结果；JS async 箭头里的独立内层箭头仅在确认后的既有
// fallback 解析中按同一规则恢复。
async(a, (...xs,) => xs);
const h = async (a) => (...xs,) => xs;
```

`const f=(...xs,)=>x[];` 的诊断顺序是 comma
`[14,15)`，再接 `Expected an expression, but found ']'` `[20,21)`；只删 comma
的 650 对照保留相同 body 错误。`print` 会省略掉了的 comma（#96）。

## 本轮重放验证（正式 67f3）

- 唯一父 `67f3a83fbdadf82d955a822ecb417e89ea354ae8`；旧 5b1 的当前源码切片正常
  回放，构建/测试只跑短定向，不声称重跑旧全量。`dialect.has(.function_body)`
  guard、`in_speculative_parse` 的非试读限定、无重读、仅 JS/JSX 非 async 已确认
  cover、先报真实 comma 等条件保持旧代码原样（未改 hook/无重读判断）。
- 当前 runner `--update-snapshots`：**351/351**，TS **150/150**、JS **93/93**、
  JSX **12/12**；旧 rest-comma fixtures/snapshots 由当前 runner 重生。
- `bun test test/analyzer/rest-arrow-comma.test.ts`：**15 pass / 229 expects**
  （原 13 条 + 本轮 2 条）。
- `bun test test/parser/native.test.ts -t 'rest-comma heritage argument'`：
  **1 pass / 1 skip / 20 expects**。
- 本轮新增观察点：
  - TS/TSX 的 `interface I extends makeBase((...xs,)=>xs) {}` 已真正递归到
    A′ heritage call；带逗号仍保持正式 67f3 的旧 rest span `[30,36)`、无
    interface、后继 enum `#p` 仍保留；不带逗号是合法新继承（heritage 2499），
    `xs:function`、`after:module`、引用 makeBase/xs 保留，后继 enum 仍在。
    两种源码在正式 67f3 与候选上的 program/diagnostics/print/bindings/references
    全方面相等（6 checks，见 `<local-review-artifact>`）。
  - JS/JSX `class C extends makeBase((...xs,)=>xs) {}` 恢复：只报 comma `[31,32)`，
    class C、xs 绑定与 after 后继都在，且与逗号位同长空格的删逗号 oracle 的
    Program/bindings/references/print 相同；箭头体 `x[]` 或 class body `m( }`
    的其它错误保留并命中原 comma 之后的诊断，后继 after 仍可解析。
- `zig build test` exit 0；正常 `zig build package` + JS build exit 0；
  `bun run typecheck` exit 0；`zig fmt --check` 通过。未跑全量/性能基准。
  （旧 5b1 的独立 hook 编译验证未重跑；当前源码里该 guard 与旧候选相同。）

## 父提交

`67f3a83fbdadf82d955a822ecb417e89ea354ae8`（从旧已验 5b1
`5b1c39ce6991f6fc27867336b639bbec3d3ea22d` 正常重放；旧父
`650322082494b0b691da2e7702b5c487a61151f2`）。
