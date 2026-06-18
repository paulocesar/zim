const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Style = struct {
    fg: Color = .default,
    bg: Color = .default,
    bold: bool = false,
    dim: bool = false,
    reverse: bool = false,

    pub const Color = enum(u8) {
        default = 0,
        black = 30,
        red = 31,
        green = 32,
        yellow = 33,
        blue = 34,
        magenta = 35,
        cyan = 36,
        white = 37,
    };
};

pub const Cell = struct {
    char: u8 = ' ',
    style: Style = .{},

    pub fn eql(self: Cell, other: Cell) bool {
        return self.char == other.char and
            std.meta.eql(self.style, other.style);
    }
};

pub const ScreenBuffer = struct {
    width: usize,
    height: usize,
    cells: []Cell,
    allocator: Allocator,

    pub fn init(allocator: Allocator, width: usize, height: usize) !ScreenBuffer {
        const cells = try allocator.alloc(Cell, width * height);
        @memset(cells, Cell{});
        return .{
            .width = width,
            .height = height,
            .cells = cells,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *ScreenBuffer) void {
        self.allocator.free(self.cells);
    }

    pub fn get(self: *const ScreenBuffer, row: usize, col: usize) Cell {
        return self.cells[row * self.width + col];
    }

    pub fn set(self: *ScreenBuffer, row: usize, col: usize, cell: Cell) void {
        self.cells[row * self.width + col] = cell;
    }

    pub fn clear(self: *ScreenBuffer) void {
        @memset(self.cells, Cell{});
    }

    pub fn resize(self: *ScreenBuffer, width: usize, height: usize) !void {
        self.allocator.free(self.cells);
        self.cells = try self.allocator.alloc(Cell, width * height);
        @memset(self.cells, Cell{});
        self.width = width;
        self.height = height;
    }

    pub fn setString(self: *ScreenBuffer, row: usize, col: usize, str: []const u8, style: Style) void {
        var c = col;
        for (str) |ch| {
            if (c >= self.width) break;
            self.set(row, c, .{ .char = ch, .style = style });
            c += 1;
        }
    }
};

pub const Renderer = struct {
    current: ScreenBuffer,
    previous: ScreenBuffer,
    out_buf: std.ArrayList(u8),
    allocator: Allocator,

    pub fn init(allocator: Allocator, width: usize, height: usize) !Renderer {
        return .{
            .current = try ScreenBuffer.init(allocator, width, height),
            .previous = try ScreenBuffer.init(allocator, width, height),
            .out_buf = .empty,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Renderer) void {
        self.current.deinit();
        self.previous.deinit();
        self.out_buf.deinit(self.allocator);
    }

    pub fn resize(self: *Renderer, width: usize, height: usize) !void {
        try self.current.resize(width, height);
        try self.previous.resize(width, height);
    }

    pub fn flush(self: *Renderer) ![]const u8 {
        self.out_buf.clearRetainingCapacity();

        for (0..self.current.height) |row| {
            for (0..self.current.width) |col| {
                const cur = self.current.get(row, col);
                const prev = self.previous.get(row, col);
                if (!cur.eql(prev)) {
                    try self.moveCursor(row, col);
                    try self.writeStyle(cur.style);
                    try self.out_buf.append(self.allocator, cur.char);
                }
            }
        }

        const tmp = self.previous;
        self.previous = self.current;
        self.current = tmp;
        self.current.clear();

        return self.out_buf.items;
    }

    fn moveCursor(self: *Renderer, row: usize, col: usize) !void {
        var tmp: [32]u8 = undefined;
        const s = std.fmt.bufPrint(&tmp, "\x1b[{d};{d}H", .{ row + 1, col + 1 }) catch unreachable;
        try self.out_buf.appendSlice(self.allocator, s);
    }

    fn writeStyle(self: *Renderer, style: Style) !void {
        try self.out_buf.appendSlice(self.allocator, "\x1b[0m");
        if (style.bold) {
            try self.out_buf.appendSlice(self.allocator, "\x1b[1m");
        }
        if (style.dim) {
            try self.out_buf.appendSlice(self.allocator, "\x1b[2m");
        }
        if (style.reverse) {
            try self.out_buf.appendSlice(self.allocator, "\x1b[7m");
        }
        if (style.fg != .default) {
            var tmp: [8]u8 = undefined;
            const s = std.fmt.bufPrint(&tmp, "\x1b[{d}m", .{@intFromEnum(style.fg)}) catch unreachable;
            try self.out_buf.appendSlice(self.allocator, s);
        }
        if (style.bg != .default) {
            var tmp: [8]u8 = undefined;
            const s = std.fmt.bufPrint(&tmp, "\x1b[{d}m", .{@as(u8, @intFromEnum(style.bg)) + 10}) catch unreachable;
            try self.out_buf.appendSlice(self.allocator, s);
        }
    }
};

test "cell equality" {
    const a = Cell{ .char = 'a', .style = .{} };
    const b = Cell{ .char = 'a', .style = .{} };
    const c = Cell{ .char = 'b', .style = .{} };
    try std.testing.expect(a.eql(b));
    try std.testing.expect(!a.eql(c));
}

test "screen buffer set and get" {
    var sb = try ScreenBuffer.init(std.testing.allocator, 10, 5);
    defer sb.deinit();

    sb.set(2, 3, .{ .char = 'X' });
    try std.testing.expectEqual('X', sb.get(2, 3).char);
}

test "screen buffer clear" {
    var sb = try ScreenBuffer.init(std.testing.allocator, 10, 5);
    defer sb.deinit();

    sb.set(0, 0, .{ .char = 'Z' });
    sb.clear();
    try std.testing.expectEqual(' ', sb.get(0, 0).char);
}

test "screen buffer setString" {
    var sb = try ScreenBuffer.init(std.testing.allocator, 10, 5);
    defer sb.deinit();

    sb.setString(0, 0, "Hi", .{});
    try std.testing.expectEqual('H', sb.get(0, 0).char);
    try std.testing.expectEqual('i', sb.get(0, 1).char);
    try std.testing.expectEqual(' ', sb.get(0, 2).char);
}

test "renderer diff output only changed cells" {
    var r = try Renderer.init(std.testing.allocator, 5, 2);
    defer r.deinit();

    r.current.set(0, 0, .{ .char = 'A' });
    const out = try r.flush();
    try std.testing.expect(out.len > 0);
    try std.testing.expect(std.mem.indexOf(u8, out, "A") != null);
}

test "renderer outputs dim attribute" {
    var r = try Renderer.init(std.testing.allocator, 5, 2);
    defer r.deinit();

    r.current.set(0, 0, .{ .char = '~', .style = .{ .dim = true } });
    const out = try r.flush();
    try std.testing.expect(std.mem.indexOf(u8, out, "\x1b[2m") != null);
}

test "renderer outputs background color" {
    var r = try Renderer.init(std.testing.allocator, 5, 2);
    defer r.deinit();

    r.current.set(0, 0, .{ .char = ' ', .style = .{ .bg = .red } });
    const out = try r.flush();
    try std.testing.expect(std.mem.indexOf(u8, out, "\x1b[41m") != null);
}

test "screen buffer resize" {
    var sb = try ScreenBuffer.init(std.testing.allocator, 10, 5);
    defer sb.deinit();

    sb.set(0, 0, .{ .char = 'A' });
    try sb.resize(20, 10);
    try std.testing.expectEqual(@as(usize, 20), sb.width);
    try std.testing.expectEqual(@as(usize, 10), sb.height);
    try std.testing.expectEqual(' ', sb.get(0, 0).char);
}

test "renderer resize forces full redraw" {
    var r = try Renderer.init(std.testing.allocator, 5, 2);
    defer r.deinit();

    r.current.set(0, 0, .{ .char = 'A' });
    _ = try r.flush();

    try r.resize(10, 4);
    try std.testing.expectEqual(@as(usize, 10), r.current.width);
    try std.testing.expectEqual(@as(usize, 4), r.current.height);

    r.current.set(0, 0, .{ .char = 'B' });
    const out = try r.flush();
    try std.testing.expect(out.len > 0);
}

test "renderer no output when nothing changed" {
    var r = try Renderer.init(std.testing.allocator, 5, 2);
    defer r.deinit();

    _ = try r.flush();

    const out = try r.flush();
    try std.testing.expectEqual(@as(usize, 0), out.len);
}
