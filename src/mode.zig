const std = @import("std");

pub const Mode = union(enum) {
    normal,
    insert,
    visual: VisualState,
    command: CommandState,

    pub const VisualState = struct {
        anchor_row: usize,
        anchor_col: usize,
    };

    pub const CommandState = struct {
        buf: [256]u8 = undefined,
        len: usize = 0,

        pub fn slice(self: *const CommandState) []const u8 {
            return self.buf[0..self.len];
        }

        pub fn appendChar(self: *CommandState, ch: u8) void {
            if (self.len < self.buf.len) {
                self.buf[self.len] = ch;
                self.len += 1;
            }
        }

        pub fn backspace(self: *CommandState) void {
            if (self.len > 0) self.len -= 1;
        }

        pub fn clear(self: *CommandState) void {
            self.len = 0;
        }
    };

    pub fn toNormal(self: *Mode) void {
        self.* = .normal;
    }

    pub fn toInsert(self: *Mode) void {
        self.* = .insert;
    }

    pub fn toVisual(self: *Mode, row: usize, col: usize) void {
        self.* = .{ .visual = .{ .anchor_row = row, .anchor_col = col } };
    }

    pub fn toCommand(self: *Mode) void {
        self.* = .{ .command = .{} };
    }

    pub fn isNormal(self: Mode) bool {
        return self == .normal;
    }

    pub fn isInsert(self: Mode) bool {
        return self == .insert;
    }

    pub fn isVisual(self: Mode) bool {
        return switch (self) {
            .visual => true,
            else => false,
        };
    }

    pub fn isCommand(self: Mode) bool {
        return switch (self) {
            .command => true,
            else => false,
        };
    }

    pub fn name(self: Mode) []const u8 {
        return switch (self) {
            .normal => "NORMAL",
            .insert => "INSERT",
            .visual => "VISUAL",
            .command => "COMMAND",
        };
    }
};

test "mode defaults to normal" {
    var m: Mode = .normal;
    try std.testing.expect(m.isNormal());
    try std.testing.expectEqualStrings("NORMAL", m.name());
}

test "mode transition to insert" {
    var m: Mode = .normal;
    m.toInsert();
    try std.testing.expect(m.isInsert());
    try std.testing.expectEqualStrings("INSERT", m.name());
}

test "mode transition to visual" {
    var m: Mode = .normal;
    m.toVisual(3, 5);
    try std.testing.expect(m.isVisual());
    try std.testing.expectEqual(@as(usize, 3), m.visual.anchor_row);
    try std.testing.expectEqual(@as(usize, 5), m.visual.anchor_col);
}

test "mode transition to command" {
    var m: Mode = .normal;
    m.toCommand();
    try std.testing.expect(m.isCommand());
    try std.testing.expectEqualStrings("COMMAND", m.name());
}

test "mode command state" {
    var m: Mode = .normal;
    m.toCommand();
    m.command.appendChar('w');
    m.command.appendChar('q');
    try std.testing.expectEqualStrings("wq", m.command.slice());

    m.command.backspace();
    try std.testing.expectEqualStrings("w", m.command.slice());

    m.command.clear();
    try std.testing.expectEqual(@as(usize, 0), m.command.len);
}

test "mode back to normal from insert" {
    var m: Mode = .normal;
    m.toInsert();
    m.toNormal();
    try std.testing.expect(m.isNormal());
}
