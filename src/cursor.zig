const std = @import("std");

pub const Cursor = struct {
    row: usize,
    col: usize,

    pub fn init() Cursor {
        return .{ .row = 0, .col = 0 };
    }

    pub fn moveUp(self: *Cursor) void {
        if (self.row > 0) self.row -= 1;
    }

    pub fn moveDown(self: *Cursor, max_row: usize) void {
        if (self.row < max_row) self.row += 1;
    }

    pub fn moveLeft(self: *Cursor) void {
        if (self.col > 0) self.col -= 1;
    }

    pub fn moveRight(self: *Cursor, max_col: usize) void {
        if (self.col < max_col) self.col += 1;
    }

    pub fn clamp(self: *Cursor, max_row: usize, max_col: usize) void {
        if (self.row > max_row) self.row = max_row;
        if (self.col > max_col) self.col = max_col;
    }
};

test "cursor init" {
    const c = Cursor.init();
    try std.testing.expectEqual(@as(usize, 0), c.row);
    try std.testing.expectEqual(@as(usize, 0), c.col);
}

test "cursor moveUp" {
    var c = Cursor{ .row = 5, .col = 0 };
    c.moveUp();
    try std.testing.expectEqual(@as(usize, 4), c.row);

    c.row = 0;
    c.moveUp();
    try std.testing.expectEqual(@as(usize, 0), c.row);
}

test "cursor moveDown" {
    var c = Cursor{ .row = 0, .col = 0 };
    c.moveDown(10);
    try std.testing.expectEqual(@as(usize, 1), c.row);

    c.row = 10;
    c.moveDown(10);
    try std.testing.expectEqual(@as(usize, 10), c.row);
}

test "cursor moveLeft" {
    var c = Cursor{ .row = 0, .col = 5 };
    c.moveLeft();
    try std.testing.expectEqual(@as(usize, 4), c.col);

    c.col = 0;
    c.moveLeft();
    try std.testing.expectEqual(@as(usize, 0), c.col);
}

test "cursor moveRight" {
    var c = Cursor{ .row = 0, .col = 0 };
    c.moveRight(80);
    try std.testing.expectEqual(@as(usize, 1), c.col);

    c.col = 80;
    c.moveRight(80);
    try std.testing.expectEqual(@as(usize, 80), c.col);
}

test "cursor clamp" {
    var c = Cursor{ .row = 100, .col = 200 };
    c.clamp(50, 80);
    try std.testing.expectEqual(@as(usize, 50), c.row);
    try std.testing.expectEqual(@as(usize, 80), c.col);
}
