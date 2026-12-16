//! The exhaustive shape matrix of the diagnostics yuku reports.
//!
//! Every entry is one file of the cross product, with the diagnostics yuku must
//! produce: how many, and at which byte offsets. A failure here is a missing,
//! an extra, or a misplaced diagnostic.

const std = @import("std");
const parser = @import("parser");

const ast = parser.ast;
const testing = std.testing;

/// One diagnostic of a case: its byte offsets.
const Diag = struct { start: u32, end: u32 };

fn parseChecked(source: []const u8) !ast.Tree {
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    errdefer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    return tree;
}

fn expectDiagnostics(label: []const u8, source: []const u8, expect: []const Diag) !void {
    var tree = try parseChecked(source);
    defer tree.deinit();
    if (tree.diagnostics.items.len != expect.len) {
        std.debug.print("{s}: {d} diagnostics, expected {d}\n", .{
            label, tree.diagnostics.items.len, expect.len,
        });
        for (tree.diagnostics.items) |d| {
            std.debug.print("  {d}..{d} {s}\n", .{ d.span.start, d.span.end, d.message });
        }
        return error.UnexpectedDiagnosticCount;
    }
    for (tree.diagnostics.items, expect) |d, e| {
        if (d.span.start != e.start or d.span.end != e.end) {
            std.debug.print("{s}: {d}..{d}, expected {d}..{d}\n", .{
                label, d.span.start, d.span.end, e.start, e.end,
            });
            return error.UnexpectedDiagnostic;
        }
    }
}

const Case = struct {
    name: []const u8,
    source: []const u8,
    expect: []const Diag,
};

/// declaration kind x order x container x exportness
const decl_cases = [_]Case{
    .{ .name = "decl/block-none-class-class", .source = "{\n  class x {}\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/block-none-class-const", .source = "{\n  class x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/block-none-class-enum", .source = "{\n  class x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/block-none-class-fn", .source = "{\n  class x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 26, .end = 27 } } },
    .{ .name = "decl/block-none-class-iface", .source = "{\n  class x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-class-let", .source = "{\n  class x {}\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "decl/block-none-class-ns", .source = "{\n  class x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 17, .end = 26 }} },
    .{ .name = "decl/block-none-class-type", .source = "{\n  class x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/block-none-class-var", .source = "{\n  class x {}\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-const-class", .source = "{\n  const x = 1;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/block-none-const-const", .source = "{\n  const x = 1;\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/block-none-const-enum", .source = "{\n  const x = 1;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "decl/block-none-const-fn", .source = "{\n  const x = 1;\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/block-none-const-iface", .source = "{\n  const x = 1;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-const-let", .source = "{\n  const x = 1;\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/block-none-const-ns", .source = "{\n  const x = 1;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 19, .end = 28 }} },
    .{ .name = "decl/block-none-const-type", .source = "{\n  const x = 1;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-const-var", .source = "{\n  const x = 1;\n  var x;\n}\nexport {};\n", .expect = &.{.{ .start = 23, .end = 24 }} },
    .{ .name = "decl/block-none-enum-class", .source = "{\n  enum x { A }\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/block-none-enum-const", .source = "{\n  enum x { A }\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/block-none-enum-enum", .source = "{\n  enum x { A }\n  enum x { A }\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-enum-fn", .source = "{\n  enum x { A }\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/block-none-enum-iface", .source = "{\n  enum x { A }\n  interface x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/block-none-enum-let", .source = "{\n  enum x { A }\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/block-none-enum-ns", .source = "{\n  enum x { A }\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 19, .end = 28 }} },
    .{ .name = "decl/block-none-enum-type", .source = "{\n  enum x { A }\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "decl/block-none-enum-var", .source = "{\n  enum x { A }\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-fn-class", .source = "{\n  function x() {}\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/block-none-fn-const", .source = "{\n  function x() {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/block-none-fn-enum", .source = "{\n  function x() {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/block-none-fn-fn", .source = "{\n  function x() {}\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/block-none-fn-iface", .source = "{\n  function x() {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-fn-let", .source = "{\n  function x() {}\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 26, .end = 27 } } },
    .{ .name = "decl/block-none-fn-ns", .source = "{\n  function x() {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 22, .end = 31 }} },
    .{ .name = "decl/block-none-fn-type", .source = "{\n  function x() {}\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-fn-var", .source = "{\n  function x() {}\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-iface-class", .source = "{\n  interface x {}\n  class x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-iface-const", .source = "{\n  interface x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-iface-enum", .source = "{\n  interface x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 26, .end = 27 } } },
    .{ .name = "decl/block-none-iface-fn", .source = "{\n  interface x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-iface-iface", .source = "{\n  interface x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-iface-let", .source = "{\n  interface x {}\n  let x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-iface-ns", .source = "{\n  interface x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/block-none-iface-type", .source = "{\n  interface x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 26, .end = 27 } } },
    .{ .name = "decl/block-none-iface-var", .source = "{\n  interface x {}\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-let-class", .source = "{\n  let x;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 19, .end = 20 } } },
    .{ .name = "decl/block-none-let-const", .source = "{\n  let x;\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 19, .end = 20 } } },
    .{ .name = "decl/block-none-let-enum", .source = "{\n  let x;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 18, .end = 19 } } },
    .{ .name = "decl/block-none-let-fn", .source = "{\n  let x;\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/block-none-let-iface", .source = "{\n  let x;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-let-let", .source = "{\n  let x;\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 17, .end = 18 } } },
    .{ .name = "decl/block-none-let-ns", .source = "{\n  let x;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 13, .end = 22 }} },
    .{ .name = "decl/block-none-let-type", .source = "{\n  let x;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-let-var", .source = "{\n  let x;\n  var x;\n}\nexport {};\n", .expect = &.{.{ .start = 17, .end = 18 }} },
    .{ .name = "decl/block-none-ns-class", .source = "{\n  namespace x {}\n  class x {}\n}\nexport {};\n", .expect = &.{.{ .start = 4, .end = 13 }} },
    .{ .name = "decl/block-none-ns-const", .source = "{\n  namespace x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{.{ .start = 4, .end = 13 }} },
    .{ .name = "decl/block-none-ns-enum", .source = "{\n  namespace x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{.{ .start = 4, .end = 13 }} },
    .{ .name = "decl/block-none-ns-fn", .source = "{\n  namespace x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{.{ .start = 4, .end = 13 }} },
    .{ .name = "decl/block-none-ns-iface", .source = "{\n  namespace x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{.{ .start = 4, .end = 13 }} },
    .{ .name = "decl/block-none-ns-let", .source = "{\n  namespace x {}\n  let x;\n}\nexport {};\n", .expect = &.{.{ .start = 4, .end = 13 }} },
    .{ .name = "decl/block-none-ns-ns", .source = "{\n  namespace x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 4, .end = 13 }, .{ .start = 21, .end = 30 } } },
    .{ .name = "decl/block-none-ns-type", .source = "{\n  namespace x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{.{ .start = 4, .end = 13 }} },
    .{ .name = "decl/block-none-ns-var", .source = "{\n  namespace x {}\n  var x;\n}\nexport {};\n", .expect = &.{.{ .start = 4, .end = 13 }} },
    .{ .name = "decl/block-none-type-class", .source = "{\n  type x = number;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/block-none-type-const", .source = "{\n  type x = number;\n  const x = 1;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-type-enum", .source = "{\n  type x = number;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/block-none-type-fn", .source = "{\n  type x = number;\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-type-iface", .source = "{\n  type x = number;\n  interface x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 33, .end = 34 } } },
    .{ .name = "decl/block-none-type-let", .source = "{\n  type x = number;\n  let x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-type-ns", .source = "{\n  type x = number;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 23, .end = 32 }} },
    .{ .name = "decl/block-none-type-type", .source = "{\n  type x = number;\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/block-none-type-var", .source = "{\n  type x = number;\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-var-class", .source = "{\n  var x;\n  class x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-var-const", .source = "{\n  var x;\n  const x = 1;\n}\nexport {};\n", .expect = &.{.{ .start = 8, .end = 9 }} },
    .{ .name = "decl/block-none-var-enum", .source = "{\n  var x;\n  enum x { A }\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-var-fn", .source = "{\n  var x;\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-var-iface", .source = "{\n  var x;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-var-let", .source = "{\n  var x;\n  let x;\n}\nexport {};\n", .expect = &.{.{ .start = 8, .end = 9 }} },
    .{ .name = "decl/block-none-var-ns", .source = "{\n  var x;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 13, .end = 22 }} },
    .{ .name = "decl/block-none-var-type", .source = "{\n  var x;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/block-none-var-var", .source = "{\n  var x;\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-class-class", .source = "try {} catch (e) {\n  class x {}\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/catch-none-class-const", .source = "try {} catch (e) {\n  class x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/catch-none-class-enum", .source = "try {} catch (e) {\n  class x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/catch-none-class-fn", .source = "try {} catch (e) {\n  class x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "decl/catch-none-class-iface", .source = "try {} catch (e) {\n  class x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-class-let", .source = "try {} catch (e) {\n  class x {}\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/catch-none-class-ns", .source = "try {} catch (e) {\n  class x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 34, .end = 43 }} },
    .{ .name = "decl/catch-none-class-type", .source = "try {} catch (e) {\n  class x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/catch-none-class-var", .source = "try {} catch (e) {\n  class x {}\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-const-class", .source = "try {} catch (e) {\n  const x = 1;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/catch-none-const-const", .source = "try {} catch (e) {\n  const x = 1;\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/catch-none-const-enum", .source = "try {} catch (e) {\n  const x = 1;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/catch-none-const-fn", .source = "try {} catch (e) {\n  const x = 1;\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/catch-none-const-iface", .source = "try {} catch (e) {\n  const x = 1;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-const-let", .source = "try {} catch (e) {\n  const x = 1;\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/catch-none-const-ns", .source = "try {} catch (e) {\n  const x = 1;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 36, .end = 45 }} },
    .{ .name = "decl/catch-none-const-type", .source = "try {} catch (e) {\n  const x = 1;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-const-var", .source = "try {} catch (e) {\n  const x = 1;\n  var x;\n}\nexport {};\n", .expect = &.{.{ .start = 40, .end = 41 }} },
    .{ .name = "decl/catch-none-enum-class", .source = "try {} catch (e) {\n  enum x { A }\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/catch-none-enum-const", .source = "try {} catch (e) {\n  enum x { A }\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/catch-none-enum-enum", .source = "try {} catch (e) {\n  enum x { A }\n  enum x { A }\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-enum-fn", .source = "try {} catch (e) {\n  enum x { A }\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/catch-none-enum-iface", .source = "try {} catch (e) {\n  enum x { A }\n  interface x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "decl/catch-none-enum-let", .source = "try {} catch (e) {\n  enum x { A }\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/catch-none-enum-ns", .source = "try {} catch (e) {\n  enum x { A }\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 36, .end = 45 }} },
    .{ .name = "decl/catch-none-enum-type", .source = "try {} catch (e) {\n  enum x { A }\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/catch-none-enum-var", .source = "try {} catch (e) {\n  enum x { A }\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-fn-class", .source = "try {} catch (e) {\n  function x() {}\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/catch-none-fn-const", .source = "try {} catch (e) {\n  function x() {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/catch-none-fn-enum", .source = "try {} catch (e) {\n  function x() {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "decl/catch-none-fn-fn", .source = "try {} catch (e) {\n  function x() {}\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 48, .end = 49 } } },
    .{ .name = "decl/catch-none-fn-iface", .source = "try {} catch (e) {\n  function x() {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-fn-let", .source = "try {} catch (e) {\n  function x() {}\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "decl/catch-none-fn-ns", .source = "try {} catch (e) {\n  function x() {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 39, .end = 48 }} },
    .{ .name = "decl/catch-none-fn-type", .source = "try {} catch (e) {\n  function x() {}\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-fn-var", .source = "try {} catch (e) {\n  function x() {}\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-iface-class", .source = "try {} catch (e) {\n  interface x {}\n  class x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-iface-const", .source = "try {} catch (e) {\n  interface x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-iface-enum", .source = "try {} catch (e) {\n  interface x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 31, .end = 32 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "decl/catch-none-iface-fn", .source = "try {} catch (e) {\n  interface x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-iface-iface", .source = "try {} catch (e) {\n  interface x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-iface-let", .source = "try {} catch (e) {\n  interface x {}\n  let x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-iface-ns", .source = "try {} catch (e) {\n  interface x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 38, .end = 47 }} },
    .{ .name = "decl/catch-none-iface-type", .source = "try {} catch (e) {\n  interface x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 31, .end = 32 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "decl/catch-none-iface-var", .source = "try {} catch (e) {\n  interface x {}\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-let-class", .source = "try {} catch (e) {\n  let x;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/catch-none-let-const", .source = "try {} catch (e) {\n  let x;\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/catch-none-let-enum", .source = "try {} catch (e) {\n  let x;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/catch-none-let-fn", .source = "try {} catch (e) {\n  let x;\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/catch-none-let-iface", .source = "try {} catch (e) {\n  let x;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-let-let", .source = "try {} catch (e) {\n  let x;\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/catch-none-let-ns", .source = "try {} catch (e) {\n  let x;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 30, .end = 39 }} },
    .{ .name = "decl/catch-none-let-type", .source = "try {} catch (e) {\n  let x;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-let-var", .source = "try {} catch (e) {\n  let x;\n  var x;\n}\nexport {};\n", .expect = &.{.{ .start = 34, .end = 35 }} },
    .{ .name = "decl/catch-none-ns-class", .source = "try {} catch (e) {\n  namespace x {}\n  class x {}\n}\nexport {};\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/catch-none-ns-const", .source = "try {} catch (e) {\n  namespace x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/catch-none-ns-enum", .source = "try {} catch (e) {\n  namespace x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/catch-none-ns-fn", .source = "try {} catch (e) {\n  namespace x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/catch-none-ns-iface", .source = "try {} catch (e) {\n  namespace x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/catch-none-ns-let", .source = "try {} catch (e) {\n  namespace x {}\n  let x;\n}\nexport {};\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/catch-none-ns-ns", .source = "try {} catch (e) {\n  namespace x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 30 }, .{ .start = 38, .end = 47 } } },
    .{ .name = "decl/catch-none-ns-type", .source = "try {} catch (e) {\n  namespace x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/catch-none-ns-var", .source = "try {} catch (e) {\n  namespace x {}\n  var x;\n}\nexport {};\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/catch-none-type-class", .source = "try {} catch (e) {\n  type x = number;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "decl/catch-none-type-const", .source = "try {} catch (e) {\n  type x = number;\n  const x = 1;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-type-enum", .source = "try {} catch (e) {\n  type x = number;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/catch-none-type-fn", .source = "try {} catch (e) {\n  type x = number;\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-type-iface", .source = "try {} catch (e) {\n  type x = number;\n  interface x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 50, .end = 51 } } },
    .{ .name = "decl/catch-none-type-let", .source = "try {} catch (e) {\n  type x = number;\n  let x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-type-ns", .source = "try {} catch (e) {\n  type x = number;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 40, .end = 49 }} },
    .{ .name = "decl/catch-none-type-type", .source = "try {} catch (e) {\n  type x = number;\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/catch-none-type-var", .source = "try {} catch (e) {\n  type x = number;\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-var-class", .source = "try {} catch (e) {\n  var x;\n  class x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-var-const", .source = "try {} catch (e) {\n  var x;\n  const x = 1;\n}\nexport {};\n", .expect = &.{.{ .start = 25, .end = 26 }} },
    .{ .name = "decl/catch-none-var-enum", .source = "try {} catch (e) {\n  var x;\n  enum x { A }\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-var-fn", .source = "try {} catch (e) {\n  var x;\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-var-iface", .source = "try {} catch (e) {\n  var x;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-var-let", .source = "try {} catch (e) {\n  var x;\n  let x;\n}\nexport {};\n", .expect = &.{.{ .start = 25, .end = 26 }} },
    .{ .name = "decl/catch-none-var-ns", .source = "try {} catch (e) {\n  var x;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 30, .end = 39 }} },
    .{ .name = "decl/catch-none-var-type", .source = "try {} catch (e) {\n  var x;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/catch-none-var-var", .source = "try {} catch (e) {\n  var x;\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-class-class", .source = "function f() {\n  class x {}\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/fn-none-class-const", .source = "function f() {\n  class x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/fn-none-class-enum", .source = "function f() {\n  class x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/fn-none-class-fn", .source = "function f() {\n  class x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/fn-none-class-iface", .source = "function f() {\n  class x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-class-let", .source = "function f() {\n  class x {}\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/fn-none-class-ns", .source = "function f() {\n  class x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 30, .end = 39 }} },
    .{ .name = "decl/fn-none-class-type", .source = "function f() {\n  class x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/fn-none-class-var", .source = "function f() {\n  class x {}\n  var x;\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/fn-none-const-class", .source = "function f() {\n  const x = 1;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/fn-none-const-const", .source = "function f() {\n  const x = 1;\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/fn-none-const-enum", .source = "function f() {\n  const x = 1;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 37, .end = 38 } } },
    .{ .name = "decl/fn-none-const-fn", .source = "function f() {\n  const x = 1;\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/fn-none-const-iface", .source = "function f() {\n  const x = 1;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-const-let", .source = "function f() {\n  const x = 1;\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/fn-none-const-ns", .source = "function f() {\n  const x = 1;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 32, .end = 41 }} },
    .{ .name = "decl/fn-none-const-type", .source = "function f() {\n  const x = 1;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-const-var", .source = "function f() {\n  const x = 1;\n  var x;\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 24 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/fn-none-enum-class", .source = "function f() {\n  enum x { A }\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 22, .end = 23 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/fn-none-enum-const", .source = "function f() {\n  enum x { A }\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 22, .end = 23 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/fn-none-enum-enum", .source = "function f() {\n  enum x { A }\n  enum x { A }\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-enum-fn", .source = "function f() {\n  enum x { A }\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-enum-iface", .source = "function f() {\n  enum x { A }\n  interface x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 22, .end = 23 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/fn-none-enum-let", .source = "function f() {\n  enum x { A }\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 22, .end = 23 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/fn-none-enum-ns", .source = "function f() {\n  enum x { A }\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 32, .end = 41 }} },
    .{ .name = "decl/fn-none-enum-type", .source = "function f() {\n  enum x { A }\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 22, .end = 23 }, .{ .start = 37, .end = 38 } } },
    .{ .name = "decl/fn-none-enum-var", .source = "function f() {\n  enum x { A }\n  var x;\n}\nexport {};\n", .expect = &.{ .{ .start = 22, .end = 23 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/fn-none-fn-class", .source = "function f() {\n  function x() {}\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/fn-none-fn-const", .source = "function f() {\n  function x() {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/fn-none-fn-enum", .source = "function f() {\n  function x() {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/fn-none-fn-fn", .source = "function f() {\n  function x() {}\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "decl/fn-none-fn-iface", .source = "function f() {\n  function x() {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-fn-let", .source = "function f() {\n  function x() {}\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/fn-none-fn-ns", .source = "function f() {\n  function x() {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 35, .end = 44 }} },
    .{ .name = "decl/fn-none-fn-type", .source = "function f() {\n  function x() {}\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-fn-var", .source = "function f() {\n  function x() {}\n  var x;\n}\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/fn-none-iface-class", .source = "function f() {\n  interface x {}\n  class x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-iface-const", .source = "function f() {\n  interface x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-iface-enum", .source = "function f() {\n  interface x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/fn-none-iface-fn", .source = "function f() {\n  interface x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-iface-iface", .source = "function f() {\n  interface x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-iface-let", .source = "function f() {\n  interface x {}\n  let x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-iface-ns", .source = "function f() {\n  interface x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 34, .end = 43 }} },
    .{ .name = "decl/fn-none-iface-type", .source = "function f() {\n  interface x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/fn-none-iface-var", .source = "function f() {\n  interface x {}\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-let-class", .source = "function f() {\n  let x;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/fn-none-let-const", .source = "function f() {\n  let x;\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/fn-none-let-enum", .source = "function f() {\n  let x;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/fn-none-let-fn", .source = "function f() {\n  let x;\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/fn-none-let-iface", .source = "function f() {\n  let x;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-let-let", .source = "function f() {\n  let x;\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/fn-none-let-ns", .source = "function f() {\n  let x;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 26, .end = 35 }} },
    .{ .name = "decl/fn-none-let-type", .source = "function f() {\n  let x;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-let-var", .source = "function f() {\n  let x;\n  var x;\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/fn-none-ns-class", .source = "function f() {\n  namespace x {}\n  class x {}\n}\nexport {};\n", .expect = &.{.{ .start = 17, .end = 26 }} },
    .{ .name = "decl/fn-none-ns-const", .source = "function f() {\n  namespace x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{.{ .start = 17, .end = 26 }} },
    .{ .name = "decl/fn-none-ns-enum", .source = "function f() {\n  namespace x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{.{ .start = 17, .end = 26 }} },
    .{ .name = "decl/fn-none-ns-fn", .source = "function f() {\n  namespace x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{.{ .start = 17, .end = 26 }} },
    .{ .name = "decl/fn-none-ns-iface", .source = "function f() {\n  namespace x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{.{ .start = 17, .end = 26 }} },
    .{ .name = "decl/fn-none-ns-let", .source = "function f() {\n  namespace x {}\n  let x;\n}\nexport {};\n", .expect = &.{.{ .start = 17, .end = 26 }} },
    .{ .name = "decl/fn-none-ns-ns", .source = "function f() {\n  namespace x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 17, .end = 26 }, .{ .start = 34, .end = 43 } } },
    .{ .name = "decl/fn-none-ns-type", .source = "function f() {\n  namespace x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{.{ .start = 17, .end = 26 }} },
    .{ .name = "decl/fn-none-ns-var", .source = "function f() {\n  namespace x {}\n  var x;\n}\nexport {};\n", .expect = &.{.{ .start = 17, .end = 26 }} },
    .{ .name = "decl/fn-none-type-class", .source = "function f() {\n  type x = number;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 22, .end = 23 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/fn-none-type-const", .source = "function f() {\n  type x = number;\n  const x = 1;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-type-enum", .source = "function f() {\n  type x = number;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 22, .end = 23 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/fn-none-type-fn", .source = "function f() {\n  type x = number;\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-type-iface", .source = "function f() {\n  type x = number;\n  interface x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 22, .end = 23 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "decl/fn-none-type-let", .source = "function f() {\n  type x = number;\n  let x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-type-ns", .source = "function f() {\n  type x = number;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 36, .end = 45 }} },
    .{ .name = "decl/fn-none-type-type", .source = "function f() {\n  type x = number;\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 22, .end = 23 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/fn-none-type-var", .source = "function f() {\n  type x = number;\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-var-class", .source = "function f() {\n  var x;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/fn-none-var-const", .source = "function f() {\n  var x;\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/fn-none-var-enum", .source = "function f() {\n  var x;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/fn-none-var-fn", .source = "function f() {\n  var x;\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/fn-none-var-iface", .source = "function f() {\n  var x;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-var-let", .source = "function f() {\n  var x;\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/fn-none-var-ns", .source = "function f() {\n  var x;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 26, .end = 35 }} },
    .{ .name = "decl/fn-none-var-type", .source = "function f() {\n  var x;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/fn-none-var-var", .source = "function f() {\n  var x;\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-class-class", .source = "\n  export class x {}\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/module-both-class-const", .source = "\n  export class x {}\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/module-both-class-enum", .source = "\n  export class x {}\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/module-both-class-fn", .source = "\n  export class x {}\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 39, .end = 40 }, .{ .start = 16, .end = 17 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/module-both-class-iface", .source = "\n  export class x {}\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-class-let", .source = "\n  export class x {}\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-both-class-ns", .source = "\n  export class x {}\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-class-type", .source = "\n  export class x {}\n  export type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/module-both-class-var", .source = "\n  export class x {}\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-both-const-class", .source = "\n  export const x = 1;\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/module-both-const-const", .source = "\n  export const x = 1;\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/module-both-const-enum", .source = "\n  export const x = 1;\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 37, .end = 38 } } },
    .{ .name = "decl/module-both-const-fn", .source = "\n  export const x = 1;\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/module-both-const-iface", .source = "\n  export const x = 1;\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-const-let", .source = "\n  export const x = 1;\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/module-both-const-ns", .source = "\n  export const x = 1;\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-const-type", .source = "\n  export const x = 1;\n  export type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-const-var", .source = "\n  export const x = 1;\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/module-both-enum-class", .source = "\n  export enum x { A }\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/module-both-enum-const", .source = "\n  export enum x { A }\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/module-both-enum-enum", .source = "\n  export enum x { A }\n  export enum x { A }\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-enum-fn", .source = "\n  export enum x { A }\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/module-both-enum-iface", .source = "\n  export enum x { A }\n  export interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/module-both-enum-let", .source = "\n  export enum x { A }\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/module-both-enum-ns", .source = "\n  export enum x { A }\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-enum-type", .source = "\n  export enum x { A }\n  export type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 37, .end = 38 } } },
    .{ .name = "decl/module-both-enum-var", .source = "\n  export enum x { A }\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/module-both-fn-class", .source = "\n  export function x() {}\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 41, .end = 42 }, .{ .start = 19, .end = 20 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/module-both-fn-const", .source = "\n  export function x() {}\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/module-both-fn-enum", .source = "\n  export function x() {}\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/module-both-fn-fn", .source = "\n  export function x() {}\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 44, .end = 45 }, .{ .start = 19, .end = 20 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "decl/module-both-fn-iface", .source = "\n  export function x() {}\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-fn-let", .source = "\n  export function x() {}\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/module-both-fn-ns", .source = "\n  export function x() {}\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-fn-type", .source = "\n  export function x() {}\n  export type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-fn-var", .source = "\n  export function x() {}\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/module-both-iface-class", .source = "\n  export interface x {}\n  export class x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-iface-const", .source = "\n  export interface x {}\n  export const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-iface-enum", .source = "\n  export interface x {}\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 20, .end = 21 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/module-both-iface-fn", .source = "\n  export interface x {}\n  export function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-iface-iface", .source = "\n  export interface x {}\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-iface-let", .source = "\n  export interface x {}\n  export let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-iface-ns", .source = "\n  export interface x {}\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-iface-type", .source = "\n  export interface x {}\n  export type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 20, .end = 21 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/module-both-iface-var", .source = "\n  export interface x {}\n  export var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-let-class", .source = "\n  export let x;\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-both-let-const", .source = "\n  export let x;\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-both-let-enum", .source = "\n  export let x;\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/module-both-let-fn", .source = "\n  export let x;\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/module-both-let-iface", .source = "\n  export let x;\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-let-let", .source = "\n  export let x;\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/module-both-let-ns", .source = "\n  export let x;\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-let-type", .source = "\n  export let x;\n  export type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-let-var", .source = "\n  export let x;\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/module-both-ns-class", .source = "\n  export namespace x {}\n  export class x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-ns-const", .source = "\n  export namespace x {}\n  export const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-ns-enum", .source = "\n  export namespace x {}\n  export enum x { A }\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-ns-fn", .source = "\n  export namespace x {}\n  export function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-ns-iface", .source = "\n  export namespace x {}\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-ns-let", .source = "\n  export namespace x {}\n  export let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-ns-ns", .source = "\n  export namespace x {}\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-ns-type", .source = "\n  export namespace x {}\n  export type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-ns-var", .source = "\n  export namespace x {}\n  export var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-type-class", .source = "\n  export type x = number;\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/module-both-type-const", .source = "\n  export type x = number;\n  export const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-type-enum", .source = "\n  export type x = number;\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/module-both-type-fn", .source = "\n  export type x = number;\n  export function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-type-iface", .source = "\n  export type x = number;\n  export interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "decl/module-both-type-let", .source = "\n  export type x = number;\n  export let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-type-ns", .source = "\n  export type x = number;\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-type-type", .source = "\n  export type x = number;\n  export type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/module-both-type-var", .source = "\n  export type x = number;\n  export var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-var-class", .source = "\n  export var x;\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-both-var-const", .source = "\n  export var x;\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-both-var-enum", .source = "\n  export var x;\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/module-both-var-fn", .source = "\n  export var x;\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/module-both-var-iface", .source = "\n  export var x;\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-var-let", .source = "\n  export var x;\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/module-both-var-ns", .source = "\n  export var x;\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-var-type", .source = "\n  export var x;\n  export type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-both-var-var", .source = "\n  export var x;\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/module-first-class-class", .source = "\n  export class x {}\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-first-class-const", .source = "\n  export class x {}\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-first-class-enum", .source = "\n  export class x {}\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/module-first-class-fn", .source = "\n  export class x {}\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 16, .end = 17 }, .{ .start = 32, .end = 33 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-first-class-iface", .source = "\n  export class x {}\n  interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 33, .end = 34 } } },
    .{ .name = "decl/module-first-class-let", .source = "\n  export class x {}\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/module-first-class-ns", .source = "\n  export class x {}\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-class-type", .source = "\n  export class x {}\n  type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/module-first-class-var", .source = "\n  export class x {}\n  var x;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/module-first-const-class", .source = "\n  export const x = 1;\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/module-first-const-const", .source = "\n  export const x = 1;\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/module-first-const-enum", .source = "\n  export const x = 1;\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/module-first-const-fn", .source = "\n  export const x = 1;\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-first-const-iface", .source = "\n  export const x = 1;\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-const-let", .source = "\n  export const x = 1;\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-first-const-ns", .source = "\n  export const x = 1;\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-const-type", .source = "\n  export const x = 1;\n  type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-const-var", .source = "\n  export const x = 1;\n  var x;\n\nexport {};\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-first-enum-class", .source = "\n  export enum x { A }\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/module-first-enum-const", .source = "\n  export enum x { A }\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/module-first-enum-enum", .source = "\n  export enum x { A }\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/module-first-enum-fn", .source = "\n  export enum x { A }\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-first-enum-iface", .source = "\n  export enum x { A }\n  interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/module-first-enum-let", .source = "\n  export enum x { A }\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-first-enum-ns", .source = "\n  export enum x { A }\n  namespace x {}\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/module-first-enum-type", .source = "\n  export enum x { A }\n  type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/module-first-enum-var", .source = "\n  export enum x { A }\n  var x;\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-first-fn-class", .source = "\n  export function x() {}\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-first-fn-const", .source = "\n  export function x() {}\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-first-fn-enum", .source = "\n  export function x() {}\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 33, .end = 34 } } },
    .{ .name = "decl/module-first-fn-fn", .source = "\n  export function x() {}\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 37, .end = 38 } } },
    .{ .name = "decl/module-first-fn-iface", .source = "\n  export function x() {}\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-fn-let", .source = "\n  export function x() {}\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-first-fn-ns", .source = "\n  export function x() {}\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-fn-type", .source = "\n  export function x() {}\n  type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-fn-var", .source = "\n  export function x() {}\n  var x;\n\nexport {};\n", .expect = &.{ .{ .start = 19, .end = 20 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-first-iface-class", .source = "\n  export interface x {}\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 20, .end = 21 }, .{ .start = 33, .end = 34 } } },
    .{ .name = "decl/module-first-iface-const", .source = "\n  export interface x {}\n  const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-iface-enum", .source = "\n  export interface x {}\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 20, .end = 21 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-first-iface-fn", .source = "\n  export interface x {}\n  function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-iface-iface", .source = "\n  export interface x {}\n  interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 20, .end = 21 }, .{ .start = 37, .end = 38 } } },
    .{ .name = "decl/module-first-iface-let", .source = "\n  export interface x {}\n  let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-iface-ns", .source = "\n  export interface x {}\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-iface-type", .source = "\n  export interface x {}\n  type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 20, .end = 21 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-first-iface-var", .source = "\n  export interface x {}\n  var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-let-class", .source = "\n  export let x;\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-first-let-const", .source = "\n  export let x;\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-first-let-enum", .source = "\n  export let x;\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "decl/module-first-let-fn", .source = "\n  export let x;\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/module-first-let-iface", .source = "\n  export let x;\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-let-let", .source = "\n  export let x;\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/module-first-let-ns", .source = "\n  export let x;\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-let-type", .source = "\n  export let x;\n  type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-let-var", .source = "\n  export let x;\n  var x;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/module-first-ns-class", .source = "\n  export namespace x {}\n  class x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-ns-const", .source = "\n  export namespace x {}\n  const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-ns-enum", .source = "\n  export namespace x {}\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 20, .end = 21 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-first-ns-fn", .source = "\n  export namespace x {}\n  function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-ns-iface", .source = "\n  export namespace x {}\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-ns-let", .source = "\n  export namespace x {}\n  let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-ns-ns", .source = "\n  export namespace x {}\n  namespace x {}\n\nexport {};\n", .expect = &.{ .{ .start = 20, .end = 21 }, .{ .start = 37, .end = 38 } } },
    .{ .name = "decl/module-first-ns-type", .source = "\n  export namespace x {}\n  type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-ns-var", .source = "\n  export namespace x {}\n  var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-type-class", .source = "\n  export type x = number;\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/module-first-type-const", .source = "\n  export type x = number;\n  const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-type-enum", .source = "\n  export type x = number;\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-first-type-fn", .source = "\n  export type x = number;\n  function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-type-iface", .source = "\n  export type x = number;\n  interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/module-first-type-let", .source = "\n  export type x = number;\n  let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-type-ns", .source = "\n  export type x = number;\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-type-type", .source = "\n  export type x = number;\n  type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 15, .end = 16 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-first-type-var", .source = "\n  export type x = number;\n  var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-var-class", .source = "\n  export var x;\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-first-var-const", .source = "\n  export var x;\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-first-var-enum", .source = "\n  export var x;\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "decl/module-first-var-fn", .source = "\n  export var x;\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/module-first-var-iface", .source = "\n  export var x;\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-var-let", .source = "\n  export var x;\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/module-first-var-ns", .source = "\n  export var x;\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-var-type", .source = "\n  export var x;\n  type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-first-var-var", .source = "\n  export var x;\n  var x;\n\nexport {};\n", .expect = &.{ .{ .start = 14, .end = 15 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/module-none-class-class", .source = "\n  class x {}\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/module-none-class-const", .source = "\n  class x {}\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/module-none-class-enum", .source = "\n  class x {}\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "decl/module-none-class-fn", .source = "\n  class x {}\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-none-class-iface", .source = "\n  class x {}\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-class-let", .source = "\n  class x {}\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "decl/module-none-class-ns", .source = "\n  class x {}\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-class-type", .source = "\n  class x {}\n  type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "decl/module-none-class-var", .source = "\n  class x {}\n  var x;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "decl/module-none-const-class", .source = "\n  const x = 1;\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "decl/module-none-const-const", .source = "\n  const x = 1;\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "decl/module-none-const-enum", .source = "\n  const x = 1;\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/module-none-const-fn", .source = "\n  const x = 1;\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/module-none-const-iface", .source = "\n  const x = 1;\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-const-let", .source = "\n  const x = 1;\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/module-none-const-ns", .source = "\n  const x = 1;\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-const-type", .source = "\n  const x = 1;\n  type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-const-var", .source = "\n  const x = 1;\n  var x;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/module-none-enum-class", .source = "\n  enum x { A }\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "decl/module-none-enum-const", .source = "\n  enum x { A }\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "decl/module-none-enum-enum", .source = "\n  enum x { A }\n  enum x { A }\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-enum-fn", .source = "\n  enum x { A }\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/module-none-enum-iface", .source = "\n  enum x { A }\n  interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/module-none-enum-let", .source = "\n  enum x { A }\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/module-none-enum-ns", .source = "\n  enum x { A }\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-enum-type", .source = "\n  enum x { A }\n  type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/module-none-enum-var", .source = "\n  enum x { A }\n  var x;\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/module-none-fn-class", .source = "\n  function x() {}\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/module-none-fn-const", .source = "\n  function x() {}\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/module-none-fn-enum", .source = "\n  function x() {}\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 26, .end = 27 } } },
    .{ .name = "decl/module-none-fn-fn", .source = "\n  function x() {}\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/module-none-fn-iface", .source = "\n  function x() {}\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-fn-let", .source = "\n  function x() {}\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-none-fn-ns", .source = "\n  function x() {}\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-fn-type", .source = "\n  function x() {}\n  type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-fn-var", .source = "\n  function x() {}\n  var x;\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-none-iface-class", .source = "\n  interface x {}\n  class x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-iface-const", .source = "\n  interface x {}\n  const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-iface-enum", .source = "\n  interface x {}\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-none-iface-fn", .source = "\n  interface x {}\n  function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-iface-iface", .source = "\n  interface x {}\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-iface-let", .source = "\n  interface x {}\n  let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-iface-ns", .source = "\n  interface x {}\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-iface-type", .source = "\n  interface x {}\n  type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-none-iface-var", .source = "\n  interface x {}\n  var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-let-class", .source = "\n  let x;\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 18, .end = 19 } } },
    .{ .name = "decl/module-none-let-const", .source = "\n  let x;\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 18, .end = 19 } } },
    .{ .name = "decl/module-none-let-enum", .source = "\n  let x;\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 17, .end = 18 } } },
    .{ .name = "decl/module-none-let-fn", .source = "\n  let x;\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "decl/module-none-let-iface", .source = "\n  let x;\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-let-let", .source = "\n  let x;\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "decl/module-none-let-ns", .source = "\n  let x;\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-let-type", .source = "\n  let x;\n  type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-let-var", .source = "\n  let x;\n  var x;\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "decl/module-none-ns-class", .source = "\n  namespace x {}\n  class x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-ns-const", .source = "\n  namespace x {}\n  const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-ns-enum", .source = "\n  namespace x {}\n  enum x { A }\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-ns-fn", .source = "\n  namespace x {}\n  function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-ns-iface", .source = "\n  namespace x {}\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-ns-let", .source = "\n  namespace x {}\n  let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-ns-ns", .source = "\n  namespace x {}\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-ns-type", .source = "\n  namespace x {}\n  type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-ns-var", .source = "\n  namespace x {}\n  var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-type-class", .source = "\n  type x = number;\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/module-none-type-const", .source = "\n  type x = number;\n  const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-type-enum", .source = "\n  type x = number;\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/module-none-type-fn", .source = "\n  type x = number;\n  function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-type-iface", .source = "\n  type x = number;\n  interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-none-type-let", .source = "\n  type x = number;\n  let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-type-ns", .source = "\n  type x = number;\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-type-type", .source = "\n  type x = number;\n  type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/module-none-type-var", .source = "\n  type x = number;\n  var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-var-class", .source = "\n  var x;\n  class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 18, .end = 19 } } },
    .{ .name = "decl/module-none-var-const", .source = "\n  var x;\n  const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 18, .end = 19 } } },
    .{ .name = "decl/module-none-var-enum", .source = "\n  var x;\n  enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 17, .end = 18 } } },
    .{ .name = "decl/module-none-var-fn", .source = "\n  var x;\n  function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "decl/module-none-var-iface", .source = "\n  var x;\n  interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-var-let", .source = "\n  var x;\n  let x;\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "decl/module-none-var-ns", .source = "\n  var x;\n  namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-var-type", .source = "\n  var x;\n  type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-none-var-var", .source = "\n  var x;\n  var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-class-class", .source = "\n  class x {}\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-second-class-const", .source = "\n  class x {}\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-second-class-enum", .source = "\n  class x {}\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/module-second-class-fn", .source = "\n  class x {}\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-second-class-iface", .source = "\n  class x {}\n  export interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 33, .end = 34 } } },
    .{ .name = "decl/module-second-class-let", .source = "\n  class x {}\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/module-second-class-ns", .source = "\n  class x {}\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-class-type", .source = "\n  class x {}\n  export type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/module-second-class-var", .source = "\n  class x {}\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/module-second-const-class", .source = "\n  const x = 1;\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/module-second-const-const", .source = "\n  const x = 1;\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/module-second-const-enum", .source = "\n  const x = 1;\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/module-second-const-fn", .source = "\n  const x = 1;\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-second-const-iface", .source = "\n  const x = 1;\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-const-let", .source = "\n  const x = 1;\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-second-const-ns", .source = "\n  const x = 1;\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-const-type", .source = "\n  const x = 1;\n  export type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-const-var", .source = "\n  const x = 1;\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-second-enum-class", .source = "\n  enum x { A }\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/module-second-enum-const", .source = "\n  enum x { A }\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 31, .end = 32 } } },
    .{ .name = "decl/module-second-enum-enum", .source = "\n  enum x { A }\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/module-second-enum-fn", .source = "\n  enum x { A }\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-second-enum-iface", .source = "\n  enum x { A }\n  export interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/module-second-enum-let", .source = "\n  enum x { A }\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-second-enum-ns", .source = "\n  enum x { A }\n  export namespace x {}\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/module-second-enum-type", .source = "\n  enum x { A }\n  export type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "decl/module-second-enum-var", .source = "\n  enum x { A }\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "decl/module-second-fn-class", .source = "\n  function x() {}\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 12, .end = 13 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-second-fn-const", .source = "\n  function x() {}\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-second-fn-enum", .source = "\n  function x() {}\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 33, .end = 34 } } },
    .{ .name = "decl/module-second-fn-fn", .source = "\n  function x() {}\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 37, .end = 38 } } },
    .{ .name = "decl/module-second-fn-iface", .source = "\n  function x() {}\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-fn-let", .source = "\n  function x() {}\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-second-fn-ns", .source = "\n  function x() {}\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-fn-type", .source = "\n  function x() {}\n  export type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-fn-var", .source = "\n  function x() {}\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 12, .end = 13 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-second-iface-class", .source = "\n  interface x {}\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 33, .end = 34 } } },
    .{ .name = "decl/module-second-iface-const", .source = "\n  interface x {}\n  export const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-iface-enum", .source = "\n  interface x {}\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-second-iface-fn", .source = "\n  interface x {}\n  export function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-iface-iface", .source = "\n  interface x {}\n  export interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 37, .end = 38 } } },
    .{ .name = "decl/module-second-iface-let", .source = "\n  interface x {}\n  export let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-iface-ns", .source = "\n  interface x {}\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-iface-type", .source = "\n  interface x {}\n  export type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-second-iface-var", .source = "\n  interface x {}\n  export var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-let-class", .source = "\n  let x;\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-second-let-const", .source = "\n  let x;\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-second-let-enum", .source = "\n  let x;\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "decl/module-second-let-fn", .source = "\n  let x;\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/module-second-let-iface", .source = "\n  let x;\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-let-let", .source = "\n  let x;\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/module-second-let-ns", .source = "\n  let x;\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-let-type", .source = "\n  let x;\n  export type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-let-var", .source = "\n  let x;\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/module-second-ns-class", .source = "\n  namespace x {}\n  export class x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-ns-const", .source = "\n  namespace x {}\n  export const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-ns-enum", .source = "\n  namespace x {}\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "decl/module-second-ns-fn", .source = "\n  namespace x {}\n  export function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-ns-iface", .source = "\n  namespace x {}\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-ns-let", .source = "\n  namespace x {}\n  export let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-ns-ns", .source = "\n  namespace x {}\n  export namespace x {}\n\nexport {};\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 37, .end = 38 } } },
    .{ .name = "decl/module-second-ns-type", .source = "\n  namespace x {}\n  export type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-ns-var", .source = "\n  namespace x {}\n  export var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-type-class", .source = "\n  type x = number;\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/module-second-type-const", .source = "\n  type x = number;\n  export const x = 1;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-type-enum", .source = "\n  type x = number;\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-second-type-fn", .source = "\n  type x = number;\n  export function x() {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-type-iface", .source = "\n  type x = number;\n  export interface x {}\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/module-second-type-let", .source = "\n  type x = number;\n  export let x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-type-ns", .source = "\n  type x = number;\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-type-type", .source = "\n  type x = number;\n  export type x = number;\n\nexport {};\n", .expect = &.{ .{ .start = 8, .end = 9 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/module-second-type-var", .source = "\n  type x = number;\n  export var x;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-var-class", .source = "\n  var x;\n  export class x {}\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-second-var-const", .source = "\n  var x;\n  export const x = 1;\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/module-second-var-enum", .source = "\n  var x;\n  export enum x { A }\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "decl/module-second-var-fn", .source = "\n  var x;\n  export function x() {}\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 28, .end = 29 } } },
    .{ .name = "decl/module-second-var-iface", .source = "\n  var x;\n  export interface x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-var-let", .source = "\n  var x;\n  export let x;\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/module-second-var-ns", .source = "\n  var x;\n  export namespace x {}\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-var-type", .source = "\n  var x;\n  export type x = number;\n\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/module-second-var-var", .source = "\n  var x;\n  export var x;\n\nexport {};\n", .expect = &.{ .{ .start = 7, .end = 8 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/ns-both-class-class", .source = "namespace N { export class x {} }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 61, .end = 62 } } },
    .{ .name = "decl/ns-both-class-const", .source = "namespace N { export class x {} }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 61, .end = 62 } } },
    .{ .name = "decl/ns-both-class-enum", .source = "namespace N { export class x {} }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 60, .end = 61 } } },
    .{ .name = "decl/ns-both-class-fn", .source = "namespace N { export class x {} }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-class-iface", .source = "namespace N { export class x {} }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-class-let", .source = "namespace N { export class x {} }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 59, .end = 60 } } },
    .{ .name = "decl/ns-both-class-ns", .source = "namespace N { export class x {} }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-class-type", .source = "namespace N { export class x {} }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 60, .end = 61 } } },
    .{ .name = "decl/ns-both-class-var", .source = "namespace N { export class x {} }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 59, .end = 60 } } },
    .{ .name = "decl/ns-both-const-class", .source = "namespace N { export const x = 1; }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 63, .end = 64 } } },
    .{ .name = "decl/ns-both-const-const", .source = "namespace N { export const x = 1; }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 63, .end = 64 } } },
    .{ .name = "decl/ns-both-const-enum", .source = "namespace N { export const x = 1; }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 62, .end = 63 } } },
    .{ .name = "decl/ns-both-const-fn", .source = "namespace N { export const x = 1; }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 66, .end = 67 } } },
    .{ .name = "decl/ns-both-const-iface", .source = "namespace N { export const x = 1; }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-const-let", .source = "namespace N { export const x = 1; }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 61, .end = 62 } } },
    .{ .name = "decl/ns-both-const-ns", .source = "namespace N { export const x = 1; }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-const-type", .source = "namespace N { export const x = 1; }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-const-var", .source = "namespace N { export const x = 1; }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 61, .end = 62 } } },
    .{ .name = "decl/ns-both-enum-class", .source = "namespace N { export enum x { A } }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 63, .end = 64 } } },
    .{ .name = "decl/ns-both-enum-const", .source = "namespace N { export enum x { A } }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 63, .end = 64 } } },
    .{ .name = "decl/ns-both-enum-enum", .source = "namespace N { export enum x { A } }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-enum-fn", .source = "namespace N { export enum x { A } }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 66, .end = 67 } } },
    .{ .name = "decl/ns-both-enum-iface", .source = "namespace N { export enum x { A } }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 67, .end = 68 } } },
    .{ .name = "decl/ns-both-enum-let", .source = "namespace N { export enum x { A } }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 61, .end = 62 } } },
    .{ .name = "decl/ns-both-enum-ns", .source = "namespace N { export enum x { A } }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-enum-type", .source = "namespace N { export enum x { A } }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 62, .end = 63 } } },
    .{ .name = "decl/ns-both-enum-var", .source = "namespace N { export enum x { A } }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 61, .end = 62 } } },
    .{ .name = "decl/ns-both-fn-class", .source = "namespace N { export function x() {} }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-fn-const", .source = "namespace N { export function x() {} }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 66, .end = 67 } } },
    .{ .name = "decl/ns-both-fn-enum", .source = "namespace N { export function x() {} }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 65, .end = 66 } } },
    .{ .name = "decl/ns-both-fn-fn", .source = "namespace N { export function x() {} }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-fn-iface", .source = "namespace N { export function x() {} }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-fn-let", .source = "namespace N { export function x() {} }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 64, .end = 65 } } },
    .{ .name = "decl/ns-both-fn-ns", .source = "namespace N { export function x() {} }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-fn-type", .source = "namespace N { export function x() {} }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-fn-var", .source = "namespace N { export function x() {} }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 64, .end = 65 } } },
    .{ .name = "decl/ns-both-iface-class", .source = "namespace N { export interface x {} }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-iface-const", .source = "namespace N { export interface x {} }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-iface-enum", .source = "namespace N { export interface x {} }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{ .{ .start = 31, .end = 32 }, .{ .start = 64, .end = 65 } } },
    .{ .name = "decl/ns-both-iface-fn", .source = "namespace N { export interface x {} }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-iface-iface", .source = "namespace N { export interface x {} }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-iface-let", .source = "namespace N { export interface x {} }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-iface-ns", .source = "namespace N { export interface x {} }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-iface-type", .source = "namespace N { export interface x {} }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{ .{ .start = 31, .end = 32 }, .{ .start = 64, .end = 65 } } },
    .{ .name = "decl/ns-both-iface-var", .source = "namespace N { export interface x {} }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-let-class", .source = "namespace N { export let x; }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 57, .end = 58 } } },
    .{ .name = "decl/ns-both-let-const", .source = "namespace N { export let x; }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 57, .end = 58 } } },
    .{ .name = "decl/ns-both-let-enum", .source = "namespace N { export let x; }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 56, .end = 57 } } },
    .{ .name = "decl/ns-both-let-fn", .source = "namespace N { export let x; }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 60, .end = 61 } } },
    .{ .name = "decl/ns-both-let-iface", .source = "namespace N { export let x; }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-let-let", .source = "namespace N { export let x; }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 55, .end = 56 } } },
    .{ .name = "decl/ns-both-let-ns", .source = "namespace N { export let x; }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-let-type", .source = "namespace N { export let x; }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-let-var", .source = "namespace N { export let x; }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 55, .end = 56 } } },
    .{ .name = "decl/ns-both-ns-class", .source = "namespace N { export namespace x {} }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-ns-const", .source = "namespace N { export namespace x {} }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-ns-enum", .source = "namespace N { export namespace x {} }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-ns-fn", .source = "namespace N { export namespace x {} }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-ns-iface", .source = "namespace N { export namespace x {} }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-ns-let", .source = "namespace N { export namespace x {} }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-ns-ns", .source = "namespace N { export namespace x {} }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-ns-type", .source = "namespace N { export namespace x {} }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-ns-var", .source = "namespace N { export namespace x {} }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-type-class", .source = "namespace N { export type x = number; }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 67, .end = 68 } } },
    .{ .name = "decl/ns-both-type-const", .source = "namespace N { export type x = number; }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-type-enum", .source = "namespace N { export type x = number; }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 66, .end = 67 } } },
    .{ .name = "decl/ns-both-type-fn", .source = "namespace N { export type x = number; }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-type-iface", .source = "namespace N { export type x = number; }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 71, .end = 72 } } },
    .{ .name = "decl/ns-both-type-let", .source = "namespace N { export type x = number; }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-type-ns", .source = "namespace N { export type x = number; }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-type-type", .source = "namespace N { export type x = number; }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 66, .end = 67 } } },
    .{ .name = "decl/ns-both-type-var", .source = "namespace N { export type x = number; }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-var-class", .source = "namespace N { export var x; }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 57, .end = 58 } } },
    .{ .name = "decl/ns-both-var-const", .source = "namespace N { export var x; }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 57, .end = 58 } } },
    .{ .name = "decl/ns-both-var-enum", .source = "namespace N { export var x; }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 56, .end = 57 } } },
    .{ .name = "decl/ns-both-var-fn", .source = "namespace N { export var x; }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 60, .end = 61 } } },
    .{ .name = "decl/ns-both-var-iface", .source = "namespace N { export var x; }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-var-let", .source = "namespace N { export var x; }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 55, .end = 56 } } },
    .{ .name = "decl/ns-both-var-ns", .source = "namespace N { export var x; }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-var-type", .source = "namespace N { export var x; }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-both-var-var", .source = "namespace N { export var x; }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-class-class", .source = "namespace N { export class x {} }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-class-const", .source = "namespace N { export class x {} }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-class-enum", .source = "namespace N { export class x {} }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-class-fn", .source = "namespace N { export class x {} }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-class-iface", .source = "namespace N { export class x {} }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-class-let", .source = "namespace N { export class x {} }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-class-ns", .source = "namespace N { export class x {} }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-class-type", .source = "namespace N { export class x {} }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-class-var", .source = "namespace N { export class x {} }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-const-class", .source = "namespace N { export const x = 1; }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-const-const", .source = "namespace N { export const x = 1; }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-const-enum", .source = "namespace N { export const x = 1; }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-const-fn", .source = "namespace N { export const x = 1; }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-const-iface", .source = "namespace N { export const x = 1; }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-const-let", .source = "namespace N { export const x = 1; }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-const-ns", .source = "namespace N { export const x = 1; }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-const-type", .source = "namespace N { export const x = 1; }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-const-var", .source = "namespace N { export const x = 1; }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-enum-class", .source = "namespace N { export enum x { A } }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-enum-const", .source = "namespace N { export enum x { A } }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-enum-enum", .source = "namespace N { export enum x { A } }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-enum-fn", .source = "namespace N { export enum x { A } }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-enum-iface", .source = "namespace N { export enum x { A } }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-enum-let", .source = "namespace N { export enum x { A } }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-enum-ns", .source = "namespace N { export enum x { A } }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-enum-type", .source = "namespace N { export enum x { A } }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-enum-var", .source = "namespace N { export enum x { A } }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-fn-class", .source = "namespace N { export function x() {} }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-fn-const", .source = "namespace N { export function x() {} }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-fn-enum", .source = "namespace N { export function x() {} }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-fn-fn", .source = "namespace N { export function x() {} }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-fn-iface", .source = "namespace N { export function x() {} }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-fn-let", .source = "namespace N { export function x() {} }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-fn-ns", .source = "namespace N { export function x() {} }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-fn-type", .source = "namespace N { export function x() {} }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-fn-var", .source = "namespace N { export function x() {} }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-iface-class", .source = "namespace N { export interface x {} }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-iface-const", .source = "namespace N { export interface x {} }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-iface-enum", .source = "namespace N { export interface x {} }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-iface-fn", .source = "namespace N { export interface x {} }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-iface-iface", .source = "namespace N { export interface x {} }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-iface-let", .source = "namespace N { export interface x {} }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-iface-ns", .source = "namespace N { export interface x {} }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-iface-type", .source = "namespace N { export interface x {} }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-iface-var", .source = "namespace N { export interface x {} }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-let-class", .source = "namespace N { export let x; }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-let-const", .source = "namespace N { export let x; }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-let-enum", .source = "namespace N { export let x; }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-let-fn", .source = "namespace N { export let x; }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-let-iface", .source = "namespace N { export let x; }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-let-let", .source = "namespace N { export let x; }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-let-ns", .source = "namespace N { export let x; }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-let-type", .source = "namespace N { export let x; }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-let-var", .source = "namespace N { export let x; }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-ns-class", .source = "namespace N { export namespace x {} }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-ns-const", .source = "namespace N { export namespace x {} }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-ns-enum", .source = "namespace N { export namespace x {} }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-ns-fn", .source = "namespace N { export namespace x {} }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-ns-iface", .source = "namespace N { export namespace x {} }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-ns-let", .source = "namespace N { export namespace x {} }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-ns-ns", .source = "namespace N { export namespace x {} }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-ns-type", .source = "namespace N { export namespace x {} }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-ns-var", .source = "namespace N { export namespace x {} }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-type-class", .source = "namespace N { export type x = number; }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-type-const", .source = "namespace N { export type x = number; }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-type-enum", .source = "namespace N { export type x = number; }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-type-fn", .source = "namespace N { export type x = number; }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-type-iface", .source = "namespace N { export type x = number; }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-type-let", .source = "namespace N { export type x = number; }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-type-ns", .source = "namespace N { export type x = number; }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-type-type", .source = "namespace N { export type x = number; }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-type-var", .source = "namespace N { export type x = number; }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-var-class", .source = "namespace N { export var x; }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-var-const", .source = "namespace N { export var x; }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-var-enum", .source = "namespace N { export var x; }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-var-fn", .source = "namespace N { export var x; }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-var-iface", .source = "namespace N { export var x; }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-var-let", .source = "namespace N { export var x; }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-var-ns", .source = "namespace N { export var x; }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-var-type", .source = "namespace N { export var x; }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-first-var-var", .source = "namespace N { export var x; }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-class-class", .source = "namespace N { class x {} }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-class-const", .source = "namespace N { class x {} }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-class-enum", .source = "namespace N { class x {} }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-class-fn", .source = "namespace N { class x {} }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-class-iface", .source = "namespace N { class x {} }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-class-let", .source = "namespace N { class x {} }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-class-ns", .source = "namespace N { class x {} }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-class-type", .source = "namespace N { class x {} }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-class-var", .source = "namespace N { class x {} }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-const-class", .source = "namespace N { const x = 1; }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-const-const", .source = "namespace N { const x = 1; }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-const-enum", .source = "namespace N { const x = 1; }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-const-fn", .source = "namespace N { const x = 1; }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-const-iface", .source = "namespace N { const x = 1; }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-const-let", .source = "namespace N { const x = 1; }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-const-ns", .source = "namespace N { const x = 1; }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-const-type", .source = "namespace N { const x = 1; }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-const-var", .source = "namespace N { const x = 1; }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-enum-class", .source = "namespace N { enum x { A } }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-enum-const", .source = "namespace N { enum x { A } }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-enum-enum", .source = "namespace N { enum x { A } }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-enum-fn", .source = "namespace N { enum x { A } }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-enum-iface", .source = "namespace N { enum x { A } }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-enum-let", .source = "namespace N { enum x { A } }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-enum-ns", .source = "namespace N { enum x { A } }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-enum-type", .source = "namespace N { enum x { A } }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-enum-var", .source = "namespace N { enum x { A } }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-fn-class", .source = "namespace N { function x() {} }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-fn-const", .source = "namespace N { function x() {} }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-fn-enum", .source = "namespace N { function x() {} }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-fn-fn", .source = "namespace N { function x() {} }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-fn-iface", .source = "namespace N { function x() {} }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-fn-let", .source = "namespace N { function x() {} }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-fn-ns", .source = "namespace N { function x() {} }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-fn-type", .source = "namespace N { function x() {} }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-fn-var", .source = "namespace N { function x() {} }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-iface-class", .source = "namespace N { interface x {} }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-iface-const", .source = "namespace N { interface x {} }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-iface-enum", .source = "namespace N { interface x {} }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-iface-fn", .source = "namespace N { interface x {} }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-iface-iface", .source = "namespace N { interface x {} }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-iface-let", .source = "namespace N { interface x {} }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-iface-ns", .source = "namespace N { interface x {} }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-iface-type", .source = "namespace N { interface x {} }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-iface-var", .source = "namespace N { interface x {} }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-let-class", .source = "namespace N { let x; }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-let-const", .source = "namespace N { let x; }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-let-enum", .source = "namespace N { let x; }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-let-fn", .source = "namespace N { let x; }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-let-iface", .source = "namespace N { let x; }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-let-let", .source = "namespace N { let x; }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-let-ns", .source = "namespace N { let x; }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-let-type", .source = "namespace N { let x; }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-let-var", .source = "namespace N { let x; }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-ns-class", .source = "namespace N { namespace x {} }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-ns-const", .source = "namespace N { namespace x {} }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-ns-enum", .source = "namespace N { namespace x {} }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-ns-fn", .source = "namespace N { namespace x {} }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-ns-iface", .source = "namespace N { namespace x {} }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-ns-let", .source = "namespace N { namespace x {} }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-ns-ns", .source = "namespace N { namespace x {} }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-ns-type", .source = "namespace N { namespace x {} }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-ns-var", .source = "namespace N { namespace x {} }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-type-class", .source = "namespace N { type x = number; }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-type-const", .source = "namespace N { type x = number; }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-type-enum", .source = "namespace N { type x = number; }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-type-fn", .source = "namespace N { type x = number; }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-type-iface", .source = "namespace N { type x = number; }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-type-let", .source = "namespace N { type x = number; }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-type-ns", .source = "namespace N { type x = number; }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-type-type", .source = "namespace N { type x = number; }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-type-var", .source = "namespace N { type x = number; }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-var-class", .source = "namespace N { var x; }\nnamespace N { class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-var-const", .source = "namespace N { var x; }\nnamespace N { const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-var-enum", .source = "namespace N { var x; }\nnamespace N { enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-var-fn", .source = "namespace N { var x; }\nnamespace N { function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-var-iface", .source = "namespace N { var x; }\nnamespace N { interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-var-let", .source = "namespace N { var x; }\nnamespace N { let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-var-ns", .source = "namespace N { var x; }\nnamespace N { namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-var-type", .source = "namespace N { var x; }\nnamespace N { type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-none-var-var", .source = "namespace N { var x; }\nnamespace N { var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-class-class", .source = "namespace N { class x {} }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-class-const", .source = "namespace N { class x {} }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-class-enum", .source = "namespace N { class x {} }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-class-fn", .source = "namespace N { class x {} }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-class-iface", .source = "namespace N { class x {} }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-class-let", .source = "namespace N { class x {} }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-class-ns", .source = "namespace N { class x {} }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-class-type", .source = "namespace N { class x {} }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-class-var", .source = "namespace N { class x {} }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-const-class", .source = "namespace N { const x = 1; }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-const-const", .source = "namespace N { const x = 1; }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-const-enum", .source = "namespace N { const x = 1; }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-const-fn", .source = "namespace N { const x = 1; }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-const-iface", .source = "namespace N { const x = 1; }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-const-let", .source = "namespace N { const x = 1; }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-const-ns", .source = "namespace N { const x = 1; }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-const-type", .source = "namespace N { const x = 1; }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-const-var", .source = "namespace N { const x = 1; }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-enum-class", .source = "namespace N { enum x { A } }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-enum-const", .source = "namespace N { enum x { A } }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-enum-enum", .source = "namespace N { enum x { A } }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-enum-fn", .source = "namespace N { enum x { A } }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-enum-iface", .source = "namespace N { enum x { A } }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-enum-let", .source = "namespace N { enum x { A } }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-enum-ns", .source = "namespace N { enum x { A } }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-enum-type", .source = "namespace N { enum x { A } }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-enum-var", .source = "namespace N { enum x { A } }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-fn-class", .source = "namespace N { function x() {} }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-fn-const", .source = "namespace N { function x() {} }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-fn-enum", .source = "namespace N { function x() {} }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-fn-fn", .source = "namespace N { function x() {} }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-fn-iface", .source = "namespace N { function x() {} }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-fn-let", .source = "namespace N { function x() {} }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-fn-ns", .source = "namespace N { function x() {} }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-fn-type", .source = "namespace N { function x() {} }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-fn-var", .source = "namespace N { function x() {} }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-iface-class", .source = "namespace N { interface x {} }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-iface-const", .source = "namespace N { interface x {} }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-iface-enum", .source = "namespace N { interface x {} }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-iface-fn", .source = "namespace N { interface x {} }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-iface-iface", .source = "namespace N { interface x {} }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-iface-let", .source = "namespace N { interface x {} }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-iface-ns", .source = "namespace N { interface x {} }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-iface-type", .source = "namespace N { interface x {} }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-iface-var", .source = "namespace N { interface x {} }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-let-class", .source = "namespace N { let x; }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-let-const", .source = "namespace N { let x; }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-let-enum", .source = "namespace N { let x; }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-let-fn", .source = "namespace N { let x; }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-let-iface", .source = "namespace N { let x; }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-let-let", .source = "namespace N { let x; }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-let-ns", .source = "namespace N { let x; }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-let-type", .source = "namespace N { let x; }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-let-var", .source = "namespace N { let x; }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-ns-class", .source = "namespace N { namespace x {} }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-ns-const", .source = "namespace N { namespace x {} }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-ns-enum", .source = "namespace N { namespace x {} }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-ns-fn", .source = "namespace N { namespace x {} }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-ns-iface", .source = "namespace N { namespace x {} }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-ns-let", .source = "namespace N { namespace x {} }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-ns-ns", .source = "namespace N { namespace x {} }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-ns-type", .source = "namespace N { namespace x {} }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-ns-var", .source = "namespace N { namespace x {} }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-type-class", .source = "namespace N { type x = number; }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-type-const", .source = "namespace N { type x = number; }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-type-enum", .source = "namespace N { type x = number; }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-type-fn", .source = "namespace N { type x = number; }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-type-iface", .source = "namespace N { type x = number; }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-type-let", .source = "namespace N { type x = number; }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-type-ns", .source = "namespace N { type x = number; }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-type-type", .source = "namespace N { type x = number; }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-type-var", .source = "namespace N { type x = number; }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-var-class", .source = "namespace N { var x; }\nnamespace N { export class x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-var-const", .source = "namespace N { var x; }\nnamespace N { export const x = 1; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-var-enum", .source = "namespace N { var x; }\nnamespace N { export enum x { A } }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-var-fn", .source = "namespace N { var x; }\nnamespace N { export function x() {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-var-iface", .source = "namespace N { var x; }\nnamespace N { export interface x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-var-let", .source = "namespace N { var x; }\nnamespace N { export let x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-var-ns", .source = "namespace N { var x; }\nnamespace N { export namespace x {} }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-var-type", .source = "namespace N { var x; }\nnamespace N { export type x = number; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/ns-second-var-var", .source = "namespace N { var x; }\nnamespace N { export var x; }\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/script-none-class-class", .source = "class x {}\nclass x {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 17, .end = 18 } } },
    .{ .name = "decl/script-none-class-const", .source = "class x {}\nconst x = 1;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 17, .end = 18 } } },
    .{ .name = "decl/script-none-class-enum", .source = "class x {}\nenum x { A }\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "decl/script-none-class-fn", .source = "class x {}\nfunction x() {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "decl/script-none-class-iface", .source = "class x {}\ninterface x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-class-let", .source = "class x {}\nlet x;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 15, .end = 16 } } },
    .{ .name = "decl/script-none-class-ns", .source = "class x {}\nnamespace x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-class-type", .source = "class x {}\ntype x = number;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "decl/script-none-class-var", .source = "class x {}\nvar x;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 15, .end = 16 } } },
    .{ .name = "decl/script-none-const-class", .source = "const x = 1;\nclass x {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 19, .end = 20 } } },
    .{ .name = "decl/script-none-const-const", .source = "const x = 1;\nconst x = 1;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 19, .end = 20 } } },
    .{ .name = "decl/script-none-const-enum", .source = "const x = 1;\nenum x { A }\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 18, .end = 19 } } },
    .{ .name = "decl/script-none-const-fn", .source = "const x = 1;\nfunction x() {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/script-none-const-iface", .source = "const x = 1;\ninterface x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-const-let", .source = "const x = 1;\nlet x;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 17, .end = 18 } } },
    .{ .name = "decl/script-none-const-ns", .source = "const x = 1;\nnamespace x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-const-type", .source = "const x = 1;\ntype x = number;\n", .expect = &.{} },
    .{ .name = "decl/script-none-const-var", .source = "const x = 1;\nvar x;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 17, .end = 18 } } },
    .{ .name = "decl/script-none-enum-class", .source = "enum x { A }\nclass x {}\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 19, .end = 20 } } },
    .{ .name = "decl/script-none-enum-const", .source = "enum x { A }\nconst x = 1;\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 19, .end = 20 } } },
    .{ .name = "decl/script-none-enum-enum", .source = "enum x { A }\nenum x { A }\n", .expect = &.{} },
    .{ .name = "decl/script-none-enum-fn", .source = "enum x { A }\nfunction x() {}\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/script-none-enum-iface", .source = "enum x { A }\ninterface x {}\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/script-none-enum-let", .source = "enum x { A }\nlet x;\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 17, .end = 18 } } },
    .{ .name = "decl/script-none-enum-ns", .source = "enum x { A }\nnamespace x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-enum-type", .source = "enum x { A }\ntype x = number;\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 18, .end = 19 } } },
    .{ .name = "decl/script-none-enum-var", .source = "enum x { A }\nvar x;\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 17, .end = 18 } } },
    .{ .name = "decl/script-none-fn-class", .source = "function x() {}\nclass x {}\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/script-none-fn-const", .source = "function x() {}\nconst x = 1;\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/script-none-fn-enum", .source = "function x() {}\nenum x { A }\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "decl/script-none-fn-fn", .source = "function x() {}\nfunction x() {}\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "decl/script-none-fn-iface", .source = "function x() {}\ninterface x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-fn-let", .source = "function x() {}\nlet x;\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "decl/script-none-fn-ns", .source = "function x() {}\nnamespace x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-fn-type", .source = "function x() {}\ntype x = number;\n", .expect = &.{} },
    .{ .name = "decl/script-none-fn-var", .source = "function x() {}\nvar x;\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "decl/script-none-iface-class", .source = "interface x {}\nclass x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-iface-const", .source = "interface x {}\nconst x = 1;\n", .expect = &.{} },
    .{ .name = "decl/script-none-iface-enum", .source = "interface x {}\nenum x { A }\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "decl/script-none-iface-fn", .source = "interface x {}\nfunction x() {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-iface-iface", .source = "interface x {}\ninterface x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-iface-let", .source = "interface x {}\nlet x;\n", .expect = &.{} },
    .{ .name = "decl/script-none-iface-ns", .source = "interface x {}\nnamespace x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-iface-type", .source = "interface x {}\ntype x = number;\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "decl/script-none-iface-var", .source = "interface x {}\nvar x;\n", .expect = &.{} },
    .{ .name = "decl/script-none-let-class", .source = "let x;\nclass x {}\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 13, .end = 14 } } },
    .{ .name = "decl/script-none-let-const", .source = "let x;\nconst x = 1;\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 13, .end = 14 } } },
    .{ .name = "decl/script-none-let-enum", .source = "let x;\nenum x { A }\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 12, .end = 13 } } },
    .{ .name = "decl/script-none-let-fn", .source = "let x;\nfunction x() {}\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "decl/script-none-let-iface", .source = "let x;\ninterface x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-let-let", .source = "let x;\nlet x;\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 11, .end = 12 } } },
    .{ .name = "decl/script-none-let-ns", .source = "let x;\nnamespace x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-let-type", .source = "let x;\ntype x = number;\n", .expect = &.{} },
    .{ .name = "decl/script-none-let-var", .source = "let x;\nvar x;\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 11, .end = 12 } } },
    .{ .name = "decl/script-none-ns-class", .source = "namespace x {}\nclass x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-ns-const", .source = "namespace x {}\nconst x = 1;\n", .expect = &.{} },
    .{ .name = "decl/script-none-ns-enum", .source = "namespace x {}\nenum x { A }\n", .expect = &.{} },
    .{ .name = "decl/script-none-ns-fn", .source = "namespace x {}\nfunction x() {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-ns-iface", .source = "namespace x {}\ninterface x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-ns-let", .source = "namespace x {}\nlet x;\n", .expect = &.{} },
    .{ .name = "decl/script-none-ns-ns", .source = "namespace x {}\nnamespace x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-ns-type", .source = "namespace x {}\ntype x = number;\n", .expect = &.{} },
    .{ .name = "decl/script-none-ns-var", .source = "namespace x {}\nvar x;\n", .expect = &.{} },
    .{ .name = "decl/script-none-type-class", .source = "type x = number;\nclass x {}\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "decl/script-none-type-const", .source = "type x = number;\nconst x = 1;\n", .expect = &.{} },
    .{ .name = "decl/script-none-type-enum", .source = "type x = number;\nenum x { A }\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/script-none-type-fn", .source = "type x = number;\nfunction x() {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-type-iface", .source = "type x = number;\ninterface x {}\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "decl/script-none-type-let", .source = "type x = number;\nlet x;\n", .expect = &.{} },
    .{ .name = "decl/script-none-type-ns", .source = "type x = number;\nnamespace x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-type-type", .source = "type x = number;\ntype x = number;\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "decl/script-none-type-var", .source = "type x = number;\nvar x;\n", .expect = &.{} },
    .{ .name = "decl/script-none-var-class", .source = "var x;\nclass x {}\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 13, .end = 14 } } },
    .{ .name = "decl/script-none-var-const", .source = "var x;\nconst x = 1;\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 13, .end = 14 } } },
    .{ .name = "decl/script-none-var-enum", .source = "var x;\nenum x { A }\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 12, .end = 13 } } },
    .{ .name = "decl/script-none-var-fn", .source = "var x;\nfunction x() {}\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "decl/script-none-var-iface", .source = "var x;\ninterface x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-var-let", .source = "var x;\nlet x;\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 11, .end = 12 } } },
    .{ .name = "decl/script-none-var-ns", .source = "var x;\nnamespace x {}\n", .expect = &.{} },
    .{ .name = "decl/script-none-var-type", .source = "var x;\ntype x = number;\n", .expect = &.{} },
    .{ .name = "decl/script-none-var-var", .source = "var x;\nvar x;\n", .expect = &.{} },
    .{ .name = "decl/static-none-class-class", .source = "class C { static {\n  class x {}\n  class x {}\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/static-none-class-const", .source = "class C { static {\n  class x {}\n  const x = 1;\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/static-none-class-enum", .source = "class C { static {\n  class x {}\n  enum x { A }\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/static-none-class-fn", .source = "class C { static {\n  class x {}\n  function x() {}\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "decl/static-none-class-iface", .source = "class C { static {\n  class x {}\n  interface x {}\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-class-let", .source = "class C { static {\n  class x {}\n  let x;\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/static-none-class-ns", .source = "class C { static {\n  class x {}\n  namespace x {}\n} }\n", .expect = &.{.{ .start = 34, .end = 43 }} },
    .{ .name = "decl/static-none-class-type", .source = "class C { static {\n  class x {}\n  type x = number;\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/static-none-class-var", .source = "class C { static {\n  class x {}\n  var x;\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/static-none-const-class", .source = "class C { static {\n  const x = 1;\n  class x {}\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/static-none-const-const", .source = "class C { static {\n  const x = 1;\n  const x = 1;\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/static-none-const-enum", .source = "class C { static {\n  const x = 1;\n  enum x { A }\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/static-none-const-fn", .source = "class C { static {\n  const x = 1;\n  function x() {}\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/static-none-const-iface", .source = "class C { static {\n  const x = 1;\n  interface x {}\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-const-let", .source = "class C { static {\n  const x = 1;\n  let x;\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/static-none-const-ns", .source = "class C { static {\n  const x = 1;\n  namespace x {}\n} }\n", .expect = &.{.{ .start = 36, .end = 45 }} },
    .{ .name = "decl/static-none-const-type", .source = "class C { static {\n  const x = 1;\n  type x = number;\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-const-var", .source = "class C { static {\n  const x = 1;\n  var x;\n} }\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 40, .end = 41 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/static-none-enum-class", .source = "class C { static {\n  enum x { A }\n  class x {}\n} }\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/static-none-enum-const", .source = "class C { static {\n  enum x { A }\n  const x = 1;\n} }\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/static-none-enum-enum", .source = "class C { static {\n  enum x { A }\n  enum x { A }\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-enum-fn", .source = "class C { static {\n  enum x { A }\n  function x() {}\n} }\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/static-none-enum-iface", .source = "class C { static {\n  enum x { A }\n  interface x {}\n} }\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "decl/static-none-enum-let", .source = "class C { static {\n  enum x { A }\n  let x;\n} }\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/static-none-enum-ns", .source = "class C { static {\n  enum x { A }\n  namespace x {}\n} }\n", .expect = &.{.{ .start = 36, .end = 45 }} },
    .{ .name = "decl/static-none-enum-type", .source = "class C { static {\n  enum x { A }\n  type x = number;\n} }\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/static-none-enum-var", .source = "class C { static {\n  enum x { A }\n  var x;\n} }\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/static-none-fn-class", .source = "class C { static {\n  function x() {}\n  class x {}\n} }\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/static-none-fn-const", .source = "class C { static {\n  function x() {}\n  const x = 1;\n} }\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/static-none-fn-enum", .source = "class C { static {\n  function x() {}\n  enum x { A }\n} }\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "decl/static-none-fn-fn", .source = "class C { static {\n  function x() {}\n  function x() {}\n} }\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 48, .end = 49 } } },
    .{ .name = "decl/static-none-fn-iface", .source = "class C { static {\n  function x() {}\n  interface x {}\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-fn-let", .source = "class C { static {\n  function x() {}\n  let x;\n} }\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "decl/static-none-fn-ns", .source = "class C { static {\n  function x() {}\n  namespace x {}\n} }\n", .expect = &.{.{ .start = 39, .end = 48 }} },
    .{ .name = "decl/static-none-fn-type", .source = "class C { static {\n  function x() {}\n  type x = number;\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-fn-var", .source = "class C { static {\n  function x() {}\n  var x;\n} }\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "decl/static-none-iface-class", .source = "class C { static {\n  interface x {}\n  class x {}\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-iface-const", .source = "class C { static {\n  interface x {}\n  const x = 1;\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-iface-enum", .source = "class C { static {\n  interface x {}\n  enum x { A }\n} }\n", .expect = &.{ .{ .start = 31, .end = 32 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "decl/static-none-iface-fn", .source = "class C { static {\n  interface x {}\n  function x() {}\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-iface-iface", .source = "class C { static {\n  interface x {}\n  interface x {}\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-iface-let", .source = "class C { static {\n  interface x {}\n  let x;\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-iface-ns", .source = "class C { static {\n  interface x {}\n  namespace x {}\n} }\n", .expect = &.{.{ .start = 38, .end = 47 }} },
    .{ .name = "decl/static-none-iface-type", .source = "class C { static {\n  interface x {}\n  type x = number;\n} }\n", .expect = &.{ .{ .start = 31, .end = 32 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "decl/static-none-iface-var", .source = "class C { static {\n  interface x {}\n  var x;\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-let-class", .source = "class C { static {\n  let x;\n  class x {}\n} }\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/static-none-let-const", .source = "class C { static {\n  let x;\n  const x = 1;\n} }\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/static-none-let-enum", .source = "class C { static {\n  let x;\n  enum x { A }\n} }\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/static-none-let-fn", .source = "class C { static {\n  let x;\n  function x() {}\n} }\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/static-none-let-iface", .source = "class C { static {\n  let x;\n  interface x {}\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-let-let", .source = "class C { static {\n  let x;\n  let x;\n} }\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/static-none-let-ns", .source = "class C { static {\n  let x;\n  namespace x {}\n} }\n", .expect = &.{.{ .start = 30, .end = 39 }} },
    .{ .name = "decl/static-none-let-type", .source = "class C { static {\n  let x;\n  type x = number;\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-let-var", .source = "class C { static {\n  let x;\n  var x;\n} }\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/static-none-ns-class", .source = "class C { static {\n  namespace x {}\n  class x {}\n} }\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/static-none-ns-const", .source = "class C { static {\n  namespace x {}\n  const x = 1;\n} }\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/static-none-ns-enum", .source = "class C { static {\n  namespace x {}\n  enum x { A }\n} }\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/static-none-ns-fn", .source = "class C { static {\n  namespace x {}\n  function x() {}\n} }\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/static-none-ns-iface", .source = "class C { static {\n  namespace x {}\n  interface x {}\n} }\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/static-none-ns-let", .source = "class C { static {\n  namespace x {}\n  let x;\n} }\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/static-none-ns-ns", .source = "class C { static {\n  namespace x {}\n  namespace x {}\n} }\n", .expect = &.{ .{ .start = 21, .end = 30 }, .{ .start = 38, .end = 47 } } },
    .{ .name = "decl/static-none-ns-type", .source = "class C { static {\n  namespace x {}\n  type x = number;\n} }\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/static-none-ns-var", .source = "class C { static {\n  namespace x {}\n  var x;\n} }\n", .expect = &.{.{ .start = 21, .end = 30 }} },
    .{ .name = "decl/static-none-type-class", .source = "class C { static {\n  type x = number;\n  class x {}\n} }\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "decl/static-none-type-const", .source = "class C { static {\n  type x = number;\n  const x = 1;\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-type-enum", .source = "class C { static {\n  type x = number;\n  enum x { A }\n} }\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/static-none-type-fn", .source = "class C { static {\n  type x = number;\n  function x() {}\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-type-iface", .source = "class C { static {\n  type x = number;\n  interface x {}\n} }\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 50, .end = 51 } } },
    .{ .name = "decl/static-none-type-let", .source = "class C { static {\n  type x = number;\n  let x;\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-type-ns", .source = "class C { static {\n  type x = number;\n  namespace x {}\n} }\n", .expect = &.{.{ .start = 40, .end = 49 }} },
    .{ .name = "decl/static-none-type-type", .source = "class C { static {\n  type x = number;\n  type x = number;\n} }\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/static-none-type-var", .source = "class C { static {\n  type x = number;\n  var x;\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-var-class", .source = "class C { static {\n  var x;\n  class x {}\n} }\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/static-none-var-const", .source = "class C { static {\n  var x;\n  const x = 1;\n} }\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/static-none-var-enum", .source = "class C { static {\n  var x;\n  enum x { A }\n} }\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 35, .end = 36 } } },
    .{ .name = "decl/static-none-var-fn", .source = "class C { static {\n  var x;\n  function x() {}\n} }\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "decl/static-none-var-iface", .source = "class C { static {\n  var x;\n  interface x {}\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-var-let", .source = "class C { static {\n  var x;\n  let x;\n} }\n", .expect = &.{ .{ .start = 25, .end = 26 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "decl/static-none-var-ns", .source = "class C { static {\n  var x;\n  namespace x {}\n} }\n", .expect = &.{.{ .start = 30, .end = 39 }} },
    .{ .name = "decl/static-none-var-type", .source = "class C { static {\n  var x;\n  type x = number;\n} }\n", .expect = &.{} },
    .{ .name = "decl/static-none-var-var", .source = "class C { static {\n  var x;\n  var x;\n} }\n", .expect = &.{} },
    .{ .name = "decl/switch-none-class-class", .source = "switch (1) { case 1:\n  class x {}\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 29, .end = 30 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/switch-none-class-const", .source = "switch (1) { case 1:\n  class x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 29, .end = 30 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/switch-none-class-enum", .source = "switch (1) { case 1:\n  class x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 29, .end = 30 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/switch-none-class-fn", .source = "switch (1) { case 1:\n  class x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 29, .end = 30 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/switch-none-class-iface", .source = "switch (1) { case 1:\n  class x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-class-let", .source = "switch (1) { case 1:\n  class x {}\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 29, .end = 30 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "decl/switch-none-class-ns", .source = "switch (1) { case 1:\n  class x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 36, .end = 45 }} },
    .{ .name = "decl/switch-none-class-type", .source = "switch (1) { case 1:\n  class x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 29, .end = 30 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/switch-none-class-var", .source = "switch (1) { case 1:\n  class x {}\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-const-class", .source = "switch (1) { case 1:\n  const x = 1;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 29, .end = 30 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "decl/switch-none-const-const", .source = "switch (1) { case 1:\n  const x = 1;\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 29, .end = 30 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "decl/switch-none-const-enum", .source = "switch (1) { case 1:\n  const x = 1;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 29, .end = 30 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "decl/switch-none-const-fn", .source = "switch (1) { case 1:\n  const x = 1;\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 29, .end = 30 }, .{ .start = 47, .end = 48 } } },
    .{ .name = "decl/switch-none-const-iface", .source = "switch (1) { case 1:\n  const x = 1;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-const-let", .source = "switch (1) { case 1:\n  const x = 1;\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 29, .end = 30 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/switch-none-const-ns", .source = "switch (1) { case 1:\n  const x = 1;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 38, .end = 47 }} },
    .{ .name = "decl/switch-none-const-type", .source = "switch (1) { case 1:\n  const x = 1;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-const-var", .source = "switch (1) { case 1:\n  const x = 1;\n  var x;\n}\nexport {};\n", .expect = &.{.{ .start = 42, .end = 43 }} },
    .{ .name = "decl/switch-none-enum-class", .source = "switch (1) { case 1:\n  enum x { A }\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "decl/switch-none-enum-const", .source = "switch (1) { case 1:\n  enum x { A }\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "decl/switch-none-enum-enum", .source = "switch (1) { case 1:\n  enum x { A }\n  enum x { A }\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-enum-fn", .source = "switch (1) { case 1:\n  enum x { A }\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 47, .end = 48 } } },
    .{ .name = "decl/switch-none-enum-iface", .source = "switch (1) { case 1:\n  enum x { A }\n  interface x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 48, .end = 49 } } },
    .{ .name = "decl/switch-none-enum-let", .source = "switch (1) { case 1:\n  enum x { A }\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "decl/switch-none-enum-ns", .source = "switch (1) { case 1:\n  enum x { A }\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 38, .end = 47 }} },
    .{ .name = "decl/switch-none-enum-type", .source = "switch (1) { case 1:\n  enum x { A }\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "decl/switch-none-enum-var", .source = "switch (1) { case 1:\n  enum x { A }\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-fn-class", .source = "switch (1) { case 1:\n  function x() {}\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 32, .end = 33 }, .{ .start = 47, .end = 48 } } },
    .{ .name = "decl/switch-none-fn-const", .source = "switch (1) { case 1:\n  function x() {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 32, .end = 33 }, .{ .start = 47, .end = 48 } } },
    .{ .name = "decl/switch-none-fn-enum", .source = "switch (1) { case 1:\n  function x() {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 32, .end = 33 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "decl/switch-none-fn-fn", .source = "switch (1) { case 1:\n  function x() {}\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 32, .end = 33 }, .{ .start = 50, .end = 51 } } },
    .{ .name = "decl/switch-none-fn-iface", .source = "switch (1) { case 1:\n  function x() {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-fn-let", .source = "switch (1) { case 1:\n  function x() {}\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 32, .end = 33 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/switch-none-fn-ns", .source = "switch (1) { case 1:\n  function x() {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 41, .end = 50 }} },
    .{ .name = "decl/switch-none-fn-type", .source = "switch (1) { case 1:\n  function x() {}\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-fn-var", .source = "switch (1) { case 1:\n  function x() {}\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-iface-class", .source = "switch (1) { case 1:\n  interface x {}\n  class x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-iface-const", .source = "switch (1) { case 1:\n  interface x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-iface-enum", .source = "switch (1) { case 1:\n  interface x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 33, .end = 34 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/switch-none-iface-fn", .source = "switch (1) { case 1:\n  interface x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-iface-iface", .source = "switch (1) { case 1:\n  interface x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-iface-let", .source = "switch (1) { case 1:\n  interface x {}\n  let x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-iface-ns", .source = "switch (1) { case 1:\n  interface x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 40, .end = 49 }} },
    .{ .name = "decl/switch-none-iface-type", .source = "switch (1) { case 1:\n  interface x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 33, .end = 34 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "decl/switch-none-iface-var", .source = "switch (1) { case 1:\n  interface x {}\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-let-class", .source = "switch (1) { case 1:\n  let x;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/switch-none-let-const", .source = "switch (1) { case 1:\n  let x;\n  const x = 1;\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "decl/switch-none-let-enum", .source = "switch (1) { case 1:\n  let x;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 37, .end = 38 } } },
    .{ .name = "decl/switch-none-let-fn", .source = "switch (1) { case 1:\n  let x;\n  function x() {}\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "decl/switch-none-let-iface", .source = "switch (1) { case 1:\n  let x;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-let-let", .source = "switch (1) { case 1:\n  let x;\n  let x;\n}\nexport {};\n", .expect = &.{ .{ .start = 27, .end = 28 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "decl/switch-none-let-ns", .source = "switch (1) { case 1:\n  let x;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 32, .end = 41 }} },
    .{ .name = "decl/switch-none-let-type", .source = "switch (1) { case 1:\n  let x;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-let-var", .source = "switch (1) { case 1:\n  let x;\n  var x;\n}\nexport {};\n", .expect = &.{.{ .start = 36, .end = 37 }} },
    .{ .name = "decl/switch-none-ns-class", .source = "switch (1) { case 1:\n  namespace x {}\n  class x {}\n}\nexport {};\n", .expect = &.{.{ .start = 23, .end = 32 }} },
    .{ .name = "decl/switch-none-ns-const", .source = "switch (1) { case 1:\n  namespace x {}\n  const x = 1;\n}\nexport {};\n", .expect = &.{.{ .start = 23, .end = 32 }} },
    .{ .name = "decl/switch-none-ns-enum", .source = "switch (1) { case 1:\n  namespace x {}\n  enum x { A }\n}\nexport {};\n", .expect = &.{.{ .start = 23, .end = 32 }} },
    .{ .name = "decl/switch-none-ns-fn", .source = "switch (1) { case 1:\n  namespace x {}\n  function x() {}\n}\nexport {};\n", .expect = &.{.{ .start = 23, .end = 32 }} },
    .{ .name = "decl/switch-none-ns-iface", .source = "switch (1) { case 1:\n  namespace x {}\n  interface x {}\n}\nexport {};\n", .expect = &.{.{ .start = 23, .end = 32 }} },
    .{ .name = "decl/switch-none-ns-let", .source = "switch (1) { case 1:\n  namespace x {}\n  let x;\n}\nexport {};\n", .expect = &.{.{ .start = 23, .end = 32 }} },
    .{ .name = "decl/switch-none-ns-ns", .source = "switch (1) { case 1:\n  namespace x {}\n  namespace x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 23, .end = 32 }, .{ .start = 40, .end = 49 } } },
    .{ .name = "decl/switch-none-ns-type", .source = "switch (1) { case 1:\n  namespace x {}\n  type x = number;\n}\nexport {};\n", .expect = &.{.{ .start = 23, .end = 32 }} },
    .{ .name = "decl/switch-none-ns-var", .source = "switch (1) { case 1:\n  namespace x {}\n  var x;\n}\nexport {};\n", .expect = &.{.{ .start = 23, .end = 32 }} },
    .{ .name = "decl/switch-none-type-class", .source = "switch (1) { case 1:\n  type x = number;\n  class x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 48, .end = 49 } } },
    .{ .name = "decl/switch-none-type-const", .source = "switch (1) { case 1:\n  type x = number;\n  const x = 1;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-type-enum", .source = "switch (1) { case 1:\n  type x = number;\n  enum x { A }\n}\nexport {};\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 47, .end = 48 } } },
    .{ .name = "decl/switch-none-type-fn", .source = "switch (1) { case 1:\n  type x = number;\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-type-iface", .source = "switch (1) { case 1:\n  type x = number;\n  interface x {}\n}\nexport {};\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 52, .end = 53 } } },
    .{ .name = "decl/switch-none-type-let", .source = "switch (1) { case 1:\n  type x = number;\n  let x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-type-ns", .source = "switch (1) { case 1:\n  type x = number;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 42, .end = 51 }} },
    .{ .name = "decl/switch-none-type-type", .source = "switch (1) { case 1:\n  type x = number;\n  type x = number;\n}\nexport {};\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 47, .end = 48 } } },
    .{ .name = "decl/switch-none-type-var", .source = "switch (1) { case 1:\n  type x = number;\n  var x;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-var-class", .source = "switch (1) { case 1:\n  var x;\n  class x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-var-const", .source = "switch (1) { case 1:\n  var x;\n  const x = 1;\n}\nexport {};\n", .expect = &.{.{ .start = 27, .end = 28 }} },
    .{ .name = "decl/switch-none-var-enum", .source = "switch (1) { case 1:\n  var x;\n  enum x { A }\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-var-fn", .source = "switch (1) { case 1:\n  var x;\n  function x() {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-var-iface", .source = "switch (1) { case 1:\n  var x;\n  interface x {}\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-var-let", .source = "switch (1) { case 1:\n  var x;\n  let x;\n}\nexport {};\n", .expect = &.{.{ .start = 27, .end = 28 }} },
    .{ .name = "decl/switch-none-var-ns", .source = "switch (1) { case 1:\n  var x;\n  namespace x {}\n}\nexport {};\n", .expect = &.{.{ .start = 32, .end = 41 }} },
    .{ .name = "decl/switch-none-var-type", .source = "switch (1) { case 1:\n  var x;\n  type x = number;\n}\nexport {};\n", .expect = &.{} },
    .{ .name = "decl/switch-none-var-var", .source = "switch (1) { case 1:\n  var x;\n  var x;\n}\nexport {};\n", .expect = &.{} },
};

/// every default export form, in sequences of two and three
const default_cases = [_]Case{
    .{ .name = "default/2-alias-alias", .source = "const x = 1;\nexport { x as default };\nexport { x as default };\n", .expect = &.{ .{ .start = 27, .end = 34 }, .{ .start = 52, .end = 59 } } },
    .{ .name = "default/2-alias-class-anon", .source = "const x = 1;\nexport { x as default };\nexport default class {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/2-alias-class-named", .source = "const x = 1;\nexport { x as default };\nexport default class A {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/2-alias-expr", .source = "const x = 1;\nexport { x as default };\nexport default 0;\n", .expect = &.{ .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 55 } } },
    .{ .name = "default/2-alias-fn-anon", .source = "const x = 1;\nexport { x as default };\nexport default function () {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/2-alias-fn-named", .source = "const x = 1;\nexport { x as default };\nexport default function f() {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 62, .end = 63 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/2-alias-iface", .source = "const x = 1;\nexport { x as default };\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/2-class-anon-alias", .source = "const x = 1;\nexport default class {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 46, .end = 58 }, .{ .start = 46, .end = 58 } } },
    .{ .name = "default/2-class-anon-class-anon", .source = "const x = 1;\nexport default class {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 } } },
    .{ .name = "default/2-class-anon-class-named", .source = "const x = 1;\nexport default class {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 58, .end = 59 } } },
    .{ .name = "default/2-class-anon-expr", .source = "const x = 1;\nexport default class {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 54 } } },
    .{ .name = "default/2-class-anon-fn-anon", .source = "const x = 1;\nexport default class {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 } } },
    .{ .name = "default/2-class-anon-fn-named", .source = "const x = 1;\nexport default class {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 } } },
    .{ .name = "default/2-class-anon-iface", .source = "const x = 1;\nexport default class {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/2-class-named-alias", .source = "const x = 1;\nexport default class A {}\nexport { x as default };\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 48, .end = 60 }, .{ .start = 48, .end = 60 } } },
    .{ .name = "default/2-class-named-class-anon", .source = "const x = 1;\nexport default class A {}\nexport default class {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 } } },
    .{ .name = "default/2-class-named-class-named", .source = "const x = 1;\nexport default class A {}\nexport default class A {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 60, .end = 61 }, .{ .start = 60, .end = 61 } } },
    .{ .name = "default/2-class-named-expr", .source = "const x = 1;\nexport default class A {}\nexport default 0;\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 56 } } },
    .{ .name = "default/2-class-named-fn-anon", .source = "const x = 1;\nexport default class A {}\nexport default function () {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 } } },
    .{ .name = "default/2-class-named-fn-named", .source = "const x = 1;\nexport default class A {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 } } },
    .{ .name = "default/2-class-named-iface", .source = "const x = 1;\nexport default class A {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/2-expr-alias", .source = "const x = 1;\nexport default 0;\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 40, .end = 52 }, .{ .start = 40, .end = 52 } } },
    .{ .name = "default/2-expr-class-anon", .source = "const x = 1;\nexport default 0;\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 } } },
    .{ .name = "default/2-expr-class-named", .source = "const x = 1;\nexport default 0;\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 52, .end = 53 } } },
    .{ .name = "default/2-expr-expr", .source = "const x = 1;\nexport default 0;\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 48 } } },
    .{ .name = "default/2-expr-fn-anon", .source = "const x = 1;\nexport default 0;\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 } } },
    .{ .name = "default/2-expr-fn-named", .source = "const x = 1;\nexport default 0;\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 55, .end = 56 } } },
    .{ .name = "default/2-expr-iface", .source = "const x = 1;\nexport default 0;\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/2-fn-anon-alias", .source = "const x = 1;\nexport default function () {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 52, .end = 64 }, .{ .start = 52, .end = 64 } } },
    .{ .name = "default/2-fn-anon-class-anon", .source = "const x = 1;\nexport default function () {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 } } },
    .{ .name = "default/2-fn-anon-class-named", .source = "const x = 1;\nexport default function () {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 } } },
    .{ .name = "default/2-fn-anon-expr", .source = "const x = 1;\nexport default function () {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 60 } } },
    .{ .name = "default/2-fn-anon-fn-anon", .source = "const x = 1;\nexport default function () {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 } } },
    .{ .name = "default/2-fn-anon-fn-named", .source = "const x = 1;\nexport default function () {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 } } },
    .{ .name = "default/2-fn-anon-iface", .source = "const x = 1;\nexport default function () {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/2-fn-named-alias", .source = "const x = 1;\nexport default function f() {}\nexport { x as default };\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 53, .end = 65 }, .{ .start = 53, .end = 65 } } },
    .{ .name = "default/2-fn-named-class-anon", .source = "const x = 1;\nexport default function f() {}\nexport default class {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 } } },
    .{ .name = "default/2-fn-named-class-named", .source = "const x = 1;\nexport default function f() {}\nexport default class A {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 } } },
    .{ .name = "default/2-fn-named-expr", .source = "const x = 1;\nexport default function f() {}\nexport default 0;\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 61 } } },
    .{ .name = "default/2-fn-named-fn-anon", .source = "const x = 1;\nexport default function f() {}\nexport default function () {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 } } },
    .{ .name = "default/2-fn-named-fn-named", .source = "const x = 1;\nexport default function f() {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 } } },
    .{ .name = "default/2-fn-named-iface", .source = "const x = 1;\nexport default function f() {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/2-iface-alias", .source = "const x = 1;\nexport default interface I {}\nexport { x as default };\n", .expect = &.{} },
    .{ .name = "default/2-iface-class-anon", .source = "const x = 1;\nexport default interface I {}\nexport default class {}\n", .expect = &.{} },
    .{ .name = "default/2-iface-class-named", .source = "const x = 1;\nexport default interface I {}\nexport default class A {}\n", .expect = &.{} },
    .{ .name = "default/2-iface-expr", .source = "const x = 1;\nexport default interface I {}\nexport default 0;\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 60 } } },
    .{ .name = "default/2-iface-fn-anon", .source = "const x = 1;\nexport default interface I {}\nexport default function () {}\n", .expect = &.{} },
    .{ .name = "default/2-iface-fn-named", .source = "const x = 1;\nexport default interface I {}\nexport default function f() {}\n", .expect = &.{} },
    .{ .name = "default/2-iface-iface", .source = "const x = 1;\nexport default interface I {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-alias-alias-alias", .source = "const x = 1;\nexport { x as default };\nexport { x as default };\nexport { x as default };\n", .expect = &.{ .{ .start = 27, .end = 34 }, .{ .start = 52, .end = 59 }, .{ .start = 77, .end = 84 } } },
    .{ .name = "default/3-alias-alias-class-anon", .source = "const x = 1;\nexport { x as default };\nexport { x as default };\nexport default class {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 63, .end = 69 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 52, .end = 59 } } },
    .{ .name = "default/3-alias-alias-class-named", .source = "const x = 1;\nexport { x as default };\nexport { x as default };\nexport default class A {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 84, .end = 85 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 52, .end = 59 } } },
    .{ .name = "default/3-alias-alias-expr", .source = "const x = 1;\nexport { x as default };\nexport { x as default };\nexport default 0;\n", .expect = &.{ .{ .start = 27, .end = 34 }, .{ .start = 52, .end = 59 }, .{ .start = 63, .end = 80 } } },
    .{ .name = "default/3-alias-alias-fn-anon", .source = "const x = 1;\nexport { x as default };\nexport { x as default };\nexport default function () {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 63, .end = 69 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 52, .end = 59 }, .{ .start = 63, .end = 69 } } },
    .{ .name = "default/3-alias-alias-fn-named", .source = "const x = 1;\nexport { x as default };\nexport { x as default };\nexport default function f() {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 87, .end = 88 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 52, .end = 59 }, .{ .start = 87, .end = 88 } } },
    .{ .name = "default/3-alias-alias-iface", .source = "const x = 1;\nexport { x as default };\nexport { x as default };\nexport default interface I {}\n", .expect = &.{ .{ .start = 27, .end = 34 }, .{ .start = 52, .end = 59 } } },
    .{ .name = "default/3-alias-class-anon-alias", .source = "const x = 1;\nexport { x as default };\nexport default class {}\nexport { x as default };\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 76, .end = 83 } } },
    .{ .name = "default/3-alias-class-anon-class-anon", .source = "const x = 1;\nexport { x as default };\nexport default class {}\nexport default class {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 62, .end = 68 } } },
    .{ .name = "default/3-alias-class-anon-class-named", .source = "const x = 1;\nexport { x as default };\nexport default class {}\nexport default class A {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 83, .end = 84 } } },
    .{ .name = "default/3-alias-class-anon-expr", .source = "const x = 1;\nexport { x as default };\nexport default class {}\nexport default 0;\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 62, .end = 79 } } },
    .{ .name = "default/3-alias-class-anon-fn-anon", .source = "const x = 1;\nexport { x as default };\nexport default class {}\nexport default function () {}\n", .expect = &.{ .{ .start = 38, .end = 44 }, .{ .start = 62, .end = 68 }, .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 62, .end = 68 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-class-anon-fn-named", .source = "const x = 1;\nexport { x as default };\nexport default class {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 38, .end = 44 }, .{ .start = 86, .end = 87 }, .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 86, .end = 87 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-class-anon-iface", .source = "const x = 1;\nexport { x as default };\nexport default class {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 87, .end = 88 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-class-named-alias", .source = "const x = 1;\nexport { x as default };\nexport default class A {}\nexport { x as default };\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 78, .end = 85 } } },
    .{ .name = "default/3-alias-class-named-class-anon", .source = "const x = 1;\nexport { x as default };\nexport default class A {}\nexport default class {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 64, .end = 70 } } },
    .{ .name = "default/3-alias-class-named-class-named", .source = "const x = 1;\nexport { x as default };\nexport default class A {}\nexport default class A {}\n", .expect = &.{ .{ .start = 59, .end = 60 }, .{ .start = 85, .end = 86 }, .{ .start = 22, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 85, .end = 86 } } },
    .{ .name = "default/3-alias-class-named-expr", .source = "const x = 1;\nexport { x as default };\nexport default class A {}\nexport default 0;\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 64, .end = 81 } } },
    .{ .name = "default/3-alias-class-named-fn-anon", .source = "const x = 1;\nexport { x as default };\nexport default class A {}\nexport default function () {}\n", .expect = &.{ .{ .start = 59, .end = 60 }, .{ .start = 64, .end = 70 }, .{ .start = 22, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 64, .end = 70 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-class-named-fn-named", .source = "const x = 1;\nexport { x as default };\nexport default class A {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 59, .end = 60 }, .{ .start = 88, .end = 89 }, .{ .start = 22, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 88, .end = 89 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-class-named-iface", .source = "const x = 1;\nexport { x as default };\nexport default class A {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 59, .end = 60 }, .{ .start = 89, .end = 90 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-expr-alias", .source = "const x = 1;\nexport { x as default };\nexport default 0;\nexport { x as default };\n", .expect = &.{ .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 55 }, .{ .start = 70, .end = 77 } } },
    .{ .name = "default/3-alias-expr-class-anon", .source = "const x = 1;\nexport { x as default };\nexport default 0;\nexport default class {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 56, .end = 62 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 55 } } },
    .{ .name = "default/3-alias-expr-class-named", .source = "const x = 1;\nexport { x as default };\nexport default 0;\nexport default class A {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 77, .end = 78 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 55 } } },
    .{ .name = "default/3-alias-expr-expr", .source = "const x = 1;\nexport { x as default };\nexport default 0;\nexport default 0;\n", .expect = &.{ .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 55 }, .{ .start = 56, .end = 73 } } },
    .{ .name = "default/3-alias-expr-fn-anon", .source = "const x = 1;\nexport { x as default };\nexport default 0;\nexport default function () {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 56, .end = 62 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 55 }, .{ .start = 56, .end = 62 } } },
    .{ .name = "default/3-alias-expr-fn-named", .source = "const x = 1;\nexport { x as default };\nexport default 0;\nexport default function f() {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 80, .end = 81 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 55 }, .{ .start = 80, .end = 81 } } },
    .{ .name = "default/3-alias-expr-iface", .source = "const x = 1;\nexport { x as default };\nexport default 0;\nexport default interface I {}\n", .expect = &.{ .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 55 } } },
    .{ .name = "default/3-alias-fn-anon-alias", .source = "const x = 1;\nexport { x as default };\nexport default function () {}\nexport { x as default };\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 82, .end = 89 } } },
    .{ .name = "default/3-alias-fn-anon-class-anon", .source = "const x = 1;\nexport { x as default };\nexport default function () {}\nexport default class {}\n", .expect = &.{ .{ .start = 38, .end = 44 }, .{ .start = 68, .end = 74 }, .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 68, .end = 74 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-fn-anon-class-named", .source = "const x = 1;\nexport { x as default };\nexport default function () {}\nexport default class A {}\n", .expect = &.{ .{ .start = 38, .end = 44 }, .{ .start = 89, .end = 90 }, .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 89, .end = 90 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-fn-anon-expr", .source = "const x = 1;\nexport { x as default };\nexport default function () {}\nexport default 0;\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 68, .end = 85 } } },
    .{ .name = "default/3-alias-fn-anon-fn-anon", .source = "const x = 1;\nexport { x as default };\nexport default function () {}\nexport default function () {}\n", .expect = &.{ .{ .start = 38, .end = 44 }, .{ .start = 68, .end = 74 }, .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 68, .end = 74 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-fn-anon-fn-named", .source = "const x = 1;\nexport { x as default };\nexport default function () {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 38, .end = 44 }, .{ .start = 92, .end = 93 }, .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 92, .end = 93 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-fn-anon-iface", .source = "const x = 1;\nexport { x as default };\nexport default function () {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 38, .end = 44 }, .{ .start = 93, .end = 94 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-fn-named-alias", .source = "const x = 1;\nexport { x as default };\nexport default function f() {}\nexport { x as default };\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 62, .end = 63 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 62, .end = 63 }, .{ .start = 83, .end = 90 } } },
    .{ .name = "default/3-alias-fn-named-class-anon", .source = "const x = 1;\nexport { x as default };\nexport default function f() {}\nexport default class {}\n", .expect = &.{ .{ .start = 62, .end = 63 }, .{ .start = 69, .end = 75 }, .{ .start = 22, .end = 34 }, .{ .start = 62, .end = 63 }, .{ .start = 69, .end = 75 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-fn-named-class-named", .source = "const x = 1;\nexport { x as default };\nexport default function f() {}\nexport default class A {}\n", .expect = &.{ .{ .start = 62, .end = 63 }, .{ .start = 90, .end = 91 }, .{ .start = 22, .end = 34 }, .{ .start = 62, .end = 63 }, .{ .start = 90, .end = 91 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-fn-named-expr", .source = "const x = 1;\nexport { x as default };\nexport default function f() {}\nexport default 0;\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 62, .end = 63 }, .{ .start = 22, .end = 34 }, .{ .start = 27, .end = 34 }, .{ .start = 62, .end = 63 }, .{ .start = 69, .end = 86 } } },
    .{ .name = "default/3-alias-fn-named-fn-anon", .source = "const x = 1;\nexport { x as default };\nexport default function f() {}\nexport default function () {}\n", .expect = &.{ .{ .start = 62, .end = 63 }, .{ .start = 69, .end = 75 }, .{ .start = 22, .end = 34 }, .{ .start = 62, .end = 63 }, .{ .start = 69, .end = 75 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-fn-named-fn-named", .source = "const x = 1;\nexport { x as default };\nexport default function f() {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 62, .end = 63 }, .{ .start = 93, .end = 94 }, .{ .start = 22, .end = 34 }, .{ .start = 62, .end = 63 }, .{ .start = 93, .end = 94 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-fn-named-iface", .source = "const x = 1;\nexport { x as default };\nexport default function f() {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 62, .end = 63 }, .{ .start = 94, .end = 95 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-iface-alias", .source = "const x = 1;\nexport { x as default };\nexport default interface I {}\nexport { x as default };\n", .expect = &.{ .{ .start = 27, .end = 34 }, .{ .start = 63, .end = 64 }, .{ .start = 82, .end = 89 } } },
    .{ .name = "default/3-alias-iface-class-anon", .source = "const x = 1;\nexport { x as default };\nexport default interface I {}\nexport default class {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 63, .end = 64 }, .{ .start = 68, .end = 74 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-iface-class-named", .source = "const x = 1;\nexport { x as default };\nexport default interface I {}\nexport default class A {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 63, .end = 64 }, .{ .start = 89, .end = 90 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-iface-expr", .source = "const x = 1;\nexport { x as default };\nexport default interface I {}\nexport default 0;\n", .expect = &.{ .{ .start = 27, .end = 34 }, .{ .start = 63, .end = 64 }, .{ .start = 68, .end = 85 } } },
    .{ .name = "default/3-alias-iface-fn-anon", .source = "const x = 1;\nexport { x as default };\nexport default interface I {}\nexport default function () {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 63, .end = 64 }, .{ .start = 68, .end = 74 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-iface-fn-named", .source = "const x = 1;\nexport { x as default };\nexport default interface I {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 22, .end = 34 }, .{ .start = 63, .end = 64 }, .{ .start = 92, .end = 93 }, .{ .start = 22, .end = 34 } } },
    .{ .name = "default/3-alias-iface-iface", .source = "const x = 1;\nexport { x as default };\nexport default interface I {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-class-anon-alias-alias", .source = "const x = 1;\nexport default class {}\nexport { x as default };\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 46, .end = 58 }, .{ .start = 46, .end = 58 }, .{ .start = 51, .end = 58 }, .{ .start = 76, .end = 83 } } },
    .{ .name = "default/3-class-anon-alias-class-anon", .source = "const x = 1;\nexport default class {}\nexport { x as default };\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 46, .end = 58 }, .{ .start = 46, .end = 58 }, .{ .start = 51, .end = 58 }, .{ .start = 62, .end = 68 } } },
    .{ .name = "default/3-class-anon-alias-class-named", .source = "const x = 1;\nexport default class {}\nexport { x as default };\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 46, .end = 58 }, .{ .start = 46, .end = 58 }, .{ .start = 51, .end = 58 }, .{ .start = 83, .end = 84 } } },
    .{ .name = "default/3-class-anon-alias-expr", .source = "const x = 1;\nexport default class {}\nexport { x as default };\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 46, .end = 58 }, .{ .start = 46, .end = 58 }, .{ .start = 51, .end = 58 }, .{ .start = 62, .end = 79 } } },
    .{ .name = "default/3-class-anon-alias-fn-anon", .source = "const x = 1;\nexport default class {}\nexport { x as default };\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 62, .end = 68 }, .{ .start = 13, .end = 19 }, .{ .start = 46, .end = 58 }, .{ .start = 62, .end = 68 }, .{ .start = 46, .end = 58 } } },
    .{ .name = "default/3-class-anon-alias-fn-named", .source = "const x = 1;\nexport default class {}\nexport { x as default };\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 86, .end = 87 }, .{ .start = 13, .end = 19 }, .{ .start = 46, .end = 58 }, .{ .start = 86, .end = 87 }, .{ .start = 46, .end = 58 } } },
    .{ .name = "default/3-class-anon-alias-iface", .source = "const x = 1;\nexport default class {}\nexport { x as default };\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 46, .end = 58 }, .{ .start = 87, .end = 88 }, .{ .start = 46, .end = 58 } } },
    .{ .name = "default/3-class-anon-class-anon-alias", .source = "const x = 1;\nexport default class {}\nexport default class {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 70, .end = 82 }, .{ .start = 70, .end = 82 } } },
    .{ .name = "default/3-class-anon-class-anon-class-anon", .source = "const x = 1;\nexport default class {}\nexport default class {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 61, .end = 67 } } },
    .{ .name = "default/3-class-anon-class-anon-class-named", .source = "const x = 1;\nexport default class {}\nexport default class {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 82, .end = 83 } } },
    .{ .name = "default/3-class-anon-class-anon-expr", .source = "const x = 1;\nexport default class {}\nexport default class {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 61, .end = 78 } } },
    .{ .name = "default/3-class-anon-class-anon-fn-anon", .source = "const x = 1;\nexport default class {}\nexport default class {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 67 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 61, .end = 67 }, .{ .start = 61, .end = 67 } } },
    .{ .name = "default/3-class-anon-class-anon-fn-named", .source = "const x = 1;\nexport default class {}\nexport default class {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 85, .end = 86 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 85, .end = 86 }, .{ .start = 85, .end = 86 } } },
    .{ .name = "default/3-class-anon-class-anon-iface", .source = "const x = 1;\nexport default class {}\nexport default class {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 } } },
    .{ .name = "default/3-class-anon-class-named-alias", .source = "const x = 1;\nexport default class {}\nexport default class A {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 58, .end = 59 }, .{ .start = 72, .end = 84 }, .{ .start = 72, .end = 84 } } },
    .{ .name = "default/3-class-anon-class-named-class-anon", .source = "const x = 1;\nexport default class {}\nexport default class A {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 58, .end = 59 }, .{ .start = 63, .end = 69 } } },
    .{ .name = "default/3-class-anon-class-named-class-named", .source = "const x = 1;\nexport default class {}\nexport default class A {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 58, .end = 59 }, .{ .start = 58, .end = 59 }, .{ .start = 84, .end = 85 }, .{ .start = 84, .end = 85 } } },
    .{ .name = "default/3-class-anon-class-named-expr", .source = "const x = 1;\nexport default class {}\nexport default class A {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 58, .end = 59 }, .{ .start = 63, .end = 80 } } },
    .{ .name = "default/3-class-anon-class-named-fn-anon", .source = "const x = 1;\nexport default class {}\nexport default class A {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 63, .end = 69 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 58, .end = 59 }, .{ .start = 63, .end = 69 }, .{ .start = 63, .end = 69 } } },
    .{ .name = "default/3-class-anon-class-named-fn-named", .source = "const x = 1;\nexport default class {}\nexport default class A {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 87, .end = 88 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 58, .end = 59 }, .{ .start = 87, .end = 88 }, .{ .start = 87, .end = 88 } } },
    .{ .name = "default/3-class-anon-class-named-iface", .source = "const x = 1;\nexport default class {}\nexport default class A {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 58, .end = 59 } } },
    .{ .name = "default/3-class-anon-expr-alias", .source = "const x = 1;\nexport default class {}\nexport default 0;\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 54 }, .{ .start = 64, .end = 76 }, .{ .start = 64, .end = 76 } } },
    .{ .name = "default/3-class-anon-expr-class-anon", .source = "const x = 1;\nexport default class {}\nexport default 0;\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 54 }, .{ .start = 55, .end = 61 } } },
    .{ .name = "default/3-class-anon-expr-class-named", .source = "const x = 1;\nexport default class {}\nexport default 0;\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 54 }, .{ .start = 76, .end = 77 } } },
    .{ .name = "default/3-class-anon-expr-expr", .source = "const x = 1;\nexport default class {}\nexport default 0;\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 54 }, .{ .start = 55, .end = 72 } } },
    .{ .name = "default/3-class-anon-expr-fn-anon", .source = "const x = 1;\nexport default class {}\nexport default 0;\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 55, .end = 61 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 54 }, .{ .start = 55, .end = 61 }, .{ .start = 55, .end = 61 } } },
    .{ .name = "default/3-class-anon-expr-fn-named", .source = "const x = 1;\nexport default class {}\nexport default 0;\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 79, .end = 80 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 54 }, .{ .start = 79, .end = 80 }, .{ .start = 79, .end = 80 } } },
    .{ .name = "default/3-class-anon-expr-iface", .source = "const x = 1;\nexport default class {}\nexport default 0;\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 54 } } },
    .{ .name = "default/3-class-anon-fn-anon-alias", .source = "const x = 1;\nexport default class {}\nexport default function () {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 76, .end = 88 }, .{ .start = 76, .end = 88 } } },
    .{ .name = "default/3-class-anon-fn-anon-class-anon", .source = "const x = 1;\nexport default class {}\nexport default function () {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 37, .end = 43 }, .{ .start = 67, .end = 73 } } },
    .{ .name = "default/3-class-anon-fn-anon-class-named", .source = "const x = 1;\nexport default class {}\nexport default function () {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 37, .end = 43 }, .{ .start = 88, .end = 89 } } },
    .{ .name = "default/3-class-anon-fn-anon-expr", .source = "const x = 1;\nexport default class {}\nexport default function () {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 37, .end = 43 }, .{ .start = 67, .end = 84 } } },
    .{ .name = "default/3-class-anon-fn-anon-fn-anon", .source = "const x = 1;\nexport default class {}\nexport default function () {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 37, .end = 43 }, .{ .start = 67, .end = 73 }, .{ .start = 67, .end = 73 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 67, .end = 73 } } },
    .{ .name = "default/3-class-anon-fn-anon-fn-named", .source = "const x = 1;\nexport default class {}\nexport default function () {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 37, .end = 43 }, .{ .start = 91, .end = 92 }, .{ .start = 91, .end = 92 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 91, .end = 92 } } },
    .{ .name = "default/3-class-anon-fn-anon-iface", .source = "const x = 1;\nexport default class {}\nexport default function () {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 13, .end = 19 }, .{ .start = 37, .end = 43 }, .{ .start = 92, .end = 93 } } },
    .{ .name = "default/3-class-anon-fn-named-alias", .source = "const x = 1;\nexport default class {}\nexport default function f() {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 77, .end = 89 }, .{ .start = 77, .end = 89 } } },
    .{ .name = "default/3-class-anon-fn-named-class-anon", .source = "const x = 1;\nexport default class {}\nexport default function f() {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 61, .end = 62 }, .{ .start = 68, .end = 74 } } },
    .{ .name = "default/3-class-anon-fn-named-class-named", .source = "const x = 1;\nexport default class {}\nexport default function f() {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 61, .end = 62 }, .{ .start = 89, .end = 90 } } },
    .{ .name = "default/3-class-anon-fn-named-expr", .source = "const x = 1;\nexport default class {}\nexport default function f() {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 61, .end = 62 }, .{ .start = 68, .end = 85 } } },
    .{ .name = "default/3-class-anon-fn-named-fn-anon", .source = "const x = 1;\nexport default class {}\nexport default function f() {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 61, .end = 62 }, .{ .start = 68, .end = 74 }, .{ .start = 68, .end = 74 }, .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 68, .end = 74 } } },
    .{ .name = "default/3-class-anon-fn-named-fn-named", .source = "const x = 1;\nexport default class {}\nexport default function f() {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 61, .end = 62 }, .{ .start = 92, .end = 93 }, .{ .start = 92, .end = 93 }, .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 92, .end = 93 } } },
    .{ .name = "default/3-class-anon-fn-named-iface", .source = "const x = 1;\nexport default class {}\nexport default function f() {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 62 }, .{ .start = 93, .end = 94 } } },
    .{ .name = "default/3-class-anon-iface-alias", .source = "const x = 1;\nexport default class {}\nexport default interface I {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 62, .end = 63 }, .{ .start = 76, .end = 88 }, .{ .start = 76, .end = 88 } } },
    .{ .name = "default/3-class-anon-iface-class-anon", .source = "const x = 1;\nexport default class {}\nexport default interface I {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 62, .end = 63 }, .{ .start = 67, .end = 73 } } },
    .{ .name = "default/3-class-anon-iface-class-named", .source = "const x = 1;\nexport default class {}\nexport default interface I {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 62, .end = 63 }, .{ .start = 88, .end = 89 } } },
    .{ .name = "default/3-class-anon-iface-expr", .source = "const x = 1;\nexport default class {}\nexport default interface I {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 62, .end = 63 }, .{ .start = 67, .end = 84 } } },
    .{ .name = "default/3-class-anon-iface-fn-anon", .source = "const x = 1;\nexport default class {}\nexport default interface I {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 73 }, .{ .start = 13, .end = 19 }, .{ .start = 62, .end = 63 }, .{ .start = 67, .end = 73 } } },
    .{ .name = "default/3-class-anon-iface-fn-named", .source = "const x = 1;\nexport default class {}\nexport default interface I {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 91, .end = 92 }, .{ .start = 13, .end = 19 }, .{ .start = 62, .end = 63 }, .{ .start = 91, .end = 92 } } },
    .{ .name = "default/3-class-anon-iface-iface", .source = "const x = 1;\nexport default class {}\nexport default interface I {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-class-named-alias-alias", .source = "const x = 1;\nexport default class A {}\nexport { x as default };\nexport { x as default };\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 48, .end = 60 }, .{ .start = 48, .end = 60 }, .{ .start = 53, .end = 60 }, .{ .start = 78, .end = 85 } } },
    .{ .name = "default/3-class-named-alias-class-anon", .source = "const x = 1;\nexport default class A {}\nexport { x as default };\nexport default class {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 48, .end = 60 }, .{ .start = 48, .end = 60 }, .{ .start = 53, .end = 60 }, .{ .start = 64, .end = 70 } } },
    .{ .name = "default/3-class-named-alias-class-named", .source = "const x = 1;\nexport default class A {}\nexport { x as default };\nexport default class A {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 85, .end = 86 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 48, .end = 60 }, .{ .start = 48, .end = 60 }, .{ .start = 53, .end = 60 }, .{ .start = 85, .end = 86 } } },
    .{ .name = "default/3-class-named-alias-expr", .source = "const x = 1;\nexport default class A {}\nexport { x as default };\nexport default 0;\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 48, .end = 60 }, .{ .start = 48, .end = 60 }, .{ .start = 53, .end = 60 }, .{ .start = 64, .end = 81 } } },
    .{ .name = "default/3-class-named-alias-fn-anon", .source = "const x = 1;\nexport default class A {}\nexport { x as default };\nexport default function () {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 64, .end = 70 }, .{ .start = 34, .end = 35 }, .{ .start = 48, .end = 60 }, .{ .start = 64, .end = 70 }, .{ .start = 48, .end = 60 } } },
    .{ .name = "default/3-class-named-alias-fn-named", .source = "const x = 1;\nexport default class A {}\nexport { x as default };\nexport default function f() {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 88, .end = 89 }, .{ .start = 34, .end = 35 }, .{ .start = 48, .end = 60 }, .{ .start = 88, .end = 89 }, .{ .start = 48, .end = 60 } } },
    .{ .name = "default/3-class-named-alias-iface", .source = "const x = 1;\nexport default class A {}\nexport { x as default };\nexport default interface I {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 48, .end = 60 }, .{ .start = 89, .end = 90 }, .{ .start = 48, .end = 60 } } },
    .{ .name = "default/3-class-named-class-anon-alias", .source = "const x = 1;\nexport default class A {}\nexport default class {}\nexport { x as default };\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 72, .end = 84 }, .{ .start = 72, .end = 84 } } },
    .{ .name = "default/3-class-named-class-anon-class-anon", .source = "const x = 1;\nexport default class A {}\nexport default class {}\nexport default class {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 63, .end = 69 } } },
    .{ .name = "default/3-class-named-class-anon-class-named", .source = "const x = 1;\nexport default class A {}\nexport default class {}\nexport default class A {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 84, .end = 85 }, .{ .start = 84, .end = 85 } } },
    .{ .name = "default/3-class-named-class-anon-expr", .source = "const x = 1;\nexport default class A {}\nexport default class {}\nexport default 0;\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 63, .end = 80 } } },
    .{ .name = "default/3-class-named-class-anon-fn-anon", .source = "const x = 1;\nexport default class A {}\nexport default class {}\nexport default function () {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 69 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 63, .end = 69 }, .{ .start = 63, .end = 69 } } },
    .{ .name = "default/3-class-named-class-anon-fn-named", .source = "const x = 1;\nexport default class A {}\nexport default class {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 87, .end = 88 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 87, .end = 88 }, .{ .start = 87, .end = 88 } } },
    .{ .name = "default/3-class-named-class-anon-iface", .source = "const x = 1;\nexport default class A {}\nexport default class {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 } } },
    .{ .name = "default/3-class-named-class-named-alias", .source = "const x = 1;\nexport default class A {}\nexport default class A {}\nexport { x as default };\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 60, .end = 61 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 60, .end = 61 }, .{ .start = 74, .end = 86 }, .{ .start = 74, .end = 86 } } },
    .{ .name = "default/3-class-named-class-named-class-anon", .source = "const x = 1;\nexport default class A {}\nexport default class A {}\nexport default class {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 60, .end = 61 }, .{ .start = 60, .end = 61 }, .{ .start = 65, .end = 71 } } },
    .{ .name = "default/3-class-named-class-named-class-named", .source = "const x = 1;\nexport default class A {}\nexport default class A {}\nexport default class A {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 60, .end = 61 }, .{ .start = 60, .end = 61 }, .{ .start = 86, .end = 87 }, .{ .start = 86, .end = 87 } } },
    .{ .name = "default/3-class-named-class-named-expr", .source = "const x = 1;\nexport default class A {}\nexport default class A {}\nexport default 0;\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 60, .end = 61 }, .{ .start = 60, .end = 61 }, .{ .start = 65, .end = 82 } } },
    .{ .name = "default/3-class-named-class-named-fn-anon", .source = "const x = 1;\nexport default class A {}\nexport default class A {}\nexport default function () {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 60, .end = 61 }, .{ .start = 65, .end = 71 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 60, .end = 61 }, .{ .start = 65, .end = 71 }, .{ .start = 65, .end = 71 } } },
    .{ .name = "default/3-class-named-class-named-fn-named", .source = "const x = 1;\nexport default class A {}\nexport default class A {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 60, .end = 61 }, .{ .start = 89, .end = 90 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 60, .end = 61 }, .{ .start = 89, .end = 90 }, .{ .start = 89, .end = 90 } } },
    .{ .name = "default/3-class-named-class-named-iface", .source = "const x = 1;\nexport default class A {}\nexport default class A {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 60, .end = 61 }, .{ .start = 60, .end = 61 } } },
    .{ .name = "default/3-class-named-expr-alias", .source = "const x = 1;\nexport default class A {}\nexport default 0;\nexport { x as default };\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 56 }, .{ .start = 66, .end = 78 }, .{ .start = 66, .end = 78 } } },
    .{ .name = "default/3-class-named-expr-class-anon", .source = "const x = 1;\nexport default class A {}\nexport default 0;\nexport default class {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 56 }, .{ .start = 57, .end = 63 } } },
    .{ .name = "default/3-class-named-expr-class-named", .source = "const x = 1;\nexport default class A {}\nexport default 0;\nexport default class A {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 56 }, .{ .start = 78, .end = 79 }, .{ .start = 78, .end = 79 } } },
    .{ .name = "default/3-class-named-expr-expr", .source = "const x = 1;\nexport default class A {}\nexport default 0;\nexport default 0;\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 56 }, .{ .start = 57, .end = 74 } } },
    .{ .name = "default/3-class-named-expr-fn-anon", .source = "const x = 1;\nexport default class A {}\nexport default 0;\nexport default function () {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 57, .end = 63 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 56 }, .{ .start = 57, .end = 63 }, .{ .start = 57, .end = 63 } } },
    .{ .name = "default/3-class-named-expr-fn-named", .source = "const x = 1;\nexport default class A {}\nexport default 0;\nexport default function f() {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 81, .end = 82 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 56 }, .{ .start = 81, .end = 82 }, .{ .start = 81, .end = 82 } } },
    .{ .name = "default/3-class-named-expr-iface", .source = "const x = 1;\nexport default class A {}\nexport default 0;\nexport default interface I {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 56 } } },
    .{ .name = "default/3-class-named-fn-anon-alias", .source = "const x = 1;\nexport default class A {}\nexport default function () {}\nexport { x as default };\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 78, .end = 90 }, .{ .start = 78, .end = 90 } } },
    .{ .name = "default/3-class-named-fn-anon-class-anon", .source = "const x = 1;\nexport default class A {}\nexport default function () {}\nexport default class {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 39, .end = 45 }, .{ .start = 69, .end = 75 } } },
    .{ .name = "default/3-class-named-fn-anon-class-named", .source = "const x = 1;\nexport default class A {}\nexport default function () {}\nexport default class A {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 90, .end = 91 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 39, .end = 45 }, .{ .start = 90, .end = 91 } } },
    .{ .name = "default/3-class-named-fn-anon-expr", .source = "const x = 1;\nexport default class A {}\nexport default function () {}\nexport default 0;\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 39, .end = 45 }, .{ .start = 69, .end = 86 } } },
    .{ .name = "default/3-class-named-fn-anon-fn-anon", .source = "const x = 1;\nexport default class A {}\nexport default function () {}\nexport default function () {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 39, .end = 45 }, .{ .start = 69, .end = 75 }, .{ .start = 69, .end = 75 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 69, .end = 75 } } },
    .{ .name = "default/3-class-named-fn-anon-fn-named", .source = "const x = 1;\nexport default class A {}\nexport default function () {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 39, .end = 45 }, .{ .start = 93, .end = 94 }, .{ .start = 93, .end = 94 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 93, .end = 94 } } },
    .{ .name = "default/3-class-named-fn-anon-iface", .source = "const x = 1;\nexport default class A {}\nexport default function () {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 34, .end = 35 }, .{ .start = 39, .end = 45 }, .{ .start = 94, .end = 95 } } },
    .{ .name = "default/3-class-named-fn-named-alias", .source = "const x = 1;\nexport default class A {}\nexport default function f() {}\nexport { x as default };\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 79, .end = 91 }, .{ .start = 79, .end = 91 } } },
    .{ .name = "default/3-class-named-fn-named-class-anon", .source = "const x = 1;\nexport default class A {}\nexport default function f() {}\nexport default class {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 63, .end = 64 }, .{ .start = 70, .end = 76 } } },
    .{ .name = "default/3-class-named-fn-named-class-named", .source = "const x = 1;\nexport default class A {}\nexport default function f() {}\nexport default class A {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 91, .end = 92 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 63, .end = 64 }, .{ .start = 91, .end = 92 } } },
    .{ .name = "default/3-class-named-fn-named-expr", .source = "const x = 1;\nexport default class A {}\nexport default function f() {}\nexport default 0;\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 63, .end = 64 }, .{ .start = 70, .end = 87 } } },
    .{ .name = "default/3-class-named-fn-named-fn-anon", .source = "const x = 1;\nexport default class A {}\nexport default function f() {}\nexport default function () {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 63, .end = 64 }, .{ .start = 70, .end = 76 }, .{ .start = 70, .end = 76 }, .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 70, .end = 76 } } },
    .{ .name = "default/3-class-named-fn-named-fn-named", .source = "const x = 1;\nexport default class A {}\nexport default function f() {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 63, .end = 64 }, .{ .start = 94, .end = 95 }, .{ .start = 94, .end = 95 }, .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 94, .end = 95 } } },
    .{ .name = "default/3-class-named-fn-named-iface", .source = "const x = 1;\nexport default class A {}\nexport default function f() {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 34, .end = 35 }, .{ .start = 63, .end = 64 }, .{ .start = 95, .end = 96 } } },
    .{ .name = "default/3-class-named-iface-alias", .source = "const x = 1;\nexport default class A {}\nexport default interface I {}\nexport { x as default };\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 64, .end = 65 }, .{ .start = 78, .end = 90 }, .{ .start = 78, .end = 90 } } },
    .{ .name = "default/3-class-named-iface-class-anon", .source = "const x = 1;\nexport default class A {}\nexport default interface I {}\nexport default class {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 64, .end = 65 }, .{ .start = 69, .end = 75 } } },
    .{ .name = "default/3-class-named-iface-class-named", .source = "const x = 1;\nexport default class A {}\nexport default interface I {}\nexport default class A {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 }, .{ .start = 64, .end = 65 }, .{ .start = 90, .end = 91 }, .{ .start = 90, .end = 91 } } },
    .{ .name = "default/3-class-named-iface-expr", .source = "const x = 1;\nexport default class A {}\nexport default interface I {}\nexport default 0;\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 64, .end = 65 }, .{ .start = 69, .end = 86 } } },
    .{ .name = "default/3-class-named-iface-fn-anon", .source = "const x = 1;\nexport default class A {}\nexport default interface I {}\nexport default function () {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 69, .end = 75 }, .{ .start = 34, .end = 35 }, .{ .start = 64, .end = 65 }, .{ .start = 69, .end = 75 } } },
    .{ .name = "default/3-class-named-iface-fn-named", .source = "const x = 1;\nexport default class A {}\nexport default interface I {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 34, .end = 35 }, .{ .start = 93, .end = 94 }, .{ .start = 34, .end = 35 }, .{ .start = 64, .end = 65 }, .{ .start = 93, .end = 94 } } },
    .{ .name = "default/3-class-named-iface-iface", .source = "const x = 1;\nexport default class A {}\nexport default interface I {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-expr-alias-alias", .source = "const x = 1;\nexport default 0;\nexport { x as default };\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 13, .end = 30 }, .{ .start = 40, .end = 52 }, .{ .start = 40, .end = 52 }, .{ .start = 45, .end = 52 }, .{ .start = 70, .end = 77 } } },
    .{ .name = "default/3-expr-alias-class-anon", .source = "const x = 1;\nexport default 0;\nexport { x as default };\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 13, .end = 30 }, .{ .start = 40, .end = 52 }, .{ .start = 40, .end = 52 }, .{ .start = 45, .end = 52 }, .{ .start = 56, .end = 62 } } },
    .{ .name = "default/3-expr-alias-class-named", .source = "const x = 1;\nexport default 0;\nexport { x as default };\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 13, .end = 30 }, .{ .start = 40, .end = 52 }, .{ .start = 40, .end = 52 }, .{ .start = 45, .end = 52 }, .{ .start = 77, .end = 78 } } },
    .{ .name = "default/3-expr-alias-expr", .source = "const x = 1;\nexport default 0;\nexport { x as default };\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 13, .end = 30 }, .{ .start = 40, .end = 52 }, .{ .start = 40, .end = 52 }, .{ .start = 45, .end = 52 }, .{ .start = 56, .end = 73 } } },
    .{ .name = "default/3-expr-alias-fn-anon", .source = "const x = 1;\nexport default 0;\nexport { x as default };\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 40, .end = 52 }, .{ .start = 56, .end = 62 }, .{ .start = 40, .end = 52 }, .{ .start = 56, .end = 62 } } },
    .{ .name = "default/3-expr-alias-fn-named", .source = "const x = 1;\nexport default 0;\nexport { x as default };\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 40, .end = 52 }, .{ .start = 80, .end = 81 }, .{ .start = 40, .end = 52 }, .{ .start = 80, .end = 81 } } },
    .{ .name = "default/3-expr-alias-iface", .source = "const x = 1;\nexport default 0;\nexport { x as default };\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 40, .end = 52 }, .{ .start = 81, .end = 82 }, .{ .start = 40, .end = 52 } } },
    .{ .name = "default/3-expr-class-anon-alias", .source = "const x = 1;\nexport default 0;\nexport default class {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 64, .end = 76 }, .{ .start = 64, .end = 76 } } },
    .{ .name = "default/3-expr-class-anon-class-anon", .source = "const x = 1;\nexport default 0;\nexport default class {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 55, .end = 61 } } },
    .{ .name = "default/3-expr-class-anon-class-named", .source = "const x = 1;\nexport default 0;\nexport default class {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 76, .end = 77 } } },
    .{ .name = "default/3-expr-class-anon-expr", .source = "const x = 1;\nexport default 0;\nexport default class {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 55, .end = 72 } } },
    .{ .name = "default/3-expr-class-anon-fn-anon", .source = "const x = 1;\nexport default 0;\nexport default class {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 55, .end = 61 }, .{ .start = 31, .end = 37 }, .{ .start = 55, .end = 61 }, .{ .start = 55, .end = 61 } } },
    .{ .name = "default/3-expr-class-anon-fn-named", .source = "const x = 1;\nexport default 0;\nexport default class {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 79, .end = 80 }, .{ .start = 31, .end = 37 }, .{ .start = 79, .end = 80 }, .{ .start = 79, .end = 80 } } },
    .{ .name = "default/3-expr-class-anon-iface", .source = "const x = 1;\nexport default 0;\nexport default class {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 } } },
    .{ .name = "default/3-expr-class-named-alias", .source = "const x = 1;\nexport default 0;\nexport default class A {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 13, .end = 30 }, .{ .start = 52, .end = 53 }, .{ .start = 66, .end = 78 }, .{ .start = 66, .end = 78 } } },
    .{ .name = "default/3-expr-class-named-class-anon", .source = "const x = 1;\nexport default 0;\nexport default class A {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 52, .end = 53 }, .{ .start = 57, .end = 63 } } },
    .{ .name = "default/3-expr-class-named-class-named", .source = "const x = 1;\nexport default 0;\nexport default class A {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 52, .end = 53 }, .{ .start = 52, .end = 53 }, .{ .start = 78, .end = 79 }, .{ .start = 78, .end = 79 } } },
    .{ .name = "default/3-expr-class-named-expr", .source = "const x = 1;\nexport default 0;\nexport default class A {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 52, .end = 53 }, .{ .start = 57, .end = 74 } } },
    .{ .name = "default/3-expr-class-named-fn-anon", .source = "const x = 1;\nexport default 0;\nexport default class A {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 52, .end = 53 }, .{ .start = 57, .end = 63 }, .{ .start = 52, .end = 53 }, .{ .start = 57, .end = 63 }, .{ .start = 57, .end = 63 } } },
    .{ .name = "default/3-expr-class-named-fn-named", .source = "const x = 1;\nexport default 0;\nexport default class A {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 52, .end = 53 }, .{ .start = 81, .end = 82 }, .{ .start = 52, .end = 53 }, .{ .start = 81, .end = 82 }, .{ .start = 81, .end = 82 } } },
    .{ .name = "default/3-expr-class-named-iface", .source = "const x = 1;\nexport default 0;\nexport default class A {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 52, .end = 53 } } },
    .{ .name = "default/3-expr-expr-alias", .source = "const x = 1;\nexport default 0;\nexport default 0;\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 48 }, .{ .start = 58, .end = 70 }, .{ .start = 58, .end = 70 } } },
    .{ .name = "default/3-expr-expr-class-anon", .source = "const x = 1;\nexport default 0;\nexport default 0;\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 48 }, .{ .start = 49, .end = 55 } } },
    .{ .name = "default/3-expr-expr-class-named", .source = "const x = 1;\nexport default 0;\nexport default 0;\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 48 }, .{ .start = 70, .end = 71 } } },
    .{ .name = "default/3-expr-expr-expr", .source = "const x = 1;\nexport default 0;\nexport default 0;\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 48 }, .{ .start = 49, .end = 66 } } },
    .{ .name = "default/3-expr-expr-fn-anon", .source = "const x = 1;\nexport default 0;\nexport default 0;\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 48 }, .{ .start = 49, .end = 55 } } },
    .{ .name = "default/3-expr-expr-fn-named", .source = "const x = 1;\nexport default 0;\nexport default 0;\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 48 }, .{ .start = 73, .end = 74 } } },
    .{ .name = "default/3-expr-expr-iface", .source = "const x = 1;\nexport default 0;\nexport default 0;\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 48 } } },
    .{ .name = "default/3-expr-fn-anon-alias", .source = "const x = 1;\nexport default 0;\nexport default function () {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 31, .end = 37 }, .{ .start = 70, .end = 82 }, .{ .start = 70, .end = 82 } } },
    .{ .name = "default/3-expr-fn-anon-class-anon", .source = "const x = 1;\nexport default 0;\nexport default function () {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 61, .end = 67 }, .{ .start = 31, .end = 37 }, .{ .start = 31, .end = 37 }, .{ .start = 61, .end = 67 } } },
    .{ .name = "default/3-expr-fn-anon-class-named", .source = "const x = 1;\nexport default 0;\nexport default function () {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 82, .end = 83 }, .{ .start = 31, .end = 37 }, .{ .start = 31, .end = 37 }, .{ .start = 82, .end = 83 } } },
    .{ .name = "default/3-expr-fn-anon-expr", .source = "const x = 1;\nexport default 0;\nexport default function () {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 61, .end = 78 } } },
    .{ .name = "default/3-expr-fn-anon-fn-anon", .source = "const x = 1;\nexport default 0;\nexport default function () {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 61, .end = 67 }, .{ .start = 31, .end = 37 }, .{ .start = 31, .end = 37 }, .{ .start = 61, .end = 67 }, .{ .start = 61, .end = 67 } } },
    .{ .name = "default/3-expr-fn-anon-fn-named", .source = "const x = 1;\nexport default 0;\nexport default function () {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 }, .{ .start = 85, .end = 86 }, .{ .start = 31, .end = 37 }, .{ .start = 31, .end = 37 }, .{ .start = 85, .end = 86 }, .{ .start = 85, .end = 86 } } },
    .{ .name = "default/3-expr-fn-anon-iface", .source = "const x = 1;\nexport default 0;\nexport default function () {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 31, .end = 37 } } },
    .{ .name = "default/3-expr-fn-named-alias", .source = "const x = 1;\nexport default 0;\nexport default function f() {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 55, .end = 56 }, .{ .start = 55, .end = 56 }, .{ .start = 71, .end = 83 }, .{ .start = 71, .end = 83 } } },
    .{ .name = "default/3-expr-fn-named-class-anon", .source = "const x = 1;\nexport default 0;\nexport default function f() {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 55, .end = 56 }, .{ .start = 62, .end = 68 }, .{ .start = 55, .end = 56 }, .{ .start = 55, .end = 56 }, .{ .start = 62, .end = 68 } } },
    .{ .name = "default/3-expr-fn-named-class-named", .source = "const x = 1;\nexport default 0;\nexport default function f() {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 55, .end = 56 }, .{ .start = 83, .end = 84 }, .{ .start = 55, .end = 56 }, .{ .start = 55, .end = 56 }, .{ .start = 83, .end = 84 } } },
    .{ .name = "default/3-expr-fn-named-expr", .source = "const x = 1;\nexport default 0;\nexport default function f() {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 55, .end = 56 }, .{ .start = 62, .end = 79 } } },
    .{ .name = "default/3-expr-fn-named-fn-anon", .source = "const x = 1;\nexport default 0;\nexport default function f() {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 55, .end = 56 }, .{ .start = 62, .end = 68 }, .{ .start = 55, .end = 56 }, .{ .start = 55, .end = 56 }, .{ .start = 62, .end = 68 }, .{ .start = 62, .end = 68 } } },
    .{ .name = "default/3-expr-fn-named-fn-named", .source = "const x = 1;\nexport default 0;\nexport default function f() {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 55, .end = 56 }, .{ .start = 86, .end = 87 }, .{ .start = 55, .end = 56 }, .{ .start = 55, .end = 56 }, .{ .start = 86, .end = 87 }, .{ .start = 86, .end = 87 } } },
    .{ .name = "default/3-expr-fn-named-iface", .source = "const x = 1;\nexport default 0;\nexport default function f() {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 55, .end = 56 } } },
    .{ .name = "default/3-expr-iface-alias", .source = "const x = 1;\nexport default 0;\nexport default interface I {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 56, .end = 57 }, .{ .start = 70, .end = 82 }, .{ .start = 70, .end = 82 } } },
    .{ .name = "default/3-expr-iface-class-anon", .source = "const x = 1;\nexport default 0;\nexport default interface I {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 56, .end = 57 }, .{ .start = 61, .end = 67 } } },
    .{ .name = "default/3-expr-iface-class-named", .source = "const x = 1;\nexport default 0;\nexport default interface I {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 56, .end = 57 }, .{ .start = 82, .end = 83 } } },
    .{ .name = "default/3-expr-iface-expr", .source = "const x = 1;\nexport default 0;\nexport default interface I {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 56, .end = 57 }, .{ .start = 61, .end = 78 } } },
    .{ .name = "default/3-expr-iface-fn-anon", .source = "const x = 1;\nexport default 0;\nexport default interface I {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 61, .end = 67 } } },
    .{ .name = "default/3-expr-iface-fn-named", .source = "const x = 1;\nexport default 0;\nexport default interface I {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 30 }, .{ .start = 85, .end = 86 } } },
    .{ .name = "default/3-expr-iface-iface", .source = "const x = 1;\nexport default 0;\nexport default interface I {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-fn-anon-alias-alias", .source = "const x = 1;\nexport default function () {}\nexport { x as default };\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 52, .end = 64 }, .{ .start = 52, .end = 64 }, .{ .start = 57, .end = 64 }, .{ .start = 82, .end = 89 } } },
    .{ .name = "default/3-fn-anon-alias-class-anon", .source = "const x = 1;\nexport default function () {}\nexport { x as default };\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 68, .end = 74 }, .{ .start = 13, .end = 19 }, .{ .start = 52, .end = 64 }, .{ .start = 68, .end = 74 }, .{ .start = 52, .end = 64 } } },
    .{ .name = "default/3-fn-anon-alias-class-named", .source = "const x = 1;\nexport default function () {}\nexport { x as default };\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 89, .end = 90 }, .{ .start = 13, .end = 19 }, .{ .start = 52, .end = 64 }, .{ .start = 89, .end = 90 }, .{ .start = 52, .end = 64 } } },
    .{ .name = "default/3-fn-anon-alias-expr", .source = "const x = 1;\nexport default function () {}\nexport { x as default };\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 52, .end = 64 }, .{ .start = 52, .end = 64 }, .{ .start = 57, .end = 64 }, .{ .start = 68, .end = 85 } } },
    .{ .name = "default/3-fn-anon-alias-fn-anon", .source = "const x = 1;\nexport default function () {}\nexport { x as default };\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 68, .end = 74 }, .{ .start = 13, .end = 19 }, .{ .start = 52, .end = 64 }, .{ .start = 68, .end = 74 }, .{ .start = 52, .end = 64 } } },
    .{ .name = "default/3-fn-anon-alias-fn-named", .source = "const x = 1;\nexport default function () {}\nexport { x as default };\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 92, .end = 93 }, .{ .start = 13, .end = 19 }, .{ .start = 52, .end = 64 }, .{ .start = 92, .end = 93 }, .{ .start = 52, .end = 64 } } },
    .{ .name = "default/3-fn-anon-alias-iface", .source = "const x = 1;\nexport default function () {}\nexport { x as default };\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 52, .end = 64 }, .{ .start = 93, .end = 94 }, .{ .start = 52, .end = 64 } } },
    .{ .name = "default/3-fn-anon-class-anon-alias", .source = "const x = 1;\nexport default function () {}\nexport default class {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 76, .end = 88 }, .{ .start = 76, .end = 88 } } },
    .{ .name = "default/3-fn-anon-class-anon-class-anon", .source = "const x = 1;\nexport default function () {}\nexport default class {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 43, .end = 49 }, .{ .start = 67, .end = 73 } } },
    .{ .name = "default/3-fn-anon-class-anon-class-named", .source = "const x = 1;\nexport default function () {}\nexport default class {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 43, .end = 49 }, .{ .start = 88, .end = 89 } } },
    .{ .name = "default/3-fn-anon-class-anon-expr", .source = "const x = 1;\nexport default function () {}\nexport default class {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 43, .end = 49 }, .{ .start = 67, .end = 84 } } },
    .{ .name = "default/3-fn-anon-class-anon-fn-anon", .source = "const x = 1;\nexport default function () {}\nexport default class {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 67, .end = 73 }, .{ .start = 67, .end = 73 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 67, .end = 73 } } },
    .{ .name = "default/3-fn-anon-class-anon-fn-named", .source = "const x = 1;\nexport default function () {}\nexport default class {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 91, .end = 92 }, .{ .start = 91, .end = 92 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 91, .end = 92 } } },
    .{ .name = "default/3-fn-anon-class-anon-iface", .source = "const x = 1;\nexport default function () {}\nexport default class {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 92, .end = 93 } } },
    .{ .name = "default/3-fn-anon-class-named-alias", .source = "const x = 1;\nexport default function () {}\nexport default class A {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 78, .end = 90 }, .{ .start = 78, .end = 90 } } },
    .{ .name = "default/3-fn-anon-class-named-class-anon", .source = "const x = 1;\nexport default function () {}\nexport default class A {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 64, .end = 65 }, .{ .start = 69, .end = 75 } } },
    .{ .name = "default/3-fn-anon-class-named-class-named", .source = "const x = 1;\nexport default function () {}\nexport default class A {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 64, .end = 65 }, .{ .start = 90, .end = 91 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 64, .end = 65 }, .{ .start = 90, .end = 91 } } },
    .{ .name = "default/3-fn-anon-class-named-expr", .source = "const x = 1;\nexport default function () {}\nexport default class A {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 64, .end = 65 }, .{ .start = 69, .end = 86 } } },
    .{ .name = "default/3-fn-anon-class-named-fn-anon", .source = "const x = 1;\nexport default function () {}\nexport default class A {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 69, .end = 75 }, .{ .start = 69, .end = 75 }, .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 69, .end = 75 } } },
    .{ .name = "default/3-fn-anon-class-named-fn-named", .source = "const x = 1;\nexport default function () {}\nexport default class A {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 93, .end = 94 }, .{ .start = 93, .end = 94 }, .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 93, .end = 94 } } },
    .{ .name = "default/3-fn-anon-class-named-iface", .source = "const x = 1;\nexport default function () {}\nexport default class A {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 13, .end = 19 }, .{ .start = 64, .end = 65 }, .{ .start = 94, .end = 95 } } },
    .{ .name = "default/3-fn-anon-expr-alias", .source = "const x = 1;\nexport default function () {}\nexport default 0;\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 60 }, .{ .start = 70, .end = 82 }, .{ .start = 70, .end = 82 } } },
    .{ .name = "default/3-fn-anon-expr-class-anon", .source = "const x = 1;\nexport default function () {}\nexport default 0;\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 67 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 60 }, .{ .start = 61, .end = 67 } } },
    .{ .name = "default/3-fn-anon-expr-class-named", .source = "const x = 1;\nexport default function () {}\nexport default 0;\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 82, .end = 83 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 60 }, .{ .start = 82, .end = 83 } } },
    .{ .name = "default/3-fn-anon-expr-expr", .source = "const x = 1;\nexport default function () {}\nexport default 0;\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 60 }, .{ .start = 61, .end = 78 } } },
    .{ .name = "default/3-fn-anon-expr-fn-anon", .source = "const x = 1;\nexport default function () {}\nexport default 0;\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 61, .end = 67 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 60 }, .{ .start = 61, .end = 67 }, .{ .start = 61, .end = 67 } } },
    .{ .name = "default/3-fn-anon-expr-fn-named", .source = "const x = 1;\nexport default function () {}\nexport default 0;\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 85, .end = 86 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 60 }, .{ .start = 85, .end = 86 }, .{ .start = 85, .end = 86 } } },
    .{ .name = "default/3-fn-anon-expr-iface", .source = "const x = 1;\nexport default function () {}\nexport default 0;\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 60 } } },
    .{ .name = "default/3-fn-anon-fn-anon-alias", .source = "const x = 1;\nexport default function () {}\nexport default function () {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 82, .end = 94 }, .{ .start = 82, .end = 94 } } },
    .{ .name = "default/3-fn-anon-fn-anon-class-anon", .source = "const x = 1;\nexport default function () {}\nexport default function () {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 43, .end = 49 }, .{ .start = 73, .end = 79 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 73, .end = 79 } } },
    .{ .name = "default/3-fn-anon-fn-anon-class-named", .source = "const x = 1;\nexport default function () {}\nexport default function () {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 43, .end = 49 }, .{ .start = 94, .end = 95 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 94, .end = 95 } } },
    .{ .name = "default/3-fn-anon-fn-anon-expr", .source = "const x = 1;\nexport default function () {}\nexport default function () {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 43, .end = 49 }, .{ .start = 73, .end = 90 } } },
    .{ .name = "default/3-fn-anon-fn-anon-fn-anon", .source = "const x = 1;\nexport default function () {}\nexport default function () {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 73, .end = 79 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 73, .end = 79 } } },
    .{ .name = "default/3-fn-anon-fn-anon-fn-named", .source = "const x = 1;\nexport default function () {}\nexport default function () {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 97, .end = 98 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 97, .end = 98 } } },
    .{ .name = "default/3-fn-anon-fn-anon-iface", .source = "const x = 1;\nexport default function () {}\nexport default function () {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 13, .end = 19 }, .{ .start = 43, .end = 49 }, .{ .start = 98, .end = 99 } } },
    .{ .name = "default/3-fn-anon-fn-named-alias", .source = "const x = 1;\nexport default function () {}\nexport default function f() {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 83, .end = 95 }, .{ .start = 83, .end = 95 } } },
    .{ .name = "default/3-fn-anon-fn-named-class-anon", .source = "const x = 1;\nexport default function () {}\nexport default function f() {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 67, .end = 68 }, .{ .start = 74, .end = 80 }, .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 74, .end = 80 } } },
    .{ .name = "default/3-fn-anon-fn-named-class-named", .source = "const x = 1;\nexport default function () {}\nexport default function f() {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 67, .end = 68 }, .{ .start = 95, .end = 96 }, .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 95, .end = 96 } } },
    .{ .name = "default/3-fn-anon-fn-named-expr", .source = "const x = 1;\nexport default function () {}\nexport default function f() {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 13, .end = 19 }, .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 67, .end = 68 }, .{ .start = 74, .end = 91 } } },
    .{ .name = "default/3-fn-anon-fn-named-fn-anon", .source = "const x = 1;\nexport default function () {}\nexport default function f() {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 74, .end = 80 }, .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 74, .end = 80 } } },
    .{ .name = "default/3-fn-anon-fn-named-fn-named", .source = "const x = 1;\nexport default function () {}\nexport default function f() {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 98, .end = 99 }, .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 98, .end = 99 } } },
    .{ .name = "default/3-fn-anon-fn-named-iface", .source = "const x = 1;\nexport default function () {}\nexport default function f() {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 13, .end = 19 }, .{ .start = 67, .end = 68 }, .{ .start = 99, .end = 100 } } },
    .{ .name = "default/3-fn-anon-iface-alias", .source = "const x = 1;\nexport default function () {}\nexport default interface I {}\nexport { x as default };\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 68, .end = 69 }, .{ .start = 82, .end = 94 }, .{ .start = 82, .end = 94 } } },
    .{ .name = "default/3-fn-anon-iface-class-anon", .source = "const x = 1;\nexport default function () {}\nexport default interface I {}\nexport default class {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 73, .end = 79 }, .{ .start = 13, .end = 19 }, .{ .start = 68, .end = 69 }, .{ .start = 73, .end = 79 } } },
    .{ .name = "default/3-fn-anon-iface-class-named", .source = "const x = 1;\nexport default function () {}\nexport default interface I {}\nexport default class A {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 94, .end = 95 }, .{ .start = 13, .end = 19 }, .{ .start = 68, .end = 69 }, .{ .start = 94, .end = 95 } } },
    .{ .name = "default/3-fn-anon-iface-expr", .source = "const x = 1;\nexport default function () {}\nexport default interface I {}\nexport default 0;\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 68, .end = 69 }, .{ .start = 73, .end = 90 } } },
    .{ .name = "default/3-fn-anon-iface-fn-anon", .source = "const x = 1;\nexport default function () {}\nexport default interface I {}\nexport default function () {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 73, .end = 79 }, .{ .start = 13, .end = 19 }, .{ .start = 68, .end = 69 }, .{ .start = 73, .end = 79 } } },
    .{ .name = "default/3-fn-anon-iface-fn-named", .source = "const x = 1;\nexport default function () {}\nexport default interface I {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 13, .end = 19 }, .{ .start = 97, .end = 98 }, .{ .start = 13, .end = 19 }, .{ .start = 68, .end = 69 }, .{ .start = 97, .end = 98 } } },
    .{ .name = "default/3-fn-anon-iface-iface", .source = "const x = 1;\nexport default function () {}\nexport default interface I {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-fn-named-alias-alias", .source = "const x = 1;\nexport default function f() {}\nexport { x as default };\nexport { x as default };\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 53, .end = 65 }, .{ .start = 53, .end = 65 }, .{ .start = 58, .end = 65 }, .{ .start = 83, .end = 90 } } },
    .{ .name = "default/3-fn-named-alias-class-anon", .source = "const x = 1;\nexport default function f() {}\nexport { x as default };\nexport default class {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 69, .end = 75 }, .{ .start = 37, .end = 38 }, .{ .start = 53, .end = 65 }, .{ .start = 69, .end = 75 }, .{ .start = 53, .end = 65 } } },
    .{ .name = "default/3-fn-named-alias-class-named", .source = "const x = 1;\nexport default function f() {}\nexport { x as default };\nexport default class A {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 90, .end = 91 }, .{ .start = 37, .end = 38 }, .{ .start = 53, .end = 65 }, .{ .start = 90, .end = 91 }, .{ .start = 53, .end = 65 } } },
    .{ .name = "default/3-fn-named-alias-expr", .source = "const x = 1;\nexport default function f() {}\nexport { x as default };\nexport default 0;\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 53, .end = 65 }, .{ .start = 53, .end = 65 }, .{ .start = 58, .end = 65 }, .{ .start = 69, .end = 86 } } },
    .{ .name = "default/3-fn-named-alias-fn-anon", .source = "const x = 1;\nexport default function f() {}\nexport { x as default };\nexport default function () {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 69, .end = 75 }, .{ .start = 37, .end = 38 }, .{ .start = 53, .end = 65 }, .{ .start = 69, .end = 75 }, .{ .start = 53, .end = 65 } } },
    .{ .name = "default/3-fn-named-alias-fn-named", .source = "const x = 1;\nexport default function f() {}\nexport { x as default };\nexport default function f() {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 93, .end = 94 }, .{ .start = 37, .end = 38 }, .{ .start = 53, .end = 65 }, .{ .start = 93, .end = 94 }, .{ .start = 53, .end = 65 } } },
    .{ .name = "default/3-fn-named-alias-iface", .source = "const x = 1;\nexport default function f() {}\nexport { x as default };\nexport default interface I {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 53, .end = 65 }, .{ .start = 94, .end = 95 }, .{ .start = 53, .end = 65 } } },
    .{ .name = "default/3-fn-named-class-anon-alias", .source = "const x = 1;\nexport default function f() {}\nexport default class {}\nexport { x as default };\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 77, .end = 89 }, .{ .start = 77, .end = 89 } } },
    .{ .name = "default/3-fn-named-class-anon-class-anon", .source = "const x = 1;\nexport default function f() {}\nexport default class {}\nexport default class {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 44, .end = 50 }, .{ .start = 68, .end = 74 } } },
    .{ .name = "default/3-fn-named-class-anon-class-named", .source = "const x = 1;\nexport default function f() {}\nexport default class {}\nexport default class A {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 44, .end = 50 }, .{ .start = 89, .end = 90 } } },
    .{ .name = "default/3-fn-named-class-anon-expr", .source = "const x = 1;\nexport default function f() {}\nexport default class {}\nexport default 0;\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 44, .end = 50 }, .{ .start = 68, .end = 85 } } },
    .{ .name = "default/3-fn-named-class-anon-fn-anon", .source = "const x = 1;\nexport default function f() {}\nexport default class {}\nexport default function () {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 68, .end = 74 }, .{ .start = 68, .end = 74 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 68, .end = 74 } } },
    .{ .name = "default/3-fn-named-class-anon-fn-named", .source = "const x = 1;\nexport default function f() {}\nexport default class {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 92, .end = 93 }, .{ .start = 92, .end = 93 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 92, .end = 93 } } },
    .{ .name = "default/3-fn-named-class-anon-iface", .source = "const x = 1;\nexport default function f() {}\nexport default class {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 93, .end = 94 } } },
    .{ .name = "default/3-fn-named-class-named-alias", .source = "const x = 1;\nexport default function f() {}\nexport default class A {}\nexport { x as default };\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 79, .end = 91 }, .{ .start = 79, .end = 91 } } },
    .{ .name = "default/3-fn-named-class-named-class-anon", .source = "const x = 1;\nexport default function f() {}\nexport default class A {}\nexport default class {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 65, .end = 66 }, .{ .start = 70, .end = 76 } } },
    .{ .name = "default/3-fn-named-class-named-class-named", .source = "const x = 1;\nexport default function f() {}\nexport default class A {}\nexport default class A {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 65, .end = 66 }, .{ .start = 91, .end = 92 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 65, .end = 66 }, .{ .start = 91, .end = 92 } } },
    .{ .name = "default/3-fn-named-class-named-expr", .source = "const x = 1;\nexport default function f() {}\nexport default class A {}\nexport default 0;\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 65, .end = 66 }, .{ .start = 70, .end = 87 } } },
    .{ .name = "default/3-fn-named-class-named-fn-anon", .source = "const x = 1;\nexport default function f() {}\nexport default class A {}\nexport default function () {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 70, .end = 76 }, .{ .start = 70, .end = 76 }, .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 70, .end = 76 } } },
    .{ .name = "default/3-fn-named-class-named-fn-named", .source = "const x = 1;\nexport default function f() {}\nexport default class A {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 94, .end = 95 }, .{ .start = 94, .end = 95 }, .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 94, .end = 95 } } },
    .{ .name = "default/3-fn-named-class-named-iface", .source = "const x = 1;\nexport default function f() {}\nexport default class A {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 37, .end = 38 }, .{ .start = 65, .end = 66 }, .{ .start = 95, .end = 96 } } },
    .{ .name = "default/3-fn-named-expr-alias", .source = "const x = 1;\nexport default function f() {}\nexport default 0;\nexport { x as default };\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 61 }, .{ .start = 71, .end = 83 }, .{ .start = 71, .end = 83 } } },
    .{ .name = "default/3-fn-named-expr-class-anon", .source = "const x = 1;\nexport default function f() {}\nexport default 0;\nexport default class {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 62, .end = 68 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 61 }, .{ .start = 62, .end = 68 } } },
    .{ .name = "default/3-fn-named-expr-class-named", .source = "const x = 1;\nexport default function f() {}\nexport default 0;\nexport default class A {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 83, .end = 84 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 61 }, .{ .start = 83, .end = 84 } } },
    .{ .name = "default/3-fn-named-expr-expr", .source = "const x = 1;\nexport default function f() {}\nexport default 0;\nexport default 0;\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 61 }, .{ .start = 62, .end = 79 } } },
    .{ .name = "default/3-fn-named-expr-fn-anon", .source = "const x = 1;\nexport default function f() {}\nexport default 0;\nexport default function () {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 62, .end = 68 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 61 }, .{ .start = 62, .end = 68 }, .{ .start = 62, .end = 68 } } },
    .{ .name = "default/3-fn-named-expr-fn-named", .source = "const x = 1;\nexport default function f() {}\nexport default 0;\nexport default function f() {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 86, .end = 87 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 61 }, .{ .start = 86, .end = 87 }, .{ .start = 86, .end = 87 } } },
    .{ .name = "default/3-fn-named-expr-iface", .source = "const x = 1;\nexport default function f() {}\nexport default 0;\nexport default interface I {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 61 } } },
    .{ .name = "default/3-fn-named-fn-anon-alias", .source = "const x = 1;\nexport default function f() {}\nexport default function () {}\nexport { x as default };\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 83, .end = 95 }, .{ .start = 83, .end = 95 } } },
    .{ .name = "default/3-fn-named-fn-anon-class-anon", .source = "const x = 1;\nexport default function f() {}\nexport default function () {}\nexport default class {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 44, .end = 50 }, .{ .start = 74, .end = 80 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 74, .end = 80 } } },
    .{ .name = "default/3-fn-named-fn-anon-class-named", .source = "const x = 1;\nexport default function f() {}\nexport default function () {}\nexport default class A {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 44, .end = 50 }, .{ .start = 95, .end = 96 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 95, .end = 96 } } },
    .{ .name = "default/3-fn-named-fn-anon-expr", .source = "const x = 1;\nexport default function f() {}\nexport default function () {}\nexport default 0;\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 44, .end = 50 }, .{ .start = 74, .end = 91 } } },
    .{ .name = "default/3-fn-named-fn-anon-fn-anon", .source = "const x = 1;\nexport default function f() {}\nexport default function () {}\nexport default function () {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 74, .end = 80 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 74, .end = 80 } } },
    .{ .name = "default/3-fn-named-fn-anon-fn-named", .source = "const x = 1;\nexport default function f() {}\nexport default function () {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 98, .end = 99 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 98, .end = 99 } } },
    .{ .name = "default/3-fn-named-fn-anon-iface", .source = "const x = 1;\nexport default function f() {}\nexport default function () {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 37, .end = 38 }, .{ .start = 44, .end = 50 }, .{ .start = 99, .end = 100 } } },
    .{ .name = "default/3-fn-named-fn-named-alias", .source = "const x = 1;\nexport default function f() {}\nexport default function f() {}\nexport { x as default };\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 84, .end = 96 }, .{ .start = 84, .end = 96 } } },
    .{ .name = "default/3-fn-named-fn-named-class-anon", .source = "const x = 1;\nexport default function f() {}\nexport default function f() {}\nexport default class {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 68, .end = 69 }, .{ .start = 75, .end = 81 }, .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 75, .end = 81 } } },
    .{ .name = "default/3-fn-named-fn-named-class-named", .source = "const x = 1;\nexport default function f() {}\nexport default function f() {}\nexport default class A {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 68, .end = 69 }, .{ .start = 96, .end = 97 }, .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 96, .end = 97 } } },
    .{ .name = "default/3-fn-named-fn-named-expr", .source = "const x = 1;\nexport default function f() {}\nexport default function f() {}\nexport default 0;\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 37, .end = 38 }, .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 68, .end = 69 }, .{ .start = 75, .end = 92 } } },
    .{ .name = "default/3-fn-named-fn-named-fn-anon", .source = "const x = 1;\nexport default function f() {}\nexport default function f() {}\nexport default function () {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 75, .end = 81 }, .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 75, .end = 81 } } },
    .{ .name = "default/3-fn-named-fn-named-fn-named", .source = "const x = 1;\nexport default function f() {}\nexport default function f() {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 99, .end = 100 }, .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 99, .end = 100 } } },
    .{ .name = "default/3-fn-named-fn-named-iface", .source = "const x = 1;\nexport default function f() {}\nexport default function f() {}\nexport default interface I {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 37, .end = 38 }, .{ .start = 68, .end = 69 }, .{ .start = 100, .end = 101 } } },
    .{ .name = "default/3-fn-named-iface-alias", .source = "const x = 1;\nexport default function f() {}\nexport default interface I {}\nexport { x as default };\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 69, .end = 70 }, .{ .start = 83, .end = 95 }, .{ .start = 83, .end = 95 } } },
    .{ .name = "default/3-fn-named-iface-class-anon", .source = "const x = 1;\nexport default function f() {}\nexport default interface I {}\nexport default class {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 74, .end = 80 }, .{ .start = 37, .end = 38 }, .{ .start = 69, .end = 70 }, .{ .start = 74, .end = 80 } } },
    .{ .name = "default/3-fn-named-iface-class-named", .source = "const x = 1;\nexport default function f() {}\nexport default interface I {}\nexport default class A {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 95, .end = 96 }, .{ .start = 37, .end = 38 }, .{ .start = 69, .end = 70 }, .{ .start = 95, .end = 96 } } },
    .{ .name = "default/3-fn-named-iface-expr", .source = "const x = 1;\nexport default function f() {}\nexport default interface I {}\nexport default 0;\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 69, .end = 70 }, .{ .start = 74, .end = 91 } } },
    .{ .name = "default/3-fn-named-iface-fn-anon", .source = "const x = 1;\nexport default function f() {}\nexport default interface I {}\nexport default function () {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 74, .end = 80 }, .{ .start = 37, .end = 38 }, .{ .start = 69, .end = 70 }, .{ .start = 74, .end = 80 } } },
    .{ .name = "default/3-fn-named-iface-fn-named", .source = "const x = 1;\nexport default function f() {}\nexport default interface I {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 37, .end = 38 }, .{ .start = 98, .end = 99 }, .{ .start = 37, .end = 38 }, .{ .start = 69, .end = 70 }, .{ .start = 98, .end = 99 } } },
    .{ .name = "default/3-fn-named-iface-iface", .source = "const x = 1;\nexport default function f() {}\nexport default interface I {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-iface-alias-alias", .source = "const x = 1;\nexport default interface I {}\nexport { x as default };\nexport { x as default };\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 57, .end = 64 }, .{ .start = 82, .end = 89 } } },
    .{ .name = "default/3-iface-alias-class-anon", .source = "const x = 1;\nexport default interface I {}\nexport { x as default };\nexport default class {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 52, .end = 64 }, .{ .start = 68, .end = 74 }, .{ .start = 52, .end = 64 } } },
    .{ .name = "default/3-iface-alias-class-named", .source = "const x = 1;\nexport default interface I {}\nexport { x as default };\nexport default class A {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 52, .end = 64 }, .{ .start = 89, .end = 90 }, .{ .start = 52, .end = 64 } } },
    .{ .name = "default/3-iface-alias-expr", .source = "const x = 1;\nexport default interface I {}\nexport { x as default };\nexport default 0;\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 57, .end = 64 }, .{ .start = 68, .end = 85 } } },
    .{ .name = "default/3-iface-alias-fn-anon", .source = "const x = 1;\nexport default interface I {}\nexport { x as default };\nexport default function () {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 52, .end = 64 }, .{ .start = 68, .end = 74 }, .{ .start = 52, .end = 64 } } },
    .{ .name = "default/3-iface-alias-fn-named", .source = "const x = 1;\nexport default interface I {}\nexport { x as default };\nexport default function f() {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 52, .end = 64 }, .{ .start = 92, .end = 93 }, .{ .start = 52, .end = 64 } } },
    .{ .name = "default/3-iface-alias-iface", .source = "const x = 1;\nexport default interface I {}\nexport { x as default };\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-iface-class-anon-alias", .source = "const x = 1;\nexport default interface I {}\nexport default class {}\nexport { x as default };\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 76, .end = 88 }, .{ .start = 76, .end = 88 } } },
    .{ .name = "default/3-iface-class-anon-class-anon", .source = "const x = 1;\nexport default interface I {}\nexport default class {}\nexport default class {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 67, .end = 73 } } },
    .{ .name = "default/3-iface-class-anon-class-named", .source = "const x = 1;\nexport default interface I {}\nexport default class {}\nexport default class A {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 88, .end = 89 } } },
    .{ .name = "default/3-iface-class-anon-expr", .source = "const x = 1;\nexport default interface I {}\nexport default class {}\nexport default 0;\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 67, .end = 84 } } },
    .{ .name = "default/3-iface-class-anon-fn-anon", .source = "const x = 1;\nexport default interface I {}\nexport default class {}\nexport default function () {}\n", .expect = &.{ .{ .start = 43, .end = 49 }, .{ .start = 67, .end = 73 }, .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 67, .end = 73 } } },
    .{ .name = "default/3-iface-class-anon-fn-named", .source = "const x = 1;\nexport default interface I {}\nexport default class {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 43, .end = 49 }, .{ .start = 91, .end = 92 }, .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 91, .end = 92 } } },
    .{ .name = "default/3-iface-class-anon-iface", .source = "const x = 1;\nexport default interface I {}\nexport default class {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-iface-class-named-alias", .source = "const x = 1;\nexport default interface I {}\nexport default class A {}\nexport { x as default };\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 64, .end = 65 }, .{ .start = 78, .end = 90 }, .{ .start = 78, .end = 90 } } },
    .{ .name = "default/3-iface-class-named-class-anon", .source = "const x = 1;\nexport default interface I {}\nexport default class A {}\nexport default class {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 64, .end = 65 }, .{ .start = 69, .end = 75 } } },
    .{ .name = "default/3-iface-class-named-class-named", .source = "const x = 1;\nexport default interface I {}\nexport default class A {}\nexport default class A {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 64, .end = 65 }, .{ .start = 64, .end = 65 }, .{ .start = 90, .end = 91 }, .{ .start = 90, .end = 91 } } },
    .{ .name = "default/3-iface-class-named-expr", .source = "const x = 1;\nexport default interface I {}\nexport default class A {}\nexport default 0;\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 64, .end = 65 }, .{ .start = 69, .end = 86 } } },
    .{ .name = "default/3-iface-class-named-fn-anon", .source = "const x = 1;\nexport default interface I {}\nexport default class A {}\nexport default function () {}\n", .expect = &.{ .{ .start = 64, .end = 65 }, .{ .start = 69, .end = 75 }, .{ .start = 38, .end = 39 }, .{ .start = 64, .end = 65 }, .{ .start = 69, .end = 75 } } },
    .{ .name = "default/3-iface-class-named-fn-named", .source = "const x = 1;\nexport default interface I {}\nexport default class A {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 64, .end = 65 }, .{ .start = 93, .end = 94 }, .{ .start = 38, .end = 39 }, .{ .start = 64, .end = 65 }, .{ .start = 93, .end = 94 } } },
    .{ .name = "default/3-iface-class-named-iface", .source = "const x = 1;\nexport default interface I {}\nexport default class A {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-iface-expr-alias", .source = "const x = 1;\nexport default interface I {}\nexport default 0;\nexport { x as default };\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 60 } } },
    .{ .name = "default/3-iface-expr-class-anon", .source = "const x = 1;\nexport default interface I {}\nexport default 0;\nexport default class {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 60 } } },
    .{ .name = "default/3-iface-expr-class-named", .source = "const x = 1;\nexport default interface I {}\nexport default 0;\nexport default class A {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 60 } } },
    .{ .name = "default/3-iface-expr-expr", .source = "const x = 1;\nexport default interface I {}\nexport default 0;\nexport default 0;\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 60 }, .{ .start = 61, .end = 78 } } },
    .{ .name = "default/3-iface-expr-fn-anon", .source = "const x = 1;\nexport default interface I {}\nexport default 0;\nexport default function () {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 60 }, .{ .start = 61, .end = 67 } } },
    .{ .name = "default/3-iface-expr-fn-named", .source = "const x = 1;\nexport default interface I {}\nexport default 0;\nexport default function f() {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 60 }, .{ .start = 85, .end = 86 } } },
    .{ .name = "default/3-iface-expr-iface", .source = "const x = 1;\nexport default interface I {}\nexport default 0;\nexport default interface I {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 60 } } },
    .{ .name = "default/3-iface-fn-anon-alias", .source = "const x = 1;\nexport default interface I {}\nexport default function () {}\nexport { x as default };\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 82, .end = 94 }, .{ .start = 82, .end = 94 } } },
    .{ .name = "default/3-iface-fn-anon-class-anon", .source = "const x = 1;\nexport default interface I {}\nexport default function () {}\nexport default class {}\n", .expect = &.{ .{ .start = 43, .end = 49 }, .{ .start = 73, .end = 79 }, .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 73, .end = 79 } } },
    .{ .name = "default/3-iface-fn-anon-class-named", .source = "const x = 1;\nexport default interface I {}\nexport default function () {}\nexport default class A {}\n", .expect = &.{ .{ .start = 43, .end = 49 }, .{ .start = 94, .end = 95 }, .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 94, .end = 95 } } },
    .{ .name = "default/3-iface-fn-anon-expr", .source = "const x = 1;\nexport default interface I {}\nexport default function () {}\nexport default 0;\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 73, .end = 90 } } },
    .{ .name = "default/3-iface-fn-anon-fn-anon", .source = "const x = 1;\nexport default interface I {}\nexport default function () {}\nexport default function () {}\n", .expect = &.{ .{ .start = 43, .end = 49 }, .{ .start = 73, .end = 79 }, .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 73, .end = 79 } } },
    .{ .name = "default/3-iface-fn-anon-fn-named", .source = "const x = 1;\nexport default interface I {}\nexport default function () {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 43, .end = 49 }, .{ .start = 97, .end = 98 }, .{ .start = 38, .end = 39 }, .{ .start = 43, .end = 49 }, .{ .start = 97, .end = 98 } } },
    .{ .name = "default/3-iface-fn-anon-iface", .source = "const x = 1;\nexport default interface I {}\nexport default function () {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-iface-fn-named-alias", .source = "const x = 1;\nexport default interface I {}\nexport default function f() {}\nexport { x as default };\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 67, .end = 68 }, .{ .start = 83, .end = 95 }, .{ .start = 83, .end = 95 } } },
    .{ .name = "default/3-iface-fn-named-class-anon", .source = "const x = 1;\nexport default interface I {}\nexport default function f() {}\nexport default class {}\n", .expect = &.{ .{ .start = 67, .end = 68 }, .{ .start = 74, .end = 80 }, .{ .start = 38, .end = 39 }, .{ .start = 67, .end = 68 }, .{ .start = 74, .end = 80 } } },
    .{ .name = "default/3-iface-fn-named-class-named", .source = "const x = 1;\nexport default interface I {}\nexport default function f() {}\nexport default class A {}\n", .expect = &.{ .{ .start = 67, .end = 68 }, .{ .start = 95, .end = 96 }, .{ .start = 38, .end = 39 }, .{ .start = 67, .end = 68 }, .{ .start = 95, .end = 96 } } },
    .{ .name = "default/3-iface-fn-named-expr", .source = "const x = 1;\nexport default interface I {}\nexport default function f() {}\nexport default 0;\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 67, .end = 68 }, .{ .start = 74, .end = 91 } } },
    .{ .name = "default/3-iface-fn-named-fn-anon", .source = "const x = 1;\nexport default interface I {}\nexport default function f() {}\nexport default function () {}\n", .expect = &.{ .{ .start = 67, .end = 68 }, .{ .start = 74, .end = 80 }, .{ .start = 38, .end = 39 }, .{ .start = 67, .end = 68 }, .{ .start = 74, .end = 80 } } },
    .{ .name = "default/3-iface-fn-named-fn-named", .source = "const x = 1;\nexport default interface I {}\nexport default function f() {}\nexport default function f() {}\n", .expect = &.{ .{ .start = 67, .end = 68 }, .{ .start = 98, .end = 99 }, .{ .start = 38, .end = 39 }, .{ .start = 67, .end = 68 }, .{ .start = 98, .end = 99 } } },
    .{ .name = "default/3-iface-fn-named-iface", .source = "const x = 1;\nexport default interface I {}\nexport default function f() {}\nexport default interface I {}\n", .expect = &.{} },
    .{ .name = "default/3-iface-iface-alias", .source = "const x = 1;\nexport default interface I {}\nexport default interface I {}\nexport { x as default };\n", .expect = &.{} },
    .{ .name = "default/3-iface-iface-class-anon", .source = "const x = 1;\nexport default interface I {}\nexport default interface I {}\nexport default class {}\n", .expect = &.{} },
    .{ .name = "default/3-iface-iface-class-named", .source = "const x = 1;\nexport default interface I {}\nexport default interface I {}\nexport default class A {}\n", .expect = &.{} },
    .{ .name = "default/3-iface-iface-expr", .source = "const x = 1;\nexport default interface I {}\nexport default interface I {}\nexport default 0;\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 68, .end = 69 }, .{ .start = 73, .end = 90 } } },
    .{ .name = "default/3-iface-iface-fn-anon", .source = "const x = 1;\nexport default interface I {}\nexport default interface I {}\nexport default function () {}\n", .expect = &.{} },
    .{ .name = "default/3-iface-iface-fn-named", .source = "const x = 1;\nexport default interface I {}\nexport default interface I {}\nexport default function f() {}\n", .expect = &.{} },
    .{ .name = "default/3-iface-iface-iface", .source = "const x = 1;\nexport default interface I {}\nexport default interface I {}\nexport default interface I {}\n", .expect = &.{} },
};

/// object rest target x context
const rest_cases = [_]Case{
    .{ .name = "rest/assign-array", .source = "declare const o: any;\nlet a;\n({...[a]} = o);\n", .expect = &.{.{ .start = 34, .end = 37 }} },
    .{ .name = "rest/assign-identifier", .source = "declare const o: any;\nlet a;\n({...x} = o);\n", .expect = &.{} },
    .{ .name = "rest/assign-member", .source = "declare const o: any;\nlet a;\n({...o.x} = o);\n", .expect = &.{} },
    .{ .name = "rest/assign-number", .source = "declare const o: any;\nlet a;\n({...1} = o);\n", .expect = &.{.{ .start = 34, .end = 35 }} },
    .{ .name = "rest/assign-object-deep-optional", .source = "declare const o: any;\nlet a;\n({...{a: {b: o?.x}}} = o);\n", .expect = &.{ .{ .start = 42, .end = 46 }, .{ .start = 34, .end = 48 } } },
    .{ .name = "rest/assign-object-member", .source = "declare const o: any;\nlet a;\n({...{a: o.x}} = o);\n", .expect = &.{.{ .start = 34, .end = 42 }} },
    .{ .name = "rest/assign-object-number", .source = "declare const o: any;\nlet a;\n({...{a: 1}} = o);\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 34, .end = 40 } } },
    .{ .name = "rest/assign-object-optional", .source = "declare const o: any;\nlet a;\n({...{a: o?.x}} = o);\n", .expect = &.{ .{ .start = 38, .end = 42 }, .{ .start = 34, .end = 43 } } },
    .{ .name = "rest/assign-object", .source = "declare const o: any;\nlet a;\n({...{a}} = o);\n", .expect = &.{.{ .start = 34, .end = 37 }} },
    .{ .name = "rest/assign-optional", .source = "declare const o: any;\nlet a;\n({...o?.x} = o);\n", .expect = &.{.{ .start = 34, .end = 38 }} },
    .{ .name = "rest/binding-array", .source = "declare const o: any;\nlet a;\nconst {...[a]} = o;\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 39, .end = 42 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "rest/binding-for-of-array", .source = "declare const o: any;\nlet a;\nfor (const {...[a]} of [{}]) {}\n", .expect = &.{.{ .start = 44, .end = 47 }} },
    .{ .name = "rest/binding-for-of-identifier", .source = "declare const o: any;\nlet a;\nfor (const {...x} of [{}]) {}\n", .expect = &.{} },
    .{ .name = "rest/binding-for-of-member", .source = "declare const o: any;\nlet a;\nfor (const {...o.x} of [{}]) {}\n", .expect = &.{.{ .start = 44, .end = 47 }} },
    .{ .name = "rest/binding-for-of-number", .source = "declare const o: any;\nlet a;\nfor (const {...1} of [{}]) {}\n", .expect = &.{.{ .start = 44, .end = 45 }} },
    .{ .name = "rest/binding-for-of-object-deep-optional", .source = "declare const o: any;\nlet a;\nfor (const {...{a: {b: o?.x}}} of [{}]) {}\n", .expect = &.{ .{ .start = 52, .end = 56 }, .{ .start = 44, .end = 58 } } },
    .{ .name = "rest/binding-for-of-object-member", .source = "declare const o: any;\nlet a;\nfor (const {...{a: o.x}} of [{}]) {}\n", .expect = &.{ .{ .start = 48, .end = 51 }, .{ .start = 44, .end = 52 } } },
    .{ .name = "rest/binding-for-of-object-number", .source = "declare const o: any;\nlet a;\nfor (const {...{a: 1}} of [{}]) {}\n", .expect = &.{ .{ .start = 48, .end = 49 }, .{ .start = 44, .end = 50 } } },
    .{ .name = "rest/binding-for-of-object-optional", .source = "declare const o: any;\nlet a;\nfor (const {...{a: o?.x}} of [{}]) {}\n", .expect = &.{ .{ .start = 48, .end = 52 }, .{ .start = 44, .end = 53 } } },
    .{ .name = "rest/binding-for-of-object", .source = "declare const o: any;\nlet a;\nfor (const {...{a}} of [{}]) {}\n", .expect = &.{.{ .start = 44, .end = 47 }} },
    .{ .name = "rest/binding-for-of-optional", .source = "declare const o: any;\nlet a;\nfor (const {...o?.x} of [{}]) {}\n", .expect = &.{.{ .start = 44, .end = 48 }} },
    .{ .name = "rest/binding-identifier", .source = "declare const o: any;\nlet a;\nconst {...x} = o;\n", .expect = &.{} },
    .{ .name = "rest/binding-member", .source = "declare const o: any;\nlet a;\nconst {...o.x} = o;\n", .expect = &.{.{ .start = 39, .end = 42 }} },
    .{ .name = "rest/binding-number", .source = "declare const o: any;\nlet a;\nconst {...1} = o;\n", .expect = &.{.{ .start = 39, .end = 40 }} },
    .{ .name = "rest/binding-object-deep-optional", .source = "declare const o: any;\nlet a;\nconst {...{a: {b: o?.x}}} = o;\n", .expect = &.{ .{ .start = 47, .end = 51 }, .{ .start = 39, .end = 53 } } },
    .{ .name = "rest/binding-object-member", .source = "declare const o: any;\nlet a;\nconst {...{a: o.x}} = o;\n", .expect = &.{ .{ .start = 43, .end = 46 }, .{ .start = 39, .end = 47 } } },
    .{ .name = "rest/binding-object-number", .source = "declare const o: any;\nlet a;\nconst {...{a: 1}} = o;\n", .expect = &.{ .{ .start = 43, .end = 44 }, .{ .start = 39, .end = 45 } } },
    .{ .name = "rest/binding-object-optional", .source = "declare const o: any;\nlet a;\nconst {...{a: o?.x}} = o;\n", .expect = &.{ .{ .start = 43, .end = 47 }, .{ .start = 39, .end = 48 } } },
    .{ .name = "rest/binding-object", .source = "declare const o: any;\nlet a;\nconst {...{a}} = o;\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 39, .end = 42 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "rest/binding-optional", .source = "declare const o: any;\nlet a;\nconst {...o?.x} = o;\n", .expect = &.{.{ .start = 39, .end = 43 }} },
    .{ .name = "rest/for-in-array", .source = "declare const o: any;\nlet a;\nfor ({...[a]} in {}) {}\n", .expect = &.{ .{ .start = 38, .end = 41 }, .{ .start = 34, .end = 42 } } },
    .{ .name = "rest/for-in-identifier", .source = "declare const o: any;\nlet a;\nfor ({...x} in {}) {}\n", .expect = &.{.{ .start = 34, .end = 40 }} },
    .{ .name = "rest/for-in-member", .source = "declare const o: any;\nlet a;\nfor ({...o.x} in {}) {}\n", .expect = &.{.{ .start = 34, .end = 42 }} },
    .{ .name = "rest/for-in-number", .source = "declare const o: any;\nlet a;\nfor ({...1} in {}) {}\n", .expect = &.{ .{ .start = 38, .end = 39 }, .{ .start = 34, .end = 40 } } },
    .{ .name = "rest/for-in-object-deep-optional", .source = "declare const o: any;\nlet a;\nfor ({...{a: {b: o?.x}}} in {}) {}\n", .expect = &.{ .{ .start = 38, .end = 52 }, .{ .start = 34, .end = 53 } } },
    .{ .name = "rest/for-in-object-member", .source = "declare const o: any;\nlet a;\nfor ({...{a: o.x}} in {}) {}\n", .expect = &.{ .{ .start = 38, .end = 46 }, .{ .start = 34, .end = 47 } } },
    .{ .name = "rest/for-in-object-number", .source = "declare const o: any;\nlet a;\nfor ({...{a: 1}} in {}) {}\n", .expect = &.{ .{ .start = 42, .end = 43 }, .{ .start = 38, .end = 44 }, .{ .start = 34, .end = 45 } } },
    .{ .name = "rest/for-in-object-optional", .source = "declare const o: any;\nlet a;\nfor ({...{a: o?.x}} in {}) {}\n", .expect = &.{ .{ .start = 38, .end = 47 }, .{ .start = 34, .end = 48 } } },
    .{ .name = "rest/for-in-object", .source = "declare const o: any;\nlet a;\nfor ({...{a}} in {}) {}\n", .expect = &.{ .{ .start = 38, .end = 41 }, .{ .start = 34, .end = 42 } } },
    .{ .name = "rest/for-in-optional", .source = "declare const o: any;\nlet a;\nfor ({...o?.x} in {}) {}\n", .expect = &.{.{ .start = 34, .end = 43 }} },
    .{ .name = "rest/for-of-array", .source = "declare const o: any;\nlet a;\nfor ({...[a]} of [{}]) {}\n", .expect = &.{.{ .start = 38, .end = 41 }} },
    .{ .name = "rest/for-of-identifier", .source = "declare const o: any;\nlet a;\nfor ({...x} of [{}]) {}\n", .expect = &.{} },
    .{ .name = "rest/for-of-member", .source = "declare const o: any;\nlet a;\nfor ({...o.x} of [{}]) {}\n", .expect = &.{} },
    .{ .name = "rest/for-of-number", .source = "declare const o: any;\nlet a;\nfor ({...1} of [{}]) {}\n", .expect = &.{.{ .start = 38, .end = 39 }} },
    .{ .name = "rest/for-of-object-deep-optional", .source = "declare const o: any;\nlet a;\nfor ({...{a: {b: o?.x}}} of [{}]) {}\n", .expect = &.{ .{ .start = 46, .end = 50 }, .{ .start = 38, .end = 52 } } },
    .{ .name = "rest/for-of-object-member", .source = "declare const o: any;\nlet a;\nfor ({...{a: o.x}} of [{}]) {}\n", .expect = &.{.{ .start = 38, .end = 46 }} },
    .{ .name = "rest/for-of-object-number", .source = "declare const o: any;\nlet a;\nfor ({...{a: 1}} of [{}]) {}\n", .expect = &.{ .{ .start = 42, .end = 43 }, .{ .start = 38, .end = 44 } } },
    .{ .name = "rest/for-of-object-optional", .source = "declare const o: any;\nlet a;\nfor ({...{a: o?.x}} of [{}]) {}\n", .expect = &.{ .{ .start = 42, .end = 46 }, .{ .start = 38, .end = 47 } } },
    .{ .name = "rest/for-of-object", .source = "declare const o: any;\nlet a;\nfor ({...{a}} of [{}]) {}\n", .expect = &.{.{ .start = 38, .end = 41 }} },
    .{ .name = "rest/for-of-optional", .source = "declare const o: any;\nlet a;\nfor ({...o?.x} of [{}]) {}\n", .expect = &.{.{ .start = 38, .end = 42 }} },
};

/// the shapes whose code or anchor the review called out
const anchor_cases = [_]Case{
    .{ .name = "anchor/ctor-bare-field", .source = "class C { constructor = 1; }\n", .expect = &.{.{ .start = 22, .end = 23 }} },
    .{ .name = "anchor/ctor-bare-decl", .source = "class C { constructor; }\n", .expect = &.{.{ .start = 21, .end = 22 }} },
    .{ .name = "anchor/ctor-bare-async-decl", .source = "class C { async constructor; }\n", .expect = &.{.{ .start = 27, .end = 28 }} },
    .{ .name = "anchor/ctor-bare-async-field", .source = "class C { async constructor = 1; }\n", .expect = &.{.{ .start = 28, .end = 29 }} },
    .{ .name = "anchor/ctor-instance-decl", .source = "class C { \"constructor\"; }\n", .expect = &.{.{ .start = 10, .end = 23 }} },
    .{ .name = "anchor/ctor-instance-field", .source = "class C { \"constructor\" = 1; }\n", .expect = &.{.{ .start = 10, .end = 23 }} },
    .{ .name = "anchor/ctor-instance-method", .source = "class C { \"constructor\"() {} }\n", .expect = &.{} },
    .{ .name = "anchor/ctor-quoted-plain", .source = "class C { \"foo\" = 1; }\n", .expect = &.{} },
    .{ .name = "anchor/ctor-static-decl", .source = "class C { static \"constructor\"; }\n", .expect = &.{.{ .start = 17, .end = 30 }} },
    .{ .name = "anchor/ctor-static-field", .source = "class C { static \"constructor\" = 1; }\n", .expect = &.{.{ .start = 17, .end = 30 }} },
    .{ .name = "anchor/ctor-static-method", .source = "class C { static \"constructor\"() {} }\n", .expect = &.{} },
    .{ .name = "anchor/ctor-static-quoted-plain", .source = "class C { static \"foo\" = 1; }\n", .expect = &.{} },
    .{ .name = "anchor/delete-private-bare", .source = "class C { #x = 1; m() { delete #x; } }\n", .expect = &.{.{ .start = 31, .end = 33 }} },
    .{ .name = "anchor/delete-private-paren", .source = "class C { #x = 1; m() { delete (this.#x); } }\n", .expect = &.{.{ .start = 24, .end = 40 }} },
    .{ .name = "anchor/delete-private-static", .source = "class C { static #x = 1; static m() { delete C.#x; } }\n", .expect = &.{.{ .start = 38, .end = 49 }} },
    .{ .name = "anchor/delete-private", .source = "class C { #x = 1; m() { delete this.#x; } }\n", .expect = &.{.{ .start = 24, .end = 38 }} },
    .{ .name = "anchor/for-in-assign", .source = "let x;\nfor (x = 1 in {}) {}\n", .expect = &.{.{ .start = 12, .end = 17 }} },
    .{ .name = "anchor/for-in-optional", .source = "declare const o: any;\nfor (o?.x in {}) {}\n", .expect = &.{.{ .start = 27, .end = 31 }} },
    .{ .name = "anchor/for-of-array-member", .source = "for ([\"\"] of [[\"\"]]) {}\n", .expect = &.{.{ .start = 6, .end = 8 }} },
    .{ .name = "anchor/for-of-assert", .source = "for (1 as number of [2]) {}\n", .expect = &.{.{ .start = 5, .end = 16 }} },
    .{ .name = "anchor/for-of-assign", .source = "let x;\nfor (x = 1 of [2]) {}\n", .expect = &.{.{ .start = 12, .end = 17 }} },
    .{ .name = "anchor/for-of-number", .source = "for (1 of [2]) {}\n", .expect = &.{.{ .start = 5, .end = 6 }} },
    .{ .name = "anchor/for-of-object-member", .source = "for ({a: \"\"} of [{}]) {}\n", .expect = &.{.{ .start = 9, .end = 11 }} },
    .{ .name = "anchor/for-of-optional", .source = "declare const o: any;\nfor (o?.x of [1]) {}\n", .expect = &.{.{ .start = 27, .end = 31 }} },
    .{ .name = "anchor/for-of-paren-number", .source = "for ((1) of [2]) {}\n", .expect = &.{.{ .start = 5, .end = 8 }} },
    .{ .name = "anchor/for-of-assert-optional", .source = "for (a?.b as any of [2]) {}\n", .expect = &.{.{ .start = 5, .end = 16 }} },
    .{ .name = "anchor/for-in-assert-optional", .source = "for (a?.b as any in {}) {}\n", .expect = &.{.{ .start = 5, .end = 16 }} },
    .{ .name = "anchor/for-of-nonnull-optional", .source = "for (a?.b! of [2]) {}\n", .expect = &.{.{ .start = 5, .end = 10 }} },
    .{ .name = "anchor/for-of-paren-assert-optional", .source = "for ((a?.b as any) of [2]) {}\n", .expect = &.{.{ .start = 5, .end = 18 }} },
    .{ .name = "anchor/assign-paren-number", .source = "declare let v: any;\n(1) = v;\n", .expect = &.{.{ .start = 20, .end = 23 }} },
    .{ .name = "anchor/for-of-plain", .source = "let x;\nfor (x of [2]) {}\n", .expect = &.{} },
    .{ .name = "anchor/for-of-this", .source = "for (this of [2]) {}\n", .expect = &.{.{ .start = 5, .end = 9 }} },
    .{ .name = "anchor/rest-array-assign", .source = "let a, b, c;\n[a, ...b, c] = [];\n", .expect = &.{.{ .start = 17, .end = 21 }} },
    .{ .name = "anchor/rest-array-binding-for-of", .source = "for (const [a, ...b, c] of [[]]) {}\n", .expect = &.{.{ .start = 15, .end = 19 }} },
    .{ .name = "anchor/rest-array-binding", .source = "const [a, ...b, c] = [];\n", .expect = &.{.{ .start = 10, .end = 14 }} },
    .{ .name = "anchor/rest-object-assign", .source = "let a, b, c;\n({a, ...b, c} = {});\n", .expect = &.{.{ .start = 18, .end = 22 }} },
    .{ .name = "anchor/rest-object-binding", .source = "const {a, ...b, c} = {};\n", .expect = &.{.{ .start = 10, .end = 14 }} },
    .{ .name = "anchor/tuple-0", .source = "type T = [a: string? number]\n", .expect = &.{ .{ .start = 21, .end = 27 }, .{ .start = 21, .end = 27 } } },
    .{ .name = "anchor/tuple-1", .source = "type T = [a: string? ?]\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "anchor/tuple-10", .source = "type T = [a: string? =]\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "anchor/tuple-11", .source = "type T = [a: string? |]\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "anchor/tuple-12", .source = "type T = [a: string? &]\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "anchor/tuple-13", .source = "type T = [a: string? []\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "anchor/tuple-14", .source = "type T = [a: string? (]\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "anchor/tuple-2", .source = "type T = [a: string? ,]\n", .expect = &.{.{ .start = 13, .end = 20 }} },
    .{ .name = "anchor/tuple-3", .source = "type T = [a: string? ]]\n", .expect = &.{.{ .start = 22, .end = 23 }} },
    .{ .name = "anchor/tuple-4", .source = "type T = [a: string? ;]\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "anchor/tuple-5", .source = "type T = [a: string? )]\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "anchor/tuple-6", .source = "type T = [a: string? }]\n", .expect = &.{ .{ .start = 21, .end = 22 }, .{ .start = 21, .end = 22 } } },
    .{ .name = "anchor/tuple-7", .source = "type T = [a: string? string]\n", .expect = &.{ .{ .start = 21, .end = 27 }, .{ .start = 21, .end = 27 } } },
    .{ .name = "anchor/tuple-8", .source = "type T = [a: string? ...]\n", .expect = &.{ .{ .start = 21, .end = 24 }, .{ .start = 21, .end = 24 } } },
    .{ .name = "anchor/tuple-9", .source = "type T = [a: string? =>]\n", .expect = &.{ .{ .start = 21, .end = 23 }, .{ .start = 21, .end = 23 } } },
};

/// a local declaration exported by a specifier beside a declaration
const spec_cases = [_]Case{
    .{ .name = "spec/after-class-class", .source = "class x {}\nexport class x {}\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 24, .end = 25 }, .{ .start = 24, .end = 25 }, .{ .start = 38, .end = 39 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "spec/after-class-const", .source = "class x {}\nexport const x = 1;\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 24, .end = 25 }, .{ .start = 24, .end = 25 }, .{ .start = 40, .end = 41 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "spec/after-class-enum", .source = "class x {}\nexport enum x { A }\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 23, .end = 24 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "spec/after-class-fn", .source = "class x {}\nexport function x() {}\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 27, .end = 28 }, .{ .start = 27, .end = 28 }, .{ .start = 43, .end = 44 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "spec/after-class-iface", .source = "class x {}\nexport interface x {}\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 28, .end = 29 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/after-class-let", .source = "class x {}\nexport let x;\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 22, .end = 23 }, .{ .start = 22, .end = 23 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "spec/after-class-ns", .source = "class x {}\nexport namespace x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-class-type", .source = "class x {}\nexport type x = number;\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 23, .end = 24 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "spec/after-class-var", .source = "class x {}\nexport var x;\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 22, .end = 23 }, .{ .start = 22, .end = 23 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "spec/after-const-class", .source = "const x = 1;\nexport class x {}\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 26, .end = 27 }, .{ .start = 26, .end = 27 }, .{ .start = 40, .end = 41 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "spec/after-const-const", .source = "const x = 1;\nexport const x = 1;\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 26, .end = 27 }, .{ .start = 26, .end = 27 }, .{ .start = 42, .end = 43 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/after-const-enum", .source = "const x = 1;\nexport enum x { A }\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 25, .end = 26 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/after-const-fn", .source = "const x = 1;\nexport function x() {}\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 29, .end = 30 }, .{ .start = 29, .end = 30 }, .{ .start = 45, .end = 46 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "spec/after-const-iface", .source = "const x = 1;\nexport interface x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-const-let", .source = "const x = 1;\nexport let x;\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 24, .end = 25 }, .{ .start = 24, .end = 25 }, .{ .start = 36, .end = 37 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "spec/after-const-ns", .source = "const x = 1;\nexport namespace x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-const-type", .source = "const x = 1;\nexport type x = number;\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-const-var", .source = "const x = 1;\nexport var x;\nexport { x };\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 24, .end = 25 }, .{ .start = 24, .end = 25 }, .{ .start = 36, .end = 37 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "spec/after-enum-class", .source = "enum x { A }\nexport class x {}\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 26, .end = 27 }, .{ .start = 26, .end = 27 }, .{ .start = 40, .end = 41 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "spec/after-enum-const", .source = "enum x { A }\nexport const x = 1;\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 26, .end = 27 }, .{ .start = 26, .end = 27 }, .{ .start = 42, .end = 43 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/after-enum-enum", .source = "enum x { A }\nexport enum x { A }\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 25, .end = 26 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/after-enum-fn", .source = "enum x { A }\nexport function x() {}\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 29, .end = 30 }, .{ .start = 29, .end = 30 }, .{ .start = 45, .end = 46 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "spec/after-enum-iface", .source = "enum x { A }\nexport interface x {}\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 30, .end = 31 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "spec/after-enum-let", .source = "enum x { A }\nexport let x;\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 24, .end = 25 }, .{ .start = 24, .end = 25 }, .{ .start = 36, .end = 37 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "spec/after-enum-ns", .source = "enum x { A }\nexport namespace x {}\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 30, .end = 31 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "spec/after-enum-type", .source = "enum x { A }\nexport type x = number;\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 25, .end = 26 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "spec/after-enum-var", .source = "enum x { A }\nexport var x;\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 24, .end = 25 }, .{ .start = 24, .end = 25 }, .{ .start = 36, .end = 37 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "spec/after-fn-class", .source = "function x() {}\nexport class x {}\nexport { x };\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 9, .end = 10 }, .{ .start = 29, .end = 30 }, .{ .start = 29, .end = 30 }, .{ .start = 29, .end = 30 }, .{ .start = 43, .end = 44 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "spec/after-fn-const", .source = "function x() {}\nexport const x = 1;\nexport { x };\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 29, .end = 30 }, .{ .start = 29, .end = 30 }, .{ .start = 45, .end = 46 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "spec/after-fn-enum", .source = "function x() {}\nexport enum x { A }\nexport { x };\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 28, .end = 29 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "spec/after-fn-fn", .source = "function x() {}\nexport function x() {}\nexport { x };\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 32, .end = 33 }, .{ .start = 32, .end = 33 }, .{ .start = 48, .end = 49 }, .{ .start = 48, .end = 49 } } },
    .{ .name = "spec/after-fn-iface", .source = "function x() {}\nexport interface x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-fn-let", .source = "function x() {}\nexport let x;\nexport { x };\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 27, .end = 28 }, .{ .start = 27, .end = 28 }, .{ .start = 39, .end = 40 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "spec/after-fn-ns", .source = "function x() {}\nexport namespace x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-fn-type", .source = "function x() {}\nexport type x = number;\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-fn-var", .source = "function x() {}\nexport var x;\nexport { x };\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 27, .end = 28 }, .{ .start = 27, .end = 28 }, .{ .start = 39, .end = 40 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "spec/after-iface-class", .source = "interface x {}\nexport class x {}\nexport { x };\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 28, .end = 29 }, .{ .start = 28, .end = 29 }, .{ .start = 42, .end = 43 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/after-iface-const", .source = "interface x {}\nexport const x = 1;\nexport { x };\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "spec/after-iface-enum", .source = "interface x {}\nexport enum x { A }\nexport { x };\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 27, .end = 28 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "spec/after-iface-fn", .source = "interface x {}\nexport function x() {}\nexport { x };\n", .expect = &.{ .{ .start = 31, .end = 32 }, .{ .start = 47, .end = 48 } } },
    .{ .name = "spec/after-iface-iface", .source = "interface x {}\nexport interface x {}\nexport { x };\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 32, .end = 33 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "spec/after-iface-let", .source = "interface x {}\nexport let x;\nexport { x };\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "spec/after-iface-ns", .source = "interface x {}\nexport namespace x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-iface-type", .source = "interface x {}\nexport type x = number;\nexport { x };\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 27, .end = 28 }, .{ .start = 48, .end = 49 } } },
    .{ .name = "spec/after-iface-var", .source = "interface x {}\nexport var x;\nexport { x };\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "spec/after-let-class", .source = "let x;\nexport class x {}\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 20, .end = 21 }, .{ .start = 20, .end = 21 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "spec/after-let-const", .source = "let x;\nexport const x = 1;\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 20, .end = 21 }, .{ .start = 20, .end = 21 }, .{ .start = 36, .end = 37 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "spec/after-let-enum", .source = "let x;\nexport enum x { A }\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 19, .end = 20 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "spec/after-let-fn", .source = "let x;\nexport function x() {}\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 23, .end = 24 }, .{ .start = 23, .end = 24 }, .{ .start = 39, .end = 40 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "spec/after-let-iface", .source = "let x;\nexport interface x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-let-let", .source = "let x;\nexport let x;\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 18, .end = 19 }, .{ .start = 18, .end = 19 }, .{ .start = 30, .end = 31 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "spec/after-let-ns", .source = "let x;\nexport namespace x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-let-type", .source = "let x;\nexport type x = number;\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-let-var", .source = "let x;\nexport var x;\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 18, .end = 19 }, .{ .start = 18, .end = 19 }, .{ .start = 30, .end = 31 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "spec/after-ns-class", .source = "namespace x {}\nexport class x {}\nexport { x };\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/after-ns-const", .source = "namespace x {}\nexport const x = 1;\nexport { x };\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "spec/after-ns-enum", .source = "namespace x {}\nexport enum x { A }\nexport { x };\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 27, .end = 28 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "spec/after-ns-fn", .source = "namespace x {}\nexport function x() {}\nexport { x };\n", .expect = &.{ .{ .start = 31, .end = 32 }, .{ .start = 47, .end = 48 } } },
    .{ .name = "spec/after-ns-iface", .source = "namespace x {}\nexport interface x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-ns-let", .source = "namespace x {}\nexport let x;\nexport { x };\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "spec/after-ns-ns", .source = "namespace x {}\nexport namespace x {}\nexport { x };\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 32, .end = 33 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "spec/after-ns-type", .source = "namespace x {}\nexport type x = number;\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-ns-var", .source = "namespace x {}\nexport var x;\nexport { x };\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 38, .end = 39 } } },
    .{ .name = "spec/after-type-class", .source = "type x = number;\nexport class x {}\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 30, .end = 31 }, .{ .start = 30, .end = 31 }, .{ .start = 44, .end = 45 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "spec/after-type-const", .source = "type x = number;\nexport const x = 1;\nexport { x };\n", .expect = &.{ .{ .start = 30, .end = 31 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "spec/after-type-enum", .source = "type x = number;\nexport enum x { A }\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 29, .end = 30 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "spec/after-type-fn", .source = "type x = number;\nexport function x() {}\nexport { x };\n", .expect = &.{ .{ .start = 33, .end = 34 }, .{ .start = 49, .end = 50 } } },
    .{ .name = "spec/after-type-iface", .source = "type x = number;\nexport interface x {}\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 34, .end = 35 }, .{ .start = 48, .end = 49 } } },
    .{ .name = "spec/after-type-let", .source = "type x = number;\nexport let x;\nexport { x };\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "spec/after-type-ns", .source = "type x = number;\nexport namespace x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-type-type", .source = "type x = number;\nexport type x = number;\nexport { x };\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 29, .end = 30 }, .{ .start = 50, .end = 51 } } },
    .{ .name = "spec/after-type-var", .source = "type x = number;\nexport var x;\nexport { x };\n", .expect = &.{ .{ .start = 28, .end = 29 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "spec/after-var-class", .source = "var x;\nexport class x {}\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 20, .end = 21 }, .{ .start = 20, .end = 21 }, .{ .start = 34, .end = 35 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "spec/after-var-const", .source = "var x;\nexport const x = 1;\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 20, .end = 21 }, .{ .start = 20, .end = 21 }, .{ .start = 36, .end = 37 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "spec/after-var-enum", .source = "var x;\nexport enum x { A }\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 19, .end = 20 }, .{ .start = 36, .end = 37 } } },
    .{ .name = "spec/after-var-fn", .source = "var x;\nexport function x() {}\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 23, .end = 24 }, .{ .start = 23, .end = 24 }, .{ .start = 39, .end = 40 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "spec/after-var-iface", .source = "var x;\nexport interface x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-var-let", .source = "var x;\nexport let x;\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 18, .end = 19 }, .{ .start = 18, .end = 19 }, .{ .start = 30, .end = 31 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "spec/after-var-ns", .source = "var x;\nexport namespace x {}\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-var-type", .source = "var x;\nexport type x = number;\nexport { x };\n", .expect = &.{} },
    .{ .name = "spec/after-var-var", .source = "var x;\nexport var x;\nexport { x };\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 18, .end = 19 }, .{ .start = 18, .end = 19 }, .{ .start = 30, .end = 31 }, .{ .start = 30, .end = 31 } } },
    .{ .name = "spec/between-class-class", .source = "class x {}\nexport { x };\nexport class x {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 38, .end = 39 }, .{ .start = 20, .end = 21 }, .{ .start = 38, .end = 39 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "spec/between-class-const", .source = "class x {}\nexport { x };\nexport const x = 1;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 38, .end = 39 }, .{ .start = 20, .end = 21 }, .{ .start = 38, .end = 39 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "spec/between-class-enum", .source = "class x {}\nexport { x };\nexport enum x { A }\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 37, .end = 38 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "spec/between-class-fn", .source = "class x {}\nexport { x };\nexport function x() {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 20, .end = 21 }, .{ .start = 41, .end = 42 }, .{ .start = 20, .end = 21 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "spec/between-class-iface", .source = "class x {}\nexport { x };\nexport interface x {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 20, .end = 21 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/between-class-let", .source = "class x {}\nexport { x };\nexport let x;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 36, .end = 37 }, .{ .start = 20, .end = 21 }, .{ .start = 36, .end = 37 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "spec/between-class-ns", .source = "class x {}\nexport { x };\nexport namespace x {}\n", .expect = &.{} },
    .{ .name = "spec/between-class-type", .source = "class x {}\nexport { x };\nexport type x = number;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 37, .end = 38 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "spec/between-class-var", .source = "class x {}\nexport { x };\nexport var x;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 36, .end = 37 }, .{ .start = 20, .end = 21 }, .{ .start = 36, .end = 37 }, .{ .start = 20, .end = 21 } } },
    .{ .name = "spec/between-const-class", .source = "const x = 1;\nexport { x };\nexport class x {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 40, .end = 41 }, .{ .start = 22, .end = 23 }, .{ .start = 40, .end = 41 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-const-const", .source = "const x = 1;\nexport { x };\nexport const x = 1;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 40, .end = 41 }, .{ .start = 22, .end = 23 }, .{ .start = 40, .end = 41 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-const-enum", .source = "const x = 1;\nexport { x };\nexport enum x { A }\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 39, .end = 40 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-const-fn", .source = "const x = 1;\nexport { x };\nexport function x() {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 43, .end = 44 }, .{ .start = 22, .end = 23 }, .{ .start = 43, .end = 44 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-const-iface", .source = "const x = 1;\nexport { x };\nexport interface x {}\n", .expect = &.{} },
    .{ .name = "spec/between-const-let", .source = "const x = 1;\nexport { x };\nexport let x;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 38, .end = 39 }, .{ .start = 22, .end = 23 }, .{ .start = 38, .end = 39 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-const-ns", .source = "const x = 1;\nexport { x };\nexport namespace x {}\n", .expect = &.{} },
    .{ .name = "spec/between-const-type", .source = "const x = 1;\nexport { x };\nexport type x = number;\n", .expect = &.{} },
    .{ .name = "spec/between-const-var", .source = "const x = 1;\nexport { x };\nexport var x;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 38, .end = 39 }, .{ .start = 22, .end = 23 }, .{ .start = 38, .end = 39 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-enum-class", .source = "enum x { A }\nexport { x };\nexport class x {}\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 40, .end = 41 }, .{ .start = 22, .end = 23 }, .{ .start = 40, .end = 41 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-enum-const", .source = "enum x { A }\nexport { x };\nexport const x = 1;\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 40, .end = 41 }, .{ .start = 22, .end = 23 }, .{ .start = 40, .end = 41 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-enum-enum", .source = "enum x { A }\nexport { x };\nexport enum x { A }\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 22, .end = 23 }, .{ .start = 39, .end = 40 } } },
    .{ .name = "spec/between-enum-fn", .source = "enum x { A }\nexport { x };\nexport function x() {}\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 43, .end = 44 }, .{ .start = 22, .end = 23 }, .{ .start = 43, .end = 44 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-enum-iface", .source = "enum x { A }\nexport { x };\nexport interface x {}\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 44, .end = 45 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-enum-let", .source = "enum x { A }\nexport { x };\nexport let x;\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 38, .end = 39 }, .{ .start = 22, .end = 23 }, .{ .start = 38, .end = 39 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-enum-ns", .source = "enum x { A }\nexport { x };\nexport namespace x {}\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 22, .end = 23 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "spec/between-enum-type", .source = "enum x { A }\nexport { x };\nexport type x = number;\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 39, .end = 40 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-enum-var", .source = "enum x { A }\nexport { x };\nexport var x;\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 38, .end = 39 }, .{ .start = 22, .end = 23 }, .{ .start = 38, .end = 39 }, .{ .start = 22, .end = 23 } } },
    .{ .name = "spec/between-fn-class", .source = "function x() {}\nexport { x };\nexport class x {}\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 9, .end = 10 }, .{ .start = 43, .end = 44 }, .{ .start = 25, .end = 26 }, .{ .start = 43, .end = 44 }, .{ .start = 25, .end = 26 }, .{ .start = 43, .end = 44 } } },
    .{ .name = "spec/between-fn-const", .source = "function x() {}\nexport { x };\nexport const x = 1;\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 43, .end = 44 }, .{ .start = 25, .end = 26 }, .{ .start = 43, .end = 44 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "spec/between-fn-enum", .source = "function x() {}\nexport { x };\nexport enum x { A }\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 42, .end = 43 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "spec/between-fn-fn", .source = "function x() {}\nexport { x };\nexport function x() {}\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 46, .end = 47 }, .{ .start = 25, .end = 26 }, .{ .start = 46, .end = 47 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "spec/between-fn-iface", .source = "function x() {}\nexport { x };\nexport interface x {}\n", .expect = &.{} },
    .{ .name = "spec/between-fn-let", .source = "function x() {}\nexport { x };\nexport let x;\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 41, .end = 42 }, .{ .start = 25, .end = 26 }, .{ .start = 41, .end = 42 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "spec/between-fn-ns", .source = "function x() {}\nexport { x };\nexport namespace x {}\n", .expect = &.{} },
    .{ .name = "spec/between-fn-type", .source = "function x() {}\nexport { x };\nexport type x = number;\n", .expect = &.{} },
    .{ .name = "spec/between-fn-var", .source = "function x() {}\nexport { x };\nexport var x;\n", .expect = &.{ .{ .start = 9, .end = 10 }, .{ .start = 41, .end = 42 }, .{ .start = 25, .end = 26 }, .{ .start = 41, .end = 42 }, .{ .start = 25, .end = 26 } } },
    .{ .name = "spec/between-iface-class", .source = "interface x {}\nexport { x };\nexport class x {}\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 24, .end = 25 }, .{ .start = 42, .end = 43 }, .{ .start = 24, .end = 25 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/between-iface-const", .source = "interface x {}\nexport { x };\nexport const x = 1;\n", .expect = &.{ .{ .start = 24, .end = 25 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/between-iface-enum", .source = "interface x {}\nexport { x };\nexport enum x { A }\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 41, .end = 42 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "spec/between-iface-fn", .source = "interface x {}\nexport { x };\nexport function x() {}\n", .expect = &.{ .{ .start = 24, .end = 25 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "spec/between-iface-iface", .source = "interface x {}\nexport { x };\nexport interface x {}\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 24, .end = 25 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "spec/between-iface-let", .source = "interface x {}\nexport { x };\nexport let x;\n", .expect = &.{ .{ .start = 24, .end = 25 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "spec/between-iface-ns", .source = "interface x {}\nexport { x };\nexport namespace x {}\n", .expect = &.{} },
    .{ .name = "spec/between-iface-type", .source = "interface x {}\nexport { x };\nexport type x = number;\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 41, .end = 42 }, .{ .start = 24, .end = 25 } } },
    .{ .name = "spec/between-iface-var", .source = "interface x {}\nexport { x };\nexport var x;\n", .expect = &.{ .{ .start = 24, .end = 25 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "spec/between-let-class", .source = "let x;\nexport { x };\nexport class x {}\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 34, .end = 35 }, .{ .start = 16, .end = 17 }, .{ .start = 34, .end = 35 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "spec/between-let-const", .source = "let x;\nexport { x };\nexport const x = 1;\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 34, .end = 35 }, .{ .start = 16, .end = 17 }, .{ .start = 34, .end = 35 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "spec/between-let-enum", .source = "let x;\nexport { x };\nexport enum x { A }\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 33, .end = 34 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "spec/between-let-fn", .source = "let x;\nexport { x };\nexport function x() {}\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 37, .end = 38 }, .{ .start = 16, .end = 17 }, .{ .start = 37, .end = 38 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "spec/between-let-iface", .source = "let x;\nexport { x };\nexport interface x {}\n", .expect = &.{} },
    .{ .name = "spec/between-let-let", .source = "let x;\nexport { x };\nexport let x;\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 32, .end = 33 }, .{ .start = 16, .end = 17 }, .{ .start = 32, .end = 33 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "spec/between-let-ns", .source = "let x;\nexport { x };\nexport namespace x {}\n", .expect = &.{} },
    .{ .name = "spec/between-let-type", .source = "let x;\nexport { x };\nexport type x = number;\n", .expect = &.{} },
    .{ .name = "spec/between-let-var", .source = "let x;\nexport { x };\nexport var x;\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 32, .end = 33 }, .{ .start = 16, .end = 17 }, .{ .start = 32, .end = 33 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "spec/between-ns-class", .source = "namespace x {}\nexport { x };\nexport class x {}\n", .expect = &.{ .{ .start = 24, .end = 25 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/between-ns-const", .source = "namespace x {}\nexport { x };\nexport const x = 1;\n", .expect = &.{ .{ .start = 24, .end = 25 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/between-ns-enum", .source = "namespace x {}\nexport { x };\nexport enum x { A }\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 24, .end = 25 }, .{ .start = 41, .end = 42 } } },
    .{ .name = "spec/between-ns-fn", .source = "namespace x {}\nexport { x };\nexport function x() {}\n", .expect = &.{ .{ .start = 24, .end = 25 }, .{ .start = 45, .end = 46 } } },
    .{ .name = "spec/between-ns-iface", .source = "namespace x {}\nexport { x };\nexport interface x {}\n", .expect = &.{} },
    .{ .name = "spec/between-ns-let", .source = "namespace x {}\nexport { x };\nexport let x;\n", .expect = &.{ .{ .start = 24, .end = 25 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "spec/between-ns-ns", .source = "namespace x {}\nexport { x };\nexport namespace x {}\n", .expect = &.{ .{ .start = 10, .end = 11 }, .{ .start = 24, .end = 25 }, .{ .start = 46, .end = 47 } } },
    .{ .name = "spec/between-ns-type", .source = "namespace x {}\nexport { x };\nexport type x = number;\n", .expect = &.{} },
    .{ .name = "spec/between-ns-var", .source = "namespace x {}\nexport { x };\nexport var x;\n", .expect = &.{ .{ .start = 24, .end = 25 }, .{ .start = 40, .end = 41 } } },
    .{ .name = "spec/between-type-class", .source = "type x = number;\nexport { x };\nexport class x {}\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 44, .end = 45 }, .{ .start = 26, .end = 27 }, .{ .start = 44, .end = 45 }, .{ .start = 26, .end = 27 } } },
    .{ .name = "spec/between-type-const", .source = "type x = number;\nexport { x };\nexport const x = 1;\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 44, .end = 45 } } },
    .{ .name = "spec/between-type-enum", .source = "type x = number;\nexport { x };\nexport enum x { A }\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 43, .end = 44 }, .{ .start = 26, .end = 27 } } },
    .{ .name = "spec/between-type-fn", .source = "type x = number;\nexport { x };\nexport function x() {}\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 47, .end = 48 } } },
    .{ .name = "spec/between-type-iface", .source = "type x = number;\nexport { x };\nexport interface x {}\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 48, .end = 49 }, .{ .start = 26, .end = 27 } } },
    .{ .name = "spec/between-type-let", .source = "type x = number;\nexport { x };\nexport let x;\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/between-type-ns", .source = "type x = number;\nexport { x };\nexport namespace x {}\n", .expect = &.{} },
    .{ .name = "spec/between-type-type", .source = "type x = number;\nexport { x };\nexport type x = number;\n", .expect = &.{ .{ .start = 5, .end = 6 }, .{ .start = 43, .end = 44 }, .{ .start = 26, .end = 27 } } },
    .{ .name = "spec/between-type-var", .source = "type x = number;\nexport { x };\nexport var x;\n", .expect = &.{ .{ .start = 26, .end = 27 }, .{ .start = 42, .end = 43 } } },
    .{ .name = "spec/between-var-class", .source = "var x;\nexport { x };\nexport class x {}\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 34, .end = 35 }, .{ .start = 16, .end = 17 }, .{ .start = 34, .end = 35 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "spec/between-var-const", .source = "var x;\nexport { x };\nexport const x = 1;\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 34, .end = 35 }, .{ .start = 16, .end = 17 }, .{ .start = 34, .end = 35 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "spec/between-var-enum", .source = "var x;\nexport { x };\nexport enum x { A }\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 33, .end = 34 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "spec/between-var-fn", .source = "var x;\nexport { x };\nexport function x() {}\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 37, .end = 38 }, .{ .start = 16, .end = 17 }, .{ .start = 37, .end = 38 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "spec/between-var-iface", .source = "var x;\nexport { x };\nexport interface x {}\n", .expect = &.{} },
    .{ .name = "spec/between-var-let", .source = "var x;\nexport { x };\nexport let x;\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 32, .end = 33 }, .{ .start = 16, .end = 17 }, .{ .start = 32, .end = 33 }, .{ .start = 16, .end = 17 } } },
    .{ .name = "spec/between-var-ns", .source = "var x;\nexport { x };\nexport namespace x {}\n", .expect = &.{} },
    .{ .name = "spec/between-var-type", .source = "var x;\nexport { x };\nexport type x = number;\n", .expect = &.{} },
    .{ .name = "spec/between-var-var", .source = "var x;\nexport { x };\nexport var x;\n", .expect = &.{ .{ .start = 4, .end = 5 }, .{ .start = 16, .end = 17 }, .{ .start = 32, .end = 33 }, .{ .start = 16, .end = 17 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "spec/only-class", .source = "export class x {}\nexport { x };\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 27, .end = 28 }, .{ .start = 27, .end = 28 } } },
    .{ .name = "spec/only-const", .source = "export const x = 1;\nexport { x };\n", .expect = &.{ .{ .start = 13, .end = 14 }, .{ .start = 29, .end = 30 }, .{ .start = 29, .end = 30 } } },
    .{ .name = "spec/only-enum", .source = "export enum x { A }\nexport { x };\n", .expect = &.{.{ .start = 29, .end = 30 }} },
    .{ .name = "spec/only-fn", .source = "export function x() {}\nexport { x };\n", .expect = &.{ .{ .start = 16, .end = 17 }, .{ .start = 32, .end = 33 }, .{ .start = 32, .end = 33 } } },
    .{ .name = "spec/only-iface", .source = "export interface x {}\nexport { x };\n", .expect = &.{.{ .start = 31, .end = 32 }} },
    .{ .name = "spec/only-let", .source = "export let x;\nexport { x };\n", .expect = &.{ .{ .start = 11, .end = 12 }, .{ .start = 23, .end = 24 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "spec/only-ns", .source = "export namespace x {}\nexport { x };\n", .expect = &.{.{ .start = 31, .end = 32 }} },
    .{ .name = "spec/only-type", .source = "export type x = number;\nexport { x };\n", .expect = &.{.{ .start = 33, .end = 34 }} },
    .{ .name = "spec/only-var", .source = "export var x;\nexport { x };\n", .expect = &.{ .{ .start = 11, .end = 12 }, .{ .start = 23, .end = 24 }, .{ .start = 23, .end = 24 } } },
    .{ .name = "spec/twice-class", .source = "class x {}\nexport { x };\nexport { x };\nexport class x {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 20, .end = 21 }, .{ .start = 52, .end = 53 }, .{ .start = 20, .end = 21 }, .{ .start = 52, .end = 53 }, .{ .start = 20, .end = 21 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "spec/twice-const", .source = "class x {}\nexport { x };\nexport { x };\nexport const x = 1;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 20, .end = 21 }, .{ .start = 52, .end = 53 }, .{ .start = 20, .end = 21 }, .{ .start = 52, .end = 53 }, .{ .start = 20, .end = 21 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "spec/twice-enum", .source = "class x {}\nexport { x };\nexport { x };\nexport enum x { A }\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 20, .end = 21 }, .{ .start = 51, .end = 52 }, .{ .start = 20, .end = 21 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "spec/twice-fn", .source = "class x {}\nexport { x };\nexport { x };\nexport function x() {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 20, .end = 21 }, .{ .start = 20, .end = 21 }, .{ .start = 55, .end = 56 }, .{ .start = 20, .end = 21 }, .{ .start = 34, .end = 35 }, .{ .start = 55, .end = 56 }, .{ .start = 55, .end = 56 } } },
    .{ .name = "spec/twice-iface", .source = "class x {}\nexport { x };\nexport { x };\nexport interface x {}\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 20, .end = 21 }, .{ .start = 20, .end = 21 }, .{ .start = 34, .end = 35 }, .{ .start = 56, .end = 57 } } },
    .{ .name = "spec/twice-let", .source = "class x {}\nexport { x };\nexport { x };\nexport let x;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 20, .end = 21 }, .{ .start = 50, .end = 51 }, .{ .start = 20, .end = 21 }, .{ .start = 50, .end = 51 }, .{ .start = 20, .end = 21 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "spec/twice-ns", .source = "class x {}\nexport { x };\nexport { x };\nexport namespace x {}\n", .expect = &.{ .{ .start = 20, .end = 21 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "spec/twice-type", .source = "class x {}\nexport { x };\nexport { x };\nexport type x = number;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 20, .end = 21 }, .{ .start = 51, .end = 52 }, .{ .start = 20, .end = 21 }, .{ .start = 34, .end = 35 } } },
    .{ .name = "spec/twice-var", .source = "class x {}\nexport { x };\nexport { x };\nexport var x;\n", .expect = &.{ .{ .start = 6, .end = 7 }, .{ .start = 20, .end = 21 }, .{ .start = 50, .end = 51 }, .{ .start = 20, .end = 21 }, .{ .start = 50, .end = 51 }, .{ .start = 20, .end = 21 }, .{ .start = 34, .end = 35 } } },
};

test "the declaration matrix reports the expected diagnostics" {
    for (decl_cases) |entry| try expectDiagnostics(entry.name, entry.source, entry.expect);
}

test "the default export matrix reports the expected diagnostics" {
    for (default_cases) |entry| try expectDiagnostics(entry.name, entry.source, entry.expect);
}

test "the object rest matrix reports the expected diagnostics" {
    for (rest_cases) |entry| try expectDiagnostics(entry.name, entry.source, entry.expect);
}

test "the anchor shapes report the expected diagnostics" {
    for (anchor_cases) |entry| try expectDiagnostics(entry.name, entry.source, entry.expect);
}

test "the specifier matrix reports the expected diagnostics" {
    for (spec_cases) |entry| try expectDiagnostics(entry.name, entry.source, entry.expect);
}

/// One diagnostic of a coded case: its tsc code, byte offsets, and message.
const CodedDiag = struct { code: u16, start: u32, end: u32, message: []const u8 };

/// A case whose diagnostics carry a tsc code, which the span-only matrices above cannot pin.
const CodedCase = struct {
    name: []const u8,
    source: []const u8,
    lang: ast.Lang = .ts,
    module: bool = false,
    expect: []const CodedDiag,
};

const duplicate = "Duplicate identifier";

/// The rules `semantic/ts_rules.zig` adds for the declarations tsc merges into one symbol, for
/// `var` names a static block hoists, and for exported names two declarations share.
const coded_cases = [_]CodedCase{
    .{
        .name = "clodule/static-member",
        .source = "class C { static x = 1; }\nnamespace C { export var x = 2; }\n",
        .expect = &.{
            .{ .code = 2300, .start = 17, .end = 18, .message = duplicate ++ " 'x'." },
            .{ .code = 2300, .start = 51, .end = 52, .message = duplicate ++ " 'x'." },
        },
    },
    .{
        .name = "clodule/three-declarations",
        .source = "class C { static x = 1; }\nnamespace C { export var x = 2; }\nnamespace C { export var x = 3; }\n",
        .expect = &.{
            .{ .code = 2300, .start = 17, .end = 18, .message = duplicate ++ " 'x'." },
            .{ .code = 2300, .start = 51, .end = 52, .message = duplicate ++ " 'x'." },
            .{ .code = 2300, .start = 85, .end = 86, .message = duplicate ++ " 'x'." },
        },
    },
    .{
        // The built-in `prototype` has no source declaration, so only the namespace reports.
        .name = "clodule/built-in-prototype",
        .source = "class C {}\nnamespace C { export var prototype = 1; }\n",
        .expect = &.{
            .{
                .code = 2300,
                .start = 36,
                .end = 45,
                .message = duplicate ++ " 'prototype'.",
            },
        },
    },
    .{
        .name = "clodule/namespace-before-class",
        .source = "namespace C { export var x = 2; }\nclass C { static x = 1; }\n",
        .expect = &.{
            .{
                .code = 2434,
                .start = 10,
                .end = 11,
                .message = "A namespace declaration cannot be located prior to a class or" ++
                    " function with which it is merged.",
            },
            .{ .code = 2300, .start = 25, .end = 26, .message = duplicate ++ " 'x'." },
            .{ .code = 2300, .start = 51, .end = 52, .message = duplicate ++ " 'x'." },
        },
    },
    .{
        // An empty namespace is not instantiated, so tsc reports neither 2434 nor a member clash.
        .name = "clodule/empty-namespace-is-silent",
        .source = "namespace C {}\nclass C {}\n",
        .expect = &.{},
    },
    .{
        .name = "endule/member-and-export",
        .source = "enum E { x = 1 }\nnamespace E { export var x = 2; }\n",
        .expect = &.{
            .{ .code = 2300, .start = 9, .end = 10, .message = duplicate ++ " 'x'." },
            .{ .code = 2300, .start = 42, .end = 43, .message = duplicate ++ " 'x'." },
        },
    },
    .{
        // An enum member occupies the value and the type space, so an exported type clashes too.
        .name = "endule/member-and-exported-type",
        .source = "enum E { x = 1 }\nnamespace E { export type x = number; }\n",
        .expect = &.{
            .{ .code = 2300, .start = 9, .end = 10, .message = duplicate ++ " 'x'." },
            .{ .code = 2300, .start = 43, .end = 44, .message = duplicate ++ " 'x'." },
        },
    },
    .{
        // Instance members, type-only members, private names, fundles and namespace pairs merge.
        .name = "merge/legal-shapes-stay-silent",
        .source = "class C { x = 1; }\nnamespace C { export var x = 2; }\n" ++
            "class D { static y = 1; }\nnamespace D { export type y = number; }\n" ++
            "class E { static #z = 1; }\nnamespace E { export var z = 2; }\n" ++
            "function f() {}\nnamespace f { export var x = 1; export var prototype = 2; }\n" ++
            "namespace A { export var x = 1; }\nnamespace A { export var x = 2; }\n",
        .expect = &.{},
    },
    .{
        // A function body is a resolution root: TS2451 on both sides, no TS2481.
        .name = "hoisting-var/function-body-is-silent",
        .source = "function f() { let x; var x; }\n",
        .expect = &.{
            .{ .code = 2451, .start = 19, .end = 20, .message = "Cannot redeclare block-scoped variable 'x'." },
            .{ .code = 2451, .start = 26, .end = 27, .message = "Cannot redeclare block-scoped variable 'x'." },
        },
    },
    .{
        .name = "hoisting-var/static-block",
        .source = "class C { static { let x; var x; } }\n",
        .expect = &.{
            .{ .code = 2451, .start = 23, .end = 24, .message = "Cannot redeclare block-scoped variable 'x'." },
            .{ .code = 2451, .start = 30, .end = 31, .message = "Cannot redeclare block-scoped variable 'x'." },
            .{
                .code = 2481,
                .start = 30,
                .end = 31,
                .message = "Cannot initialize outer scoped variable 'x' in the same scope as" ++
                    " block scoped declaration 'x'.",
            },
        },
    },
    .{
        .name = "hoisting-var/static-block-nested-block",
        .source = "class C { static { let x; { var x; } } }\n",
        .expect = &.{
            .{ .code = 2451, .start = 23, .end = 24, .message = "Cannot redeclare block-scoped variable 'x'." },
            .{ .code = 2451, .start = 32, .end = 33, .message = "Cannot redeclare block-scoped variable 'x'." },
            .{
                .code = 2481,
                .start = 32,
                .end = 33,
                .message = "Cannot initialize outer scoped variable 'x' in the same scope as" ++
                    " block scoped declaration 'x'.",
            },
        },
    },
    .{
        .name = "exported-variable/specifier",
        .source = "export var x = 1;\nexport { x };\n",
        .module = true,
        .expect = &.{
            .{ .code = 2323, .start = 11, .end = 12, .message = "Cannot redeclare exported variable 'x'." },
            .{ .code = 2323, .start = 27, .end = 28, .message = "Cannot redeclare exported variable 'x'." },
            .{
                .code = 2484,
                .start = 27,
                .end = 28,
                .message = "Export declaration conflicts with exported declaration of 'x'.",
            },
        },
    },
    .{
        .name = "exported-variable/two-declarators",
        .source = "export var x = 1, x = 2;\n",
        .module = true,
        .expect = &.{
            .{ .code = 2323, .start = 11, .end = 12, .message = "Cannot redeclare exported variable 'x'." },
            .{ .code = 2323, .start = 18, .end = 19, .message = "Cannot redeclare exported variable 'x'." },
        },
    },
    .{
        // An interface counts for neither the declaration count nor 2323.
        .name = "exported-variable/interface-and-specifier",
        .source = "export interface I {}\nexport { I };\n",
        .module = true,
        .expect = &.{
            .{
                .code = 2484,
                .start = 31,
                .end = 32,
                .message = "Export declaration conflicts with exported declaration of 'I'.",
            },
        },
    },
};

const optional_write = "The left-hand side of an assignment expression may not be an" ++
    " optional property access.";

const optional_update = "The operand of an increment or decrement operator may not be an" ++
    " optional property access.";
const update_operand = "The operand of an increment or decrement operator must be a" ++
    " variable or a property access.";

const optional_for_in = "The left-hand side of a 'for...in' statement may not be an" ++
    " optional property access.";
const for_in_destructuring =
    "The left-hand side of a 'for...in' statement cannot be a destructuring pattern.";
const for_in_type_annotation =
    "The left-hand side of a 'for...in' statement cannot use a type annotation.";
const for_of_type_annotation =
    "The left-hand side of a 'for...of' statement cannot use a type annotation.";
const optional_for_of = "The left-hand side of a 'for...of' statement may not be an" ++
    " optional property access.";

const optional_binding_write = "Optional chaining is not allowed in binding patterns";
const ambient_implementation = "An implementation cannot be declared in ambient contexts.";
const non_ts_declare = "The 'declare' modifier can only be used in TypeScript files.";
const only_assign_default = "Only '=' can assign a default value in a destructuring pattern";
const binding_only_identifier =
    "Binding patterns can only contain identifiers and nested patterns";

const default_export = "A default export must be at the top level of a file or module" ++
    " declaration.";

const with_not_supported =
    "The 'with' statement is not supported. All symbols in a 'with' block will have type 'any'.";
const with_strict = "'with' statements are not allowed in strict mode.";

const ambient_statement = "Statements are not allowed in ambient contexts.";
const dts_declaration = "Top-level declarations in .d.ts files must start with either a" ++
    " 'declare' or 'export' modifier.";

const computed_name = "Expected ']' to close the computed property name, but found ':'";
const index_signature_modifiers = "Index signatures only accept 'readonly', 'static', and" ++
    " accessibility modifiers";
const index_signature_decorator = "Decorators cannot be applied to index signatures";
const for_head_comma = "',' expected.";
const extends_clause_seen = "'extends' clause already seen.";
const extends_after_implements = "'extends' clause must precede 'implements' clause.";
const single_super_class = "Classes can only extend a single class.";
const only_implement = "A class can only implement an identifier/qualified-name with optional" ++
    " type arguments.";
const only_extend = "An interface can only extend an identifier/qualified-name with optional" ++
    " type arguments.";
const implements_only_in_ts = "'implements' clauses can only be used in TypeScript files.";
const default_export_in_namespace =
    "A default export can only be used in an ECMAScript-style module.";
const export_declaration_placement =
    "An export declaration can only be used at the top level of a namespace or module.";
const decorators_here = "Decorators are not valid here.";
const export_in_namespace = "Export declarations are not permitted in a namespace.";
const trailing_comma_not_allowed = "Trailing comma not allowed.";
const class_body_expected = "Expected '{' to start the class body, but found end of file";
const parameter_expected = "Expected an identifier or a destructuring pattern, but found ';'";
const definite_with_initializer = "Declarations with initializers cannot also have definite" ++
    " assignment assertions.";
const loop_initializer_expected = "Expected ';' after the loop initializer, but found '!'";

const import_property = "'foo' is not a valid meta-property for keyword 'import'";
const export_assignment_modifiers = "An export assignment cannot have modifiers.";
const export_assignment_expression = "The expression of an export assignment must be an" ++
    " identifier or qualified name in an ambient context.";
const new_property = "'foo' is not a valid meta-property for keyword 'new'";
const outside_property = "'outside' is not a valid meta-property for keyword 'import'";
const bogus_property = "'bogus' is not a valid meta-property for keyword 'import'";
const new_target_placement = "'new.target' is only allowed in functions, class field" ++
    " initializers, and static blocks";

/// The statement and assignment rules the parser itself reports, with the tsc code of
/// the rule and the anchor tsc gives it. Every negative is its positive with only the
/// deciding input changed, so a silent result still proves the gate ran: the same
/// source shape reports in the positive of the same group.
const parser_code_cases = [_]CodedCase{
    // ---- TS1036：ambient 语境里的语句 ----
    .{
        .name = "ts1036/ambient-module",
        .source = "declare module \"m\" {\n  statement;\n}\n",
        .expect = &.{.{ .code = 1036, .start = 23, .end = 32, .message = ambient_statement }},
    },
    .{
        .name = "ts1036/declaration-file",
        .source = "declare const a: number;\nstatement;\n",
        .lang = .dts,
        .module = true,
        .expect = &.{.{ .code = 1036, .start = 25, .end = 34, .message = ambient_statement }},
    },
    .{
        // 反面：同一 ambient 语境里声明了名字的语句不报 1036；同一条语句上的 TS1254
        // 证明 ambient 确实为真，闸门不是没跑到
        .name = "ts1036/declaration-stays-silent",
        .source = "declare module \"m\" {\n  const x = foo();\n}\n",
        .expect = &.{.{
            .code = 1254,
            .start = 33,
            .end = 38,
            .message = "A 'const' initializer in an ambient context must be a string or" ++
                " numeric literal or literal enum reference.",
        }},
    },
    .{
        // 反面：重复的 declare 由 TS1038 接手，1036 不跟着报
        .name = "ts1036/declare-in-ambient",
        .source = "declare module \"m\" {\n  declare const x: number;\n}\n",
        .expect = &.{.{
            .code = 1038,
            .start = 23,
            .end = 30,
            .message = "A 'declare' modifier cannot be used in an already ambient context.",
        }},
    },
    .{
        .name = "ts1036/non-ambient",
        .source = "statement;\n",
        .expect = &.{},
    },

    // ---- TS1046：.d.ts 顶层声明的前缀 ----
    .{
        .name = "ts1046/const",
        .source = "const x = 1;\n",
        .lang = .dts,
        .module = true,
        .expect = &.{.{ .code = 1046, .start = 0, .end = 5, .message = dts_declaration }},
    },
    .{
        .name = "ts1046/function",
        .source = "function f(): void {}\n",
        .lang = .dts,
        .module = true,
        .expect = &.{
            .{
                .code = 1183,
                .start = 19,
                .end = 20,
                .message = "An implementation cannot be declared in ambient contexts.",
            },
            .{ .code = 1046, .start = 0, .end = 8, .message = dts_declaration },
        },
    },
    .{
        // 反面：带 declare 就满足规则；函数体的 TS1183 证明文件确实是 ambient 的 .d.ts
        .name = "ts1046/declared-class",
        .source = "declare class C { m() {} }\n",
        .lang = .dts,
        .module = true,
        .expect = &.{.{
            .code = 1183,
            .start = 22,
            .end = 23,
            .message = "An implementation cannot be declared in ambient contexts.",
        }},
    },
    .{
        .name = "ts1046/exported",
        .source = "export const x = 1;\n",
        .lang = .dts,
        .module = true,
        .expect = &.{},
    },
    .{
        .name = "ts1046/interface",
        .source = "interface I {}\n",
        .lang = .dts,
        .module = true,
        .expect = &.{},
    },
    .{
        // 反面：.ts 里同一个声明不报；文件语言就是那个判定输入
        .name = "ts1046/typescript-file",
        .source = "const x = 1;\n",
        .expect = &.{},
    },
    .{
        // 反面：.d.ts 里的嵌套 block 不是顶层；同一 block 上的 TS1036 证明 .d.ts 的
        // 顶层位置检查跑到了，只是这条语句不算顶层声明
        .name = "ts1046/nested-block",
        .source = "if (true) {\n  const x = 1;\n}\n",
        .lang = .dts,
        .module = true,
        .expect = &.{.{ .code = 1036, .start = 0, .end = 2, .message = ambient_statement }},
    },

    // ---- TS2668：ambient module / global 上的 export ----
    .{
        .name = "ts2668/module",
        .source = "export declare module \"m\" { }\n",
        .module = true,
        .expect = &.{.{
            .code = 2668,
            .start = 0,
            .end = 6,
            .message = "'export' modifier cannot be applied to ambient modules and module" ++
                " augmentations since they are always visible.",
        }},
    },
    .{
        .name = "ts2668/global",
        .source = "export {};\nexport declare global {\n  interface Window { x: number }\n}\n",
        .module = true,
        .expect = &.{.{
            .code = 2668,
            .start = 11,
            .end = 17,
            .message = "'export' modifier cannot be applied to ambient modules and module" ++
                " augmentations since they are always visible.",
        }},
    },
    .{
        .name = "ts2668/declaration-file",
        .source = "export declare module \"m\" { }\n",
        .lang = .dts,
        .module = true,
        .expect = &.{.{
            .code = 2668,
            .start = 0,
            .end = 6,
            .message = "'export' modifier cannot be applied to ambient modules and module" ++
                " augmentations since they are always visible.",
        }},
    },
    .{
        // 反面：namespace 上的 export 合法，同一个 export 修饰符不报 2668
        .name = "ts2668/namespace-stays-silent",
        .source = "export declare namespace N { }\n",
        .module = true,
        .expect = &.{},
    },
    .{
        // 反面：export 在 ambient 模块的 block 里是成员，不是包住模块声明
        .name = "ts2668/module-block-export",
        .source = "declare module \"m\" {\n  export const x: number;\n}\n",
        .expect = &.{},
    },

    // ---- TS2670：global augmentation 缺 declare ----
    .{
        .name = "ts2670/module-top-level",
        .source = "export {};\nglobal {\n  interface Window { x: number }\n}\n",
        .module = true,
        .expect = &.{.{
            .code = 2670,
            .start = 11,
            .end = 17,
            .message = "Augmentations for the global scope should have 'declare' modifier" ++
                " unless they appear in already ambient context.",
        }},
    },
    .{
        // 模块 block 里的 global 由 block 自己的检查报，同一文案同一个码
        .name = "ts2670/module-block",
        .source = "export {};\nnamespace N {\n  global {\n    interface Window { x: number }\n  }\n}\n",
        .module = true,
        .expect = &.{
            .{
                .code = 2669,
                .start = 27,
                .end = 33,
                .message = "Augmentations for the global scope can only be directly nested in" ++
                    " external modules or ambient module declarations.",
            },
            .{
                .code = 2670,
                .start = 27,
                .end = 33,
                .message = "Augmentations for the global scope should have 'declare' modifier" ++
                    " unless they appear in already ambient context.",
            },
        },
    },
    .{
        .name = "ts2670/declared-global",
        .source = "export {};\ndeclare global {\n  interface Window { x: number }\n}\n",
        .module = true,
        .expect = &.{},
    },
    .{
        // 反面：已 ambient 的 namespace 里不报 2670；同一 global 上的 TS2669 证明
        // block 检查跑到了，只是 ambient 让 2670 沉默
        .name = "ts2670/ambient-module-block",
        .source = "declare namespace N {\n  global {\n    interface Window { x: number }\n  }\n}\n",
        .expect = &.{.{
            .code = 2669,
            .start = 24,
            .end = 30,
            .message = "Augmentations for the global scope can only be directly nested in" ++
                " external modules or ambient module declarations.",
        }},
    },

    // `with` 的 body 里 binder 不跑：file 位置的 TS2670（reportGlobalPlacement）与
    // module block 里的 TS2669 / TS2670（checkModuleBlockGlobals）都不报，只剩 1101。
    .{
        .name = "ts2670/with-body",
        .source = "with (o) { global { } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 23, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 23, .message = with_not_supported } },
    },
    .{
        .name = "ts2670/with-body-single",
        .source = "with (o) global { }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 19, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 19, .message = with_not_supported } },
    },
    .{
        // namespace 的 module block 才是第二个报告点：2669 与 2670 在那里都不报
        .name = "ts2670/with-body-module-block",
        .source = "with (o) { namespace N { global { } } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 39, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 39, .message = with_not_supported } },
    },
    .{
        .name = "ts2670/with-body-ambient-module-block",
        .source = "with (o) { declare namespace N { global { } } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 47, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 47, .message = with_not_supported } },
    },
    .{
        // 反面：body 里的 `global` 照样被解析，声明体上的 parse 错误照报
        .name = "ts2670/with-body-parse-error",
        .source = "with (o) { global { const x = ; } }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 30, .end = 31, .message = "Expected an expression, but found ';'" },
            .{ .code = 0, .start = 0, .end = 35, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 35, .message = with_not_supported },
        },
    },
    .{
        // 反面：module block 的报告点走的是 namespace 体解析完之后的那次遍历
        .name = "ts2670/with-body-module-block-parse-error",
        .source = "with (o) { namespace N { global { } const y = ; } }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 46, .end = 47, .message = "Expected an expression, but found ';'" },
            .{ .code = 0, .start = 0, .end = 51, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 51, .message = with_not_supported },
        },
    },

    // ---- TS18024：enum 成员不能用 private 名字 ----
    .{
        .name = "ts18024/enum-member",
        .source = "enum E { #p = 1 }\n",
        .expect = &.{.{
            .code = 18024,
            .start = 9,
            .end = 11,
            .message = "An enum member cannot be named with a private identifier.",
        }},
    },
    .{
        .name = "ts18024/ambient-enum",
        .source = "declare enum E { #p = 1 }\n",
        .expect = &.{.{
            .code = 18024,
            .start = 17,
            .end = 19,
            .message = "An enum member cannot be named with a private identifier.",
        }},
    },
    .{
        // 反面：同一个成员名解析路径上的数字名字报另一条规则（还没有 tsc 码）
        .name = "ts18024/numeric-name",
        .source = "enum E { 1 = 1 }\n",
        .expect = &.{.{
            .code = 0,
            .start = 9,
            .end = 10,
            .message = "An enum member cannot have a numeric name.",
        }},
    },
    .{
        .name = "ts18024/identifier-name",
        .source = "enum E { p = 1 }\n",
        .expect = &.{},
    },
    .{
        // `.d.ts` 是 TS 文件，这条照报
        .name = "ts18024/dts-enum",
        .source = "declare enum E { #p = 1 }\n",
        .lang = .dts,
        .expect = &.{.{
            .code = 18024,
            .start = 17,
            .end = 19,
            .message = "An enum member cannot be named with a private identifier.",
        }},
    },
    .{
        // `.js` 里 enum 本身就报 TS8006，TS18024 是 TS 专属规则，tsc 一次都不发
        // （`declare enum` 与 `// @ts-check` 都一样，两条口径都实测过）
        .name = "ts18024/js-enum",
        .source = "enum E { #p = 1 }\n",
        .lang = .js,
        .expect = &.{.{
            .code = 8006,
            .start = 5,
            .end = 6,
            .message = "'enum' declarations can only be used in TypeScript files.",
        }},
    },
    .{
        .name = "ts18024/js-declare-enum",
        .source = "declare enum E { #p = 1 }\n",
        .lang = .js,
        .expect = &.{.{
            .code = 8006,
            .start = 13,
            .end = 14,
            .message = "'enum' declarations can only be used in TypeScript files.",
        }},
    },
    .{
        .name = "ts18024/jsx-enum",
        .source = "enum E { #p = 1 }\n",
        .lang = .jsx,
        .expect = &.{.{
            .code = 8006,
            .start = 5,
            .end = 6,
            .message = "'enum' declarations can only be used in TypeScript files.",
        }},
    },
    .{
        // 反面：`.js` 里 private 名字照样被当成成员名读走，下一个成员的数字名字
        // 规则仍报，证明成员循环走到了那条分支而不是整个 enum 没解析
        .name = "ts18024/js-next-member",
        .source = "enum E { #p = 1, \"1\" = 2 }\n",
        .lang = .js,
        .expect = &.{
            .{
                .code = 8006,
                .start = 5,
                .end = 6,
                .message = "'enum' declarations can only be used in TypeScript files.",
            },
            .{
                .code = 0,
                .start = 17,
                .end = 20,
                .message = "An enum member cannot have a numeric name.",
            },
        },
    },
    // `with` 的 body 里 binder 不跑，TS18024 在那里不报，enum 体照样解析
    .{
        .name = "ts18024/with-body",
        .source = "with (o) { enum E { #p = 1 } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 30, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 30, .message = with_not_supported } },
    },
    .{
        // 反面：同一个成员名判定的下一个成员照报数字名字（parse 级规则），
        // 证明 #p 确实进了那段 switch 而不是整个 enum 没被解析
        .name = "ts18024/with-body-next-member",
        .source = "with (o) { enum E { #p = 1, \"1\" = 2 } }\n",
        .module = true,
        .expect = &.{
            .{
                .code = 0,
                .start = 28,
                .end = 31,
                .message = "An enum member cannot have a numeric name.",
            },
            .{ .code = 0, .start = 0, .end = 39, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 39, .message = with_not_supported },
        },
    },
    .{
        .name = "ts18024/with-body-block",
        .source = "with (o) { { enum E { #p = 1 } } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 34, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 34, .message = with_not_supported } },
    },
    .{
        .name = "ts18024/with-body-function",
        .source = "with (o) { function f() { enum E { #p = 1 } } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 47, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 47, .message = with_not_supported } },
    },
    .{
        .name = "ts18024/with-body-namespace",
        .source = "with (o) { namespace N { enum E { #p = 1 } } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 46, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 46, .message = with_not_supported } },
    },
    .{
        .name = "ts18024/with-body-nested",
        .source = "with (o) { with (p) { enum E { #p = 1 } } }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 43, .message = with_strict },  .{ .code = 2410, .start = 0, .end = 43, .message = with_not_supported },
            .{ .code = 0, .start = 11, .end = 41, .message = with_strict },
        },
    },
    .{
        // `.js` 里 enum 本身就是 TS8006，18024 在 body 里同样不报
        .name = "ts18024/with-body-js",
        .source = "with (o) { enum E { #p = 1 } }\n",
        .lang = .js,
        .module = true,
        .expect = &.{
            .{
                .code = 8006,
                .start = 16,
                .end = 17,
                .message = "'enum' declarations can only be used in TypeScript files.",
            },
            .{ .code = 0, .start = 0, .end = 30, .message = with_strict },
        },
    },
    // ---- TS1258：default export 不在顶层 ----
    .{
        // tsc 锚语句的第一个标记（`export`），不是整条语句
        .name = "ts1258/function-body",
        .source = "function f() { export default 1; }\n",
        .expect = &.{.{ .code = 1258, .start = 15, .end = 21, .message = default_export }},
    },
    .{
        .name = "ts1258/block",
        .source = "{ export default 1; }\n",
        .expect = &.{.{ .code = 1258, .start = 2, .end = 8, .message = default_export }},
    },
    // ---- `export default` 的恢复与 TS1319：两条入口（普通 / 装饰器与 `declare` 前置）
    // 共用同一条收尾判定，缺表达式、坏声明、语句边界都只有一种结果 ----
    .{
        // 声明分支失败留下的是声明，不是表达式：TS1319 按声明形态让位，只剩那条解析错
        .name = "default-export/declaration-fails",
        .source = "namespace N { export default function ; }\n",
        .expect = &.{.{
            .code = 0,
            .start = 38,
            .end = 39,
            .message = "Expected '(' to start the parameter list, but found ';'",
        }},
    },
    .{
        // 表达式缺失才是那条 export assignment：TS1319 照报（表达式形态不让位）
        .name = "default-export/expression-missing",
        .source = "namespace N { export default }\n",
        .expect = &.{
            .{ .code = 1319, .start = 14, .end = 28, .message = default_export_in_namespace },
            .{
                .code = 0,
                .start = 29,
                .end = 30,
                .message = "Expected an expression, but found '}'",
            },
        },
    },
    .{
        // 装饰器前置的同一条语句与普通那条同形：语句从装饰器起，TS1319 覆盖到 `default`
        .name = "default-export/expression-missing-decorated",
        .source = "namespace N { @d export default }\n",
        .expect = &.{
            .{ .code = 1319, .start = 14, .end = 31, .message = default_export_in_namespace },
            .{
                .code = 0,
                .start = 32,
                .end = 33,
                .message = "Expected an expression, but found '}'",
            },
        },
    },
    .{
        // 语句头已经报过一条让位型规则（TS1029）：TS1319 不再补一条
        .name = "default-export/modifier-error-yields",
        .source = "namespace N { declare export default function f() {} }\n",
        .expect = &.{
            .{
                .code = 1029,
                .start = 22,
                .end = 28,
                .message = "'export' modifier must precede 'declare' modifier.",
            },
            .{
                .code = 1183,
                .start = 50,
                .end = 51,
                .message = "An implementation cannot be declared in ambient contexts.",
            },
        },
    },
    .{
        // 反面：同一个命名空间里表达式形态的默认导出照报 TS1319，语句头没有规则报过
        .name = "default-export/modifier-error-keeps-expression",
        .source = "namespace N { declare export default f; }\n",
        .expect = &.{.{ .code = 1319, .start = 14, .end = 39, .message = default_export_in_namespace }},
    },
    .{
        // 反面：声明内部的规则（heritage 的 TS1174）不算语句头，TS1319 照报
        .name = "default-export/anonymous-class-keeps-1319",
        .source = "namespace N { export default class extends A, B {} }\n",
        .expect = &.{
            .{ .code = 1319, .start = 21, .end = 28, .message = default_export_in_namespace },
            .{ .code = 1174, .start = 46, .end = 47, .message = single_super_class },
        },
    },
    .{
        // 保留字起不了表达式：TS1109 落在标记上，语句仍进树，TS1319 覆盖到 `default`
        .name = "default-export/reserved-after-default-decorated",
        .source = "namespace N { @d export default const x = 1; }\n",
        .expect = &.{
            .{ .code = 1319, .start = 14, .end = 31, .message = default_export_in_namespace },
            .{ .code = 1109, .start = 32, .end = 37, .message = "Expression expected." },
        },
    },
    .{
        // 反面：namespace 里同一语句归 TS1319，不是 1258
        .name = "ts1258/namespace",
        .source = "namespace N {\n  export default 1;\n}\n",
        .expect = &.{.{
            .code = 1319,
            .start = 16,
            .end = 33,
            .message = "A default export can only be used in an ECMAScript-style module.",
        }},
    },
    .{
        .name = "ts1258/top-level",
        .source = "export default 1;\n",
        .module = true,
        .expect = &.{},
    },
    // ---- 没有声明的 export 声明（`export {}`、`export * from`）在嵌套位置归 TS1233，
    // 锚语句的第一个标记；装饰器写在前面时那条位置规则自己报，TS1206 让位 ----
    .{
        .name = "ts1233/nested-named",
        .source = "function f() { export {}; }\n",
        .expect = &.{.{ .code = 1233, .start = 15, .end = 21, .message = export_declaration_placement }},
    },
    .{
        .name = "ts1233/nested-all",
        .source = "function f() { export * from \"m\"; }\n",
        .expect = &.{.{ .code = 1233, .start = 15, .end = 21, .message = export_declaration_placement }},
    },
    .{
        // 装饰器写在前面：锚点是语句第一个标记，也就是那个 `@`
        .name = "ts1233/decorated-bare",
        .source = "{ @dec export {}; }\n",
        .expect = &.{.{ .code = 1233, .start = 2, .end = 3, .message = export_declaration_placement }},
    },
    .{
        // `.js` 里同一条规则是 tsc 的 jsDiagnostic TS1474，文案也换成 `of a module`
        .name = "ts1233/nested-named-js",
        .source = "function f() { export {}; }\n",
        .lang = .js,
        .expect = &.{.{
            .code = 1474,
            .start = 15,
            .end = 21,
            .message = "An export declaration can only be used at the top level of a module.",
        }},
    },
    .{
        .name = "ts1473/js-nested-import",
        .source = "import 'a';\n{ import 'b'; }\n",
        .lang = .js,
        .module = true,
        .expect = &.{.{
            .code = 1473,
            .start = 14,
            .end = 20,
            .message = "An import declaration can only be used at the top level of a module.",
        }},
    },
    .{
        .name = "ts1005/js-default-export-missing-semicolon",
        .source = "export default using resource = Bun;\n",
        .lang = .js,
        .module = true,
        .expect = &.{.{ .code = 1005, .start = 21, .end = 29, .message = "';' expected." }},
    },
    .{
        .name = "ts1005/js-default-export-inserts-semicolon",
        .source = "export default using\nresource = Bun;\n",
        .lang = .js,
        .module = true,
        .expect = &.{},
    },
    .{
        // 反面：同一个装饰器挡住带声明的 export 时仍是 TS1206，位置规则那条不成立
        .name = "ts1233/decorated-declaration-keeps-1206",
        .source = "{ @dec export const x = 1; }\n",
        .expect = &.{.{ .code = 1206, .start = 2, .end = 3, .message = decorators_here }},
    },
    .{
        // 反面：命名空间里的 `export {}` 归自己的 TS1194，不是嵌套位置那条
        .name = "ts1233/namespace-keeps-1194",
        .source = "namespace N { export {} }\n",
        .expect = &.{.{ .code = 1194, .start = 14, .end = 23, .message = export_in_namespace }},
    },
    // tsc 的 binder 不进入 `with` 的 body，四条 export / import 位置规则在那里都不报，
    // 只剩 with 自己那条；同一形状在 ts1258/function-body 与 ts1258/block 里照报。
    .{
        .name = "ts1258/with-body",
        .source = "with (o) { export default 1; }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 30, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 30, .message = with_not_supported } },
    },
    .{
        // nested block 与函数体在 body 里同样是 binder 不进的地方
        .name = "ts1258/with-body-block",
        .source = "with (o) { { export default 1; } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 34, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 34, .message = with_not_supported } },
    },
    .{
        .name = "ts1258/with-body-function",
        .source = "with (o) { function f() { export default 1; } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 47, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 47, .message = with_not_supported } },
    },
    .{
        // 反面：body 里的 `export default` 照样被解析，表达式上的 parse 错误照报——
        // 沉默的只是位置规则，不是整条语句没进 parser
        .name = "ts1258/with-body-parse-error",
        .source = "with (o) { export default (1; }\n",
        .module = true,
        .expect = &.{
            .{
                .code = 0,
                .start = 28,
                .end = 29,
                .message = "Expected ',' or ')' in the parenthesized expression, but found ';'",
            },
            .{ .code = 0, .start = 0, .end = 31, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 31, .message = with_not_supported },
        },
    },
    .{
        .name = "ts1258/with-body-js",
        .source = "with (o) { export default 1; }\n",
        .lang = .js,
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 30, .message = with_strict },
        },
    },
    .{
        // 锚语句的第一个标记：`declare` 是修饰符，不是整条语句
        .name = "ts1258/modifier-head",
        .source = "{ declare export default 0; }\n",
        .expect = &.{.{ .code = 1258, .start = 2, .end = 9, .message = default_export }},
    },
    .{
        // tsc 的 TS1258 是解析期规则，排在表达式那条 checker 规则之前。模块里的
        // `import.foo` 只留下 17012，脚本里那条 outside-module 是另一条规则的事。
        .name = "ts1258/before-expression-diagnostic",
        .source = "{ export default import.foo; }\n",
        .module = true,
        .expect = &.{
            .{ .code = 1258, .start = 2, .end = 8, .message = default_export },
            .{
                .code = 17012,
                .start = 24,
                .end = 27,
                .message = "'foo' is not a valid meta-property for keyword 'import'",
            },
        },
    },
    .{
        // 声明文件里的 export assignment：TS1120 与 TS2714 都在表达式那条诊断之前
        .name = "ts1258/declaration-file-order",
        .source = "declare export default import.any;\n",
        .lang = .dts,
        // 顶层的 export 让文件成为模块，tsc 的自动判定也是这个结果
        .module = true,
        .expect = &.{
            .{
                .code = 1120,
                .start = 0,
                .end = 7,
                .message = "An export assignment cannot have modifiers.",
            },
            .{
                .code = 2714,
                .start = 23,
                .end = 33,
                .message = "The expression of an export assignment must be an identifier or" ++
                    " qualified name in an ambient context.",
            },
            .{
                .code = 17012,
                .start = 30,
                .end = 33,
                .message = "'any' is not a valid meta-property for keyword 'import'",
            },
        },
    },
    .{
        // 不带 `declare` 时同一顺序：TS2714 在表达式的诊断之前
        .name = "ts1258/declaration-file-order-plain",
        .source = "export default import.any;\n",
        .lang = .dts,
        .module = true,
        .expect = &.{
            .{
                .code = 2714,
                .start = 15,
                .end = 25,
                .message = "The expression of an export assignment must be an identifier or" ++
                    " qualified name in an ambient context.",
            },
            .{
                .code = 17012,
                .start = 22,
                .end = 25,
                .message = "'any' is not a valid meta-property for keyword 'import'",
            },
        },
    },
    // ---- TS2779：赋值位的可选链 ----
    .{
        .name = "ts2779/assign",
        .source = "a?.b = 1;\n",
        .expect = &.{.{ .code = 2779, .start = 0, .end = 4, .message = optional_write }},
    },
    .{
        .name = "ts2779/parenthesized",
        .source = "(a?.b) = c;\n",
        .expect = &.{.{ .code = 2779, .start = 0, .end = 6, .message = optional_write }},
    },
    .{
        .name = "ts2779/non-null",
        .source = "(a?.b)! = c;\n",
        .expect = &.{.{ .code = 2779, .start = 0, .end = 7, .message = optional_write }},
    },
    .{
        .name = "ts2779/compound",
        .source = "a?.b += 1;\n",
        .expect = &.{.{ .code = 2779, .start = 0, .end = 4, .message = optional_write }},
    },
    .{
        .name = "ts2779/array-pattern-element",
        .source = "[a?.b] = c;\n",
        .expect = &.{.{ .code = 2779, .start = 1, .end = 5, .message = optional_write }},
    },
    .{
        .name = "ts2779/object-pattern-value",
        .source = "({ x: a?.b } = c);\n",
        .expect = &.{.{ .code = 2779, .start = 6, .end = 10, .message = optional_write }},
    },
    .{
        // 反面：for 头有自己的 2780 / 2781 文案与码，同一条链在这两处不带 2779
        .name = "ts2779/for-in-head",
        .source = "for (a?.b in {}) {}\n",
        .expect = &.{.{
            .code = 2780,
            .start = 5,
            .end = 9,
            .message = "The left-hand side of a 'for...in' statement may not be an optional" ++
                " property access.",
        }},
    },
    .{
        .name = "ts2779/for-of-head",
        .source = "for (a?.b of []) {}\n",
        .expect = &.{.{
            .code = 2781,
            .start = 5,
            .end = 9,
            .message = "The left-hand side of a 'for...of' statement may not be an optional" ++
                " property access.",
        }},
    },
    .{
        .name = "ts2779/read",
        .source = "a?.b;\n",
        .expect = &.{},
    },
    // `with` 的 body 里 binder 不跑，TS2779 在链写、括号、断言、复合赋值与解构目标上
    // 都不报，只剩 1101；同一形状在 ts2779/assign 一类的正例里照报。
    .{
        .name = "ts2779/with-body",
        .source = "with (o) { a?.b = 1; }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 22, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 22, .message = with_not_supported } },
    },
    .{
        .name = "ts2779/with-body-parenthesized",
        .source = "with (o) { (a?.b) = c; }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 24, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 24, .message = with_not_supported } },
    },
    .{
        .name = "ts2779/with-body-non-null",
        .source = "with (o) { (a?.b)! = c; }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 25, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 25, .message = with_not_supported } },
    },
    .{
        .name = "ts2779/with-body-compound",
        .source = "with (o) { a?.b += 1; }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 23, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 23, .message = with_not_supported } },
    },
    .{
        .name = "ts2779/with-body-array-pattern",
        .source = "with (o) { [a?.b] = c; }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 24, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 24, .message = with_not_supported } },
    },
    .{
        .name = "ts2779/with-body-object-pattern",
        .source = "with (o) { ({ x: a?.b } = c); }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 31, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 31, .message = with_not_supported } },
    },
    .{
        // 嵌套的 with 仍是 body；两条 1101 的顺序是外层先报
        .name = "ts2779/with-body-nested",
        .source = "with (o) { with (p) { a?.b = 1; } }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 35, .message = with_strict },  .{ .code = 2410, .start = 0, .end = 35, .message = with_not_supported },
            .{ .code = 0, .start = 11, .end = 33, .message = with_strict },
        },
    },
    .{
        .name = "ts2779/with-body-function",
        .source = "with (o) { function f() { a?.b = 1; } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 39, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 39, .message = with_not_supported } },
    },
    .{
        // 同一条赋值目标规则（2364）在 body 里也不报：tsc 对 `1 = 2` 与 `f() = 1`
        // 都只剩 1101，两个写位走的是同一个判定
        .name = "ts2779/with-body-assignment-target",
        .source = "with (o) { f() = 1; }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 21, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 21, .message = with_not_supported } },
    },
    .{
        // 反面：body 里的赋值照样被解析，右值上的 parse 错误照报
        .name = "ts2779/with-body-parse-error",
        .source = "with (o) { a?.b = (1; }\n",
        .module = true,
        .expect = &.{
            .{
                .code = 0,
                .start = 20,
                .end = 21,
                .message = "Expected ',' or ')' in the parenthesized expression, but found ';'",
            },
            .{ .code = 0, .start = 0, .end = 23, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 23, .message = with_not_supported },
        },
    },
    .{
        .name = "ts2779/with-body-js",
        .source = "with (o) { a?.b = 1; }\n",
        .lang = .js,
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 22, .message = with_strict },
        },
    },

    // ---- TS2777：自增自减的操作数不能是可选链 ----
    .{
        .name = "ts2777/statement",
        .source = "a?.b++;\n++a?.b;\na?.b--;\n--a?.b;\n",
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 4, .message = optional_update },
            .{ .code = 0, .start = 10, .end = 14, .message = optional_update },
            .{ .code = 0, .start = 16, .end = 20, .message = optional_update },
            .{ .code = 0, .start = 26, .end = 30, .message = optional_update },
        },
    },
    .{
        .name = "ts2777/operand-rule",
        .source = "f()++;\n1++;\n",
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 3, .message = update_operand },
            .{ .code = 0, .start = 7, .end = 8, .message = update_operand },
        },
    },
    .{
        // `with` 的 body 里 binder 不跑，TS2777 与同一条操作数规则在那里都不报：
        // 前后缀、自增自减、括号和 `as` 包着的目标都算同一个写位
        .name = "ts2777/with-body",
        .source = "with (o) { a?.b++; a?.b--; ++a?.b; --a?.b; (a?.b)++; (a?.b as any)++; }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 71, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 71, .message = with_not_supported } },
    },
    .{
        .name = "ts2777/with-body-operand-rule",
        .source = "with (o) { f()++; 1++; }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 24, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 24, .message = with_not_supported } },
    },
    .{
        .name = "ts2777/with-body-block-function",
        .source = "with (o) { { a?.b++; } function f() { a?.b++; } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 49, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 49, .message = with_not_supported } },
    },
    .{
        .name = "ts2777/with-body-nested",
        .source = "with (o) { with (p) { a?.b++; } }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 33, .message = with_strict },  .{ .code = 2410, .start = 0, .end = 33, .message = with_not_supported },
            .{ .code = 0, .start = 11, .end = 31, .message = with_strict },
        },
    },
    .{
        // 反面：`with` 之外的同一写法照报，函数体、block 与 namespace 里都是
        .name = "ts2777/outside-nested",
        .source = "function g() { a?.b++; }\n{ a?.b++; }\nnamespace N { a?.b++; }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 15, .end = 19, .message = optional_update },
            .{ .code = 0, .start = 27, .end = 31, .message = optional_update },
            .{ .code = 0, .start = 51, .end = 55, .message = optional_update },
        },
    },
    .{
        // 反面：body 里的自增语句照样被解析，后面的 parse 错误照报
        .name = "ts2777/with-body-parse-error",
        .source = "with (o) { a?.b++; (1; }\n",
        .module = true,
        .expect = &.{
            .{
                .code = 0,
                .start = 21,
                .end = 22,
                .message = "Expected ',' or ')' in the parenthesized expression, but found ';'",
            },
            .{ .code = 0, .start = 0, .end = 24, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 24, .message = with_not_supported },
        },
    },
    .{
        // 反面在同一个 `.js` 文件里：body 外的那条照报，body 里的那条沉默，所以沉默
        // 来自 `with` 语境而不是语言
        .name = "ts2777/with-body-js",
        .source = "a?.b++;\nwith (o) { a?.b++; }\n",
        .lang = .js,
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 4, .message = optional_update },
            .{ .code = 0, .start = 8, .end = 28, .message = with_strict },
        },
    },

    // ---- 绑定位置的写位：`with` 的 body 里照报 ----
    // tsc 的 binder 不进 body，但它管的是赋值目标（TS2779）与同族的 for 头规则；
    // 绑定位置的可选链是 parser 自己的报错，body 里照发（实测与 body 外同码同位置）。
    .{
        .name = "binding-write/with-body",
        .source = "with (o) { ([a?.b]) => 1; ([1]) => 0; }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 13, .end = 17, .message = optional_binding_write },
            .{ .code = 0, .start = 28, .end = 29, .message = binding_only_identifier },
            .{ .code = 0, .start = 0, .end = 39, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 39, .message = with_not_supported },
        },
    },
    .{
        // 同一个 body、同一条链：绑定位置报，赋值位置沉默。差别只有 pattern 语境，
        // 所以沉默来自闸门本身，不是判定没跑到。
        .name = "binding-write/with-body-assignment-silent",
        .source = "with (o) { a?.b = 1; ([a?.b]) => 1; }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 23, .end = 27, .message = optional_binding_write },
            .{ .code = 0, .start = 0, .end = 37, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 37, .message = with_not_supported },
        },
    },
    .{
        // body 里的 block、函数体与普通语句是同一个 body 语境
        .name = "binding-write/with-body-nested",
        .source = "with (o) { { ([a?.b]) => 1; } function f() { ([1]) => 0; } }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 15, .end = 19, .message = optional_binding_write },
            .{ .code = 0, .start = 47, .end = 48, .message = binding_only_identifier },
            .{ .code = 0, .start = 0, .end = 60, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 60, .message = with_not_supported },
        },
    },
    .{
        // 反面：body 外与 namespace 里照报，条数与位置都与 body 内一致
        .name = "binding-write/outside-nested",
        .source = "([a?.b]) => 1;\n([1]) => 0;\nnamespace N { ([a?.b]) => 1; }\n",
        .expect = &.{
            .{ .code = 0, .start = 2, .end = 6, .message = optional_binding_write },
            .{ .code = 0, .start = 17, .end = 18, .message = binding_only_identifier },
            .{ .code = 0, .start = 43, .end = 47, .message = optional_binding_write },
        },
    },
    .{
        // ambient 与 `.d.ts` 共用同一条判定：`declare` 签名的参数照样是绑定位置
        .name = "binding-write/ambient-param",
        .source = "declare function f([a?.b]: any): void;\n",
        .lang = .dts,
        .module = true,
        .expect = &.{.{ .code = 0, .start = 20, .end = 24, .message = optional_binding_write }},
    },
    .{
        // `.js` 里同一个判定，body 内外的条数差与 `.ts` 一致
        .name = "binding-write/with-body-js",
        .source = "with (o) { ([a?.b]) => 1; }\n([a?.b]) => 1;\n",
        .lang = .js,
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 13, .end = 17, .message = optional_binding_write },
            .{ .code = 0, .start = 30, .end = 34, .message = optional_binding_write },
            .{ .code = 0, .start = 0, .end = 27, .message = with_strict },
        },
    },
    .{
        // `// @ts-check` 只改 strict/检查档，不改这条规则；span 随文件前移
        .name = "binding-write/with-body-js-checked",
        .source = "// @ts-check\nwith (o) { ([a?.b]) => 1; }\n([a?.b]) => 1;\n",
        .lang = .js,
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 26, .end = 30, .message = optional_binding_write },
            .{ .code = 0, .start = 43, .end = 47, .message = optional_binding_write },
            .{ .code = 0, .start = 13, .end = 40, .message = with_strict },
        },
    },

    // ---- TS1183：`with` 的 body 里的 ambient 实现 ----
    // tsc 的 binder 不进 body，1183 在那里不报；函数、方法、namespace 成员都是同一条。
    .{
        .name = "ts1183/with-body",
        .source = "with (o) { declare function f(): void {} }\ndeclare function g(): void {}\n",
        .module = true,
        .expect = &.{
            .{ .code = 1183, .start = 70, .end = 71, .message = ambient_implementation },
            .{ .code = 0, .start = 0, .end = 42, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 42, .message = with_not_supported },
        },
    },
    .{
        // body 里的函数体、block 与 namespace 成员同属一个 body 语境
        .name = "ts1183/with-body-nested",
        .source = "with (o) { function inner() { declare function g(): void {} } }\n" ++
            "with (o) { { declare function h(): void {} } }\n" ++
            "with (o) { declare namespace N { function k(): void {} } }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 63, .message = with_strict },    .{ .code = 2410, .start = 0, .end = 63, .message = with_not_supported },
            .{ .code = 0, .start = 64, .end = 110, .message = with_strict },  .{ .code = 2410, .start = 64, .end = 110, .message = with_not_supported },
            .{ .code = 0, .start = 111, .end = 169, .message = with_strict }, .{ .code = 2410, .start = 111, .end = 169, .message = with_not_supported },
        },
    },
    .{
        // 反面：body 外的三种 ambient 容器照报，锚点都在 `{`
        .name = "ts1183/outside-ambient",
        .source = "declare function f(): void {}\n" ++
            "declare class C { m() {} }\n" ++
            "declare namespace N { function g(): void {} }\n" ++
            "declare module \"m\" { function h(): void {} }\n",
        .expect = &.{
            .{ .code = 1183, .start = 27, .end = 28, .message = ambient_implementation },
            .{ .code = 1183, .start = 52, .end = 53, .message = ambient_implementation },
            .{ .code = 1183, .start = 98, .end = 99, .message = ambient_implementation },
            .{ .code = 1183, .start = 143, .end = 144, .message = ambient_implementation },
        },
    },
    .{
        // `.d.ts` 与 `.ts` 同一条：语言不改判定
        .name = "ts1183/dts",
        .source = "declare function f(): void {}\n",
        .lang = .dts,
        .module = true,
        .expect = &.{.{ .code = 1183, .start = 27, .end = 28, .message = ambient_implementation }},
    },
    .{
        // `.js` 里同一形状报的是 8009；body 内外的条数一样，说明这条 1183 的闸门
        // 没有顺手把体外的报错也压掉
        .name = "ts1183/with-body-js",
        .source = "with (o) { declare function f() {} }\ndeclare function g() {}\n",
        .lang = .js,
        .module = true,
        .expect = &.{
            .{ .code = 8009, .start = 11, .end = 18, .message = non_ts_declare },
            .{ .code = 8009, .start = 37, .end = 44, .message = non_ts_declare },
            .{ .code = 0, .start = 0, .end = 36, .message = with_strict },
        },
    },
    .{
        .name = "ts1183/with-body-js-checked",
        .source = "// @ts-check\nwith (o) { declare function f() {} }\ndeclare function g() {}\n",
        .lang = .js,
        .module = true,
        .expect = &.{
            .{ .code = 8009, .start = 24, .end = 31, .message = non_ts_declare },
            .{ .code = 8009, .start = 50, .end = 57, .message = non_ts_declare },
            .{ .code = 0, .start = 13, .end = 49, .message = with_strict },
        },
    },

    // ---- TS2779：同一个链只报一条 ----
    // 赋值符左侧的写位由表达式那一遍负责（`parseAssignmentExpression` 对每个 `=` 的左值
    // 都转换一次），解构转换再下潜就会对同一个链发第二条。tsc 一个链一条。
    .{
        .name = "ts2779/pattern-default",
        .source = "declare const a: any, c: any, e: any;\n" ++
            "({p: a?.b = 1} = {});\n" ++
            "[a?.b = 1] = [];\n" ++
            "({p: {q: a?.b = 1} = {}} = {});\n",
        .expect = &.{
            .{ .code = 2779, .start = 43, .end = 47, .message = optional_write },
            .{ .code = 2779, .start = 61, .end = 65, .message = optional_write },
            .{ .code = 2779, .start = 86, .end = 90, .message = optional_write },
        },
    },
    .{
        // 反面：同一个模式里两个不同的链各报一条，去重不合并两条真事实
        .name = "ts2779/pattern-two-chains",
        .source = "declare const a: any, c: any;\n" ++
            "({p: a?.b = 1, q: c?.d = 2} = {});\n" ++
            "[a?.b = 1, c?.d = 2] = [];\n",
        .expect = &.{
            .{ .code = 2779, .start = 35, .end = 39, .message = optional_write },
            .{ .code = 2779, .start = 48, .end = 52, .message = optional_write },
            .{ .code = 2779, .start = 66, .end = 70, .message = optional_write },
            .{ .code = 2779, .start = 76, .end = 80, .message = optional_write },
        },
    },
    .{
        // 反面：不是默认值左值的裸链只有解构这一遍，照报一条
        .name = "ts2779/pattern-bare-chain",
        .source = "declare const a: any;\n({p: a?.b} = {});\n[a?.b] = [];\n",
        .expect = &.{
            .{ .code = 2779, .start = 27, .end = 31, .message = optional_write },
            .{ .code = 2779, .start = 41, .end = 45, .message = optional_write },
        },
    },
    .{
        // 复合赋值：两条各有自己的判定，去重只碰重复的那一条
        .name = "ts2779/pattern-compound",
        .source = "declare const a: any;\n({p: a?.b += 1} = {});\n",
        .expect = &.{
            .{ .code = 2779, .start = 27, .end = 31, .message = optional_write },
            .{ .code = 0, .start = 27, .end = 36, .message = only_assign_default },
        },
    },
    .{
        // for 头解构里的默认值同样一条
        .name = "ts2779/for-head",
        .source = "declare const a: any, e: any;\nfor ([a?.b = 1] of e) {}\n" ++
            "for ({x: a?.b = 1} in e) {}\n",
        .expect = &.{
            .{ .code = 2779, .start = 36, .end = 40, .message = optional_write },
            .{ .code = 2779, .start = 64, .end = 68, .message = optional_write },
            .{ .code = 2491, .start = 60, .end = 73, .message = for_in_destructuring },
        },
    },
    .{
        // `.js` 的 `// @ts-check` 与 `.ts` 同码同位
        .name = "ts2779/pattern-default-js-checked",
        .source = "// @ts-check\n({p: a?.b = 1} = {});\n",
        .lang = .js,
        .module = true,
        .expect = &.{.{ .code = 2779, .start = 18, .end = 22, .message = optional_write }},
    },
    .{
        // 反面：`with` 的 body 里赋值那条归 binder，一条都不报
        .name = "ts2779/with-body",
        .source = "with (o) { ({p: a?.b = 1} = {}); [a?.b = 1] = []; }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 51, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 51, .message = with_not_supported } },
    },

    // ---- TS2780 / TS2781：for 头的可选链写位 ----
    // 语句头的码跟着头走：`for...in` 是 2780，`for...of` 是 2781，文案与 span 都不变。
    .{
        .name = "ts2780/head-codes",
        .source = "declare const x: any;\nfor (x?.p in x) {}\nfor (x?.p of x) {}\n",
        .expect = &.{
            .{ .code = 2780, .start = 27, .end = 31, .message = optional_for_in },
            .{ .code = 2781, .start = 46, .end = 50, .message = optional_for_of },
        },
    },
    .{
        // 反面：同一个码在 namespace、函数体与 block 里都不变，位置随容器平移
        .name = "ts2780/head-codes-nested",
        .source = "declare const x: any;\nnamespace N { for (x?.p in x) {} }\n" ++
            "function f() { for (x?.p of x) {} }\n{ for (x?.p in x) {} }\n",
        .expect = &.{
            .{ .code = 2780, .start = 41, .end = 45, .message = optional_for_in },
            .{ .code = 2781, .start = 77, .end = 81, .message = optional_for_of },
            .{ .code = 2780, .start = 100, .end = 104, .message = optional_for_in },
        },
    },
    .{
        // ambient 语境只多一条 1036，2780 的码与位置不变
        .name = "ts2780/head-code-ambient",
        .source = "declare const x: any;\ndeclare namespace N { for (x?.p in x) {} }\n",
        .expect = &.{
            .{ .code = 2780, .start = 49, .end = 53, .message = optional_for_in },
            .{ .code = 1036, .start = 44, .end = 47, .message = ambient_statement },
        },
    },
    .{
        // `// @ts-check` 下 `.js` 与 `.ts` 同码；未检查的 `.js` 是既有的差异面
        .name = "ts2780/head-codes-js-checked",
        .source = "// @ts-check\nfor (x?.p in x) {}\nfor (x?.p of x) {}\n",
        .lang = .js,
        .module = true,
        .expect = &.{
            .{ .code = 2780, .start = 18, .end = 22, .message = optional_for_in },
            .{ .code = 2781, .start = 37, .end = 41, .message = optional_for_of },
        },
    },
    .{
        .name = "ts2780/statement",
        .source = "for (a?.b in xs) {}\nfor (a?.b of xs) {}\n" ++
            "for ((a?.b) in xs) {}\nfor (a?.b.c of xs) {}\n",
        .expect = &.{
            .{ .code = 2780, .start = 5, .end = 9, .message = optional_for_in },
            .{ .code = 2781, .start = 25, .end = 29, .message = optional_for_of },
            .{ .code = 2780, .start = 45, .end = 51, .message = optional_for_in },
            .{ .code = 2781, .start = 67, .end = 73, .message = optional_for_of },
        },
    },
    .{
        // `with` 的 body 里 binder 不跑，两根 for 头规则在那里都不报
        .name = "ts2780/with-body",
        .source = "with (o) { for (a?.b in xs) {} for (a?.b of xs) {} }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 52, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 52, .message = with_not_supported } },
    },
    .{
        .name = "ts2780/with-body-paren",
        .source = "with (o) { for ((a?.b) in xs) {} for (a?.b.c of xs) {} }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 56, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 56, .message = with_not_supported } },
    },
    .{
        // 解构头走 `expressionToPattern`，那条路早先已按同一语境让位
        .name = "ts2780/with-body-destructuring",
        .source = "with (o) { for ([a?.b] in xs) {} for ({x: a?.b} of xs) {} }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 59, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 59, .message = with_not_supported } },
    },
    .{
        .name = "ts2781/with-body-block-function",
        .source = "with (o) { { for (a?.b in xs) {} } function f() { for (a?.b of xs) {} } }\n",
        .module = true,
        .expect = &.{ .{ .code = 0, .start = 0, .end = 73, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 73, .message = with_not_supported } },
    },
    .{
        .name = "ts2781/with-body-nested",
        .source = "with (o) { with (p) { for (a?.b of xs) {} } }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 45, .message = with_strict },  .{ .code = 2410, .start = 0, .end = 45, .message = with_not_supported },
            .{ .code = 0, .start = 11, .end = 43, .message = with_strict },
        },
    },
    .{
        // 反面：`with` 之外的同一写法照报，函数体、block 与 namespace 里都是
        .name = "ts2780/outside-nested",
        .source = "function g() { for (a?.b in xs) {} }\n{ for (a?.b of xs) {} }\n" ++
            "namespace N { for (a?.b in xs) {} }\n",
        .module = true,
        .expect = &.{
            .{ .code = 2780, .start = 20, .end = 24, .message = optional_for_in },
            .{ .code = 2781, .start = 44, .end = 48, .message = optional_for_of },
            .{ .code = 2780, .start = 80, .end = 84, .message = optional_for_in },
        },
    },
    .{
        // 反面在同一个 `.js` 文件里：body 外的 for 头照报，body 里的沉默
        .name = "ts2780/with-body-js",
        .source = "for (a?.b in xs) {}\nwith (o) { for (a?.b of xs) {} }\n",
        .lang = .js,
        .module = true,
        .expect = &.{
            .{ .code = 2780, .start = 5, .end = 9, .message = optional_for_in },
            .{ .code = 0, .start = 20, .end = 52, .message = with_strict },
        },
    },

    // ---- TS2491：`for...in` 的解构头 ----
    // 表达式位的数组/对象和声明位的绑定图案都报，锚在整个图案；`for...of` 合法保持沉默。
    .{
        .name = "ts2491/expression-heads",
        .source = "declare const a: any;\nfor ([a.b] in a) {}\nfor ({a} in a) {}\n" ++
            "for ([a?.b] in a) {}\n",
        .expect = &.{
            .{ .code = 2491, .start = 27, .end = 32, .message = for_in_destructuring },
            .{ .code = 2491, .start = 47, .end = 50, .message = for_in_destructuring },
            .{ .code = 2491, .start = 65, .end = 71, .message = for_in_destructuring },
        },
    },
    .{
        // `for (const [x] in a)` 同样报：tsc 只在第一个 declarator 上看图案
        .name = "ts2491/declaration-heads",
        .source = "declare const a: any;\nfor (const [x] in a) {}\nfor (var {y} in a) {}\n",
        .expect = &.{
            .{ .code = 2491, .start = 33, .end = 36, .message = for_in_destructuring },
            .{ .code = 2491, .start = 55, .end = 58, .message = for_in_destructuring },
        },
    },
    .{
        // 带类型注解的绑定图案：TS2404 与 TS2491 同位各一条，span 都不含 `: T`
        .name = "ts2491/annotated-declaration",
        .source = "declare const a: any;\nfor (const [x]: any[] in a) {}\n",
        .expect = &.{
            .{ .code = 2404, .start = 33, .end = 36, .message = for_in_type_annotation },
            .{ .code = 2491, .start = 33, .end = 36, .message = for_in_destructuring },
        },
    },
    .{
        // 显式默认值的写位在表达式那一遍报 2779，转换时不再重复；TS2491 照报
        .name = "ts2491/optional-chain-default",
        .source = "declare const a: any;\nfor ([a?.b = 1] in a) {}\n",
        .expect = &.{
            .{ .code = 2779, .start = 28, .end = 32, .message = optional_write },
            .{ .code = 2491, .start = 27, .end = 37, .message = for_in_destructuring },
        },
    },
    .{
        // 反面：`for...of` 的解构合法，不报 2491；普通左值与属性访问也不报
        .name = "ts2491/for-of-and-valid-heads-silent",
        .source = "declare const a: any;\nfor ([a.b] of a) {}\nfor ({x: y} of a) {}\n" ++
            "for (a in a) {}\nfor (a.b in a) {}\n",
        .expect = &.{},
    },
    .{
        // 反面：JS 默认不跑 TS 规则（只在 tsRules 开启时判），解析照样把图案建出来
        .name = "ts2491/js-auto-silent",
        .source = "for ([a.b] in a) {}\nfor (const [x] in a) {}\n",
        .lang = .js,
        .expect = &.{},
    },
    .{
        // 反面：文件有解析错误时 checker grammar 规则整批让位
        .name = "ts2491/yields-to-parse-error",
        .source = "declare const a: any;\nfor ([a.b] in a) {}\nlet x = ;\n",
        .expect = &.{.{ .code = 0, .start = 50, .end = 51, .message = "Expected an expression, but found ';'" }},
    },

    // ---- TS2404 / TS2483：`for...in` / `for...of` 声明头带类型注解 ----
    // 锚在声明 id 起点（变量名或图案的 `[` / `{`），span 不含 `: T`；带注解的解构头
    // 在 for-in 侧还照报 TS2491 同位各一条，for-of 侧只有 2483。
    .{
        .name = "ts2404/declaration-heads",
        .source = "declare const a: any;\nfor (const x: any in a) {}\nfor (let x: any in a) {}\n" ++
            "for (var x: any in a) {}\n",
        .expect = &.{
            .{ .code = 2404, .start = 33, .end = 34, .message = for_in_type_annotation },
            .{ .code = 2404, .start = 58, .end = 59, .message = for_in_type_annotation },
            .{ .code = 2404, .start = 83, .end = 84, .message = for_in_type_annotation },
        },
    },
    .{
        .name = "ts2404/pattern-heads",
        .source = "declare const a: any;\nfor (const {x}: any in a) {}\nfor (const [x]: any in a) {}\n",
        .expect = &.{
            .{ .code = 2404, .start = 33, .end = 36, .message = for_in_type_annotation },
            .{ .code = 2491, .start = 33, .end = 36, .message = for_in_destructuring },
            .{ .code = 2404, .start = 62, .end = 65, .message = for_in_type_annotation },
            .{ .code = 2491, .start = 62, .end = 65, .message = for_in_destructuring },
        },
    },
    .{
        .name = "ts2483/declaration-heads",
        .source = "declare const a: any;\nfor (const x: any of a) {}\nfor (let x: any of a) {}\n" ++
            "for (const {x}: any of a) {}\nfor (const [x]: any of a) {}\n" ++
            "async function f() { for await (const x: any of a) {} }\n",
        .expect = &.{
            .{ .code = 2483, .start = 33, .end = 34, .message = for_of_type_annotation },
            .{ .code = 2483, .start = 58, .end = 59, .message = for_of_type_annotation },
            .{ .code = 2483, .start = 85, .end = 88, .message = for_of_type_annotation },
            .{ .code = 2483, .start = 114, .end = 117, .message = for_of_type_annotation },
            .{ .code = 2483, .start = 170, .end = 171, .message = for_of_type_annotation },
        },
    },
    .{
        // for-of 的 using 声明照报 2483；for-in 侧的 using 由 TS1493 先让位（直接测试覆盖）
        .name = "ts2483/using-heads",
        .source = "declare const a: any;\nfor (using x: any of a) {}\n" ++
            "async function f() { for (await using y: any of a) {} }\n",
        .expect = &.{
            .{ .code = 2483, .start = 33, .end = 34, .message = for_of_type_annotation },
            .{ .code = 2483, .start = 87, .end = 88, .message = for_of_type_annotation },
        },
    },
    .{
        // ambient 容器首条非声明语句自己得 TS1036，for 头 grammar 规则让位；下一条照报
        .name = "ts2404/ambient-first-yields",
        .source = "declare const a: any;\ndeclare namespace N {\n  for (const x: any in a) {}\n  1;\n" ++
            "  for (const y: any in a) {}\n}\nfor (const z: any in a) {}\n",
        .expect = &.{
            .{ .code = 1036, .start = 46, .end = 49, .message = ambient_statement },
            .{ .code = 2404, .start = 91, .end = 92, .message = for_in_type_annotation },
            .{ .code = 2404, .start = 120, .end = 121, .message = for_in_type_annotation },
        },
    },
    .{
        .name = "ts2483/ambient-first-yields",
        .source = "declare const a: any;\ndeclare namespace N {\n  for (const x: any of a) {}\n  1;\n" ++
            "  for (const y: any of a) {}\n}\n",
        .expect = &.{
            .{ .code = 1036, .start = 46, .end = 49, .message = ambient_statement },
            .{ .code = 2483, .start = 91, .end = 92, .message = for_of_type_annotation },
        },
    },
    .{
        // 反面：无注解的合法头保持沉默，for-of 的解构头同样不报 2404/2483
        .name = "ts2404/negative-shapes",
        .source = "declare const a: any;\nfor (const x in a) {}\nfor (const [x] of a) {}\n" ++
            "for (const {x} of a) {}\n",
        .expect = &.{},
    },

    // ---- 索引签名：`get` / `set` / `*` 定的是成员种类，不是修饰符 ----
    // tsc 在这三处把 `[x: T]` 读成计算属性名，缺 `]` 报的是 parse 级的 1005；其余
    // 修饰符才落到索引签名上，由 checker 报 TS1071 / TS1206，所以只有这两种待遇分开。
    .{
        .name = "index-signature/star-is-computed-name",
        .source = "class C { *[x: string]: any }\n",
        .expect = &.{.{ .code = 0, .start = 13, .end = 14, .message = computed_name }},
    },
    .{
        .name = "index-signature/get-is-computed-name",
        .source = "class C { get [x: string]: any }\n",
        .expect = &.{.{ .code = 0, .start = 16, .end = 17, .message = computed_name }},
    },
    .{
        .name = "index-signature/set-is-computed-name",
        .source = "class C { set [x: string]: any }\n",
        .expect = &.{.{ .code = 0, .start = 16, .end = 17, .message = computed_name }},
    },
    .{
        // 反面：解析错误照报，同一条分派上的修饰符规则不跟着报
        .name = "index-signature/ambient-star",
        .source = "declare class C { *[x: string]: any }\n",
        .expect = &.{.{ .code = 0, .start = 21, .end = 22, .message = computed_name }},
    },
    .{
        // 反面：只带允许的修饰符时仍是索引签名，一条都不报
        .name = "index-signature/allowed-modifiers",
        .source = "class C { readonly [x: string]: any; static [y: number]: string }\n",
        .expect = &.{},
    },
    .{
        // 正例：`async` 不是成员种类，仍走索引签名并报修饰符规则
        .name = "index-signature/modifier",
        .source = "class C { async [x: string]: any }\n",
        .expect = &.{.{ .code = 0, .start = 10, .end = 17, .message = index_signature_modifiers }},
    },
    .{
        .name = "index-signature/decorator",
        .source = "class C { @dec [x: string]: any }\n",
        .expect = &.{.{ .code = 0, .start = 10, .end = 14, .message = index_signature_decorator }},
    },
    .{
        // body 里 parse 级错误照报；类收在自己的 `}` 上，外层不再多一条恢复
        .name = "index-signature/with-body-parse-error",
        .module = true,
        .source = "with (o) { class C { *[x: string]: any } }\n",
        .expect = &.{
            .{ .code = 0, .start = 24, .end = 25, .message = computed_name },
            .{ .code = 0, .start = 0, .end = 42, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 42, .message = with_not_supported },
        },
    },
    .{
        // 三种容器里的同一个坏成员：首锚不动，容器各自收尾，不多出 `}` 的恢复
        .name = "index-signature/broken-member-in-block",
        .source = "{ class C { *[x: string]: any } } let after = 1;\n",
        .expect = &.{.{ .code = 0, .start = 15, .end = 16, .message = computed_name }},
    },
    .{
        .name = "index-signature/broken-member-in-function",
        .source = "function f() { class C { *[x: string]: any } }\n",
        .expect = &.{.{ .code = 0, .start = 28, .end = 29, .message = computed_name }},
    },
    .{
        .name = "index-signature/broken-member-in-class-method",
        .source = "class O { m() { class C { get [x: string]: any } } }\n",
        .expect = &.{.{ .code = 0, .start = 32, .end = 33, .message = computed_name }},
    },
    .{
        // `.js` 里同一个坏成员的锚点一样，外层同样不多一条恢复
        .name = "index-signature/broken-member-js",
        .source = "class C { *[x: string]: any }\n",
        .lang = .js,
        .expect = &.{.{ .code = 0, .start = 13, .end = 14, .message = computed_name }},
    },
    .{
        // 成员体自己的 `}` 不算类体的结尾：后面的成员与语句照常解析
        .name = "index-signature/broken-member-keeps-member-braces",
        .source = "with ({}) { class C { *[key: number](){return 1;} tail = 2; } let after = 3; }\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 27, .end = 28, .message = computed_name },
            .{ .code = 0, .start = 0, .end = 78, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 78, .message = with_not_supported },
        },
    },
    .{
        // 反面：body 里的 TS1071 沉默，同一个文件里 body 外的同一条照报 —— 报告点确实走到了
        .name = "index-signature/with-body-modifier",
        .module = true,
        .source = "class C { async [x: string]: any }\n" ++
            "with (o) { class C { async [x: string]: any } }\n",
        .expect = &.{
            .{ .code = 0, .start = 10, .end = 17, .message = index_signature_modifiers },
            .{ .code = 0, .start = 35, .end = 82, .message = with_strict },
            .{ .code = 2410, .start = 35, .end = 82, .message = with_not_supported },
        },
    },
    .{
        // 同一条对照用在 TS1206 上
        .name = "index-signature/with-body-decorator",
        .module = true,
        .source = "class C { @dec [x: string]: any }\n" ++
            "with (o) { class C { @dec [x: string]: any } }\n",
        .expect = &.{
            .{ .code = 0, .start = 10, .end = 14, .message = index_signature_decorator },
            .{ .code = 0, .start = 34, .end = 80, .message = with_strict },
            .{ .code = 2410, .start = 34, .end = 80, .message = with_not_supported },
        },
    },

    // ---- for 头里的 `!`：tsc 不接受，那里报的是分隔符那条 parse 级错误 ----
    // 确定赋值断言只在变量声明与 class 字段上成立；for 头没有这个位，tsc 在同一个标记
    // 上报 TS1005（`',' expected.`），所以这里跟着码而不是自造一条断言规则。
    .{
        .name = "for-head/definite-let",
        .source = "for (let a!: number = 0;;);\n",
        .expect = &.{.{ .code = 1005, .start = 10, .end = 11, .message = for_head_comma }},
    },
    .{
        .name = "for-head/definite-var",
        .source = "for (var a!: number = 0;;);\n",
        .expect = &.{.{ .code = 1005, .start = 10, .end = 11, .message = for_head_comma }},
    },
    .{
        // 声明位在 `of` 头里也一样
        .name = "for-head/definite-const-of",
        .source = "for (const a! of x);\n",
        .expect = &.{.{ .code = 1005, .start = 12, .end = 13, .message = for_head_comma }},
    },
    .{
        .name = "for-head/definite-const-init",
        .source = "for (const a! = 1;;);\n",
        .expect = &.{.{ .code = 1005, .start = 12, .end = 13, .message = for_head_comma }},
    },
    .{
        .name = "for-head/definite-let-in",
        .source = "for (let a! in x);\n",
        .expect = &.{.{ .code = 1005, .start = 10, .end = 11, .message = for_head_comma }},
    },
    .{
        // 解构掉的绑定位也要报，不比它前面的模式更可疑
        .name = "for-head/definite-destructuring",
        .source = "for (let [a]! of x);\n",
        .expect = &.{.{ .code = 1005, .start = 12, .end = 13, .message = for_head_comma }},
    },
    .{
        // 反面：声明与 class 字段上的同一条断言仍然成立
        .name = "for-head/declaration-keeps-assertion",
        .source = "let a!: number;\n",
        .expect = &.{},
    },
    .{
        // 同一个文件里两段同样的文本：声明位沉默、for 头照报 —— 闸门确实按语境走
        .name = "for-head/mixed-declaration-and-head",
        .source = "let a!: number;\nfor (let a!: number = 0;;);\n",
        .expect = &.{.{ .code = 1005, .start = 26, .end = 27, .message = for_head_comma }},
    },
    .{
        .name = "for-head/class-field-keeps-assertion",
        .source = "class C { a!: number }\n",
        .expect = &.{},
    },
    .{
        // 反面：初值里的后缀 `!` 是表达式，不是断言位
        .name = "for-head/initializer-keeps-postfix",
        .source = "for (let a = b!;;);\n",
        .expect = &.{},
    },
    .{
        // 反面：body 里继续按绑定位判，`using` 的表也照报它自己的那条
        .name = "for-head/with-body-parse-error",
        .module = true,
        .source = "with (o) { for (let a!: number = 0;;); }\n",
        .expect = &.{
            .{ .code = 1005, .start = 21, .end = 22, .message = for_head_comma },
            .{ .code = 0, .start = 0, .end = 40, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 40, .message = with_not_supported },
        },
    },
    .{
        // 共享 helper 的闸门还在：变量声明在 body 外照报、body 里沉默
        .name = "for-head/with-body-shared-gate-variable",
        .module = true,
        .source = "let a!: number = 1;\nwith (o) { let a!: number = 1; }\n",
        .expect = &.{
            .{ .code = 0, .start = 4, .end = 5, .message = definite_with_initializer },
            .{ .code = 0, .start = 20, .end = 52, .message = with_strict },
            .{ .code = 2410, .start = 20, .end = 52, .message = with_not_supported },
        },
    },
    .{
        // 同一条 helper 的 class 字段一侧，闸门也在
        .name = "for-head/with-body-shared-gate-class-field",
        .module = true,
        .source = "class C { a!: number = 1 }\nwith (o) { class C { a!: number = 1 } }\n",
        .expect = &.{
            .{ .code = 0, .start = 10, .end = 11, .message = definite_with_initializer },
            .{ .code = 0, .start = 27, .end = 66, .message = with_strict },
            .{ .code = 2410, .start = 27, .end = 66, .message = with_not_supported },
        },
    },
    .{
        // ambient 里没有 for 头，字段一侧照常沉默
        .name = "for-head/ambient-class-field",
        .source = "declare class C { a!: number }\n",
        .expect = &.{},
    },
    .{
        // `.js` 不走 TS 的断言分支，报的是本来就有的分隔符错误（tsc 在 js 里同样报 1005）
        .name = "for-head/js-is-separator-error",
        .source = "for (let a!: number = 0;;);\n",
        .lang = .js,
        .expect = &.{.{ .code = 0, .start = 10, .end = 11, .message = loop_initializer_expected }},
    },

    // ---- 无效的 meta 属性名：码只挂 TypeScript，短文案沿用上游 ----
    // tsc 在检查 JS 时也带 17012，但 yuku 的 ECMAScript 文法诊断沿用上游口径：code 0。
    .{
        // 非 ambient 的相邻语境：顶层、namespace、函数体、block、class 方法体与字段
        .name = "meta/property-positions",
        .module = true,
        .source = "const a = import.foo;\n" ++
            "namespace N { const b = import.foo; }\n" ++
            "function f() { return import.foo; }\n" ++
            "{ const c = import.foo; }\n" ++
            "class C { m() { return import.foo; } p = import.foo; }\n",
        .expect = &.{
            .{ .code = 17012, .start = 17, .end = 20, .message = import_property },
            .{ .code = 17012, .start = 53, .end = 56, .message = import_property },
            .{ .code = 17012, .start = 89, .end = 92, .message = import_property },
            .{ .code = 17012, .start = 115, .end = 118, .message = import_property },
            .{ .code = 17012, .start = 152, .end = 155, .message = import_property },
            .{ .code = 17012, .start = 170, .end = 173, .message = import_property },
        },
    },
    .{
        // ambient：`declare` 让这条语句自己成为 ambient，两条修饰符规则排在 17012 之前
        // （与 tsc 同序：1120 → 2714 → 17012）
        .name = "meta/property-ambient",
        .module = true,
        .source = "declare export default import.foo;\n",
        .expect = &.{
            .{ .code = 1120, .start = 0, .end = 7, .message = export_assignment_modifiers },
            .{
                .code = 2714,
                .start = 23,
                .end = 33,
                .message = export_assignment_expression,
            },
            .{ .code = 17012, .start = 30, .end = 33, .message = import_property },
        },
    },
    .{
        // 转义写法破坏 ECMAScript 的文法，但没有对应的 tsc 码。
        .name = "meta/property-legal-and-escaped",
        .module = true,
        .source = "const a = import.meta;\n" ++
            "const b = import.m\\u0065ta;\n" ++
            "function f() { return new.t\\u0061rget; }\n",
        .expect = &.{
            .{ .code = 0, .start = 40, .end = 49, .message = escaped_meta },
            .{ .code = 0, .start = 77, .end = 88, .message = escaped_target },
        },
    },
    .{
        // tag 起不了名字时 tsc 只报语法错：这条路不走 17012，节点也不造
        .name = "meta/property-without-a-name",
        .module = true,
        .source = "import.};\n",
        .expect = &.{
            .{
                .code = 0,
                .start = 7,
                .end = 8,
                .message = "'}' is not a valid meta-property for keyword 'import'",
            },
        },
    },
    .{
        // `new.foo` 是同一个 17012，只是关键字不同；放在函数里避开 `new.target` 的定位规则
        .name = "meta/property-new-in-function",
        .module = true,
        .source = "function f() { return new.foo; }\n",
        .expect = &.{.{ .code = 17012, .start = 26, .end = 29, .message = new_property }},
    },
    .{
        // `.js` 的同一形态只报文案：17012 是 TypeScript 那条规则的码，通用语义与上游
        // 来源的规则 code 0（tsc 的 `--allowJs` 带码，差异在码口径上是有意的）
        .name = "meta/property-js-unchecked",
        .source = "const a = import.foo;\n",
        .lang = .js,
        .module = false,
        .expect = &.{
            .{ .code = 0, .start = 17, .end = 20, .message = import_property },
        },
    },
    .{
        // `// @ts-check` 不改变这条：它在两处都只是同一份上游文案
        .name = "meta/property-js-checked",
        .source = "// @ts-check\nconst a = import.foo;\n",
        .lang = .js,
        .module = false,
        .expect = &.{
            .{ .code = 0, .start = 30, .end = 33, .message = import_property },
        },
    },
    .{
        // `with` 的 body 里语义层一条都不报：单语句 body、block、嵌套、函数体、
        // class 方法体、namespace 体都只剩 with 自己的那条
        .name = "meta/property-with-body",
        .module = true,
        .source = "with ({}) { { import.bogus; } }\n" ++
            "function f() { with ({}) import.bogus; }\n" ++
            "class C { m() { with ({}) import.bogus; } }\n" ++
            "namespace N { with ({}) import.bogus; }\n",
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 31, .message = with_strict },    .{ .code = 2410, .start = 0, .end = 31, .message = with_not_supported },
            .{ .code = 0, .start = 47, .end = 70, .message = with_strict },   .{ .code = 2410, .start = 47, .end = 70, .message = with_not_supported },
            .{ .code = 0, .start = 89, .end = 112, .message = with_strict },  .{ .code = 2410, .start = 89, .end = 112, .message = with_not_supported },
            .{ .code = 0, .start = 131, .end = 154, .message = with_strict }, .{ .code = 2410, .start = 131, .end = 154, .message = with_not_supported },
        },
    },
    .{
        // 单个语句 body 与双层 `with`：内层的条件、body 都不报，只有 body 之后的
        // `import.outside` 报
        .name = "meta/property-with-body-single-and-nested",
        .module = true,
        .source = "with ({}) { with ({}) import.bogus; } import.outside;\n",
        .expect = &.{
            .{ .code = 17012, .start = 45, .end = 52, .message = outside_property },
            .{ .code = 0, .start = 0, .end = 37, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 37, .message = with_not_supported },
            .{ .code = 0, .start = 12, .end = 35, .message = with_strict },
        },
    },
    .{
        // 闸门只压 body：`with` 的 object 不在 body 范围内，照报
        .name = "meta/property-with-object",
        .module = true,
        .source = "with (import.bogus) {}\n",
        .expect = &.{
            .{ .code = 17012, .start = 13, .end = 18, .message = bogus_property },
            .{ .code = 0, .start = 0, .end = 22, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 22, .message = with_not_supported },
        },
    },
    .{
        // 相反语境：body 里的错在 script 下一条都没有（连 with 自己的严格模式规则也不管）
        .name = "meta/property-with-body-script",
        .source = "with ({}) import.bogus;\n",
        .module = false,
        // 脚本不严格：TS1101 不来，TS2410 与严格模式无关，照报
        .expect = &.{.{ .code = 2410, .start = 0, .end = 23, .message = with_not_supported }},
    },
    .{
        // JS 的文法规则不受 with body 闸门约束。
        .name = "meta/property-with-body-js",
        .lang = .js,
        .source = "with ({}) import.foo;\n",
        .module = false,
        .expect = &.{.{ .code = 0, .start = 17, .end = 20, .message = import_property }},
    },
    .{
        // script 下 object 位置的同一形态照报，模块定位规则也照报
        .name = "meta/property-with-object-script",
        .source = "with (import.bogus) {}\n",
        .module = false,
        .expect = &.{
            .{ .code = 17012, .start = 13, .end = 18, .message = bogus_property },
            .{ .code = 2410, .start = 0, .end = 22, .message = with_not_supported },
        },
    },
    .{
        // checker 的 `new.target` 定位规则同样让位，body 外的那条照报
        .name = "meta/new-target-with-body",
        .module = true,
        .source = "with ({}) { const a = new.target; }\nnew.target;\n",
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 35, .message = with_strict },           .{ .code = 2410, .start = 0, .end = 35, .message = with_not_supported },
            .{ .code = 0, .start = 36, .end = 46, .message = new_target_placement },
        },
    },
    .{
        // 反面：body 里的 parse 级失败照报，语义层那一条才被压掉
        .name = "meta/property-with-body-parse-error",
        .module = true,
        .source = "with ({}) { import.}; }\n",
        .expect = &.{
            .{
                .code = 0,
                .start = 19,
                .end = 20,
                .message = "'}' is not a valid meta-property for keyword 'import'",
            },
            .{ .code = 0, .start = 0, .end = 23, .message = with_strict },
            .{ .code = 2410, .start = 0, .end = 23, .message = with_not_supported },
        },
    },
    // ---- heritage 子句的顺序与条数：tsc 两种顺序都读进树，规则在 checker 层 ----
    // `with` 的 body 里 binder 不跑，TS1172 / TS1173 / TS1174 在那里一条都不报；同一个
    // 文件里 body 外的同一条照报，闸门按位置分岔而不是没跑到。
    .{
        .name = "heritage/extends-after-implements",
        .source = "class C implements B extends A {}\n",
        .expect = &.{.{ .code = 1173, .start = 21, .end = 28, .message = extends_after_implements }},
    },
    .{
        .name = "heritage/extends-after-implements-ambient",
        .source = "declare class C implements B extends A {}\n",
        .expect = &.{.{ .code = 1173, .start = 29, .end = 36, .message = extends_after_implements }},
    },
    .{
        .name = "heritage/extends-after-implements-namespace",
        .source = "namespace N { class C implements B extends A {} }\n",
        .expect = &.{.{ .code = 1173, .start = 35, .end = 42, .message = extends_after_implements }},
    },
    .{
        .name = "heritage/extends-after-implements-function",
        .source = "function f() { class C implements B extends A {} }\n",
        .expect = &.{.{ .code = 1173, .start = 36, .end = 43, .message = extends_after_implements }},
    },
    .{
        .name = "heritage/extends-after-implements-block",
        .source = "{ class C implements B extends A {} }\n",
        .expect = &.{.{ .code = 1173, .start = 23, .end = 30, .message = extends_after_implements }},
    },
    .{
        .name = "heritage/extends-after-implements-class-method",
        .source = "class O { m() { class C implements B extends A {} } }\n",
        .expect = &.{.{ .code = 1173, .start = 37, .end = 44, .message = extends_after_implements }},
    },
    .{
        // body 里沉默，body 外照报 —— 两段同形，闸门确实走到了
        .name = "heritage/extends-after-implements-outside-and-inside",
        .module = true,
        .source = "class C implements B extends A {}\n" ++
            "with (o) { class D implements B extends A {} }\n",
        .expect = &.{
            .{ .code = 1173, .start = 21, .end = 28, .message = extends_after_implements },
            .{ .code = 0, .start = 34, .end = 80, .message = with_strict },
            .{ .code = 2410, .start = 34, .end = 80, .message = with_not_supported },
        },
    },
    .{
        .name = "heritage/extends-after-implements-with-body",
        .module = true,
        .source = "with (o) { class C implements B extends A {} }\n",
        .expect = &.{ .{ .code = 0, .start = 0, .end = 46, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 46, .message = with_not_supported } },
    },
    .{
        // 第二条 `extends` 子句：tsc 先报 already seen，不再叠 single class
        .name = "heritage/extends-clause-twice",
        .source = "class C extends A extends B {}\n",
        .expect = &.{.{ .code = 1172, .start = 18, .end = 25, .message = extends_clause_seen }},
    },
    .{
        // 一个类只报一条 heritage 规则：第一条子句的 single class 成立后，重复的
        // `extends` 不再叠一条，tsc 的 grammar check 报出第一条就返回
        .name = "heritage/extends-list-then-duplicate",
        .source = "class C extends A, B extends D {}\n",
        .expect = &.{.{ .code = 1174, .start = 19, .end = 20, .message = single_super_class }},
    },
    .{
        // 反过来：重复子句在前，它的列表里那几条不再报
        .name = "heritage/extends-duplicate-with-list",
        .source = "class C extends A extends B, C {}\n",
        .expect = &.{.{ .code = 1172, .start = 18, .end = 25, .message = extends_clause_seen }},
    },
    .{
        // 错位的 extends 后面再跟一条 extends：仍只报错位那一条
        .name = "heritage/misplaced-then-duplicate",
        .source = "class C implements I extends A extends B {}\n",
        .expect = &.{.{ .code = 1173, .start = 21, .end = 28, .message = extends_after_implements }},
    },
    .{
        .name = "heritage/extends-list",
        .source = "class C extends A, B {}\n",
        .expect = &.{.{ .code = 1174, .start = 19, .end = 20, .message = single_super_class }},
    },
    .{
        .name = "heritage/extends-list-ambient",
        .source = "declare class C extends A, B {}\n",
        .expect = &.{.{ .code = 1174, .start = 27, .end = 28, .message = single_super_class }},
    },
    .{
        .name = "heritage/extends-list-namespace",
        .source = "namespace N { class C extends A, B {} }\n",
        .expect = &.{.{ .code = 1174, .start = 33, .end = 34, .message = single_super_class }},
    },
    .{
        .name = "heritage/extends-list-function",
        .source = "function f() { class C extends A, B {} }\n",
        .expect = &.{.{ .code = 1174, .start = 34, .end = 35, .message = single_super_class }},
    },
    .{
        .name = "heritage/extends-list-block",
        .source = "{ class C extends A, B {} }\n",
        .expect = &.{.{ .code = 1174, .start = 21, .end = 22, .message = single_super_class }},
    },
    .{
        // 三条里只报一次，锚点是多出来那条的第一个标记（`B<C>` 只盖 `B`）
        .name = "heritage/extends-list-three",
        .source = "class C extends A, B<C>, D {}\n",
        .expect = &.{.{ .code = 1174, .start = 19, .end = 20, .message = single_super_class }},
    },
    .{
        .name = "heritage/extends-list-with-body",
        .module = true,
        .source = "with (o) { class C extends A, B {} }\n",
        .expect = &.{ .{ .code = 0, .start = 0, .end = 36, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 36, .message = with_not_supported } },
    },
    .{
        // `extends` 是 JS 语法，这条规则在 `.js` 里也成立
        .name = "heritage/extends-list-js",
        .source = "class C extends A, B {}\n",
        .lang = .js,
        .expect = &.{.{ .code = 1174, .start = 19, .end = 20, .message = single_super_class }},
    },
    .{
        // 反面：正常的顺序与合法的 implements 列表一条都不报
        .name = "heritage/legal-clauses",
        .source = "class C extends A implements I {}\nclass D implements A, B {}\n",
        .expect = &.{},
    },
    // ---- 子句条目位是表达式位：`null` / `true` / `this` / `new A()` 在这里首先是表达式，
    // tsc 读得出来、只是读出来的东西不是名字，报的是 2499 / 2500 而不是解析错 ----
    .{
        .name = "heritage/implements-literal",
        .source = "class C implements null {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 23, .message = only_implement }},
    },
    .{
        .name = "heritage/implements-boolean",
        .source = "class C implements true {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 23, .message = only_implement }},
    },
    .{
        .name = "heritage/implements-this",
        .source = "class C implements this {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 23, .message = only_implement }},
    },
    .{
        .name = "heritage/implements-new",
        .source = "class C implements new A() {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 26, .message = only_implement }},
    },
    .{
        .name = "heritage/implements-string",
        .source = "class C implements 's' {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 22, .message = only_implement }},
    },
    .{
        .name = "heritage/implements-array",
        .source = "class C implements [1] {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 22, .message = only_implement }},
    },
    .{
        // 正则字面量从共享起点进 heritage 表达式，节点不是名字链，报 TS2500
        .name = "heritage/implements-regex",
        .source = "class C implements /x/ {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 22, .message = only_implement }},
    },
    .{
        .name = "heritage/implements-regex-slash-assign",
        .source = "class C implements /=/ {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 22, .message = only_implement }},
    },
    .{
        .name = "heritage/implements-regex-chain",
        .source = "class C implements /x/.source {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 29, .message = only_implement }},
    },
    .{
        .name = "heritage/implements-type-arg-call",
        .source = "class C implements A.B<C>() {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 27, .message = only_implement }},
    },
    .{
        .name = "heritage/implements-non-null",
        .source = "class C implements A!.B {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 23, .message = only_implement }},
    },
    .{
        .name = "heritage/implements-tagged-template",
        .source = "class C implements A`x` {}\n",
        .expect = &.{.{ .code = 2500, .start = 19, .end = 23, .message = only_implement }},
    },
    .{
        // 接口侧共用同一份起点判据：正则进表达式后报 TS2499
        .name = "heritage/interface-extends-regex",
        .source = "interface I extends /x/ {}\n",
        .expect = &.{.{ .code = 2499, .start = 20, .end = 23, .message = only_extend }},
    },
    .{
        // 负例：带类型实参的限定名是节点形状上的名字链，和上面走同一条判定并沉默
        .name = "heritage/implements-qualified-type-args-silent",
        .source = "class C implements A.B<C> {}\n",
        .expect = &.{},
    },
    .{
        // `.js` 里整个 implements 类型不判，只剩子句自己的 TS8005
        .name = "heritage/implements-regex-js",
        .source = "class C implements /x/ {}\n",
        .lang = .js,
        .expect = &.{.{ .code = 8005, .start = 8, .end = 22, .message = implements_only_in_ts }},
    },
    .{
        .name = "heritage/interface-extends-literal",
        .source = "interface I extends null {}\n",
        .expect = &.{.{ .code = 2499, .start = 20, .end = 24, .message = only_extend }},
    },
    .{
        // 表达式位不再产出一条 tsc 没有的解析错误，TS1174 因此不再跟着让位
        .name = "heritage/extends-list-then-implements-literal",
        .source = "class C extends Object, Object implements null {}\n",
        .expect = &.{
            .{ .code = 1174, .start = 24, .end = 30, .message = single_super_class },
            .{ .code = 2500, .start = 42, .end = 46, .message = only_implement },
        },
    },
    .{
        // 同一条上多一条真解析错误：1174 是 checker grammar 规则、让位；2500 不是，照报
        .name = "heritage/implements-literal-parse-error",
        .source = "class C extends Object, Object implements null {}\nconst t = ;\n",
        .expect = &.{
            .{ .code = 2500, .start = 42, .end = 46, .message = only_implement },
            .{
                .code = 0,
                .start = 60,
                .end = 61,
                .message = "Expected an expression, but found ';'",
            },
        },
    },
    .{
        // `.js` 里整个 heritage 类型不判，只剩子句自己那条 TS8005
        .name = "heritage/implements-literal-js",
        .source = "class C implements null {}\n",
        .lang = .js,
        .expect = &.{.{ .code = 8005, .start = 8, .end = 23, .message = implements_only_in_ts }},
    },
    .{
        // 反面：读得出来且就是名字的条目沉默。它与上面几条走同一个判定，
        // 沉默的判据是节点形状（名字链），不是提前返回
        .name = "heritage/implements-and-extends-names",
        .source = "class C implements A.B<C> {}\ninterface I extends A.B {}\n",
        .expect = &.{},
    },
    // ---- 尾逗号：`extends A,` 后面没有子句项时 tsc 读成尾逗号（TS1009，锚在逗号上），
    // 不把类体当第二个父类。同一条规则在 `with` 的 body 里沉默，body 外照报 ----
    .{
        .name = "heritage/trailing-comma",
        .source = "class C extends A, {}\n",
        .expect = &.{.{ .code = 1009, .start = 17, .end = 18, .message = trailing_comma_not_allowed }},
    },
    .{
        .name = "heritage/trailing-comma-ambient",
        .source = "declare class C extends A, {}\n",
        .expect = &.{.{ .code = 1009, .start = 25, .end = 26, .message = trailing_comma_not_allowed }},
    },
    .{
        // 逗号后面跟着下一条子句：列表到此为止，同样是尾逗号
        .name = "heritage/trailing-comma-before-clause",
        .source = "class C extends A, implements I {}\n",
        .expect = &.{.{ .code = 1009, .start = 17, .end = 18, .message = trailing_comma_not_allowed }},
    },
    .{
        // `{}` 与类体同形：后面还跟着类体时它才是子句项，1174 落在第一个 `{}` 上
        .name = "heritage/trailing-comma-brace-entry",
        .source = "class C extends A, {} {}\n",
        .expect = &.{.{ .code = 1174, .start = 19, .end = 20, .message = single_super_class }},
    },
    .{
        // body 里沉默，body 外照报：同一个尾逗号两段同形，闸门按位置分岔
        .name = "heritage/trailing-comma-outside-and-inside",
        .module = true,
        .source = "class C extends A, {}\n" ++
            "with (o) { class D extends B, {} }\n",
        .expect = &.{
            .{ .code = 1009, .start = 17, .end = 18, .message = trailing_comma_not_allowed },
            .{ .code = 0, .start = 22, .end = 56, .message = with_strict },
            .{ .code = 2410, .start = 22, .end = 56, .message = with_not_supported },
        },
    },
    .{
        // 负例：缺 body 时 tsc 只剩那条期望，尾逗号让位（parsed 失败的类不报 grammar 规则）
        .name = "heritage/trailing-comma-no-body",
        .source = "class C extends A,\n",
        .expect = &.{
            .{ .code = 0, .start = 19, .end = 19, .message = class_body_expected },
        },
    },
    .{
        // 负例：同一个 `extends A, B` 加一个坏成员后 1174 让位给成员自己的解析错误
        .name = "heritage/trailing-comma-broken-member",
        .source = "class C extends A, B { m(;) {} }\n",
        .expect = &.{
            .{ .code = 0, .start = 25, .end = 26, .message = parameter_expected },
        },
    },
    // ---- 两种子句可以交替出现：tsc 的 `parseHeritageClauses` 一段一段读，顺序留给
    // class 级的 grammar check；第二条 `implements` 也只读进树 ----
    .{
        .name = "heritage/alternating-clauses",
        .source = "class C implements I extends A implements J {}\n",
        .expect = &.{.{ .code = 1173, .start = 21, .end = 28, .message = extends_after_implements }},
    },
    .{
        .name = "heritage/alternating-clauses-with-body",
        .module = true,
        .source = "with (o) { class C implements I extends A implements J {} }\n",
        .expect = &.{ .{ .code = 0, .start = 0, .end = 59, .message = with_strict }, .{ .code = 2410, .start = 0, .end = 59, .message = with_not_supported } },
    },

    // ---- 让位闸门：解析错误压掉 checker grammar，反向不压 ----
    // 每组都成对：parse 级那条带一条已标 checker_grammar 的噪声（它被压掉才证明
    // 闸门跑了），checker 级那条带一条解析错误（它消失才证明被压掉的是它）。
    .{
        .name = "gate/v81-private-binding",
        .source = "const #x = 1;\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 6, .end = 8, .message = "Private identifiers are not allowed in variable declarations." },
        },
    },
    .{
        .name = "gate/v99-for-head-assertion",
        .source = "class A {}\nclass B extends A, A {}\nfor (let x! of y) {}\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 1005, .start = 45, .end = 46, .message = "',' expected." },
        },
    },
    .{
        .name = "gate/o89-computed-default",
        .source = "const x = { [k] = 1 };\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 13, .end = 14, .message = "A computed property cannot have a default value without ':'" },
        },
    },
    .{
        .name = "gate/o103-named-default",
        .source = "const x = { \"a\" = 1 };\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 12, .end = 15, .message = "Only an identifier property can have a default value without ':'" },
        },
    },
    .{
        .name = "gate/l190-template-escape",
        .source = "class A {}\nclass B extends A, A {}\nconst t = `\\uZZZZ`;\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 46, .end = 52, .message = "Invalid escape sequence in an untagged template literal" },
        },
    },
    .{
        .name = "gate/l333-reserved-binding",
        .source = "var class = 1;\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 4, .end = 9, .message = "'class' is a reserved word and cannot be used as a binding identifier" },
        },
    },
    .{
        .name = "gate/p19-empty-parens",
        .source = "class A {}\nclass B extends A, A {}\nconst x = ();\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 45, .end = 47, .message = "Empty parentheses are only allowed as arrow function parameters" },
        },
    },
    .{
        .name = "gate/p24-paren-trailing-comma",
        .source = "const x = (1,);\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 10, .end = 14, .message = "A parenthesized expression cannot have a trailing comma" },
        },
    },
    .{
        .name = "gate/p31-paren-rest",
        .source = "const x = (...a);\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 11, .end = 15, .message = "A rest parameter is only allowed in arrow function parameters" },
        },
    },
    .{
        .name = "gate/j121-unclosed-element",
        .source = "class A {}\nclass B extends A, A {}\nconst x = <div>;\nconst q = /b/uv;\n",
        .lang = .tsx,
        .expect = &.{
            .{ .code = 0, .start = 69, .end = 69, .message = "JSX element 'div' has no corresponding closing tag." },
        },
    },
    .{
        .name = "gate/j143-mismatched-tag",
        .source = "class A {}\nclass B extends A, A {}\nconst x = <div></span>;\nconst q = /b/uv;\n",
        .lang = .tsx,
        .expect = &.{
            .{ .code = 0, .start = 52, .end = 56, .message = "Expected corresponding JSX closing tag for '<div>', but found '</span>'" },
        },
    },
    .{
        .name = "gate/j244-text-token",
        .source = "const x = <div>a > b</div>;\nconst q = /b/uv;\n",
        .lang = .tsx,
        .expect = &.{
            .{ .code = 0, .start = 17, .end = 18, .message = "Unexpected token '>' in JSX text" },
        },
    },
    .{
        .name = "gate/g116-unterminated",
        .source = "const q = /b/uv;\nclass A {}\nclass B extends A, A {}\nconst x = [\n",
        .expect = &.{
            .{ .code = 0, .start = 62, .end = 63, .message = "Unterminated array literal" },
        },
    },
    .{
        .name = "gate/g190-parens-in-binding",
        .source = "let [(a)] = x;\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 5, .end = 8, .message = "Parentheses are not allowed in binding patterns" },
        },
    },
    .{
        .name = "gate/g203-compound-default",
        .source = "let [a += 1] = x;\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 5, .end = 11, .message = "Only '=' can assign a default value in a destructuring pattern" },
        },
    },
    .{
        .name = "gate/g245-chain-binding",
        .source = "let [a?.b] = x;\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 5, .end = 9, .message = "Optional chaining is not allowed in binding patterns" },
        },
    },
    .{
        .name = "gate/g257-member-binding",
        .source = "let [a.b] = x;\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 5, .end = 8, .message = "Member expressions are not allowed in binding patterns" },
        },
    },
    .{
        .name = "gate/g268-assertion-binding",
        .source = "let [a!] = x;\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 5, .end = 7, .message = "Non-null and type assertions are not allowed in binding patterns" },
        },
    },
    .{
        .name = "gate/g361-element-binding",
        .source = "let [1] = x;\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 5, .end = 6, .message = "Binding patterns can only contain identifiers and nested patterns" },
        },
    },
    .{
        .name = "gate/g470-object-rest-pattern",
        .source = "let {...{a}} = x;\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 8, .end = 11, .message = "An object rest element cannot contain a binding pattern" },
        },
    },
    .{
        .name = "gate/g494-method-binding",
        .source = "let { m() {} } = x;\nconst q = /b/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 6, .end = 12, .message = "Methods are not allowed in destructuring patterns" },
        },
    },
    .{
        .name = "gate/v140-destructuring-initializer-alone",
        .source = "let [a];\n",
        .expect = &.{
            .{ .code = 0, .start = 4, .end = 7, .message = "A destructuring declaration must have an initializer." },
        },
    },
    .{
        .name = "gate/v140-destructuring-initializer-drops-with-parse-error",
        .source = "let [a];\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 22, .end = 23, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/v146-const-initializer-alone",
        .source = "const x;\n",
        .expect = &.{
            .{ .code = 0, .start = 6, .end = 7, .message = "'const' declarations must be initialized." },
        },
    },
    .{
        .name = "gate/v146-const-initializer-drops-with-parse-error",
        .source = "const x;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 22, .end = 23, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/v152-using-initializer-alone",
        .source = "using x;\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 6, .end = 7, .message = "'using' declarations must be initialized." },
        },
    },
    .{
        .name = "gate/v152-using-initializer-drops-with-parse-error",
        .source = "using x;\nconst tail = ;\n",
        .module = true,
        .expect = &.{
            .{ .code = 0, .start = 22, .end = 23, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/o186-private-outside-class-alone",
        .source = "const x = { #foo: 1 };\n",
        .expect = &.{
            .{ .code = 0, .start = 12, .end = 16, .message = "Private identifiers are not allowed outside class bodies." },
        },
    },
    .{
        .name = "gate/o186-private-outside-class-drops-with-parse-error",
        .source = "const x = { #foo: 1 };\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 36, .end = 37, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/l77-regexp-unknown-flag-alone",
        .source = "const r = /a/z;\n",
        .expect = &.{
            .{ .code = 0, .start = 13, .end = 14, .message = "Unknown regular expression flag 'z'" },
        },
    },
    .{
        .name = "gate/l77-regexp-unknown-flag-drops-with-parse-error",
        .source = "const r = /a/z;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 29, .end = 30, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/l83-regexp-duplicate-flag-alone",
        .source = "const r = /a/gg;\n",
        .expect = &.{
            .{ .code = 0, .start = 14, .end = 15, .message = "Duplicate regular expression flag 'g'" },
        },
    },
    .{
        .name = "gate/l83-regexp-duplicate-flag-drops-with-parse-error",
        .source = "const r = /a/gg;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 30, .end = 31, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/l89-regexp-unicode-mode-alone",
        .source = "const r = /a/uv;\n",
        .expect = &.{
            .{ .code = 0, .start = 14, .end = 15, .message = "The Unicode (u) flag and the Unicode Sets (v) flag cannot be set simultaneously." },
        },
    },
    .{
        .name = "gate/l89-regexp-unicode-mode-drops-with-parse-error",
        .source = "const r = /a/uv;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 30, .end = 31, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/l344-yield-binding-alone",
        .source = "function* g() { let yield = 1; }\n",
        .expect = &.{
            .{ .code = 1212, .start = 20, .end = 25, .message = "Identifier expected. 'yield' is a reserved word in strict mode." },
        },
    },
    .{
        .name = "gate/l344-yield-binding-drops-with-parse-error",
        .source = "function* g() { let yield = 1; }\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 46, .end = 47, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/l352-await-binding-alone",
        .source = "async function f() { let await = 1; }\n",
        .expect = &.{
            .{ .code = 1359, .start = 25, .end = 30, .message = "Identifier expected. 'await' is a reserved word that cannot be used here." },
        },
    },
    .{
        .name = "gate/l352-await-binding-drops-with-parse-error",
        .source = "async function f() { let await = 1; }\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 51, .end = 52, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/p63-arrow-rest-order-alone",
        .source = "const f = (...a, b, c) => 1;\n",
        .expect = &.{
            .{ .code = 0, .start = 11, .end = 15, .message = "A rest parameter must be last in a parameter list." },
        },
    },
    .{
        .name = "gate/p63-arrow-rest-order-drops-with-parse-error",
        .source = "const f = (...a, b, c) => 1;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 42, .end = 43, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/p76-arrow-rest-comma-alone",
        .source = "const f = (...a,) => 1;\n",
        .expect = &.{
            .{ .code = 1013, .start = 15, .end = 16, .message = "A rest parameter or binding pattern may not have a trailing comma." },
        },
    },
    .{
        .name = "gate/p76-arrow-rest-comma-drops-with-parse-error",
        .source = "const f = (...a,) => 1;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 37, .end = 38, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g96-rest-property-name-alone",
        .source = "let {...a: b} = x;\n",
        .expect = &.{
            .{ .code = 0, .start = 11, .end = 12, .message = "A rest element cannot have a property name." },
        },
    },
    .{
        .name = "gate/g96-rest-property-name-drops-with-parse-error",
        .source = "let {...a: b} = x;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 32, .end = 33, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g137-cover-initialized-alone",
        .source = "const x = { a = 1 };\n",
        .expect = &.{
            .{ .code = 0, .start = 12, .end = 17, .message = "An '=' can only follow a property name when the containing object literal is part of a destructuring pattern." },
        },
    },
    .{
        .name = "gate/g137-cover-initialized-drops-with-parse-error",
        .source = "const x = { a = 1 };\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 34, .end = 35, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g232-rest-initializer-alone",
        .source = "let [...a = 1] = x;\n",
        .expect = &.{
            .{ .code = 0, .start = 5, .end = 13, .message = "A rest element cannot have an initializer." },
        },
    },
    .{
        .name = "gate/g232-rest-initializer-drops-with-parse-error",
        .source = "let [...a = 1] = x;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 33, .end = 34, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g428-rest-order-binding-alone",
        .source = "const [...a, b] = x;\n",
        .expect = &.{
            .{ .code = 0, .start = 7, .end = 11, .message = "A rest element must be last in a destructuring pattern." },
        },
    },
    .{
        .name = "gate/g428-rest-order-binding-drops-with-parse-error",
        .source = "const [...a, b] = x;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 34, .end = 35, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g434-rest-comma-binding-alone",
        .source = "const [...a,] = x;\n",
        .expect = &.{
            .{ .code = 0, .start = 6, .end = 13, .message = "A rest element cannot have a trailing comma" },
        },
    },
    .{
        .name = "gate/g434-rest-comma-binding-drops-with-parse-error",
        .source = "const [...a,] = x;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 32, .end = 33, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/j352-empty-attribute-alone",
        .source = "const x = <div a={} />;\n",
        .lang = .tsx,
        .expect = &.{
            .{ .code = 0, .start = 17, .end = 19, .message = "A JSX attribute value cannot be an empty expression" },
        },
    },
    .{
        .name = "gate/j352-empty-attribute-drops-with-parse-error",
        .source = "const tail = ;\nconst x = <div a={} />;\n",
        .lang = .tsx,
        .expect = &.{
            .{ .code = 0, .start = 13, .end = 14, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g203-compound-assignment-keeps-point-with-parse-error",
        .source = "([a += 1] = x);\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 2, .end = 8, .message = "Only '=' can assign a default value in a destructuring pattern" },
            .{ .code = 0, .start = 29, .end = 30, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g232-rest-assignment-keeps-point-with-parse-error",
        .source = "([...a = 1] = x);\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 2, .end = 10, .message = "A rest element cannot have an initializer." },
            .{ .code = 0, .start = 31, .end = 32, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g245-optional-write-keeps-point-with-parse-error",
        .source = "a?.b = 1;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 2779, .start = 0, .end = 4, .message = "The left-hand side of an assignment expression may not be an optional property access." },
            .{ .code = 0, .start = 23, .end = 24, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g277-assertion-target-keeps-point-with-parse-error",
        .source = "(a + b)! = x;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 8, .message = "The left-hand side of an assignment expression must be a variable or a property access." },
            .{ .code = 0, .start = 27, .end = 28, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g302-parenthesized-target-keeps-point-with-parse-error",
        .source = "((a + b)) = 1;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 9, .message = "A parenthesized assignment target must be a variable or a property access" },
            .{ .code = 0, .start = 28, .end = 29, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g361-literal-target-keeps-point-with-parse-error",
        .source = "1 = 2;\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 0, .end = 1, .message = "The left-hand side of an assignment expression must be a variable or a property access." },
            .{ .code = 0, .start = 20, .end = 21, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g428-rest-order-assignment-keeps-point-with-parse-error",
        .source = "let a, b; [...a, b] = [];\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 11, .end = 15, .message = "A rest element must be last in a destructuring pattern." },
            .{ .code = 0, .start = 39, .end = 40, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g470-object-rest-assignment-keeps-point-with-parse-error",
        .source = "({...{a}} = x);\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 5, .end = 8, .message = "An object rest element cannot contain a binding pattern" },
            .{ .code = 0, .start = 29, .end = 30, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "gate/g494-method-assignment-keeps-point-with-parse-error",
        .source = "({ m() {} } = x);\nconst tail = ;\n",
        .expect = &.{
            .{ .code = 0, .start = 3, .end = 9, .message = "Methods are not allowed in destructuring patterns" },
            .{ .code = 0, .start = 31, .end = 32, .message = "Expected an expression, but found ';'" },
        },
    },
    // heritage 位的 `super` 缺后缀时 tsc 只报自己那条、`super` 节点留在子句上：类照常进树，
    // 位置规则 TS2500 / TS2499 盖住 `super`，后面的重名也照报。节点丢了整个类会从树上消失。
    .{
        .name = "heritage/implements-super-keeps-the-class",
        .source = "class C implements super {}\nlet C;\n",
        .expect = &.{
            .{ .code = 2300, .start = 6, .end = 7, .message = "Duplicate identifier 'C'." },
            .{ .code = 0, .start = 25, .end = 26, .message = "'super' must be followed by an argument list or member access." },
            .{ .code = 2500, .start = 19, .end = 24, .message = "A class can only implement an identifier/qualified-name with optional" ++ " type arguments." },
            .{ .code = 2300, .start = 32, .end = 33, .message = "Duplicate identifier 'C'." },
        },
    },
    .{
        .name = "heritage/interface-extends-super-keeps-the-interface",
        .source = "interface I extends super {}\n",
        .expect = &.{
            .{ .code = 0, .start = 26, .end = 27, .message = "'super' must be followed by an argument list or member access." },
            .{ .code = 2499, .start = 20, .end = 25, .message = "An interface can only extend an identifier/qualified-name with" ++ " optional type arguments." },
        },
    },
    .{
        // `extends` 位同样读 `super` 节点：类与它后面的声明都在树里
        .name = "heritage/extends-super-keeps-the-class",
        .source = "class C extends super {}\nlet C;\n",
        .expect = &.{
            .{ .code = 2300, .start = 6, .end = 7, .message = "Duplicate identifier 'C'." },
            .{ .code = 0, .start = 22, .end = 23, .message = "'super' must be followed by an argument list or member access." },
            .{ .code = 2300, .start = 29, .end = 30, .message = "Duplicate identifier 'C'." },
        },
    },
    // 没有声明的 export 声明：TS1206 只在那条模块元素规则（TS1233）真的报出来时让位。
    // `.js` 的 TS1206 是 parser 报的，命名空间里报的是 TS1194，顶层文件里一条位置规则都
    // 不成立——这三处 TS1206 都照报。
    .{
        .name = "decorator/js-block-bare-export-keeps-1206",
        .source = "{ @dec export {}; }\n",
        .lang = .js,
        .expect = &.{
            .{ .code = 1206, .start = 2, .end = 6, .message = "Decorators are not valid here." },
            .{ .code = 1474, .start = 2, .end = 3, .message = "An export declaration can only be used at the top level of a module." },
        },
    },
    .{
        // 真解析错让 checker 的 TS1474 退场，parser 的 TS1206 留下（tsc 的 sync 同形）
        .name = "decorator/js-block-bare-export-keeps-1206-with-parse-error",
        .source = "{ @dec export {}; }\nconst t = ;\n",
        .lang = .js,
        .expect = &.{
            .{ .code = 1206, .start = 2, .end = 6, .message = "Decorators are not valid here." },
            .{ .code = 0, .start = 30, .end = 31, .message = "Expected an expression, but found ';'" },
        },
    },
    .{
        .name = "decorator/ts-top-level-bare-export-keeps-1206",
        .source = "@dec export {};\n",
        .module = true,
        .expect = &.{
            .{ .code = 1206, .start = 0, .end = 1, .message = "Decorators are not valid here." },
        },
    },
    .{
        .name = "decorator/js-top-level-bare-export-keeps-1206",
        .source = "@dec export {};\n",
        .lang = .js,
        .module = true,
        .expect = &.{
            .{ .code = 1206, .start = 0, .end = 4, .message = "Decorators are not valid here." },
        },
    },
    .{
        .name = "decorator/namespace-bare-export-keeps-1206",
        .source = "namespace N { @d export {}; }\n",
        .expect = &.{
            .{ .code = 1206, .start = 14, .end = 15, .message = "Decorators are not valid here." },
            .{ .code = 1194, .start = 17, .end = 27, .message = "Export declarations are not permitted in a namespace." },
        },
    },
    .{
        // 反面：模块元素规则 TS1233 报出来了，同一个 `@` 上 TS1206 让位
        .name = "decorator/ts-block-bare-export-yields-to-1233",
        .source = "{ @dec export {}; }\n",
        .expect = &.{
            .{ .code = 1233, .start = 2, .end = 3, .message = "An export declaration can only be used at the top level of a namespace or module." },
        },
    },
    // `default` 后面起不了表达式的标记：普通入口与装饰器 / `declare` 入口走同一条分类，
    // TS1109 落在那个标记上，TS1319 的语句范围只到 `default` 为止。
    .{
        .name = "default-export/missing-expression-in-namespace",
        .source = "namespace N { export default const z = 1; }\n",
        .expect = &.{
            .{ .code = 1319, .start = 14, .end = 28, .message = "A default export can only be used in an ECMAScript-style module." },
            .{ .code = 1109, .start = 29, .end = 34, .message = "Expression expected." },
        },
    },
    .{
        .name = "default-export/missing-expression-decorated-in-namespace",
        .source = "namespace N { @d export default const z = 1; }\n",
        .expect = &.{
            .{ .code = 1319, .start = 14, .end = 31, .message = "A default export can only be used in an ECMAScript-style module." },
            .{ .code = 1109, .start = 32, .end = 37, .message = "Expression expected." },
        },
    },
    .{
        // 反面：`null` 起得了表达式，分类不成立，只留位置规则
        .name = "default-export/reserved-expression-keeps-the-plain-path",
        .source = "namespace N { export default null; }\n",
        .expect = &.{
            .{ .code = 1319, .start = 14, .end = 34, .message = "A default export can only be used in an ECMAScript-style module." },
        },
    },
    .{
        // `if` 起得了语句：缺表达式停在标记上，后面的 if 语句归语句解析，
        // 块里的两个 `q` 才建得出来，重名诊断跟着回来
        .name = "default-export/missing-expression-followed-by-if",
        .source = "namespace N { export default if (1) { let q; let q; } }\n",
        .expect = &.{
            .{ .code = 1319, .start = 14, .end = 28, .message = "A default export can only be used in an ECMAScript-style module." },
            .{ .code = 1109, .start = 29, .end = 31, .message = "Expression expected." },
            .{ .code = 2451, .start = 42, .end = 43, .message = "Cannot redeclare block-scoped variable 'q'." },
            .{ .code = 2451, .start = 49, .end = 50, .message = "Cannot redeclare block-scoped variable 'q'." },
        },
    },
    .{
        // 反面：`else` 起不了语句，标记仍由缺表达式那条吃掉，只报一次 TS1109
        .name = "default-export/missing-expression-followed-by-else",
        .source = "namespace N { export default else; }\n",
        .expect = &.{
            .{ .code = 1319, .start = 14, .end = 34, .message = "A default export can only be used in an ECMAScript-style module." },
            .{ .code = 1109, .start = 29, .end = 33, .message = "Expression expected." },
        },
    },
    .{
        // 后缀存在但读不成：整条 heritage 表达式失败，类不进树，`let C` 也不被提到顶层
        .name = "heritage/super-suffix-failure-drops-the-class",
        .source = "class C implements super({}\nlet C;\n",
        .expect = &.{
            .{ .code = 0, .start = 28, .end = 31, .message = "Expected ')' to close the call arguments, but found 'let'" },
        },
    },
    .{
        // 反面：`super` 真缺后缀时仍补节点，类与第二个 `C` 的重名都成立
        .name = "heritage/super-without-suffix-keeps-the-class",
        .source = "class C implements super {}\nlet C;\n",
        .expect = &.{
            .{ .code = 2300, .start = 6, .end = 7, .message = "Duplicate identifier 'C'." },
            .{ .code = 0, .start = 25, .end = 26, .message = "'super' must be followed by an argument list or member access." },
            .{ .code = 2500, .start = 19, .end = 24, .message = "A class can only implement an identifier/qualified-name with optional type arguments." },
            .{ .code = 2300, .start = 32, .end = 33, .message = "Duplicate identifier 'C'." },
        },
    },
    .{
        // 断言写位不是左值：tsc 在赋值符上报 parse 级 "';' expected."，同文件
        // 的 grammar 规则（这里是 heritage 的 TS1174）让位
        .name = "write-target/assertion-grades-parse",
        .source = "let x;\nx as any = 1;\nclass C extends Object, Object {}\n",
        .expect = &.{
            .{ .code = 1005, .start = 16, .end = 17, .message = "';' expected." },
        },
    },
    .{
        // 复合赋值的左边是 await 表达式，同样不是左值：parse 判档，1174 让位
        .name = "write-target/compound-await-grades-parse",
        .source = "async function f() {\n  await x += 1;\n}\n" ++
            "class C extends Object, Object {}\n",
        .expect = &.{
            .{ .code = 0, .start = 23, .end = 30, .message = "The left-hand side of an assignment expression must be a variable or a property access." },
        },
    },
    .{
        // 反面：调用是左值，非法目标归 binder，文件闸门不打开，1174 保住
        .name = "write-target/compound-call-stays-binder",
        .source = "function f() {\n  f() += 1;\n}\n" ++
            "class C extends Object, Object {}\n",
        .expect = &.{
            .{ .code = 0, .start = 17, .end = 20, .message = "The left-hand side of an assignment expression must be a variable or a property access." },
            .{ .code = 1174, .start = 53, .end = 59, .message = "Classes can only extend a single class." },
        },
    },
    .{
        // 反面：括号包住的组合仍是左值形态，归 binder，1174 保住
        .name = "write-target/compound-parenthesized-stays-binder",
        .source = "function f() {\n  (x + y) += 1;\n}\n" ++
            "class C extends Object, Object {}\n",
        .expect = &.{
            .{ .code = 0, .start = 17, .end = 24, .message = "The left-hand side of an assignment expression must be a variable or a property access." },
            .{ .code = 1174, .start = 57, .end = 63, .message = "Classes can only extend a single class." },
        },
    },
};

// 失败的一条 heritage 条目不能让类从树上消失：`implements super` 的表达式是 `super`
// 节点本身（tsc 的树同形），第二个 `C` 的重名诊断因此还能成立。
test "a failed heritage entry keeps its class in the tree" {
    var tree = try parseChecked("class C implements super {}\nlet C;\n");
    defer tree.deinit();
    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 2), body.len);
    try expectNodeTag(&tree, body[0], .class);
    try expectNodeTag(&tree, body[1], .variable_declaration);
    // 子句里的那一项是 `super`，不是缺项：TS2500 的 span 由它自己给出
    const implements = tree.data(body[0]).class.implements;
    const entries = tree.extra(implements);
    try testing.expectEqual(@as(usize, 1), entries.len);
    const entry = entries[0];
    try expectNodeTag(&tree, entry, .ts_class_implements);
    const expression = tree.data(entry).ts_class_implements.expression;
    try expectNodeTag(&tree, expression, .super);
    try testing.expectEqual(@as(u32, 19), tree.span(expression).start);
    try testing.expectEqual(@as(u32, 24), tree.span(expression).end);
}

// 后缀存在但读不成时，fallback 不能补 `super` 节点：补出来的类会停在空 body 上，
// 后面的 `let C` 被提到顶层，造出 tsc 没有的伪重名。
test "a broken super suffix does not fabricate a class body" {
    var tree = try parseChecked("class C implements super({}\nlet C;\n");
    defer tree.deinit();
    // 类与 `let C` 都不进 program：heritage 表达式失败后语句边界停在 `let` 之前
    try testing.expectEqual(@as(usize, 0), tree.extra(tree.data(tree.root).program.body).len);
    // 唯一诊断是后缀自己那条解析错；没有 2500，也没有伪重名
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expect(tree.diagnostics.items[0].parse_error);
    try testing.expectEqual(@as(u32, 28), tree.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 31), tree.diagnostics.items[0].span.end);
}

// 缺表达式的默认导出停在 `default` 末尾；`if` 起得了语句，整条 if 与块里的声明
// 必须归下一条语句，块里的两个 `q` 都在树里，重名诊断才成立。
test "a missing default expression leaves the next if to the statement parser" {
    var tree = try parseChecked("namespace N { export default if (1) { let q; let q; } }\n");
    defer tree.deinit();
    const statement = tree.extra(tree.data(tree.root).program.body)[0];
    const module = tree.data(statement).ts_module_declaration;
    const statements = tree.extra(tree.data(module.body).ts_module_block.body);
    try testing.expectEqual(@as(usize, 2), statements.len);
    try expectNodeTag(&tree, statements[0], .export_default_declaration);
    try expectNodeTag(&tree, statements[1], .if_statement);
    const if_statement = tree.data(statements[1]).if_statement;
    const block = tree.data(if_statement.consequent).block_statement;
    const block_statements = tree.extra(block.body);
    try testing.expectEqual(@as(usize, 2), block_statements.len);
    var declarations: usize = 0;
    for (block_statements) |item| {
        if (std.meta.activeTag(tree.data(item)) == .variable_declaration) declarations += 1;
    }
    try testing.expectEqual(@as(usize, 2), declarations);
    // 1319 与 1109 之外两个 `q` 的声明位各一条重名诊断（tsc 首、次两位都报）
    try testing.expectEqual(@as(usize, 4), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u32, 42), tree.diagnostics.items[2].span.start);
    try testing.expectEqual(@as(u32, 49), tree.diagnostics.items[3].span.start);
}

test "a missing default expression separates async expressions from exported functions" {
    const cases = [_]struct { source: []const u8, tags: []const ast.NodeTag }{
        .{ .source = "export default export async;", .tags = &.{ .export_default_declaration, .expression_statement } },
        .{ .source = "export default export async /*\n*/ function f() {}", .tags = &.{ .export_default_declaration, .expression_statement, .function } },
        .{ .source = "export default export async /* c */ function f() {}", .tags = &.{ .export_default_declaration, .export_named_declaration } },
    };
    for (cases) |case| {
        var tree = try parseChecked(case.source);
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diagnostic = tree.diagnostics.items[0];
        try testing.expectEqual(@as(u16, 1109), diagnostic.code);
        try testing.expect(diagnostic.parse_error);
        try testing.expectEqual(ast.Span{ .start = 15, .end = 21 }, diagnostic.span);
        const statements = tree.extra(tree.data(tree.root).program.body);
        try testing.expectEqual(case.tags.len, statements.len);
        for (statements, case.tags) |statement, tag| {
            try testing.expectEqual(tag, std.meta.activeTag(tree.data(statement)));
        }
        const next = tree.data(statements[1]);
        // 否定分支保留 `async` 表达式；肯定分支保留完整导出与函数的 async 标志。
        if (next == .expression_statement) {
            try expectNodeTag(&tree, next.expression_statement.expression, .identifier_reference);
            try testing.expectEqual(ast.Span{ .start = 22, .end = 27 }, tree.span(next.expression_statement.expression));
        } else {
            const declaration = next.export_named_declaration.declaration;
            try expectNodeTag(&tree, declaration, .function);
            try testing.expect(tree.data(declaration).function.async);
        }
    }
}

test "nested class modifiers keep their token placement and grammar gate" {
    const cases = [_]struct { source: []const u8, start: ?u32, abstract: bool, decorated: bool }{
        .{ .source = "{ abstract declare class C {} }", .start = null, .abstract = true, .decorated = false },
        .{ .source = "{ declare abstract class C {} }", .start = 2, .abstract = true, .decorated = false },
        .{ .source = "{ @dec declare class C {} }", .start = 7, .abstract = false, .decorated = true },
        .{ .source = "{ @dec declare class C {} }\nconst t = ;", .start = null, .abstract = false, .decorated = true },
    };
    for (cases) |case| {
        var tree = try parseChecked(case.source);
        defer tree.deinit();
        const block = tree.extra(tree.data(tree.root).program.body)[0];
        const declaration = tree.extra(tree.data(block).block_statement.body)[0];
        try expectNodeTag(&tree, declaration, .class);
        const data = tree.data(declaration).class;
        try testing.expect(data.declare);
        try testing.expectEqual(case.abstract, data.abstract);
        try testing.expectEqual(case.decorated, data.decorators.len != 0);
        var actual: ?u32 = null;
        var has_parse_error = false;
        for (tree.diagnostics.items) |diagnostic| {
            has_parse_error = has_parse_error or diagnostic.parse_error;
            if (diagnostic.code != 1184) continue;
            try testing.expectEqual(@as(?u32, null), actual);
            actual = diagnostic.span.start;
            try testing.expectEqual(diagnostic.span.start + 7, diagnostic.span.end);
            try testing.expect(diagnostic.checker_grammar);
        }
        try testing.expectEqual(case.start, actual);
        try testing.expectEqual(case.start == null and case.decorated, has_parse_error);
    }
}

test "a heritage entry reads what it stands for and classifies by shape" {
    const ast_heritage = struct {
        fn first(tree: *const ast.Tree) ast.NodeIndex {
            for (tree.nodes.items(.data)) |data| switch (data) {
                .ts_class_implements => |entry| return entry.expression,
                .ts_interface_heritage => |entry| return entry.expression,
                else => {},
            };
            return .null;
        }
    };
    // 正向：字面量读成字面量节点，名字读成标识符——两种都走同一条 2499 / 2500 判定，
    // 沉默与报错的分岔来自节点形状本身，不是判定之前就返回
    const cases = [_]struct {
        source: []const u8,
        code: u16,
        tag: ast.NodeTag,
    }{
        .{ .source = "class C implements null {}\n", .code = 2500, .tag = .null_literal },
        .{ .source = "class C implements true {}\n", .code = 2500, .tag = .boolean_literal },
        .{ .source = "class C implements this {}\n", .code = 2500, .tag = .this_expression },
        .{ .source = "class C implements new A() {}\n", .code = 2500, .tag = .new_expression },
        .{ .source = "interface I extends null {}\n", .code = 2499, .tag = .null_literal },
        .{ .source = "class C implements A {}\n", .code = 0, .tag = .identifier_reference },
        .{ .source = "class C implements A.B {}\n", .code = 0, .tag = .member_expression },
    };
    for (cases) |case| {
        var tree = try parseChecked(case.source);
        defer tree.deinit();
        const entry = ast_heritage.first(&tree);
        try testing.expect(entry != .null);
        try testing.expectEqual(case.tag, std.meta.activeTag(tree.data(entry)));
        try testing.expectEqual(@as(usize, if (case.code == 0) 0 else 1), tree.diagnostics.items.len);
        if (case.code != 0) try testing.expectEqual(case.code, tree.diagnostics.items[0].code);
    }
}

test "a regex heritage entry reports 2500 and a qualified name stays silent by shape" {
    // 正向：正则从共享起点进入 heritage 表达式，条目节点是 regexp_literal，判定报 2500。
    var reported = try parseChecked("class C implements /x/ {}\n");
    defer reported.deinit();
    try testing.expectEqual(@as(usize, 1), reported.diagnostics.items.len);
    const diagnostic = reported.diagnostics.items[0];
    try testing.expectEqual(@as(u16, 2500), diagnostic.code);
    try testing.expectEqual(@as(u32, 19), diagnostic.span.start);
    try testing.expectEqual(@as(u32, 22), diagnostic.span.end);
    try testing.expectEqualStrings(only_implement, diagnostic.message);
    const body = reported.extra(reported.data(reported.root).program.body);
    const cls = reported.data(body[0]).class;
    const entries = reported.extra(cls.implements);
    try testing.expectEqual(@as(usize, 1), entries.len);
    const expression = reported.data(entries[0]).ts_class_implements.expression;
    try testing.expectEqual(ast.NodeTag.regexp_literal, std.meta.activeTag(reported.data(expression)));

    // 负向：限定名带类型实参同样读到 heritage 条目并留下名字链 + 类型实参节点，
    // 沉默来自节点形状（isEntityNameExpression 一侧），不是判定前提前返回。
    var silent = try parseChecked("class C implements A.B<C> {}\n");
    defer silent.deinit();
    try testing.expectEqual(@as(usize, 0), silent.diagnostics.items.len);
    const silent_body = silent.extra(silent.data(silent.root).program.body);
    const silent_cls = silent.data(silent_body[0]).class;
    const silent_entries = silent.extra(silent_cls.implements);
    try testing.expectEqual(@as(usize, 1), silent_entries.len);
    const entry = silent.data(silent_entries[0]).ts_class_implements;
    try testing.expectEqual(ast.NodeTag.member_expression, std.meta.activeTag(silent.data(entry.expression)));
    try testing.expect(entry.type_arguments != .null);
}

test "the coded rules report the diagnostics tsc reports for them" {
    for (coded_cases ++ parser_code_cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{
            .lang = case.lang,
            .source_type = if (case.module) .module else .script,
        });
        defer tree.deinit();
        _ = try parser.semantic.analyze(&tree, .{ .check = true });

        if (tree.diagnostics.items.len != case.expect.len) {
            std.debug.print("{s}: {d} diagnostics, expected {d}\n", .{
                case.name, tree.diagnostics.items.len, case.expect.len,
            });
            for (tree.diagnostics.items) |d| {
                std.debug.print("  {d} {d}..{d} {s}\n", .{ d.code, d.span.start, d.span.end, d.message });
            }
            return error.UnexpectedDiagnosticCount;
        }
        for (tree.diagnostics.items, case.expect) |diagnostic, expected| {
            if (diagnostic.code != expected.code or diagnostic.span.start != expected.start or
                diagnostic.span.end != expected.end or
                !std.mem.eql(u8, diagnostic.message, expected.message))
            {
                std.debug.print("{s}: {d} {d}..{d} {s}, expected {d} {d}..{d} {s}\n", .{
                    case.name,
                    diagnostic.code,
                    diagnostic.span.start,
                    diagnostic.span.end,
                    diagnostic.message,
                    expected.code,
                    expected.start,
                    expected.end,
                    expected.message,
                });
                return error.UnexpectedDiagnostic;
            }
            // TS1172 / TS1173 / TS1174 / TS1009 是 tsc 的 checker grammar 规则，tsc 把它们
            // 放在 semantic 诊断里（`with` 的 body 里 binder 不跑，文件有语法错误时也不报）：
            // 层不是 parse 的 syntax，退回语法层会让下游把 grammar 规则当成 parse 错。
            switch (diagnostic.code) {
                1009, 1172, 1173, 1174 => try testing.expectEqual(
                    ast.Layer.semantic,
                    diagnostic.layer,
                ),
                else => {},
            }
        }
    }
}

// TS2491 的两侧都走各自的语境闸门：正例的结构在失败前已经把图案建出来，负例的
// 图案同样在树里，沉默来自 for-of、`with` 的 body、JS 规则档或解析错误让位，
// 不是解析在到达判定前提前返回。
test "ts2491 fires only on for-in destructuring heads and honors its gates" {
    var reported = try parser.parse(
        testing.allocator,
        "declare const a: any;\nfor ([a?.b] in a) {}\n",
        .{ .lang = .ts },
    );
    defer reported.deinit();
    _ = try parser.semantic.analyze(&reported, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), reported.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2491), reported.diagnostics.items[0].code);
    const reported_body = reported.extra(reported.data(reported.root).program.body);
    try expectNodeTag(&reported, reported.data(reported_body[1]).for_in_statement.left, .array_pattern);

    var declared = try parser.parse(
        testing.allocator,
        "declare const a: any;\nfor (const [x] in a) {}\n",
        .{ .lang = .ts },
    );
    defer declared.deinit();
    _ = try parser.semantic.analyze(&declared, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), declared.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2491), declared.diagnostics.items[0].code);
    const declared_body = declared.extra(declared.data(declared.root).program.body);
    const declaration = declared.data(declared_body[1]).for_in_statement.left;
    try expectNodeTag(&declared, declaration, .variable_declaration);
    const declarator = declared.extra(declared.data(declaration).variable_declaration.declarators)[0];
    try expectNodeTag(&declared, declared.data(declarator).variable_declarator.id, .array_pattern);

    var for_of = try parser.parse(
        testing.allocator,
        "for ([a?.b] of a) {}\nfor ({x: y} of a) {}\n",
        .{ .lang = .ts },
    );
    defer for_of.deinit();
    _ = try parser.semantic.analyze(&for_of, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), for_of.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2779), for_of.diagnostics.items[0].code);
    const for_of_body = for_of.extra(for_of.data(for_of.root).program.body);
    try expectNodeTag(&for_of, for_of.data(for_of_body[0]).for_of_statement.left, .array_pattern);
    try expectNodeTag(&for_of, for_of.data(for_of_body[1]).for_of_statement.left, .object_pattern);

    var with_tree = try parser.parse(
        testing.allocator,
        "with (o) { for ([a?.b] in xs) {} }\n",
        .{ .lang = .ts },
    );
    defer with_tree.deinit();
    _ = try parser.semantic.analyze(&with_tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), with_tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 0), with_tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(u16, 2410), with_tree.diagnostics.items[1].code);
    const with_body = with_tree.data(with_tree.extra(with_tree.data(with_tree.root).program.body)[0])
        .with_statement.body;
    const inner = with_tree.extra(with_tree.data(with_body).block_statement.body);
    try testing.expectEqual(@as(usize, 1), inner.len);
    try expectNodeTag(&with_tree, with_tree.data(inner[0]).for_in_statement.left, .array_pattern);

    var js_auto = try parser.parse(testing.allocator, "for ([a.b] in a) {}\n", .{ .lang = .js });
    defer js_auto.deinit();
    const js_body = js_auto.extra(js_auto.data(js_auto.root).program.body);
    try expectNodeTag(&js_auto, js_auto.data(js_body[0]).for_in_statement.left, .array_pattern);
    _ = try parser.semantic.analyze(&js_auto, .{ .check = true });
    try testing.expectEqual(@as(usize, 0), js_auto.diagnostics.items.len);

    var js_on = try parser.parse(testing.allocator, "for ([a.b] in a) {}\n", .{ .lang = .js });
    defer js_on.deinit();
    _ = try parser.semantic.analyze(&js_on, .{ .check = true, .ts_rules = .on });
    try testing.expectEqual(@as(usize, 1), js_on.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2491), js_on.diagnostics.items[0].code);

    var broken = try parser.parse(
        testing.allocator,
        "declare const a: any;\nfor ([a.b] in a) {}\nlet x = ;\n",
        .{ .lang = .ts },
    );
    defer broken.deinit();
    _ = try parser.semantic.analyze(&broken, .{ .check = true });
    for (broken.diagnostics.items) |diagnostic| {
        try testing.expect(diagnostic.code != 2491);
    }
}

// TS2404 / TS2483 的负例都保留带注解的声明节点：豁免来自 multi、init、using、
// ambient 首条语句、`with` body、文件级解析错或 tsRulesOn 闸门，而不是注解在到达
// 判定前就没被读进来。
test "ts2404 and ts2483 fire only on annotated declaration heads and honor their gates" {
    var declared_in = try parser.parse(
        testing.allocator,
        "declare const a: any;\nfor (const x: any in a) {}\n",
        .{ .lang = .ts },
    );
    defer declared_in.deinit();
    _ = try parser.semantic.analyze(&declared_in, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), declared_in.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2404), declared_in.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 33), declared_in.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 34), declared_in.diagnostics.items[0].span.end);
    try testing.expectEqualStrings(for_in_type_annotation, declared_in.diagnostics.items[0].message);
    const in_body = declared_in.extra(declared_in.data(declared_in.root).program.body);
    const in_left = declared_in.data(in_body[1]).for_in_statement.left;
    try expectNodeTag(&declared_in, in_left, .variable_declaration);
    const in_id = forHeadId(&declared_in, in_left);
    try expectNodeTag(&declared_in, in_id, .binding_identifier);
    try testing.expect(idTypeAnnotation(&declared_in, in_id) != .null);

    var declared_of = try parser.parse(
        testing.allocator,
        "declare const a: any;\nfor (const [x]: any of a) {}\n" ++
            "async function f() { for await (const y: any of a) {} }\n",
        .{ .lang = .ts },
    );
    defer declared_of.deinit();
    _ = try parser.semantic.analyze(&declared_of, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), declared_of.diagnostics.items.len);
    for (declared_of.diagnostics.items) |diagnostic| {
        try testing.expectEqual(@as(u16, 2483), diagnostic.code);
        try testing.expectEqualStrings(for_of_type_annotation, diagnostic.message);
    }
    const of_body = declared_of.extra(declared_of.data(declared_of.root).program.body);
    const pattern_id = forHeadId(&declared_of, declared_of.data(of_body[1]).for_of_statement.left);
    try expectNodeTag(&declared_of, pattern_id, .array_pattern);
    try testing.expect(idTypeAnnotation(&declared_of, pattern_id) != .null);
    const function_node = declared_of.data(of_body[2]).function;
    const fn_body = declared_of.extra(declared_of.data(function_node.body).function_body.body);
    const await_id = forHeadId(&declared_of, declared_of.data(fn_body[0]).for_of_statement.left);
    try expectNodeTag(&declared_of, await_id, .binding_identifier);
    try testing.expect(idTypeAnnotation(&declared_of, await_id) != .null);

    // 无注解：声明节点在树上、判定读到 id，只是 annotation 为空所以沉默
    var unannotated = try parser.parse(
        testing.allocator,
        "declare const a: any;\nfor (const x in a) {}\nfor (const [x] of a) {}\n",
        .{ .lang = .ts },
    );
    defer unannotated.deinit();
    _ = try parser.semantic.analyze(&unannotated, .{ .check = true });
    try testing.expectEqual(@as(usize, 0), unannotated.diagnostics.items.len);
    const plain_body = unannotated.extra(unannotated.data(unannotated.root).program.body);
    const plain_id = forHeadId(&unannotated, unannotated.data(plain_body[1]).for_in_statement.left);
    try expectNodeTag(&unannotated, plain_id, .binding_identifier);
    try testing.expect(idTypeAnnotation(&unannotated, plain_id) == .null);

    // 多 declarator：首项带注解，沉默来自 declarator 个数闸门（多声明那条照报）
    var multi = try parser.parse(
        testing.allocator,
        "declare const a: any;\nfor (let x: any, y in a) {}\n",
        .{ .lang = .ts },
    );
    defer multi.deinit();
    _ = try parser.semantic.analyze(&multi, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), multi.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 0), multi.diagnostics.items[0].code);
    const multi_body = multi.extra(multi.data(multi.root).program.body);
    const multi_left = multi.data(multi_body[1]).for_in_statement.left;
    const multi_decl = multi.data(multi_left).variable_declaration;
    try testing.expectEqual(@as(usize, 2), multi.extra(multi_decl.declarators).len);
    const multi_id = multi.data(multi.extra(multi_decl.declarators)[0]).variable_declarator.id;
    try testing.expect(idTypeAnnotation(&multi, multi_id) != .null);

    // 带初始化式：沉默来自初值让位（初值那条照报）
    var initialized = try parser.parse(
        testing.allocator,
        "declare const a: any;\nfor (const x: any = 1 in a) {}\n",
        .{ .lang = .ts },
    );
    defer initialized.deinit();
    _ = try parser.semantic.analyze(&initialized, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), initialized.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 0), initialized.diagnostics.items[0].code);
    const init_body = initialized.extra(initialized.data(initialized.root).program.body);
    const init_left = initialized.data(init_body[1]).for_in_statement.left;
    const init_id = forHeadId(&initialized, init_left);
    try testing.expect(idTypeAnnotation(&initialized, init_id) != .null);

    // for-in 的 using：TS1493 先报，注解不再补 2404；for-of 的 using 则相反
    var using_in = try parser.parse(
        testing.allocator,
        "declare const a: any;\nfor (using x: any in a) {}\n",
        .{ .lang = .ts },
    );
    defer using_in.deinit();
    _ = try parser.semantic.analyze(&using_in, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), using_in.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 0), using_in.diagnostics.items[0].code);
    const using_body = using_in.extra(using_in.data(using_in.root).program.body);
    const using_left = using_in.data(using_body[1]).for_in_statement.left;
    try testing.expectEqual(ast.VariableKind.using, using_in.data(using_left).variable_declaration.kind);
    try testing.expect(idTypeAnnotation(&using_in, forHeadId(&using_in, using_left)) != .null);

    // ambient 容器首条非声明语句让位；下一条与函数体（函数体开头占掉 1036）照报
    var ambient = try parser.parse(
        testing.allocator,
        "declare const a: any;\ndeclare namespace N {\n  for (const x: any in a) {}\n" ++
            "  for (const y: any in a) {}\n}\n" ++
            "declare namespace M { function f() { for (const z: any in a) {} } }\n",
        .{ .lang = .ts },
    );
    defer ambient.deinit();
    _ = try parser.semantic.analyze(&ambient, .{ .check = true });
    var saw_2404 = false;
    for (ambient.diagnostics.items) |diagnostic| {
        if (diagnostic.code == 2404) saw_2404 = true;
    }
    try testing.expect(saw_2404);
    // x 那条只吃 1036；y、z 各报 2404（连同 f 的 1183）
    try testing.expectEqual(@as(usize, 4), ambient.diagnostics.items.len);
    const ambient_body = ambient.extra(ambient.data(ambient.root).program.body);
    const ns_block = ambient.data(ambient_body[1]).ts_module_declaration.body;
    const ns_stmts = ambient.extra(ambient.data(ns_block).ts_module_block.body);
    try expectNodeTag(&ambient, ambient.data(ns_stmts[0]).for_in_statement.left, .variable_declaration);
    const first_id = forHeadId(&ambient, ambient.data(ns_stmts[0]).for_in_statement.left);
    try testing.expect(idTypeAnnotation(&ambient, first_id) != .null);
    const second_id = forHeadId(&ambient, ambient.data(ns_stmts[1]).for_in_statement.left);
    try testing.expect(idTypeAnnotation(&ambient, second_id) != .null);

    // with body：for 头节点与注解都在树上，只有 with 自己那两条
    var with_tree = try parser.parse(
        testing.allocator,
        "with (o) { for (const [x]: any in a) {} }\n",
        .{ .lang = .ts },
    );
    defer with_tree.deinit();
    _ = try parser.semantic.analyze(&with_tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), with_tree.diagnostics.items.len);
    for (with_tree.diagnostics.items) |diagnostic| {
        try testing.expect(diagnostic.code != 2404 and diagnostic.code != 2483);
    }
    const with_body = with_tree.data(with_tree.extra(with_tree.data(with_tree.root).program.body)[0])
        .with_statement.body;
    const with_stmt = with_tree.extra(with_tree.data(with_body).block_statement.body)[0];
    const with_id = forHeadId(&with_tree, with_tree.data(with_stmt).for_in_statement.left);
    try expectNodeTag(&with_tree, with_id, .array_pattern);
    try testing.expect(idTypeAnnotation(&with_tree, with_id) != .null);

    // 文件有解析错误：带注解的 for 头仍在树上，checker grammar 规则整批让位
    var broken = try parser.parse(
        testing.allocator,
        "declare const a: any;\nfor (const x: any in a) {}\nlet y = ;\n",
        .{ .lang = .ts },
    );
    defer broken.deinit();
    _ = try parser.semantic.analyze(&broken, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), broken.diagnostics.items.len);
    try testing.expect(broken.diagnostics.items[0].code != 2404);
    const broken_body = broken.extra(broken.data(broken.root).program.body);
    const broken_id = forHeadId(&broken, broken.data(broken_body[1]).for_in_statement.left);
    try testing.expect(idTypeAnnotation(&broken, broken_id) != .null);

    // tsRulesOn 关闭：同一个带注解的 TS 头沉默，证明闸门读的是 tsRules
    var rules_off = try parser.parse(
        testing.allocator,
        "declare const a: any;\nfor (const x: any in a) {}\n",
        .{ .lang = .ts },
    );
    defer rules_off.deinit();
    _ = try parser.semantic.analyze(&rules_off, .{ .check = true, .ts_rules = .off });
    try testing.expectEqual(@as(usize, 0), rules_off.diagnostics.items.len);
    const rules_body = rules_off.extra(rules_off.data(rules_off.root).program.body);
    const rules_id = forHeadId(&rules_off, rules_off.data(rules_body[1]).for_in_statement.left);
    try testing.expect(idTypeAnnotation(&rules_off, rules_id) != .null);
}

fn forHeadId(tree: *const ast.Tree, left: ast.NodeIndex) ast.NodeIndex {
    const declarator = tree.data(tree.extra(tree.data(left).variable_declaration.declarators)[0])
        .variable_declarator;
    return declarator.id;
}

fn idTypeAnnotation(tree: *const ast.Tree, id: ast.NodeIndex) ast.NodeIndex {
    return switch (tree.data(id)) {
        .binding_identifier => |p| p.type_annotation,
        .array_pattern => |p| p.type_annotation,
        .object_pattern => |p| p.type_annotation,
        .assignment_pattern => |p| p.type_annotation,
        else => .null,
    };
}

fn expectNodeTag(tree: *const ast.Tree, index: ast.NodeIndex, comptime tag: ast.NodeTag) !void {
    switch (tree.data(index)) {
        tag => {},
        else => return error.UnexpectedNodeTag,
    }
}

// 门只压诊断，不压解析：`with` 的 body 里那两个写位照样解析成链写节点，说明报告点确实
// 走到了、判定看过 `with` 语境才沉默。只凭「零诊断」证明不了这一点——门之前的任何一次
// 提前返回都会给出同样的沉默。
test "a with body still builds the write positions it stays silent on" {
    const source = "with (o) { a?.b++; for (a?.b in xs) {} }\n";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();

    const statements = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 1), statements.len);
    const body = tree.data(statements[0]).with_statement.body;
    const inner = tree.extra(tree.data(body).block_statement.body);
    try testing.expectEqual(@as(usize, 2), inner.len);

    const update = tree.data(inner[0]).expression_statement.expression;
    try expectNodeTag(&tree, update, .update_expression);
    try expectNodeTag(&tree, tree.data(update).update_expression.argument, .chain_expression);

    try expectNodeTag(&tree, tree.data(inner[1]).for_in_statement.left, .chain_expression);
}

// 沉默一侧的自证：`with` 的 body 里赋值写位照样解析成赋值表达式、左值是链节点，同一个
// body 里绑定位置的同一条链照报 —— 闸门确实按 pattern 语境分岔，不是判定没跑到。
test "a with body keeps the assignment write silent and the binding write loud" {
    const source = "with (o) { a?.b = 1; ([a?.b]) => 1; }\n";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts, .source_type = .module });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });

    const statements = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 1), statements.len);
    const body = tree.data(statements[0]).with_statement.body;
    const inner = tree.extra(tree.data(body).block_statement.body);
    try testing.expectEqual(@as(usize, 2), inner.len);

    const assign = tree.data(inner[0]).expression_statement.expression;
    try expectNodeTag(&tree, assign, .assignment_expression);
    const left = tree.data(assign).assignment_expression.left;
    try expectNodeTag(&tree, left, .chain_expression);

    const arrow = tree.data(inner[1]).expression_statement.expression;
    try expectNodeTag(&tree, arrow, .arrow_function_expression);
    const params = tree.data(arrow).arrow_function_expression.params;
    const parameter = tree.extra(tree.data(params).formal_parameters.items)[0];
    try expectNodeTag(&tree, parameter, .formal_parameter);
    const param = tree.data(parameter).formal_parameter.pattern;
    try expectNodeTag(&tree, param, .array_pattern);
    const element = tree.extra(tree.data(param).array_pattern.elements)[0];
    try expectNodeTag(&tree, element, .chain_expression);

    // `with` 自己那两条（严格模式与 TS2410）排在 body 里的诊断之后
    try testing.expectEqual(@as(usize, 3), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
    try testing.expect(std.mem.eql(u8, tree.diagnostics.items[0].message, optional_binding_write));
    try testing.expect(std.mem.endsWith(
        u8,
        tree.diagnostics.items[1].message,
        "not allowed in strict mode.",
    ));
    try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[2].code);
}

// 门只压诊断不压解析：`with` 的 body 里 `declare function` 照样解析出函数体，同一个文件
// 里 body 外的同一条照报 —— 沉默来自语境，不是解析中途放弃。
test "a with body still parses the declare function it stays silent on" {
    const source = "with (o) { declare function f(): void {} }\ndeclare function g(): void {}\n";
    var tree = try parser.parse(testing.allocator, source, .{
        .lang = .ts,
        .source_type = .module,
    });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });

    const statements = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 2), statements.len);
    const body = tree.data(statements[0]).with_statement.body;
    const inner = tree.extra(tree.data(body).block_statement.body);
    try testing.expectEqual(@as(usize, 1), inner.len);
    const declaration = tree.data(inner[0]).function;
    try testing.expectEqual(ast.FunctionType.function_declaration, declaration.type);
    try testing.expect(declaration.declare);
    try expectNodeTag(&tree, declaration.body, .function_body);

    try testing.expectEqual(@as(usize, 3), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1183), tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 70), tree.diagnostics.items[0].span.start);
    try testing.expect(std.mem.endsWith(
        u8,
        tree.diagnostics.items[1].message,
        "not allowed in strict mode.",
    ));
    try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[2].code);
}

// 去重只压那一条重复：默认值节点确实转成了 `assignment_pattern`、左值还是链节点，
// 同一个模式里两个不同的链各报一条 —— 判定跑完全程，没有中途提前返回。
test "a pattern default keeps one report per chain" {
    const source = "({p: a?.b = 1, q: c?.d = 2} = {});\n";
    var tree = try parser.parse(testing.allocator, source, .{ .lang = .ts });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });

    const statements = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 1), statements.len);
    const paren = tree.data(statements[0]).expression_statement.expression;
    try expectNodeTag(&tree, paren, .parenthesized_expression);
    const assign = tree.data(paren).parenthesized_expression.expression;
    try expectNodeTag(&tree, assign, .assignment_expression);
    const pattern = tree.data(assign).assignment_expression.left;
    try expectNodeTag(&tree, pattern, .object_pattern);

    const properties = tree.extra(tree.data(pattern).object_pattern.properties);
    try testing.expectEqual(@as(usize, 2), properties.len);
    for (properties) |property| {
        try expectNodeTag(&tree, property, .binding_property);
        const value = tree.data(property).binding_property.value;
        try expectNodeTag(&tree, value, .assignment_pattern);
        try expectNodeTag(&tree, tree.data(value).assignment_pattern.left, .chain_expression);
    }

    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    for (tree.diagnostics.items) |diagnostic| {
        try testing.expectEqual(@as(u16, 2779), diagnostic.code);
    }
    try testing.expectEqual(@as(u32, 5), tree.diagnostics.items[0].span.start);
    try testing.expectEqual(@as(u32, 18), tree.diagnostics.items[1].span.start);
}

// 门只压诊断不压解析：`with` 的 body 里索引签名照样建出 `ts_index_signature`，同一个文件
// 里 body 外的同一条修饰符照报 —— 沉默来自语境，不是分派没走到索引签名。
test "a with body still builds the index signature it stays silent on" {
    const source = "with (o) { class C { async [x: string]: any } }\n" ++
        "class D { async [y: string]: any }\n";
    var tree = try parser.parse(testing.allocator, source, .{
        .lang = .ts,
        .source_type = .module,
    });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });

    const statements = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 2), statements.len);
    const body = tree.data(statements[0]).with_statement.body;
    const inner = tree.extra(tree.data(body).block_statement.body);
    try testing.expectEqual(@as(usize, 1), inner.len);
    const inside = tree.extra(tree.data(tree.data(inner[0]).class.body).class_body.body);
    try expectNodeTag(&tree, inside[0], .ts_index_signature);
    const outside = tree.extra(tree.data(tree.data(statements[1]).class.body).class_body.body);
    try expectNodeTag(&tree, outside[0], .ts_index_signature);

    try testing.expectEqual(@as(usize, 3), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
    try testing.expect(std.mem.eql(
        u8,
        tree.diagnostics.items[0].message,
        index_signature_modifiers,
    ));
    try testing.expect(std.mem.endsWith(
        u8,
        tree.diagnostics.items[1].message,
        "not allowed in strict mode.",
    ));
}

// for 头里的 `!` 不再是断言：declarator 不带 definite、注解与初值照常解析；body 里的
// 声明位仍带 definite 且沉默 —— 两条路径各走到了自己的出口，不是都没跑。
test "a for head keeps the assertion out of its declarator" {
    const source = "for (let a!: number = 0;;);\nwith (o) { let b!: number = 1; }\n";
    var tree = try parser.parse(testing.allocator, source, .{
        .lang = .ts,
        .source_type = .module,
    });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });

    const statements = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 2), statements.len);
    const head = tree.data(statements[0]).for_statement.init;
    const declarators = tree.extra(tree.data(head).variable_declaration.declarators);
    try testing.expectEqual(@as(usize, 1), declarators.len);
    const head_declarator = tree.data(declarators[0]).variable_declarator;
    try testing.expect(!head_declarator.definite);
    try testing.expect(head_declarator.init != .null);
    try testing.expect(tree.data(head_declarator.id).binding_identifier.type_annotation != .null);

    const body = tree.data(statements[1]).with_statement.body;
    const inner = tree.extra(tree.data(body).block_statement.body);
    try testing.expectEqual(@as(usize, 1), inner.len);
    const inside = tree.extra(tree.data(inner[0]).variable_declaration.declarators);
    try testing.expect(tree.data(inside[0]).variable_declarator.definite);

    try testing.expectEqual(@as(usize, 3), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 1005), tree.diagnostics.items[0].code);
    try testing.expect(std.mem.eql(u8, tree.diagnostics.items[0].message, for_head_comma));
    try testing.expect(std.mem.endsWith(
        u8,
        tree.diagnostics.items[1].message,
        "not allowed in strict mode.",
    ));
}

fn countMetaProperties(tree: *const ast.Tree) usize {
    var count: usize = 0;
    var i: u32 = 0;
    while (i < tree.nodes.len) : (i += 1) {
        if (std.meta.activeTag(tree.data(@fromBackingInt(i))) == .meta_property) count += 1;
    }
    return count;
}

fn expectJsMetaProperty(
    source: []const u8,
    source_type: ast.SourceType,
    name: []const u8,
    expected: ?CodedDiag,
) !void {
    for ([_]bool{ false, true }) |tokens| {
        var tree = try parser.parse(testing.allocator, source, .{
            .lang = .js,
            .source_type = source_type,
            .tokens = tokens,
        });
        defer tree.deinit();
        try testing.expectEqual(@as(usize, 1), countMetaProperties(&tree));
        for (tree.nodes.items(.data)) |data| switch (data) {
            .meta_property => |prop| try testing.expectEqualStrings(
                name,
                tree.string(tree.data(prop.property).identifier_name.name),
            ),
            else => {},
        };
        const length: usize = if (expected != null) 1 else 0;
        try testing.expectEqual(length, tree.diagnostics.items.len);
        if (expected) |want| {
            const actual = tree.diagnostics.items[0];
            try testing.expectEqual(ast.Layer.syntax, actual.layer);
            try testing.expectEqual(ast.Severity.@"error", actual.severity);
            try testing.expectEqual(want.code, actual.code);
            try testing.expectEqual(ast.Span{ .start = want.start, .end = want.end }, actual.span);
            try testing.expectEqualStrings(want.message, actual.message);
        }
        try parser.semantic.check(&tree);
        try testing.expectEqual(length, tree.diagnostics.items.len);
    }
}

const escaped_target = "'new.target' must not contain escaped characters";
const escaped_meta = "'import.meta' must not contain escaped characters";

test "new target rejects an escaped a" {
    try expectJsMetaProperty("function f() {\n    new.t\\u0061rget;\n}\n", .script, "target", .{
        .code = 0,
        .start = 23,
        .end = 34,
        .message = escaped_target,
    });
}

test "new target rejects an escaped r" {
    try expectJsMetaProperty("function f() { new.ta\\u0072get; }\n", .script, "target", .{
        .code = 0,
        .start = 19,
        .end = 30,
        .message = escaped_target,
    });
}

test "new target rejects an escaped first letter" {
    try expectJsMetaProperty("function a() { new.\\u0074arget; }\n", .script, "target", .{
        .code = 0,
        .start = 19,
        .end = 30,
        .message = escaped_target,
    });
}

test "import meta rejects an escaped e" {
    try expectJsMetaProperty("import.m\\u0065ta;\n", .module, "meta", .{
        .code = 0,
        .start = 7,
        .end = 16,
        .message = escaped_meta,
    });
}

test "javascript rejects an unknown import property inside with" {
    try expectJsMetaProperty("with ({}) {\n  import.UNKNOWN('./empty_FIXTURE.js');\n}\n", .script, "UNKNOWN", .{
        .code = 0,
        .start = 21,
        .end = 28,
        .message = "'UNKNOWN' is not a valid meta-property for keyword 'import'",
    });
}

// 节点及解码后的属性名自证走过同一入口，不是提前结束解析才沉默。
test "literal meta property names stay valid" {
    try expectJsMetaProperty("function f() { with ({}) new.target; }\n", .script, "target", null);
    try expectJsMetaProperty("import /* trivia */ . /* trivia */ meta;\n", .module, "meta", null);
}

// 闸门压的是 TypeScript 的 checker 规则，不压解析：body 里的 meta 属性节点照样完整
// 造出来，同一条语句放在 body 外就报。
test "a with body keeps the meta property it stays silent on" {
    var tree = try parser.parse(testing.allocator, "with ({}) import.bogus;\n", .{
        .lang = .ts,
        .source_type = .script,
    });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), countMetaProperties(&tree));
    // 脚本不严格，TS1101 不来；TS2410 与严格模式无关，照报
    try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[0].code);

    var outside = try parser.parse(testing.allocator, "import.bogus;\n", .{ .lang = .ts });
    defer outside.deinit();
    _ = try parser.semantic.analyze(&outside, .{ .check = true });
    try testing.expectEqual(@as(usize, 1), outside.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 17012), outside.diagnostics.items[0].code);
}

// 同一个 `enter_meta_property` 收两条 `new.target`：body 里的那条被门压掉，body 外的
// 照报。两个节点都在，说明沉默来自 with 语境而不是判定根本没走到。
test "a with body keeps the new target it stays silent on" {
    var tree = try parser.parse(testing.allocator, "with ({}) { new.target; }\nnew.target;\n", .{
        .lang = .ts,
        .source_type = .script,
    });
    defer tree.deinit();
    _ = try parser.semantic.analyze(&tree, .{ .check = true });
    try testing.expectEqual(@as(usize, 2), countMetaProperties(&tree));
    // body 里那条被门压掉，body 外那条照报，`with` 自己的 TS2410 另外一条
    try testing.expectEqual(@as(usize, 2), tree.diagnostics.items.len);
    try testing.expectEqual(@as(u16, 2410), tree.diagnostics.items[0].code);
    try testing.expectEqual(@as(u32, 26), tree.diagnostics.items[1].span.start);
    try testing.expectEqual(@as(u32, 36), tree.diagnostics.items[1].span.end);
}

// 模块记录里的 `import.meta` 信号只认合法形态：`import` 关键字本身不是它，合法的那份
// 才是；写法和 `.js --allowJs` 下 tsc 的模块判定一致。
test "a module record counts only a legal import meta" {
    const Sample = struct { source: []const u8, meta: bool };
    const cases = [_]Sample{
        .{ .source = "export const v = 1;\nimport.oops;\n", .meta = false },
        .{ .source = "export const v = 1;\nimport.meta;\n", .meta = true },
        .{ .source = "export const v = 1;\nimport.m\\u0065ta;\n", .meta = true },
        .{ .source = "export const v = 1;\nwith ({}) import.meta;\n", .meta = true },
        .{ .source = "export const v = 1;\nnew.target;\n", .meta = false },
    };
    for (cases) |case| {
        var tree = try parser.parse(testing.allocator, case.source, .{ .lang = .ts });
        defer tree.deinit();
        var sem = try parser.semantic.analyze(&tree, .{ .check = false });
        const records = try parser.semantic.module_record.collect(&tree, &sem);
        try testing.expectEqual(case.meta, records.flags.uses_import_meta);
    }
}

// 断言第二条语句的实际节点，避免只核对早已正确的 TS1109。
test "a missing default export leaves the following declaration in the tree" {
    const cases = .{
        .{ "export default const q = 1;", .variable_declaration, @as(?ast.NodeTag, .binding_identifier), 20 },
        .{ "export default var q: number = 1;", .variable_declaration, @as(?ast.NodeTag, .binding_identifier), 18 },
        .{ "export default const {q} = {q: 1};", .variable_declaration, @as(?ast.NodeTag, .object_pattern), 20 },
        .{ "export default var [q] = [1];", .variable_declaration, @as(?ast.NodeTag, .array_pattern), 18 },
        .{ "export default const enum E { A }", .ts_enum_declaration, @as(?ast.NodeTag, null), 20 },
        .{ "export default const;", .variable_declaration, @as(?ast.NodeTag, null), 20 },
        .{ "export default var;", .variable_declaration, @as(?ast.NodeTag, null), 18 },
        .{ "export default const", .variable_declaration, @as(?ast.NodeTag, null), 20 },
        .{ "export default var", .variable_declaration, @as(?ast.NodeTag, null), 18 },
    };
    inline for (cases) |case| {
        const source, const tag, const binding, const keyword_end = case;
        var tree = try parseChecked(source);
        defer tree.deinit();
        const body = tree.extra(tree.data(tree.root).program.body);
        try testing.expectEqual(@as(usize, 2), body.len);
        try expectNodeTag(&tree, body[0], .export_default_declaration);
        try expectNodeTag(&tree, body[1], tag);
        const expression = tree.data(body[0]).export_default_declaration.declaration;
        try expectNodeTag(&tree, expression, .identifier_reference);
        try testing.expectEqual(ast.Span{ .start = 14, .end = 14 }, tree.span(expression));
        try testing.expectEqual(ast.Span{ .start = 15, .end = source.len }, tree.span(body[1]));
        if (tag == .variable_declaration) {
            const decl = tree.data(body[1]).variable_declaration;
            try testing.expectEqual(if (keyword_end == 20) ast.VariableKind.@"const" else .@"var", decl.kind);
            const declarators = tree.extra(decl.declarators);
            if (binding) |binding_tag| {
                try testing.expectEqual(@as(usize, 1), declarators.len);
                const id = tree.data(declarators[0]).variable_declarator.id;
                try expectNodeTag(&tree, id, binding_tag);
                if (std.mem.indexOf(u8, source, ": number") != null) {
                    try testing.expect(tree.data(id).binding_identifier.type_annotation != .null);
                }
            } else try testing.expectEqual(@as(usize, 0), declarators.len);
        }
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        const diag = tree.diagnostics.items[0];
        try testing.expectEqual(@as(u16, 1109), diag.code);
        try testing.expectEqual(ast.Span{ .start = 15, .end = keyword_end }, diag.span);
        try testing.expectEqualStrings("Expression expected.", diag.message);
    }
}

test "an empty variable statement keeps its own error outside default export recovery" {
    inline for (.{ .{ "var ;", 4, 5 }, .{ "const ;", 6, 7 } }) |case| {
        const source, const start, const end = case;
        var tree = try parseChecked(source);
        defer tree.deinit();
        const body = tree.extra(tree.data(tree.root).program.body);
        try testing.expectEqual(@as(usize, 1), body.len);
        try expectNodeTag(&tree, body[0], .variable_declaration);
        try testing.expectEqual(@as(u32, 0), tree.data(body[0]).variable_declaration.declarators.len);
        try testing.expectEqual(ast.Span{ .start = 0, .end = end }, tree.span(body[0]));
        try testing.expectEqual(@as(usize, 1), tree.diagnostics.items.len);
        try testing.expectEqual(@as(u16, 0), tree.diagnostics.items[0].code);
        try testing.expectEqual(ast.Span{ .start = start, .end = end }, tree.diagnostics.items[0].span);
    }
    // 合法的导出表达式已确实进树，后面的赋值仍然是表达式语句。
    var tree = try parseChecked("export default 1; q = 1;");
    defer tree.deinit();
    const body = tree.extra(tree.data(tree.root).program.body);
    try testing.expectEqual(@as(usize, 2), body.len);
    try expectNodeTag(&tree, body[0], .export_default_declaration);
    try expectNodeTag(&tree, tree.data(body[0]).export_default_declaration.declaration, .numeric_literal);
    try expectNodeTag(&tree, body[1], .expression_statement);
    try testing.expectEqual(@as(usize, 0), tree.diagnostics.items.len);
}
