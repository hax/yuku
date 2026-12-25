class ImplementsBareSuper implements super { m() {} }
class ImplementsSuperThenName implements super, Name { m() {} }
class ImplementsSuperTypeArgs implements super<T> { m() {} }
class ImplementsSuperMember implements super.X { m() {} }
class ImplementsSuperMemberTypeArgs implements super.X<T> { m() {} }
interface InterfaceBareSuper extends super { x: number }
interface InterfaceSuperTypeArgs extends super<T> { x: number }
interface InterfaceSuperMember extends super.X { x: number }
class ExtendsBareSuper extends super { m() {} }
class ExtendsSuperTypeArgs extends super<T> { m() {} }
class ExtendsSuperMember extends super.X { m() {} }
class ImplementsSuperCall implements super() { m() {} }
class ImplementsSuperComputed implements super[0] { m() {} }
class ImplementsSuperOptional implements super?.X { m() {} }
class ImplementsSuperBinary implements super + X { m() {} }
class ValidSuperClass extends Base { m() { super.x; } constructor() { super(); } }
const validSuperObject = { m() { super.x; } };
super<T>();
next();
class EscapedSuper implements sup\u0065r { m() {} }
class EscapedSuperTypeArgs implements supe\u0072<T> { m() {} }
class EscapedSuperMember implements sup\u0065r.X { m() {} }
class ImplementsDanglingDot implements super. { m() {} }
const afterDanglingDot = 1;
interface InterfaceDanglingDot extends super. { x: number }
const afterInterfaceDanglingDot = 1;
class ImplementsDanglingDotMember implements super.X. { m() {} }
const afterDanglingDotMember = 1;
class ImplementsDanglingDotDeep implements super.X.Y. { m() {} }
const afterDanglingDotDeep = 1;
