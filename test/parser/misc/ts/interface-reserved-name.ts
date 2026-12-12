// #26: 保留字当接口名。tsc 解析成 interface 声明、名字的错误留给类型检查
// （TS2427），所以声明要进树，后面的接口也照常解析。
interface void {}
interface After {}
