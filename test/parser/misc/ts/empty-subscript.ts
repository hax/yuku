// 配对的 [] 明确缺索引：零宽空名 IdentifierReference 占住 property，
// 打印保留 []，不产生空名 reference。
obj[];
obj[] = 1;
obj[]++;
++obj[];
delete obj[];

a?.[];
(obj[]);
[obj[]];

// 类型位置的 A[] 仍是数组类型，不走表达式恢复
type T = A[];

// 合法对照
obj[0];
a?.[0];
type U = A[0];
