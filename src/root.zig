//! MoonWin Native GUI — Public flat API barrel.
//! Pure Zig + Win32 + Direct2D 1.1 + DirectComposition + DirectWrite.
//!
//! Write new code with the retained API (`runApp`, `el.*`). The immediate-mode
//! API is deprecated: it keeps working for now and will be removed in a future
//! release. See docs/immediate-mode-deprecation.md.
const std = @import("std");

pub const math = @import("math.zig");
pub const color = @import("color.zig");
pub const theme_mod = @import("theme.zig");
pub const anim = @import("anim.zig");
pub const drawlist = @import("drawlist.zig");
pub const renderer = @import("renderer.zig");
pub const icons = @import("icons.zig");
pub const ui = @import("ui.zig");
pub const layout = @import("layout.zig");
pub const widgets = @import("widgets.zig");
pub const chat = @import("chat.zig");
pub const app = @import("app.zig");
pub const clipboard = @import("clipboard.zig");
pub const textedit = @import("textedit.zig");
pub const shell = @import("shell.zig");
pub const notification = @import("toast.zig");
pub const image = @import("image.zig");
pub const qr = @import("qr.zig");
pub const gpu = @import("gpu.zig");
pub const monitor = @import("monitor.zig");
pub const win_mgr = @import("window.zig");
pub const os = @import("os/root.zig");
pub const retained = @import("retained/root.zig");
pub const components = @import("components/root.zig");
pub const devtools = @import("devtools.zig");
pub const el = retained.el;
pub const runApp = retained.runApp;
pub const mountRetained = retained.mountRetained;
pub const openRetainedWindow = retained.openWindow;
pub const Signal = retained.Signal;
pub const Density = retained.Density;
pub const fluent_dark = retained.style.fluent_dark;
pub const fluent_light = retained.style.fluent_light;
pub const CommandRegistry = components.command.CommandRegistry;
pub const PaletteState = components.command.PaletteState;
pub const DataGridState = components.datatable.DataGridState;
pub const TreeViewState = components.treeview.TreeViewState;
pub const CodeEditorState = components.code_editor.CodeEditorState;
pub const TabWorkspace = components.workbench.TabWorkspace;
pub const WorkbenchState = components.workbench.WorkbenchState;

// Core types
pub const Vec2 = math.Vec2;
pub const Rect = math.Rect;
pub const v2 = math.v2;
pub const Color = color.Color;
pub const Theme = theme_mod.Theme;
pub const Palette = theme_mod.Palette;
pub const Tone = theme_mod.Tone;
pub const themes = theme_mod.presets;
pub const Icon = icons.Icon;
pub const Stats = ui.Stats;
pub const Key = ui.Key;
pub const Modifiers = ui.Modifiers;
pub const CursorKind = ui.CursorKind;
pub const Transform2D = drawlist.Transform2D;

// App & Multi-window
pub const AppOptions = app.AppOptions;
pub const WindowId = app.WindowId;
pub const WindowOptions = app.WindowOptions;
pub const WindowKind = app.WindowKind;
pub const Backdrop = app.Backdrop;
pub const CornerStyle = app.CornerStyle;
pub const WindowPlacement = app.WindowPlacement;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `runApp` (`moonui.el`). See docs/immediate-mode-deprecation.md.
pub const run = app.run;
pub const wake = app.wake;
pub const quit = app.quit;
pub const window = app.window;
pub const windowHwnd = app.windowHwnd;
pub const currentWindowId = app.currentWindowId;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub const openWindow = app.openWindow;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub const openWindowEx = app.openWindowEx;
pub const closeWindow = app.closeWindow;
pub const isWindowOpen = app.isWindowOpen;
pub const windowCount = app.windowCount;
pub const activate = app.activate;
pub const activateWindow = app.activateWindow;
pub const isForeground = app.isForeground;
pub const flash = app.flash;
pub const stopFlash = app.stopFlash;
pub const hide = app.hide;
pub const isVisible = app.isVisible;
pub const setOverlay = app.setOverlay;
pub const setTitle = app.setTitle;
pub const get = ui.get;
pub const setWindowTitle = app.setWindowTitle;
pub const setBackdrop = app.setBackdrop;
pub const setCornerStyle = app.setCornerStyle;
pub const setAlwaysOnTop = app.setAlwaysOnTop;
pub const maximize = app.maximize;
pub const minimize = app.minimize;
pub const restore = app.restore;
pub const isMaximized = app.isMaximized;
pub const setFullscreen = app.setFullscreen;
pub const isFullscreen = app.isFullscreen;
pub const getPlacement = app.getPlacement;
pub const setPlacement = app.setPlacement;
pub const setTitlebarRegion = app.setTitlebarRegion;
pub const addTitlebarExclude = app.addTitlebarExclude;
pub const setSnapMaximizeRect = app.setSnapMaximizeRect;
pub const loadFontFile = app.loadFontFile;
pub const loadFontMemory = app.loadFontMemory;
pub const systemAppearance = app.systemAppearance;
pub const ScrollState = ui.ScrollState;

pub fn setTheme(t: Theme) void {
    const u = ui.get();
    u.theme = t;
    u.theme_changed = true;
}

pub fn currentTheme() *const Theme {
    return &ui.get().theme;
}

pub fn palette() *const Palette {
    return &ui.get().theme.palette;
}

pub fn stats() Stats {
    return ui.get().stats;
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// In a retained build function use `BuildContext.fmt`. See docs/immediate-mode-deprecation.md.
pub fn fmt(comptime format: []const u8, args: anytype) [:0]const u8 {
    return ui.get().fmt(format, args);
}

/// Files dropped on the window this frame (needs `AppOptions.accept_files`).
pub fn droppedFiles() []const []const u8 {
    const items = ui.get().dropped.items;
    return @ptrCast(items);
}

/// Where the files of this frame were dropped.
pub fn dropPos() Vec2 {
    return ui.get().drop_pos;
}

/// Uploads decoded pixels (`image.Pixels`) as a bitmap; 0 on failure. UI thread.
pub fn createImage(px: *const image.Pixels) u32 {
    return ui.get().renderer.createImage(px.w, px.h, px.data);
}

pub fn releaseImage(id: u32) void {
    if (ui.ctx) |u| u.renderer.releaseImage(id);
}

/// Draws an image (from `createImage`) stretched to `r`.
pub fn imageAt(r: Rect, id: u32, rounding: f32) void {
    ui.get().dl().image(r, id, rounding, 1.0);
}

/// Device pixels per DIP (decode images at `size * pixelScale()` for sharp output).
pub fn pixelScale() f32 {
    return ui.get().renderer.pixelScale();
}

/// One-line text shortened with "…" to fit `max_w` (see UiContext.ellipsize).
pub fn ellipsize(str: []const u8, style: ui.TextStyle, max_w: f32) []const u8 {
    return ui.get().ellipsize(str, style, max_w);
}

// Layout
pub const Gap = layout.Gap;
pub const CardOptions = layout.CardOptions;
pub const GridOptions = layout.GridOptions;
pub const SidebarOptions = layout.SidebarOptions;
pub const NavItemOptions = layout.NavItemOptions;
pub const MainOptions = layout.MainOptions;

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use the `gap` of `el.row`/`el.column`, or `el.sizedBox`. See docs/immediate-mode-deprecation.md.
pub const space = layout.space;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.row`. See docs/immediate-mode-deprecation.md.
pub const sameLine = layout.sameLine;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.spacer` inside `el.row`. See docs/immediate-mode-deprecation.md.
pub const alignRight = layout.alignRight;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.row`. See docs/immediate-mode-deprecation.md.
pub const beginRow = layout.beginRow;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.row`. See docs/immediate-mode-deprecation.md.
pub const next = layout.next;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.row`. See docs/immediate-mode-deprecation.md.
pub const endRow = layout.endRow;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.column`. See docs/immediate-mode-deprecation.md.
pub const beginGroup = layout.beginGroup;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.column`. See docs/immediate-mode-deprecation.md.
pub const endGroup = layout.endGroup;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.card`. See docs/immediate-mode-deprecation.md.
pub const beginCard = layout.beginCard;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.card`. See docs/immediate-mode-deprecation.md.
pub const endCard = layout.endCard;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No grid node yet; compose `el.row` and `el.expanded`. See docs/immediate-mode-deprecation.md.
pub const beginGrid = layout.beginGrid;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No grid node yet; compose `el.row` and `el.expanded`. See docs/immediate-mode-deprecation.md.
pub const gridNext = layout.gridNext;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No grid node yet; compose `el.row` and `el.expanded`. See docs/immediate-mode-deprecation.md.
pub const endGrid = layout.endGrid;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No sidebar node yet; compose `el.row`/`el.splitH` with `el.column`. See docs/immediate-mode-deprecation.md.
pub const beginSidebar = layout.beginSidebar;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No sidebar node yet; compose `el.row`/`el.splitH` with `el.column`. See docs/immediate-mode-deprecation.md.
pub const endSidebar = layout.endSidebar;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No sidebar node yet; compose `el.row`/`el.splitH` with `el.column`. See docs/immediate-mode-deprecation.md.
pub const sidebarFooter = layout.sidebarFooter;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No sidebar node yet; compose `el.row`/`el.splitH` with `el.column`. See docs/immediate-mode-deprecation.md.
pub const sidebarBrand = layout.sidebarBrand;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No sidebar node yet; compose `el.row`/`el.splitH` with `el.column`. See docs/immediate-mode-deprecation.md.
pub const navSection = layout.navSection;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No sidebar node yet; compose `el.row`/`el.splitH` with `el.column`. See docs/immediate-mode-deprecation.md.
pub const navItem = layout.navItem;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.scrollView` with `el.column`. See docs/immediate-mode-deprecation.md.
pub const beginMain = layout.beginMain;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.scrollView` with `el.column`. See docs/immediate-mode-deprecation.md.
pub const endMain = layout.endMain;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Compose `el.text` inside `el.column`. See docs/immediate-mode-deprecation.md.
pub const pageHeader = layout.pageHeader;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Compose `el.text` inside `el.column`. See docs/immediate-mode-deprecation.md.
pub const section = layout.section;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Compose `el.text` inside `el.column`. See docs/immediate-mode-deprecation.md.
pub const field = layout.field;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Compose `el.text` inside `el.column`. See docs/immediate-mode-deprecation.md.
pub const fieldHint = layout.fieldHint;
pub const ScrollOptions = layout.ScrollOptions;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.scrollView`. See docs/immediate-mode-deprecation.md.
pub const beginScroll = layout.beginScroll;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.scrollView`. See docs/immediate-mode-deprecation.md.
pub const endScroll = layout.endScroll;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `retained.scrollToBottom`. See docs/immediate-mode-deprecation.md.
pub const scrollToBottom = layout.scrollToBottom;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `retained.keepScrollFromBottom`. See docs/immediate-mode-deprecation.md.
pub const keepScrollFromBottom = layout.keepScrollFromBottom;

// Widgets
pub const TextSize = widgets.TextSize;
pub const Weight = widgets.Weight;
pub const Ink = widgets.Ink;
pub const Width = widgets.Width;
pub const ControlSize = widgets.ControlSize;
pub const TextOptions = widgets.TextOptions;
pub const IconOptions = widgets.IconOptions;
pub const Variant = widgets.Variant;
pub const ButtonOptions = widgets.ButtonOptions;
pub const IconButtonOptions = widgets.IconButtonOptions;
pub const SliderOptions = widgets.SliderOptions;
pub const InputOptions = widgets.InputOptions;
pub const TextBuffer = widgets.TextBuffer;
pub const SegmentedOptions = widgets.SegmentedOptions;
pub const SelectOptions = widgets.SelectOptions;
pub const BadgeOptions = widgets.BadgeOptions;
pub const ProgressOptions = widgets.ProgressOptions;
pub const SpinnerOptions = widgets.SpinnerOptions;
pub const AvatarOptions = widgets.AvatarOptions;
pub const QrOptions = widgets.QrOptions;
pub const SparklineOptions = widgets.SparklineOptions;
pub const ToastOptions = widgets.ToastOptions;
pub const MenuItemOptions = widgets.MenuItemOptions;
pub const DialogOptions = widgets.DialogOptions;

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.text`. See docs/immediate-mode-deprecation.md.
pub const text = widgets.text;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.text`. See docs/immediate-mode-deprecation.md.
pub const heading = widgets.heading;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.text`. See docs/immediate-mode-deprecation.md.
pub const display = widgets.display;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.text`. See docs/immediate-mode-deprecation.md.
pub const muted = widgets.muted;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.text`. See docs/immediate-mode-deprecation.md.
pub const caption = widgets.caption;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.text`. See docs/immediate-mode-deprecation.md.
pub const label = widgets.label;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub const link = widgets.link;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub const kbd = widgets.kbd;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.icon`. See docs/immediate-mode-deprecation.md.
pub const icon = widgets.icon;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.button`. See docs/immediate-mode-deprecation.md.
pub const button = widgets.button;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.iconButton`. See docs/immediate-mode-deprecation.md.
pub const iconButton = widgets.iconButton;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.toggle`. See docs/immediate-mode-deprecation.md.
pub const toggle = widgets.toggle;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.checkbox`. See docs/immediate-mode-deprecation.md.
pub const checkbox = widgets.checkbox;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub const radio = widgets.radio;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub const radioGroup = widgets.radioGroup;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.slider` (it does not draw the label or value). See docs/immediate-mode-deprecation.md.
pub const slider = widgets.slider;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.sliderInt`. See docs/immediate-mode-deprecation.md.
pub const sliderInt = widgets.sliderInt;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.textField`. See docs/immediate-mode-deprecation.md.
pub const textField = widgets.textField;
pub const TextAreaOptions = widgets.TextAreaOptions;
pub const TextAreaResult = widgets.TextAreaResult;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.textArea`. See docs/immediate-mode-deprecation.md.
pub const textArea = widgets.textArea;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.segmented`. See docs/immediate-mode-deprecation.md.
pub const segmented = widgets.segmented;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub const tabs = widgets.tabs;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub const select = widgets.select;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.badge`. See docs/immediate-mode-deprecation.md.
pub const badge = widgets.badge;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.progress`. See docs/immediate-mode-deprecation.md.
pub const progress = widgets.progress;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub const progressIndeterminate = widgets.progressIndeterminate;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.spinner`. See docs/immediate-mode-deprecation.md.
pub const spinner = widgets.spinner;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.avatar`. See docs/immediate-mode-deprecation.md.
pub const avatar = widgets.avatar;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.qrCode`. See docs/immediate-mode-deprecation.md.
pub const qrCode = widgets.qrCode;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.divider`. See docs/immediate-mode-deprecation.md.
pub const divider = widgets.divider;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.dividerText`. See docs/immediate-mode-deprecation.md.
pub const dividerText = widgets.dividerText;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use the `tooltip` option of the `el` node. See docs/immediate-mode-deprecation.md.
pub const tooltip = widgets.tooltip;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub const sparkline = widgets.sparkline;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub const stat = widgets.stat;
pub const toast = widgets.toast;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.popover` with `el.menuItem`, `el.menuLabel`, `el.menuSeparator`. See docs/immediate-mode-deprecation.md.
pub const openMenu = widgets.openMenu;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.popover` with `el.menuItem`, `el.menuLabel`, `el.menuSeparator`. See docs/immediate-mode-deprecation.md.
pub const openMenuAt = widgets.openMenuAt;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.popover` with `el.menuItem`, `el.menuLabel`, `el.menuSeparator`. See docs/immediate-mode-deprecation.md.
pub const isMenuOpen = widgets.isMenuOpen;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.popover` with `el.menuItem`, `el.menuLabel`, `el.menuSeparator`. See docs/immediate-mode-deprecation.md.
pub const closeMenu = widgets.closeMenu;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.popover` with `el.menuItem`, `el.menuLabel`, `el.menuSeparator`. See docs/immediate-mode-deprecation.md.
pub const beginMenu = widgets.beginMenu;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.popover` with `el.menuItem`, `el.menuLabel`, `el.menuSeparator`. See docs/immediate-mode-deprecation.md.
pub const menuLabel = widgets.menuLabel;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.popover` with `el.menuItem`, `el.menuLabel`, `el.menuSeparator`. See docs/immediate-mode-deprecation.md.
pub const menuItem = widgets.menuItem;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.popover` with `el.menuItem`, `el.menuLabel`, `el.menuSeparator`. See docs/immediate-mode-deprecation.md.
pub const menuSeparator = widgets.menuSeparator;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.popover` with `el.menuItem`, `el.menuLabel`, `el.menuSeparator`. See docs/immediate-mode-deprecation.md.
pub const endMenu = widgets.endMenu;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.dialog`. See docs/immediate-mode-deprecation.md.
pub const beginDialog = widgets.beginDialog;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.dialog`. See docs/immediate-mode-deprecation.md.
pub const beginDialogActions = widgets.beginDialogActions;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.dialog`. See docs/immediate-mode-deprecation.md.
pub const endDialogActions = widgets.endDialogActions;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.dialog`. See docs/immediate-mode-deprecation.md.
pub const endDialog = widgets.endDialog;
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `el.textField` with `.icon = .search`. See docs/immediate-mode-deprecation.md.
pub const searchBox = chat.searchBox;

test {
    _ = color;
    _ = theme_mod;
    _ = anim;
    _ = clipboard;
    _ = textedit;
    _ = renderer;
    _ = shell;
    _ = notification;
    _ = image;
    _ = qr;
    _ = monitor;
    _ = win_mgr;
    _ = os;
    _ = retained;
    _ = components;
    _ = devtools;
}
