//! The checks TypeScript's own rules add, on top of the ECMAScript early errors
//! that `checker.zig` reports. A JavaScript source carries them only when its
//! caller asks for them.

const std = @import("std");
const spec = @import("spec");
const ast = @import("../ast.zig");

const Allocator = std.mem.Allocator;
const NodeIndex = ast.NodeIndex;

const Error = Allocator.Error;

/// tsc's `checkGrammarObjectLiteralExpression`, and the duplicate identifiers its
/// binder reports for the same names.
pub fn checkDuplicateProperties(
    tree: *ast.Tree,
    allocator: Allocator,
    obj: ast.ObjectExpression,
) Error!void {
    const properties = tree.extra(obj.properties);
    if (properties.len < 2) return;
    var groups: std.HashMapUnmanaged(Name, Group, NameContext, std.hash_map.default_max_load_percentage) = .empty;
    defer groups.deinit(allocator);
    var pending: std.ArrayList(Pending) = .empty;
    defer pending.deinit(allocator);
    // one conflict can name a member an earlier conflict already named
    var named: std.AutoHashMapUnmanaged(NodeIndex, void) = .empty;
    defer named.deinit(allocator);
    // tsc stops the grammar check of the whole literal at its first accessor or
    // property-and-accessor conflict
    var stopped = false;
    for (properties, 0..) |node, index| {
        const data = tree.data(node);
        if (data != .object_property) continue;
        const prop = data.object_property;
        const name = propertyName(tree, prop) orelse continue;
        const kind = kindOf(prop);

        const entry = try groups.getOrPut(allocator, name);
        if (!entry.found_existing) entry.value_ptr.* = .{ .start = index };
        const group = entry.value_ptr;
        const bit = bitOf(kind);
        if (conflicts(group.bound, kind)) {
            // tsc names every declaration of the symbol it keeps for the name, then
            // this member. Walking the same name back to where it first appears
            // reaches the same set, once the ones already named stay out
            for (properties[group.start..index]) |earlier| {
                const earlier_data = tree.data(earlier);
                if (earlier_data != .object_property) continue;
                const earlier_prop = earlier_data.object_property;
                const earlier_name = propertyName(tree, earlier_prop) orelse continue;
                if (!NameContext.eql(.{}, earlier_name, name)) continue;
                try queueDuplicate(tree, allocator, &pending, &named, earlier_prop.key);
            }
            try queueDuplicate(tree, allocator, &pending, &named, prop.key);
            // an accessor that meets the other kind holds both, so the next accessor
            // conflicts too
            if ((group.bound & accessors) != 0 and (bit & accessors) != (group.bound & accessors)) {
                group.bound |= accessors;
            }
        } else {
            group.bound |= bit;
        }

        if (stopped) continue;
        if (group.seen == 0) {
            group.seen = bit;
        } else if (group.seen == bitOf(.method) and kind == .method) {
            // the duplicate identifier above already reports this name
        } else if (group.seen == bitOf(.property) and kind == .property) {
            try pending.append(allocator, .{
                .key = prop.key,
                .message = "An object literal cannot have multiple properties with the same name",
                .grammar = true,
            });
        } else if (group.seen & accessors != 0 and bit & accessors != 0) {
            if (group.seen != accessors and group.seen != bit) {
                group.seen |= bit;
            } else {
                try pending.append(allocator, .{
                    .key = prop.key,
                    .message = "An object literal cannot have multiple get/set accessors with the same name",
                    .grammar = true,
                });
                stopped = true;
            }
        } else {
            try pending.append(allocator, .{
                .key = prop.key,
                .message = "An object literal cannot have property and accessor with the same name",
                .grammar = true,
            });
            stopped = true;
        }
    }

    std.mem.sort(Pending, pending.items, PendingOrder{ .tree = tree }, PendingOrder.lessThan);
    for (pending.items) |item| try report(tree, item.key, item.message);
}

/// Queues the duplicate identifier tsc reports at a member's name, once per name
/// however many conflicts reach it.
fn queueDuplicate(
    tree: *const ast.Tree,
    allocator: Allocator,
    pending: *std.ArrayList(Pending),
    named: *std.AutoHashMapUnmanaged(NodeIndex, void),
    key: NodeIndex,
) Error!void {
    const entry = try named.getOrPut(allocator, key);
    if (entry.found_existing) return;
    try pending.append(allocator, .{
        .key = key,
        .message = try duplicateIdentifier(tree, allocator, key),
        .grammar = false,
    });
}

const PendingOrder = struct {
    tree: *const ast.Tree,

    fn lessThan(self: PendingOrder, a: Pending, b: Pending) bool {
        const a_start = self.tree.span(a.key).start;
        const b_start = self.tree.span(b.key).start;
        if (a_start != b_start) return a_start < b_start;
        return a.grammar and !b.grammar;
    }
};

const Pending = struct {
    key: NodeIndex,
    message: []const u8,
    /// A grammar message comes before a duplicate identifier at the same name,
    /// the order tsc sorts them in by code.
    grammar: bool,
};

/// The member kinds tsc tells apart while grouping the names of an object literal.
const Kind = enum { property, method, get, set };

fn bitOf(kind: Kind) u8 {
    return @as(u8, 1) << @backingInt(kind);
}

const accessors: u8 = bitOf(.get) | bitOf(.set);

/// The name a property contributes, as tsc's effective name: a number names its
/// value, so `1e3` and `1000` are one name. A computed name is named by the value
/// of its expression, which this pass does not resolve, so it names nothing.
const Name = union(enum) {
    text: []const u8,
    number: f64,
};

const NameContext = struct {
    pub fn hash(_: NameContext, name: Name) u64 {
        var hasher = std.hash.Wyhash.init(0);
        switch (name) {
            .text => |text| {
                hasher.update("text");
                hasher.update(text);
            },
            .number => |number| {
                hasher.update("number");
                hasher.update(std.mem.asBytes(&number));
            },
        }
        return hasher.final();
    }

    pub fn eql(_: NameContext, a: Name, b: Name) bool {
        return switch (a) {
            .text => |a_text| switch (b) {
                .text => |b_text| std.mem.eql(u8, a_text, b_text),
                .number => false,
            },
            .number => |a_number| switch (b) {
                .text => false,
                .number => |b_number| a_number == b_number,
            },
        };
    }
};

const Group = struct {
    /// The flags of the symbol tsc keeps in the table for the name: a property and
    /// an accessor merge into it, the same accessor twice does not, and a method
    /// conflicts with all of them. A conflicting declaration gets a symbol of its
    /// own, which never takes the first one's place.
    bound: u8 = 0,
    /// The kind tsc's grammar check has seen under the name.
    seen: u8 = 0,
    /// Where in the property list the name first appears.
    start: usize = 0,
};

fn kindOf(prop: ast.ObjectProperty) Kind {
    return switch (prop.kind) {
        .init => if (prop.method) .method else .property,
        .get => .get,
        .set => .set,
    };
}

/// Whether the kinds bound under the name conflict, as tsc's symbol flags decide.
fn conflicts(bound: u8, kind: Kind) bool {
    return switch (kind) {
        .method => bound != 0,
        .property => bound & bitOf(.method) != 0,
        .get, .set => bound & (bitOf(.method) | bitOf(kind)) != 0,
    };
}

fn propertyName(tree: *const ast.Tree, prop: ast.ObjectProperty) ?Name {
    if (prop.computed) return null;
    switch (tree.data(prop.key)) {
        .identifier_name => |id| return .{ .text = tree.string(id.name) },
        .string_literal => |literal| {
            const text = tree.string(literal.value);
            if (canonicalNumber(text)) |number| return .{ .number = number };
            return .{ .text = text };
        },
        .numeric_literal => |literal| {
            const number = numericValue(tree, literal) orelse return null;
            return .{ .number = number };
        },
        else => return null,
    }
}

/// A string key joins the number it spells only when that spelling is canonical,
/// so `"1"` is the name `1` while `"1e3"` is not the name `1000`.
fn canonicalNumber(text: []const u8) ?f64 {
    // the one number JavaScript spells without a digit
    if (std.mem.eql(u8, text, "Infinity")) return std.math.inf(f64);
    if (!spec.number.isCanonicalString(text)) return null;
    return std.fmt.parseFloat(f64, text) catch null;
}

/// A number key names its value, but a literal the lexer reported as malformed has
/// no value to compare.
fn numericValue(tree: *const ast.Tree, literal: ast.NumericLiteral) ?f64 {
    const raw = tree.string(literal.raw);
    if (literal.kind == .decimal) return std.fmt.parseFloat(f64, raw) catch null;
    const base: u8 = switch (literal.kind) {
        .hex => 16,
        .octal => 8,
        .binary => 2,
        else => unreachable,
    };
    const legacy_octal = literal.kind == .octal and raw[1] != 'o' and raw[1] != 'O';
    var index: usize = if (legacy_octal) 1 else 2;
    var digits: usize = 0;
    while (index < raw.len) : (index += 1) {
        if (raw[index] == '_') continue;
        _ = std.fmt.charToDigit(raw[index], base) catch return null;
        digits += 1;
    }
    if (digits == 0) return null;
    return literal.value(tree);
}

/// tsc names the member by the text of its name, quotes included.
fn duplicateIdentifier(
    tree: *const ast.Tree,
    allocator: Allocator,
    key: NodeIndex,
) Error![]const u8 {
    const span = tree.span(key);
    return allocator.print("Duplicate identifier '{s}'", .{tree.source[span.start..span.end]});
}

fn report(tree: *ast.Tree, node: NodeIndex, message: []const u8) Error!void {
    try tree.addDiagnostic(.{
        .message = message,
        .span = tree.span(node),
        .layer = .semantic,
    });
}
