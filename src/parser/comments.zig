const std = @import("std");
const ast = @import("ast.zig");
const lineBreakLen = @import("lexical.zig").lineBreakLen;

const Error = error{OutOfMemory};
const none = std.math.maxInt(u32);

pub const Index = struct {
    owners: std.ArrayList(u64) = .empty,
    chains: std.AutoHashMapUnmanaged(ast.NodeIndex, Chain) = .empty,
    links: std.ArrayList(u32) = .empty,
    added: std.ArrayList(ast.Comment) = .empty,

    const Chain = struct { first: u32, last: u32 };

    pub inline fn has(self: *const Index, node: ast.NodeIndex) bool {
        std.debug.assert(node != .null);
        const i = @backingInt(node);
        if (i / 64 >= self.owners.items.len) return false;
        return self.owners.items[i / 64] & bit(i) != 0;
    }

    pub inline fn first(self: *const Index, node: ast.NodeIndex) u32 {
        return if (self.has(node)) self.chains.get(node).?.first else none;
    }

    pub fn add(
        self: *Index,
        gpa: std.mem.Allocator,
        source_len: usize,
        node: ast.NodeIndex,
        comment: ast.Comment,
    ) Error!void {
        const id: u32 = @intCast(source_len + self.added.items.len);
        var added = comment;
        added.span = .{ .start = 0, .end = 0 };
        try self.added.append(gpa, added);
        try self.link(gpa, node, id);
    }

    fn link(self: *Index, gpa: std.mem.Allocator, node: ast.NodeIndex, id: u32) Error!void {
        std.debug.assert(node != .null);
        std.debug.assert(id != none);
        if (self.links.items.len <= id) {
            try self.links.appendNTimes(gpa, none, id + 1 - self.links.items.len);
        }
        const entry = try self.chains.getOrPut(gpa, node);
        if (entry.found_existing) {
            std.debug.assert(entry.value_ptr.last < id);
            self.links.items[entry.value_ptr.last] = id;
            entry.value_ptr.last = id;
        } else {
            entry.value_ptr.* = .{ .first = id, .last = id };
            try self.mark(gpa, node);
        }
    }

    pub fn move(
        self: *Index,
        gpa: std.mem.Allocator,
        from: ast.NodeIndex,
        to: ast.NodeIndex,
    ) Error!void {
        std.debug.assert(from != .null);
        std.debug.assert(from != to);
        const moved = (self.chains.fetchRemove(from) orelse return).value;
        self.owners.items[@backingInt(from) / 64] &= ~bit(@backingInt(from));
        if (to == .null) return;
        const entry = try self.chains.getOrPut(gpa, to);
        if (entry.found_existing) {
            entry.value_ptr.* = self.merge(entry.value_ptr.*, moved);
        } else {
            entry.value_ptr.* = moved;
            try self.mark(gpa, to);
        }
    }

    fn merge(self: *Index, a: Chain, b: Chain) Chain {
        const links = self.links.items;
        var left = a.first;
        var right = b.first;
        var tail: u32 = none;
        for (0..links.len + 1) |_| {
            if (left == none and right == none) break;
            const take_left = right == none or (left != none and left < right);
            const id = if (take_left) left else right;
            if (take_left) left = links[id] else right = links[id];
            if (tail != none) links[tail] = id;
            tail = id;
        } else unreachable;
        links[tail] = none;
        return .{ .first = @min(a.first, b.first), .last = @max(a.last, b.last) };
    }

    fn mark(self: *Index, gpa: std.mem.Allocator, node: ast.NodeIndex) Error!void {
        const i = @backingInt(node);
        if (i / 64 >= self.owners.items.len) {
            try self.owners.appendNTimes(gpa, 0, i / 64 + 1 - self.owners.items.len);
        }
        self.owners.items[i / 64] |= bit(i);
    }

    inline fn bit(i: u32) u64 {
        return @as(u64, 1) << @intCast(i % 64);
    }
};

/// Yields the comments of a node in order, from `Tree.commentsOf`.
pub const Iterator = struct {
    tree: *const ast.Tree,
    id: u32,

    pub inline fn next(self: *Iterator) ?ast.Comment {
        const id = self.id;
        if (id == none) return null;
        const index = &self.tree.comment_index;
        self.id = index.links.items[id];
        if (id < self.tree.comments.len) return self.tree.comments[id];
        return index.added.items[id - self.tree.comments.len];
    }
};

pub fn attach(tree: *ast.Tree, list: []ast.Comment) Error!void {
    std.debug.assert(tree.root != .null);
    if (list.len == 0) return;
    const gpa = tree.allocator();
    var walk: Walk = .{
        .spans = tree.nodes.items(.span),
        .data = tree.nodes.items(.data),
        .extras = tree.extras.items,
        .source = tree.source,
        .list = list,
        .index = &tree.comment_index,
        .gpa = gpa,
    };
    defer walk.children.deinit(gpa);
    defer walk.frames.deinit(gpa);
    try walk.children.ensureTotalCapacity(gpa, 256);
    try walk.frames.ensureTotalCapacity(gpa, 64);

    try walk.run(tree.root);
    while (walk.cursor < list.len) try walk.place(tree.root, .inside, false);
    std.debug.assert(walk.frames.items.len == 0);
}

const Child = struct { node: ast.NodeIndex, start: u32, end: u32 };

const Frame = struct { host: ast.NodeIndex, end: u32, children_start: u32, next_child: u32 };

const Walk = struct {
    spans: []const ast.Span,
    data: []const ast.NodeData,
    extras: []const ast.NodeIndex,
    source: []const u8,
    list: []ast.Comment,
    cursor: u32 = 0,
    index: *Index,
    gpa: std.mem.Allocator,
    children: std.ArrayList(Child) = .empty,
    frames: std.ArrayList(Frame) = .empty,

    fn run(self: *Walk, root: ast.NodeIndex) Error!void {
        try self.enter(root, self.spans[@backingInt(root)].end, .null);
        while (self.frames.items.len > 0) {
            const frame = &self.frames.items[self.frames.items.len - 1];
            const prev: Child = if (frame.next_child > frame.children_start)
                self.children.items[frame.next_child - 1]
            else
                .{ .node = .null, .start = 0, .end = 0 };
            if (frame.next_child < self.children.items.len) {
                const child = self.children.items[frame.next_child];
                frame.next_child += 1;
                try self.between(frame.host, prev.node, prev.end, child.node, child.start);
                // invalidates `frame`
                try self.enter(child.node, child.end, frame.host);
            } else {
                try self.between(frame.host, prev.node, prev.end, .null, frame.end);
                self.children.shrinkRetainingCapacity(frame.children_start);
                _ = self.frames.pop();
            }
        }
    }

    fn enter(self: *Walk, node: ast.NodeIndex, end: u32, parent_host: ast.NodeIndex) Error!void {
        if (self.cursor >= self.list.len) return;
        if (self.list[self.cursor].span.start >= end) return;
        const host = if (self.hosts(node)) node else parent_host;
        std.debug.assert(self.hosts(host));

        const children_start: u32 = @intCast(self.children.items.len);
        try self.collectChildren(node);
        std.sort.insertion(Child, self.children.items[children_start..], {}, startsBefore);
        try self.frames.append(self.gpa, .{
            .host = host,
            .end = end,
            .children_start = children_start,
            .next_child = children_start,
        });
    }

    inline fn hosts(self: *const Walk, node: ast.NodeIndex) bool {
        return self.data[@backingInt(node)] != .formal_parameters;
    }

    fn collectChildren(self: *Walk, node: ast.NodeIndex) Error!void {
        switch (self.data[@backingInt(node)]) {
            // quasis are literal text, never comment hosts
            .template_literal => |t| try self.pushRange(t.expressions),
            .ts_template_literal_type => |t| try self.pushRange(t.types),
            inline else => |payload| {
                const T = @TypeOf(payload);
                if (@typeInfo(T) != .@"struct") return;
                const info = @typeInfo(T).@"struct";
                inline for (info.field_names, info.field_types) |name, Field| {
                    if (Field == ast.NodeIndex) {
                        const child = @field(payload, name);
                        if (child != .null) try self.pushChild(child);
                    } else if (Field == ast.IndexRange) {
                        try self.pushRange(@field(payload, name));
                    }
                }
            },
        }
    }

    fn pushRange(self: *Walk, range: ast.IndexRange) Error!void {
        for (self.extras[range.start..][0..range.len]) |child| {
            if (child != .null) try self.pushChild(child);
        }
    }

    inline fn pushChild(self: *Walk, child: ast.NodeIndex) Error!void {
        const node = switch (self.data[@backingInt(child)]) {
            .formal_parameter => |param| param.pattern,
            else => child,
        };
        const span = self.spans[@backingInt(node)];
        std.debug.assert(std.meta.eql(span, self.spans[@backingInt(child)]));
        try self.children.append(self.gpa, .{ .node = node, .start = span.start, .end = span.end });
    }

    fn between(
        self: *Walk,
        host: ast.NodeIndex,
        prev: ast.NodeIndex,
        prev_end: u32,
        next: ast.NodeIndex,
        next_start: u32,
    ) Error!void {
        const has_prev = prev != .null and self.hosts(prev);
        const has_next = next != .null and self.hosts(next);
        while (self.cursor < self.list.len) {
            const span = self.list[self.cursor].span;
            if (span.start >= next_start) return;
            const leads = has_next and self.sameLine(span.end, next_start);
            const trails = has_prev and !leads and self.sameLine(prev_end, span.start);
            if (has_next and !trails) {
                try self.place(next, .before, leads);
            } else if (has_prev) {
                try self.place(prev, .after, trails);
            } else {
                try self.place(host, .inside, false);
            }
        }
    }

    fn place(
        self: *Walk,
        node: ast.NodeIndex,
        position: ast.Comment.Position,
        same_line: bool,
    ) Error!void {
        const comment = &self.list[self.cursor];
        comment.position = position;
        comment.same_line = same_line;
        try self.index.link(self.gpa, node, self.cursor);
        self.cursor += 1;
    }

    fn sameLine(self: *const Walk, a: u32, b: u32) bool {
        const end = @max(a, b);
        var at: usize = @min(a, b);
        while (std.mem.findAnyPos(u8, self.source[0..end], at, "\n\r\xe2")) |found| {
            if (lineBreakLen(self.source, found) > 0) return false;
            at = found + 1;
        }
        return true;
    }

    fn startsBefore(_: void, a: Child, b: Child) bool {
        return a.start < b.start;
    }
};

/// `@ts-ignore` / `@ts-expect-error` 压掉紧跟其后的语义诊断。tsc 只压语义诊断，解析/词法
/// 诊断照报，判据是 `parse_error`，再加上 `suppressible`（由检查层判、tsc 却按解析诊断
/// 报的那几条）。两条指令在抑制上等价，差别只在 `@ts-expect-error` 未命中时 tsc 另报
/// TS2578——那要拿全文件的类型诊断来算，yuku 这一层没有那些诊断，交给上层。
///
/// 口径（tsc 7.1.1-rc 实测）：指令按注释的**结束行**入表，同一结束行只留一条（后出现的
/// 覆盖前面的）；诊断从自身行的上一行向上走，途经的行只能是空行或 `//` 注释行，别的行
/// （含块注释行）就地打断；命中即抑制该行全部语义诊断。行首表算一次，走查只做二分与
/// 有限的向上步进。
pub fn suppressDirectives(tree: *ast.Tree) Error!void {
    if (tree.comments.len == 0) return;
    const gpa = tree.allocator();
    var directives: std.AutoHashMapUnmanaged(u32, void) = .empty;
    defer directives.deinit(gpa);
    var starts: std.ArrayList(u32) = .empty;
    defer starts.deinit(gpa);
    for (tree.comments) |comment| {
        if (!isDirective(tree, comment)) continue;
        if (starts.items.len == 0) try lineStarts(&starts, gpa, tree.source);
        try directives.put(gpa, lineOf(starts.items, comment.span.end), {});
    }
    if (directives.count() == 0) return;

    const diagnostics = &tree.diagnostics;
    var kept: usize = 0;
    for (diagnostics.items) |diagnostic| {
        if (diagnostic.suppressible and !diagnostic.parse_error and
            suppressed(&directives, starts.items, tree.source, diagnostic.span.start)) continue;
        diagnostics.items[kept] = diagnostic;
        kept += 1;
    }
    diagnostics.shrinkRetainingCapacity(kept);
}

fn isDirective(tree: *const ast.Tree, comment: ast.Comment) bool {
    // 手工加的注释没有 span，不来自源码，也就不是指令
    if (comment.span.end <= comment.span.start) return false;
    return switch (comment.type) {
        // `///` 与 `//` 一样算，值里因此会多一个斜杠
        .line => {
            var text = tree.string(comment.value);
            if (text.len > 0 and text[0] == '/') text = text[1..];
            return isDirectiveText(std.mem.trimStart(u8, text, " \t"));
        },
        // 块注释只看最后一行：`/*\n @ts-ignore */` 算，`/*\n @ts-ignore\n*/` 不算
        .block => {
            const raw = tree.source[comment.span.start..comment.span.end];
            return isDirectiveText(std.mem.trimStart(u8, raw[lastLineStart(raw)..], "/* \t"));
        },
    };
}

/// 指令名按前缀认，后面跟什么都不影响（tsc 的 `commentDirectiveRegEx*` 也只看前缀）。
fn isDirectiveText(text: []const u8) bool {
    return std.mem.startsWith(u8, text, "@ts-ignore") or
        std.mem.startsWith(u8, text, "@ts-expect-error");
}

fn suppressed(
    directives: *const std.AutoHashMapUnmanaged(u32, void),
    starts: []const u32,
    source: []const u8,
    at: u32,
) bool {
    var line = lineOf(starts, at);
    while (line > 0) {
        line -= 1;
        if (directives.contains(line)) return true;
        if (!blankOrComment(source, starts, line)) return false;
    }
    return false;
}

/// 指令和诊断之间只允许空行与 `//` 注释行，块注释行（哪怕只有 `*/`）也算打断。
fn blankOrComment(source: []const u8, starts: []const u32, line: u32) bool {
    const from = starts[line];
    const to = if (line + 1 < starts.len) starts[line + 1] else source.len;
    const text = std.mem.trim(u8, source[from..to], " \t\r\n");
    return text.len == 0 or std.mem.startsWith(u8, text, "//");
}

fn lineStarts(out: *std.ArrayList(u32), gpa: std.mem.Allocator, source: []const u8) Error!void {
    try out.append(gpa, 0);
    var at: usize = 0;
    while (at < source.len) {
        const len = lineBreakLen(source, at);
        if (len == 0) {
            at += 1;
            continue;
        }
        at += len;
        try out.append(gpa, @intCast(at));
    }
}

/// 最后一个行首在 `text` 内的偏移。
fn lastLineStart(text: []const u8) usize {
    var start: usize = 0;
    var at: usize = 0;
    while (at < text.len) {
        const len = lineBreakLen(text, at);
        if (len == 0) {
            at += 1;
            continue;
        }
        at += len;
        start = at;
    }
    return start;
}

fn lineOf(starts: []const u32, at: u32) u32 {
    var low: usize = 0;
    var high = starts.len;
    while (low + 1 < high) {
        const mid = low + (high - low) / 2;
        if (starts[mid] <= at) low = mid else high = mid;
    }
    return @intCast(low);
}
