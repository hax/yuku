// Misplaced tuple element markers keep their place and their identity: only a
// `?` after the name makes the member optional, a `?` after the type stays a
// postfix nullable type on the element type, and a `...` after the colon stays a
// rest type on the element type. TS5085/5086/5087 report the misplaced markers.

type RestAfterName = [rest: ...T[]];
type OptionalAfterType = [a: string?];
type RestAndOptional = [...rest?: T[]];

// legal forms stay clean
type LegalOptional = [a?: string];
type LegalRest = [...rest: T[]];

// the misplaced `?` does not make the member optional, so `b` is not after an
// optional element
type RequiredAfterMisplacedOptional = [a: string?, b: number];
type RequiredAfterNameOptional = [a?: string, b: number];

// the name's `?` and the type's `...` report 5087 only, not 5085
type OptionalNameWithRestType = [rest?: ...T[]];
// the name's `...` and the type's `?` report 5086 only, not 5085
type RestMemberWithOptionalType = [...rest: T[]?];
// the postfix `?` inside a rest type stays on the type
type RestTypeWithPostfixNullable = [rest: ...T[]?];
type RestAfterNameThenMore = [rest: ...T[], b: number];

// a `?` on its own line binds to nothing here; the rule is unconfirmed and
// reports no 5086
type NewlineBeforeQuestion = [a: string
?];
