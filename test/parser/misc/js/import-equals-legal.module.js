// 名字叫 `type` 的默认导入、动态 import 与 `import.meta` 都不是 import 别名。
import type from "m";
const dynamic = import("m");
const meta = import.meta;
