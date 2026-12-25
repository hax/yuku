# JSX 闭合空属性容器（`a={}`）最小恢复

- **做什么**：JSX 属性值里配对闭合的空容器（`a={}`、`a={/* c */}`）不再让属性与
  元素整体丢失：保住 `jsx_expression_container` 与 `jsx_empty_expression`（空表达式
  span 盖住花括号内侧，含注释），沿用原诊断 `A JSX attribute value cannot be an
  empty expression`（span 为整段 `{}`/`{…}`，help 不变），后继属性与语句继续解析。
  JSX 子节点的合法注释容器（`{/* c */}`）保持零诊断不变。
- **为什么**：`parseJsxAttributeValue` 原先在 `parseJsxBraces` 已建好
  container/empty-expression 后 `parser.fail` 报错并返回 null，属性与元素丢失。
  上方最小例连后继语句一并丢失（该输入在 R05 基线实测 body 为空）；不同输入的
  后继恢复情况不一，不作概括。诊断本身是对的，丢树才是问题。只在配对边界清楚
  （`{` 后紧跟 `}`，注释为 trivia）时保节点：未闭合（`a={`）与缺值（`a=`）不走
  本路径，行为与诊断原样不动。

## 最小例

```jsx
<X a={} b="1" />;
const after = 1;
```

改动前报 `A JSX attribute value cannot be an empty expression` 并丢掉属性、元素
与后续语句；改动后同诊断照报，`jsx_attribute a`（值为 container+empty
expression）、`b="1"` 与 `const after` 都在树里。

## 依赖核对（先行确认）

**不缺 codec/打印表示，无依赖**：`ast.zig` 有 `JSXExpressionContainer.expression`
（文档注明 `{}` 为 `jsx_empty_expression`）与 `JSXEmptyExpression`；`ffi/transfer/
schema.zig` 已含 `.jsx_empty_expression` 并允许其为 container 的 expression；
encode/decode/walk 生成物与 `npm/yuku/types`（`JSXExpression = JSXEmptyExpression |
Expression`）、builders/guards 均已覆盖；printer 已有两者的 emit（空表达式经
`inside(idx)` 输出内部注释）。本项只动 `src/parser/syntax/jsx/root.zig` 一处。

## 用例

- `src/parser/testing/cases/symbol.zig` 4 例：闭合空属性保 container/empty
  expression/后继属性与语句（span `[5,7)`）；有注释空属性（诊断 `[5,14)`、empty
  span `[6,13)` 盖住 `/* c */`）；合法子节点注释容器零诊断；未闭合与缺值负例
  （不凭空造空容器、`Expected an attribute value` 原样）。
- `test/codegen/print.test.ts` 1 例（无快照）：三形态经 `structuredClone` 的
  detached plain AST 打印→重解析（不动点、容器/空表达式与诊断数保持），注释在
  属性花括号内的文本断言（`a={/* c */}`），合法子节点注释对照零诊断，缺值与
  未闭合对照不造空容器。
- `test/parser/misc/jsx/empty-attribute-container.jsx`：fixture；snapshot 由
  runner 实跑生成，与 `test/parser/results/test_parser_misc_jsx.txt` 这一份 misc 汇总
  一并纳入提交。

## 验证方法

独立 gate 用真实 `structuredClone` 或经 public encode 的 plain Program 复测
detached 路径（现有 `gen` helper 不复制 plain JS AST，不能仅凭它宣称 detached），
双后端（native/wasm）各自验证：带注释空属性**打印后注释仍在属性的花括号内**
（不只检查全文件 comments 列表与 container 名称）、合法子节点注释不误报、缺值
与未闭合行为原样。

## 父提交

`3d718669d2802258c23782af2dcf99a49d134620`（类缺名已验收并 FF）。
