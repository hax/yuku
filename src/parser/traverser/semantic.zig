const std = @import("std");
const ast = @import("../ast.zig");
const wk = @import("walk.zig");
const sc = @import("../semantic/scope.zig");
const bi = @import("../semantic/binder.zig");

const Allocator = std.mem.Allocator;
const NodePath = wk.NodePath;

const ScopeId = sc.ScopeId;
const ScopeTracker = sc.ScopeTracker;
const Semantic = bi.Semantic;
const SymbolTracker = bi.SymbolTracker;
const Mode = bi.Mode;
const Reference = bi.Reference;

/// Traverser context that tracks the node path, scopes, and symbols.
pub const Ctx = struct {
    tree: *const ast.Tree,
    mode: Mode,
    path: NodePath = .{},
    scope: ScopeTracker,
    symbols: SymbolTracker,
    type_position_depth: u32 = 0,
    // empty in a `check` walk
    node_scopes: []ScopeId,
    node_parents: []ast.NodeIndex,
    query_qualifier: ast.NodeIndex = .null,
    saved_qualifiers: std.ArrayList(ast.NodeIndex) = .empty,
    private_writes: []WriteEdge = &.{},

    pub fn init(tree: *ast.Tree, mode: Mode) Allocator.Error!Ctx {
        const node_count = if (mode == .analyze) tree.nodes.len else 0;
        const node_scopes = try tree.allocator().alloc(ScopeId, node_count);
        @memset(node_scopes, .root);
        const node_parents = try tree.allocator().alloc(ast.NodeIndex, node_count);
        @memset(node_parents, .null);
        return .{
            .tree = tree,
            .mode = mode,
            .scope = try ScopeTracker.init(tree, if (mode == .analyze) .model else .check),
            .symbols = try SymbolTracker.init(tree, mode),
            .node_scopes = node_scopes,
            .node_parents = node_parents,
        };
    }

    /// The `Semantic` model of a finished `analyze` walk.
    pub fn finalize(self: *Ctx) Allocator.Error!Semantic {
        std.debug.assert(self.mode == .analyze);
        std.debug.assert(self.path.depth() == 0);
        std.debug.assert(self.query_qualifier == .null and self.saved_qualifiers.items.len == 0);
        return self.symbols.finalize(self.scope.toScopeTree(), self.node_scopes, self.node_parents);
    }

    /// Whether the walk is inside a TypeScript type-only subtree.
    pub inline fn inTypePosition(self: *const Ctx) bool {
        return self.type_position_depth > 0;
    }

    /// Whether the walk is inside a TypeScript namespace body.
    pub inline fn inTsNamespace(self: *const Ctx) bool {
        var it = self.scope.ancestors(self.scope.current);
        while (it.next()) |id| {
            if (self.scope.get(id).kind == .ts_module) return true;
        }
        return false;
    }

    pub inline fn enter(
        self: *Ctx,
        comptime tag: ast.NodeTag,
        index: ast.NodeIndex,
        data: ast.NodeData,
    ) Allocator.Error!void {
        self.path.push(index);
        const parent = self.path.parent() orelse .null;
        try self.scope.enter(tag, index, parent, data);

        if (self.mode == .analyze) {
            self.node_scopes[@backingInt(index)] = self.scope.current;
            self.node_parents[@backingInt(index)] = parent;
            if (tag == .ts_qualified_name and parent != .null) {
                switch (self.tree.data(parent)) {
                    .ts_type_query => |q| if (q.expr_name == index) {
                        if (self.query_qualifier != .null) try self.saved_qualifiers.append(self.symbols.allocator, self.query_qualifier);
                        self.query_qualifier = index;
                    },
                    .ts_qualified_name => |q| if (self.query_qualifier == parent and q.left == index) {
                        self.query_qualifier = index;
                    },
                    else => {},
                }
            }
        }
        if (data.isTypeContext()) self.type_position_depth += 1;

        const path = self.path.items[0..self.path.len];
        try self.symbols.setBindingContext(tag, data, path, &self.scope);
    }

    pub inline fn post_enter(
        self: *Ctx,
        comptime tag: ast.NodeTag,
        index: ast.NodeIndex,
        data: ast.NodeData,
    ) Allocator.Error!void {
        const placement = if (tag == .private_identifier and self.mode == .analyze) self.privatePlacement(index) else .none;
        try self.symbols.declareBindings(tag, index, data, &self.scope, self.inTypePosition(), placement == .declaration);
        if (self.mode != .analyze) return;
        var flags: Reference.Flags = .{};
        if (tag == .identifier_reference and self.placesReference()) {
            flags = refPosition(self.tree, &self.path, self.inTypePosition());
            flags.write = isWriteTarget(self.tree, &self.path);
        } else if (tag == .private_identifier) {
            switch (placement) {
                .none, .declaration => return,
                .member, .brand, .query => {},
            }
            const type_position = placement == .query or self.inTypePosition();
            flags = .{
                .private_name = true,
                .space = if (type_position) .typeof else .value,
                .type_position = type_position,
                .write = placement == .member and try self.privateWriteTarget(),
            };
        }
        try self.symbols.addReferences(tag, index, data, &self.scope, flags);
    }

    const PrivatePlacement = enum { none, declaration, member, brand, query };

    fn privatePlacement(self: *const Ctx, node: ast.NodeIndex) PrivatePlacement {
        const parent = self.path.parent() orelse return .none;
        switch (self.tree.data(parent)) {
            inline .property_definition, .method_definition => |element| {
                if (element.computed or element.key != node) return .none;
                const body = self.path.ancestor(2) orelse return .none;
                const scope = self.scope.get(self.scope.current);
                return if (scope.kind == .class_body and scope.node == body) .declaration else .none;
            },
            .member_expression => |member| {
                return if (!member.computed and member.property == node) .member else .none;
            },
            .binary_expression => |binary| {
                return if (binary.operator == .in and binary.left == node) .brand else .none;
            },
            .ts_qualified_name => |name| {
                return if (self.query_qualifier == parent and name.right == node) .query else .none;
            },
            else => return .none,
        }
    }

    fn privateWriteTarget(self: *Ctx) Allocator.Error!bool {
        const path = self.path.items[0..self.path.len];
        const member = path.len - 2;
        var at = member;
        var result: WriteEdge = .read;
        while (at > 0) : (at -= 1) {
            if (self.private_writes.len != 0) {
                const known = self.private_writes[@backingInt(path[at])];
                if (known != .through) {
                    result = known;
                    break;
                }
            }
            const parent = self.tree.data(path[at - 1]);
            // 可选链赋值由 parser 选项控制；这里仍按目标边记录，不重判合法性。
            if (parent == .chain_expression and parent.chain_expression.expression == path[at]) continue;
            const edge = writeEdge(parent, path[at]);
            if (edge == .through) continue;
            result = edge;
            break;
        }
        // 分叉解构共用包装节点的结果；简单读写不需要暂存表。
        if (at != member) {
            if (self.private_writes.len == 0) {
                self.private_writes = try self.symbols.allocator.alloc(WriteEdge, self.tree.nodes.len);
                @memset(self.private_writes, .through);
            }
            for (path[at .. member + 1]) |node| self.private_writes[@backingInt(node)] = result;
        }
        return result == .write;
    }

    inline fn placesReference(self: *const Ctx) bool {
        if (self.inTypePosition()) return true;
        const parent = self.path.parent() orelse return false;
        return placing_parents.contains(self.tree.data(parent));
    }

    pub inline fn exit(
        self: *Ctx,
        comptime tag: ast.NodeTag,
        index: ast.NodeIndex,
        data: ast.NodeData,
    ) void {
        self.symbols.exit(tag);
        self.scope.exit(tag, index);
        if (data.isTypeContext()) self.type_position_depth -= 1;
        if (tag == .ts_qualified_name and self.query_qualifier == index) {
            const parent = self.path.parent().?;
            self.query_qualifier = if (self.tree.data(parent) == .ts_qualified_name)
                parent
            else
                self.saved_qualifiers.pop() orelse .null;
        }
        self.path.pop();
    }
};

/// Walks the tree tracking the node path, scopes, and symbols, and returns the `Semantic` model.
pub fn traverse(comptime V: type, tree: *ast.Tree, visitor: *V) Allocator.Error!Semantic {
    var ctx = try Ctx.init(tree, .analyze);
    try wk.walk(Ctx, V, visitor, &ctx, .{ .whole_tree = true });
    return ctx.finalize();
}

const placing_parents = std.EnumSet(ast.NodeTag).initMany(&.{
    .ts_qualified_name,
    .ts_type_query,
    .export_specifier,
    .export_default_declaration,
    .ts_export_assignment,
    .ts_import_equals_declaration,
    .assignment_expression,
    .update_expression,
    .for_in_statement,
    .for_of_statement,
    .array_pattern,
    .object_pattern,
    .binding_property,
    .assignment_pattern,
    .binding_rest_element,
    .parenthesized_expression,
    .ts_non_null_expression,
    .ts_as_expression,
    .ts_satisfies_expression,
    .ts_type_assertion,
});

fn refPosition(
    tree: *const ast.Tree,
    path: *const NodePath,
    in_type_position: bool,
) Reference.Flags {
    var qualified_left = false;
    var above = path.ancestors();
    var child = above.next().?;
    while (above.next()) |parent| : (child = parent) {
        switch (tree.data(parent)) {
            .ts_qualified_name => {
                qualified_left = true;
                continue;
            },
            // `implements ns.I`
            .member_expression => |m| if (in_type_position and m.object == child) {
                qualified_left = true;
                continue;
            },
            .call_expression => |c| if (in_type_position and c.callee == child) continue,
            // a computed key of a type member is a value use, `[key]: string`
            inline .ts_property_signature, .ts_method_signature, .binding_property => |member| {
                if (member.computed and member.key == child) {
                    if (in_type_position) return .{ .space = .typeof, .type_position = true };
                    return .{};
                }
            },
            .ts_type_query => return .{ .space = .typeof, .type_position = true },
            .export_specifier => |s| {
                if (s.local != child) return .{};
                const in_type_export = if (above.next()) |declaration|
                    tree.data(declaration).export_named_declaration.export_kind == .type
                else
                    false;
                return .{
                    .space = .any,
                    .type_position = s.export_kind == .type or in_type_export,
                };
            },
            .export_default_declaration, .ts_export_assignment => return .{ .space = .any },
            // tsc resolves an alias target as a namespace
            .ts_import_equals_declaration => |decl| {
                if (decl.module_reference != child) return .{ .space = .any };
                return .{ .space = .namespace, .type_position = decl.import_kind == .type };
            },
            else => {},
        }
        if (!in_type_position) return .{};
        // an expression in a type sits in a computed key
        if (tree.data(parent).isExpression()) continue;
        return .{ .space = if (qualified_left) .namespace else .type, .type_position = true };
    }
    return .{};
}

// https://tc39.es/ecma262/#sec-static-semantics-assignmenttargettype
fn isWriteTarget(tree: *const ast.Tree, path: *const NodePath) bool {
    var above = path.ancestors();
    var child = above.next().?;
    while (above.next()) |parent| : (child = parent) {
        switch (writeEdge(tree.data(parent), child)) {
            .through => continue,
            .read => return false,
            .write => return true,
        }
    }
    return false;
}

const WriteEdge = enum(u8) { read, write, through };

fn writeEdge(parent: ast.NodeData, child: ast.NodeIndex) WriteEdge {
    const through = switch (parent) {
        .assignment_expression => |a| return if (a.left == child) .write else .read,
        .update_expression => |u| return if (u.argument == child) .write else .read,
        inline .for_in_statement, .for_of_statement => |f| return if (f.left == child) .write else .read,
        .array_pattern, .object_pattern => true,
        .binding_property => |bp| bp.value == child,
        .assignment_pattern => |ap| ap.left == child,
        .binding_rest_element => |r| r.argument == child,
        inline .parenthesized_expression,
        .ts_non_null_expression,
        .ts_as_expression,
        .ts_satisfies_expression,
        .ts_type_assertion,
        => |e| e.expression == child,
        else => false,
    };
    return if (through) .through else .read;
}
