// TSX 的 heritage 表达式经共享 LHS 读成 JSX，再按继承项限制报告。
interface I extends <X/> { x: number }
class C implements <Y/> { m() {} }
