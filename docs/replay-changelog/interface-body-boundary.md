# Interface body boundary recovery

When an interface body fails to read its next member, it can now be the
interface body that is missing its closing `}`. The recovery is deliberately
local and first-slice only:

- It is enabled only for `TSInterfaceDeclaration` bodies (`interface_owner`),
  not object type literals.
- The existing member interpretation is tried first. Recovery is considered
  only if it emits an error and the **first token of that attempted member**
  satisfies the existing TypeScript declaration-head predicate. This keeps
  legal members named `interface` (`interface: T`, `interface<T>()`, and
  `interface` followed by a line break and `Next: T`) as members.
- On recovery the failed member attempt is rolled back, its diagnostics are
  re-appended, the previous successful members and interface are kept, and the
  declaration-start token is left for the current program/function/namespace
  statement list. It is not consumed into another interface or rewritten to
  an empty member. No public AST or encoding field changes.
- The same path is used for interfaces with an ordinary valid `extends` clause
  or none. Type literals, `ns.A[]` heritage recovery, class/`super` recovery,
  and other declaration heads (for example export-prefixed, plain class,
  function, or const declarations) remain outside this slice.

The original missing-separator diagnostic is kept rather than replaced by a
fabricated closing token. The recovered interface body ends at its last real
member. Printing necessarily inserts the missing `}` (and may move a comment
that followed the last member to the following declaration), so source text
and reparse are not token-identical; that printer limitation is recorded under
hax/yuku#96. A source with an additional real `}` still reports it after the
recovered interfaces. TypeScript, native and WASM trees agree.
