# 普通非 async 函数与括号箭头在 EOF 缺函数体右括号时保留部分体

- **做什么**：普通非 async 函数声明/表达式（含普通 `export function` 与
  `export default function`）、普通非 async 括号头 block arrow 已经消费函数体
  `{`、读到 EOF 仍没有对应 `}`，且本构造自己的整个头部与 body 读取期间没有
  任何语法/词法诊断时，保留已解析语句、`function_body` 节点和函数作用域，并
  报原有缺 `}` 诊断。
- **为什么**：`parseBlockFunctionBody` 在 `parseBody` 读到 EOF 后把
  `expect(.right_brace)` 的失败一律变成 `null`，调用方把它当作没有函数体。
  只应在当前 owner 从头到 body 没有其它解析错误、缺 `}` 是唯一新问题时把已
  读部分当作函数体。

## 严格入口契约

- 支持**普通非 async function**声明/表达式（`function`/`function*`）及其普通
  export/default 形式：支持入口传给 `parseFunction` 一个显式的
  `allow_eof_body` opt-in；`parseFunction` 在该构造首 token（`function`）前取
  本地 `parser.diagnostics.items.len`，以可选初始计数传至
  `parseFunctionBody`/`parseBlockFunctionBody`。**只在**未闭体到达 EOF 且原
  `expect(.right_brace)` 刚追加缺失 `}` 后比较
  `parser.diagnostics.items.len == start + 1`：差一即表示头或体另有语法/词法
  诊断，返回父 `null`。闭合 body、成功头路径不做第二套 guard。没有全文件
  空条件、没有扫描诊断，也不枚举 type AST 子树。较早的无关声明诊断包含在
  start 里，不会否决这个干净的 owner。
- 支持**普通非 async 括号头 block arrow**：TS arrow 的 `parseArrow` 在读取
  type parameters 前已有局部 `diagnostics_len`，相同计数用于 body 的未闭门槛；
  TS 确定/试读与 JS 的 parenthesized cover fallback（`coverToArrowFunction`）
  在 `grammar.parseBracketed(.parenthesized)` 前取同样的局部初始计数再传入。
  `identifierToArrowFunction` 不取该起点、始终传 null。
- **明确不在本笔**（传 null，保持父无体/丢外层结果）：单名
  `x => {`（identifier 在更早 expression 调用里已解析，本层无头起点）；
  全部 async function/arrow，含 exported async（不在 async 包装层外扩；即使
  它内部走 async fallback 也留父）；class/object 方法（双缺外层时整棵仍丢）；
  ambient/declare/修饰或方言入口（不支持尚未证明头起点的前缀）。这些没有
  新增热路径全局状态、跨层 async 参数或 AST 位。
- 08a4 的 `params_lost` 不保留：本轮不列 type AST；在检查过的
  `function f(a =)` 与 rest `... , a` 丢失路径，parser 已产生语法诊断，统一
  头/体 baseline 已拒绝；没有确立独立于诊断的静默丢项，因此不保留重复 guard。
- 无体/环境/合法 overload（如 `function f();`、class method signature）不经过
  此恢复；完整但内部有错的闭合 body 走原路径完全不变。body 自己的错误
  （`return (`、未闭字符串、分号后注释、未闭初始化、nested 缺 `}`）使计数多出
  一条，保持父的 `TSDeclareFunction` 和原诊断。nested **已闭**函数在干净外体中
  保留；nested 未闭会给外层多一条诊断，因此两层都维持父无体结果。
- 打印会为已恢复的干净部分体补 `}`（如
  `function f() {\n  const x = 1;\n}`）；这是 #96 的打印差异，源码不原样往
  返。闭合 body oracle 证明恢复后的 body AST、scope、bindings/references、
  语义诊断和 print 与同源码已闭合版本一致（忽略绝对 span 与获批的缺 `}`
  诊断）。

## 验法（可复现）

`test/parser/misc/ts/partial-function-body*.ts` 及
`test/parser/misc/js/partial-function-body*.js` fixture：普通声明/表达式、普通
export/default、typed 干净头、括号箭头、TS/JS cover 路径、坏头/坏体、nested、
async/单名排除边界。`test/parser/native.test.ts` 比较 native/WASM；
`test/analyzer/scopes.test.ts` 验证前序无关错不阻断、头/体诊断保父、闭合
oracle、nested、单名/async/方法留父；`test/codegen/print.test.ts` 验证补 `}`
与 `structuredClone` 后的真实编辑仍可打印。全量 parser/analyzer/codegen/
typecheck/zig。

## 父提交

`650322082494b0b691da2e7702b5c487a61151f2`。
