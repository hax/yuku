# Interface body boundary recovery

An interface body that omits its closing `}` can be followed by another
interface declaration. This first slice recognizes exactly that boundary
without speculatively reading or rolling back a member:

- It is enabled only for `TSInterfaceDeclaration` bodies (`interface_owner`)
  whose outer statement is in a statement list (program, function, namespace,
  block, static block, or a switch clause). It is not enabled for an interface
  that is a single-statement body (for example directly after `if (...)`), for
  object type literals, or for type aliases.
- At a member start, a two-token, non-consuming check requires the current
  token to be an unescaped `interface` and the next token to pass the existing
  declaration name rule: identifier-like, not unconditionally reserved, and
  with no line terminator before it. This proves the token cannot be a
  type-member continuation. Legal members named `interface` (`interface: T`,
  `interface<T>()`, and `interface` followed by a line break and `Next: T`)
  are not touched. The check is not a general TypeScript declaration-head
  probe: `enum`, `type`, `namespace`, `declare`, exported declarations and
  other keyword starts are outside this slice.
- Only an unescaped keyword may open or close a boundary. The opening
  `interface` token's `isEscaped()` is read before it is consumed; an escaped
  opening keyword disables the new recovery for that body. For a candidate
  sibling, the current token must first be the `.interface` tag *and not
  escaped* before its following name is examined. A legal escaped declaration
  name such as `interface N\u0065xt` is still accepted: this test applies to
  the keyword token only, not to the declaration name. Escaped keywords still
  take the parent parser's pre-existing escaped-keyword diagnostic/recovery
  path; that path is deliberately unchanged and is not new sibling admission.
- Recovery happens before `parseTypeMember` is called, so there is no
  checkpoint or rewind and no diagnostic from a failed member read is copied.
  A missing closing brace is reported at the current `interface` token using
  the existing `Expected '}' to close the object type` message and help. The
  token is not consumed; the prior interface retains only its successfully
  parsed real members, and the enclosing statement list reads the following
  interface (if its own header is valid). If that following header is
  truncated or malformed it still fails normally and is not retained.
- An additional real `}` after the following interface is still reported as
  an expression error. A source that only starts a following `interface Next`
  header with no valid body does not get a fabricated `Next` declaration.
- No public AST or encoding field changes. The parser tracks only a small
  internal statement-list context bit so a single-statement owner is not
  mistaken for a list, and a local flag from the opening keyword carries its
  escape state to the member loop.

There is no source rewrite. Printing inserts the missing `}` from the AST.
Existing ordinary printer normalization of escaped keyword/name spelling is
unchanged and is recorded under hax/yuku#96; this slice makes no raw-spelling
preservation claim and is not a new #96 exemption. Comments that include a
line break keep the ordinary member interpretation (the following name has a
line terminator before it); a no-line-break block comment uses the same
boundary rule as whitespace.
