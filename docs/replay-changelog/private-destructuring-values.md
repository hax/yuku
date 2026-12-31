# TS const 解构私名绑定值恢复

- **做什么**：仅 TypeScript/TSX、非 ambient 的直接 `const` 解构绑定值，源码中
  真正写为未转义私名（例如 `const [#x] = arr;`、`const { p: #x = 1 } = obj;`）。
  沿 array elements/rest、object property value/rest、default left 找到的叶保留
  为普通 `binding_identifier`，`name` 包含 `#`，并只在原私名跨度报告一次语法层
  TS18016（`Private identifiers are not allowed outside class bodies`）。
  NodeIndex/span、已写表达式、初始值和后继照常保留。
- **边界**：私名仅指绑定值叶。默认 RHS、计算对象 key、普通赋值/`+=`、括号赋值
  目标、转义私名、`let`/`var`、for init/left、参数/箭头/catch 仍按既有行为。
  ambient（`.d.ts`、declare 声明及其容器）不恢复；普通类字段的 `declare`
  修饰不是 ambient 容器。JS/JSX 不恢复，TS/TSX 才启用；编译进 dialect 的
  构建无论运行时 flag 都整段旁路。非法单语句 for/while/if body 中的指向
  const 仍可归一，但保留原有 “'const' declarations … block” 诊断。
- **诊断**：私名 primary、default 的 `.assignable` 错误和最终 `.binding` 错误
  可由同一叶产生多条报告。仅在真实报告处存私有 `(diagnostic_index, NodeIndex,
  kind, escaped)` 来源；最终 Program 可达且确认叶为 const 绑定值后，替换该叶
  第一条自有报告为 TS18016，收掉同叶其余专属报告，其他诊断原序不变。不按
  文案、跨度或 TS code 猜源，也不扫描每个叶的全部诊断；源码 span 只来自节点
  自身，不使用高位偷存状态。
- **数据/兼容**：不修改公开 `Diagnostic`、AST tag、NodeData 字段、wire 或 JS
  输出 schema。unbound 构建把真实诊断直接写到 `Tree.diagnostics`；原
  `Parser.diagnostics` 槽改作有类型的稀疏 `ArrayList(PrivateDiagnosticOrigin)`
  （12 B：完整 `diagnostic_index`、NodeIndex、kind、escaped，纯枚举字段与独立
  bool，不做 bit 混装）。bound 构建保持原 `ArrayList(ast.Diagnostic)` 容器与
  原末尾移交路径。每次真实 report 追加前按当前诊断长度裁掉 origin 尾，最终
  发布前再裁一次；**Checkpoint 只看活动诊断长度，rewind 只截活动诊断表，
  不读也不裁来源**（失效来源会延迟到下一次 report 或最终收束时裁掉）。
  普通有诊断文件不为交付复制/分配，D=0 无分配或全树扫描；有真实来源才在
  根建立后做一次冷遍历，ambient 状态随 enter/exit 增量维护，绑定叶收集用
  显式 worklist，无递归深度风险。OOM 继续走 parser 的 `try` 错误路径。
