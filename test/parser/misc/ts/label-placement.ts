// #30：label 后面不能跟一条声明语句（TS1344，锚在 label 上）；
// 块本身是语句，块内的命名空间照常报 TS1235。
label1: abstract class AbstractClass {}      // tsc: TS1344
label2: class ClassDeclaration {}            // tsc: TS1344
label3: function FunctionDeclaration() {}    // tsc: TS1344
label4: async function AsyncFunction() {}    // tsc: TS1344
label5: namespace NamespaceDeclaration {}    // tsc: TS1344 and TS1235
label6: declare class DeclaredClass {}       // tsc: TS1344 and TS1184
label7: enum EnumDeclaration {}              // tsc: TS1344
label8: interface InterfaceDeclaration {}    // tsc: TS1344
label9: type TypeAlias = 1                   // tsc: TS1344
label10: const constant = 1                  // tsc: TS1344
label11: var variable = 1                    // tsc: TS1344

label12: { namespace InBlock {} }            // tsc: TS1235 -- 块不是声明
label13: for (;;) break                      // tsc: silent
