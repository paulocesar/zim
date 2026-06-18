const std = @import("std");

pub const Command = union(enum) {
    write,
    quit,
    write_quit,
    force_quit,
    edit: []const u8,
    unknown: []const u8,

    pub fn parse(input: []const u8) Command {
        const trimmed = std.mem.trim(u8, input, " \t");

        if (std.mem.eql(u8, trimmed, "w")) return .write;
        if (std.mem.eql(u8, trimmed, "q")) return .quit;
        if (std.mem.eql(u8, trimmed, "wq")) return .write_quit;
        if (std.mem.eql(u8, trimmed, "x")) return .write_quit;
        if (std.mem.eql(u8, trimmed, "q!")) return .force_quit;

        if (std.mem.startsWith(u8, trimmed, "e ")) {
            const path = std.mem.trim(u8, trimmed[2..], " \t");
            if (path.len > 0) return .{ .edit = path };
        }

        return .{ .unknown = trimmed };
    }
};

test "parse write" {
    const cmd = Command.parse("w");
    try std.testing.expectEqual(Command.write, cmd);
}

test "parse quit" {
    const cmd = Command.parse("q");
    try std.testing.expectEqual(Command.quit, cmd);
}

test "parse write quit" {
    const cmd = Command.parse("wq");
    try std.testing.expectEqual(Command.write_quit, cmd);
}

test "parse x as write quit" {
    const cmd = Command.parse("x");
    try std.testing.expectEqual(Command.write_quit, cmd);
}

test "parse force quit" {
    const cmd = Command.parse("q!");
    try std.testing.expectEqual(Command.force_quit, cmd);
}

test "parse edit" {
    const cmd = Command.parse("e foo.txt");
    switch (cmd) {
        .edit => |path| try std.testing.expectEqualStrings("foo.txt", path),
        else => return error.TestUnexpectedResult,
    }
}

test "parse with whitespace" {
    const cmd = Command.parse("  w  ");
    try std.testing.expectEqual(Command.write, cmd);
}

test "parse unknown" {
    const cmd = Command.parse("foobar");
    switch (cmd) {
        .unknown => |s| try std.testing.expectEqualStrings("foobar", s),
        else => return error.TestUnexpectedResult,
    }
}
