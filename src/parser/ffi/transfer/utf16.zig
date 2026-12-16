const std = @import("std");

pub const Offsets = struct {
    ascii_len: u32,
    bytes_len: u32,
    units_len: u32,
    block_first: u32,
    bases: []u32,
    starts: []u64,

    pub fn init(gpa: std.mem.Allocator, text: []const u8) error{OutOfMemory}!Offsets {
        std.debug.assert(text.len <= std.math.maxInt(u32));
        const bytes_len: u32 = @intCast(text.len);
        const ascii_len = asciiPrefixLen(text);
        if (ascii_len == bytes_len) {
            return .{
                .ascii_len = ascii_len,
                .bytes_len = bytes_len,
                .units_len = bytes_len,
                .block_first = 0,
                .bases = &.{},
                .starts = &.{},
            };
        }
        std.debug.assert(ascii_len < bytes_len);

        const block_first = @divFloor(ascii_len, block_size);
        const blocks_count = @divFloor(bytes_len, block_size) - block_first + 1;

        const bases = try gpa.alloc(u32, blocks_count);
        errdefer gpa.free(bases);
        const starts = try gpa.alloc(u64, blocks_count);

        var total: u32 = block_first * block_size;
        var carry: u64 = 0;
        var validity: Utf8Validity = .{};
        var well_formed = true;
        for (bases, starts, block_first..) |*base, *start, block| {
            const masks = blockMasks(text, block * block_size);
            if (!validity.check(text, block * block_size, masks)) {
                well_formed = false;
                break;
            }
            start.* = (masks.starts | (masks.four_byte_leads << 1) | carry) & masks.in_text;
            carry = masks.four_byte_leads >> (block_size - 1);
            base.* = total;
            total += @popCount(start.*);
        }
        if (well_formed) std.debug.assert(total < bytes_len);
        const units = if (well_formed) total else fillMalformed(text, block_first, bases, starts);
        std.debug.assert(units <= bytes_len);

        return .{
            .ascii_len = ascii_len,
            .bytes_len = bytes_len,
            .units_len = units,
            .block_first = block_first,
            .bases = bases,
            .starts = starts,
        };
    }

    pub fn deinit(offsets: *Offsets, gpa: std.mem.Allocator) void {
        gpa.free(offsets.bases);
        gpa.free(offsets.starts);
        offsets.* = undefined;
    }

    pub inline fn at(offsets: *const Offsets, offset: u32) u32 {
        std.debug.assert(offset <= offsets.bytes_len);
        if (offset <= offsets.ascii_len) return offset;
        const block = @divFloor(offset, block_size) - offsets.block_first;
        const below = (@as(u64, 1) << @intCast(offset % block_size)) - 1;
        const units = offsets.bases[block] + @popCount(offsets.starts[block] & below);
        std.debug.assert(units <= offsets.units_len);
        return units;
    }

    fn fillMalformed(text: []const u8, block_first: u32, bases: []u32, starts: []u64) u32 {
        @memset(starts, 0);
        var decoder: ReplacementDecoder = .{ .text = text };
        while (decoder.next()) |event| {
            markUnitStart(starts, block_first, event.start);
            if (event.units == 2) markUnitStart(starts, block_first, event.start + 1);
        }
        var units: u32 = block_first * block_size;
        for (bases, starts) |*base, start| {
            base.* = units;
            units += @popCount(start);
        }
        return units;
    }

    fn markUnitStart(starts: []u64, block_first: u32, offset: u32) void {
        if (offset < block_first * block_size) return;
        const block = @divFloor(offset, block_size) - block_first;
        starts[block] |= @as(u64, 1) << @intCast(offset % block_size);
    }
};

const block_size = 64;

const Masks = struct {
    starts: u64 = 0,
    four_byte_leads: u64 = 0,
    in_text: u64,
    continuation: u64 = 0,
    two_leads: u64 = 0,
    three_leads: u64 = 0,
    four_leads: u64 = 0,
    special_leads: u64 = 0,
    invalid_leads: u64 = 0,
};

fn blockMasks(text: []const u8, offset: usize) Masks {
    std.debug.assert(offset <= text.len);
    var block: [block_size]u8 = @splat(0);
    const count = @min(block_size, text.len - offset);
    @memcpy(block[0..count], text[offset..][0..count]);

    var masks: Masks = .{
        .in_text = if (count == block_size)
            ~@as(u64, 0)
        else
            (@as(u64, 1) << @intCast(count)) - 1,
    };
    inline for (0..block_size / 16) |lane| {
        const chunk: @Vector(16, u8) = block[lane * 16 ..][0..16].*;
        const continuation = chunk & @as(@Vector(16, u8), @splat(0xC0)) ==
            @as(@Vector(16, u8), @splat(0x80));
        const shift = lane * 16;
        masks.continuation |= @as(u64, @as(u16, @bitCast(continuation))) << shift;
        masks.starts |= @as(u64, ~@as(u16, @bitCast(continuation))) << shift;
        masks.four_byte_leads |= leadMask(chunk >= splat(0xF0), shift);
        masks.two_leads |= leadMask((chunk & splat(0xE0)) == splat(0xC0), shift);
        masks.three_leads |= leadMask((chunk & splat(0xF0)) == splat(0xE0), shift);
        masks.four_leads |= leadMask((chunk & splat(0xF8)) == splat(0xF0), shift);
        masks.special_leads |= leadMask((chunk == splat(0xE0)) | (chunk == splat(0xED)) |
            (chunk == splat(0xF0)) | (chunk == splat(0xF4)), shift);
        masks.invalid_leads |= leadMask(((chunk & splat(0xFE)) == splat(0xC0)) | (chunk >= splat(0xF5)), shift);
    }
    return masks;
}

fn splat(value: u8) @Vector(16, u8) {
    return @splat(value);
}

fn leadMask(value: @Vector(16, bool), shift: usize) u64 {
    return @as(u64, @as(u16, @bitCast(value))) << @intCast(shift);
}

const Utf8Validity = struct {
    expected: u64 = 0,

    fn check(self: *Utf8Validity, text: []const u8, offset: usize, masks: Masks) bool {
        const lead_1 = masks.two_leads | masks.three_leads | masks.four_leads;
        const lead_2 = masks.three_leads | masks.four_leads;
        const expected = self.expected | lead_1 << 1 | lead_2 << 2 | masks.four_leads << 3;
        const valid = masks.invalid_leads == 0 and masks.continuation == expected and
            specialSecondBytes(text, offset, masks.special_leads);
        self.expected = lead_1 >> 63 | lead_2 >> 62 | masks.four_leads >> 61;
        return valid;
    }
};

fn specialSecondBytes(text: []const u8, offset: usize, leads: u64) bool {
    var remaining = leads;
    while (remaining != 0) {
        const at = offset + @ctz(remaining);
        if (at + 1 >= text.len) return false;
        const second = text[at + 1];
        const valid = switch (text[at]) {
            0xE0 => second >= 0xA0 and second <= 0xBF,
            0xED => second >= 0x80 and second <= 0x9F,
            0xF0 => second >= 0x90 and second <= 0xBF,
            0xF4 => second >= 0x80 and second <= 0x8F,
            else => unreachable,
        };
        if (!valid) return false;
        remaining &= remaining - 1;
    }
    return true;
}

fn isWellFormed(text: []const u8) bool {
    const block_first = @divFloor(asciiPrefixLen(text), block_size);
    const blocks_count = @divFloor(text.len, block_size) - block_first + 1;
    var validity: Utf8Validity = .{};
    for (block_first..block_first + blocks_count) |block| {
        const offset = block * block_size;
        if (!validity.check(text, offset, blockMasks(text, offset))) return false;
    }
    return true;
}

const ReplacementDecoder = struct {
    text: []const u8,
    index: u32 = 0,

    const Event = struct { start: u32, units: u2 };

    fn next(self: *ReplacementDecoder) ?Event {
        if (self.index >= self.text.len) return null;
        const start = self.index;
        const first = self.text[start];
        var needed: u32 = undefined;
        var lower: u8 = 0x80;
        var upper: u8 = 0xBF;
        switch (first) {
            0x00...0x7F => {
                self.index += 1;
                return .{ .start = start, .units = 1 };
            },
            0xC2...0xDF => needed = 1,
            0xE0...0xEF => {
                needed = 2;
                if (first == 0xE0) lower = 0xA0;
                if (first == 0xED) upper = 0x9F;
            },
            0xF0...0xF4 => {
                needed = 3;
                if (first == 0xF0) lower = 0x90;
                if (first == 0xF4) upper = 0x8F;
            },
            else => {
                self.index += 1;
                return .{ .start = start, .units = 1 };
            },
        }
        var continuation: u32 = 1;
        while (continuation <= needed) : (continuation += 1) {
            const at = start + continuation;
            if (at >= self.text.len) {
                self.index = @intCast(self.text.len);
                return .{ .start = start, .units = 1 };
            }
            const byte = self.text[at];
            if (byte < lower or byte > upper) {
                self.index = at;
                return .{ .start = start, .units = 1 };
            }
            lower = 0x80;
            upper = 0xBF;
        }
        self.index = start + needed + 1;
        return .{ .start = start, .units = if (needed == 3) 2 else 1 };
    }
};

pub const Bytes = struct {
    units_len: u32,
    starts: []u32,

    pub fn init(gpa: std.mem.Allocator, text: []const u8) error{OutOfMemory}!Bytes {
        std.debug.assert(text.len <= std.math.maxInt(u32));
        const ascii_len = asciiPrefixLen(text);
        if (ascii_len == text.len) return .{ .units_len = ascii_len, .starts = &.{} };

        const well_formed = isWellFormed(text);
        var units_len: u32 = 0;
        if (well_formed) {
            for (text) |byte| {
                if (byte & 0xC0 != 0x80) units_len += 1;
                if (byte >= 0xF0) units_len += 1;
            }
        } else {
            var decoder: ReplacementDecoder = .{ .text = text };
            while (decoder.next()) |event| units_len += event.units;
        }
        std.debug.assert(units_len <= text.len);
        const starts = try gpa.alloc(u32, units_len + 1);
        var unit: u32 = 0;
        if (well_formed) {
            for (text, 0..) |byte, index| {
                if (byte & 0xC0 == 0x80) continue;
                starts[unit] = @intCast(index);
                unit += 1;
                if (byte >= 0xF0) {
                    starts[unit] = @intCast(index);
                    unit += 1;
                }
            }
        } else {
            var decoder: ReplacementDecoder = .{ .text = text };
            while (decoder.next()) |event| {
                starts[unit] = event.start;
                unit += 1;
                if (event.units == 2) {
                    starts[unit] = event.start;
                    unit += 1;
                }
            }
        }
        std.debug.assert(unit == units_len);
        starts[units_len] = @intCast(text.len);
        return .{ .units_len = units_len, .starts = starts };
    }

    pub fn deinit(bytes: *Bytes, gpa: std.mem.Allocator) void {
        gpa.free(bytes.starts);
        bytes.* = undefined;
    }

    pub inline fn at(bytes: *const Bytes, unit: u32) u32 {
        std.debug.assert(unit <= bytes.units_len);
        if (bytes.starts.len == 0) return unit;
        return bytes.starts[unit];
    }
};

pub const LoneSurrogates = enum { replace, keep };

pub fn encodeUtf8(
    units: []align(1) const u16,
    target: []u8,
    comptime lone: LoneSurrogates,
) []u8 {
    std.debug.assert(target.len >= units.len * 3);
    var source_index: usize = 0;
    var target_index: usize = 0;
    while (source_index < units.len) {
        if (units.len - source_index >= 16) {
            const chunk: @Vector(16, u16) = units[source_index..][0..16].*;
            if (@reduce(.Or, chunk & @as(@Vector(16, u16), @splat(0xFF80))) == 0) {
                const bytes: @Vector(16, u8) = @truncate(chunk);
                target[target_index..][0..16].* = bytes;
                source_index += 16;
                target_index += 16;
                continue;
            }
        }
        const end = @min(source_index + 16, units.len);
        while (source_index < end) {
            const unit = units[source_index];
            const next: u16 = if (source_index + 1 < units.len) units[source_index + 1] else 0;
            const encoded = encodeUnit(unit, next, target[target_index..], lone);
            source_index += encoded.units;
            target_index += encoded.bytes;
        }
    }
    std.debug.assert(source_index == units.len);
    std.debug.assert(target_index <= target.len);
    return target[0..target_index];
}

const Encoded = struct { units: u2, bytes: u3 };

fn encodeUnit(unit: u16, next: u16, target: []u8, comptime lone: LoneSurrogates) Encoded {
    std.debug.assert(target.len >= 3);
    if (unit < 0x80) {
        target[0] = @intCast(unit);
        return .{ .units = 1, .bytes = 1 };
    }
    if (unit < 0x800) {
        target[0] = @intCast(0xC0 | (unit >> 6));
        target[1] = @intCast(0x80 | (unit & 0x3F));
        return .{ .units = 1, .bytes = 2 };
    }
    if (unit >= 0xD800 and unit <= 0xDBFF and next >= 0xDC00 and next <= 0xDFFF) {
        const code_point = 0x10000 + ((@as(u21, unit) - 0xD800) << 10) + (next - 0xDC00);
        std.debug.assert(code_point <= 0x10FFFF);
        std.debug.assert(target.len >= 4);
        target[0] = @intCast(0xF0 | (code_point >> 18));
        target[1] = @intCast(0x80 | ((code_point >> 12) & 0x3F));
        target[2] = @intCast(0x80 | ((code_point >> 6) & 0x3F));
        target[3] = @intCast(0x80 | (code_point & 0x3F));
        return .{ .units = 2, .bytes = 4 };
    }
    const surrogate = unit >= 0xD800 and unit <= 0xDFFF;
    const code_point: u16 = if (lone == .replace and surrogate) 0xFFFD else unit;
    target[0] = @intCast(0xE0 | (code_point >> 12));
    target[1] = @intCast(0x80 | ((code_point >> 6) & 0x3F));
    target[2] = @intCast(0x80 | (code_point & 0x3F));
    return .{ .units = 1, .bytes = 3 };
}

fn asciiPrefixLen(text: []const u8) u32 {
    const high: @Vector(16, u8) = @splat(0x80);
    var index: usize = 0;
    while (text.len - index >= 64) : (index += 64) {
        const block: @Vector(64, u8) = text[index..][0..64].*;
        if (@reduce(.Or, block & @as(@Vector(64, u8), @splat(0x80))) != 0) break;
    }
    while (text.len - index >= 16) : (index += 16) {
        const chunk: @Vector(16, u8) = text[index..][0..16].*;
        if (@reduce(.Or, chunk & high) != 0) break;
    }
    while (index < text.len and text[index] < 0x80) index += 1;
    return @intCast(index);
}

const testing = std.testing;

fn expectEncoded(units: []const u16, expected: []const u8) !void {
    var target: [160]u8 = undefined;
    const encoded = encodeUtf8(units, target[0 .. units.len * 3], .replace);
    try testing.expectEqualSlices(u8, expected, encoded);
}

test "encodeUtf8 encodes every sequence length and replaces lone surrogates" {
    try expectEncoded(&.{}, "");
    try expectEncoded(&.{ 'a', 0x7F }, "a\x7F");
    try expectEncoded(&.{ 0x80, 0x7FF }, "\u{80}\u{7FF}");
    try expectEncoded(&.{ 0x800, 0xFFFF }, "\u{800}\u{FFFF}");
    try expectEncoded(&.{ 0xD83D, 0xDE00 }, "\u{1F600}");
    try expectEncoded(&.{ 0xDBFF, 0xDFFF }, "\u{10FFFF}");
    try expectEncoded(&.{0xD800}, "\u{FFFD}");
    try expectEncoded(&.{ 0xDC00, 0xD800 }, "\u{FFFD}\u{FFFD}");
    try expectEncoded(&.{ 0xD800, 'a' }, "\u{FFFD}a");
}

test "encodeUtf8 keeps lone surrogates as WTF-8" {
    const units = [_]u16{ 0xD800, 'a', 0xDFFF, 0xD83D, 0xDE00 };
    var target: [units.len * 3]u8 = undefined;
    const encoded = encodeUtf8(&units, &target, .keep);
    try testing.expectEqualSlices(u8, "\xED\xA0\x80a\xED\xBF\xBF\u{1F600}", encoded);
}

test "Bytes inverts Offsets at every unit boundary" {
    const text = "a\u{E9}b\u{4E2D}c\u{1F600}d";
    var offsets: Offsets = try .init(testing.allocator, text);
    defer offsets.deinit(testing.allocator);
    var bytes: Bytes = try .init(testing.allocator, text);
    defer bytes.deinit(testing.allocator);

    try testing.expectEqual(offsets.units_len, bytes.units_len);
    var index: u32 = 0;
    while (index < text.len) {
        const len = std.unicode.utf8ByteSequenceLength(text[index]) catch unreachable;
        try testing.expectEqual(index, bytes.at(offsets.at(index)));
        index += len;
    }
    try testing.expectEqual(@as(u32, text.len), bytes.at(bytes.units_len));

    var ascii: Bytes = try .init(testing.allocator, "plain");
    defer ascii.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 3), ascii.at(3));
    try testing.expectEqual(@as(usize, 0), ascii.starts.len);
}

test "encodeUtf8 agrees with std across vector and scalar runs" {
    var prng: std.Random.DefaultPrng = .init(0x7556_7531);
    const random = prng.random();
    for (0..4000) |_| {
        var units: [40]u16 = undefined;
        var len: usize = 0;
        const len_max = random.uintAtMost(usize, units.len - 1);
        while (len < len_max) {
            switch (random.uintLessThan(u8, 8)) {
                0 => {
                    units[len] = random.intRangeAtMost(u16, 0x80, 0xD7FF);
                    len += 1;
                },
                1 => {
                    units[len] = random.intRangeAtMost(u16, 0xD800, 0xDBFF);
                    units[len + 1] = random.intRangeAtMost(u16, 0xDC00, 0xDFFF);
                    len += 2;
                },
                2 => {
                    units[len] = random.intRangeAtMost(u16, 0xE000, 0xFFFF);
                    len += 1;
                },
                else => {
                    units[len] = random.uintLessThan(u16, 0x80);
                    len += 1;
                },
            }
        }
        var expected: [160]u8 = undefined;
        const expected_len = try std.unicode.utf16LeToUtf8(&expected, units[0..len]);
        try expectEncoded(units[0..len], expected[0..expected_len]);
    }
}

fn expectOffsets(text: []const u8) !void {
    var offsets: Offsets = try .init(testing.allocator, text);
    defer offsets.deinit(testing.allocator);

    var units: u32 = 0;
    var index: usize = 0;
    while (index < text.len) {
        const len = std.unicode.utf8ByteSequenceLength(text[index]) catch unreachable;
        try testing.expectEqual(units, offsets.at(@intCast(index)));
        for (1..len) |k| {
            const inside: u32 = if (len == 4 and k > 1) 2 else 1;
            try testing.expectEqual(units + inside, offsets.at(@intCast(index + k)));
        }
        units += if (len == 4) 2 else 1;
        index += len;
    }
    try testing.expectEqual(units, offsets.at(@intCast(text.len)));
    try testing.expectEqual(units, offsets.units_len);
}

test "Offsets agree with ASCII text and count each sequence's units" {
    try expectOffsets("");
    try expectOffsets("plain ascii");
    try expectOffsets("\u{E9}");
    try expectOffsets("a\u{E9}b\u{4E2D}c\u{1F600}d");
    try expectOffsets("\u{800}\u{D7FF}\u{10000}\u{10FFFF}");
    var emoji: [160]u8 = undefined;
    for (0..40) |i| @memcpy(emoji[i * 4 ..][0..4], "\u{1F600}");
    try expectOffsets(&emoji);
}

test "Offsets cross 64-byte blocks, including a sequence split between two" {
    for ([_][]const u8{ "\u{E9}", "\u{4E2D}", "\u{1F600}" }) |sequence| {
        for (0..130) |prefix| {
            var text: [200]u8 = @splat('a');
            @memcpy(text[prefix..][0..sequence.len], sequence);
            try expectOffsets(text[0 .. prefix + sequence.len]);
            try expectOffsets(text[0..]);
        }
    }
}

fn expectMapping(text: []const u8, expected_offsets: []const u32, expected_starts: []const u32) !void {
    try testing.expectEqual(text.len + 1, expected_offsets.len);
    var offsets: Offsets = try .init(testing.allocator, text);
    defer offsets.deinit(testing.allocator);
    for (expected_offsets, 0..) |expected, index| {
        try testing.expectEqual(expected, offsets.at(@intCast(index)));
    }
    try testing.expectEqual(expected_starts.len - 1, offsets.units_len);

    var bytes: Bytes = try .init(testing.allocator, text);
    defer bytes.deinit(testing.allocator);
    try testing.expectEqual(offsets.units_len, bytes.units_len);
    try testing.expectEqualSlices(u32, expected_starts, bytes.starts);
}

test "Offsets and Bytes map malformed UTF-8 to replacement characters" {
    const Case = struct { text: []const u8, offsets: []const u32, starts: []const u32 };
    for ([_]Case{
        .{ .text = "\xFF", .offsets = &.{ 0, 1 }, .starts = &.{ 0, 1 } },
        .{ .text = "\x80", .offsets = &.{ 0, 1 }, .starts = &.{ 0, 1 } },
        .{ .text = "\xC0\xAF", .offsets = &.{ 0, 1, 2 }, .starts = &.{ 0, 1, 2 } },
        .{ .text = "\xE0\x80\x80", .offsets = &.{ 0, 1, 2, 3 }, .starts = &.{ 0, 1, 2, 3 } },
        .{ .text = "\xED\xA0\x80", .offsets = &.{ 0, 1, 2, 3 }, .starts = &.{ 0, 1, 2, 3 } },
        .{ .text = "\xF0\x80\x80\x80", .offsets = &.{ 0, 1, 2, 3, 4 }, .starts = &.{ 0, 1, 2, 3, 4 } },
        .{ .text = "\xF4\x90\x80\x80", .offsets = &.{ 0, 1, 2, 3, 4 }, .starts = &.{ 0, 1, 2, 3, 4 } },
        .{ .text = "\xF0", .offsets = &.{ 0, 1 }, .starts = &.{ 0, 1 } },
        .{ .text = "\xF0\x9F\x98", .offsets = &.{ 0, 1, 1, 1 }, .starts = &.{ 0, 3 } },
        .{ .text = "\xF0(\x8A\xBC", .offsets = &.{ 0, 1, 2, 3, 4 }, .starts = &.{ 0, 1, 2, 3, 4 } },
        .{ .text = "\xE1\x80A", .offsets = &.{ 0, 1, 1, 2 }, .starts = &.{ 0, 2, 3 } },
        .{ .text = "\xFF\xFEv\x00", .offsets = &.{ 0, 1, 2, 3, 4 }, .starts = &.{ 0, 1, 2, 3, 4 } },
        .{
            .text = "a\u{1F600}b",
            .offsets = &.{ 0, 1, 2, 3, 3, 3, 4 },
            .starts = &.{ 0, 1, 1, 5, 6 },
        },
    }) |case| try expectMapping(case.text, case.offsets, case.starts);
}

test "Offsets and Bytes agree with replacement decoding on arbitrary bytes" {
    var prng: std.Random.DefaultPrng = .init(0x59FF_D6BE);
    const random = prng.random();
    for (0..2000) |_| {
        var text: [96]u8 = undefined;
        const len = random.uintLessThan(usize, text.len + 1);
        random.bytes(text[0..len]);
        const lossy = try std.fmt.allocPrint(testing.allocator, "{f}", .{std.unicode.fmtUtf8(text[0..len])});
        defer testing.allocator.free(lossy);
        const expected_units = try std.unicode.calcUtf16LeLen(lossy);

        var offsets: Offsets = try .init(testing.allocator, text[0..len]);
        defer offsets.deinit(testing.allocator);
        try testing.expectEqual(@as(u32, @intCast(expected_units)), offsets.units_len);
        var previous: u32 = 0;
        for (0..len + 1) |index| {
            const unit = offsets.at(@intCast(index));
            try testing.expect(unit >= previous);
            previous = unit;
        }
        try testing.expectEqual(expected_units, previous);

        var bytes: Bytes = try .init(testing.allocator, text[0..len]);
        defer bytes.deinit(testing.allocator);
        try testing.expectEqual(offsets.units_len, bytes.units_len);
        if (bytes.starts.len == 0) {
            try testing.expectEqual(len, bytes.units_len);
        } else {
            for (bytes.starts[0..bytes.units_len], 0..) |start, unit| {
                if (unit > 0 and bytes.starts[unit - 1] == start) continue;
                try testing.expectEqual(@as(u32, @intCast(unit)), offsets.at(start));
            }
        }
        try testing.expectEqual(@as(u32, @intCast(len)), bytes.at(bytes.units_len));
    }
}

test "malformed UTF-8 keeps four-byte mappings across a block boundary" {
    var text: [68]u8 = @splat('a');
    @memcpy(text[63..67], "\u{1F600}");
    text[67] = 0xFF;
    var offsets: Offsets = try .init(testing.allocator, &text);
    defer offsets.deinit(testing.allocator);
    for ([_]u32{ 63, 64, 65, 65, 65, 66 }, 63..) |expected, index| {
        try testing.expectEqual(expected, offsets.at(@intCast(index)));
    }
    try testing.expectEqual(@as(u32, 66), offsets.units_len);

    var bytes: Bytes = try .init(testing.allocator, &text);
    defer bytes.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 63), bytes.starts[63]);
    try testing.expectEqual(@as(u32, 63), bytes.starts[64]);
    try testing.expectEqual(@as(u32, 67), bytes.starts[65]);
    try testing.expectEqual(@as(u32, 68), bytes.starts[66]);
}
