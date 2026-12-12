// 名字与点分名在 ambient 文件顶层保持沉默。
declare const Target: { Inner: number };
export = Target.Inner;
