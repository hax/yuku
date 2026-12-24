# 数字后紧接标识符的通用 token 边界

- **做什么**：TypeScript（TS/TSX/d.ts）里，成功读完的数字字面量后面紧接标识符
  起始时，数字先作为完整 token 交出，后缀由下一次正常扫描读成自己的
  identifier/keyword token。十进制后缀（含小数、指数、bigint）在**整段后缀**
  上报 TS1351；`0x10k`、`01z` 等进制/遗留八进制不报 TS1351，由 parser 按原有
  通用边界报缺分隔符。不仿 tsc 在数字逻辑插分号，不搬旧线 `atNumericSuffix`
  抑制网，也不改 JS/JSX。
- **为什么**：`scanNumber` 在数字读完后看到标识符起始就返回
  `IdentifierAfterNumericLiteral`，数字 token 消失，整条语句常被丢掉。数字本身
  已经成功读完，应当留下它，让后缀成为一个普通 token，再由外层原有规则决定
  它在语句、参数、数组、绑定等位置如何处理。

## 契约与边界

- 只在数字解析**全部成功**之后、原 `after` 检查处恢复。`1__0`、`1_`、`1_.0`、
  `1._0`、`1e_2`、`1e+_2`、`0x_10`、`1e3n`、`1.2n` 等仍在数字解析中先失败，
  保持原词法错误，不会先吐出半个数字。
- 十进制后缀报 TS1351（`.code = 1351`、`.layer = .lexical`，文案/help 沿用
  当前 `IdentifierAfterNumericLiteral` 词法规则），span 是整个后缀 token：
  `123abc`、`1e3foo`、`1.2foo`、`.5foo`、`123.abc`、`123nfoo` 都是如此；
  `123in x` 的后缀保持 keyword `in`，结果是 `123 in x` 的 BinaryExpression。
- 进制与遗留八进制（`0x10k`、`01z`、`01n`、`08n`、`0x10nfoo`）只保留数字与
  后缀两个 token，不报 TS1351，由 parser 报通用缺分隔符。`01n` 也按同一规则
  拆开：旧线曾按 `after == 'n'` 排除，tsc 6.0.3 同样拆成 `01` + `n` 并报
  octal/1005。严格模式下的 octal/leading-zero 诊断仍在原数字 span 上出现。
- 转义标识符后缀（`123\u0061bc`、`123\u{61}bc`）在转义确实能开始标识符时
  拆成数字 + 标识符 token，不报 TS1351（与 tsc 6.0.3 一致）。无效转义
  （`123\x61`、`123\a`）没有形成标识符后缀，仍走原来的
  `IdentifierAfterNumericLiteral` 词法错误。
- 非 ASCII 标识符后缀（`123π`）也按同一标识符规则补 TS1351。b587 的
  `scanNumber` 只检查 ASCII，之前已经把它拆成两个 token，但只有 #74 的缺分号。
- 合法输入不变：separator、exponent、bigint、`123..toString()`、
  `123 .toString()`、`0x10.toString()`、`0b10.toString()`、`01.toString()`、
  `123n.toString()`、`123?.toString()`、`0x10?.toString()`、`123n?.toString()`、
  `123??x` 等零诊断且 AST 不变；`123 abc`、`123/*c*/abc` 之间有空白或注释，
  不是后缀。
- **不改 parser 的语句/列表/绑定判断**。`const x = 123abc`、实参、数组、对象
  等位置是否保住整条语句仍按各自通用边界（`123abc;` 允许 TS1351 后另有
  parser 的缺分隔符诊断；这是冻结的最小实现，不为某个位置或源码形态补抑制
  规则）。`let 123abc;` 等走既有通用恢复。
- **tokens on/off**：`tokens:true` 的 token 流含完整数字 token 与后缀 token
  （span 邻接、无换行），`tokens:false` 诊断一致。pending suffix 放在
  `LexerState` 中，随 `Peek` 与 `Checkpoint` 保存/恢复；`rewindTo` 清掉 pending。
  后缀一定经慢路径 `nextToken` 扫描，parser 只在 `nextTokenInto` 与
  `recoverNextToken` 消费到 `.report` 时各报一次，peek/checkpoint/rescan 不
  重复也不丢失。pending 期间通过 `fast_limit`/`fast_end` 暂停 fast path，
  正常 token 的热路径判断与改动前相同。
- **JS/JSX 对照不变**：`123abc`、`0x10k`、`01z`、`123nfoo` 仍是原 lexical
  error（code 0），数字仍不进 token 流；`123π` 仍只有缺分号、不报 TS1351。
  JS 的 `123abc` 类输入没有新增 TS1351。

## 与 tsc 6.0.3 的已知差异

按 `notes/replay-parser-decisions.md` 记录最小输入与两边差异，不新增按位置/
形态的特判去抹平：

| 输入 | tsc 6.0.3 | 本笔 |
| --- | --- | --- |
| `123abc;` | TS1351 | TS1351 + parser 缺分隔符（冻结决定） |
| `123π;` | TS1351 | TS1351 + 缺分隔符 |
| `123in x;` | TS1351 | TS1351，BinaryExpression |
| `0x10k;` | 1005 | 缺分隔符（无 TS1351） |
| `01z;` / `01n;` | octal + 1005 | 缺分隔符（严格模式另有 octal） |
| `123\u0061bc;` | 1005 | 缺分隔符（无 TS1351） |
| `123\x61;` | Invalid character @3 | 原 `IdentifierAfterNumericLiteral` @3..4（无效转义不拆） |

## 最小例

```ts
123abc;          // 123 + abc 两个 token，TS1351 在 3..6，随后另有缺分隔符
0x10k;           // 0x10 + k，无 TS1351
123in x;         // BinaryExpression: 123 in x
123π;            // 123 + π，TS1351 在 3..4
123\u0061bc;     // 123 + \u0061bc，无 TS1351
```

## 验证

- 固定父 `9df9d8b9` 的 baseline 与候选探针见
  `<local-review-artifact>{baseline-probe,candidate-probe}.log`：
  45 个用例中 26 个 TS 预期变化、19 个合法/JS/JSX 用例逐字节相同。
- `bun test/parser/run.ts --update-snapshots` 由真实 runner 生成新 fixture 的
  snapshots 与 result 列表，再不带更新复验：TS misc 137/137、JS 91/91、
  JSX 10/10、comments 57/57，0 failure、0 mismatch。既有
  `lookahead-keyword-lexical-error.ts` 快照随本规则恢复出的语句更新（它原来
  期望这些 TS 输入只报 lexical error）。
- `bun test test/parser`：88 pass、1 skip（corpus）；`bun test test/ast
  test/analyzer test/codegen`：450 pass、35 skip；`bun run typecheck` 通过；
  `zig build test --summary all`：119/119 tests passed。
- 实现侧外部语料粗扫（只读 `<workspace>/parser-test-suite`）：
  ts/pass 8504 个合法文件的 diagnostics 与 program AST 对父逐字节相同，
  ts/semantic 487 个文件零差异；JS/JSX 六个 suite 48,833 个文件零差异；
  合计 57,824 个文件没有差异。日志见
  `<local-review-artifact>`。
- 实现侧小范围热路径微基准（合法 2.1MB TS 输入、tokens on/off、与 A/A 噪声
  同量级）见 `<local-review-artifact>`；标准
  B0 48/96 轮性能门禁留给 reviewer 独立执行。

## 父提交

`9df9d8b9be1a0ae9b2e9cd9469708d2cfa5c0793`（配对空下标已验收）。
