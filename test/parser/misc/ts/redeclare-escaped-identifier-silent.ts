// 转义写法与解码后同名的另一条声明：名字相同才是冲突，这里换成不同名字，应当沉默。
class Silent { static \u0078 = 1; }
namespace Silent { export var other = 2; }

export const \u0079 = 1;
export { other as y2 };
const other = 2;
