# 普通类声明缺名保类体

- **做什么**：`class { m() {} }` 这类普通类声明缺名时，报缺名诊断的
  `ClassDeclaration`（id 保持空值、不创建名字绑定）连同类体保留在树里；
  `class extends B {}`、TS 的 `class implements I {}`（implements 子句与成员
  照读）与 `class <T> {}`、嵌套作用域中的缺名类同一规则。其后语句依输入与
  既有语句恢复而定（本最小例的 `const after = 1;` 旧已保住，不计新收益）。
  表达式与默认导出的合法匿名类（`const C = class {}`、`export default
  class {}`）不经此路径，无诊断、树不变。
- **为什么**：缺名诊断本身正确，但旧实现在缺名处直接失败，丢掉整个类声明
  与类体。

## 契约与边界

- 恢复仅在名字位为空（`canStartClassName` 为假）且后随仍是类名后合法的类头
  /类体（`{`、`extends`、TS `implements` 子句、TS 类型参数）时启用。名字解析
  失败、非法名字（`class 123 {}`）、括号名字（`class (C) {}`）与 JS 泛型头
  （`class <T> {}`）维持原失败路径（报缺名、丢类），不为单个形态造合法恢复树。
- `class implements {}` 的 implements 后随非标识符、是类名：合法/保留名路径
  （含 `class static {}`、`class if {}` 等名字恢复）完全不变。
- 不动函数/enum 缺名、extends/implements 解析（沿用既有判别与子句 parser）、
  诊断过滤与 `parser.fail` 语义。
- 下游零改动：`ClassDeclaration.id = null` 由 `export default class {}` 已走通
  print/reanalyze/作用域（无绑定），恢复树不改 codec 与公开类型。

## 最小例

```js
class { m() {} }
const after = 1;
```

## 验法（可复现）

`bun test/parser/run.ts` 生成并比对 fixture 快照后，`bun test test/parser`、
`bun test:codegen`、`zig build test` 全绿；fixture
`test/parser/misc/js/class-declaration-missing-name.js` 钉 JS 契约（缺名恢复
与 JS 泛型头/非法名字/括号名字的非恢复边界），`test/parser/misc/ts/
class-declaration-missing-name.ts` 钉 TS 的 implements 子句、泛型头恢复与
名字路径不变。实测退出码、边界探针（非法名字/括号/外层括号表达式/保留名）、
detached print/reanalyze 与作用域取证见 `<local-review-artifact>`
的正式窗口记录，不入本提交。

## 父提交

`0e174131b2776b9230cff3411201f4db57f62911`（R05 已验收）。
