super; next();
super
next();
if (flag) super;
next();
let value = super;
function f() { super; super.x; super(); }
class C { m() { super; next(); } }
class D extends B { constructor() { super(); } m() { super.x; } }
const object = { m() { super.x; } };
super + 1; next();
super = 1; next();
super?.x; next();
super, next();
f(super); next();
