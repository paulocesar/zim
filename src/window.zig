const std = @import("std");
const Buffer = @import("buffer.zig").Buffer;
const Cursor = @import("cursor.zig").Cursor;

pub const Window = struct {
    cursor: Cursor,
    scroll_row: usize,
    scroll_col: usize,
    width: usize,
    height: usize,

    pub fn init(width: usize, height: usize) Window {
        return .{
            .cursor = Cursor.init(),
            .scroll_row = 0,
            .scroll_col = 0,
            .width = width,
            .height = height,
        };
    }

    pub fn scrollToCursor(self: *Window) void {
        if (self.cursor.row < self.scroll_row) {
            self.scroll_row = self.cursor.row;
        }
        if (self.cursor.row >= self.scroll_row + self.height) {
            self.scroll_row = self.cursor.row - self.height + 1;
        }
        if (self.cursor.col < self.scroll_col) {
            self.scroll_col = self.cursor.col;
        }
        if (self.cursor.col >= self.scroll_col + self.width) {
            self.scroll_col = self.cursor.col - self.width + 1;
        }
    }

    pub fn cursorScreenRow(self: *const Window) usize {
        return self.cursor.row - self.scroll_row;
    }

    pub fn cursorScreenCol(self: *const Window) usize {
        return self.cursor.col - self.scroll_col;
    }

    pub fn visibleLineRange(self: *const Window) struct { start: usize, end: usize } {
        return .{ .start = self.scroll_row, .end = self.scroll_row + self.height };
    }
};

test "window init" {
    const w = Window.init(80, 24);
    try std.testing.expectEqual(@as(usize, 0), w.cursor.row);
    try std.testing.expectEqual(@as(usize, 0), w.scroll_row);
    try std.testing.expectEqual(@as(usize, 80), w.width);
    try std.testing.expectEqual(@as(usize, 24), w.height);
}

test "window scroll down when cursor below viewport" {
    var w = Window.init(80, 24);
    w.cursor.row = 30;
    w.scrollToCursor();
    try std.testing.expectEqual(@as(usize, 7), w.scroll_row);
    try std.testing.expectEqual(@as(usize, 23), w.cursorScreenRow());
}

test "window scroll up when cursor above viewport" {
    var w = Window.init(80, 24);
    w.scroll_row = 10;
    w.cursor.row = 5;
    w.scrollToCursor();
    try std.testing.expectEqual(@as(usize, 5), w.scroll_row);
    try std.testing.expectEqual(@as(usize, 0), w.cursorScreenRow());
}

test "window no scroll when cursor in viewport" {
    var w = Window.init(80, 24);
    w.cursor.row = 10;
    w.scrollToCursor();
    try std.testing.expectEqual(@as(usize, 0), w.scroll_row);
    try std.testing.expectEqual(@as(usize, 10), w.cursorScreenRow());
}

test "window horizontal scroll" {
    var w = Window.init(80, 24);
    w.cursor.col = 90;
    w.scrollToCursor();
    try std.testing.expectEqual(@as(usize, 11), w.scroll_col);
    try std.testing.expectEqual(@as(usize, 79), w.cursorScreenCol());
}

test "window visible line range" {
    var w = Window.init(80, 24);
    w.scroll_row = 5;
    const range = w.visibleLineRange();
    try std.testing.expectEqual(@as(usize, 5), range.start);
    try std.testing.expectEqual(@as(usize, 29), range.end);
}
