const std = @import("std");

pub const Key = union(enum) {
    char: u8,
    ctrl: u8,
    arrow_up,
    arrow_down,
    arrow_left,
    arrow_right,
    home,
    end,
    page_up,
    page_down,
    delete,
    backspace,
    enter,
    tab,
    escape,
    unknown,
};

pub const DecodeResult = struct {
    key: Key,
    bytes_consumed: usize,
};

pub fn decodeKey(buf: []const u8) DecodeResult {
    if (buf.len == 0) return .{ .key = .unknown, .bytes_consumed = 0 };

    const b = buf[0];

    if (b == 27) {
        if (buf.len >= 3 and buf[1] == '[') {
            const consumed: usize = 3;
            const key: Key = switch (buf[2]) {
                'A' => .arrow_up,
                'B' => .arrow_down,
                'C' => .arrow_right,
                'D' => .arrow_left,
                'H' => .home,
                'F' => .end,
                else => blk: {
                    if (buf.len >= 4 and buf[3] == '~') {
                        return .{
                            .key = switch (buf[2]) {
                                '3' => .delete,
                                '5' => .page_up,
                                '6' => .page_down,
                                else => .unknown,
                            },
                            .bytes_consumed = 4,
                        };
                    }
                    break :blk .unknown;
                },
            };
            return .{ .key = key, .bytes_consumed = consumed };
        }
        return .{ .key = .escape, .bytes_consumed = 1 };
    }

    if (b == 13) return .{ .key = .enter, .bytes_consumed = 1 };
    if (b == 9) return .{ .key = .tab, .bytes_consumed = 1 };
    if (b == 127) return .{ .key = .backspace, .bytes_consumed = 1 };

    if (b < 32) {
        return .{ .key = .{ .ctrl = b + 'a' - 1 }, .bytes_consumed = 1 };
    }

    return .{ .key = .{ .char = b }, .bytes_consumed = 1 };
}

test "decode printable char" {
    const r = decodeKey("a");
    try std.testing.expectEqual(Key{ .char = 'a' }, r.key);
    try std.testing.expectEqual(@as(usize, 1), r.bytes_consumed);
}

test "decode ctrl key" {
    const r = decodeKey(&.{1});
    try std.testing.expectEqual(Key{ .ctrl = 'a' }, r.key);
}

test "decode enter" {
    const r = decodeKey(&.{13});
    try std.testing.expectEqual(Key.enter, r.key);
}

test "decode backspace" {
    const r = decodeKey(&.{127});
    try std.testing.expectEqual(Key.backspace, r.key);
}

test "decode tab" {
    const r = decodeKey(&.{9});
    try std.testing.expectEqual(Key.tab, r.key);
}

test "decode escape alone" {
    const r = decodeKey(&.{27});
    try std.testing.expectEqual(Key.escape, r.key);
    try std.testing.expectEqual(@as(usize, 1), r.bytes_consumed);
}

test "decode arrow up" {
    const r = decodeKey(&.{ 27, '[', 'A' });
    try std.testing.expectEqual(Key.arrow_up, r.key);
    try std.testing.expectEqual(@as(usize, 3), r.bytes_consumed);
}

test "decode arrow down" {
    const r = decodeKey(&.{ 27, '[', 'B' });
    try std.testing.expectEqual(Key.arrow_down, r.key);
}

test "decode arrow right" {
    const r = decodeKey(&.{ 27, '[', 'C' });
    try std.testing.expectEqual(Key.arrow_right, r.key);
}

test "decode arrow left" {
    const r = decodeKey(&.{ 27, '[', 'D' });
    try std.testing.expectEqual(Key.arrow_left, r.key);
}

test "decode home" {
    const r = decodeKey(&.{ 27, '[', 'H' });
    try std.testing.expectEqual(Key.home, r.key);
}

test "decode end" {
    const r = decodeKey(&.{ 27, '[', 'F' });
    try std.testing.expectEqual(Key.end, r.key);
}

test "decode delete" {
    const r = decodeKey(&.{ 27, '[', '3', '~' });
    try std.testing.expectEqual(Key.delete, r.key);
    try std.testing.expectEqual(@as(usize, 4), r.bytes_consumed);
}

test "decode page up" {
    const r = decodeKey(&.{ 27, '[', '5', '~' });
    try std.testing.expectEqual(Key.page_up, r.key);
}

test "decode page down" {
    const r = decodeKey(&.{ 27, '[', '6', '~' });
    try std.testing.expectEqual(Key.page_down, r.key);
}

test "decode empty buffer" {
    const r = decodeKey(&.{});
    try std.testing.expectEqual(Key.unknown, r.key);
    try std.testing.expectEqual(@as(usize, 0), r.bytes_consumed);
}
