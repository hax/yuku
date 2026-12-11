// An `export` in a statement position is a modifier of the declaration it wraps,
// so tsc reports TS1184 on the keyword; the export declaration rules only cover
// the forms that carry no declaration of their own.
{ export class InBlock {} }                // tsc: TS1184
{ export declare class InDeclareBlock {} } // tsc: TS1184
{ export abstract class InAbstractBlock {} } // tsc: TS1184
{ export interface InInterfaceBlock {} }   // tsc: TS1184
{ export const inConstBlock = 1; }         // tsc: TS1184
{ export import alias = Missing; }         // tsc: TS1232 and TS2503
{ export {} }                              // tsc: TS1233
{ export * from "m"; }                     // tsc: TS1233 and TS2307
{ export default 1; }                      // tsc: TS1258
{ export default class InDefault {} }      // tsc: TS1184
{ export declare module "m" {} }           // tsc: TS1234 and TS2668
{ export namespace InNamespace {} }        // tsc: TS1235

function inFunction() { export class InFunction {} }     // tsc: TS1184
class WithMethod { m() { export {} } }     // tsc: TS1233
if (true) export {}                        // tsc: TS1233
