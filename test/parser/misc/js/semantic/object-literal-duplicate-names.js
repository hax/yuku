// A JavaScript file carries tsc's duplicate name rules only with tsRules: "on".
const methods = { m() { return 1; }, m() { return 2; } };
const properties = { a: 1, a: 2 };
const accessors = { get g() { return 1; }, get g() { return 2; } };
