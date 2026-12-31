# Static design excerpt (pseudo-diff, not an apply-ready patch)

```diff
+const ImportAttributeResult = union(enum) {
+    node: ast.NodeIndex,
+    recovered: void,
+    failed: void,
+};
+
 pub fn parseWithClause(
     parser: *Parser,
     comptime owner: enum { statement, ambient_module },
 ) Error!ast.IndexRange {
@@
     const attributes = parser.list();
     defer attributes.deinit();
     while (!parser.at(.right_brace) and !parser.at(.eof)) {
-        try attributes.append(try parseImportAttribute(parser) orelse return .empty);
+        const recover = owner == .ambient_module or attributes.items().len > 0;
+        switch (try parseImportAttribute(parser, recover)) {
+            .node => |node| try attributes.append(node),
+            .recovered => continue, // current token is the real right brace
+            .failed => return .empty,
+        }
         if (try parser.eat(.comma) orelse return .empty) continue;
         if (owner == .statement) break;
@@
-fn parseImportAttribute(parser: *Parser) Error!?ast.NodeIndex {
+fn parseImportAttribute(parser: *Parser, recover: bool) Error!ImportAttributeResult {
     const start = parser.current_token.span.start;
     const tag = parser.current_token.tag;
+    const cp = parser.checkpoint();
+    const base_diags = parser.diagnostics.items.len;
     const key = if (tag == .string_literal)
-        try literals.parseStringLiteral(parser) orelse return null
+        try literals.parseStringLiteral(parser) orelse return .failed
     else if (tag.isIdentifierLike())
-        try literals.parseIdentifierName(parser) orelse return null
+        try literals.parseIdentifierName(parser) orelse return .failed
     else
-        return parser.failExpected(
-            "Expected an identifier or string literal for the attribute key",
-            .{},
-        );
+        return blk: {
+            _ = try parser.failExpected(
+                "Expected an identifier or string literal for the attribute key",
+                .{},
+            );
+            break :blk .failed;
+        };
 
-    if (!try parser.expect(.colon, "Expected ':' after the import attribute key", null)) {
-        return null;
+    if (!parser.at(.colon) and recover and parser.at(.right_brace) and
+        parser.diagnostics.items.len == base_diags)
+    {
+        parser.rewind(cp);
+        try parser.advance() orelse return .failed; // raw key: no node/extras
+        _ = try parser.expect(.colon, "Expected ':' after the import attribute key", null);
+        return .recovered; // primary diagnostic re-reported at the same right brace
     }
+    if (!try parser.expect(.colon, "Expected ':' after the import attribute key", null))
+        return .failed;
 
-    if (!parser.at(.string_literal)) return parser.fail(
-        parser.current_token.span,
-        "Import attribute values must be string literal expressions",
-        .{},
-    );
-    const value = try literals.parseStringLiteral(parser) orelse return null;
+    if (recover and parser.at(.right_brace) and
+        parser.diagnostics.items.len == base_diags)
+    {
+        parser.rewind(cp);
+        try parser.advance() orelse return .failed; // raw key
+        try parser.advance() orelse return .failed; // raw colon
+        try parser.report(
+            parser.current_token.span,
+            "Import attribute values must be string literal expressions",
+            .{},
+        );
+        return .recovered;
+    }
+    if (recover and parser.current_token.tag.isNumericLiteral() and
+        parser.peekAhead().tag == .right_brace and
+        parser.diagnostics.items.len == base_diags)
+    {
+        const bad_span = parser.current_token.span;
+        parser.rewind(cp);
+        try parser.advance() orelse return .failed; // raw key
+        try parser.advance() orelse return .failed; // raw colon
+        try parser.advance() orelse return .failed; // single numeric token -> right brace
+        try parser.report(
+            bad_span,
+            "Import attribute values must be string literal expressions",
+            .{},
+        );
+        return .recovered;
+    }
+    if (!parser.at(.string_literal)) {
+        _ = try parser.fail(
+            parser.current_token.span,
+            "Import attribute values must be string literal expressions",
+            .{},
+        );
+        return .failed;
+    }
+    const value = try literals.parseStringLiteral(parser) orelse return .failed;
 
-    return try parser.finish(start, .{ .import_attribute = .{ .key = key, .value = value } });
+    return .{ .node = try parser.finish(start, .{ .import_attribute = .{
+        .key = key,
+        .value = value,
+    } }) };
 }
```
