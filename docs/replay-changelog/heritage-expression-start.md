# 从括号与正则开始读 heritage 继承项

- **做什么**：`interface I extends (typeof A) { x: number }`、
  `interface I extends /re/ {}`（以及共享 heritage 读法的 class implements）
  保住表达式、接口或类及 body，并在继承项范围报告 TS2499 / TS2500。
  `(typeof A)` 是 `ParenthesizedExpression` 包着 `UnaryExpression`，不是
  `TSTypeQuery`；`/re/` 是 regexp literal。
- **为什么**：继承项名字读取先用 `parseIdentifier` 校验首 token；它只报告却仍
  消费 `(` 或 `/`，随后 caller 在下一个 token 报缺少接口/类 body，整个声明丢失。
  继承项位置本来允许表达式，本项在名字读取拒绝的两种首 token 上改走现有表达式入口。

## 边界

- 只在继承项首 token 是 `(` 或 `/` / `/=` 时分支；普通名字、
  `this`、其他保留字、逗号列表不新增探测或路径。没有 checkpoint、回滚或为长表达式
  重新读取；表达式失败停在当前消费点，由 owner 返回。
- `(` 用 `expressions.parseAssignment` 读完整括号表达式，`typeof` 不单独特判；
  `/` 用 `expressions.parseLeftHandSideExpression(.extends_clause)`，由现有
  regexp literal 路径重扫 lexer 模式并读完整 LHS 链。表达式读完后仍由
  `types.parseTypeArguments` 处理尾随类型实参，再调用原有继承项节点结束。
- 表达式 span 报既有 heritage 限制：interface code 2499，class implements
  code 2500；不把错误表达式改成合法名字。`(A, B)` 是一个继承项（括号内
  SequenceExpression），`(A), B` 才是两项；`(A).B` 保留括号成员对象。
- `preserveParens:false` 的通用 strip 原本会拆掉括号，使 `(A, B)` 打印成两项、
  `(typeof A)` 打印后无法按原入口恢复。本项仅在恢复的 heritage 表达式中记录
  入口位置的外层 `ParenthesizedExpression` 节点（parser 内部 `protected_parens`，
  rewind 按 nodes 回退截断），strip 时跳过这些节点；表达式内部冗余括号和
  普通合法括号仍照旧剥离。
  不新增公开 AST 表示、不改通用 printer，也不保护合法名字路径。

## 验法

`test/parser/misc/ts/heritage-expression-start.ts` 钉括号 typeof、regexp
flags/`/=` 首 token、括号序列与列表分组、混合列表、member 后续、接口/类、
函数内后继；`test/parser/native.test.ts` 比较 native/wasm 的 AST/诊断/tokens/
分析、print 与 reanalysis；`test/codegen/print.test.ts` 钉 pp:false 的分组保留和
detached print；`test/analyzer/scopes.test.ts` 检查后继 binding 的 functionBody
scope 与 reanalyze。原 runner 重生 snapshot。完整结果：parser 84 pass/1 skip、
analyzer 309 pass/18 skip、ast 36 pass/4 skip、codegen 127 pass/13 skip、
`zig build test` 130/130、typecheck/sourcemap/runtime exit 0；TS fixture 143/143。
外部 probe 108 项（native/wasm × pp true/false、合法父对照、detached/reparse/
reanalyze）通过。

## 父提交

`c738b204fdd282591c93e509a569b33af9fcebed`
