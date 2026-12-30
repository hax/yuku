// 坏转义后缀：局部诊断/恢复允许与父不同，后续声明必须保住
123a\u00Q1; const after=2;
0x1aZ\u00Q1; const after=2;
123a\u00Q1;
const after=2;
123\u{00Q1}; const after=2;
