// Duplicate names in one object literal. Each line pins what tsc 7.1.0-beta
// reports: two methods are a duplicate identifier at each name, two properties
// are one message at the second name, and a getter with a setter is legal.

// method x method
const methods = { m() { return 1; }, m() { return 2; } };

// property x property
const properties = { p: 1, p: 2 };
const threeProperties = { t: 1, t: 2, t: 3 };

// method x property, in both orders
const methodThenProperty = { q() { return 1; }, q: 2 };
const propertyThenMethod = { r: 1, r() { return 2; } };

// the same accessor twice
const getters = { get g() { return 1; }, get g() { return 2; } };
const setters = { set s(v: number) {}, set s(w: number) {} };

// a property beside an accessor
const getThenProperty = { get h() { return 1; }, h: 2 };
const propertyThenSetter = { i: 1, set i(v: number) {} };

// the getter and setter pair is legal, so the second getter is the duplicate
const getSetGet = { get j() { return 1; }, set j(v: number) {}, get j() { return 2; } };

// a conflicting member does not stop the name from conflicting: the method here
// keeps the name a duplicate for the setter
const methodGetSet = { l() { return 1; }, get l() { return 2; }, set l(v: number) {} };
const getPropertySetSet = { get o() { return 1; }, o: 2, set o(v: number) {}, set o(w: number) {} };

// tsc stops the grammar check of the whole literal at that conflict, while its
// binder still reports the duplicate property names
const getSetPropertyProperty = { get k() { return 1; }, set k(v: number) {}, k: 1, k: 2 };

// the name repeats, not the spelling
const stringAndIdentifier = { "n"() { return 1; }, n() { return 2; } };
const escapedString = { "\u0061": 1, a: 2 };
const numberAndString = { 1: 1, "1": 2 };
const numberValues = { 1e3: 1, 1000: 2 };
const numberMethods = { 1e3() { return 1; }, 1000() { return 2; } };

// each name is a group of its own
const twoGroups = { a: 1, a: 2, b: 1, b: 2 };

// __proto__ is a property like any other to this rule, besides its own
const proto = { __proto__: null, __proto__: null };
