const std = @import("std");
const ast = @import("../ast.zig");
const comments = @import("../comments.zig");
const traverser = @import("../traverser/root.zig");
const checker = @import("checker.zig");
const binder = @import("binder.zig");
const scope = @import("scope.zig");

const Ctx = traverser.semantic.Ctx;
const Error = std.mem.Allocator.Error;

pub const module_record = @import("module_record.zig");
pub const Semantic = binder.Semantic;
pub const Symbol = binder.Symbol;
pub const SymbolId = binder.SymbolId;
pub const Reference = binder.Reference;
pub const ReferenceId = binder.ReferenceId;
pub const NameKey = binder.NameKey;
pub const Scope = scope.Scope;
pub const ScopeId = scope.ScopeId;
pub const ScopeTree = scope.ScopeTree;
pub const TsRules = checker.TsRules;

pub const CheckOptions = struct {
    /// Whether a source carries the early errors that TypeScript's own rules add,
    /// such as duplicate names in an object literal. `.auto` follows the language:
    /// on for TypeScript, off for JavaScript.
    ts_rules: TsRules = .auto,
};

pub const AnalyzeOptions = struct {
    /// Whether to report the early errors of `check` in the same walk.
    check: bool,
    /// Whether a source carries the early errors that TypeScript's own rules add,
    /// such as duplicate names in an object literal. `.auto` follows the language:
    /// on for TypeScript, off for JavaScript.
    ts_rules: TsRules = .auto,
};

/// Reports the scope-dependent early errors of a tree as diagnostics in its arena.
pub fn check(tree: *ast.Tree) Error!void {
    return checkWith(tree, .{});
}

/// `check`, with the options that decide which early errors a source carries.
pub fn checkWith(tree: *ast.Tree, options: CheckOptions) Error!void {
    std.debug.assert(tree.root != .null);
    var ctx = try Ctx.init(tree, .check);
    try walk(tree, &ctx, options.ts_rules);
}

/// Returns the `Semantic` model, and with `options.check` reports the same early errors as
/// `check` in the same walk.
pub fn analyze(tree: *ast.Tree, options: AnalyzeOptions) Error!Semantic {
    std.debug.assert(tree.root != .null);
    var ctx = try Ctx.init(tree, .analyze);
    if (options.check) {
        try walk(tree, &ctx, options.ts_rules);
    } else {
        const diagnostics_count = tree.diagnostics.items.len;
        var visitor: struct {} = .{};
        try traverser.walk(Ctx, @TypeOf(visitor), &visitor, &ctx, .{ .whole_tree = false });
        std.debug.assert(tree.diagnostics.items.len == diagnostics_count);
    }
    return ctx.finalize();
}

fn walk(tree: *ast.Tree, ctx: *Ctx, ts_rules: TsRules) Error!void {
    var visitor = checker.Checker{ .tree = tree, .allocator = tree.allocator(), .ts_rules = ts_rules };
    try traverser.walk(Ctx, checker.Checker, &visitor, ctx, .{ .whole_tree = false });
    try visitor.checkExports(ctx);
    if (tree.decorator_sites.items.len != 0) try visitor.checkDecorators(ctx);
    // 注释指令在整份文件的语义诊断都到位后收尾：抑制要看诊断落在哪一行
    try comments.suppressDirectives(tree);
}
