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

// tsc: no diagnostic -- 'abstract' is a class modifier, not an ambient one
function i() {
  abstract class A { }
}

// tsc: no diagnostic
{
  abstract class B { }
}

// tsc: no diagnostic
if (true) abstract class G { }

// tsc: no diagnostic
for (;;) abstract class D { }

// tsc: TS1184 -- a 'declare' is still a misplaced modifier
{
  declare abstract class E { }
}

// tsc: TS1184
if (true) declare abstract class F { }
