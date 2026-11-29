# MoonUI 2.0

A heavyweight, zero-dependency, native Windows desktop application framework written in pure Zig.
It renders through Win32, Direct3D 11, DXGI, DirectComposition, Direct2D 1.1, DirectWrite, and WIC — with zero Dear ImGui and zero C/C++ dependencies. When idle, the message loop sleeps in `MsgWaitForMultipleObjectsEx` at ~0% CPU.

![Overview page of the component gallery](docs/screenshots/overview-midnight.png)

## Requirements

- Windows 10 or 11
- Zig **0.17.1**

## Quick start

```powershell
git clone https://github.com/HinaKalo/moonui
cd moonui
zig build studio                                # Flagship MoonUI Studio (Workbench + DataGrid + CodeEditor + Charts + Inspector)
zig build run                                   # Five-page component gallery
zig build chat                                  # IM demo
zig build test                                  # Run all unit tests
```

### Start a new app (5 Templates)

```powershell
zig build new -- ..\my-app --name my-app --template workbench
# Templates: minimal | declarative | workbench | dashboard | utility
cd ..\my-app
zig build run
```

## Programming Model

Use the **Declarative / Retained Widget Tree** (`el.*`, `BoxConstraints`, `Signal(T)`, event bubbling, `FocusManager` Tab navigation, and `DragDropManager`).

> **Immediate mode is deprecated.** `ui.run`, `ui.button(...)` and the rest of the immediate-mode API are not recommended for new code. They keep working for now and will be removed in a future release, leaving retained mode only. Examples and scaffold templates already use the retained API; see [the deprecation and migration notes](docs/immediate-mode-deprecation.md).

```zig
const ui = @import("moonui");
const el = ui.el;

const State = struct {
    count: ui.Signal(u32) = ui.Signal(u32).init(0),
    fn onClick(raw: ?*anyopaque) void {
        const s: *State = @ptrCast(@alignCast(raw.?));
        s.count.set(s.count.get() + 1);
    }
};

pub fn main() !void {
    var state: State = .{};
    try ui.runApp(.{
        .title = "My Native App",
        .backdrop = .mica,
        .theme = ui.fluent_dark,
    }, &state, build);
}

fn build(cx: *ui.retained.BuildContext, s: *State) ui.retained.Node {
    return el.center(&.{
        el.card(.{ .padding = 24 }, &.{
            el.column(.{ .gap = 12, .cross_align = .center }, &.{
                el.text(cx.fmt("Count: {d}", .{s.count.get()}), .{ .size = 22, .weight = .bold }),
                el.button("Increment", .{ .variant = .primary, .ctx = s, .on_click = State.onClick }),
            }),
        }),
    });
}
```

## What's included in MoonUI 2.0

- **Multi-Window & Win11 Native Chrome**: Shared `GraphicsDevice` across arbitrary OS windows (`openRetainedWindow`, `WindowKind`, modal/tool/popup), frameless custom titlebars with native **Win11 Snap Layouts**, **Mica / Mica Alt / Acrylic** backdrops, per-monitor DPI scaling, multi-monitor enumeration, system dark-mode/accent synchronization, and process-private font loading.
- **Declarative Retained UI Layer (`moonui.retained` / `moonui.el`)**: `Signal(T)`, `BoxConstraints` single-pass solvers (`Flex`, `Wrap`, `Stack`, `SplitPane`, `ScrollView`, `VirtualList`), `Capture -> Target -> Bubble` event propagation, `FocusManager` (`Tab`/`Shift+Tab` + focus traps), internal `DragDropManager`, `StyleStack`, `Density` modes, and JSON theme serialization. `el.*` covers forms, navigation, grids and sidebars, dialogs and menus, chat, and every workbench component below.
- **Windows OS Integration Suite (`moonui.os.*`)**:
  - `os.dialog`: COM `IFileOpenDialog`/`IFileSaveDialog` (`openFile`, `openFiles`, `pickFolder`, `saveFile`) & `TaskDialogIndirect`/`MessageBoxW`.
  - `os.fs`: `KnownFolder` paths, `revealInExplorer`, Recycle Bin (`moveToRecycleBin`), file associations, directory listing.
  - `os.watcher`: Background recursive `ReadDirectoryChangesW` with automatic UI wakeups.
  - `os.hotkey`: Global system hotkeys (`RegisterHotKey`) & real-time clipboard listener.
  - `os.system`: Startup-at-login, typed Registry API, `ITaskbarList3` progress bar, power status, sleep prevention, idle time, system audio.
  - `os.config`: Atomic JSON settings store & monitor-safe window placement persistence.
  - `os.async`: Background `WorkerPool`, `Channel(T)`, and `UiDispatcher`.
- **Heavyweight Workbench & Enterprise Components (`moonui.components.*`)**:
  - `TitleBar`, cascading `MenuBar`, `ToolBar`, `BreadcrumbBar`, `StatusBar`, 5-zone `Workbench`, draggable `TabWorkspace`.
  - `CommandRegistry` + fuzzy `CommandPalette` (`Ctrl+K`), `UndoStack` / `TextUndoStack`.
  - Virtualized 100k+ row `DataGrid`, hierarchical `TreeView`, syntax-highlighting `CodeEditor` (Zig/JSON/Markdown + `Ctrl+F`), streaming `MarkdownView`.
  - `NumberInput`, HSV `ColorPicker`, Gregorian `Calendar`, `ComboBox`, `TagInput`, `PathPicker`, `Pagination`, `Stepper`, `Accordion`.
  - Interactive `LineChart` / `AreaChart` / `BarChart` / `DonutChart`, zoom/pan 2D `Canvas`, `ImageViewer`, and **150+ vector icons**.
- **Developer Tools (`moonui.devtools`)**: Built-in `F12` UI Inspector (docked or independent second OS window) with live RetainedTree node explorer, FPS/DrawCmd profiler, and Theme Lab.

## License

[MIT](LICENSE)
