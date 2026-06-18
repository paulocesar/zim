const std = @import("std");
const posix = std.posix;
const editor_mod = @import("editor.zig");
const Editor = editor_mod.Editor;
const SelectionRange = editor_mod.SelectionRange;
const input = @import("input.zig");
const Renderer = @import("renderer.zig").Renderer;
const Style = @import("renderer.zig").Style;

const Io = std.Io;
const Dir = Io.Dir;
const File = Io.File;

var resize_pending: bool = false;

fn handleSigwinch(_: posix.SIG) callconv(.c) void {
    resize_pending = true;
}

fn installSigwinchHandler() void {
    const sa = posix.Sigaction{
        .handler = .{ .handler = handleSigwinch },
        .mask = posix.sigemptyset(),
        .flags = 0,
    };
    posix.sigaction(posix.SIG.WINCH, &sa, null);
}

fn getWindowSize() struct { width: u16, height: u16 } {
    var wsz: posix.winsize = .{ .row = 24, .col = 80, .xpixel = 0, .ypixel = 0 };
    const fd: usize = @bitCast(@as(isize, std.posix.STDOUT_FILENO));
    const rc = std.os.linux.syscall3(.ioctl, fd, std.os.linux.T.IOCGWINSZ, @intFromPtr(&wsz));
    _ = rc;
    return .{ .width = wsz.col, .height = wsz.row };
}

fn enableRawMode() !posix.termios {
    var raw = try posix.tcgetattr(posix.STDIN_FILENO);
    const orig = raw;

    raw.lflag = .{};
    raw.iflag = .{};
    raw.cc[@intFromEnum(std.os.linux.V.MIN)] = 0;
    raw.cc[@intFromEnum(std.os.linux.V.TIME)] = 1;

    try posix.tcsetattr(posix.STDIN_FILENO, .FLUSH, raw);
    return orig;
}

fn disableRawMode(orig: posix.termios) void {
    posix.tcsetattr(posix.STDIN_FILENO, .FLUSH, orig) catch {};
}

fn readInput(buf: []u8) usize {
    const n = std.posix.read(std.posix.STDIN_FILENO, buf) catch return 0;
    return n;
}

fn renderEditor(ed: *Editor, renderer: *Renderer) !void {
    const range = ed.window.visibleLineRange();
    const total_lines = ed.buffer.lineCount();

    for (0..ed.window.height) |screen_row| {
        const buf_row = range.start + screen_row;
        if (buf_row < total_lines) {
            const line = ed.buffer.lineContent(buf_row, ed.allocator) catch continue;
            defer ed.allocator.free(line);
            if (ed.window.scroll_col < line.len) {
                const visible = line[ed.window.scroll_col..];
                renderer.current.setString(screen_row, 0, visible, .{});
            }
        } else {
            renderer.current.set(screen_row, 0, .{ .char = '~', .style = .{ .dim = true } });
        }
    }

    if (ed.selectionRange()) |sel| {
        for (0..ed.window.height) |screen_row| {
            const buf_row = range.start + screen_row;
            if (buf_row < sel.start_row or buf_row > sel.end_row) continue;

            var sel_start: usize = 0;
            var sel_end: usize = renderer.current.width;

            if (buf_row == sel.start_row) {
                sel_start = if (sel.start_col >= ed.window.scroll_col) sel.start_col - ed.window.scroll_col else 0;
            }
            if (buf_row == sel.end_row) {
                sel_end = if (sel.end_col >= ed.window.scroll_col) sel.end_col - ed.window.scroll_col + 1 else 0;
            }
            sel_end = @min(sel_end, renderer.current.width);

            for (sel_start..sel_end) |col| {
                var cell = renderer.current.get(screen_row, col);
                cell.style.reverse = true;
                renderer.current.set(screen_row, col, cell);
            }
        }
    }

    const guide_col: usize = 80;
    if (guide_col >= ed.window.scroll_col) {
        const screen_col = guide_col - ed.window.scroll_col;
        if (screen_col < renderer.current.width) {
            for (0..ed.window.height) |screen_row| {
                var cell = renderer.current.get(screen_row, screen_col);
                cell.style.reverse = true;
                cell.style.dim = true;
                renderer.current.set(screen_row, screen_col, cell);
            }
        }
    }

    const status_row = ed.window.height;
    const bar_style: Style = .{ .reverse = true, .dim = true };
    for (0..renderer.current.width) |col| {
        renderer.current.set(status_row, col, .{ .char = ' ', .style = bar_style });
    }

    const mode_name = ed.mode.name();
    renderer.current.setString(status_row, 0, mode_name, .{ .bold = true, .reverse = true });

    if (ed.file_path) |path| {
        renderer.current.setString(status_row, mode_name.len + 1, path, bar_style);
    }

    const cmd_row = status_row + 1;
    switch (ed.mode) {
        .command => |cmd| {
            renderer.current.set(cmd_row, 0, .{ .char = ':', .style = .{} });
            renderer.current.setString(cmd_row, 1, cmd.slice(), .{});
        },
        else => {
            if (ed.status_len > 0) {
                renderer.current.setString(cmd_row, 0, ed.statusSlice(), .{});
            }
        },
    }
}

fn writeOutput(io: Io, data: []const u8) !void {
    const stdout = File.stdout();
    stdout.writeStreamingAll(io, data) catch {};
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;
    const size = getWindowSize();

    var ed = try Editor.init(allocator, size.width, size.height);
    defer ed.deinit();

    var args_iter: std.process.Args.Iterator = .init(init.minimal.args);
    _ = args_iter.next();
    if (args_iter.next()) |arg| {
        const path: []const u8 = arg;
        ed.setFilePath(path) catch {};
        openFileForEditor(&ed, io, path) catch {
            ed.setStatus("New file");
        };
    }

    const orig = try enableRawMode();
    defer disableRawMode(orig);
    defer writeOutput(io, "\x1b[?25h\x1b[2J\x1b[H") catch {};

    installSigwinchHandler();

    try writeOutput(io, "\x1b[2J\x1b[H");

    var renderer = try Renderer.init(allocator, size.width, size.height);
    defer renderer.deinit();

    var read_buf: [256]u8 = undefined;

    while (ed.running) {
        if (resize_pending) {
            resize_pending = false;
            const new_size = getWindowSize();
            ed.resize(new_size.width, new_size.height);
            try renderer.resize(new_size.width, new_size.height);
            try writeOutput(io, "\x1b[2J");
        }

        try renderEditor(&ed, &renderer);

        const out = try renderer.flush();
        if (out.len > 0) {
            try writeOutput(io, out);
        }

        if (ed.mode.isVisual()) {
            try writeOutput(io, "\x1b[?25l");
        } else {
            try writeOutput(io, "\x1b[?25h");
            var cursor_pos: [32]u8 = undefined;
            const cursor_str = switch (ed.mode) {
                .command => |cmd| std.fmt.bufPrint(&cursor_pos, "\x1b[{d};{d}H", .{
                    ed.window.height + 2,
                    cmd.len + 2,
                }) catch continue,
                else => std.fmt.bufPrint(&cursor_pos, "\x1b[{d};{d}H", .{
                    ed.window.cursorScreenRow() + 1,
                    ed.window.cursorScreenCol() + 1,
                }) catch continue,
            };
            try writeOutput(io, cursor_str);
        }

        const n = readInput(&read_buf);
        if (n == 0) continue;

        var i: usize = 0;
        while (i < n) {
            const result = input.decodeKey(read_buf[i..n]);
            if (result.bytes_consumed == 0) break;
            ed.handleKey(result.key) catch {};
            i += result.bytes_consumed;
        }

        if (ed.pending_save) {
            ed.pending_save = false;
            saveFileForEditor(&ed, io) catch {
                ed.setStatus("Error writing file");
                ed.running = true;
            };
        }
    }
}

fn openFileForEditor(ed: *Editor, io: Io, path: []const u8) !void {
    const file = try Dir.cwd().openFile(io, path, .{});
    defer file.close(io);

    var buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &buf);
    const content = try file_reader.interface.allocRemaining(ed.allocator, .limited(1024 * 1024 * 10));
    defer ed.allocator.free(content);
    try ed.loadContent(content);
}

fn saveFileForEditor(ed: *Editor, io: Io) !void {
    const path = ed.file_path orelse {
        ed.setStatus("No file name");
        return;
    };
    const content = try ed.getContents();
    defer ed.allocator.free(content);

    const file = try Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    try file.writeStreamingAll(io, content);
    ed.buffer.dirty = false;
    ed.setStatus("Written");
}

test {
    _ = @import("buffer.zig");
    _ = @import("cursor.zig");
    _ = @import("mode.zig");
    _ = @import("input.zig");
    _ = @import("renderer.zig");
    _ = @import("window.zig");
    _ = @import("command.zig");
    _ = @import("editor.zig");
}
