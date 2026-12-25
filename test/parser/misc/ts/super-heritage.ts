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
