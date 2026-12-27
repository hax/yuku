# Interface body boundary recovery

An interface body that omits its closing `}` can be followed by another
interface declaration. This first slice recognizes only a direct, unmodified,
unexported, clean-prefix interface, without speculatively reading or rolling
back a member:

- It is enabled only when a plain interface declaration is parsed directly
  from a program, function, or module/namespace statement list. The existing
  caller's `Parser.BodyKind` reaches the interface parser only through a
  dedicated direct `.interface` statement entry; the generic
  `parseTsDeclaration`/export path keeps its original ABI and passes no
  boundary. Exported interfaces (`export interface`, `export default
  interface`), declarations with modifiers (`declare interface`, etc.) and
  every `.other` context (blocks, static blocks, switch clauses, single-
  statement bodies, dialect-parsed statements) stay on the parent path in this
  slice. `.other` cannot distinguish a list from a single-statement body, so it
  is deliberately deferred rather than adding global parser state.
- At a member start, the two-token, non-consuming check requires the current
  token to be an exact, unescaped `interface` and the next token to pass the
  existing declaration-name rule: identifier-like, not unconditionally
  reserved, and with no line terminator before it. This proves the token
  cannot be a type-member continuation. Legal members named `interface`
  (`interface: T`, `interface<T>()`, and `interface` followed by a line break
  and `Next: T`) are not touched. The check is not a general TypeScript
  declaration-head probe: `enum`, `type`, `namespace`, `declare`, exported
  declarations and other keyword starts are outside this slice.
  The hot loop checks the current token tag `.interface` first; only that cold
  branch reads the local baselines and the unescaped-token/name check. Ordinary
  members never pay for a counter comparison or a peek.
- Only an unescaped keyword may open or close a boundary. The opening
  `interface` token's `isEscaped()` is read before it is consumed. For a
  candidate sibling, the current token must first be the `.interface` tag
  *and not escaped* before its following name is examined. A legal escaped
  declaration name such as `interface N\u0065xt` is still accepted: this test
  applies to the keyword token only, not to the declaration name. Escaped
  keywords still take the parent parser's pre-existing escaped-keyword
  diagnostic/recovery path; that path is unchanged and is not new sibling
  admission.
- The current interface prefix must be clean relative to its own keyword.
  Before consuming the opening token, record both `parser.diagnostics.items.len`
  and `parser.state.cover_init_names`. At a candidate member boundary both
  must still equal those local baselines before recovery is admitted. Earlier
  diagnostics or an earlier pending cover-initialized-name outside this
  interface do not block; a parse/lexical diagnostic added while reading this
  interface's keyword/header/members does block and leaves the parent path.
  The deferred cover-initialized-name counter is included because its
  diagnostic is only emitted at the end of the parse and would otherwise be
  missed by a diagnostics-length check; legal destructuring increments and
  decrements it and remains clean.
- Recovery happens before `parseTypeMember` is called, so there is no
  checkpoint or rewind and no diagnostic from a failed member read is copied.
  A missing closing brace is reported at the current `interface` token using
  the existing `Expected '}' to close the object type` message and help. The
  token is not consumed; the prior interface retains only its successfully
  parsed real members, and the enclosing statement list reads the following
  interface. The successor is not trial-parsed or pre-scanned: its own bad
  header is parsed by the ordinary parser and follows the brace-only formal
  parent oracle's existing retention/loss and diagnostics; no promise is made
  that a malformed successor is kept.
- An additional real `}` after the following interface is still reported as
  an expression error. A source that only starts a following `interface Next`
  header with no valid body does not get a fabricated `Next` declaration.
- No public AST or encoding field changes. The decision uses the existing
  `Parser.BodyKind` parameter from the actual caller and local per-interface
  baseline values; there is no mutable parser state, source scan, or lookahead
  beyond the single declaration-name token.

There is no source rewrite. Printing inserts the missing `}` from the AST.
Existing ordinary printer normalization of escaped keyword/name spelling is
unchanged and is recorded under hax/yuku#96; this slice makes no raw-spelling
preservation claim and is not a new #96 exemption. Comments that include a
line break keep the ordinary member interpretation (the following name has a
line terminator before it); a no-line-break block comment uses the same
boundary rule as whitespace.
