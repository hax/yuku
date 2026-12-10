// An optional chain is neither a simple assignment target nor a valid update
// operand today, so every write to one is an early error. The parser keeps the
// assignment and update nodes and recovers, so the statements that follow still
// parse; tsc does the same and its checker adds the operand-type diagnostics.

a?.b = 1;
a?.b += 1;
a?.b -= 1;
a?.b *= 1;
a?.b /= 1;
a?.b %= 1;
a?.b **= 1;
a?.b <<= 1;
a?.b >>= 1;
a?.b >>>= 1;
a?.b &= 1;
a?.b |= 1;
a?.b ^= 1;
a?.b &&= 1;
a?.b ||= 1;
a?.b ??= 1;
a?.[k] = 1;
a?.b.c = 1;
a?.b.c += 1;
a?.b++;

// `delete` reads its operand rather than writing it, and a chain in parentheses
// is a plain member access by the time the outer write sees it.
delete a?.b;
delete a?.[k];
(a?.b).c = 1;

// The statement after the invalid writes still parses.
"".trim();
