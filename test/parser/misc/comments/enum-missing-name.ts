// 缺名 enum 的零宽 id 在 enum 关键字末尾；注释按既有 host 归属，不丢。
enum /*c*/ { A }
enum /*d*/
{ B }
enum // e
{ C }
