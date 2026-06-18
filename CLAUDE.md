# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

**zim** is a modal text editor inspired by Vim, written in Zig 0.16.0.

## Build & Run

```sh
zig build                    # build the project
zig build run                # build and run
zig build run -- <file>      # open a file
zig build test               # run all tests
zig build test -- --test-filter <name>  # run a single test by name
```

The binary is output to `zig-out/bin/zim`.

## Architecture

The editor follows a layered design:

```
main.zig               terminal raw mode, input loop, file I/O, UI composition (uses std.process.Init)
  └── Editor            top-level state: buffer, window, mode, key dispatch
        ├── Buffer      file content (gap buffer), dirty flag, undo/redo history
        ├── Window      viewport into a buffer (cursor, scroll offset)
        ├── Mode        current editing mode (Normal, Insert, Visual, Command)
        ├── Renderer    cell-based diff rendering engine (Style with bold/dim/reverse/fg/bg)
        ├── Command     parses Ex commands (:w, :q, :wq, :x, :q!, :e)
        └── Input       decodes raw bytes into Key tagged union
```

### Source files

| File | Purpose |
|------|---------|
| `src/main.zig` | Entry point: raw mode, input loop, file I/O, UI composition (mode line, command line, column guide), test imports |
| `src/editor.zig` | Top-level editor state, mode-specific key dispatch, status messages, register (yank/paste clipboard) |
| `src/buffer.zig` | Gap buffer with insert/delete/undo/redo/dirty tracking |
| `src/cursor.zig` | Row/col cursor with clamped movement |
| `src/mode.zig` | Tagged union: `normal`, `insert`, `visual`, `command` |
| `src/input.zig` | `Key` tagged union and `decodeKey` for escape sequence parsing |
| `src/renderer.zig` | `Style`/`Cell`/`ScreenBuffer`/`Renderer` with ANSI diff output |
| `src/window.zig` | Viewport with scroll-to-cursor logic |
| `src/command.zig` | Ex command parser (`:w`, `:q`, `:wq`, `:x`, `:q!`, `:e <file>`) |

### Key data structures

- **Buffer** — gap buffer backing store. Raw `[]u8` with gap_start/gap_end tracking. Undo/redo via edit stack. Supports range operations (`deleteRange`, `sliceContents`, `insertSlice`).
- **Cursor** — `{ row: usize, col: usize }` in buffer coordinates, separate from screen coordinates.
- **Editor** — holds a `register: ?[]u8` for yank/delete clipboard. `SelectionRange` struct computes normalized start/end from visual mode anchor+cursor.
- **Mode** — tagged union (`normal | insert | visual | command`) that drives input dispatch. `command` variant carries a `CommandState` with input buffer. `visual` variant carries a `VisualState` with anchor row/col.
- **Key** — tagged union for decoded input: `char`, `ctrl`, arrow keys, `enter`, `backspace`, `escape`, etc.
- **Style** — per-cell styling: `fg`/`bg` (ANSI `Color` enum), `bold`, `dim`, `reverse`. Uses terminal-adaptive attributes (no hardcoded colors for chrome).

### Input loop

`main.zig` runs a blocking read loop: `std.posix.read` raw bytes → `decodeKey` into `Key` → `editor.handleKey` dispatches per mode → mutate editor state → render via `Renderer.flush`.

### Rendering

The renderer works in terms of **cells** (`Cell { char, style }`). It maintains current and previous `ScreenBuffer` frames and writes only changed cells to stdout via ANSI escape sequences, minimizing flicker.

UI composition happens in `main.zig`'s `renderEditor` function, which populates the `ScreenBuffer` with:

- **Text area** — buffer content in the top `window.height` rows.
- **Column guide** — subtle dim+reverse overlay at column 80.
- **Mode line** — penultimate row (`window.height`): dim+reverse bar showing the mode name (bold) and file path.
- **Command/status line** — last row (`window.height + 1`): shows `:` + command input in command mode, or status messages otherwise.

The `ScreenBuffer` height is `window.height + 2` to accommodate the two chrome rows (mode line + command line).

## Zig 0.16.0 conventions

- `std.ArrayList(T)` is the **unmanaged** type (no stored allocator). Use `.empty` for init, pass `allocator` to `append`, `deinit`, `resize`, etc.
- `main` accepts `std.process.Init` to get `gpa`, `io`, and `args`.
- File I/O uses `Io.Dir.cwd().openFile(io, ...)` / `.createFile(io, ...)`. File reading via `file.reader(io, &buf).interface.readAlloc(...)`.
- `build.zig` uses `b.createModule(...)` with `.root_source_file` and passes the module via `.root_module` to `addExecutable`/`addTest`.
- Error handling via `!T` return types; avoid `unreachable` except for provably-impossible branches.
- Allocator is passed explicitly; the root allocator comes from `std.process.Init.gpa`.
- Tests live alongside the code they test (`test "..." { ... }` blocks in the same file).
- All test modules must be referenced from `src/main.zig` via `_ = @import("module.zig")` inside a `test` block.

## TDD workflow

This project uses test-driven development. When implementing new features:

1. Write tests first in the relevant source file.
2. Implement the feature.
3. Run `zig build test` to verify.
4. Repeat for each module/feature.
