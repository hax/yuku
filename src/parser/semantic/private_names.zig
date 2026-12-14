const std = @import("std");
const ast = @import("../ast.zig");

const Allocator = std.mem.Allocator;
const NodeIndex = ast.NodeIndex;

pub const PrivateGroupId = enum(u32) { none = std.math.maxInt(u32), _ };
pub const PrivateSide = enum(u8) { instance, static_ };

pub const PrivateGroups = struct {
    instance: PrivateGroupId = .none,
    static_: PrivateGroupId = .none,
};

pub const PrivateName = struct {
    role: enum(u8) { declaration, member, brand_check, super_member },
    lexical: PrivateGroups,
};

pub const PrivateGroup = struct {
    class_node: NodeIndex,
    side: PrivateSide,
    shadowed: PrivateGroups,
};

const GroupRow = struct {
    group: PrivateGroup,
    start: u32 = 0,
    len: u32 = 0,
};

const NameRow = struct {
    node: NodeIndex,
    name: PrivateName,
};

pub const Table = struct {
    names: NameRows = .{},
    groups: []const GroupRow = &.{},
    decls: []const NodeIndex = &.{},

    pub fn nameOf(self: *const Table, node: NodeIndex) ?PrivateName {
        if (self.names.rows.len == 0) return null;
        const row = self.names.leaf(node);
        return if (row.node == node) row.name else null;
    }

    pub fn group(self: *const Table, id: PrivateGroupId) PrivateGroup {
        return self.groups[@backingInt(id)].group;
    }

    pub fn groupDecls(self: *const Table, id: PrivateGroupId) []const NodeIndex {
        const row = self.groups[@backingInt(id)];
        return self.decls[row.start..][0..row.len];
    }
};

const NameRows = struct {
    rows: []const NameRow = &.{},
    branches: []const Branch = &.{},
    root: Link = .{ .slot = 0 },

    // 每条记录独占一个私有叶节点和一个非私有父节点，因此下标装得进 u31。
    const Link = packed struct(u32) { slot: u31, branch: bool = false };
    const Branch = struct { children: [2]Link, bit: u5 };

    fn direction(node: NodeIndex, bit: u5) u1 {
        return @truncate(@backingInt(node) >> bit);
    }

    fn leaf(self: *const NameRows, node: NodeIndex) NameRow {
        var link = self.root;
        while (link.branch) {
            const branch = self.branches[link.slot];
            link = branch.children[direction(node, branch.bit)];
        }
        return self.rows[link.slot];
    }

    fn build(allocator: Allocator, rows: []const NameRow) Allocator.Error!NameRows {
        var result: NameRows = .{ .rows = rows };
        if (rows.len < 2) return result;
        const branches = try allocator.alloc(Branch, rows.len - 1);
        result.branches = branches;
        var count: u31 = 0;
        // 按最高不同位分叉，建表和查询最多走固定的 32 位，不依赖散列分布。
        for (rows[1..], 1..) |row, i| {
            const diff = @backingInt(row.node) ^ @backingInt(result.leaf(row.node).node);
            if (diff == 0) continue;
            const bit: u5 = @intCast(31 - @clz(diff));
            var link = &result.root;
            while (link.branch and branches[link.slot].bit > bit) {
                link = &branches[link.slot].children[direction(row.node, branches[link.slot].bit)];
            }
            const dir = direction(row.node, bit);
            var branch: Branch = .{ .children = undefined, .bit = bit };
            branch.children[dir] = .{ .slot = @intCast(i) };
            branch.children[dir ^ 1] = link.*;
            branches[count] = branch;
            link.* = .{ .slot = count, .branch = true };
            count += 1;
        }
        result.branches = branches[0..count];
        return result;
    }
};

const SlotId = enum(u32) { root = 0, none = std.math.maxInt(u32), _ };

const Slots = struct {
    nodes: std.ArrayList(Edge) = .empty,

    const Edge = struct {
        label: []const u8,
        next: SlotId = .none,
        child: SlotId = .none,
        binding: PrivateGroups = .{},
    };

    fn at(self: *const Slots, id: SlotId) *Edge {
        return &self.nodes.items[@backingInt(id)];
    }

    fn append(self: *Slots, allocator: Allocator, edge: Edge) Allocator.Error!SlotId {
        const id: SlotId = @fromBackingInt(@intCast(self.nodes.items.len));
        try self.nodes.append(allocator, edge);
        return id;
    }

    fn find(self: *const Slots, bytes: []const u8) PrivateGroups {
        if (self.nodes.items.len == 0) return .{};
        var parent: SlotId = .root;
        var rest = bytes;
        while (rest.len != 0) {
            var child = self.at(parent).child;
            while (child != .none and self.at(child).label[0] != rest[0]) child = self.at(child).next;
            if (child == .none) return .{};
            const label = self.at(child).label;
            if (!std.mem.startsWith(u8, rest, label)) return .{};
            parent = child;
            rest = rest[label.len..];
        }
        return self.at(parent).binding;
    }

    fn intern(self: *Slots, allocator: Allocator, bytes: []const u8) Allocator.Error!SlotId {
        if (self.nodes.items.len == 0) _ = try self.append(allocator, .{ .label = "" });
        var parent: SlotId = .root;
        var rest = bytes;
        while (rest.len != 0) {
            var prev: SlotId = .none;
            var child = self.at(parent).child;
            while (child != .none and self.at(child).label[0] != rest[0]) {
                prev = child;
                child = self.at(child).next;
            }
            if (child == .none) break;
            const old = self.at(child).*;
            const limit = @min(old.label.len, rest.len);
            const shared = std.mem.indexOfDiff(u8, old.label[0..limit], rest[0..limit]) orelse limit;
            if (shared == old.label.len) {
                parent = child;
                rest = rest[shared..];
                continue;
            }

            // 分裂后旧槽保留原下标，尚未弹出的恢复记录仍能找到它。
            const prefix = try self.append(allocator, .{
                .label = old.label[0..shared],
                .next = old.next,
                .child = child,
            });
            if (prev == .none) self.at(parent).child = prefix else self.at(prev).next = prefix;
            self.at(child).label = old.label[shared..];
            self.at(child).next = .none;
            parent = prefix;
            rest = rest[shared..];
            break;
        }
        if (rest.len == 0) return parent;
        const child = try self.append(allocator, .{ .label = rest, .next = self.at(parent).child });
        self.at(parent).child = child;
        return child;
    }
};

pub const Builder = struct {
    slots: Slots = .{},
    undo: std.ArrayList(Undo) = .empty,
    rows: std.ArrayList(NameRow) = .empty,
    groups: std.ArrayList(GroupRow) = .empty,

    const Undo = struct { class_node: NodeIndex, slot: SlotId, binding: PrivateGroups };

    pub fn enterClassBody(
        self: *Builder,
        allocator: Allocator,
        tree: *const ast.Tree,
        class_node: NodeIndex,
        body_node: NodeIndex,
        body: ast.ClassBody,
    ) Allocator.Error!void {
        if (class_node == .null) return;
        const parent = tree.data(class_node);
        if (parent != .class or parent.class.body != body_node) return;

        for (tree.extra(body.body)) |child| {
            if (child == .null) continue;
            switch (tree.data(child)) {
                inline .property_definition, .method_definition => |element| {
                    if (element.computed or element.key == .null) continue;
                    const key = tree.data(element.key);
                    if (key != .private_identifier) continue;
                    const name = tree.string(key.private_identifier.name);
                    const side: PrivateSide = if (element.static) .static_ else .instance;
                    try self.declare(allocator, class_node, element.key, side, name);
                },
                else => {},
            }
        }
    }

    fn declare(
        self: *Builder,
        allocator: Allocator,
        class_node: NodeIndex,
        key: NodeIndex,
        side: PrivateSide,
        bytes: []const u8,
    ) Allocator.Error!void {
        const slot = try self.slots.intern(allocator, bytes);
        const binding = &self.slots.at(slot).binding;
        const active = if (binding.instance != .none) binding.instance else binding.static_;
        const shadowed = if (active != .none and self.groups.items[@backingInt(active)].group.class_node == class_node)
            self.groups.items[@backingInt(active)].group.shadowed
        else blk: {
            const old = binding.*;
            try self.undo.append(allocator, .{ .class_node = class_node, .slot = slot, .binding = old });
            binding.* = .{};
            break :blk old;
        };
        const group_id = if (side == .static_) &binding.static_ else &binding.instance;
        if (group_id.* == .none) {
            group_id.* = @fromBackingInt(@intCast(self.groups.items.len));
            try self.groups.append(allocator, .{
                .group = .{ .class_node = class_node, .side = side, .shadowed = shadowed },
            });
        }
        self.groups.items[@backingInt(group_id.*)].len += 1;
        try self.rows.append(allocator, .{ .node = key, .name = .{
            .role = .declaration,
            .lexical = if (side == .static_) .{ .static_ = group_id.* } else .{ .instance = group_id.* },
        } });
    }

    pub fn exitClassBody(self: *Builder, class_node: NodeIndex) void {
        while (self.undo.items.len != 0) {
            const entry = self.undo.items[self.undo.items.len - 1];
            if (entry.class_node != class_node) break;
            self.slots.at(entry.slot).binding = entry.binding;
            _ = self.undo.pop();
        }
    }

    pub fn use(
        self: *Builder,
        allocator: Allocator,
        tree: *const ast.Tree,
        parent: NodeIndex,
        node: NodeIndex,
        name: ast.PrivateIdentifier,
    ) Allocator.Error!void {
        if (parent == .null) return;
        const role: @FieldType(PrivateName, "role") = switch (tree.data(parent)) {
            .member_expression => |member| blk: {
                if (member.computed or member.property != node) return;
                break :blk if (member.object != .null and tree.data(member.object) == .super)
                    .super_member
                else
                    .member;
            },
            .binary_expression => |binary| if (binary.operator == .in and binary.left == node)
                .brand_check
            else
                return,
            else => return,
        };
        try self.rows.append(allocator, .{ .node = node, .name = .{
            .role = role,
            .lexical = self.slots.find(tree.string(name.name)),
        } });
    }

    pub fn finish(self: *Builder, allocator: Allocator) Allocator.Error!Table {
        std.debug.assert(self.undo.items.len == 0);
        if (self.rows.items.len == 0) return .{};
        const groups = self.groups.items;
        var end: u32 = 0;
        for (groups) |*row| {
            end += row.len;
            row.start = end;
        }
        const decls = try allocator.alloc(NodeIndex, end);
        // 倒填每组区间，保留类体预收声明时的源码顺序。
        var i = self.rows.items.len;
        while (i != 0) {
            i -= 1;
            const row = self.rows.items[i];
            if (row.name.role != .declaration) continue;
            const lexical = row.name.lexical;
            const id = if (lexical.instance != .none) lexical.instance else lexical.static_;
            const group = &groups[@backingInt(id)];
            group.start -= 1;
            decls[group.start] = row.node;
        }
        return .{
            .names = try NameRows.build(allocator, self.rows.items),
            .groups = groups,
            .decls = decls,
        };
    }
};
