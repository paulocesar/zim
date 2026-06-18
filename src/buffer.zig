const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Buffer = struct {
    allocator: Allocator,
    data: []u8,
    capacity: usize,
    gap_start: usize,
    gap_end: usize,
    dirty: bool,
    undo_stack: std.ArrayList(Edit),
    redo_stack: std.ArrayList(Edit),

    const initial_gap_size: usize = 128;

    const EditKind = enum { insert, delete };

    const Edit = struct {
        kind: EditKind,
        pos: usize,
        content: []const u8,
    };

    pub fn init(allocator: Allocator) !Buffer {
        const data = try allocator.alloc(u8, initial_gap_size);
        return .{
            .allocator = allocator,
            .data = data,
            .capacity = initial_gap_size,
            .gap_start = 0,
            .gap_end = initial_gap_size,
            .dirty = false,
            .undo_stack = .empty,
            .redo_stack = .empty,
        };
    }

    pub fn deinit(self: *Buffer) void {
        for (self.undo_stack.items) |edit| self.allocator.free(edit.content);
        self.undo_stack.deinit(self.allocator);
        for (self.redo_stack.items) |edit| self.allocator.free(edit.content);
        self.redo_stack.deinit(self.allocator);
        self.allocator.free(self.data);
    }

    pub fn length(self: *const Buffer) usize {
        return self.capacity - self.gapSize();
    }

    fn gapSize(self: *const Buffer) usize {
        return self.gap_end - self.gap_start;
    }

    fn moveGap(self: *Buffer, pos: usize) void {
        if (pos == self.gap_start) return;

        if (pos < self.gap_start) {
            const count = self.gap_start - pos;
            std.mem.copyBackwards(u8, self.data[self.gap_end - count .. self.gap_end], self.data[pos..self.gap_start]);
            self.gap_end -= count;
            self.gap_start = pos;
        } else {
            const count = pos - self.gap_start;
            std.mem.copyForwards(u8, self.data[self.gap_start .. self.gap_start + count], self.data[self.gap_end .. self.gap_end + count]);
            self.gap_start += count;
            self.gap_end += count;
        }
    }

    fn ensureGap(self: *Buffer, needed: usize) !void {
        if (self.gapSize() >= needed) return;

        const new_gap = @max(needed, initial_gap_size);
        const extra = new_gap - self.gapSize();
        const new_cap = self.capacity + extra;

        const new_data = try self.allocator.alloc(u8, new_cap);
        @memcpy(new_data[0..self.gap_start], self.data[0..self.gap_start]);
        const after_gap_len = self.capacity - self.gap_end;
        const new_gap_end = self.gap_end + extra;
        @memcpy(new_data[new_gap_end .. new_gap_end + after_gap_len], self.data[self.gap_end .. self.gap_end + after_gap_len]);

        self.allocator.free(self.data);
        self.data = new_data;
        self.capacity = new_cap;
        self.gap_end = new_gap_end;
    }

    pub fn insert(self: *Buffer, pos: usize, ch: u8) !void {
        try self.ensureGap(1);
        self.moveGap(pos);
        self.data[self.gap_start] = ch;
        self.gap_start += 1;
        self.dirty = true;

        const saved = try self.allocator.dupe(u8, &.{ch});
        try self.undo_stack.append(self.allocator, .{ .kind = .insert, .pos = pos, .content = saved });
        self.clearRedoStack();
    }

    pub fn insertSlice(self: *Buffer, pos: usize, slice: []const u8) !void {
        try self.ensureGap(slice.len);
        self.moveGap(pos);
        @memcpy(self.data[self.gap_start .. self.gap_start + slice.len], slice);
        self.gap_start += slice.len;
        self.dirty = true;

        const saved = try self.allocator.dupe(u8, slice);
        try self.undo_stack.append(self.allocator, .{ .kind = .insert, .pos = pos, .content = saved });
        self.clearRedoStack();
    }

    pub fn delete(self: *Buffer, pos: usize) !void {
        if (pos >= self.length()) return;

        self.moveGap(pos);
        const ch = self.data[self.gap_end];
        self.gap_end += 1;
        self.dirty = true;

        const saved = try self.allocator.dupe(u8, &.{ch});
        try self.undo_stack.append(self.allocator, .{ .kind = .delete, .pos = pos, .content = saved });
        self.clearRedoStack();
    }

    pub fn charAt(self: *const Buffer, pos: usize) ?u8 {
        if (pos >= self.length()) return null;

        if (pos < self.gap_start) {
            return self.data[pos];
        } else {
            return self.data[pos + self.gapSize()];
        }
    }

    pub fn loadString(self: *Buffer, text: []const u8) !void {
        if (text.len > self.capacity) {
            self.allocator.free(self.data);
            self.data = try self.allocator.alloc(u8, text.len + initial_gap_size);
            self.capacity = text.len + initial_gap_size;
        }
        @memcpy(self.data[0..text.len], text);
        self.gap_start = text.len;
        self.gap_end = self.capacity;
        self.dirty = false;

        for (self.undo_stack.items) |edit| self.allocator.free(edit.content);
        self.undo_stack.clearRetainingCapacity();
        for (self.redo_stack.items) |edit| self.allocator.free(edit.content);
        self.redo_stack.clearRetainingCapacity();
    }

    pub fn contents(self: *const Buffer, allocator: Allocator) ![]u8 {
        const len = self.length();
        const result = try allocator.alloc(u8, len);
        @memcpy(result[0..self.gap_start], self.data[0..self.gap_start]);
        const after = len - self.gap_start;
        @memcpy(result[self.gap_start .. self.gap_start + after], self.data[self.gap_end .. self.gap_end + after]);
        return result;
    }

    pub fn lineCount(self: *const Buffer) usize {
        var count: usize = 1;
        var i: usize = 0;
        while (i < self.length()) : (i += 1) {
            if (self.charAt(i).? == '\n') count += 1;
        }
        return count;
    }

    pub fn lineContent(self: *const Buffer, line: usize, allocator: Allocator) ![]u8 {
        var current_line: usize = 0;
        var start: usize = 0;
        var i: usize = 0;

        while (i < self.length()) : (i += 1) {
            if (self.charAt(i).? == '\n') {
                if (current_line == line) {
                    return try self.sliceContents(start, i, allocator);
                }
                current_line += 1;
                start = i + 1;
            }
        }

        if (current_line == line) {
            return try self.sliceContents(start, self.length(), allocator);
        }

        return allocator.alloc(u8, 0);
    }

    pub fn sliceContents(self: *const Buffer, from: usize, to: usize, allocator: Allocator) ![]u8 {
        const len = to - from;
        const result = try allocator.alloc(u8, len);
        for (0..len) |i| {
            result[i] = self.charAt(from + i).?;
        }
        return result;
    }

    pub fn undo(self: *Buffer) !void {
        const edit = self.undo_stack.pop() orelse return;

        switch (edit.kind) {
            .insert => {
                self.moveGap(edit.pos);
                self.gap_end += edit.content.len;
            },
            .delete => {
                try self.ensureGap(edit.content.len);
                self.moveGap(edit.pos);
                @memcpy(self.data[self.gap_start .. self.gap_start + edit.content.len], edit.content);
                self.gap_start += edit.content.len;
            },
        }

        const saved = try self.allocator.dupe(u8, edit.content);
        try self.redo_stack.append(self.allocator, .{ .kind = edit.kind, .pos = edit.pos, .content = saved });
        self.allocator.free(edit.content);
    }

    pub fn redo(self: *Buffer) !void {
        const edit = self.redo_stack.pop() orelse return;

        switch (edit.kind) {
            .insert => {
                try self.ensureGap(edit.content.len);
                self.moveGap(edit.pos);
                @memcpy(self.data[self.gap_start .. self.gap_start + edit.content.len], edit.content);
                self.gap_start += edit.content.len;
            },
            .delete => {
                self.moveGap(edit.pos);
                self.gap_end += edit.content.len;
            },
        }

        const saved = try self.allocator.dupe(u8, edit.content);
        try self.undo_stack.append(self.allocator, .{ .kind = edit.kind, .pos = edit.pos, .content = saved });
        self.allocator.free(edit.content);
    }

    pub fn deleteRange(self: *Buffer, from: usize, to: usize) ![]u8 {
        if (from >= to) return try self.allocator.alloc(u8, 0);
        const clamped_to = @min(to, self.length());
        const len = clamped_to - from;
        const deleted = try self.sliceContents(from, clamped_to, self.allocator);
        self.moveGap(from);
        self.gap_end += len;
        self.dirty = true;
        const saved = try self.allocator.dupe(u8, deleted);
        try self.undo_stack.append(self.allocator, .{ .kind = .delete, .pos = from, .content = saved });
        self.clearRedoStack();
        return deleted;
    }

    fn clearRedoStack(self: *Buffer) void {
        for (self.redo_stack.items) |edit| self.allocator.free(edit.content);
        self.redo_stack.clearRetainingCapacity();
    }
};

test "buffer insert and charAt" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try buf.insert(0, 'H');
    try buf.insert(1, 'i');

    try std.testing.expectEqual('H', buf.charAt(0).?);
    try std.testing.expectEqual('i', buf.charAt(1).?);
    try std.testing.expectEqual(@as(usize, 2), buf.length());
}

test "buffer delete" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try buf.insert(0, 'A');
    try buf.insert(1, 'B');
    try buf.insert(2, 'C');
    try buf.delete(1);

    try std.testing.expectEqual('A', buf.charAt(0).?);
    try std.testing.expectEqual('C', buf.charAt(1).?);
    try std.testing.expectEqual(@as(usize, 2), buf.length());
}

test "buffer loadString and contents" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try buf.loadString("Hello, World!");
    const c = try buf.contents(std.testing.allocator);
    defer std.testing.allocator.free(c);
    try std.testing.expectEqualStrings("Hello, World!", c);
}

test "buffer lineCount" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try buf.loadString("line1\nline2\nline3");
    try std.testing.expectEqual(@as(usize, 3), buf.lineCount());
}

test "buffer lineContent" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try buf.loadString("hello\nworld\nfoo");

    const l0 = try buf.lineContent(0, std.testing.allocator);
    defer std.testing.allocator.free(l0);
    try std.testing.expectEqualStrings("hello", l0);

    const l1 = try buf.lineContent(1, std.testing.allocator);
    defer std.testing.allocator.free(l1);
    try std.testing.expectEqualStrings("world", l1);

    const l2 = try buf.lineContent(2, std.testing.allocator);
    defer std.testing.allocator.free(l2);
    try std.testing.expectEqualStrings("foo", l2);
}

test "buffer dirty flag" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try std.testing.expect(!buf.dirty);
    try buf.insert(0, 'x');
    try std.testing.expect(buf.dirty);

    try buf.loadString("clean");
    try std.testing.expect(!buf.dirty);
}

test "buffer undo insert" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try buf.insert(0, 'A');
    try buf.insert(1, 'B');
    try buf.undo();

    try std.testing.expectEqual(@as(usize, 1), buf.length());
    try std.testing.expectEqual('A', buf.charAt(0).?);
}

test "buffer undo delete" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try buf.loadString("AB");
    try buf.delete(0);
    try buf.undo();

    const c = try buf.contents(std.testing.allocator);
    defer std.testing.allocator.free(c);
    try std.testing.expectEqualStrings("AB", c);
}

test "buffer redo" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try buf.insert(0, 'X');
    try buf.undo();
    try std.testing.expectEqual(@as(usize, 0), buf.length());
    try buf.redo();
    try std.testing.expectEqual(@as(usize, 1), buf.length());
    try std.testing.expectEqual('X', buf.charAt(0).?);
}

test "buffer charAt out of bounds returns null" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try std.testing.expectEqual(@as(?u8, null), buf.charAt(0));
}

test "buffer insertSlice" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try buf.insertSlice(0, "Hello");
    const c = try buf.contents(std.testing.allocator);
    defer std.testing.allocator.free(c);
    try std.testing.expectEqualStrings("Hello", c);
}

test "buffer deleteRange" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try buf.loadString("Hello World");
    const deleted = try buf.deleteRange(5, 11);
    defer std.testing.allocator.free(deleted);
    try std.testing.expectEqualStrings(" World", deleted);

    const c = try buf.contents(std.testing.allocator);
    defer std.testing.allocator.free(c);
    try std.testing.expectEqualStrings("Hello", c);
}

test "buffer deleteRange undo" {
    var buf = try Buffer.init(std.testing.allocator);
    defer buf.deinit();

    try buf.loadString("ABCDEF");
    const deleted = try buf.deleteRange(1, 4);
    defer std.testing.allocator.free(deleted);
    try std.testing.expectEqualStrings("BCD", deleted);

    try buf.undo();
    const c = try buf.contents(std.testing.allocator);
    defer std.testing.allocator.free(c);
    try std.testing.expectEqualStrings("ABCDEF", c);
}
