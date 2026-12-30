import { afterAll, describe, expect, test } from "bun:test";
import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { Core, parse, print, type ParseOptions, type SourceFile } from "yuku";
import { astDiffPath } from "../ast-helpers-for-test";
import { corpusAndProjectFiles, corpusPresent, forEachCorpusFile } from "../corpus";

const packages = new URL("../../npm/", import.meta.url);
const addon = `${process.platform}-${process.arch}/yuku.node`;
const shipsAddon = existsSync(new URL(addon, packages));
const wasm = new WebAssembly.Module(readFileSync(new URL("wasm/yuku.wasm", packages)));
const core = new Core({ wasm });
const root = fileURLToPath(new URL("../..", import.meta.url));
const SAMPLE_MAX = 8;
const ANALYZE_EVERY = 8;

function child(script: string): string {
  const run = Bun.spawnSync(["bun", "--eval", script], { cwd: root });
  expect(run.stderr.toString()).toBe("");
  return run.stdout.toString();
}

function summary(file: SourceFile, options: ParseOptions): unknown {
  return {
    unread: [print(file).code, print(file, { minify: true, sourceMap: true }).map],
    program: file.program,
    comments: file.comments,
    diagnostics: file.diagnostics,
    tokens: options.tokens === true ? tokensOf(file) : null,
    semantic: options.analyze === true ? semanticOf(file) : null,
    printed: [print(file).code, print(file, { minify: true, sourceMap: true }).map],
    analyzed: options.analyze === true ? (file.reanalyze(), semanticOf(file)) : null,
  };
}

function tokensOf(file: SourceFile): [number, number, number, string][] {
  const out: [number, number, number, string][] = [];
  const { tokens } = file;
  for (let i = 0; i < tokens.length; i++) {
    out.push([tokens.kind(i), tokens.start(i), tokens.end(i), tokens.text(i)]);
  }
  return out;
}

function semanticOf(file: SourceFile): unknown {
  return {
    scopes: file.scopes.map((scope) => [scope.kind, scope.node.start, scope.parent?.id ?? -1]),
    bindings: file.bindings.map((binding) => [binding.name, binding.flags, binding.scope.id]),
    references: file.references.map((reference) => [
      reference.name,
      reference.node.start,
      reference.binding?.id ?? -1,
      reference.isWrite,
    ]),
    imports: file.imports.map((entry) => [entry.kind, entry.name, entry.specifier]),
    exports: file.exports.map((entry) => [entry.kind, entry.name, entry.specifier]),
  };
}

function agrees(source: string, options: ParseOptions): string | null {
  const native = summary(parse(source, options), options);
  const fallback = summary(parse(source, { ...options, core }), options);
  return astDiffPath(native, fallback, "result");
}

describe.skipIf(!shipsAddon)("the Node-API addon", () => {
  test("a malformed call throws", () => {
    const raw = require(fileURLToPath(new URL(addon, packages)));
    expect(() => raw.parse("a;")).toThrow("Node-API");
    expect(() => raw.parse("a;", 0xffff_ffff)).toThrow("malformed");
  });

  test("loads for this platform and parses in place of WebAssembly", () => {
    const loaded = child(`
      const dlopen = process.dlopen;
      const paths = [];
      const calls = [];
      process.dlopen = function (module, path, ...rest) {
        paths.push(path);
        dlopen.call(this, module, path, ...rest);
        module.exports = Object.fromEntries(
          Object.entries(module.exports).map(([name, entry]) => [
            name,
            (...args) => (calls.push(name), entry(...args)),
          ]),
        );
      };
      const { parse, print } = await import("yuku");
      parse("a;").program;
      const file = parse("let b;", { analyze: true });
      file.scopes;
      print(file);
      file.reanalyze();
      print(file);
      const inlined = require.resolve("./npm/yuku/dist/wasm/inline.js") in require.cache;
      console.log(JSON.stringify({ paths, calls, inlined }));
    `);
    const { paths, calls, inlined } = JSON.parse(loaded) as {
      paths: string[];
      calls: string[];
      inlined: boolean;
    };
    expect(inlined).toBe(false);
    expect(paths).toHaveLength(1);
    expect(paths[0]!.replaceAll("\\", "/").endsWith(addon)).toBe(true);
    expect(calls).toEqual(["parse", "analyze", "printSource", "analyzeTree", "printTree"]);
  });

  test("agrees with WebAssembly under every option", () => {
    const sources = [
      "const café = '☕'; // ünïcödé\nlet 😀x = `𝒳${café}`, re = /é+/u;",
      "/* 中文 */ import { 名 as n } from './模块'; export { n as 名前 };",
      `const lone = "${String.fromCharCode(0xd800)}", after = lone;`,
      "const a = <p title='ü'>Grüße {a} 👋</p>;",
      "let é = ;",
      "let a = 1; let a = 2; with (a) {}",
      "function f<T>(this: Window, x?: T): asserts x is T { return (x as any)!; }",
      "",
    ];
    const variants: ParseOptions[] = [
      { lang: "tsx" },
      { lang: "tsx", tokens: true, attachComments: true },
      { lang: "tsx", analyze: true, semanticErrors: true },
      { lang: "jsx", sourceType: "script", preserveParens: false },
      { lang: "ts", sourceType: "commonjs", analyze: true, tokens: true },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
  });

  test("agrees with WebAssembly on unnamed enum recovery through reanalysis and print", () => {
    const sources = [
      `enum { A, B = A }\nconst after = 1;`,
      `export enum { A };\nconst foo = 1;\nexport { foo as "" };`,
      `enum /*c*/ { A }\nconst after = 1;`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
  });

  test("agrees with WebAssembly on recovered private break/continue labels", () => {
    const sources = [
      `x: { break #x; }`,
      `x: { continue #x; }`,
      `outer: for (;;) { break #x; continue #x; }`,
      `x: { break x; }\nouter: for (;;) { continue outer; }`,
      `outer: for (;;) { break\n#x; }`,
      `x: { break #\\u0078; }`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) {
        expect(agrees(source, options)).toBeNull();
        const native = parse(source, options);
        const fallback = parse(source, { ...options, core });
        expect(print(structuredClone(native.program)).code).toBe(
          print(structuredClone(fallback.program)).code,
        );
      }
    }
  });

  test("agrees with WebAssembly on recovered private module external names", () => {
    const sources = [
      `import {#p as local} from "m";`,
      `import {#p as from} from "m";`,
      `import {#p as type} from "m";`,
      `import {#p as async} from "m";`,
      `import {#p as of} from "m";`,
      `import {#p as if} from "m";`,
      `import {#p as await} from "m";`,
      `import {#p as let} from "m";`,
      `import {#p as static} from "m";`,
      `import {#p as yield} from "m";`,
      `import {#p as interface} from "m";`,
      `import {#p as eval} from "m";`,
      `import {#p as arguments} from "m";`,
      `import {#p as fr\\u006fm} from "m";`,
      `const local = 1; export {local as #p};`,
      `export {local as #p} from "m";`,
      `import {"#p" as local} from "m"; export {local as "#p"};`,
      `import {#p} from "m";`,
      `export {#p};`,
      `export {#p as local};`,
      `import {#p as #local} from "m";`,
      `export {#local as #p};`,
      `import {p as #local} from "m";`,
      `export * as #p from "m";`,
      `export type {local as #p} from "m";`,
      `export {type T as #p} from "m";`,
      `export {type T as #p};`,
      `import type {#p as local} from "m";`,
      `import {type #p as local} from "m";`,
      `export {type as #p};`,
      `import {#\\u0070 as local} from "m";`,
      `export {local as #\\u0070};`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) {
        expect(agrees(source, options)).toBeNull();
        const native = parse(source, options);
        const fallback = parse(source, { ...options, core });
        expect(print(structuredClone(native.program)).code).toBe(
          print(structuredClone(fallback.program)).code,
        );
      }
    }
    for (const options of [
      { lang: "js", analyze: true, semanticErrors: true },
      { lang: "jsx", analyze: true, semanticErrors: true },
    ] as ParseOptions[]) {
      expect(agrees(`import {#p as local} from "m";`, options)).toBeNull();
      expect(agrees(`import {"#p" as local} from "m";`, options)).toBeNull();
      expect(agrees(`export {local as #p};`, options)).toBeNull();
      expect(agrees(`const local = 1; export {local as "#p"};`, options)).toBeNull();
    }
    for (const options of [
      { lang: "tsx", analyze: true, semanticErrors: true },
      { lang: "dts", analyze: true, semanticErrors: true },
    ] as ParseOptions[]) {
      expect(agrees(`import {#p as local} from "m";`, options)).toBeNull();
    }
    for (const options of [
      { lang: "dts", analyze: true, semanticErrors: true },
      { lang: "ts", sourceType: "script", analyze: true, semanticErrors: true },
      { lang: "ts", sourceType: "commonjs", analyze: true, semanticErrors: true },
    ] as ParseOptions[]) {
      for (const source of [
        `import {#p as eval} from "m";`,
        `import {#p as let} from "m";`,
        `import {#p as local} from "m";`,
        `export {local as #p};`,
      ]) {
        expect(agrees(source, options)).toBeNull();
      }
    }
  });

  test("agrees with WebAssembly on interface private member keys", () => {
    const sources = [
      `interface I { #p: number; #m(): void; x: number; }`,
      `interface I { #m<T>(x: T): T; x: number; }`,
      `interface I { #m<T(): void; y: number }`,
      `interface I { m<T(): void; y: number }`,
      `interface I { /*lead*/ #m<T>(x: T): T; // tail
  x: number; }`,
      `interface I { #p?: number; x: number; }`,
      `interface I { readonly #p: number; x: number; }`,
      `interface I { readonly #m(): void; x: number; }`,
      `interface I { readonly #\\u0070: number; x: number; }`,
      `interface I { get #g(): number; set #s(v: number); }`,
      `interface I { #constructor: number; #constructor(): void; }`,
      `interface I { [#x]: number; x: number; }`,
      `interface I { #\\u0070: number; x: number; }`,
      `type T = { #p: number; x: number };`,
      `const o = {#x: 1, y: 2};`,
      `const {#x: local} = obj;`,
      `class C { #x = 1; #m() {} }`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) {
        expect(agrees(source, options)).toBeNull();
        const native = parse(source, options);
        const fallback = parse(source, { ...options, core });
        expect(print(structuredClone(native.program)).code).toBe(
          print(structuredClone(fallback.program)).code,
        );
      }
    }
  });

  test("agrees with WebAssembly on recovered private enum member names through reanalysis and print", () => {
    const sources = [
      `enum E { #x = 1, y = 2 }`,
      `enum F { #first, #second = 2 }\nconst after = 1;`,
      `declare enum D { #d = 1 }`,
      `enum E { #\\u0078 = 1, y = 2 }`,
      `enum E { [#x] = 1, y = 2 }`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) {
        expect(agrees(source, options)).toBeNull();
        const native = parse(source, options);
        const fallback = parse(source, { ...options, core });
        expect(print(structuredClone(native.program)).code).toBe(
          print(structuredClone(fallback.program)).code,
        );
      }
    }
  });

  test("agrees with WebAssembly on missing initializers through reanalysis and print", () => {
    const sources = [
      `let x = ;\nlet y = , z = 1;\nlet plain;`,
      `function f() { let x = }\nconst after = 1;`,
      `let x = /*c*/ ;`,
      `for (let x = ;;) {}`,
      `for (let v of []) {}\nfor (const k in {}) {}`,
      `let eof =`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
  });

  test("agrees with WebAssembly on missing throw arguments through reanalysis and print", () => {
    const sources = [
      `throw ;\nconst after = 1;`,
      `function f() { throw ;\n  after(); }`,
      `throw\nnext();`,
      `throw\n@dec class C {}`,
      `function f() { switch (k) { case 1: throw ;\n  after(); break; case 2: throw\n  @dec class C {}\n  break; } }`,
      `throw\n;\nafter();`,
      `function f() { throw }`,
      `function f() { throw value; return; }`,
      `throw /*c*/ ;\nconst after = 1;`,
      `throw // c\nnext();`,
      `throw 1 + ;`,
      `throw; 'unterminated`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
  });

  test("agrees with WebAssembly on missing comma operands through reanalysis and print", () => {
    const sources = [
      `let x = (a,);\nconst after = 1;`,
      `let x = (a, b,);\nconst real = (a, b);`,
      `(a,);\nfunction f() { return (a,); }\nif ((a,)) {}`,
      `function f([(a,)] ) {}`,
      `function f(x = (a,)) {}\nconst o = { value: (a,) };`,
      `obj[(a,)];\nswitch (x) { case (a,): break; }`,
      `for ((a,) of xs) {}`,
      `let x = (a, /*c*/);`,
      `f(a,);\nconst arrow = (a,) => a;\nconst array = [a,];`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
    expect(
      agrees(`const x = <div>{(a,)}</div>;`, {
        lang: "tsx",
        analyze: true,
        semanticErrors: true,
        preserveParens: false,
      }),
    ).toBeNull();
  });

  test("agrees with WebAssembly on confirmed arrows with missing defaults", () => {
    const sources = [
      `const f = (a, x: number = ) => x;`,
      `const g = (x: number = ) => x;`,
      `const h = async (a, x: number = ) => x;`,
      `const c = (a, x: number = /*c*/) => x;`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
  });

  test("agrees with WebAssembly on confirmed arrows with missing parameter types", () => {
    const sources = [
      `const f = (x:) => x;`,
      `const f = (a, x:) => x + a;`,
      `const f = (x?:) => x;`,
      `const f = async (x:) => x;`,
      `const f = <T>(x:) => x;`,
      `const f = (a, x: /*c*/) => x;`,
      `const f = (x:): T => x;`,
      `function f(x:) {}`,
      `const f = ({x}:) => x;`,
      `const f = (...x:) => x;`,
      `const f = (x: A<) => x;`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
    expect(agrees(`const f = (x:) => <div />;`, {
      lang: "tsx",
      analyze: true,
      semanticErrors: true,
    })).toBeNull();
  });

  test("agrees with WebAssembly on heritage call and optional-chain continuations through reanalysis and print", () => {
    const sources = [
      `interface I extends makeBase() { x: number }`,
      `class C implements ns?.B { m() {} }`,
      `class C implements A, makeBase(), B { m() {} }`,
      `interface I extends A, ns?.B, B { x: number }`,
      `interface I extends makeBase()().x { x: number }`,
      `interface I extends ns?.B.c { x: number }`,
      `interface I extends makeBase()! { x: number }`,
      `interface I extends A<T>.B { x: number }`,
      `interface I extends A<T>() { x: number }`,
      `interface I extends (typeof A) { x: number }`,
      `interface I extends /re/ {}`,
      `class C implements new A() { m() {} }`,
      `interface I extends makeBase(). { x: number }`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
  });

  test("agrees with WebAssembly on empty computed indexes through reanalysis and print", () => {
    const sources = [
      `obj[];\nobj[] = 1;\nobj[]++;\na?.[];\n(obj[]);\n[obj[]];`,
      `obj[ /*c*/ ];`,
      `type T = A[];`,
      `[a[]] = x;`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
    expect(agrees(`<div>{obj[]}</div>;`, { lang: "tsx", analyze: true, semanticErrors: true })).toBeNull();
  });

  test("agrees with WebAssembly on recovered empty parentheses through reanalysis and print", () => {
    const sources = [
      `let x = ();\nconst after = 1;`,
      `f(());\n[()];\n({ value: () });\nlet nested = (());`,
      `() = x;\n()++;\n++();`,
      `let x = (/*c*/);`,
      `const f = () => 1;\nconst x = f(a,);\nconst y = (a, b);`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
    for (const options of [
      { lang: "tsx", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "tsx", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ] as ParseOptions[]) {
      expect(agrees(`const x = <div>{()}</div>;`, options)).toBeNull();
    }
  });

  test("agrees with WebAssembly on regexp heritage starts through reanalysis and print", () => {
    const sources = [
      `interface I extends /re/ {}`,
      `interface I extends /re/ { x: number }`,
      `interface I extends /a\\/b/gi { x: number }`,
      `interface I extends /=a/ {}`,
      `interface I extends A, /re/, B { x: number }`,
      `interface I extends /* c */ /re/ { x: number }`,
      `interface I extends /re/.source { x: number }`,
      `interface I extends /re/?.x { x: number }`,
      `interface I extends /re/() { x: number }`,
      `interface I extends /re/! { x: number }`,
      `interface I extends /re/\`x\` { x: number }`,
      `interface I extends /re/?.() { x: number }`,
      `interface I extends /re/<T>() { x: number }`,
      `class C implements /re/ { m() {} }`,
      `interface I extends /re/ { x: number }\nconst after = (B);`,
      `interface I extends /re/z { x: number }`,
      `interface I extends /re { x: number }\nconst after = 1;`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
  });

  test("agrees with WebAssembly on missing default exports through reanalysis and print", () => {
    const sources = [
      `export default ;\nconst after = 1;`,
      `export default\nconst after = 1;`,
      `export default\nif (1) {}`,
      `if (1) export default var; else {}`,
      `if (1) export default ; else {}`,
      `if (1) { export default } else {}`,
      `try { export default } catch {}`,
      `try { export default ; } finally {}`,
      `switch (x) { case 1: export default ; case 2: break; }`,
      `export default catch;`,
      `namespace N { export default }`,
      `export default\nimport("m");`,
      `export default import.meta;`,
      `export default type;`,
      `export default let;`,
      `export default let x = 1;`,
      `export default let[x];`,
      `export default let[x] y;`,
      `export default let[x]; "oops`,
      `export default let\nx = 1;`,
      `export default using x = y;`,
      `export default using;`,
      `export default await using x = y;`,
      `export default type T = number;`,
      `export default type = x;`,
      `export default type<T>(x);`,
      `export default type\nT = number;`,
      `export default <T>x;`,
      `export default abstract class {}`,
      `export default interface I {}`,
      `export default /*c*/ ;`,
    ];
    const variants: ParseOptions[] = [
      { lang: "ts", analyze: true, semanticErrors: true, attachComments: true },
      { lang: "ts", analyze: true, semanticErrors: true, tokens: true, preserveParens: false },
    ];
    for (const source of sources) {
      for (const options of variants) expect(agrees(source, options)).toBeNull();
    }
    for (const lang of ["jsx", "tsx"] as const) {
      expect(agrees(`export default <X/>;`, { lang, analyze: true, semanticErrors: true })).toBeNull();
    }
  });
});

test("only runtimes with the node condition load an addon, each from its own package", () => {
  const yuku = new URL("yuku/", packages);
  const manifest = JSON.parse(readFileSync(new URL("package.json", yuku), "utf8"));
  const loaders = manifest.imports["#native"];
  expect(Object.keys(loaders)).toEqual(["node", "default"]);
  const loader = readFileSync(new URL(loaders.node, yuku), "utf8");
  expect(readFileSync(new URL(loaders.default, yuku), "utf8")).not.toContain("@yuku-toolchain");
  const calls = loader.matchAll(/addon\("([a-z0-9]+-[a-z0-9]+)"\)/g);
  const platforms = [...calls].map((match) => match[1]!);
  expect(platforms).toHaveLength(6);
  const dependencies = platforms.map((platform) => `@yuku-toolchain/${platform}`);
  expect(Object.keys(manifest.optionalDependencies)).toEqual(dependencies);
  for (const platform of platforms) {
    const [os, cpu] = platform.split("-");
    const path = new URL(`${platform}/package.json`, packages);
    const { name, ...fields } = JSON.parse(readFileSync(path, "utf8"));
    expect(fields).toMatchObject({ version: manifest.version, os: [os], cpu: [cpu] });
    expect(manifest.optionalDependencies[name]).toBe(manifest.version);
  }
});

test("the package parses with WebAssembly where no addon loads, bundled or not", async () => {
  const bundle = await Bun.build({
    entrypoints: [require.resolve("yuku")],
    target: "bun",
    outdir: `${root}/zig-out/bundle`,
  });
  for (const entry of ["yuku", bundle.outputs[0]!.path]) {
    const output = child(`
      process.dlopen = () => {
        throw new Error("native addons are not supported here");
      };
      const { parse } = await import(${JSON.stringify(entry)});
      const file = parse("let é = 1;", { analyze: true });
      console.log(JSON.stringify([file.program.body[0].end, file.bindings.map((b) => b.name)]));
    `);
    expect(JSON.parse(output)).toEqual([10, ["é"]]);
  }
});

describe.skipIf(!shipsAddon || !corpusPresent())("the Node-API addon across the corpus", () => {
  const differences: string[] = [];
  let compared = 0;

  afterAll(() => {
    expect(compared).toBeGreaterThan(1000);
  });

  test("agrees with WebAssembly on every file", async () => {
    await forEachCorpusFile(corpusAndProjectFiles(), (file, source) => {
      const analyze = compared % ANALYZE_EVERY === 0;
      const options: ParseOptions = { lang: file.lang, sourceType: file.sourceType, analyze };
      compared++;
      const difference = agrees(source, options);
      if (difference !== null && differences.length < SAMPLE_MAX) {
        differences.push(`${file.relative}: ${difference}`);
      }
    });
    expect(differences).toEqual([]);
  }, 1_800_000);
});
