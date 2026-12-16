# 有意差异（yuku 与 tsc）

这份台账登记 yuku 与 tsc 之间**已经判档为有意保留**的可观察差异。每条给适用模式、最小例、两侧行为与理由。

只登记判过档的差异。尚未判档的、或者已确认是缺陷的（要修不要登记），一律走 GitHub Issues。

## tsc 7 的 alwaysStrict：yuku 按文件实际模式读

**适用模式**：默认（tsc 兼容）与 `--sound` 都一样。这不是 sound 语义与兼容语义的差别，是 tsc 7 自己改了行为。

**最小例**

```ts
function f(let) { }
```

**两侧行为**（tsc 7.1.1-rc）

```
tsc --noEmit --strict --target esnext --ignoreConfig
  (1,12): error TS1212: Identifier expected. 'let' is a reserved word in strict mode.

tsc --alwaysStrict false
  error TS5108: Option 'alwaysStrict=false' has been removed. Please remove it from your configuration.
```

yuku 同一个文件：

| `sourceType` | yuku |
|---|---|
| `"script"` | 零诊断 |
| `"module"` | `Identifier expected. 'let' is a reserved word in strict mode.`（TS1212，同位置） |

**理由**

tsc 7 把 alwaysStrict 变成不可关，脚本也按严格模式读。yuku 按文件实际模式读：`src/parser/semantic/scope.zig:151` 只有 `tree.source_type == .module` 才建 strict 根作用域，此外只有 `"use strict"` 指令（`scope.zig:183`）与 class 体（`scope.zig:246`、`syntax/class.zig:63`）会打开严格模式。脚本按 sloppy 读是语言正确行为。

**判档**：owner，2026-12-15 —— **不跟随**。

**量级**：`ts/pass` 的 8541 个文件里有 91 个在 script 模式沉默、module 模式报（`arguments` 作绑定名 77、`delete` 调标识符 34、`await` 保留字 20、严格保留字 TS1212/TS1213 族 30 余）。

**强制严格读一份脚本**：`strict` 选项（JS 的 `strict`，Zig 的 `parser.Options.strict`）在 program prologue 注入一条 `"use strict"`，module 下 no-op，prologue 已有该指令则不重复；默认 `false`，上面的默认行为差异因此仍在。它不改 `ast.SourceType` 的三档，也不改模块语义。

## 恢复形态：赋值目标带类型断言时 yuku 合成一条语句

**适用模式**：默认与 `--sound` 都一样。

**最小例**

```ts
foo as any = 10;
```

```ts
<string>foo = '100';
```

**两侧行为**（tsc 7.1.1-rc）

```
foo as any = 10;
  (1,12): error TS1005: ';' expected.
  emit: foo;
        10;

<string>foo = '100';
  (1,13): error TS1005: ';' expected.
  emit: foo;
        '100';
```

yuku 两条都是**一条**诊断（`';' expected.`，位置相同），AST 是**一条** `ExpressionStatement`，里面一个 `AssignmentExpression`，`left` 分别是 `TSAsExpression` 与 `TSTypeAssertion`。

**理由**

诊断码、消息、位置两侧一致，节点一个没丢，差别只在语句切分：tsc 在断言之后断开成两条语句，yuku 合成一条赋值。yuku 的形态自洽，合成出的 `AssignmentExpression` 保留了两侧的全部信息。

**判档**：owner，2026-12-15 —— **认为 yuku 合理，登记为有意差异**。

## 语义层深度预算超限：仅在非 parser 产出的树或超出语义安全范围时出现

**适用模式**：默认（tsc 兼容）与 `--sound` 都一样。

**原误报例（已校准）**（默认 `parser.Options.max_depth = 256`）

```ts
const o = { get x() { try { try { /* …共 128 层… */ throw 1; } catch (e) { throw 2; } } } };
```

精确构造：`"const o = { get x() { " + "try { ".repeat(128) + "throw 1;" + " } catch (e) { throw 2; }".repeat(128) + " } };\n"`

**两侧行为**（tsc 7.1.1-rc）

```
tsc --noEmit --strict --target esnext --ignoreConfig
  （无输出，exit 0）
```

yuku 同一个文件现在也是零诊断；默认配置下，parser 在 `max_depth = 256` 下能解析的输入不再触发语义深度受限。

**何时仍可能出现**（两侧行为）

只在以下两种情况，yuku 会发一条码 0 的自有诊断：

- 输入不是 parser 产出的树（transfer / reanalyze 等）：树里的 AST 深度不受所带 `max_depth` 约束。例如把 520 层 try getter 的树按默认 `max_depth = 256` 分析，语义预算为 `min(4×256, 32768) = 1024`，第 1025 层给出：

```
code:    0
span:    16..17（`get x` 的 `x`）
message: Semantic analysis is limited: the getter body at nesting depth 1025 exceeds the maximum depth of 1024.
```

- 调用方把 `parser.Options.max_depth` 调到超出语义层安全范围（校准预算以 32768 封顶，更深 AST 仍会受限）时，parser 放行的更深树也可能触发同一条诊断。

**理由**

语义层扫描按 **AST 层数**计数，而 parser 的 `max_depth` 只数解析器自己递归下潜的层数（`parser.zig` 的 `descend`）——`try` 每层在 AST 里展开成 `try_statement` 加块包装、解构默认值与 rest 也会在表达式节点之上多出图案层，最坏约为 parser 递归层数的 2 倍。预算因此按 `min(Tree.max_depth × 4, 32768)` 校准：默认 256 得 1024，而实测 parser 默认 256 下可解析树的最大语义深度约为 505（252 层 try）与 254（253 层解构），故默认配置下任何 parser 能解析的输入都绝不触发；4 倍余量覆盖到 `max_depth = 8192`，32768 的绝对上限在最坏 2 倍展开下覆盖到 `max_depth = 16384`，超过这个安全范围才可能受限。

到限时的出口仍按 owner 定的原则：**可以有限制，但不能静默失败，超限就报错**——发一条码 0 的自有诊断（不造 tsc 码），而不是把「预算超限」当成「这里没问题」。同样的出口用在 `checkBindingInitializers`（深解构签名）与 getter 的三条扫描（`foldGetterBody`）。

**判档**：owner，2026-12-16 —— **可以有限制，不能静默失败，超过限制就报错**；校准后仅在非 parser 产出的树或调用方把预算调出语义层安全范围时可能出现。

**备注**

- 码 0 是 yuku 自有诊断的既有惯例（`checker.zig` 的 `Details.code`：没有 tsc 编号的自有诊断留 0）。maat 侧如果按码过滤，码 0 的语义诊断要留意。
- 语义层已改显式栈：`max_depth = 10000` 下 5000 层解构 / switch / try 不爆栈。**但 parser 自身是递归下降**，实测 ReleaseFast 5000 层嵌套 `if` 块、Debug 约 1000–2000 层会在进入语义层之前栈溢出——调高 `max_depth` 的调用方要自己实测目标层数下的栈行为。

## 镜像到 maat

maat 侧的 `DIVERGENCES.md` 是跨项目口径的权威登记。本文件是 yuku fork 侧的记录；上面两条需要由 owner 决定是否镜像进 maat 的 `DIVERGENCES.md`（yuku 侧调度不改 maat 的任何文件）。
