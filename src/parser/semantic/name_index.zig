const std = @import("std");

const Allocator = std.mem.Allocator;
const no_slot = std.math.maxInt(u32);

pub const NameId = enum(u32) { none = no_slot, _ };

pub const Names = struct {
    edges: std.ArrayList(Edge) = .empty,
    count: u32 = 0,

    const Edge = struct {
        label: []const u8,
        sibling: u32 = no_slot,
        child: u32 = no_slot,
        name: NameId = .none,
    };

    fn append(self: *Names, allocator: Allocator, edge: Edge) Allocator.Error!u32 {
        const i: u32 = @intCast(self.edges.items.len);
        try self.edges.append(allocator, edge);
        return i;
    }

    pub fn find(self: *const Names, bytes: []const u8) NameId {
        if (self.edges.items.len == 0) return .none;
        const edges = self.edges.items;
        var parent: u32 = 0;
        var rest = bytes;
        while (rest.len != 0) {
            var child = edges[parent].child;
            while (child != no_slot and edges[child].label[0] != rest[0]) child = edges[child].sibling;
            if (child == no_slot) return .none;
            const label = edges[child].label;
            if (!std.mem.startsWith(u8, rest, label)) return .none;
            parent = child;
            rest = rest[label.len..];
        }
        return edges[parent].name;
    }

    pub fn intern(self: *Names, allocator: Allocator, bytes: []const u8) Allocator.Error!NameId {
        if (self.edges.items.len == 0) _ = try self.append(allocator, .{ .label = "" });
        var parent: u32 = 0;
        var rest = bytes;
        while (rest.len != 0) {
            const edges = self.edges.items;
            var prev: u32 = no_slot;
            var child = edges[parent].child;
            // 同层首字节各不相同，最多比较 256 次。
            while (child != no_slot and edges[child].label[0] != rest[0]) {
                prev = child;
                child = edges[child].sibling;
            }
            if (child == no_slot) break;
            const old = edges[child];
            const limit = @min(old.label.len, rest.len);
            const shared = std.mem.indexOfDiff(u8, old.label[0..limit], rest[0..limit]) orelse limit;
            if (shared == old.label.len) {
                parent = child;
                rest = rest[shared..];
                continue;
            }
            const prefix = try self.append(allocator, .{
                .label = old.label[0..shared],
                .sibling = old.sibling,
                .child = child,
            });
            const updated = self.edges.items;
            if (prev == no_slot) updated[parent].child = prefix else updated[prev].sibling = prefix;
            updated[child].label = old.label[shared..];
            updated[child].sibling = no_slot;
            parent = prefix;
            rest = rest[shared..];
            break;
        }
        if (rest.len != 0) {
            const child = try self.append(allocator, .{ .label = rest, .sibling = self.edges.items[parent].child });
            self.edges.items[parent].child = child;
            parent = child;
        }
        const edge = &self.edges.items[parent];
        if (edge.name == .none) {
            edge.name = @fromBackingInt(self.count);
            self.count += 1;
        }
        return edge.name;
    }
};

// Patricia 只存有分叉的位；插入和查询最多走固定的 64 位。
pub const Branches = struct {
    list: std.ArrayList(Branch) = .empty,
    root: Link = .{ .slot = 0 },

    const Link = packed struct(u32) { slot: u31, branch: bool = false };
    const Branch = struct { children: [2]Link, bit: u6 };

    fn direction(key: u64, bit: u6) u1 {
        return @truncate(key >> bit);
    }

    pub fn leaf(self: *const Branches, key: u64) u31 {
        var link = self.root;
        while (link.branch) {
            const branch = self.list.items[link.slot];
            link = branch.children[direction(key, branch.bit)];
        }
        return link.slot;
    }

    pub fn split(self: *Branches, allocator: Allocator, key: u64, old: u64, slot: u31) Allocator.Error!void {
        std.debug.assert(key != old);
        const bit: u6 = @intCast(63 - @clz(key ^ old));
        const branch_id: u31 = @intCast(self.list.items.len);
        try self.list.ensureUnusedCapacity(allocator, 1);
        var link = &self.root;
        while (link.branch and self.list.items[link.slot].bit > bit) {
            link = &self.list.items[link.slot].children[direction(key, self.list.items[link.slot].bit)];
        }
        const dir = direction(key, bit);
        var branch: Branch = .{ .children = undefined, .bit = bit };
        branch.children[dir] = .{ .slot = slot };
        branch.children[dir ^ 1] = link.*;
        link.* = .{ .slot = branch_id, .branch = true };
        self.list.appendAssumeCapacity(branch);
    }
};
