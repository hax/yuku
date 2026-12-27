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
  token to be `interface` and the next token to pass the existing declaration
  name rule: identifier-like, not unconditionally reserved, and with no line
  terminator before it. This proves the token cannot be a type-member
  continuation. Legal members named `interface` (`interface: T`,
  `interface<T>()`, and `interface` followed by a line break and `Next: T`)
  are not touched. The check is not a general TypeScript declaration-head
  probe: `enum`, `type`, `namespace`, `declare`, exported declarations and
  other keyword starts are outside this slice.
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
  mistaken for a list.

There is no source rewrite. Printing inserts the missing `}` from the AST;
that printer behavior, and normalization of an escaped keyword when printed,
are recorded under hax/yuku#96. An escaped `interf\u0061ce Next` boundary still
reports the missing brace and the following declaration's `Keywords cannot
contain escape characters` on the initial parse; printing it normalizes the
keyword, so a reparse no longer has the escape. Comments that include a line
break keep the ordinary member interpretation (the following name has a line
terminator before it); a no-line-break block comment uses the same boundary
rule as whitespace.
