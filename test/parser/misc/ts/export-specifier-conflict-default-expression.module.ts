// export default 表达式导出值面，与同名说明符冲突。
export default 1;
const value = 1;
export { value as default };
