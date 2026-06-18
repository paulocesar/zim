const std = @import("std");
const Allocator = std.mem.Allocator;
const Buffer = @import("buffer.zig").Buffer;
const Window = @import("window.zig").Window;
const Mode = @import("mode.zig").Mode;
const Key = @import("input.zig").Key;
const Command = @import("command.zig").Command;

pub const Editor = struct {
    buffer: Buffer,
    window: Window,
    mode: Mode,
    running: bool,
    status_msg: [256]u8,
    status_len: usize,
    file_path: ?[]const u8,
    allocator: Allocator,
    pending_save: bool,
    pending_open: ?[]const u8,

    pub fn init(allocator: Allocator, width: usize, height: usize) !Editor {
        return .{
            .buffer = try Buffer.init(allocator),
            .window = Window.init(width, if (height > 2) height - 2 else height),
            .mode = .normal,
            .running = true,
            .status_msg = undefined,
            .status_len = 0,
            .file_path = null,
            .allocator = allocator,
            .pending_save = false,
            .pending_open = null,
        };
    }

    pub fn deinit(self: *Editor) void {
        if (self.file_path) |p| self.allocator.free(p);
        self.buffer.deinit();
    }

    pub fn loadContent(self: *Editor, content: []const u8) !void {
        try self.buffer.loadString(content);
    }

    pub fn setFilePath(self: *Editor, path: []const u8) !void {
        if (self.file_path) |p| self.allocator.free(p);
        self.file_path = try self.allocator.dupe(u8, path);
    }

    pub fn getContents(self: *const Editor) ![]u8 {
        return self.buffer.contents(self.allocator);
    }

    pub fn setStatus(self: *Editor, msg: []const u8) void {
        const len = @min(msg.len, self.status_msg.len);
        @memcpy(self.status_msg[0..len], msg[0..len]);
        self.status_len = len;
    }

    pub fn statusSlice(self: *const Editor) []const u8 {
        return self.status_msg[0..self.status_len];
    }

    pub fn handleKey(self: *Editor, key: Key) !void {
        switch (self.mode) {
            .normal => try self.handleNormal(key),
            .insert => try self.handleInsert(key),
            .command => try self.handleCommand(key),
            .visual => {},
        }
    }

    fn handleNormal(self: *Editor, key: Key) !void {
        self.status_len = 0;
        switch (key) {
            .char => |ch| switch (ch) {
                'h' => self.window.cursor.moveLeft(),
                'l' => self.window.cursor.moveRight(self.currentLineLen()),
                'j' => {
                    self.window.cursor.moveDown(self.maxRow());
                    self.clampCol();
                },
                'k' => {
                    self.window.cursor.moveUp();
                    self.clampCol();
                },
                'i' => self.mode.toInsert(),
                'a' => {
                    self.window.cursor.moveRight(self.currentLineLen());
                    self.mode.toInsert();
                },
                'o' => {
                    const pos = self.lineEndPos() orelse self.buffer.length();
                    try self.buffer.insert(pos, '\n');
                    self.window.cursor.row += 1;
                    self.window.cursor.col = 0;
                    self.mode.toInsert();
                },
                'x' => {
                    const pos = self.cursorToBufferPos();
                    if (pos < self.buffer.length()) {
                        try self.buffer.delete(pos);
                        self.clampCol();
                    }
                },
                ':' => self.mode.toCommand(),
                'u' => try self.buffer.undo(),
                else => {},
            },
            .ctrl => |ch| switch (ch) {
                'r' => try self.buffer.redo(),
                else => {},
            },
            .arrow_up => {
                self.window.cursor.moveUp();
                self.clampCol();
            },
            .arrow_down => {
                self.window.cursor.moveDown(self.maxRow());
                self.clampCol();
            },
            .arrow_left => self.window.cursor.moveLeft(),
            .arrow_right => self.window.cursor.moveRight(self.currentLineLen()),
            else => {},
        }
        self.window.scrollToCursor();
    }

    fn handleInsert(self: *Editor, key: Key) !void {
        self.status_len = 0;
        switch (key) {
            .escape => {
                if (self.window.cursor.col > 0) self.window.cursor.col -= 1;
                self.mode.toNormal();
            },
            .char => |ch| {
                const pos = self.cursorToBufferPos();
                try self.buffer.insert(pos, ch);
                self.window.cursor.col += 1;
            },
            .enter => {
                const pos = self.cursorToBufferPos();
                try self.buffer.insert(pos, '\n');
                self.window.cursor.row += 1;
                self.window.cursor.col = 0;
            },
            .backspace => {
                if (self.cursorToBufferPos() > 0) {
                    const pos = self.cursorToBufferPos() - 1;
                    const ch = self.buffer.charAt(pos);
                    try self.buffer.delete(pos);
                    if (ch == @as(u8, '\n')) {
                        if (self.window.cursor.row > 0) {
                            self.window.cursor.row -= 1;
                            self.window.cursor.col = self.lineLenAt(self.window.cursor.row);
                        }
                    } else {
                        if (self.window.cursor.col > 0) self.window.cursor.col -= 1;
                    }
                }
            },
            .arrow_up => {
                self.window.cursor.moveUp();
                self.clampCol();
            },
            .arrow_down => {
                self.window.cursor.moveDown(self.maxRow());
                self.clampCol();
            },
            .arrow_left => self.window.cursor.moveLeft(),
            .arrow_right => self.window.cursor.moveRight(self.currentLineLenInsert()),
            else => {},
        }
        self.window.scrollToCursor();
    }

    fn handleCommand(self: *Editor, key: Key) !void {
        switch (key) {
            .escape => self.mode.toNormal(),
            .enter => {
                const cmd = Command.parse(self.mode.command.slice());
                self.mode.toNormal();
                self.executeCommand(cmd);
            },
            .backspace => {
                self.mode.command.backspace();
                if (self.mode.command.len == 0) self.mode.toNormal();
            },
            .char => |ch| self.mode.command.appendChar(ch),
            else => {},
        }
    }

    fn executeCommand(self: *Editor, cmd: Command) void {
        switch (cmd) {
            .write => {
                if (self.file_path != null) {
                    self.pending_save = true;
                } else {
                    self.setStatus("No file name");
                }
            },
            .quit => {
                if (self.buffer.dirty) {
                    self.setStatus("No write since last change (add ! to override)");
                } else {
                    self.running = false;
                }
            },
            .write_quit => {
                if (self.file_path != null) {
                    self.pending_save = true;
                    self.running = false;
                } else {
                    self.setStatus("No file name");
                }
            },
            .force_quit => self.running = false,
            .edit => |path| self.pending_open = path,
            .unknown => self.setStatus("Unknown command"),
        }
    }

    fn cursorToBufferPos(self: *const Editor) usize {
        var pos: usize = 0;
        var row: usize = 0;
        while (row < self.window.cursor.row and pos < self.buffer.length()) {
            if (self.buffer.charAt(pos).? == '\n') row += 1;
            pos += 1;
        }
        return pos + self.window.cursor.col;
    }

    fn lineEndPos(self: *const Editor) ?usize {
        var pos: usize = 0;
        var row: usize = 0;
        while (pos < self.buffer.length()) {
            if (self.buffer.charAt(pos).? == '\n') {
                if (row == self.window.cursor.row) return pos;
                row += 1;
            }
            pos += 1;
        }
        if (row == self.window.cursor.row) return pos;
        return null;
    }

    fn maxRow(self: *const Editor) usize {
        const lc = self.buffer.lineCount();
        return if (lc > 0) lc - 1 else 0;
    }

    fn currentLineLen(self: *const Editor) usize {
        const len = self.lineLenAt(self.window.cursor.row);
        return if (len > 0) len - 1 else 0;
    }

    fn currentLineLenInsert(self: *const Editor) usize {
        return self.lineLenAt(self.window.cursor.row);
    }

    fn lineLenAt(self: *const Editor, row: usize) usize {
        const line = self.buffer.lineContent(row, self.allocator) catch return 0;
        defer self.allocator.free(line);
        return line.len;
    }

    fn clampCol(self: *Editor) void {
        const max = self.currentLineLen();
        if (self.window.cursor.col > max) self.window.cursor.col = max;
    }
};

test "editor init" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try std.testing.expect(ed.mode.isNormal());
    try std.testing.expect(ed.running);
}

test "editor insert mode typing" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.handleKey(.{ .char = 'i' });
    try std.testing.expect(ed.mode.isInsert());

    try ed.handleKey(.{ .char = 'H' });
    try ed.handleKey(.{ .char = 'i' });

    const c = try ed.buffer.contents(std.testing.allocator);
    defer std.testing.allocator.free(c);
    try std.testing.expectEqualStrings("Hi", c);
}

test "editor escape returns to normal" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.handleKey(.{ .char = 'i' });
    try ed.handleKey(.escape);
    try std.testing.expect(ed.mode.isNormal());
}

test "editor normal mode h/l movement" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.buffer.loadString("Hello");

    try ed.handleKey(.{ .char = 'l' });
    try std.testing.expectEqual(@as(usize, 1), ed.window.cursor.col);

    try ed.handleKey(.{ .char = 'h' });
    try std.testing.expectEqual(@as(usize, 0), ed.window.cursor.col);
}

test "editor normal mode j/k movement" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.buffer.loadString("line1\nline2\nline3");

    try ed.handleKey(.{ .char = 'j' });
    try std.testing.expectEqual(@as(usize, 1), ed.window.cursor.row);

    try ed.handleKey(.{ .char = 'k' });
    try std.testing.expectEqual(@as(usize, 0), ed.window.cursor.row);
}

test "editor command mode quit" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.handleKey(.{ .char = ':' });
    try std.testing.expect(ed.mode.isCommand());

    try ed.handleKey(.{ .char = 'q' });
    try ed.handleKey(.enter);

    try std.testing.expect(!ed.running);
}

test "editor x deletes char" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.buffer.loadString("ABC");
    try ed.handleKey(.{ .char = 'x' });

    const c = try ed.buffer.contents(std.testing.allocator);
    defer std.testing.allocator.free(c);
    try std.testing.expectEqualStrings("BC", c);
}

test "editor undo in normal mode" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.handleKey(.{ .char = 'i' });
    try ed.handleKey(.{ .char = 'A' });
    try ed.handleKey(.escape);
    try ed.handleKey(.{ .char = 'u' });

    try std.testing.expectEqual(@as(usize, 0), ed.buffer.length());
}

test "editor dirty quit refused" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.handleKey(.{ .char = 'i' });
    try ed.handleKey(.{ .char = 'x' });
    try ed.handleKey(.escape);

    try ed.handleKey(.{ .char = ':' });
    try ed.handleKey(.{ .char = 'q' });
    try ed.handleKey(.enter);

    try std.testing.expect(ed.running);
}

test "editor force quit bypasses dirty" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.handleKey(.{ .char = 'i' });
    try ed.handleKey(.{ .char = 'x' });
    try ed.handleKey(.escape);

    try ed.handleKey(.{ .char = ':' });
    try ed.handleKey(.{ .char = 'q' });
    try ed.handleKey(.{ .char = '!' });
    try ed.handleKey(.enter);

    try std.testing.expect(!ed.running);
}

test "editor insert backspace" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.handleKey(.{ .char = 'i' });
    try ed.handleKey(.{ .char = 'A' });
    try ed.handleKey(.{ .char = 'B' });
    try ed.handleKey(.backspace);

    const c = try ed.buffer.contents(std.testing.allocator);
    defer std.testing.allocator.free(c);
    try std.testing.expectEqualStrings("A", c);
}

test "editor o opens new line" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.buffer.loadString("hello");
    try ed.handleKey(.{ .char = 'o' });

    try std.testing.expect(ed.mode.isInsert());
    try std.testing.expectEqual(@as(usize, 1), ed.window.cursor.row);
    try std.testing.expectEqual(@as(usize, 0), ed.window.cursor.col);
}

test "editor status cleared on normal mode key" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    ed.setStatus("some error");
    try std.testing.expect(ed.status_len > 0);

    try ed.handleKey(.{ .char = 'j' });
    try std.testing.expectEqual(@as(usize, 0), ed.status_len);
}

test "editor status cleared on insert mode key" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    ed.setStatus("some message");
    try ed.handleKey(.{ .char = 'i' });
    try ed.handleKey(.{ .char = 'a' });
    try std.testing.expectEqual(@as(usize, 0), ed.status_len);
}

test "editor window reserves two rows for status" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try std.testing.expectEqual(@as(usize, 22), ed.window.height);
}

test "editor enter in insert mode" {
    var ed = try Editor.init(std.testing.allocator, 80, 24);
    defer ed.deinit();

    try ed.handleKey(.{ .char = 'i' });
    try ed.handleKey(.{ .char = 'a' });
    try ed.handleKey(.enter);
    try ed.handleKey(.{ .char = 'b' });

    const c = try ed.buffer.contents(std.testing.allocator);
    defer std.testing.allocator.free(c);
    try std.testing.expectEqualStrings("a\nb", c);
}
