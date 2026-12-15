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

**已知限制**：yuku 目前**没有**独立的强制 strict 开关。`ast.SourceType` 只有 `script` / `module` / `commonjs` 三档，要严格只能走 `sourceType: "module"`（会连带改模块语义：顶层 `import`/`export` 合法、顶层 `return` 非法、顶层 `await`），或者在源码里加 `"use strict"` 指令。要不要补一个独立的开关是另一个决定。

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

## 镜像到 maat

maat 侧的 `DIVERGENCES.md` 是跨项目口径的权威登记。本文件是 yuku fork 侧的记录；上面两条需要由 owner 决定是否镜像进 maat 的 `DIVERGENCES.md`（yuku 侧调度不改 maat 的任何文件）。
