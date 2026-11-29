//! Immediate-mode UI core context: input state, hit-testing, ID stack,
//! layout cursor/containers (sidebar, main scroll, cards, grids, rows, groups),
//! toasts, menus, dialogs, and per-frame scratch formatting.
const std = @import("std");
const math = @import("math.zig");
const Color = @import("color.zig").Color;
const theme_mod = @import("theme.zig");
const anim_mod = @import("anim.zig");
const dl_mod = @import("drawlist.zig");
const renderer_mod = @import("renderer.zig");
const win32 = @import("win32/win32.zig");

pub const Vec2 = math.Vec2;
pub const Rect = math.Rect;
pub const v2 = math.v2;
pub const Theme = theme_mod.Theme;
pub const Tone = theme_mod.Tone;
pub const DrawList = dl_mod.DrawList;
pub const DrawCmd = dl_mod.DrawCmd;
pub const TextStyle = dl_mod.TextStyle;
pub const TextWeight = dl_mod.TextWeight;
pub const Renderer = renderer_mod.Renderer;

pub const CursorKind = enum {
    arrow,
    hand,
    ibeam,
    resize_ns,
    resize_ew,
    resize_nwse,
    resize_nesw,
    move,
    wait,
    not_allowed,
    crosshair,
};

pub const Key = enum(u8) {
    none = 0,
    a,
    b,
    c,
    d,
    e,
    f,
    g,
    h,
    i,
    j,
    k,
    l,
    m,
    n,
    o,
    p,
    q,
    r,
    s,
    t,
    u,
    v,
    w,
    x,
    y,
    z,
    d0,
    d1,
    d2,
    d3,
    d4,
    d5,
    d6,
    d7,
    d8,
    d9,
    f1,
    f2,
    f3,
    f4,
    f5,
    f6,
    f7,
    f8,
    f9,
    f10,
    f11,
    f12,
    left,
    right,
    up,
    down,
    backspace,
    delete,
    enter,
    escape,
    home,
    end,
    tab,
    space,
    insert,
    page_up,
    page_down,
    minus,
    equal,
    lbracket,
    rbracket,
    backslash,
    semicolon,
    quote,
    comma,
    period,
    slash,
    grave,

    pub fn fromVk(vk: u32) Key {
        if (vk >= 'A' and vk <= 'Z') return @enumFromInt(@intFromEnum(Key.a) + (vk - 'A'));
        if (vk >= '0' and vk <= '9') return @enumFromInt(@intFromEnum(Key.d0) + (vk - '0'));
        if (vk >= win32.VK_F1 and vk <= win32.VK_F12) return @enumFromInt(@intFromEnum(Key.f1) + (vk - win32.VK_F1));
        return switch (vk) {
            win32.VK_LEFT => .left,
            win32.VK_RIGHT => .right,
            win32.VK_UP => .up,
            win32.VK_DOWN => .down,
            win32.VK_BACK => .backspace,
            win32.VK_DELETE => .delete,
            win32.VK_RETURN => .enter,
            win32.VK_ESCAPE => .escape,
            win32.VK_HOME => .home,
            win32.VK_END => .end,
            win32.VK_TAB => .tab,
            win32.VK_SPACE => .space,
            win32.VK_INSERT => .insert,
            win32.VK_PRIOR => .page_up,
            win32.VK_NEXT => .page_down,
            win32.VK_OEM_MINUS => .minus,
            win32.VK_OEM_PLUS => .equal,
            win32.VK_OEM_4 => .lbracket,
            win32.VK_OEM_6 => .rbracket,
            win32.VK_OEM_5 => .backslash,
            win32.VK_OEM_1 => .semicolon,
            win32.VK_OEM_7 => .quote,
            win32.VK_OEM_COMMA => .comma,
            win32.VK_OEM_PERIOD => .period,
            win32.VK_OEM_2 => .slash,
            win32.VK_OEM_3 => .grave,
            else => .none,
        };
    }

    pub fn label(self: Key) []const u8 {
        return switch (self) {
            .none => "",
            .a => "A",
            .b => "B",
            .c => "C",
            .d => "D",
            .e => "E",
            .f => "F",
            .g => "G",
            .h => "H",
            .i => "I",
            .j => "J",
            .k => "K",
            .l => "L",
            .m => "M",
            .n => "N",
            .o => "O",
            .p => "P",
            .q => "Q",
            .r => "R",
            .s => "S",
            .t => "T",
            .u => "U",
            .v => "V",
            .w => "W",
            .x => "X",
            .y => "Y",
            .z => "Z",
            .d0 => "0",
            .d1 => "1",
            .d2 => "2",
            .d3 => "3",
            .d4 => "4",
            .d5 => "5",
            .d6 => "6",
            .d7 => "7",
            .d8 => "8",
            .d9 => "9",
            .f1 => "F1",
            .f2 => "F2",
            .f3 => "F3",
            .f4 => "F4",
            .f5 => "F5",
            .f6 => "F6",
            .f7 => "F7",
            .f8 => "F8",
            .f9 => "F9",
            .f10 => "F10",
            .f11 => "F11",
            .f12 => "F12",
            .left => "Left",
            .right => "Right",
            .up => "Up",
            .down => "Down",
            .backspace => "Backspace",
            .delete => "Del",
            .enter => "Enter",
            .escape => "Esc",
            .home => "Home",
            .end => "End",
            .tab => "Tab",
            .space => "Space",
            .insert => "Ins",
            .page_up => "PgUp",
            .page_down => "PgDn",
            .minus => "-",
            .equal => "=",
            .lbracket => "[",
            .rbracket => "]",
            .backslash => "\\",
            .semicolon => ";",
            .quote => "'",
            .comma => ",",
            .period => ".",
            .slash => "/",
            .grave => "`",
        };
    }
};

pub const Modifiers = packed struct(u8) {
    ctrl: bool = false,
    shift: bool = false,
    alt: bool = false,
    super: bool = false,
    _pad: u4 = 0,
};

pub const InputState = struct {
    mouse_pos: Vec2 = v2(-1000, -1000),
    mouse_prev_pos: Vec2 = v2(-1000, -1000),
    mouse_delta: Vec2 = v2(0, 0),
    mouse_down: bool = false,
    mouse_pressed: bool = false,
    mouse_released: bool = false,
    mouse_middle_down: bool = false,
    mouse_middle_pressed: bool = false,
    mouse_middle_released: bool = false,
    mouse_right_down: bool = false,
    mouse_right_pressed: bool = false,
    mouse_right_released: bool = false,
    mouse_x1_pressed: bool = false,
    mouse_x2_pressed: bool = false,
    mouse_double_clicked: bool = false,
    mouse_wheel: f32 = 0,
    mouse_wheel_x: f32 = 0,
    key_left: bool = false,
    key_right: bool = false,
    key_up: bool = false,
    key_down: bool = false,
    key_backspace: bool = false,
    key_delete: bool = false,
    key_enter: bool = false,
    key_escape: bool = false,
    key_home: bool = false,
    key_end: bool = false,
    key_tab: bool = false,
    key_page_up: bool = false,
    key_page_down: bool = false,
    ctrl_down: bool = false,
    shift_down: bool = false,
    alt_down: bool = false,
    super_down: bool = false,
    keys_down: [128]bool = @splat(false),
    keys_pressed: [128]bool = @splat(false),
    keys_released: [128]bool = @splat(false),
    /// Ctrl+C / Ctrl+X / Ctrl+V / Ctrl+A this frame.
    shortcut_copy: bool = false,
    shortcut_cut: bool = false,
    shortcut_paste: bool = false,
    shortcut_select_all: bool = false,
    typed_buf: [512]u8 = undefined,
    typed_len: usize = 0,

    pub fn isKeyDown(self: *const InputState, k: Key) bool {
        return self.keys_down[@intFromEnum(k)];
    }

    pub fn isKeyPressed(self: *const InputState, k: Key) bool {
        return self.keys_pressed[@intFromEnum(k)];
    }

    pub fn isKeyReleased(self: *const InputState, k: Key) bool {
        return self.keys_released[@intFromEnum(k)];
    }

    pub fn shortcut(self: *const InputState, mods: Modifiers, k: Key) bool {
        return self.isKeyPressed(k) and
            self.ctrl_down == mods.ctrl and
            self.shift_down == mods.shift and
            self.alt_down == mods.alt and
            self.super_down == mods.super;
    }

    pub fn pushKeyDown(self: *InputState, k: Key) void {
        const idx = @intFromEnum(k);
        if (idx == 0) return;
        self.keys_down[idx] = true;
        self.keys_pressed[idx] = true;
    }

    pub fn pushKeyUp(self: *InputState, k: Key) void {
        const idx = @intFromEnum(k);
        if (idx == 0) return;
        self.keys_down[idx] = false;
        self.keys_released[idx] = true;
    }

    pub fn pushUtf8(self: *InputState, bytes: []const u8) void {
        if (self.typed_len + bytes.len <= self.typed_buf.len) {
            @memcpy(self.typed_buf[self.typed_len .. self.typed_len + bytes.len], bytes);
            self.typed_len += bytes.len;
        }
    }

    pub fn typed(self: *const InputState) []const u8 {
        return self.typed_buf[0..self.typed_len];
    }

    pub fn beginFrame(self: *InputState) void {
        if (self.mouse_prev_pos.x > -500 and self.mouse_pos.x > -500) {
            self.mouse_delta = self.mouse_pos.sub(self.mouse_prev_pos);
        } else {
            self.mouse_delta = v2(0, 0);
        }
        self.mouse_prev_pos = self.mouse_pos;
    }

    pub fn endFrame(self: *InputState) void {
        self.mouse_pressed = false;
        self.mouse_released = false;
        self.mouse_middle_pressed = false;
        self.mouse_middle_released = false;
        self.mouse_right_pressed = false;
        self.mouse_right_released = false;
        self.mouse_x1_pressed = false;
        self.mouse_x2_pressed = false;
        self.mouse_double_clicked = false;
        self.mouse_wheel = 0;
        self.mouse_wheel_x = 0;
        self.mouse_delta = v2(0, 0);
        self.key_left = false;
        self.key_right = false;
        self.key_up = false;
        self.key_down = false;
        self.key_backspace = false;
        self.key_delete = false;
        self.key_enter = false;
        self.key_escape = false;
        self.key_home = false;
        self.key_end = false;
        self.key_tab = false;
        self.key_page_up = false;
        self.key_page_down = false;
        @memset(&self.keys_pressed, false);
        @memset(&self.keys_released, false);
        self.shortcut_copy = false;
        self.shortcut_cut = false;
        self.shortcut_paste = false;
        self.shortcut_select_all = false;
        self.typed_len = 0;
    }
};

/// Persistent state of one scroll area (keyed by its id).
pub const ScrollState = struct {
    y: f32 = 0,
    target: f32 = 0,
    max: f32 = 0,
    view_h: f32 = 0,
    content_h: f32 = 0,
    /// Follow new content while the view sits at the bottom (chat timelines).
    stick_bottom: bool = false,
    /// One-shot: jump to the bottom at the end of the next frame.
    pending_bottom: bool = false,
    /// One-shot: keep the distance from the bottom across a content change
    /// (call before prepending older items so the view does not jump).
    keep_from_bottom: bool = false,
    from_bottom: f32 = 0,
    initialized: bool = false,

    pub fn atBottom(s: *const ScrollState) bool {
        return s.max - s.target <= 2.0;
    }
    pub fn nearTop(s: *const ScrollState, px: f32) bool {
        return s.max > 0 and s.y <= px;
    }
};

pub const ScrollFrame = struct {
    id: u64,
    rect: Rect,
    origin_y: f32,
    padding: f32,
    scrollbar: bool,
};

pub const Stats = struct {
    frames_presented: u64 = 0,
    fps: f32 = 0,
    animating: bool = false,
};

pub const LayoutBox = struct {
    origin_x: f32,
    origin_y: f32,
    avail_w: f32,
    cursor_x: f32,
    cursor_y: f32,
    max_x: f32,
    max_y: f32,
    spacing_x: f32 = 8,
    spacing_y: f32 = 10,
    same_line: bool = false,
    same_line_gap: f32 = 0,
    row_y: f32 = 0,
    row_max_h: f32 = 0,
    last_rect: Rect = .{ .min = v2(0, 0), .max = v2(0, 0) },
};

pub const GridState = struct {
    cols: u32,
    col_index: i32,
    gap: f32,
    origin_x: f32,
    start_y: f32,
    col_w: f32,
    max_bottom: f32,
};

pub const CardOptions = struct {
    padding: f32 = 20,
    width: ?f32 = null,
    height: ?f32 = null,
    elevated: bool = true,
    hoverable: bool = false,
    border: bool = true,
    background: ?Color = null,
};

pub const CardState = struct {
    id: u64,
    opts: CardOptions,
    cmd_index: usize,
    origin: Vec2,
    width: f32,
};

pub const ToastItem = struct {
    tone: Tone,
    title_buf: [96]u8 = undefined,
    title_len: usize = 0,
    desc_buf: [192]u8 = undefined,
    desc_len: usize = 0,
    created_at: f64,
    duration: f64 = 3.6,
};

pub const TooltipPending = struct {
    text_buf: [128]u8 = undefined,
    text_len: usize = 0,
    anchor: Rect,
};

pub const UiContext = struct {
    allocator: std.mem.Allocator,
    renderer: *Renderer,
    theme: Theme,
    theme_changed: bool = false,
    main_dl: DrawList,
    overlay_dl: DrawList,
    anim: anim_mod.AnimStore,
    input: InputState = .{},
    stats: Stats = .{},

    viewport: Vec2 = v2(1320, 860),
    cursor_kind: CursorKind = .arrow,
    using_overlay: bool = false,

    // Interaction state
    hot_id: u64 = 0,
    active_id: u64 = 0,
    focused_id: u64 = 0,
    last_id: u64 = 0,
    last_hovered: bool = false,
    modal_active: bool = false,
    open_popup_id: u64 = 0,
    popup_anchor: Rect = .{ .min = v2(0, 0), .max = v2(0, 0) },
    popup_rect: Rect = .{ .min = v2(0, 0), .max = v2(0, 0) },
    popup_drawn: bool = false,

    // Text editing caret (byte offset in active TextBuffer). `sel_anchor`
    // is the other end of the selection (== caret_pos: nothing selected).
    caret_pos: usize = 0,
    sel_anchor: usize = 0,
    caret_id: u64 = 0,
    /// Hash of the focused editor's text when it last drew. A different text
    /// next frame means the app replaced the buffer (draft restored, cleared
    /// after sending): the caret then moves to the end.
    caret_text_hash: u64 = 0,
    /// Horizontal (single-line) / vertical (multi-line) scroll of the focused editor.
    edit_scroll: f32 = 0,
    /// Caret rectangle of the focused editor this frame (IME window placement).
    ime_caret: ?Rect = null,

    // Scroll areas
    scrolls: std.AutoHashMap(u64, ScrollState),
    scroll_stack: [8]ScrollFrame = undefined,
    scroll_depth: usize = 0,

    // Main area scroll
    sidebar_w: f32 = 0,
    scroll_y: f32 = 0,
    scroll_target_y: f32 = 0,
    scroll_max_y: f32 = 0,
    main_view_rect: Rect = .{ .min = v2(0, 0), .max = v2(0, 0) },
    main_content_start_y: f32 = 0,
    main_padding: f32 = 32,

    // Stacks
    id_stack: [32]u64 = undefined,
    id_depth: usize = 0,
    box_stack: [32]LayoutBox = undefined,
    box_depth: usize = 0,
    row_gaps: [16]f32 = undefined,
    row_depth: usize = 0,
    grid_stack: [8]GridState = undefined,
    grid_depth: usize = 0,
    card_stack: [16]CardState = undefined,
    card_depth: usize = 0,

    // Scratch formatting buffer (reset every frame)
    scratch: [16384]u8 = undefined,
    scratch_pos: usize = 0,

    /// Files dropped on the window since the last frame (owned; cleared in endFrame).
    dropped: std.ArrayList([]u8) = .empty,
    /// Where they were dropped (logical coordinates).
    drop_pos: Vec2 = v2(0, 0),

    // Overlays
    toasts: [8]ToastItem = undefined,
    toast_count: usize = 0,
    tooltip_pending: ?TooltipPending = null,

    pub fn init(allocator: std.mem.Allocator, renderer: *Renderer, initial_theme: Theme) UiContext {
        return .{
            .allocator = allocator,
            .renderer = renderer,
            .theme = initial_theme,
            .main_dl = DrawList.init(allocator),
            .overlay_dl = DrawList.init(allocator),
            .anim = anim_mod.AnimStore.init(allocator),
            .scrolls = std.AutoHashMap(u64, ScrollState).init(allocator),
        };
    }

    pub fn deinit(self: *UiContext) void {
        self.main_dl.deinit();
        self.overlay_dl.deinit();
        self.anim.deinit();
        self.scrolls.deinit();
        self.clearDropped();
        self.dropped.deinit(self.allocator);
    }

    fn clearDropped(self: *UiContext) void {
        for (self.dropped.items) |p| self.allocator.free(p);
        self.dropped.clearRetainingCapacity();
    }

    /// Records a dropped file path (UTF-8, copied).
    pub fn addDropped(self: *UiContext, path: []const u8) void {
        const copy = self.allocator.dupe(u8, path) catch return;
        self.dropped.append(self.allocator, copy) catch self.allocator.free(copy);
    }

    /// Persistent scroll state for `id` (created on first use).
    pub fn scrollState(self: *UiContext, id: u64) *ScrollState {
        const gop = self.scrolls.getOrPut(id) catch {
            // OOM: share a throwaway state so callers never see null.
            const S = struct {
                var fallback: ScrollState = .{};
            };
            return &S.fallback;
        };
        if (!gop.found_existing) gop.value_ptr.* = .{};
        return gop.value_ptr;
    }

    /// Visible region of the innermost scroll area (for culling off-screen items).
    pub fn cullRect(self: *const UiContext) ?Rect {
        if (self.scroll_depth == 0) return null;
        return self.scroll_stack[self.scroll_depth - 1].rect;
    }

    /// True when `r` is entirely outside the innermost scroll area.
    pub fn isCulled(self: *const UiContext, r: Rect) bool {
        const c = self.cullRect() orelse return false;
        return r.max.y < c.min.y or r.min.y > c.max.y;
    }

    pub fn dl(self: *UiContext) *DrawList {
        return if (self.using_overlay) &self.overlay_dl else &self.main_dl;
    }

    pub fn beginFrame(self: *UiContext, now: f64, dt: f32) void {
        self.input.beginFrame();
        self.viewport = self.renderer.logicalSize();
        self.main_dl.clear();
        self.overlay_dl.clear();
        self.anim.beginFrame(now, dt, self.theme.motion.enabled);
        self.scratch_pos = 0;
        self.cursor_kind = .arrow;
        self.hot_id = 0;
        self.using_overlay = false;
        self.modal_active = false;
        self.popup_drawn = false;
        self.tooltip_pending = null;
        self.sidebar_w = 0;
        self.id_depth = 0;
        self.box_depth = 0;
        self.row_depth = 0;
        self.grid_depth = 0;
        self.card_depth = 0;
        self.scroll_depth = 0;
        self.ime_caret = null;

        // Smooth scroll interpolation
        if (@abs(self.scroll_target_y - self.scroll_y) > 0.25) {
            const k = if (self.theme.motion.enabled) 1.0 - @exp(-20.0 * self.anim.delta_time) else 1.0;
            self.scroll_y += (self.scroll_target_y - self.scroll_y) * k;
            self.anim.markActive();
        } else {
            self.scroll_y = self.scroll_target_y;
        }

        // Root layout box
        self.pushBox(.{
            .origin_x = 0,
            .origin_y = 0,
            .avail_w = self.viewport.x,
            .cursor_x = 0,
            .cursor_y = 0,
            .max_x = 0,
            .max_y = 0,
        });
    }

    pub fn endFrame(self: *UiContext) void {
        // Close popup if clicked outside or Escape pressed
        if (self.open_popup_id != 0) {
            if (self.input.key_escape) {
                self.open_popup_id = 0;
            } else if (self.input.mouse_pressed and self.popup_drawn and !self.popup_rect.contains(self.input.mouse_pos) and !self.popup_anchor.contains(self.input.mouse_pos)) {
                self.open_popup_id = 0;
            }
        }
        // Clear active on mouse release
        if (!self.input.mouse_down and self.active_id != 0) {
            self.active_id = 0;
        }
        // Clear text focus if clicking outside any text field
        if (self.input.mouse_pressed and self.hot_id == 0 and !self.modal_active) {
            self.focused_id = 0;
        }
        if (self.input.key_escape) {
            self.focused_id = 0;
        }

        self.drawTooltipOverlay();
        self.drawToastsOverlay();
        self.clearDropped();
    }

    // ---- ID hashing ----

    pub fn hashId(self: *const UiContext, str: []const u8) u64 {
        var h: u64 = if (self.id_depth > 0) self.id_stack[self.id_depth - 1] else 14695981039346656037;
        for (str) |b| {
            h ^= b;
            h *%= 1099511628211;
        }
        return h;
    }

    pub fn hashInt(self: *const UiContext, val: usize) u64 {
        var h: u64 = if (self.id_depth > 0) self.id_stack[self.id_depth - 1] else 14695981039346656037;
        h ^= @as(u64, val) +% 0x9E3779B97F4A7C15;
        h *%= 1099511628211;
        return h;
    }

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn pushId(self: *UiContext, str: []const u8) void {
        if (self.id_depth < self.id_stack.len) {
            self.id_stack[self.id_depth] = self.hashId(str);
            self.id_depth += 1;
        }
    }

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn pushIdInt(self: *UiContext, val: usize) void {
        if (self.id_depth < self.id_stack.len) {
            self.id_stack[self.id_depth] = self.hashInt(val);
            self.id_depth += 1;
        }
    }

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn popId(self: *UiContext) void {
        if (self.id_depth > 0) self.id_depth -= 1;
    }

    // ---- Scratch formatting ----

    pub fn fmt(self: *UiContext, comptime format: []const u8, args: anytype) [:0]const u8 {
        const rem = self.scratch[self.scratch_pos..];
        const res = std.fmt.bufPrintSentinel(rem, format, args, 0) catch return "";
        self.scratch_pos += res.len + 1;
        return res;
    }

    /// `str` if it fits in `max_w` on one line, otherwise its longest prefix
    /// that fits followed by "…" (frame scratch memory). Cuts on a code point
    /// boundary via DirectWrite hit testing, so it costs one cached layout.
    pub fn ellipsize(self: *UiContext, str: []const u8, style: TextStyle, max_w: f32) []const u8 {
        if (str.len == 0 or max_w <= 0) return str;
        const full = self.renderer.measureText(str, style, 0);
        if (full.x <= max_w) return str;
        const dots = "…";
        const dots_w = self.renderer.measureText(dots, style, 0).x;
        const avail = max_w - dots_w;
        if (avail <= 0) return dots;
        var cut = self.renderer.caretFromPoint(str, style, 0, .{ .x = avail, .y = full.y * 0.5 });
        cut = @min(cut, str.len);
        // A hit in a character's trailing half lands after it: step back if
        // that character crosses the edge.
        if (cut > 0 and self.renderer.measureText(str[0..cut], style, 0).x > avail) {
            cut -= 1;
            while (cut > 0 and (str[cut] & 0xC0) == 0x80) cut -= 1;
        }
        while (cut > 0 and str[cut - 1] == ' ') cut -= 1;
        if (cut == 0) return dots;
        return self.fmt("{s}" ++ dots, .{str[0..cut]});
    }

    // ---- Label helper (Dear ImGui ## convention) ----

    pub fn visibleLabel(lbl: []const u8) []const u8 {
        if (std.mem.indexOf(u8, lbl, "##")) |idx| return lbl[0..idx];
        return lbl;
    }

    // ---- Layout box management ----

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn box(self: *UiContext) *LayoutBox {
        return &self.box_stack[self.box_depth - 1];
    }

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn pushBox(self: *UiContext, b: LayoutBox) void {
        if (self.box_depth < self.box_stack.len) {
            self.box_stack[self.box_depth] = b;
            self.box_depth += 1;
        }
    }

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn popBox(self: *UiContext) LayoutBox {
        self.box_depth -= 1;
        return self.box_stack[self.box_depth];
    }

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn availW(self: *UiContext) f32 {
        const b = self.box();
        if (b.same_line) {
            return @max(b.origin_x + b.avail_w - b.cursor_x, 0);
        }
        return b.avail_w;
    }

    /// Allocates a rect of size `sz` in the current layout box and advances cursor.
    ///
    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn allocRect(self: *UiContext, sz: Vec2) Rect {
        const b = self.box();
        var x = b.cursor_x;
        var y = b.cursor_y;
        if (b.same_line) {
            y = b.row_y;
            b.same_line = false;
        } else {
            x = b.origin_x;
            b.row_y = y;
            b.row_max_h = 0;
        }
        const r = Rect.fromSize(v2(x, y), sz);
        b.last_rect = r;
        b.row_max_h = @max(b.row_max_h, sz.y);
        b.max_x = @max(b.max_x, r.max.x);
        b.max_y = @max(b.max_y, r.max.y);
        b.cursor_x = r.max.x;
        b.cursor_y = b.row_y + b.row_max_h + b.spacing_y;
        return r;
    }

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn placeSameLine(self: *UiContext, gap: f32) void {
        const b = self.box();
        b.same_line = true;
        b.cursor_x = b.last_rect.max.x + gap;
    }

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn alignRight(self: *UiContext, width: f32) void {
        const b = self.box();
        const right_x = b.origin_x + b.avail_w - width;
        if (b.same_line) {
            if (right_x > b.cursor_x) b.cursor_x = right_x;
        } else {
            b.cursor_x = @max(right_x, b.origin_x);
        }
    }

    // ---- Hit testing ----

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn canInteract(self: *const UiContext, r: Rect) bool {
        if (self.modal_active and !self.using_overlay) return false;
        if (self.open_popup_id != 0 and !self.using_overlay and self.popup_rect.contains(self.input.mouse_pos)) return false;
        return r.contains(self.input.mouse_pos);
    }

    pub const HitResult = struct {
        id: u64,
        hovered: bool,
        held: bool,
        clicked: bool,
        focused: bool,
    };

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn buttonBehavior(self: *UiContext, id: u64, r: Rect, disabled: bool) HitResult {
        const hovered = !disabled and self.canInteract(r) and (self.active_id == 0 or self.active_id == id);
        if (hovered) {
            self.hot_id = id;
            self.cursor_kind = .hand;
            if (self.input.mouse_pressed) {
                self.active_id = id;
            }
        }
        const held = !disabled and self.active_id == id and self.input.mouse_down;
        const clicked = !disabled and self.active_id == id and self.input.mouse_released and self.canInteract(r);
        self.last_id = id;
        self.last_hovered = hovered;
        return .{
            .id = id,
            .hovered = hovered,
            .held = held,
            .clicked = clicked,
            .focused = self.focused_id == id,
        };
    }

    // ---- Toasts & Tooltips ----

    pub fn addToast(self: *UiContext, tone: Tone, title: []const u8, desc: ?[]const u8) void {
        if (self.toast_count >= self.toasts.len) {
            // Drop oldest
            for (0..self.toasts.len - 1) |i| self.toasts[i] = self.toasts[i + 1];
            self.toast_count = self.toasts.len - 1;
        }
        var item: ToastItem = .{
            .tone = tone,
            .created_at = self.anim.time,
        };
        const tn = @min(title.len, item.title_buf.len);
        @memcpy(item.title_buf[0..tn], title[0..tn]);
        item.title_len = tn;
        if (desc) |d| {
            const dn = @min(d.len, item.desc_buf.len);
            @memcpy(item.desc_buf[0..dn], d[0..dn]);
            item.desc_len = dn;
        }
        self.toasts[self.toast_count] = item;
        self.toast_count += 1;
        self.anim.markActive();
    }

    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// Immediate-mode layout/ID plumbing; retained nodes handle this. See docs/immediate-mode-deprecation.md.
    pub fn setTooltip(self: *UiContext, text_str: []const u8) void {
        if (!self.last_hovered) return;
        var tp: TooltipPending = .{ .anchor = self.box().last_rect };
        const n = @min(text_str.len, tp.text_buf.len);
        @memcpy(tp.text_buf[0..n], text_str[0..n]);
        tp.text_len = n;
        self.tooltip_pending = tp;
    }

    fn drawTooltipOverlay(self: *UiContext) void {
        const tp = self.tooltip_pending orelse return;
        const str = tp.text_buf[0..tp.text_len];
        const style: TextStyle = .{ .size = self.theme.type.label, .weight = .regular };
        const ts = self.renderer.measureText(str, style, 0);
        const pad_x: f32 = 10;
        const pad_y: f32 = 6;
        const w = ts.x + pad_x * 2;
        const h = ts.y + pad_y * 2;
        var x = tp.anchor.center().x - w * 0.5;
        var y = tp.anchor.min.y - h - 8;
        if (y < 8) y = tp.anchor.max.y + 8;
        x = std.math.clamp(x, 8, @max(self.viewport.x - w - 8, 8));
        const r = Rect.xywh(x, y, w, h);
        const p = &self.theme.palette;
        const bg = if (self.theme.dark) p.surface_raised.lighten(0.05) else Color.hex(0x1D1F25);
        const fg = if (self.theme.dark) p.text else Color.hex(0xF3F4F6);
        self.overlay_dl.shadow(r, self.theme.radius.sm, p.shadow.fade(0.6), 10, 3);
        self.overlay_dl.rectFilled(r, bg, self.theme.radius.sm);
        self.overlay_dl.rectStroke(r, p.border_strong, self.theme.radius.sm, 1);
        self.overlay_dl.text(v2(x + pad_x, y + pad_y), fg, str, style, 0);
    }

    fn drawToastsOverlay(self: *UiContext) void {
        if (self.toast_count == 0) return;
        const p = &self.theme.palette;
        const now = self.anim.time;
        var dst: usize = 0;
        var y = self.viewport.y - 24;
        var i: usize = 0;
        while (i < self.toast_count) : (i += 1) {
            const item = self.toasts[i];
            const age = now - item.created_at;
            if (age > item.duration) continue;
            self.toasts[dst] = item;
            dst += 1;

            const enter_t = @min(@as(f32, @floatCast(age / 0.22)), 1.0);
            const exit_t = @min(@as(f32, @floatCast((item.duration - age) / 0.25)), 1.0);
            const alpha = anim_mod.ease.outCubic(@min(enter_t, exit_t));
            if (enter_t < 1.0 or exit_t < 1.0) self.anim.markActive();
            self.anim.keepAlive(item.duration - age);

            const title = item.title_buf[0..item.title_len];
            const desc = item.desc_buf[0..item.desc_len];
            const tw: f32 = 320;
            const title_style: TextStyle = .{ .size = self.theme.type.label, .weight = .semibold };
            const desc_style: TextStyle = .{ .size = self.theme.type.caption, .weight = .regular, .wrap = true };
            const tsz = self.renderer.measureText(title, title_style, tw - 44);
            const dsz = if (desc.len > 0) self.renderer.measureText(desc, desc_style, tw - 44) else v2(0, 0);
            const th = 22 + tsz.y + (if (desc.len > 0) dsz.y + 4 else 0);
            const slide = (1.0 - alpha) * 18.0;
            const r = Rect.xywh(self.viewport.x - tw - 24 + slide, y - th, tw, th);
            y -= th + 10;

            const prev_a = self.overlay_dl.alpha;
            self.overlay_dl.alpha = alpha;
            self.overlay_dl.shadow(r, self.theme.radius.md, p.shadow.fade(0.75), 14, 4);
            self.overlay_dl.rectFilled(r, p.surface_raised, self.theme.radius.md);
            self.overlay_dl.rectStroke(r, p.border_strong, self.theme.radius.md, 1);
            const accent = self.theme.tone(item.tone);
            self.overlay_dl.rectFilled(Rect.xywh(r.min.x + 1, r.min.y + 8, 3, th - 16), accent, 1.5);
            self.overlay_dl.text(v2(r.min.x + 16, r.min.y + 11), p.text, title, title_style, tw - 32);
            if (desc.len > 0) {
                self.overlay_dl.text(v2(r.min.x + 16, r.min.y + 11 + tsz.y + 3), p.text_muted, desc, desc_style, tw - 32);
            }
            self.overlay_dl.alpha = prev_a;
        }
        self.toast_count = dst;
    }
};

/// Active global UI context (matches MoonWin's concise `mw.button(...)` API).
pub var ctx: ?*UiContext = null;

pub inline fn get() *UiContext {
    return ctx.?;
}
