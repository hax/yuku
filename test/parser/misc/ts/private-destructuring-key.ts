const {#x: local} = obj;
const {#x:local} = obj;
const {#a: a, b: c} = obj;
const {#r: rest} = obj;
const {#t: trailing,} = obj;
class C { #x = 1; m(obj) { const {#x: local} = obj; return local; } }
function f(){ const {#x: local} = obj; return local; }
for (const {#w: item} of items) {}
export const {#e: exported} = obj;
declare const {#i: declared}: any;
const {x: valid} = obj;

const {#s} = obj;
const {p: #value} = obj;
const {#\u0078: escaped} = obj;
const {[#c]: computed} = obj;
const {a: {#n: nested}} = obj;
const {#x, ...rest} = obj;
const o = {#x: 1};
interface I { #x: number; }
const arrow = ({#a: local}) => local;
function param({#b: local}) { return local; }
type F = ({#b: local}) => void;
({#c: local} = obj);
const {#x: local = 1} = obj;
const {#x: local.foo} = obj;
const {#x: local += b} = obj;
const {#x: if} = obj;
const {#x: eval} = obj;
const {#x: arguments} = obj;
const {#x: \u0065val} = obj;
const {#x: async} = obj;
const {#x: "local"} = obj;
