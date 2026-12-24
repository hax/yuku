# 数字后紧接标识符的通用 token 边界

- **做什么**：TypeScript（TS/TSX/d.ts）里，成功读完的数字字面量后面紧接标识符
  起始时，数字先作为完整 token 交出，后缀由下一次正常扫描读成自己的
  identifier/keyword token。**每个恢复出的后缀都有一条词法诊断**：十进制后缀
  在整段后缀上报 TS1351；进制、遗留八进制、转义起始后缀保留原来的
  `IdentifierAfterNumericLiteral` 词法错误（同一文案/help、后缀首字符、code 0、
  layer lexical）。只有完整后缀能成功扫描时才这样恢复；坏转义/内部扫描失败
  的后缀走父提交的失败路径，不新增恢复。不仿 tsc 在数字逻辑插分号，不搬旧线
  `atNumericSuffix` 抑制网，也不改 JS/JSX。
- **为什么**：`scanNumber` 在数字读完后看到标识符起始就返回
  `IdentifierAfterNumericLiteral`，数字 token 消失，整条语句常被丢掉。数字本身
  已经成功读完，应当留下它，让后缀成为一个普通 token，再由外层原有规则决定
  它在语句、参数、数组、绑定等位置如何处理。但只报十进制 TS1351 不够：
  `0x1in obj`、`0b1as number`、`0o7instanceof C` 会被 parser 当成普通二元表达式
  （tsc 6.0.3/7.1.2 的 syntactic 诊断也确实为零），原词法非法邻接就静默变成
  合法表达式。因此非十进制/转义后缀继续报原词法错误，不按关键字逐例补错。

## 契约与边界

- 只在数字解析**全部成功**之后、原 `after` 检查处恢复。`1__0`、`1_`、`1_.0`、
  `1._0`、`1e_2`、`1e+_2`、`0x_10`、`1e3n`、`1.2n` 等仍在数字解析中先失败，
  保持原词法错误，不会先吐出半个数字。
- **坏后缀不新增恢复**：紧邻数字的后缀先用现有 `scanIdentifierOrKeyword` 预看
  （复用同一套转义解码，只在数字后紧接标识符的非法路径，不在成功数字/普通
  token 热路径重扫，线性于后缀长度）。如果后缀不能完整扫描（坏转义、内部
  扫描失败），`scanNumber` 仍按父提交返回原错误（ASCII/转义起始
  `IdentifierAfterNumericLiteral`，非 ASCII 起始先交数字让下一次扫描报错）。
  不设跨 token 的抑制区域：parser 后续错误恢复里可能重新切出数字+后缀，
  坏后缀内侧的局部诊断/恢复允许与父不同；但无关声明、后续独立 numeric
  suffix 和合法 trivia（含 U+2028/U+2029/NBSP/空白）必须保持。不按关键字/
  换行特判，不改 `Parser.recover`；`LexerState` 不再新增 u32。
- **十进制后缀**报 TS1351（`.code = 1351`、`.layer = .lexical`，文案/help 沿用
  当前 `IdentifierAfterNumericLiteral` 词法规则），span 是整个后缀 token：
  `123abc`、`1e3foo`、`1.2foo`、`.5foo`、`123.abc`、`123nfoo`、`123πx`、
  `123nπx` 都是如此；`123in x` 的后缀保持 keyword `in`，结果是 `123 in x` 的
  BinaryExpression。
- **进制、遗留八进制、转义起始后缀**（`0x10k`、`01z`、`01n`、`08n`、`0x10nfoo`、
  `0x10πx`、`123\u0061bc`、`0x1\u0069n obj`）在**后缀首字符**报原来的
  `IdentifierAfterNumericLiteral` 词法错误（code 0）。parser 可能另外报通用缺
  分隔符或 escaped-keyword 诊断；这些是它原有的边界，不是本笔补的。后缀是
  `in`/`as`/`instanceof` 时表达式仍按普通 keyword 读下去，但词法错误不会消失：
  `0x1in obj;` 保留 `0x1` 与 `in` 两个 token，报一条 code 0 的词法错误（不是
  TS1351）。`01n` 也按同一规则拆开（旧线曾按 `after == 'n'` 排除）。
- **严格/模块数字自身诊断不丢**：TS script `01in obj;` 报原词法错误（非 strict
  下 Yuku 本来不报 octal）；module/strict 下 `01in obj;` 另在 `0..2` 报
  `Octal literals are not allowed in strict mode`，`08instanceof C;` 另报
  `Decimals with leading zeros are not allowed in strict mode`。
- **转义起始后缀不报 TS1351**：只有转义确实能开始标识符（`\u...` 解码为
  identifier start）才拆；`123\u0061bc` 报原词法错误（首字符 `\`）+ parser 的
  缺分隔符，不报 TS1351（tsc 在该输入报 1005）。无效转义（`123\x61`、
  `123\a`）没有形成标识符后缀，仍走原来的 `IdentifierAfterNumericLiteral`
  词法错误（后缀首字符）。
- **Unicode 后缀**按数字分类：十进制（含 bigint）`123πx`/`123nπx` 报 TS1351
  并锚整段后缀；进制/遗留八进制 `0x1πx`/`01πx` 报原词法错误并锚首字符。b587
  之前已把非 ASCII 后缀拆成两个 token，但没有词法错误；本笔不依赖 parser 补错。
- 合法输入不变：separator、exponent、bigint、`123..toString()`、
  `123 .toString()`、`0x10.toString()`、`0b10.toString()`、`01.toString()`、
  `123n.toString()`、`123?.toString()`、`0x10?.toString()`、`123n?.toString()`、
  `123??x` 等零诊断且 AST 不变；`123 abc`、`123/*c*/abc` 之间有空白或注释，
  不是后缀；`0x10 in obj`、`0b11 as number`、`0o7 instanceof C`、`0x10n in obj`
  这些空白隔开的运算符是合法表达式，零诊断。
- **不改 parser 的语句/列表/绑定判断**。`const x = 123abc`、实参、数组、对象
  等位置是否保住整条语句仍按各自通用边界（`123abc;` 允许 TS1351 后另有
  parser 的缺分隔符诊断；这是冻结的最小实现，不为某个位置或源码形态补抑制
  规则）。`let 123abc;` 等走既有通用恢复。
- **tokens on/off**：`tokens:true` 的 token 流含完整数字 token 与后缀 token
  （span 邻接、无换行），`tokens:false` 诊断一致。pending suffix 放在
  `LexerState` 中，随 `Peek` 与 `Checkpoint` 保存/恢复；`rewindTo` 清掉 pending。
  后缀一定经慢路径 `nextToken` 扫描，parser 只在 `nextTokenInto` 与
  `recoverNextToken` 消费到报告状态时各报一次，peek/checkpoint/rescan 不重复也
  不丢失。pending 期间通过 `fast_limit`/`fast_end` 暂停 fast path，正常 token
  的热路径判断与改动前相同。
- **JS/JSX 对照不变**：`123abc`、`0x10k`、`01z`、`123nfoo`、`0x1in obj` 仍是
  原 lexical error（code 0），数字仍不进 token 流；`123π` 仍只有缺分号、不报
  TS1351。JS 的 `123abc` 类输入没有新增 TS1351。

## 与 tsc 6.0.3 / 7.1.2 的已知差异

按 `notes/replay-parser-decisions.md` 记录最小输入与两边差异，不新增按位置/
形态的特判去抹平：

| 输入 | tsc 6.0.3 / 7.1.2 | 本笔 |
| --- | --- | --- |
| `123abc;` | TS1351 | TS1351 + parser 缺分隔符（冻结决定） |
| `123πx;` | TS1351 | TS1351 + 缺分隔符 |
| `123in x;` | TS1351 | TS1351，BinaryExpression |
| `0x1in obj;` / `0b1as number;` / `0o7instanceof C;` | syntactic 零诊断 | 原词法错误 code 0（不是 TS1351），保留数字与后缀 token |
| `0x10k;` | 1005 | 原词法错误 code 0 + 缺分隔符 |
| `01z;` / `01n;` | octal + 1005 | 原词法错误 code 0 + 缺分隔符（strict/module 另有 octal） |
| `01in obj;`（TS script） | TS1121（octal） | 原词法错误 code 0（strict/module 另有 octal） |
| `0x10nfoo;` | 1005 | 原词法错误 code 0 + 缺分隔符 |
| `123\u0061bc;` | 1005 | 原词法错误 code 0 + 缺分隔符（不报 TS1351） |
| `123\x61;` | Invalid character @3 | 原 `IdentifierAfterNumericLiteral` @3..4（无效转义不拆） |
| `0x10πx;` | 1005 | 原词法错误 code 0 + 缺分隔符 |

## 最小例

```ts
123abc;          // 123 + abc 两个 token，TS1351 在 3..6，随后另有缺分隔符
0x1in obj;       // 0x1 + in，原词法错误 code 0，BinaryExpression 仍保住
0x10k;           // 0x10 + k，原词法错误 code 0 + 缺分隔符
123in x;         // BinaryExpression: 123 in x，TS1351 在 3..5
123πx;           // 123 + πx，TS1351 在 3..5
123\u0061bc;     // 123 + \u0061bc，原词法错误 code 0 + 缺分隔符
0x10 in obj;     // 合法二元表达式，零诊断
```

## 验证

- 本笔以 `0fa15f39ad40906e2d6446fbb52ccde85fb1f51b` 为唯一父；前置提交只把
  共享 braced Unicode escape 改成单遍解码（已独立验收），不改变本笔语义。
  下面的数字 baseline 探针仍对原正式 `9df9d8b9`。A2 在 `0fa15f39` 上尚未
  重跑测试；下面数字来自 67bd 的同一数字 A 代码，待最终父复验后更新。
- 固定父 `9df9d8b9` 的 baseline 与候选探针见
  `<local-review-artifact>{baseline-probe,rev4-candidate-probe,rev2-probe-diff}.log`：
  45 个用例中 27 个 TS 预期变化、18 个合法/JS/JSX 用例逐字节相同。
- 运算符后缀专探针见 `<local-review-artifact>`：
  `0x1in obj;`、`0b1as number;`、`0o7instanceof C;`、`0x10nin obj;`、`01in obj;`、
  `08instanceof C;` 均保留原词法错误；`0x10 in obj;`、`0b11 as number;`、
  `0o7 instanceof C;`、`0x10n in obj;` 等空白合法对照零诊断；JS 对照不变。
- **A 版验收探针** `<local-review-artifact>`：
  `123a\u00Q1; const after=2;`、`0x1aZ\u00Q1; const after=2;`（同行/换行）
  保留 after 声明与 token；坏后缀后字面分号后的 `456abc` 正常 TS1351；
  U+2028/U+2029/NBSP 后 `123abc`/`456abc` token 完整、TS1351 锚整段后缀；
  `1\u2028const after=2;` 零诊断。
- **坏后缀声明不丢对照** `<local-review-artifact>`：
  16 个坏转义源 × 2 variants × native/WASM = 32 行，baseline 的 top-level
  VariableDeclaration 无缺失（`missing-baseline-declarations: 0`）；braced/Unicode
  起始父本来就丢声明，候选反而保住 after，记为改善而非要求。
- `bun test/parser/run.ts --update-snapshots` 生成 `numeric-suffix-malformed`、
  `numeric-suffix-trivia` 新快照，再不带更新复验：TS misc 139/139、JS 91/91、
  JSX 10/10、comments 57/57，0 failure、0 mismatch；已有快照不变。
- `bun test test/parser`：98 pass、1 skip（corpus）；`bun test test/ast
  test/analyzer test/codegen`：450 pass、35 skip；`bun run typecheck` 通过；
  `zig build test --summary all`：13/13 steps，86/86 tests passed（parser 测试二进制）。
- native/WASM 对拍新增 numeric suffix 用例（含 `0x1in obj`、转义、Unicode、
  坏转义后缀、U+2028/U+2029/NBSP、tokens on/off、analyze/reanalyze/print）：
  `test/parser/native.test.ts` 通过。
- 实现侧外部语料粗扫（只读 `<workspace>/parser-test-suite`）：
  ts/pass 8504 个合法文件的 diagnostics 与 program AST 对父逐字节相同，
  ts/semantic 487 个文件零差异；JS/JSX 六个 suite 48,833 个文件零差异；
  合计 57,824 个文件没有差异。日志见
  `<local-review-artifact>` 与
  `a-corpus-scan-js.log`。
- 实现侧小范围热路径微基准（合法 2.1MB TS 输入、tokens on/off、与 A/A 噪声
  同量级）见 `<local-review-artifact>`；标准
  B0 48/96 轮性能门禁留给 reviewer 独立执行。

## 父提交

`0fa15f39ad40906e2d6446fbb52ccde85fb1f51b`（`stop scanning a braced unicode escape early`，共享 escape 单遍解码已独立验收；本笔在其上合成数字后缀 A）。
