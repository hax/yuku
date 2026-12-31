## 解析错误恢复：哪些已进入回放线，哪些仍未交付？

原清单 17 项中，**相邻顶层接口已进入回放线，另 16 项未交付**。未交付项中，8 项有实现但在性能测试停止，1 项累计性能未定，5 项有正确性反例，2 项尚无可运行的独立候选。另有一项有独立结果的类成员方案（阶段 5 B）及若干明确延期的边界，列在最后。以下是回放线状态，不表示已进入上游或 npm 版本。

归档索引（按提交查找实现和对照结果）：https://github.com/hax/yuku/blob/archive/parser-recovery-20261231/README.md

**如何读性能数字：**「直接」比较当时的正式版本与候选；「累计」从固定上游 `22cd8216` 比到候选，包含此前所有回放，不能把全部差额归给本项。A0、A1 是小文件解析（分别关闭、开启词元输出），B 是大文件解析。方括号为 95% 区间，`pp` 为同轮自比校正后的百分点。标准累计以 +1% 为界：区间完全在其上是明确变慢，跨线是未定，不等于通过或明确变慢。直接专项按各自预定规则判停；「0 项触线」也不是零成本证明。

### 原清单第 1 项：已进入回放线

**1. 两个相邻的顶层 `interface`，前一个缺 `}`。** 保留前一个接口及已读成员，把下一个实际声明交回同层；若下一声明截断，不造假的接口。合法的 `interface` 成员名仍按成员读。被测 `f595679e` 修复原型 `584ea328` 交接后少算一层深度的问题。正式提交 `93a153544159d774cffd4d2254a53ccc0e47540c` 的唯一父为 [`1a5e3cae`](https://github.com/hax/yuku/commit/25c51766eb48f4302852904888c56e958ec9c3e2)，与被测候选共用树 `91705723f3febc2a6380bb78035eab9b9500e439`；不把计时说成对新提交 ID 的另一次测量。相对 [`1a5e3cae`](https://github.com/hax/yuku/commit/25c51766eb48f4302852904888c56e958ec9c3e2) 的直接六项均未触线，累计 48 轮三档通过。独立全功能结果：57,824 个外部输入无差异，原测试仍是相同的 192 个既有失败；11 个项目的分析测试 361 通过、2 项既有失败。**边界是直接顶层声明**，不含嵌套、导出或带独立继承项错误的接口。

### 原清单第 2–9 项：有实现，在性能测试停止

| 项目及目标 | 实现与停止结果 |
| --- | --- |
| **2. 数字紧接标识符**：如 `123in obj`，保留数字并报后缀错误，把 `in` 留给外层读取，不替它插空格。 | [`9a0d3aae`](https://github.com/hax/yuku/commit/5c6760892e16864d725b50cdae71773229b82ff1)（早期 `494e7b47`）。相对 [`67f3a83f`](https://github.com/hax/yuku/commit/c6a8602044e2c2c316c523d234ce084e6ff882b7) 的合法长 BigInt 和另 12 项直接专项均未触线；**累计** 96 轮 B **+1.367% [1.218, 1.458]**，明确变慢；A0、A1 通过。已进入回放线的 Unicode 转义早停不是本项。 |
| **3. 静态 import 属性的末项数字值**：如 `with { mode:"ok", bad:1 }`，保留前面的有效属性、导入及本地绑定，报告坏末项。 | [`c8c2c1a5`](https://github.com/hax/yuku/commit/7e188ffd4ea77db08254f036b3cc305d450ca8ad)（早期 [`871dcf14`](https://github.com/hax/yuku/commit/14fae8df8b9a861cc8817cf9a93be4dff05247a1)）。对 [`67f3a83f`](https://github.com/hax/yuku/commit/c6a8602044e2c2c316c523d234ce084e6ff882b7) 直接六项均未触线；**累计** 96 轮 B **+1.230% [1.131, 1.363]**，明确变慢。打印时略去坏末项的约定仅限此例（#96），不扩至动态导入、任意坏值或缺 `}`。 |
| **4. 箭头 rest 参数的尾逗号**：JS/JSX 中已确认的表达式体箭头 `(...xs,) => xs` 应在逗号处报错，保留按只删逗号所得的树、绑定和后继。 | [`d5f1a2c4`](https://github.com/hax/yuku/commit/e1befebbffb777fcace798a46e8eabf3078bb801)（早期 [`5b1c39ce`](https://github.com/hax/yuku/commit/c9e6b0f1850d1845e67ab0e01b02ded5875b36ac)）。对 [`67f3a83f`](https://github.com/hax/yuku/commit/c6a8602044e2c2c316c523d234ce084e6ff882b7) 直接十项均未触线；**累计** 96 轮 A0 **+1.399% [1.269, 1.522]**、B **+1.582% [1.471, 1.654]** 明确变慢，A1 未定。后续设计未形成候选：读逗号时尚无诊断，内层读到 `=>` 也不能证明外层 async 试读已提交。 |
| **5. 生成器方法计算键带非法注解**：`*[x: string](){yield x;}` 只略去 `: string`，在冒号报错；要保方法、`yield`、后续字段和外层绑定。 | [`9192f5bc`](https://github.com/hax/yuku/commit/3e35fcb13a0b506c933d1023fd91f334e141a1a2)（早期 [`e5c6f5bd`](https://github.com/hax/yuku/commit/ada229aed51af8ca63af9d2c4e8c2f4efd210476)）。用例中键与 `yield` 的 `x` 均指向真正的外层形参。对 [`67f3a83f`](https://github.com/hax/yuku/commit/c6a8602044e2c2c316c523d234ce084e6ff882b7) **直接**六项有一项触线：合法 JS 普通类、关闭词元输出，校正 **+1.577 pp [0.018912, 3.606]**。未做累计测试。区别于后文省略整个坏方法的旧方案。 |
| **6. 非箭头普通形参的非法修饰符（G1）**：`function f(public p: number){}` 保留实写的词、参数和诊断，不把 `p` 变成参数属性。 | [`3c378fde`](https://github.com/hax/yuku/commit/1c56cdcc3dc6cdcbbe1cde13c541ff751f0922c8)（早期 [`a794fa8f`](https://github.com/hax/yuku/commit/0d3fa61b48d938147581b4be8d2492f105376ac4)）。对 [`67f3a83f`](https://github.com/hax/yuku/commit/c6a8602044e2c2c316c523d234ce084e6ff882b7) 的**直接**五项中，两项触线：合法 TS 解析（关闭词元输出）校正 **+2.384 pp [0.711, 4.417]**；脱离源码完整打印 **+1.349 pp [0.506, 1.836]**。未做累计测试。 |
| **7. 类和成员的装饰器、修饰符次序（G2）**：按书写次序保留实际出现的前缀，包括重复、错序、非法 `async` 字段；字段不是异步方法。 | 全量表示 [`8251aaa7`](https://github.com/hax/yuku/commit/1202c1a81cd0146710b00faeb4722cd2db6e709f) 对 [`65032208`](https://github.com/hax/yuku/commit/5cc025fe141056747e82d12783c5480e4bf3ef1a) 的**直接**八项中三项触线。仅在错误时建立有序列表的 [`c83aba25`](https://github.com/hax/yuku/commit/1bfbd232ad1054c88e15236ec791aceefc61aa3b) 直接八项未触线，但**累计** 48 轮 A1、B 明确变慢。[`f2db0113`](https://github.com/hax/yuku/commit/7820e997686153b859bc00490b4bf13693fd5f05) 的**直接**合法装饰 JS（关闭词元输出）仍多 **2.025 µs [0.228, 3.470]**。最后一个从错误边界重新实现的原型**未提交**，同一输入解析比 [`65032208`](https://github.com/hax/yuku/commit/5cc025fe141056747e82d12783c5480e4bf3ef1a) 多 2.736 µs；延期。 |
| **8. 直接声明或本地导入绑定中的私名**：保留 `const #x`、函数名及 `import {p as #local}` 的 `#` 和绑定，不与普通 `x` 或类私有成员混同。 | [`8a7bd2b5`](https://github.com/hax/yuku/commit/40139e41fef55006f316df4058879888b43432c7) 的定向检查区分了实际导入绑定与普通 `x`。对 [`67f3a83f`](https://github.com/hax/yuku/commit/c6a8602044e2c2c316c523d234ce084e6ff882b7) 的**直接**六项有一项触线：合法 TS 普通函数声明、关闭词元输出，校正 **+3.175 pp [1.172, 6.093]**。未做累计测试；旧 [`713bffa0`](https://github.com/hax/yuku/commit/6178e44c7ea9ab38faa0e94f83665b43701fa22b) 触线的是导入输入，不是此次输入。 |
| **9. 顶层具名导出函数在 EOF 缺 `}`**：`export function f(){const y=1;` 应保留导出、函数体和 `y`；非导出的普通声明已有恢复。 | [`d31a8078`](https://github.com/hax/yuku/commit/374708d0ac1404274cc78b9911e16ae808f7a765) 对 [`1a5e3cae`](https://github.com/hax/yuku/commit/25c51766eb48f4302852904888c56e958ec9c3e2) 的合法具名导出函数**直接**两项均触线。后继 [`a72fa508`](https://github.com/hax/yuku/commit/255d1d746b4e85746cc7968267241794646d1eda) 把函数名检查移到确有错误之后，直接四项未触线；但**累计** 48 轮 A0 **+1.328% [1.039, 1.467]** 明确变慢，A1、B 未定，未做 96 轮。该结果不是对旧候选与新候选直接测速。 |

### 原清单第 10 项：有实现，性能未定

**10. 模块对外的裸私名。** `import {#p as local}` 和 `export {local as #p}` 要保留与字符串 `"#p"` 不同的对外名；该名不是本地绑定。[`260156eb`](https://github.com/hax/yuku/commit/072e859110af985a909f17baf5ea6cdf4171716d)（早期 [`511e7681`](https://github.com/hax/yuku/commit/b1e3b43f63ee658b8985004e2e8602aed2c12116)）对 [`67f3a83f`](https://github.com/hax/yuku/commit/c6a8602044e2c2c316c523d234ce084e6ff882b7) 的直接六项均未触线；累计 96 轮 A0 **+1.158% [0.950, 1.339]** 跨过 +1% 门槛，A1、B 通过。**未达到集成条件，但没有明确变慢的结论。**

### 原清单第 11–15 项：有实现，有具体的正确性反例

| 项目及目标 | 为什么停在这个实现 |
| --- | --- |
| **11. 括号起始的继承项**：`interface I extends (typeof A) { x: number }` 要保 `typeof` 表达式、接口体和诊断。 | [`6e795181`](https://github.com/hax/yuku/commit/59790ad0e45c3b8a33991a88f646b794e0480b22) 能处理闭合主例，但遇未闭接口或坏列表会丢原本可保的后继。`bfbb0fb2` 与它的产品代码相同，不是另一种实现。另行讨论的预判方案未构建：仅凭词元类别不能排除转义关键字或方言诊断；等读完再放弃，又已越过后继。停止原因是正确性，不是性能。 |
| **12. `super` 继承项和转义拼写**：`implements super` 应保 `Super`；原本是转义标识符时不能变成 `Super`。 | [`fd89e44b`](https://github.com/hax/yuku/commit/be6cd0f99f50c938da9f69bcd8de3141cc9aed76) 脱离源码打印后再解析，把转义 Identifier 变成 `Super`，连引用也变了。两种不同位置的转义在现有独立 AST 中完全相同，无法据此还原原写法。未选择伪造转义或扩展公开 AST。 |
| **13. 私名形参**：`function f(#x: number, x: number){return x;}` 要保两个不同的绑定。 | [`567366e8`](https://github.com/hax/yuku/commit/3a11aae8f54b876e22d2394b95659db99a16190c) 的完整函数能区分角色，但 JS 缺体时会新建无体函数，未闭函数体时会丢同输入原本保住的 `inner`、`after`。还需区分未写体、体未闭和合法 TS 重载，不能用普通顶层函数 EOF 的结果代替。 |
| **14. 解构中的私有属性键**：`const {#x: local}=obj` 应有私有键和独立的 `local` 绑定，不给键建绑定。 | [`fd5a5a35`](https://github.com/hax/yuku/commit/840cad425eb28b4c28f65530907f4496543cb308) 会接纳非法绑定目标；[`64c2d8c1`](https://github.com/hax/yuku/commit/f1c266bfa5225138b5f772cdc1df60bae3b826b7) 有严格模式及外层声明不完整的反例。[`50e805c0`](https://github.com/hax/yuku/commit/b9b41405fe13b30fb0bbb67db4993f49100d9cb8) 修了严格模式子例，但没有解决 `},`、`} = ,` 后原本可保的声明在旧复合对照中消失的问题。不同于已经进入回放线的右侧绑定值 `{p: #x}`。 |
| **15. 通用 `@` 语句重同步**：解析失败后把装饰声明交回它实际所属的语句列表。 | [`036a0bf2`](https://github.com/hax/yuku/commit/172ef4368362a6ffca69a42be9a8f4226921113f) 越过了内层块或 `case`，把 `@dec class C {}` 的 `C` 错建在函数体，并可能把后继 `after` 留到全局。在错误层级建绑定比漏掉声明更糟。未做累计性能测试；已支持的 `throw;` 就地结束语句，不是通用扫描。 |

### 原清单第 16–17 项：有设计或旧线参考，无可运行的独立候选

**16. 接口继承项 `interface I extends ns.A[] {}`。** 目标是保接口、零宽缺失下标及相应诊断，不改合法类型 `A[]`。普通表达式 `obj[]` 已可恢复；先经调用的 `ns.A()[]` 也能进入共享表达式解析，但不等同于裸名后直接写 `[`。若直接放行，会同时接纳 `[0]` 等非空下标；缺 `]`、复合诊断、未闭接口后的下一个声明也各有不同的归属。第 1 项只处理约定的干净头部，不是这组复合输入的结果。**无本项候选 SHA。**

**17. JS/JSX 中出现 TS 枚举声明（R07）。** 目标是为直接顶层、头部明确的 `enum E {…}` 保树并报告 TS 专用语法，而不改变 `enum;` 或 `enum()`。现有窄草稿未构建：虽只向前看两个词元辨认声明头，枚举体或初始化式失败却会回到开头重读整段；直接套用 TS 入口还可能意外接纳 JS 私有枚举键。**无独立候选 SHA**；`0a6adc06`、[`9a097f65`](https://github.com/hax/yuku/commit/9a097f65b986fe7f1e6db837dbb6e56439f28318) 仅是范围更宽的旧线参考，不是本项实现结果。

### 清单之外：有独立结果或明确延期的范围

| 目标 | 已有工作、停止原因或仍需决定的事项 |
| --- | --- |
| **阶段 5 B：坏类成员不能吞掉下一成员或改变作用域** | [`5cede21d`](https://github.com/hax/yuku/commit/b8986d5db9ecb0b0129e47dd1b7b8da36343894d)、[`36be3a9c`](https://github.com/hax/yuku/commit/cd7e2b8561661dc62a8192cacd10ac8111ad8d7a) 实现的是**省略整个坏方法**：保住类、后续字段 `tail`、函数内的 `after`，不为省略的方法制造绑定。后者功能检查通过，对 [`cb3f93af`](https://github.com/hax/yuku/commit/b44ec0151cdc1200d9e7a39044e3abb0f777a1e0) 的直接合法六项未分离出回退；固定上游至 [`36be3a9c`](https://github.com/hax/yuku/commit/cd7e2b8561661dc62a8192cacd10ac8111ad8d7a) 的**累计** 48 轮 B **+1.72% [1.49, 2.02]** 明确变慢。早期 [`5cede21d`](https://github.com/hax/yuku/commit/b8986d5db9ecb0b0129e47dd1b7b8da36343894d) 累计 96 轮是 A0 通过、A1 和 B **未定**，不是明确变慢。后续已选**保方法，只略去键注解**（第 5 项），不能把旧方案当成该目标的实现。 |
| **类成员修饰词的独立前置优化** | [`19585ee0`](https://github.com/hax/yuku/commit/16597db775744ba2400b7059d0742b83deded37e) 只去重复预读，不提供 G2 的有序前缀。对 [`65032208`](https://github.com/hax/yuku/commit/5cc025fe141056747e82d12783c5480e4bf3ef1a) 直接八项未触线；累计 96 轮 A0 **+0.899% [0.688, 1.321]** 未定，非明确变慢。 |
| **对象字面量私有键；普通接口键以外的形态** | 对象表达式、解构及箭头参数共用读取属性的入口；最终角色不同，延后报错也不能找回已丢的后继。没有可单独交付的对象键候选，[`c795b23e`](https://github.com/hax/yuku/commit/c795b23e64322d274fe44da3400acc624147c4e3) 只是混合旧实现。接口的普通未转义属性、方法私键已进入回放线；accessor、`readonly`、转义键等不能由此推作完成。 |
| **空或重复的继承子句、缺失基类** | `class C extends A extends B {}` 只有一个 `superClass` 槽可用；空的 `implements` 或接口 `extends` 同样不能打印成没写过子句。缺失基类与根本没写 `extends` 也须区分。待 AST 和打印规则，不重放 #54 的专用拆句。 |
| **箭头、rest 和函数体的其他形态** | #33 非末位 rest 的真实顺序、`const v=(...xs)` 的不完整箭头，缺少能保留书写事实的表示。跨行 `=>` 是覆盖边界，未作为独立恢复交付。[`1a5e3cae`](https://github.com/hax/yuku/commit/25c51766eb48f4302852904888c56e958ec9c3e2) 仅恢复直接、未导出、非 async 顶层函数在 EOF 缺 `}` 的干净体，不泛化到方法、箭头或所有嵌套与导出。#57 的变量缺初值已在 [`d3647ed7`](https://github.com/hax/yuku/commit/da0b83e3701de218909d428ea1108a8a5fb1435b)，不要与不完整箭头混列。 |
| **诊断兼容，另行跟踪** | 无括号断言作解构写入目标、语句块后紧接 `=` 的解构提示、TS 的 `o?.#x` 及 `for-in/of` 头部诊断，不以改坏现有树来模仿级联报错；对象重名/重载规则、可选语言开关也不属于这轮恢复。#26、#61 的特例及 #60 的单独优化不作为未实现的承诺。 |

若重开某一项，请注明**具体提交、同一输入下应保留的树与后继、相邻的合法反例**。涉及性能时，请另列比较的两个端点、工作负载和区间；不要拿不同批次的累计数相减，也不要把旧候选的结果移给新实现。

清理前又核出了四处本地工作层：继承项旧稿、参数修饰符解码器旧稿，以及两处基线不同的修饰符计数对照。三份不同的精确差分、四个基线和还原方法见[归档索引的补充工作层](https://github.com/hax/yuku/blob/archive/parser-recovery-20261231/README.md#清理前的补充工作层)。它们不是新增的四项产品功能。
