// JS 的配对 [] 缺索引同规则：computed member 保留、无空名 reference
obj[];
obj[] = 1;
obj[]++;
++obj[];
delete obj[];
a?.[];
(obj[]);
[obj[]];
obj[0];
a?.[0];
