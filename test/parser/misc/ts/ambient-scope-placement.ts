// A script file, so a global augmentation is outside an external module.
// tsc: TS2669
declare global { }

// tsc: TS2669 and TS2670
global { }

// tsc: TS2669 -- a namespace is not an ambient module declaration
namespace N {
  declare global { }
}

// tsc: TS1234
function f() {
  declare module "m" { }
}

// tsc: TS1234 and TS2670
{
  global { }
}

// tsc: TS1234 and TS2670
if (true) global { }

// tsc: TS1184 -- modifiers belong on module elements only
function g() {
  declare const x = 1;
}

// tsc: TS1184
if (true) declare class C { }

// tsc: TS1184
for (;;) declare var y: number;

// tsc: TS1184 -- an exported declaration is reported on 'export'
function h() {
  export declare var z: number;
}
