// 数字后紧接标识符：数字先交出，后缀用正常 lexer 读成自己的 token。
// 十进制后缀在整段标识符上报 TS1351；语句/列表仍走各自的通用边界。
123abc;
const x = 123abc;
f(123abc);
[123abc];
({ x: 123abc });
let 123abc;

// 小数、指数和 bigint 是同一规则
1e3foo;
1.2foo;
.5foo;
123.abc;
123nfoo;

// 关键字后缀交给外层按普通 token 读取
123in x;
123instanceof x;
123as any;

// 非 ASCII 和转义标识符也是后缀；转义后缀不报 TS1351
123π;
123\u0061bc;

// 进制与遗留八进制只保留 token 边界，不报 TS1351
0x10k;
01z;
01n;
0x10nfoo;

// 合法对照
123..toString();
123 .toString();
123n.toString();
1_000;
1e+10;
123.5;
0b11n;

// 中间有空白或注释就不是后缀
123 abc;
123/*c*/abc;
