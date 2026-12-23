// `;`、换行 `;` 与块结束都是明确缺默认值：保留导出与零宽占位。
export default ;
export default
;
function f() {
  export default
}
export default
const after = 1;

// 下一条语句从关键字开始：默认导出在它之前结束，不吞该语句。
export default
if (after) { }

// 分号收尾的缺值导出可让 if 的 else 正常归属；中间另有声明时 else 不挂回。
if (after) export default ;
else { }
if (after) export default var afterVar;
else { }

// 合法 default 值：换行、动态 import、import.meta 与 contextual name 不被截断。
export default
import("m");
export default import.meta;
export default type;
