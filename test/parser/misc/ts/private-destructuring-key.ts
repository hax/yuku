const {#x: local} = obj;
let {#y: other} = obj;
var {#z: third} = obj;
const {#d: withDefault = 1} = obj;
const {#n: nestedValue} = obj;
const {#v: {a}} = obj;
for (const {#w: item} of items) {}
export const {#e: exported} = obj;
declare const {#i: declared}: any;

class C { #x = 1; m(obj) { const {#x: local} = obj; return local; } }
function f(){ const {#x: local} = obj; return local; }

const {x: valid} = obj;
const {#s} = obj;
const {p: #value} = obj;
const {#\u0078: escaped} = obj;
const {[#c]: computed} = obj;
const {#x:} = obj;
const {a: {#n: nested}} = obj;
const {#x, ...rest} = obj;
const o = {#x: 1};
interface I { #x: number; }
const arrow = ({#a: local}) => local;
function param({#b: local}) { return local; }
({#c: local} = obj);
