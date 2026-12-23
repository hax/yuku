// JSX 是合法 default 表达式，不应被缺值判断截断。
export default <X/>;
const el = <Y>{1}</Y>;
