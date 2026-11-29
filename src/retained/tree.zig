//! Retained widget tree core: generational NodeId pool, persistent per-key state,
//! BoxConstraints layout engine, Capture->Target->Bubble event bubbling,
//! FocusManager (Tab/Shift+Tab + FocusTrap), DragDropManager, overlay shielding,
//! retained text inputs, scrollbars, and chat primitives.
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const icons = @import("../icons.zig");
const widgets = @import("../widgets.zig");
const layout_mod = @import("layout.zig");
const style_mod = @import("style.zig");
const text_input = @import("text_input.zig");
const chat_mod = @import("chat.zig");
const workbench_mod = @import("../components/workbench.zig");

const Vec2 = math.Vec2;
const Rect = math.Rect;
const v2 = math.v2;
const Allocator = std.mem.Allocator;

pub const NodeId = packed struct(u64) {
    index: u32,
    gen: u32,

    pub const invalid: NodeId = .{ .index = std.math.maxInt(u32), .gen = 0 };

    pub fn isValid(self: NodeId) bool {
        return self.index != std.math.maxInt(u32);
    }

    pub fn eql(a: NodeId, b: NodeId) bool {
        return a.index == b.index and a.gen == b.gen;
    }
};

pub const ScrollMetrics = struct {
    y: f32 = 0,
    target: f32 = 0,
    max: f32 = 0,
    view_h: f32 = 0,
    content_h: f32 = 0,

    pub fn atBottom(self: ScrollMetrics) bool {
        return self.max - self.target <= 2.0;
    }

    pub fn nearTop(self: ScrollMetrics, px: f32) bool {
        return self.max > 0 and self.y <= px;
    }
};

pub const PersistentState = struct {
    scroll_x: f32 = 0,
    scroll_y: f32 = 0,
    scroll_target_y: f32 = 0,
    scroll_max_y: f32 = 0,
    view_h: f32 = 0,
    content_h: f32 = 0,
    stick_bottom: bool = false,
    pending_bottom: bool = false,
    keep_from_bottom: bool = false,
    from_bottom: f32 = 0,
    pending_scroll_y: ?f32 = null,
    scroll_initialized: bool = false,
    split_ratio: ?f32 = null,
    caret: usize = 0,
    anchor: usize = 0,
    edit_scroll: f32 = 0,
    text_hash: u64 = 0,
    popup_last_h: f32 = 0,
    rect: Rect = Rect.xywh(0, 0, 0, 0),
    /// Content size measured by the last paint of a `.host` node (-1: never).
    host_w: f32 = -1,
    host_h: f32 = -1,
    host_avail_w: f32 = 0,
};

/// How a `.host` node is sized along one axis.
pub const Extent = union(enum) {
    /// Take the space offered (the estimate when unbounded).
    fill,
    /// Follow the size the content had at the last paint.
    fit,
    px: f32,
};

pub const HostPaintFn = *const fn (*anyopaque, Rect) void;

/// A node that runs a drawing routine of the internal engine inside its rect.
pub const HostSpec = struct {
    ctx: *anyopaque,
    paint: HostPaintFn,
    width: Extent = .fill,
    height: Extent = .fit,
    /// Used until the content has been measured, and for unbounded `fill`.
    estimate: Vec2 = .{ .x = 200, .y = 32 },
    /// An open overlay (palette, menu): blocks everything else.
    modal: bool = false,
};

pub const PaneMask = packed struct { left: bool = false, right: bool = false, bottom: bool = false };
pub const ActivityHandler = *const fn (?*anyopaque, u32) void;
pub const TabHandler = *const fn (?*anyopaque, workbench_mod.TabAction) void;

pub const EventPhase = enum { capture, target, bubble };
pub const PointerKind = enum { move, down, up, dblclick, wheel };
pub const TextAlign = enum { start, center, end };

pub const PointerEvent = struct {
    kind: PointerKind,
    pos: Vec2,
    wheel_y: f32 = 0,
    button: u8 = 0,
    phase: EventPhase = .target,
    stop_propagation: bool = false,
};

pub const KeyEvent = struct {
    key: ui.Key,
    mods: ui.Modifiers,
    is_down: bool,
    phase: EventPhase = .target,
    stop_propagation: bool = false,
};

pub const CanvasState = struct {
    rect: Rect,
    hovered: bool,
    held: bool,
    clicked: bool,
    right_clicked: bool,
    double_clicked: bool,
    mouse_pos: Vec2,
};

pub const PointerHandler = *const fn (?*anyopaque, *PointerEvent) void;
pub const KeyHandler = *const fn (?*anyopaque, *KeyEvent) void;
pub const ClickHandler = *const fn (?*anyopaque) void;
pub const RightClickHandler = *const fn (?*anyopaque, Rect, Vec2) void;
pub const BoolHandler = *const fn (?*anyopaque, bool) void;
pub const FloatHandler = *const fn (?*anyopaque, f32) void;
pub const IntHandler = *const fn (?*anyopaque, i32) void;
pub const IndexHandler = *const fn (?*anyopaque, usize) void;
pub const DropHandler = *const fn (?*anyopaque, []const u8, u64) void;
pub const ImRegionFn = *const fn (?*anyopaque, Rect) void;
pub const VirtualItemFn = *const fn (?*anyopaque, usize, Rect) void;
pub const CanvasDrawFn = *const fn (?*anyopaque, *ui.DrawList, CanvasState) void;

pub const NodeKind = enum {
    root,
    column,
    row,
    expanded,
    spacer,
    wrap,
    stack,
    positioned,
    padding,
    align_box,
    sized_box,
    container,
    card,
    split,
    scroll,
    virtual_list,
    text,
    icon,
    button,
    icon_button,
    clickable,
    canvas,
    toggle,
    checkbox,
    slider,
    slider_int,
    segmented,
    text_field,
    text_area,
    badge,
    progress,
    spinner,
    avatar,
    image_box,
    qr_code,
    divider,
    divider_text,
    dialog,
    popover,
    menu_label,
    menu_item,
    menu_separator,
    overlay_layer,
    conv_row,
    msg_bubble,
    time_divider,
    sys_notice,
    im_region,
    drag_source,
    drop_target,
    style_scope,
    host,
    grid,
    workbench,
    tab_strip,
};

pub const NodePayload = union(NodeKind) {
    root: void,
    column: struct {
        gap: f32 = 8,
        main_align: layout_mod.MainAxisAlignment = .start,
        cross_align: layout_mod.CrossAxisAlignment = .stretch,
    },
    row: struct {
        gap: f32 = 8,
        main_align: layout_mod.MainAxisAlignment = .start,
        cross_align: layout_mod.CrossAxisAlignment = .center,
    },
    expanded: struct { flex: f32 = 1 },
    spacer: struct { flex: f32 = 1 },
    wrap: struct { spacing: f32 = 8, run_spacing: f32 = 8 },
    stack: void,
    positioned: struct { left: ?f32 = null, top: ?f32 = null, right: ?f32 = null, bottom: ?f32 = null, width: ?f32 = null, height: ?f32 = null },
    padding: struct { insets: layout_mod.EdgeInsets },
    align_box: struct { alignment: layout_mod.Alignment },
    sized_box: struct { width: ?f32 = null, height: ?f32 = null, max_width: ?f32 = null },
    container: struct {
        bg: ?Color = null,
        border: ?Color = null,
        rounding: f32 = 8,
        padding: layout_mod.EdgeInsets = .{},
        width: ?f32 = null,
        height: ?f32 = null,
        /// Draws a 1px separator along the right edge (sidebars).
        border_right: bool = false,
    },
    card: struct {
        ctx: ?*anyopaque = null,
        on_click: ?ClickHandler = null,
        padding: f32 = 16,
        elevated: bool = true,
        border: bool = true,
        background: ?Color = null,
        width: ?f32 = null,
    },
    split: struct {
        axis: layout_mod.Axis = .horizontal,
        ratio_ptr: ?*f32 = null,
        initial_ratio: f32 = 0.28,
        min_first: f32 = 120,
        min_second: f32 = 120,
        thickness: f32 = 6,
    },
    scroll: struct {
        padding: f32 = 0,
        horizontal: bool = false,
        stick_to_bottom: bool = false,
        start_at_bottom: bool = false,
        scrollbar: bool = true,
        near_top_threshold: f32 = 60,
        ctx: ?*anyopaque = null,
        on_near_top: ?ClickHandler = null,
    },
    virtual_list: struct {
        count: usize,
        item_height: f32,
        ctx: ?*anyopaque = null,
        render_item: VirtualItemFn,
    },
    text: struct {
        str: []const u8,
        size: f32 = 14,
        weight: ui.TextWeight = .regular,
        color: ?Color = null,
        muted: bool = false,
        wrap: bool = false,
        mono: bool = false,
        clip_ellipsis: bool = false,
        align_h: TextAlign = .start,
    },
    icon: struct { ic: icons.Icon, size: f32 = 18, color: ?Color = null, stroke: f32 = 1.8 },
    button: struct {
        label: []const u8,
        variant: widgets.Variant = .secondary,
        size: widgets.ControlSize = .md,
        ic: ?icons.Icon = null,
        ic_right: ?icons.Icon = null,
        width: ?f32 = null,
        fill_width: bool = false,
        disabled: bool = false,
        loading: bool = false,
        tooltip: ?[]const u8 = null,
        ctx: ?*anyopaque = null,
        on_click: ?ClickHandler = null,
    },
    icon_button: struct {
        ic: icons.Icon,
        variant: widgets.Variant = .ghost,
        size: widgets.ControlSize = .md,
        active: bool = false,
        disabled: bool = false,
        tooltip: ?[]const u8 = null,
        ctx: ?*anyopaque = null,
        on_click: ?ClickHandler = null,
    },
    clickable: struct {
        bg: ?Color = null,
        hover_bg: ?Color = null,
        active_bg: ?Color = null,
        border: ?Color = null,
        rounding: f32 = 8,
        padding: layout_mod.EdgeInsets = .{},
        disabled: bool = false,
        selected: bool = false,
        cursor: ui.CursorKind = .hand,
        tooltip: ?[]const u8 = null,
        ctx: ?*anyopaque = null,
        on_click: ?ClickHandler = null,
        on_right_click: ?RightClickHandler = null,
        on_double_click: ?ClickHandler = null,
    },
    canvas: struct {
        width: ?f32 = null,
        height: ?f32 = null,
        interactive: bool = true,
        disabled: bool = false,
        cursor: ui.CursorKind = .hand,
        tooltip: ?[]const u8 = null,
        ctx: ?*anyopaque = null,
        draw_fn: CanvasDrawFn,
        on_click: ?ClickHandler = null,
        on_right_click: ?RightClickHandler = null,
        on_double_click: ?ClickHandler = null,
    },
    toggle: struct {
        label: []const u8,
        value: bool = false,
        value_ptr: ?*bool = null,
        disabled: bool = false,
        ctx: ?*anyopaque = null,
        on_change: ?BoolHandler = null,
    },
    checkbox: struct {
        label: []const u8,
        value: bool = false,
        value_ptr: ?*bool = null,
        disabled: bool = false,
        ctx: ?*anyopaque = null,
        on_change: ?BoolHandler = null,
    },
    slider: struct {
        label: []const u8,
        value: f32 = 0,
        value_ptr: ?*f32 = null,
        min: f32,
        max: f32,
        step: f32 = 0,
        disabled: bool = false,
        width: ?f32 = null,
        ctx: ?*anyopaque = null,
        on_change: ?FloatHandler = null,
    },
    slider_int: struct {
        value: i32,
        min: i32,
        max: i32,
        step: i32 = 1,
        disabled: bool = false,
        width: ?f32 = null,
        ctx: ?*anyopaque = null,
        on_change: ?IntHandler = null,
    },
    segmented: struct {
        items: []const []const u8,
        index: usize,
        size: widgets.ControlSize = .md,
        width: ?f32 = null,
        ctx: ?*anyopaque = null,
        on_change: ?IndexHandler = null,
    },
    text_field: text_input.FieldSpec,
    text_area: text_input.AreaSpec,
    badge: struct {
        label: []const u8,
        tone: ui.Tone = .neutral,
        solid: bool = false,
        dot: bool = false,
    },
    progress: struct { value: f32, height: f32 = 6, width: ?f32 = null, tone: ui.Tone = .accent },
    spinner: struct { size: f32 = 20, tone: ui.Tone = .accent },
    avatar: chat_mod.AvatarSpec,
    image_box: struct {
        image_id: u32,
        width: f32,
        height: f32,
        rounding: f32 = 6,
        alpha: f32 = 1.0,
    },
    qr_code: chat_mod.QrSpec,
    divider: void,
    divider_text: struct { str: []const u8 },
    dialog: struct {
        title: []const u8,
        description: ?[]const u8 = null,
        width: f32 = 420,
        max_height: ?f32 = null,
        close_on_scrim: bool = true,
        ctx: ?*anyopaque = null,
        on_close: ?ClickHandler = null,
    },
    popover: struct {
        anchor: Rect,
        width: ?f32 = null,
        padding: f32 = 6,
        flip_above: bool = true,
        ctx: ?*anyopaque = null,
        on_close: ?ClickHandler = null,
    },
    menu_label: struct { title: []const u8 },
    menu_item: struct {
        label: []const u8,
        ic: ?icons.Icon = null,
        shortcut: ?[]const u8 = null,
        danger: bool = false,
        disabled: bool = false,
        ctx: ?*anyopaque = null,
        on_click: ?ClickHandler = null,
    },
    menu_separator: void,
    overlay_layer: struct {
        modal: bool = false,
        block_underneath: bool = true,
        ctx: ?*anyopaque = null,
        on_escape: ?ClickHandler = null,
        on_backdrop_click: ?ClickHandler = null,
    },
    conv_row: chat_mod.ConvRowSpec,
    msg_bubble: chat_mod.MsgBubbleSpec,
    time_divider: struct { str: []const u8 },
    sys_notice: struct {
        str: []const u8,
        ctx: ?*anyopaque = null,
        on_right_click: ?RightClickHandler = null,
    },
    im_region: struct { ctx: ?*anyopaque = null, draw_fn: ImRegionFn },
    drag_source: struct { tag: []const u8, payload_id: u64, label: []const u8 },
    drop_target: struct {
        accept_tag: []const u8,
        ctx: ?*anyopaque = null,
        on_drop: ?DropHandler = null,
    },
    style_scope: struct { override: style_mod.StyleOverride },
    host: HostSpec,
    grid: struct { columns: u32 = 2, gap: f32 = 16, run_gap: f32 = 16 },
    workbench: struct {
        state: *workbench_mod.WorkbenchState,
        activities: []const workbench_mod.ActivityItem,
        /// Which side panes have a child node (children: center, left, right, bottom).
        panes: PaneMask = .{},
        ctx: ?*anyopaque = null,
        on_activity: ?ActivityHandler = null,
    },
    tab_strip: struct {
        tabs: *workbench_mod.TabWorkspace,
        height: f32 = 34,
        show_new_button: bool = false,
        ctx: ?*anyopaque = null,
        on_action: ?TabHandler = null,
    },
};

pub const RetainedNode = struct {
    id: NodeId = NodeId.invalid,
    key: u64 = 0,
    alive: bool = false,
    payload: NodePayload = .root,
    parent: NodeId = NodeId.invalid,
    first_child: NodeId = NodeId.invalid,
    last_child: NodeId = NodeId.invalid,
    next_sibling: NodeId = NodeId.invalid,
    rect: Rect = Rect.xywh(0, 0, 0, 0),
    content_size: Vec2 = v2(0, 0),
    dirty_layout: bool = true,
    dirty_paint: bool = true,
    focusable: bool = false,
    z_index: i16 = 0,
    on_pointer: ?PointerHandler = null,
    on_key: ?KeyHandler = null,
    handler_ctx: ?*anyopaque = null,
};

pub const FocusManager = struct {
    focused_key: u64 = 0,
    trap_root: ?NodeId = null,
    order: std.ArrayList(NodeId) = .empty,

    pub fn deinit(self: *FocusManager, gpa: Allocator) void {
        self.order.deinit(gpa);
    }

    pub fn collect(self: *FocusManager, tree: *RetainedTree, start: NodeId) void {
        self.order.clearRetainingCapacity();
        self.collectRec(tree, start);
    }

    fn collectRec(self: *FocusManager, tree: *RetainedTree, nid: NodeId) void {
        const node = tree.get(nid) orelse return;
        if (node.focusable) {
            self.order.append(tree.allocator, nid) catch {};
        }
        var c = node.first_child;
        while (c.isValid()) {
            self.collectRec(tree, c);
            const cn = tree.get(c) orelse break;
            c = cn.next_sibling;
        }
    }

    pub fn step(self: *FocusManager, tree: *RetainedTree, reverse: bool) void {
        if (self.order.items.len == 0) return;
        var cur_idx: ?usize = null;
        for (self.order.items, 0..) |nid, i| {
            if (tree.get(nid)) |n| {
                if (n.key == self.focused_key) {
                    cur_idx = i;
                    break;
                }
            }
        }
        const next_idx: usize = if (cur_idx) |ci|
            (if (reverse) (if (ci == 0) self.order.items.len - 1 else ci - 1) else (ci + 1) % self.order.items.len)
        else
            (if (reverse) self.order.items.len - 1 else 0);

        if (tree.get(self.order.items[next_idx])) |target| {
            self.focused_key = target.key;
            tree.dirty.mark();
        }
    }
};

pub const DragDropManager = struct {
    active: bool = false,
    pending: bool = false,
    tag_buf: [64]u8 = undefined,
    tag_len: usize = 0,
    label_buf: [96]u8 = undefined,
    label_len: usize = 0,
    payload_id: u64 = 0,
    start_pos: Vec2 = v2(0, 0),
    cur_pos: Vec2 = v2(0, 0),

    pub fn tag(self: *const DragDropManager) []const u8 {
        return self.tag_buf[0..self.tag_len];
    }

    pub fn label(self: *const DragDropManager) []const u8 {
        return self.label_buf[0..self.label_len];
    }

    pub fn beginCandidate(self: *DragDropManager, drag_tag: []const u8, payload_id: u64, lbl: []const u8, pos: Vec2) void {
        self.pending = true;
        self.active = false;
        self.payload_id = payload_id;
        self.start_pos = pos;
        self.cur_pos = pos;
        self.tag_len = @min(drag_tag.len, self.tag_buf.len);
        @memcpy(self.tag_buf[0..self.tag_len], drag_tag[0..self.tag_len]);
        self.label_len = @min(lbl.len, self.label_buf.len);
        @memcpy(self.label_buf[0..self.label_len], lbl[0..self.label_len]);
    }

    pub fn update(self: *DragDropManager, pos: Vec2, down: bool) bool {
        self.cur_pos = pos;
        if (!down) {
            const was_active = self.active;
            self.pending = false;
            self.active = false;
            return was_active;
        }
        if (self.pending and !self.active) {
            const dx = pos.x - self.start_pos.x;
            const dy = pos.y - self.start_pos.y;
            if (dx * dx + dy * dy > 25.0) {
                self.active = true;
            }
        }
        return false;
    }
};

pub const RetainedTree = struct {
    allocator: Allocator,
    arena: std.heap.ArenaAllocator,
    nodes: std.ArrayList(RetainedNode) = .empty,
    free_list: std.ArrayList(u32) = .empty,
    /// Boxed so `stateOf` pointers survive inserts made while a parent node
    /// is still being laid out or painted.
    states: std.AutoHashMap(u64, *PersistentState),
    root_id: NodeId = NodeId.invalid,
    dirty: @import("signal.zig").DirtyFlag = .{},
    focus: FocusManager = .{},
    drag: DragDropManager = .{},
    style_stack: style_mod.StyleStack = .{},
    active_key: u64 = 0,
    hot_key: u64 = 0,
    dropped_this_frame: bool = false,
    inspector_hovered_key: u64 = 0,
    has_modal_overlay: bool = false,
    shield_rects: [8]Rect = undefined,
    shield_count: usize = 0,
    paint_clip: ?Rect = null,

    pub fn init(gpa: Allocator) RetainedTree {
        return .{
            .allocator = gpa,
            .arena = std.heap.ArenaAllocator.init(gpa),
            .states = std.AutoHashMap(u64, *PersistentState).init(gpa),
        };
    }

    pub fn deinit(self: *RetainedTree) void {
        self.focus.deinit(self.allocator);
        var states = self.states.valueIterator();
        while (states.next()) |st| self.allocator.destroy(st.*);
        self.states.deinit();
        self.nodes.deinit(self.allocator);
        self.free_list.deinit(self.allocator);
        self.arena.deinit();
    }

    pub fn clearNodes(self: *RetainedTree) void {
        for (self.nodes.items, 0..) |*n, idx| {
            if (n.alive) {
                n.alive = false;
                n.id.gen +%= 1;
                self.free_list.append(self.allocator, @intCast(idx)) catch {};
            }
        }
        self.root_id = NodeId.invalid;
        _ = self.arena.reset(.retain_capacity);
    }

    pub fn get(self: *const RetainedTree, id: NodeId) ?*const RetainedNode {
        if (!id.isValid() or id.index >= self.nodes.items.len) return null;
        const n = &self.nodes.items[id.index];
        if (!n.alive or n.id.gen != id.gen) return null;
        return n;
    }

    pub fn getMut(self: *RetainedTree, id: NodeId) ?*RetainedNode {
        if (!id.isValid() or id.index >= self.nodes.items.len) return null;
        const n = &self.nodes.items[id.index];
        if (!n.alive or n.id.gen != id.gen) return null;
        return n;
    }

    pub fn stateOf(self: *RetainedTree, key: u64) *PersistentState {
        const gop = self.states.getOrPut(key) catch unreachable;
        if (!gop.found_existing) {
            const st = self.allocator.create(PersistentState) catch unreachable;
            st.* = .{};
            gop.value_ptr.* = st;
        }
        return gop.value_ptr.*;
    }

    pub fn stateOfConst(self: *const RetainedTree, key: u64) ?*const PersistentState {
        return self.states.get(key);
    }

    pub fn allocNode(self: *RetainedTree, key: u64, payload: NodePayload) !NodeId {
        if (self.free_list.items.len > 0) {
            const idx = self.free_list.pop().?;
            const next_gen = self.nodes.items[idx].id.gen +% 1;
            const nid: NodeId = .{ .index = idx, .gen = if (next_gen == 0) 1 else next_gen };
            self.nodes.items[idx] = .{ .id = nid, .key = key, .alive = true, .payload = payload };
            return nid;
        }
        const idx: u32 = @intCast(self.nodes.items.len);
        const nid: NodeId = .{ .index = idx, .gen = 1 };
        try self.nodes.append(self.allocator, .{ .id = nid, .key = key, .alive = true, .payload = payload });
        return nid;
    }

    pub fn appendChild(self: *RetainedTree, parent_id: NodeId, child_id: NodeId) void {
        const p = self.getMut(parent_id) orelse return;
        const c = self.getMut(child_id) orelse return;
        c.parent = parent_id;
        c.next_sibling = NodeId.invalid;
        if (!p.first_child.isValid()) {
            p.first_child = child_id;
            p.last_child = child_id;
        } else {
            if (self.getMut(p.last_child)) |last| last.next_sibling = child_id;
            p.last_child = child_id;
        }
    }

    pub fn markDirty(self: *RetainedTree, id: NodeId) void {
        var cur = id;
        while (cur.isValid()) {
            const n = self.getMut(cur) orelse break;
            n.dirty_layout = true;
            n.dirty_paint = true;
            cur = n.parent;
        }
        self.dirty.mark();
    }

    fn countChildren(self: *const RetainedTree, first_child: NodeId) usize {
        var n: usize = 0;
        var c = first_child;
        while (c.isValid()) {
            n += 1;
            const cn = self.getConst(c) orelse break;
            c = cn.next_sibling;
        }
        return n;
    }

    pub fn hitTest(self: *const RetainedTree, nid: NodeId, pos: Vec2) ?NodeId {
        const node = self.getConst(nid) orelse return null;
        if (!node.rect.contains(pos)) return null;

        const count = self.countChildren(node.first_child);
        if (count > 0) {
            const a = @constCast(&self.arena).allocator();
            const kids = a.alloc(NodeId, count) catch return nid;
            var i: usize = 0;
            var c = node.first_child;
            while (c.isValid() and i < count) : (i += 1) {
                kids[i] = c;
                const cn = self.getConst(c) orelse break;
                c = cn.next_sibling;
            }
            var j = i;
            while (j > 0) {
                j -= 1;
                if (self.hitTest(kids[j], pos)) |hit| return hit;
            }
        }
        return nid;
    }

    fn getConst(self: *const RetainedTree, id: NodeId) ?*const RetainedNode {
        if (!id.isValid() or id.index >= self.nodes.items.len) return null;
        const n = &self.nodes.items[id.index];
        if (!n.alive or n.id.gen != id.gen) return null;
        return n;
    }

    pub fn dispatchPointer(self: *RetainedTree, target_id: NodeId, ev: *PointerEvent) void {
        var chain: [64]NodeId = undefined;
        var len: usize = 0;
        var cur = target_id;
        while (cur.isValid() and len < chain.len) {
            chain[len] = cur;
            len += 1;
            const n = self.getConst(cur) orelse break;
            cur = n.parent;
        }
        if (len == 0) return;

        ev.phase = .capture;
        var i: usize = len;
        while (i > 1) {
            i -= 1;
            if (self.getConst(chain[i])) |n| {
                if (n.on_pointer) |h| h(n.handler_ctx, ev);
                if (ev.stop_propagation) return;
            }
        }
        ev.phase = .target;
        if (self.getConst(chain[0])) |n| {
            if (n.on_pointer) |h| h(n.handler_ctx, ev);
            if (ev.stop_propagation) return;
        }
        ev.phase = .bubble;
        for (chain[1..len]) |nid| {
            if (self.getConst(nid)) |n| {
                if (n.on_pointer) |h| h(n.handler_ctx, ev);
                if (ev.stop_propagation) return;
            }
        }
    }

    pub fn dispatchKey(self: *RetainedTree, target_id: NodeId, ev: *KeyEvent) void {
        var chain: [64]NodeId = undefined;
        var len: usize = 0;
        var cur = target_id;
        while (cur.isValid() and len < chain.len) {
            chain[len] = cur;
            len += 1;
            const n = self.getConst(cur) orelse break;
            cur = n.parent;
        }
        if (len == 0) return;

        ev.phase = .capture;
        var i: usize = len;
        while (i > 1) {
            i -= 1;
            if (self.getConst(chain[i])) |n| {
                if (n.on_key) |h| h(n.handler_ctx, ev);
                if (ev.stop_propagation) return;
            }
        }
        ev.phase = .target;
        if (self.getConst(chain[0])) |n| {
            if (n.on_key) |h| h(n.handler_ctx, ev);
            if (ev.stop_propagation) return;
        }
        ev.phase = .bubble;
        for (chain[1..len]) |nid| {
            if (self.getConst(nid)) |n| {
                if (n.on_key) |h| h(n.handler_ctx, ev);
                if (ev.stop_propagation) return;
            }
        }
    }

    pub fn nodeCount(self: *const RetainedTree) usize {
        var n: usize = 0;
        for (self.nodes.items) |nd| if (nd.alive) {
            n += 1;
        };
        return n;
    }

    fn findNodeByKey(self: *const RetainedTree, key: u64) ?NodeId {
        if (key == 0) return null;
        for (self.nodes.items) |nd| {
            if (nd.alive and nd.key == key) return nd.id;
        }
        return null;
    }

    fn collectOverlays(self: *RetainedTree, nid: NodeId) void {
        const node = self.getConst(nid) orelse return;
        switch (node.payload) {
            .dialog => self.has_modal_overlay = true,
            .host => |h| if (h.modal) {
                self.has_modal_overlay = true;
            },
            .popover => {
                if (self.shield_count < self.shield_rects.len) {
                    self.shield_rects[self.shield_count] = node.rect;
                    self.shield_count += 1;
                }
            },
            .overlay_layer => |ol| {
                if (ol.modal) {
                    self.has_modal_overlay = true;
                } else if (ol.block_underneath) {
                    var c = node.first_child;
                    while (c.isValid()) {
                        const cn = self.getConst(c) orelse break;
                        if (self.shield_count < self.shield_rects.len) {
                            self.shield_rects[self.shield_count] = cn.rect;
                            self.shield_count += 1;
                        }
                        c = cn.next_sibling;
                    }
                }
            },
            else => {},
        }
        var c = node.first_child;
        while (c.isValid()) {
            self.collectOverlays(c);
            const cn = self.getConst(c) orelse break;
            c = cn.next_sibling;
        }
    }

    pub fn isInputBlocked(self: *const RetainedTree, in_overlay: bool, u: *const ui.UiContext) bool {
        if (in_overlay) return false;
        if (self.has_modal_overlay) return true;
        for (self.shield_rects[0..self.shield_count]) |sr| {
            if (sr.contains(u.input.mouse_pos)) return true;
        }
        // A drop-down opened by a hosted control covers the nodes under it.
        return u.open_popup_id != 0 and u.popup_rect.contains(u.input.mouse_pos);
    }

    const HostMask = struct { pointer: bool, keyboard: bool };

    fn hostMask(self: *const RetainedTree, r: Rect, modal: bool, in_overlay: bool, u: *const ui.UiContext) HostMask {
        if (modal or in_overlay) return .{ .pointer = false, .keyboard = false };
        const mouse = u.input.mouse_pos;
        var pointer = self.has_modal_overlay;
        for (self.shield_rects[0..self.shield_count]) |sr| {
            if (sr.contains(mouse)) pointer = true;
        }
        const own_popup = u.open_popup_id != 0 and r.contains(u.popup_anchor.center()) and u.popup_rect.contains(mouse);
        // Only over a scrolled-away part: elsewhere a drag must keep its input.
        if (self.paint_clip) |clip| {
            if (r.contains(mouse) and !clip.contains(mouse) and !own_popup) pointer = true;
        }
        return .{ .pointer = pointer, .keyboard = self.has_modal_overlay };
    }

    /// Hides input from a hosted routine; assign the result back afterwards.
    fn maskInput(u: *ui.UiContext, mask: HostMask) ui.InputState {
        const saved = u.input;
        const in = &u.input;
        if (mask.pointer) {
            in.mouse_pos = v2(-1e6, -1e6);
            in.mouse_delta = v2(0, 0);
            in.mouse_down = false;
            in.mouse_pressed = false;
            in.mouse_released = false;
            in.mouse_middle_down = false;
            in.mouse_middle_pressed = false;
            in.mouse_middle_released = false;
            in.mouse_right_down = false;
            in.mouse_right_pressed = false;
            in.mouse_right_released = false;
            in.mouse_double_clicked = false;
            in.mouse_wheel = 0;
            in.mouse_wheel_x = 0;
        }
        if (mask.keyboard) {
            in.typed_len = 0;
            @memset(&in.keys_pressed, false);
            in.key_left = false;
            in.key_right = false;
            in.key_up = false;
            in.key_down = false;
            in.key_backspace = false;
            in.key_delete = false;
            in.key_enter = false;
            in.key_escape = false;
            in.key_home = false;
            in.key_end = false;
            in.key_tab = false;
            in.shortcut_copy = false;
            in.shortcut_cut = false;
            in.shortcut_paste = false;
            in.shortcut_select_all = false;
        }
        return saved;
    }

    fn paintHost(self: *RetainedTree, key: u64, r: Rect, h: HostSpec, in_overlay: bool, u: *ui.UiContext) void {
        const st = self.stateOf(key);
        const mask = self.hostMask(r, h.modal, in_overlay, u);
        const saved_input = maskInput(u, mask);
        const saved_modal = u.modal_active;
        const saved_overlay = u.using_overlay;
        const saved_hot = u.hot_id;
        u.hot_id = 0;

        const avail_w = if (h.width == .fit) @max(r.w(), st.host_avail_w) else r.w();
        const id_depth = u.id_depth;
        const box_depth = u.box_depth;
        u.pushIdInt(@truncate(key));
        u.pushBox(.{
            .origin_x = r.min.x,
            .origin_y = r.min.y,
            .avail_w = avail_w,
            .cursor_x = r.min.x,
            .cursor_y = r.min.y,
            .max_x = r.min.x,
            .max_y = r.min.y,
            .spacing_x = 8,
            .spacing_y = 6,
        });
        h.paint(h.ctx, r);
        const box = u.box().*;
        u.box_depth = box_depth;
        u.id_depth = id_depth;

        const hovered = u.hot_id != 0;
        if (!hovered) u.hot_id = saved_hot;
        u.using_overlay = saved_overlay;
        u.modal_active = saved_modal or h.modal;
        if (mask.pointer or mask.keyboard) u.input = saved_input;

        // The pressed control now owns focus, not a retained node.
        if (hovered and u.input.mouse_pressed) {
            self.hot_key = key;
            self.focus.focused_key = 0;
        }
        if (h.modal) self.focus.focused_key = 0;

        const used_w = @max(box.max_x - r.min.x, 0);
        const used_h = @max(box.max_y - r.min.y, 0);
        if (h.width == .fit and @abs(used_w - st.host_w) > 0.5) {
            st.host_w = used_w;
            u.anim.markActive();
        }
        if (h.height == .fit and @abs(used_h - st.host_h) > 0.5) {
            st.host_h = used_h;
            u.anim.markActive();
        }
    }

    pub fn layoutAndPaint(self: *RetainedTree, viewport_rect: Rect) void {
        const u = ui.get();
        if (!self.root_id.isValid()) return;

        self.hot_key = 0;
        self.has_modal_overlay = false;
        self.shield_count = 0;
        self.paint_clip = null;
        self.dropped_this_frame = self.drag.update(u.input.mouse_pos, u.input.mouse_down);
        // Callbacks run while painting, after the tree was built: input needs one
        // more frame so the next build shows the new state.
        const had_input = u.input.mouse_pressed or u.input.mouse_released or u.input.mouse_right_pressed or
            u.input.mouse_wheel != 0 or u.input.typed_len > 0 or u.input.key_enter or u.input.key_backspace or
            u.input.key_delete or u.input.key_escape or std.mem.indexOfScalar(bool, &u.input.keys_pressed, true) != null;
        if (had_input) u.anim.markActive();

        // 1. Measure & Layout Pass
        const root_cs = layout_mod.BoxConstraints.tight(viewport_rect.w(), viewport_rect.h());
        _ = self.measureNode(self.root_id, root_cs, u);
        self.positionNode(self.root_id, viewport_rect);

        // 2. Collect active overlays (modals & shield rects) before hit testing / painting
        self.collectOverlays(self.root_id);

        // 3. Focus ring collection & Tab handling
        const focus_start = self.focus.trap_root orelse self.root_id;
        self.focus.collect(self, focus_start);
        if (u.input.key_tab and u.focused_id == 0) {
            self.focus.step(self, u.input.shift_down);
        }

        // 4. Pointer bubbling dispatch
        if (u.input.mouse_pressed or u.input.mouse_released or u.input.mouse_double_clicked or u.input.mouse_wheel != 0) {
            if (self.hitTest(self.root_id, u.input.mouse_pos)) |hit_id| {
                var pev: PointerEvent = .{
                    .kind = if (u.input.mouse_double_clicked) .dblclick else if (u.input.mouse_pressed) .down else if (u.input.mouse_released) .up else .wheel,
                    .pos = u.input.mouse_pos,
                    .wheel_y = u.input.mouse_wheel,
                };
                self.dispatchPointer(hit_id, &pev);
            }
        }

        // 5. Key event bubbling dispatch
        const key_target = self.findNodeByKey(self.focus.focused_key) orelse self.root_id;
        const mods: ui.Modifiers = .{
            .ctrl = u.input.ctrl_down,
            .shift = u.input.shift_down,
            .alt = u.input.alt_down,
            .super = u.input.super_down,
        };
        for (u.input.keys_pressed, 0..) |pressed, idx| {
            if (pressed and idx != 0) {
                var kev: KeyEvent = .{
                    .key = @enumFromInt(idx),
                    .mods = mods,
                    .is_down = true,
                };
                self.dispatchKey(key_target, &kev);
            }
        }

        // 6. Paint Pass
        self.paintNode(self.root_id, u, false);
        // Released after painting: `nodeHit` needs `active_key` to see the click.
        if (!u.input.mouse_down) self.active_key = 0;

        // Clear text focus when clicking empty space outside overlays
        if (u.input.mouse_pressed and self.hot_key == 0 and !self.has_modal_overlay) {
            self.focus.focused_key = 0;
        }

        // 7. Drag Ghost Overlay
        if (self.drag.active) {
            const p = &u.theme.palette;
            const g_r = Rect.xywh(self.drag.cur_pos.x + 12, self.drag.cur_pos.y + 12, 160, 32);
            u.overlay_dl.shadow(g_r, 6, p.shadow.fade(0.7), 10, 3);
            u.overlay_dl.rectFilled(g_r, p.surface_raised.withAlpha(0.92), 6);
            u.overlay_dl.rectStroke(g_r, p.accent, 6, 1.5);
            u.overlay_dl.text(v2(g_r.min.x + 10, g_r.min.y + 8), p.text, self.drag.label(), .{ .size = 13, .weight = .medium }, 140);
        }
    }

    fn measureNode(self: *RetainedTree, nid: NodeId, cs: layout_mod.BoxConstraints, u: *ui.UiContext) Vec2 {
        const node = self.getMut(nid) orelse return v2(0, 0);
        const sz: Vec2 = switch (node.payload) {
            .root, .stack => blk: {
                var max_sz = cs.biggest();
                var c = node.first_child;
                while (c.isValid()) {
                    const cs_child = layout_mod.BoxConstraints.loose(max_sz.x, max_sz.y);
                    const csz = self.measureNode(c, cs_child, u);
                    max_sz.x = @max(max_sz.x, csz.x);
                    max_sz.y = @max(max_sz.y, csz.y);
                    const cn = self.getConst(c) orelse break;
                    c = cn.next_sibling;
                }
                break :blk cs.constrain(max_sz);
            },
            .column => |col| self.measureFlex(nid, .vertical, col.gap, col.main_align, col.cross_align, cs, u),
            .row => |row| self.measureFlex(nid, .horizontal, row.gap, row.main_align, row.cross_align, cs, u),
            .expanded => blk: {
                const c = node.first_child;
                if (c.isValid()) {
                    const csz = self.measureNode(c, cs, u);
                    break :blk cs.constrain(csz);
                }
                break :blk cs.constrain(v2(0, 0));
            },
            // The child gets loose constraints, otherwise there is nothing to align.
            .align_box => blk: {
                const c = node.first_child;
                if (c.isValid()) {
                    const csz = self.measureNode(c, layout_mod.BoxConstraints.loose(cs.max_w, cs.max_h), u);
                    break :blk cs.constrain(csz);
                }
                break :blk cs.constrain(v2(0, 0));
            },
            .spacer => cs.constrain(v2(0, 0)),
            .padding => |pad| blk: {
                const inner_cs = cs.deflate(pad.insets);
                const csz = if (node.first_child.isValid()) self.measureNode(node.first_child, inner_cs, u) else v2(0, 0);
                break :blk cs.constrain(v2(csz.x + pad.insets.horizontal(), csz.y + pad.insets.vertical()));
            },
            .sized_box => |sb| blk: {
                const eff_max_w = if (sb.max_width) |mw| @min(cs.max_w, mw) else cs.max_w;
                const w_cap = sb.width orelse eff_max_w;
                const h_cap = sb.height orelse cs.max_h;
                const tight_cs: layout_mod.BoxConstraints = .{
                    .min_w = sb.width orelse @min(cs.min_w, w_cap),
                    .max_w = w_cap,
                    .min_h = sb.height orelse @min(cs.min_h, h_cap),
                    .max_h = h_cap,
                };
                const csz = if (node.first_child.isValid()) self.measureNode(node.first_child, tight_cs, u) else v2(sb.width orelse 0, sb.height orelse 0);
                const raw_w = sb.width orelse (if (sb.max_width) |mw| @min(csz.x, mw) else csz.x);
                break :blk cs.constrain(v2(raw_w, sb.height orelse csz.y));
            },
            .container => |ct| blk: {
                const max_w = ct.width orelse cs.max_w;
                const max_h = ct.height orelse cs.max_h;
                const inner_cs = (layout_mod.BoxConstraints{
                    .min_w = ct.width orelse cs.min_w,
                    .max_w = max_w,
                    .min_h = ct.height orelse cs.min_h,
                    .max_h = max_h,
                }).deflate(ct.padding);
                const csz = if (node.first_child.isValid()) self.measureNode(node.first_child, inner_cs, u) else v2(0, 0);
                break :blk cs.constrain(v2(
                    ct.width orelse (csz.x + ct.padding.horizontal()),
                    ct.height orelse (csz.y + ct.padding.vertical()),
                ));
            },
            .card => |cd| blk: {
                const ins = layout_mod.EdgeInsets.all(cd.padding);
                const card_cs: layout_mod.BoxConstraints = .{
                    .min_w = cd.width orelse cs.min_w,
                    .max_w = cd.width orelse cs.max_w,
                    .min_h = cs.min_h,
                    .max_h = cs.max_h,
                };
                const inner_cs = card_cs.deflate(ins);
                const csz = if (node.first_child.isValid()) self.measureNode(node.first_child, inner_cs, u) else v2(0, 0);
                break :blk cs.constrain(v2(cd.width orelse (csz.x + ins.horizontal()), csz.y + ins.vertical()));
            },
            .clickable => |cl| blk: {
                const inner_cs = cs.deflate(cl.padding);
                const csz = if (node.first_child.isValid()) self.measureNode(node.first_child, inner_cs, u) else v2(0, 0);
                break :blk cs.constrain(v2(csz.x + cl.padding.horizontal(), csz.y + cl.padding.vertical()));
            },
            .canvas => |cv| blk: {
                const w = cv.width orelse (if (cs.hasBoundedW()) cs.max_w else 120);
                const h = cv.height orelse (if (cs.hasBoundedH()) cs.max_h else 40);
                break :blk cs.constrain(v2(w, h));
            },
            .wrap => |wr| blk: {
                const count = self.countChildren(node.first_child);
                if (count == 0) break :blk cs.constrain(v2(0, 0));
                const a = self.arena.allocator();
                const sizes = a.alloc(Vec2, count) catch break :blk cs.constrain(v2(0, 0));
                const positions = a.alloc(Vec2, count) catch break :blk cs.constrain(v2(0, 0));
                const max_w = if (cs.hasBoundedW()) cs.max_w else 600;
                var i: usize = 0;
                var c = node.first_child;
                while (c.isValid() and i < count) : (i += 1) {
                    sizes[i] = self.measureNode(c, layout_mod.BoxConstraints.loose(max_w, cs.max_h), u);
                    const cn = self.getConst(c) orelse break;
                    c = cn.next_sibling;
                }
                const total = layout_mod.solveWrap(max_w, wr.spacing, wr.run_spacing, sizes[0..i], positions[0..i]);
                break :blk cs.constrain(total);
            },
            .split, .scroll, .virtual_list, .im_region, .dialog, .overlay_layer, .workbench, .tab_strip => cs.biggest(),
            .host => |h| blk: {
                const st = self.stateOf(node.key);
                st.host_avail_w = if (cs.hasBoundedW()) cs.max_w else 0;
                const w = switch (h.width) {
                    .px => |px| px,
                    .fill => if (cs.hasBoundedW()) cs.max_w else h.estimate.x,
                    .fit => if (st.host_w >= 0) st.host_w else h.estimate.x,
                };
                const ht = switch (h.height) {
                    .px => |px| px,
                    .fill => if (cs.hasBoundedH()) cs.max_h else h.estimate.y,
                    .fit => if (st.host_h >= 0) st.host_h else h.estimate.y,
                };
                break :blk cs.constrain(v2(w, ht));
            },
            .grid => |g| blk: {
                const cols = @max(g.columns, 1);
                const total_w = if (cs.hasBoundedW()) cs.max_w else 640;
                const col_w = gridColumnWidth(total_w, cols, g.gap);
                var total_h: f32 = 0;
                var row_h: f32 = 0;
                var i: u32 = 0;
                var c = node.first_child;
                while (c.isValid()) : (i += 1) {
                    const csz = self.measureNode(c, .{ .min_w = col_w, .max_w = col_w }, u);
                    if (i > 0 and i % cols == 0) {
                        total_h += row_h + g.run_gap;
                        row_h = 0;
                    }
                    row_h = @max(row_h, csz.y);
                    const cn = self.getConst(c) orelse break;
                    c = cn.next_sibling;
                }
                break :blk cs.constrain(v2(total_w, total_h + row_h));
            },
            .popover => |pop| blk: {
                const inner_w = if (pop.width) |pw| @max(pw - pop.padding * 2, 40) else 360.0;
                const inner_cs = layout_mod.BoxConstraints.loose(inner_w, 600);
                const csz = if (node.first_child.isValid()) self.measureNode(node.first_child, inner_cs, u) else v2(180, 40);
                const w = pop.width orelse (csz.x + pop.padding * 2);
                const h = csz.y + pop.padding * 2;
                break :blk cs.constrain(v2(w, h));
            },
            .positioned, .drag_source, .drop_target, .style_scope => blk: {
                const csz = if (node.first_child.isValid()) self.measureNode(node.first_child, cs, u) else v2(0, 0);
                break :blk cs.constrain(csz);
            },
            .text => |tx| blk: {
                const st: ui.TextStyle = .{ .size = tx.size, .weight = tx.weight, .mono = tx.mono, .wrap = tx.wrap };
                if (tx.clip_ellipsis) {
                    const avail_w = if (cs.hasBoundedW()) cs.max_w else u.renderer.measureText(tx.str, st, 0).x;
                    const ts = u.renderer.measureText(tx.str, .{ .size = tx.size, .weight = tx.weight, .mono = tx.mono }, 0);
                    break :blk cs.constrain(v2(avail_w, ts.y));
                }
                const ts = u.renderer.measureText(tx.str, st, if (tx.wrap and cs.hasBoundedW()) cs.max_w else 0);
                break :blk cs.constrain(ts);
            },
            .icon => |ic| cs.constrain(v2(ic.size, ic.size)),
            .button => |bt| blk: {
                const style: ui.TextStyle = .{ .size = text_input.textSizePx(&u.theme, controlTextSize(bt.size)), .weight = .medium };
                const h = text_input.controlHeight(&u.theme, bt.size);
                const pad = controlPadX(bt.size);
                const isz = controlIconSize(bt.size);
                const gap: f32 = 8;
                const ts = u.renderer.measureText(bt.label, style, 0);
                var cw = ts.x;
                if (bt.ic != null) cw += isz + (if (bt.label.len > 0) gap else 0);
                if (bt.ic_right != null) cw += isz + (if (bt.label.len > 0) gap else 0);
                const w = bt.width orelse if (bt.fill_width and cs.hasBoundedW()) cs.max_w else cw + pad * 2;
                break :blk cs.constrain(v2(w, h));
            },
            .icon_button => |ib| blk: {
                const h = text_input.controlHeight(&u.theme, ib.size);
                break :blk cs.constrain(v2(h, h));
            },
            .toggle => |tg| blk: {
                const ts = u.renderer.measureText(tg.label, .{ .size = u.theme.type.body }, 0);
                const w = if (tg.label.len > 0) 46 + ts.x else 36;
                break :blk cs.constrain(v2(w, @max(20, ts.y)));
            },
            .checkbox => |cb| blk: {
                const ts = u.renderer.measureText(cb.label, .{ .size = u.theme.type.body }, 0);
                const w = if (cb.label.len > 0) 28 + ts.x else 18;
                break :blk cs.constrain(v2(w, @max(18, ts.y)));
            },
            .slider => |sl| blk: {
                const w = sl.width orelse (if (cs.hasBoundedW()) cs.max_w else 200);
                break :blk cs.constrain(v2(w, 22));
            },
            .slider_int => |sl| blk: {
                const w = sl.width orelse (if (cs.hasBoundedW()) cs.max_w else 200);
                break :blk cs.constrain(v2(w, 22));
            },
            .segmented => |sg| blk: {
                const h = text_input.controlHeight(&u.theme, sg.size);
                const style: ui.TextStyle = .{ .size = text_input.textSizePx(&u.theme, controlTextSize(sg.size)), .weight = .medium };
                var max_iw: f32 = 0;
                for (sg.items) |it| max_iw = @max(max_iw, u.renderer.measureText(it, style, 0).x);
                const seg_min = max_iw + controlPadX(sg.size) * 2;
                const auto_w = seg_min * @as(f32, @floatFromInt(@max(sg.items.len, 1))) + 6;
                const w = sg.width orelse auto_w;
                break :blk cs.constrain(v2(w, h));
            },
            .text_field => |tf| cs.constrain(text_input.measureField(u, cs.max_w, tf)),
            .text_area => |ta| cs.constrain(text_input.measureArea(u, cs.max_w, ta)),
            .badge => |bg| blk: {
                const ts = u.renderer.measureText(bg.label, .{ .size = u.theme.type.caption, .weight = .medium }, 0);
                const extra: f32 = if (bg.dot) 10 else 0;
                break :blk cs.constrain(v2(ts.x + 16 + extra, 22));
            },
            .progress => |pr| blk: {
                const w = pr.width orelse (if (cs.hasBoundedW()) cs.max_w else 180);
                break :blk cs.constrain(v2(w, pr.height));
            },
            .spinner => |sp| cs.constrain(v2(sp.size, sp.size)),
            .avatar => |av| cs.constrain(v2(av.size, av.size)),
            .image_box => |im| cs.constrain(v2(im.width, im.height)),
            .qr_code => |qr| cs.constrain(chat_mod.measureQr(u, qr)),
            .divider => cs.constrain(v2(if (cs.hasBoundedW()) cs.max_w else 100, 12)),
            .divider_text => |dt| blk: {
                const ts = u.renderer.measureText(dt.str, .{ .size = u.theme.type.caption, .weight = .medium }, 0);
                break :blk cs.constrain(v2(if (cs.hasBoundedW()) cs.max_w else ts.x + 40, ts.y + 8));
            },
            .menu_label => cs.constrain(v2(if (cs.hasBoundedW()) cs.max_w else 188, 22)),
            .menu_item => cs.constrain(v2(if (cs.hasBoundedW()) cs.max_w else 188, 30)),
            .menu_separator => cs.constrain(v2(if (cs.hasBoundedW()) cs.max_w else 188, 8)),
            .conv_row => cs.constrain(v2(if (cs.hasBoundedW()) cs.max_w else 284, 62)),
            .msg_bubble => |mb| cs.constrain(chat_mod.measureBubble(u, cs.max_w, mb)),
            .time_divider => |td| blk: {
                const ts = u.renderer.measureText(td.str, .{ .size = u.theme.type.caption, .weight = .medium }, 0);
                break :blk cs.constrain(v2(if (cs.hasBoundedW()) cs.max_w else ts.x + 40, ts.y + 14));
            },
            .sys_notice => |sn| blk: {
                const ts = u.renderer.measureText(sn.str, .{ .size = u.theme.type.caption, .weight = .regular }, 0);
                break :blk cs.constrain(v2(if (cs.hasBoundedW()) cs.max_w else ts.x + 20, ts.y + 8));
            },
        };
        if (self.getMut(nid)) |nd| {
            nd.content_size = sz;
            nd.dirty_layout = false;
        }
        return sz;
    }

    fn measureFlex(
        self: *RetainedTree,
        nid: NodeId,
        axis: layout_mod.Axis,
        gap: f32,
        main_align: layout_mod.MainAxisAlignment,
        cross_align: layout_mod.CrossAxisAlignment,
        cs: layout_mod.BoxConstraints,
        u: *ui.UiContext,
    ) Vec2 {
        const node = self.getConst(nid) orelse return v2(0, 0);
        const total_children = self.countChildren(node.first_child);
        if (total_children == 0) return cs.constrain(v2(0, 0));

        const a = self.arena.allocator();
        const inputs = a.alloc(layout_mod.FlexChildInput, total_children) catch return cs.constrain(v2(0, 0));
        const outputs = a.alloc(layout_mod.FlexChildOutput, total_children) catch return cs.constrain(v2(0, 0));
        const child_ids = a.alloc(NodeId, total_children) catch return cs.constrain(v2(0, 0));

        const child_loose = layout_mod.BoxConstraints{
            .max_w = if (axis == .horizontal) std.math.inf(f32) else cs.max_w,
            .max_h = if (axis == .vertical) std.math.inf(f32) else cs.max_h,
        };

        var count: usize = 0;
        var has_flex = false;
        var c = node.first_child;
        while (c.isValid() and count < total_children) {
            const cn = self.getConst(c) orelse break;
            var flex: f32 = 0;
            switch (cn.payload) {
                .expanded => |ex| flex = ex.flex,
                .spacer => |sp| flex = sp.flex,
                else => {},
            }
            if (flex > 0) has_flex = true;
            const sz = if (flex > 0) v2(0, 0) else self.measureNode(c, child_loose, u);
            inputs[count] = .{ .flex = flex, .intrinsic = sz };
            child_ids[count] = c;
            count += 1;
            c = cn.next_sibling;
        }

        var res = layout_mod.solveFlex(axis, cs, gap, main_align, cross_align, inputs[0..count], outputs[0..count]);
        if (has_flex) {
            var updated_cross = false;
            for (child_ids[0..count], 0..) |cid, i| {
                if (inputs[i].flex > 0) {
                    const flex_cs: layout_mod.BoxConstraints = if (axis == .horizontal) .{
                        .min_w = outputs[i].size.x,
                        .max_w = outputs[i].size.x,
                        .min_h = 0,
                        .max_h = cs.max_h,
                    } else .{
                        .min_w = 0,
                        .max_w = cs.max_w,
                        .min_h = outputs[i].size.y,
                        .max_h = outputs[i].size.y,
                    };
                    const measured = self.measureNode(cid, flex_cs, u);
                    if (axis == .horizontal and measured.y > inputs[i].intrinsic.y) {
                        inputs[i].intrinsic.y = measured.y;
                        updated_cross = true;
                    } else if (axis == .vertical and measured.x > inputs[i].intrinsic.x) {
                        inputs[i].intrinsic.x = measured.x;
                        updated_cross = true;
                    }
                }
            }
            if (updated_cross) {
                res = layout_mod.solveFlex(axis, cs, gap, main_align, cross_align, inputs[0..count], outputs[0..count]);
                for (child_ids[0..count], 0..) |cid, i| {
                    if (inputs[i].flex > 0) {
                        const tight = layout_mod.BoxConstraints.tight(outputs[i].size.x, outputs[i].size.y);
                        _ = self.measureNode(cid, tight, u);
                    }
                }
            }
        }
        return res.total_size;
    }

    fn positionNode(self: *RetainedTree, nid: NodeId, rect: Rect) void {
        const node = self.getMut(nid) orelse return;
        node.rect = rect;
        const node_key = node.key;
        if (node_key != 0) {
            self.stateOf(node_key).rect = rect;
        }
        const payload = node.payload;
        const first_child = node.first_child;

        switch (payload) {
            .column => |col| self.positionFlex(first_child, rect, .vertical, col.gap, col.main_align, col.cross_align),
            .row => |row| self.positionFlex(first_child, rect, .horizontal, row.gap, row.main_align, row.cross_align),
            .padding => |pad| if (first_child.isValid()) {
                self.positionNode(first_child, Rect.xywh(
                    rect.min.x + pad.insets.left,
                    rect.min.y + pad.insets.top,
                    @max(rect.w() - pad.insets.horizontal(), 0),
                    @max(rect.h() - pad.insets.vertical(), 0),
                ));
            },
            .container => |ct| if (first_child.isValid()) {
                self.positionNode(first_child, Rect.xywh(
                    rect.min.x + ct.padding.left,
                    rect.min.y + ct.padding.top,
                    @max(rect.w() - ct.padding.horizontal(), 0),
                    @max(rect.h() - ct.padding.vertical(), 0),
                ));
            },
            .card => |cd| if (first_child.isValid()) {
                self.positionNode(first_child, rect.expand(-cd.padding));
            },
            .clickable => |cl| if (first_child.isValid()) {
                self.positionNode(first_child, Rect.xywh(
                    rect.min.x + cl.padding.left,
                    rect.min.y + cl.padding.top,
                    @max(rect.w() - cl.padding.horizontal(), 0),
                    @max(rect.h() - cl.padding.vertical(), 0),
                ));
            },
            .grid => |g| {
                const cols = @max(g.columns, 1);
                const col_w = gridColumnWidth(rect.w(), cols, g.gap);
                var y = rect.min.y;
                var row_start = first_child;
                while (row_start.isValid()) {
                    var row_h: f32 = 0;
                    var c = row_start;
                    var i: u32 = 0;
                    while (c.isValid() and i < cols) : (i += 1) {
                        const cn = self.getConst(c) orelse break;
                        row_h = @max(row_h, cn.content_size.y);
                        c = cn.next_sibling;
                    }
                    var place = row_start;
                    i = 0;
                    while (place.isValid() and i < cols) : (i += 1) {
                        const cn = self.getConst(place) orelse break;
                        const x = rect.min.x + @as(f32, @floatFromInt(i)) * (col_w + g.gap);
                        const next_s = cn.next_sibling;
                        self.positionNode(place, Rect.xywh(x, y, col_w, cn.content_size.y));
                        place = next_s;
                    }
                    y += row_h + g.run_gap;
                    row_start = c;
                }
            },
            .workbench => |wb| if (first_child.isValid()) {
                const regions = workbench_mod.workbenchRegions(rect, wb.state, wb.activities.len > 0);
                const pane_rects = [_]?Rect{
                    regions.center,
                    if (wb.panes.left) regions.left orelse Rect.xywh(0, 0, 0, 0) else null,
                    if (wb.panes.right) regions.right orelse Rect.xywh(0, 0, 0, 0) else null,
                    if (wb.panes.bottom) regions.bottom orelse Rect.xywh(0, 0, 0, 0) else null,
                };
                var c = first_child;
                for (pane_rects) |maybe| {
                    const pane = maybe orelse continue;
                    if (!c.isValid()) break;
                    const next_s = (self.getConst(c) orelse break).next_sibling;
                    _ = self.measureNode(c, layout_mod.BoxConstraints.tight(pane.w(), pane.h()), ui.get());
                    self.positionNode(c, pane);
                    c = next_s;
                }
            },
            .tab_strip => |ts| if (first_child.isValid()) {
                const content = Rect.xywh(rect.min.x, rect.min.y + ts.height, rect.w(), @max(rect.h() - ts.height, 0));
                _ = self.measureNode(first_child, layout_mod.BoxConstraints.tight(content.w(), content.h()), ui.get());
                self.positionNode(first_child, content);
            },
            .align_box => |al| if (first_child.isValid()) {
                const cn = self.getConst(first_child) orelse return;
                const off = al.alignment.resolve(rect.size(), cn.content_size);
                self.positionNode(first_child, Rect.fromSize(rect.min.add(off), cn.content_size));
            },
            .wrap => |wr| {
                const count = self.countChildren(first_child);
                if (count == 0) return;
                const a = self.arena.allocator();
                const sizes = a.alloc(Vec2, count) catch return;
                const positions = a.alloc(Vec2, count) catch return;
                const cids = a.alloc(NodeId, count) catch return;
                var i: usize = 0;
                var c = first_child;
                while (c.isValid() and i < count) : (i += 1) {
                    const cn = self.getConst(c) orelse break;
                    sizes[i] = cn.content_size;
                    cids[i] = c;
                    c = cn.next_sibling;
                }
                _ = layout_mod.solveWrap(rect.w(), wr.spacing, wr.run_spacing, sizes[0..i], positions[0..i]);
                for (cids[0..i], 0..) |cid, idx| {
                    self.positionNode(cid, Rect.fromSize(rect.min.add(positions[idx]), sizes[idx]));
                }
            },
            .stack, .root, .overlay_layer => {
                var c = first_child;
                while (c.isValid()) {
                    const cn = self.getConst(c) orelse break;
                    const next_s = cn.next_sibling;
                    switch (cn.payload) {
                        .positioned => |pos| {
                            const w = pos.width orelse (if (pos.left != null and pos.right != null) rect.w() - pos.left.? - pos.right.? else cn.content_size.x);
                            const h = pos.height orelse (if (pos.top != null and pos.bottom != null) rect.h() - pos.top.? - pos.bottom.? else cn.content_size.y);
                            const x = if (pos.left) |l| rect.min.x + l else if (pos.right) |r| rect.max.x - r - w else rect.min.x;
                            const y = if (pos.top) |t| rect.min.y + t else if (pos.bottom) |b| rect.max.y - b - h else rect.min.y;
                            const pr = Rect.xywh(x, y, @max(w, 0), @max(h, 0));
                            // Re-measure child when positioned specifies width/height
                            if (pos.width != null or pos.height != null or (pos.left != null and pos.right != null)) {
                                _ = self.measureNode(c, layout_mod.BoxConstraints.tight(pr.w(), pr.h()), ui.get());
                            }
                            self.positionNode(c, pr);
                        },
                        else => self.positionNode(c, rect),
                    }
                    c = next_s;
                }
            },
            .dialog => |dlg| {
                const u = ui.get();
                const pad: f32 = 24;
                const w = @min(dlg.width, @max(rect.w() - 32, 220));
                const inner_w = @max(w - pad * 2, 120);
                const t = &u.theme;
                const title_sz = u.renderer.measureText(dlg.title, .{ .size = t.type.heading, .weight = .semibold }, inner_w);
                var head_h = title_sz.y + 8;
                if (dlg.description) |desc| {
                    const desc_sz = u.renderer.measureText(desc, .{ .size = t.type.body, .weight = .regular, .wrap = true }, inner_w);
                    head_h += desc_sz.y + 10;
                }
                const max_dlg_h = dlg.max_height orelse @max(rect.h() - 48, 200);
                const max_child_h = @max(max_dlg_h - pad * 2 - head_h, 40);
                var child_h: f32 = 0;
                if (first_child.isValid()) {
                    const csz = self.measureNode(first_child, .{ .min_w = inner_w, .max_w = inner_w, .min_h = 0, .max_h = max_child_h }, u);
                    child_h = @min(csz.y, max_child_h);
                }
                const total_h = pad * 2 + head_h + child_h;
                const ox = @floor(rect.min.x + (rect.w() - w) * 0.5);
                const oy = @floor(@max(rect.min.y + (rect.h() - total_h) * 0.45, rect.min.y + 16));
                const card_r = Rect.xywh(ox, oy, w, total_h);
                if (self.getMut(nid)) |nd| {
                    nd.rect = card_r;
                    if (node_key != 0) self.stateOf(node_key).rect = card_r;
                }
                if (first_child.isValid()) {
                    self.positionNode(first_child, Rect.xywh(ox + pad, oy + pad + head_h, inner_w, child_h));
                }
            },
            .popover => |pop| {
                const u = ui.get();
                const st = self.stateOf(node_key);
                const inner_w = if (pop.width) |pw| @max(pw - pop.padding * 2, 40) else 360.0;
                const csz = if (first_child.isValid())
                    self.measureNode(first_child, layout_mod.BoxConstraints.loose(inner_w, @max(u.viewport.y - 32, 100)), u)
                else
                    v2(180, 40);
                const w = pop.width orelse (csz.x + pop.padding * 2);
                const h = csz.y + pop.padding * 2;
                if (@abs(h - st.popup_last_h) > 0.5) u.anim.markActive();
                st.popup_last_h = h;
                var ox = pop.anchor.min.x;
                var oy = pop.anchor.max.y + 4;
                if (ox + w > u.viewport.x - 8) ox = @max(u.viewport.x - w - 8, 8);
                if (pop.flip_above and oy + h > u.viewport.y - 8) {
                    const above = pop.anchor.min.y - 4 - h;
                    oy = if (above >= 8) above else @max(u.viewport.y - h - 8, 8);
                }
                const pop_r = Rect.xywh(ox, oy, w, h);
                if (self.getMut(nid)) |nd| {
                    nd.rect = pop_r;
                    if (node_key != 0) self.stateOf(node_key).rect = pop_r;
                }
                if (first_child.isValid()) {
                    self.positionNode(first_child, pop_r.expand(-pop.padding));
                }
            },
            .split => |sp| {
                const st = self.stateOf(node_key);
                const cur_ratio = if (sp.ratio_ptr) |rp| rp.* else (st.split_ratio orelse sp.initial_ratio);
                const sr = layout_mod.solveSplitPane(rect, sp.axis, cur_ratio, sp.min_first, sp.min_second, sp.thickness);
                if (first_child.isValid()) {
                    const c1 = first_child;
                    const c2 = (self.getConst(c1) orelse return).next_sibling;
                    _ = self.measureNode(c1, layout_mod.BoxConstraints.tight(sr.first.w(), sr.first.h()), ui.get());
                    self.positionNode(c1, sr.first);
                    if (c2.isValid()) {
                        _ = self.measureNode(c2, layout_mod.BoxConstraints.tight(sr.second.w(), sr.second.h()), ui.get());
                        self.positionNode(c2, sr.second);
                    }
                }
            },
            .scroll => |sc| if (first_child.isValid()) {
                const u = ui.get();
                const st = self.stateOf(node_key);
                const child_cs = layout_mod.BoxConstraints{
                    .min_w = if (sc.horizontal) 0 else @max(rect.w() - sc.padding * 2, 0),
                    .max_w = if (sc.horizontal) std.math.inf(f32) else @max(rect.w() - sc.padding * 2, 0),
                    .max_h = std.math.inf(f32),
                };
                const csz = self.measureNode(first_child, child_cs, u);
                const view_h = rect.h();
                const content_h = csz.y + sc.padding * 2;
                const max_y = @max(content_h - view_h, 0);

                if (!st.scroll_initialized and sc.start_at_bottom) {
                    st.scroll_y = max_y;
                    st.scroll_target_y = max_y;
                    st.stick_bottom = sc.stick_to_bottom;
                }
                if (st.keep_from_bottom) {
                    const next = @max(content_h - st.from_bottom, 0);
                    st.scroll_y = std.math.clamp(next, 0, max_y);
                    st.scroll_target_y = st.scroll_y;
                    st.keep_from_bottom = false;
                }
                if (st.pending_scroll_y) |py| {
                    st.scroll_target_y = std.math.clamp(py, 0, max_y);
                    st.stick_bottom = false;
                    st.pending_scroll_y = null;
                    u.anim.markActive();
                }
                if (st.pending_bottom) {
                    st.scroll_target_y = max_y;
                    st.scroll_y = max_y;
                    st.stick_bottom = sc.stick_to_bottom;
                    st.pending_bottom = false;
                } else if (sc.stick_to_bottom and st.stick_bottom and max_y > st.scroll_max_y) {
                    st.scroll_target_y = max_y;
                    st.scroll_y = max_y;
                }

                if (st.scroll_target_y > max_y) st.scroll_target_y = max_y;
                if (@abs(st.scroll_target_y - st.scroll_y) > 0.25) {
                    const k = if (u.theme.motion.enabled) 1.0 - @exp(-20.0 * u.anim.delta_time) else 1.0;
                    st.scroll_y += (st.scroll_target_y - st.scroll_y) * k;
                    u.anim.markActive();
                } else {
                    st.scroll_y = st.scroll_target_y;
                }
                st.scroll_y = std.math.clamp(st.scroll_y, 0, max_y);
                st.scroll_max_y = max_y;
                st.view_h = view_h;
                st.content_h = content_h;
                st.scroll_initialized = true;
                if (sc.stick_to_bottom) {
                    st.stick_bottom = (max_y - st.scroll_target_y) <= 2.0;
                }

                self.positionNode(first_child, Rect.xywh(
                    rect.min.x + sc.padding - st.scroll_x,
                    rect.min.y + sc.padding - @round(st.scroll_y),
                    csz.x,
                    csz.y,
                ));
            },
            else => {
                var c = first_child;
                while (c.isValid()) {
                    const cn = self.getConst(c) orelse break;
                    const next_s = cn.next_sibling;
                    self.positionNode(c, rect);
                    c = next_s;
                }
            },
        }
    }

    fn positionFlex(
        self: *RetainedTree,
        first_child: NodeId,
        rect: Rect,
        axis: layout_mod.Axis,
        gap: f32,
        main_align: layout_mod.MainAxisAlignment,
        cross_align: layout_mod.CrossAxisAlignment,
    ) void {
        const total = self.countChildren(first_child);
        if (total == 0) return;
        const a = self.arena.allocator();
        const inputs = a.alloc(layout_mod.FlexChildInput, total) catch return;
        const outputs = a.alloc(layout_mod.FlexChildOutput, total) catch return;
        const cids = a.alloc(NodeId, total) catch return;

        var count: usize = 0;
        var c = first_child;
        while (c.isValid() and count < total) {
            const cn = self.getConst(c) orelse break;
            var flex: f32 = 0;
            switch (cn.payload) {
                .expanded => |ex| flex = ex.flex,
                .spacer => |sp| flex = sp.flex,
                else => {},
            }
            inputs[count] = .{ .flex = flex, .intrinsic = cn.content_size };
            cids[count] = c;
            count += 1;
            c = cn.next_sibling;
        }
        const cs = layout_mod.BoxConstraints.tight(rect.w(), rect.h());
        _ = layout_mod.solveFlex(axis, cs, gap, main_align, cross_align, inputs[0..count], outputs[0..count]);
        for (cids[0..count], 0..) |cid, i| {
            self.positionNode(cid, Rect.fromSize(rect.min.add(outputs[i].pos), outputs[i].size));
        }
    }

    fn paintNode(self: *RetainedTree, nid: NodeId, u: *ui.UiContext, in_overlay: bool) void {
        const node = self.getConst(nid) orelse return;
        const r = node.rect;
        const p = &u.theme.palette;

        // Viewport culling for items inside an active scroll clip
        if (!in_overlay) {
            if (self.paint_clip) |clip| {
                const is_overlay_node = switch (node.payload) {
                    .dialog, .popover, .overlay_layer => true,
                    else => false,
                };
                if (!is_overlay_node and (r.max.y < clip.min.y or r.min.y > clip.max.y)) {
                    return;
                }
            }
        }

        var pushed_style = false;
        const prev_theme = u.theme;
        if (node.payload == .style_scope) {
            self.style_stack.push(node.payload.style_scope.override);
            u.theme = self.style_stack.apply(prev_theme);
            pushed_style = true;
        }
        defer if (pushed_style) {
            self.style_stack.pop();
            u.theme = prev_theme;
        };

        switch (node.payload) {
            .container => |ct| {
                if (ct.bg) |bg| u.dl().rectFilled(r, bg, ct.rounding);
                if (ct.border) |bd| u.dl().rectStroke(r, bd, ct.rounding, u.theme.border_width);
                if (ct.border_right) u.dl().line(v2(r.max.x - 0.5, r.min.y), v2(r.max.x - 0.5, r.max.y), p.border, 1);
            },
            .card => |cd| {
                var hover_t: f32 = 0;
                if (cd.on_click) |cb| {
                    const hit = self.nodeHit(node.key, r, false, in_overlay, u);
                    hover_t = u.anim.toggle(node.key, 11, hit.hovered, u.theme.motion.normal);
                    if (hit.clicked) cb(cd.ctx);
                }
                if (cd.elevated) u.dl().shadow(r, u.theme.radius.lg, p.shadow.fade(0.65 + 0.35 * hover_t), 14 + 8 * hover_t, 4 + 4 * hover_t);
                u.dl().rectFilled(r, cd.background orelse p.surface, u.theme.radius.lg);
                if (cd.border) u.dl().rectStroke(r, Color.mix(p.border, p.accent.withAlpha(0.55), hover_t), u.theme.radius.lg, u.theme.border_width);
            },
            .host => |h| self.paintHost(node.key, r, h, in_overlay, u),
            .workbench => |wb| {
                const mask = self.hostMask(r, false, in_overlay, u);
                const saved_input = maskInput(u, mask);
                const regions = workbench_mod.layoutWorkbench(r, wb.state, wb.activities);
                if (mask.pointer or mask.keyboard) u.input = saved_input;
                if (regions.activity_clicked) |id| if (wb.on_activity) |cb| cb(wb.ctx, id);
                var c = node.first_child;
                while (c.isValid()) {
                    const cn = self.getConst(c) orelse break;
                    const next_s = cn.next_sibling;
                    if (cn.rect.w() > 0 and cn.rect.h() > 0) self.paintClipped(c, cn.rect, in_overlay, u);
                    c = next_s;
                }
                return;
            },
            .tab_strip => |ts| {
                const mask = self.hostMask(r, false, in_overlay, u);
                const saved_input = maskInput(u, mask);
                var action: workbench_mod.TabAction = .none;
                _ = ts.tabs.drawStrip(r, ts.height, ts.show_new_button, &action);
                if (mask.pointer or mask.keyboard) u.input = saved_input;
                if (action != .none) if (ts.on_action) |cb| cb(ts.ctx, action);
                if (node.first_child.isValid()) {
                    const cn = self.getConst(node.first_child) orelse return;
                    self.paintClipped(node.first_child, cn.rect, in_overlay, u);
                }
                return;
            },
            .clickable => |cl| {
                const hit = self.nodeHitCustom(node.key, r, cl.disabled, in_overlay, cl.cursor, u);
                const hover_t = u.anim.toggle(node.key, 1, hit.hovered, u.theme.motion.fast);
                const active_t = u.anim.toggle(node.key, 12, cl.selected, u.theme.motion.normal);
                if (cl.bg) |bg| u.dl().rectFilled(r, bg, cl.rounding);
                if (hover_t > 0.001) {
                    const hbg = cl.hover_bg orelse p.text.withAlpha(0.05);
                    u.dl().rectFilled(r, hbg.withAlpha(hbg.a * hover_t), cl.rounding);
                }
                if (active_t > 0.001) {
                    const abg = cl.active_bg orelse p.accent.withAlpha(0.14);
                    u.dl().rectFilled(r, abg.withAlpha(abg.a * active_t), cl.rounding);
                }
                if (cl.border) |bd| u.dl().rectStroke(r, bd, cl.rounding, u.theme.border_width);
                if (hit.hovered) if (cl.tooltip) |tip| setTooltipPending(u, r, tip);
                if (hit.clicked) {
                    if (cl.on_click) |cb| cb(cl.ctx);
                }
                if (!cl.disabled and !self.isInputBlocked(in_overlay, u) and u.input.mouse_right_pressed and r.contains(u.input.mouse_pos)) {
                    if (cl.on_right_click) |cb| cb(cl.ctx, r, u.input.mouse_pos);
                }
                if (hit.hovered and u.input.mouse_double_clicked) {
                    if (cl.on_double_click) |cb| cb(cl.ctx);
                }
            },
            .canvas => |cv| {
                const hit = if (cv.interactive)
                    self.nodeHitCustom(node.key, r, cv.disabled, in_overlay, cv.cursor, u)
                else
                    ui.UiContext.HitResult{ .id = node.key, .hovered = false, .held = false, .clicked = false, .focused = false };
                const blocked = self.isInputBlocked(in_overlay, u);
                const rc = cv.interactive and !cv.disabled and !blocked and u.input.mouse_right_pressed and r.contains(u.input.mouse_pos);
                const dc = cv.interactive and !cv.disabled and hit.hovered and u.input.mouse_double_clicked;
                cv.draw_fn(cv.ctx, u.dl(), .{
                    .rect = r,
                    .hovered = hit.hovered,
                    .held = hit.held,
                    .clicked = hit.clicked,
                    .right_clicked = rc,
                    .double_clicked = dc,
                    .mouse_pos = u.input.mouse_pos,
                });
                if (hit.hovered) if (cv.tooltip) |tip| setTooltipPending(u, r, tip);
                if (hit.clicked) {
                    if (cv.on_click) |cb| cb(cv.ctx);
                }
                if (rc) {
                    if (cv.on_right_click) |cb| cb(cv.ctx, r, u.input.mouse_pos);
                }
                if (dc) {
                    if (cv.on_double_click) |cb| cb(cv.ctx);
                }
            },
            .split => |sp| {
                const st = self.stateOf(node.key);
                const cur_ratio = if (sp.ratio_ptr) |rp| rp.* else (st.split_ratio orelse sp.initial_ratio);
                const sr = layout_mod.solveSplitPane(r, sp.axis, cur_ratio, sp.min_first, sp.min_second, sp.thickness);
                const hit = self.nodeHitCustom(node.key, sr.handle.expand(3), false, in_overlay, if (sp.axis == .horizontal) .resize_ew else .resize_ns, u);
                if (hit.held) {
                    const total = @max((if (sp.axis == .horizontal) r.w() else r.h()) - sp.thickness, 1);
                    const pos_rel = if (sp.axis == .horizontal) u.input.mouse_pos.x - r.min.x else u.input.mouse_pos.y - r.min.y;
                    const clamped = layout_mod.solveSplitPane(r, sp.axis, pos_rel / total, sp.min_first, sp.min_second, sp.thickness);
                    st.split_ratio = clamped.ratio;
                    if (sp.ratio_ptr) |rp| rp.* = clamped.ratio;
                    u.anim.markActive();
                }
                if (!self.isInputBlocked(in_overlay, u) and u.input.mouse_double_clicked and sr.handle.expand(3).contains(u.input.mouse_pos)) {
                    st.split_ratio = sp.initial_ratio;
                    if (sp.ratio_ptr) |rp| rp.* = sp.initial_ratio;
                }
                if (node.first_child.isValid()) {
                    const c1 = node.first_child;
                    u.dl().pushClip(sr.first);
                    self.paintNode(c1, u, in_overlay);
                    u.dl().popClip();
                    if (self.getConst(c1)) |c1n| {
                        if (c1n.next_sibling.isValid()) {
                            u.dl().pushClip(sr.second);
                            self.paintNode(c1n.next_sibling, u, in_overlay);
                            u.dl().popClip();
                        }
                    }
                }
                const line_col = if (hit.hovered or hit.held) p.accent else p.border;
                if (sp.axis == .horizontal) {
                    const cx = sr.handle.center().x;
                    u.dl().line(v2(cx, r.min.y), v2(cx, r.max.y), line_col, if (hit.hovered or hit.held) 2 else 1);
                } else {
                    const cy = sr.handle.center().y;
                    u.dl().line(v2(r.min.x, cy), v2(r.max.x, cy), line_col, if (hit.hovered or hit.held) 2 else 1);
                }
                return;
            },
            .scroll => |sc| {
                const st = self.stateOf(node.key);
                const max_y = st.scroll_max_y;
                if (sc.on_near_top) |cb| {
                    if (max_y > 0 and st.scroll_y <= sc.near_top_threshold) {
                        cb(sc.ctx);
                    }
                }
                const prev_clip = self.paint_clip;
                self.paint_clip = if (prev_clip) |pc| Rect{
                    .min = v2(@max(pc.min.x, r.min.x), @max(pc.min.y, r.min.y)),
                    .max = v2(@min(pc.max.x, r.max.x), @min(pc.max.y, r.max.y)),
                } else r;
                u.dl().pushClip(r);
                if (node.first_child.isValid()) self.paintNode(node.first_child, u, in_overlay);
                u.dl().popClip();
                self.paint_clip = prev_clip;

                // After the children: the innermost scroll area takes the wheel.
                if (u.input.mouse_wheel != 0 and r.contains(u.input.mouse_pos) and !self.isInputBlocked(in_overlay, u)) {
                    st.scroll_target_y = std.math.clamp(st.scroll_target_y - u.input.mouse_wheel * 48.0, 0, max_y);
                    u.input.mouse_wheel = 0;
                    if (sc.stick_to_bottom) st.stick_bottom = (max_y - st.scroll_target_y) <= 2.0;
                    u.anim.markActive();
                }

                if (sc.scrollbar and max_y > 1.0 and st.content_h > 1.0) {
                    const view_h = r.h();
                    const track_h = @max(view_h - 8, 8);
                    const thumb_h = @max(track_h * (view_h / st.content_h), 24);
                    const frac = st.scroll_y / max_y;
                    const ty = r.min.y + 4 + (track_h - thumb_h) * frac;
                    const bar = Rect.xywh(r.max.x - 6, ty, 3.5, thumb_h);
                    u.dl().rectFilled(bar, p.text_faint.withAlpha(0.4), 2);
                }
                return;
            },
            .virtual_list => |vl| {
                const st = self.stateOf(node.key);
                const vr = layout_mod.computeVisibleRange(st.scroll_y, r.h(), vl.item_height, vl.count, 2);
                if (u.input.mouse_wheel != 0 and r.contains(u.input.mouse_pos) and !self.isInputBlocked(in_overlay, u)) {
                    const max_y = @max(vr.total_h - r.h(), 0);
                    st.scroll_y = std.math.clamp(st.scroll_y - u.input.mouse_wheel * 48.0, 0, max_y);
                    u.input.mouse_wheel = 0;
                    u.anim.markActive();
                }
                u.dl().pushClip(r);
                var idx = vr.start;
                while (idx < vr.end) : (idx += 1) {
                    const iy = r.min.y + @as(f32, @floatFromInt(idx)) * vl.item_height - st.scroll_y;
                    vl.render_item(vl.ctx, idx, Rect.xywh(r.min.x, iy, r.w(), vl.item_height));
                }
                u.dl().popClip();
                return;
            },
            .text => |tx| {
                const col = tx.color orelse (if (tx.muted) p.text_muted else p.text);
                const st: ui.TextStyle = .{ .size = tx.size, .weight = tx.weight, .mono = tx.mono, .wrap = tx.wrap };
                if (tx.clip_ellipsis) {
                    const s = u.ellipsize(tx.str, .{ .size = tx.size, .weight = tx.weight, .mono = tx.mono }, r.w());
                    var x = r.min.x;
                    if (tx.align_h != .start) {
                        const tw = u.renderer.measureText(s, .{ .size = tx.size, .weight = tx.weight, .mono = tx.mono }, 0).x;
                        if (tx.align_h == .center) x = r.min.x + (r.w() - tw) * 0.5 else if (tx.align_h == .end) x = r.max.x - tw;
                    }
                    u.dl().text(v2(x, r.min.y), col, s, .{ .size = tx.size, .weight = tx.weight, .mono = tx.mono }, 0);
                } else {
                    var x = r.min.x;
                    if (tx.align_h != .start and !tx.wrap) {
                        const tw = u.renderer.measureText(tx.str, st, 0).x;
                        if (tx.align_h == .center) x = r.min.x + (r.w() - tw) * 0.5 else if (tx.align_h == .end) x = r.max.x - tw;
                    }
                    u.dl().text(v2(x, r.min.y), col, tx.str, st, if (tx.wrap) r.w() else 0);
                }
            },
            .icon => |ic| {
                icons.drawEx(u.dl(), ic.ic, r.center(), ic.size, ic.color orelse p.text, ic.stroke);
            },
            .button => |bt| {
                const hit = self.nodeHit(node.key, r, bt.disabled, in_overlay, u);
                const hover_t = u.anim.toggle(node.key, 1, hit.hovered, u.theme.motion.fast);
                const press_t = u.anim.toggle(node.key, 2, hit.held, u.theme.motion.fast * 1.4);
                const prev_a = u.dl().alpha;
                if (bt.disabled) u.dl().alpha *= 0.48;
                defer u.dl().alpha = prev_a;

                const cols = resolveButtonColors(&u.theme, bt.variant, hover_t, press_t);
                const br = r.expand(-press_t * 1.0);
                const rounding = u.theme.radius.md;
                if (bt.variant == .primary or bt.variant == .danger) {
                    u.dl().shadow(br, rounding, p.shadow.fade(0.35 + 0.25 * hover_t), 6, 2);
                    u.dl().gradient(br, cols.bg.lighten(0.06), cols.bg.darken(0.04), rounding, false);
                    u.dl().rectStroke(br, Color.white.withAlpha(0.08), rounding, 1);
                } else {
                    u.dl().rectFilled(br, cols.bg, rounding);
                    u.dl().rectStroke(br, cols.border, rounding, u.theme.border_width);
                }

                const style: ui.TextStyle = .{ .size = text_input.textSizePx(&u.theme, controlTextSize(bt.size)), .weight = .medium };
                const isz = controlIconSize(bt.size);
                const gap: f32 = 8;
                const ts = u.renderer.measureText(bt.label, style, 0);
                var cw = ts.x;
                if (bt.ic != null) cw += isz + (if (bt.label.len > 0) gap else 0);
                if (bt.ic_right != null) cw += isz + (if (bt.label.len > 0) gap else 0);
                var x = br.min.x + (br.w() - cw) * 0.5;
                const cy = br.center().y;
                if (bt.loading) {
                    drawSpinnerAt(u, br.center(), isz * 0.5, cols.fg);
                } else {
                    if (bt.ic) |ic| {
                        icons.draw(u.dl(), ic, v2(x + isz * 0.5, cy), isz, cols.fg);
                        x += isz + gap;
                    }
                    if (bt.label.len > 0) {
                        u.dl().text(v2(@floor(x), @floor(cy - ts.y * 0.5)), cols.fg, bt.label, style, 0);
                        x += ts.x + gap;
                    }
                    if (bt.ic_right) |ic| {
                        icons.draw(u.dl(), ic, v2(x + isz * 0.5, cy), isz, cols.fg);
                    }
                }
                if (hit.hovered) if (bt.tooltip) |tip| setTooltipPending(u, r, tip);
                const k_act = !bt.disabled and self.focus.focused_key == node.key and (u.input.key_enter or u.input.isKeyPressed(.space));
                if ((hit.clicked or k_act) and !bt.loading and !bt.disabled) {
                    if (bt.on_click) |cb| cb(bt.ctx);
                }
            },
            .icon_button => |ib| {
                const hit = self.nodeHit(node.key, r, ib.disabled, in_overlay, u);
                const hover_t = u.anim.toggle(node.key, 1, hit.hovered, u.theme.motion.fast);
                const press_t = u.anim.toggle(node.key, 2, hit.held, u.theme.motion.fast * 1.4);
                const active_t = u.anim.toggle(node.key, 4, ib.active, u.theme.motion.normal);

                const prev_a = u.dl().alpha;
                if (ib.disabled) u.dl().alpha *= 0.48;
                defer u.dl().alpha = prev_a;

                var cols = resolveButtonColors(&u.theme, ib.variant, hover_t, press_t);
                if (active_t > 0.001) {
                    cols.bg = Color.mix(cols.bg, p.accent.withAlpha(0.16), active_t);
                    cols.fg = Color.mix(cols.fg, p.accent, active_t);
                }
                const br = r.expand(-press_t * 1.0);
                const rounding = u.theme.radius.md;
                u.dl().rectFilled(br, cols.bg, rounding);
                u.dl().rectStroke(br, cols.border, rounding, 1);
                icons.draw(u.dl(), ib.ic, br.center(), controlIconSize(ib.size) + 1, cols.fg);
                if (hit.hovered) if (ib.tooltip) |tip| setTooltipPending(u, r, tip);
                if (hit.clicked and !ib.disabled) {
                    if (ib.on_click) |cb| cb(ib.ctx);
                }
            },
            .toggle => |tg| {
                const hit = self.nodeHit(node.key, r, tg.disabled, in_overlay, u);
                const k_act = !tg.disabled and self.focus.focused_key == node.key and (u.input.key_enter or u.input.isKeyPressed(.space));
                const cur_val = if (tg.value_ptr) |vp| vp.* else tg.value;
                var next_val = cur_val;
                if (hit.clicked or k_act) {
                    next_val = !cur_val;
                    if (tg.value_ptr) |vp| vp.* = next_val;
                    if (tg.on_change) |cb| cb(tg.ctx, next_val);
                }
                const on_t = u.anim.spring(node.key, 5, if (next_val) 1.0 else 0.0, 420);
                const tr = Rect.xywh(r.min.x, r.center().y - 10, 36, 20);
                const prev_a = u.dl().alpha;
                if (tg.disabled) u.dl().alpha *= 0.48;
                defer u.dl().alpha = prev_a;
                u.dl().rectFilled(tr, Color.mix(p.border_strong, p.accent, std.math.clamp(on_t, 0, 1)), 10);
                u.dl().circleFilled(v2(tr.min.x + 10 + 16 * std.math.clamp(on_t, 0, 1), tr.center().y), 7.5, Color.white);
                if (tg.label.len > 0) {
                    const ts = u.renderer.measureText(tg.label, .{ .size = u.theme.type.body }, 0);
                    u.dl().text(v2(tr.max.x + 10, r.center().y - ts.y * 0.5), p.text, tg.label, .{ .size = u.theme.type.body }, 0);
                }
            },
            .checkbox => |cb| {
                const hit = self.nodeHit(node.key, r, cb.disabled, in_overlay, u);
                const k_act = !cb.disabled and self.focus.focused_key == node.key and (u.input.key_enter or u.input.isKeyPressed(.space));
                const cur_val = if (cb.value_ptr) |vp| vp.* else cb.value;
                var next_val = cur_val;
                if (hit.clicked or k_act) {
                    next_val = !cur_val;
                    if (cb.value_ptr) |vp| vp.* = next_val;
                    if (cb.on_change) |f| f(cb.ctx, next_val);
                }
                const box = Rect.xywh(r.min.x, r.center().y - 9, 18, 18);
                u.dl().rectFilled(box, if (next_val) p.accent else p.surface_raised, 4);
                u.dl().rectStroke(box, if (next_val) p.accent else p.border_strong, 4, 1);
                if (next_val) icons.draw(u.dl(), .check, box.center(), 13, p.on_accent);
                if (cb.label.len > 0) {
                    const ts = u.renderer.measureText(cb.label, .{ .size = u.theme.type.body }, 0);
                    u.dl().text(v2(box.max.x + 8, r.center().y - ts.y * 0.5), p.text, cb.label, .{ .size = u.theme.type.body }, 0);
                }
            },
            .slider => |sl| {
                const thumb_r: f32 = 8;
                const x0 = r.min.x + thumb_r;
                const x1 = r.max.x - thumb_r;
                const track = Rect.xywh(x0, r.center().y - 2, @max(x1 - x0, 1), 4);
                const hit = self.nodeHit(node.key, r, sl.disabled, in_overlay, u);
                var val = if (sl.value_ptr) |vp| vp.* else sl.value;
                const range = sl.max - sl.min;
                if (hit.held and range != 0) {
                    const frac = std.math.clamp((u.input.mouse_pos.x - track.min.x) / @max(track.w(), 1), 0, 1);
                    var nv = sl.min + frac * range;
                    if (sl.step > 0) nv = sl.min + @round((nv - sl.min) / sl.step) * sl.step;
                    nv = std.math.clamp(nv, @min(sl.min, sl.max), @max(sl.min, sl.max));
                    if (nv != val) {
                        val = nv;
                        if (sl.value_ptr) |vp| vp.* = nv;
                        if (sl.on_change) |f| f(sl.ctx, nv);
                    }
                }
                const prev_a = u.dl().alpha;
                if (sl.disabled) u.dl().alpha *= 0.48;
                defer u.dl().alpha = prev_a;
                const frac = if (range != 0) std.math.clamp((val - sl.min) / range, 0, 1) else 0;
                u.dl().rectFilled(track, p.border_strong, 2);
                u.dl().rectFilled(Rect.xywh(track.min.x, track.min.y, track.w() * frac, 4), p.accent, 2);
                u.dl().circleFilled(v2(track.min.x + track.w() * frac, track.center().y), 7, Color.white);
                u.dl().circleFilled(v2(track.min.x + track.w() * frac, track.center().y), 3, p.accent);
            },
            .slider_int => |sl| {
                const thumb_r: f32 = 8;
                const x0 = r.min.x + thumb_r;
                const x1 = r.max.x - thumb_r;
                const track = Rect.xywh(x0, r.center().y - 2, @max(x1 - x0, 1), 4);
                const hit = self.nodeHit(node.key, r, sl.disabled, in_overlay, u);
                var val = sl.value;
                const fmin: f32 = @floatFromInt(sl.min);
                const fmax: f32 = @floatFromInt(sl.max);
                const fstep: f32 = @floatFromInt(@max(sl.step, 1));
                const range = fmax - fmin;
                if (hit.held and range != 0) {
                    const frac = std.math.clamp((u.input.mouse_pos.x - track.min.x) / @max(track.w(), 1), 0, 1);
                    var nv = fmin + frac * range;
                    nv = fmin + @round((nv - fmin) / fstep) * fstep;
                    const iv: i32 = std.math.clamp(@as(i32, @intFromFloat(@round(nv))), sl.min, sl.max);
                    if (iv != val) {
                        val = iv;
                        if (sl.on_change) |f| f(sl.ctx, iv);
                    }
                }
                const prev_a = u.dl().alpha;
                if (sl.disabled) u.dl().alpha *= 0.48;
                defer u.dl().alpha = prev_a;
                const frac = if (range != 0) std.math.clamp((@as(f32, @floatFromInt(val)) - fmin) / range, 0, 1) else 0;
                u.dl().rectFilled(track, p.border_strong, 2);
                u.dl().rectFilled(Rect.xywh(track.min.x, track.min.y, track.w() * frac, 4), p.accent, 2);
                u.dl().circleFilled(v2(track.min.x + track.w() * frac, track.center().y), 7, Color.white);
                u.dl().circleFilled(v2(track.min.x + track.w() * frac, track.center().y), 3, p.accent);
            },
            .segmented => |sg| if (sg.items.len > 0) {
                const t = &u.theme;
                const inner_pad: f32 = 3;
                const seg_w = (r.w() - inner_pad * 2) / @as(f32, @floatFromInt(sg.items.len));
                const style: ui.TextStyle = .{ .size = text_input.textSizePx(t, controlTextSize(sg.size)), .weight = .medium };
                u.dl().rectFilled(r, p.bg_subtle, t.radius.md);
                u.dl().rectStroke(r, p.border, t.radius.md, 1);

                const cur_idx = @min(sg.index, sg.items.len - 1);
                const ind_x = u.anim.spring(node.key, 7, @floatFromInt(cur_idx), 300);
                const ind = Rect.fromSize(v2(r.min.x + inner_pad + seg_w * ind_x, r.min.y + inner_pad), v2(seg_w, r.h() - inner_pad * 2));
                u.dl().shadow(ind, t.radius.sm, p.shadow.fade(0.45), 4, 1);
                u.dl().rectFilled(ind, if (t.dark) p.surface_raised.lighten(0.04) else p.surface, t.radius.sm);
                u.dl().rectStroke(ind, p.border_strong.fade(0.6), t.radius.sm, 1);

                for (sg.items, 0..) |item, i| {
                    const fi: f32 = @floatFromInt(i);
                    const seg = Rect.fromSize(v2(r.min.x + inner_pad + seg_w * fi, r.min.y + inner_pad), v2(seg_w, r.h() - inner_pad * 2));
                    const seg_key = node.key ^ ((@as(u64, i) + 1) *% 0x9E3779B97F4A7C15);
                    const hit = self.nodeHit(seg_key, seg, false, in_overlay, u);
                    const sel = i == cur_idx;
                    const active_t = u.anim.toggle(seg_key, 1, sel, t.motion.fast);
                    const fg = Color.mix(if (hit.hovered) p.text else p.text_muted, p.text, active_t);
                    const ts = u.renderer.measureText(item, style, 0);
                    u.dl().text(v2(seg.center().x - ts.x * 0.5, seg.center().y - ts.y * 0.5), fg, item, style, 0);
                    if (hit.clicked and i != cur_idx) {
                        if (sg.on_change) |cb| cb(sg.ctx, i);
                    }
                }
            },
            .text_field => |tf| {
                text_input.paintField(self, node.key, r, tf, in_overlay, u);
            },
            .text_area => |ta| {
                text_input.paintArea(self, node.key, r, ta, in_overlay, u);
            },
            .badge => |bg| {
                const col = u.theme.tone(bg.tone);
                const rounding = r.h() * 0.5;
                u.dl().rectFilled(r, if (bg.solid) col else col.withAlpha(0.16), rounding);
                if (!bg.solid) u.dl().rectStroke(r, col.withAlpha(0.22), rounding, 1);
                const fg = if (bg.solid) col.contrastText() else col;
                const ts = u.renderer.measureText(bg.label, .{ .size = u.theme.type.caption, .weight = .medium }, 0);
                var tx = r.min.x + 8;
                if (bg.dot) {
                    u.dl().circleFilled(v2(r.min.x + 10, r.center().y), 3, fg);
                    tx += 9;
                } else {
                    tx = r.center().x - ts.x * 0.5;
                }
                u.dl().text(v2(tx, r.center().y - ts.y * 0.5), fg, bg.label, .{ .size = u.theme.type.caption, .weight = .medium }, 0);
            },
            .progress => |pr| {
                const v = std.math.clamp(pr.value, 0, 1);
                u.dl().rectFilled(r, p.border, r.h() * 0.5);
                if (v > 0) u.dl().rectFilled(Rect.xywh(r.min.x, r.min.y, r.w() * v, r.h()), u.theme.tone(pr.tone), r.h() * 0.5);
            },
            .spinner => |sp| {
                drawSpinnerAt(u, r.center(), sp.size * 0.42, u.theme.tone(sp.tone));
            },
            .avatar => |av| {
                chat_mod.drawAvatarRect(u, r, av.name, av.image, av.color, av.status);
            },
            .image_box => |im| {
                if (im.image_id != 0) u.dl().image(r, im.image_id, im.rounding, im.alpha);
            },
            .qr_code => |qr| {
                chat_mod.paintQr(u, r, qr);
            },
            .divider => {
                u.dl().line(v2(r.min.x, r.center().y), v2(r.max.x, r.center().y), p.border, 1);
            },
            .divider_text => |dt| {
                const style: ui.TextStyle = .{ .size = u.theme.type.caption, .weight = .medium };
                const ts = u.renderer.measureText(dt.str, style, 0);
                const y = r.center().y;
                const tx = r.min.x + (r.w() - ts.x) * 0.5;
                u.dl().line(v2(r.min.x, y), v2(tx - 10, y), p.border, 1);
                u.dl().line(v2(tx + ts.x + 10, y), v2(r.max.x, y), p.border, 1);
                u.dl().text(v2(tx, y - ts.y * 0.5), p.text_faint, dt.str, style, 0);
            },
            .dialog => |dlg| {
                const prev_ov = u.using_overlay;
                u.using_overlay = true;
                defer u.using_overlay = prev_ov;
                const screen = Rect.xywh(0, 0, u.viewport.x, u.viewport.y);
                u.dl().rectFilled(screen, p.scrim, 0);
                const t = &u.theme;
                u.dl().shadow(r, t.radius.xl, p.shadow.fade(0.85), 28, 10);
                u.dl().rectFilled(r, p.surface, t.radius.xl);
                u.dl().rectStroke(r, p.border_strong, t.radius.xl, 1);

                const pad: f32 = 24;
                const inner_w = @max(r.w() - pad * 2, 120);
                var ty = r.min.y + pad;
                const title_st: ui.TextStyle = .{ .size = t.type.heading, .weight = .semibold };
                const title_sz = u.renderer.measureText(dlg.title, title_st, inner_w);
                u.dl().text(v2(r.min.x + pad, ty), p.text, dlg.title, title_st, inner_w);
                ty += title_sz.y + 6;
                if (dlg.description) |desc| {
                    const desc_st: ui.TextStyle = .{ .size = t.type.body, .weight = .regular, .wrap = true };
                    u.dl().text(v2(r.min.x + pad, ty), p.text_muted, desc, desc_st, inner_w);
                }

                var c = node.first_child;
                while (c.isValid()) {
                    self.paintNode(c, u, true);
                    const cn = self.getConst(c) orelse break;
                    c = cn.next_sibling;
                }
                const click_scrim = dlg.close_on_scrim and u.input.mouse_pressed and !r.contains(u.input.mouse_pos);
                if (u.input.key_escape or click_scrim) {
                    if (dlg.on_close) |cb| cb(dlg.ctx);
                }
                return;
            },
            .popover => |pop| {
                const prev_ov = u.using_overlay;
                u.using_overlay = true;
                defer u.using_overlay = prev_ov;
                const t = &u.theme;
                u.dl().shadow(r, t.radius.md, p.shadow.fade(0.75), 14, 4);
                u.dl().rectFilled(r, p.surface_raised, t.radius.md);
                u.dl().rectStroke(r, p.border_strong, t.radius.md, 1);

                var c = node.first_child;
                while (c.isValid()) {
                    self.paintNode(c, u, true);
                    const cn = self.getConst(c) orelse break;
                    c = cn.next_sibling;
                }
                const outside = u.input.mouse_pressed and !r.contains(u.input.mouse_pos) and !pop.anchor.contains(u.input.mouse_pos);
                if (u.input.key_escape or outside) {
                    if (pop.on_close) |cb| cb(pop.ctx);
                }
                return;
            },
            .menu_label => |ml| {
                u.dl().text(v2(r.min.x + 8, r.min.y + 4), p.text_faint, ml.title, .{ .size = u.theme.type.caption, .weight = .semibold }, 0);
            },
            .menu_item => |mi| {
                const hit = self.nodeHit(node.key, r, mi.disabled, in_overlay, u);
                const hover_t = u.anim.toggle(node.key, 1, hit.hovered, u.theme.motion.fast);
                const prev_a = u.dl().alpha;
                if (mi.disabled) u.dl().alpha *= 0.45;
                defer u.dl().alpha = prev_a;
                const fg = if (mi.danger) p.danger else p.text;
                u.dl().rectFilled(r, (if (mi.danger) p.danger else p.text).withAlpha(0.08 * hover_t), u.theme.radius.sm);
                var x = r.min.x + 10;
                if (mi.ic) |ic| {
                    icons.draw(u.dl(), ic, v2(x + 7, r.center().y), 15, if (mi.danger) p.danger else p.text_muted);
                    x += 24;
                }
                const style: ui.TextStyle = .{ .size = u.theme.type.label, .weight = .regular };
                const ts = u.renderer.measureText(mi.label, style, 0);
                u.dl().text(v2(x, r.center().y - ts.y * 0.5), fg, mi.label, style, 0);
                if (mi.shortcut) |sc| {
                    const sc_style: ui.TextStyle = .{ .size = u.theme.type.caption, .weight = .regular, .mono = true };
                    const sc_ts = u.renderer.measureText(sc, sc_style, 0);
                    u.dl().text(v2(r.max.x - sc_ts.x - 8, r.center().y - sc_ts.y * 0.5), p.text_faint, sc, sc_style, 0);
                }
                if (hit.clicked and !mi.disabled) {
                    if (mi.on_click) |cb| cb(mi.ctx);
                }
            },
            .menu_separator => {
                u.dl().line(v2(r.min.x + 4, r.center().y), v2(r.max.x - 4, r.center().y), p.border, 1);
            },
            .overlay_layer => |ol| {
                const prev_ov = u.using_overlay;
                u.using_overlay = true;
                defer u.using_overlay = prev_ov;
                var c = node.first_child;
                while (c.isValid()) {
                    self.paintNode(c, u, true);
                    const cn = self.getConst(c) orelse break;
                    c = cn.next_sibling;
                }
                if (u.input.key_escape) {
                    if (ol.on_escape) |cb| cb(ol.ctx);
                }
                if (ol.on_backdrop_click) |cb| {
                    if (u.input.mouse_pressed and self.hot_key == 0) cb(ol.ctx);
                }
                return;
            },
            .conv_row => |cr| {
                chat_mod.paintConvRow(self, node.key, r, cr, in_overlay, u);
            },
            .msg_bubble => |mb| {
                chat_mod.paintBubble(self, node.key, r, mb, in_overlay, u);
            },
            .time_divider => |td| {
                const style: ui.TextStyle = .{ .size = u.theme.type.caption, .weight = .medium };
                const ts = u.renderer.measureText(td.str, style, 0);
                const pill = Rect.xywh(r.center().x - ts.x * 0.5 - 10, r.min.y + 4, ts.x + 20, ts.y + 6);
                u.dl().rectFilled(pill, p.surface_raised.withAlpha(0.75), pill.h() * 0.5);
                u.dl().text(v2(pill.min.x + 10, pill.min.y + 3), p.text_faint, td.str, style, 0);
            },
            .sys_notice => |sn| {
                const style: ui.TextStyle = .{ .size = u.theme.type.caption, .weight = .regular };
                const ts = u.renderer.measureText(sn.str, style, 0);
                u.dl().text(v2(r.center().x - ts.x * 0.5, r.min.y + 4), p.text_faint, sn.str, style, 0);
                const hit_r = Rect.xywh(r.center().x - (ts.x + 16) * 0.5, r.min.y, ts.x + 16, r.h());
                if (!self.isInputBlocked(in_overlay, u) and u.input.mouse_right_pressed and hit_r.contains(u.input.mouse_pos)) {
                    if (sn.on_right_click) |cb| cb(sn.ctx, hit_r, u.input.mouse_pos);
                }
            },
            .im_region => |im| {
                u.dl().pushClip(r);
                im.draw_fn(im.ctx, r);
                u.dl().popClip();
            },
            .drag_source => |ds| {
                if (!self.isInputBlocked(in_overlay, u) and r.contains(u.input.mouse_pos) and u.input.mouse_pressed) {
                    self.drag.beginCandidate(ds.tag, ds.payload_id, ds.label, u.input.mouse_pos);
                }
            },
            .drop_target => |dt| {
                const can_drop = self.drag.active and std.mem.eql(u8, self.drag.tag(), dt.accept_tag) and r.contains(u.input.mouse_pos);
                if (can_drop) {
                    u.dl().rectStroke(r, p.accent, u.theme.radius.md, 2);
                    if (self.dropped_this_frame) {
                        if (dt.on_drop) |cb| cb(dt.ctx, self.drag.tag(), self.drag.payload_id);
                    }
                }
            },
            else => {},
        }

        if (self.focus.focused_key == node.key and node.focusable and node.payload != .text_field and node.payload != .text_area) {
            u.dl().focusRing(r, u.theme.radius.md, p.accent, 0.85);
        }
        if (self.inspector_hovered_key == node.key and node.key != 0) {
            u.dl().rectStroke(r, Color.hex(0x38BDF8), 2, 1.5);
        }

        var c = node.first_child;
        while (c.isValid()) {
            self.paintNode(c, u, in_overlay);
            const cn = self.getConst(c) orelse break;
            c = cn.next_sibling;
        }
    }

    fn paintClipped(self: *RetainedTree, nid: NodeId, clip: Rect, in_overlay: bool, u: *ui.UiContext) void {
        const prev_clip = self.paint_clip;
        self.paint_clip = if (prev_clip) |pc| Rect{
            .min = v2(@max(pc.min.x, clip.min.x), @max(pc.min.y, clip.min.y)),
            .max = v2(@min(pc.max.x, clip.max.x), @min(pc.max.y, clip.max.y)),
        } else clip;
        u.dl().pushClip(clip);
        self.paintNode(nid, u, in_overlay);
        u.dl().popClip();
        self.paint_clip = prev_clip;
    }

    pub fn nodeHit(self: *RetainedTree, key: u64, r: Rect, disabled: bool, in_overlay: bool, u: *ui.UiContext) ui.UiContext.HitResult {
        return self.nodeHitCustom(key, r, disabled, in_overlay, .hand, u);
    }

    pub fn nodeHitCustom(
        self: *RetainedTree,
        key: u64,
        r: Rect,
        disabled: bool,
        in_overlay: bool,
        cursor: ui.CursorKind,
        u: *ui.UiContext,
    ) ui.UiContext.HitResult {
        const blocked = self.isInputBlocked(in_overlay, u);
        const hovered = !disabled and !blocked and r.contains(u.input.mouse_pos) and (self.active_key == 0 or self.active_key == key);
        if (hovered) {
            self.hot_key = key;
            u.cursor_kind = cursor;
            if (u.input.mouse_pressed) {
                self.active_key = key;
                self.focus.focused_key = key;
                u.focused_id = 0;
            }
        }
        const held = !disabled and !blocked and self.active_key == key and u.input.mouse_down;
        const clicked = !disabled and !blocked and self.active_key == key and u.input.mouse_released and r.contains(u.input.mouse_pos);
        return .{ .id = key, .hovered = hovered, .held = held, .clicked = clicked, .focused = self.focus.focused_key == key };
    }
};

fn gridColumnWidth(total: f32, columns: u32, gap: f32) f32 {
    const n: f32 = @floatFromInt(columns);
    return @max((total - gap * (n - 1)) / n, 0);
}

fn controlPadX(size: widgets.ControlSize) f32 {
    return switch (size) {
        .sm => 10,
        .md => 14,
        .lg => 18,
    };
}

fn controlIconSize(size: widgets.ControlSize) f32 {
    return switch (size) {
        .sm => 14,
        .md => 16,
        .lg => 18,
    };
}

fn controlTextSize(size: widgets.ControlSize) widgets.TextSize {
    return switch (size) {
        .sm => .label,
        .md => .body,
        .lg => .title,
    };
}

const ButtonColors = struct { bg: Color, fg: Color, border: Color };

fn resolveButtonColors(t: *const ui.Theme, variant: widgets.Variant, hover: f32, press: f32) ButtonColors {
    const p = &t.palette;
    return switch (variant) {
        .primary => .{
            .bg = p.accent.lighten(0.08 * hover).darken(0.10 * press),
            .fg = p.on_accent,
            .border = Color.transparent,
        },
        .secondary => .{
            .bg = Color.mix(p.surface_raised, p.border_strong, hover * 0.55).darken(0.05 * press),
            .fg = p.text,
            .border = p.border,
        },
        .outline => .{
            .bg = p.text.withAlpha(0.05 * hover + 0.04 * press),
            .fg = p.text,
            .border = Color.mix(p.border_strong, p.text_faint, hover),
        },
        .ghost => .{
            .bg = p.text.withAlpha(0.07 * hover + 0.05 * press),
            .fg = Color.mix(p.text_muted, p.text, hover),
            .border = Color.transparent,
        },
        .soft => .{
            .bg = p.accent.withAlpha(0.14 + 0.08 * hover + 0.06 * press),
            .fg = if (t.dark) p.accent.lighten(0.25) else p.accent.darken(0.1),
            .border = Color.transparent,
        },
        .danger => .{
            .bg = p.danger.lighten(0.08 * hover).darken(0.12 * press),
            .fg = p.danger.contrastText(),
            .border = Color.transparent,
        },
    };
}

fn drawSpinnerAt(u: *ui.UiContext, center: Vec2, radius: f32, col: Color) void {
    const phase = u.anim.loop(0.9);
    const a0 = phase * std.math.tau;
    const sweep = std.math.pi * (0.6 + 0.4 * @sin(phase * std.math.tau));
    const th = @max(radius * 0.22, 1.5);
    u.dl().circleStroke(center, radius, col.fade(0.18), th);
    u.dl().arc(center, radius, a0, a0 + sweep, col, th);
}

fn setTooltipPending(u: *ui.UiContext, anchor: Rect, text_str: []const u8) void {
    var tp: ui.TooltipPending = .{ .anchor = anchor };
    const n = @min(text_str.len, tp.text_buf.len);
    @memcpy(tp.text_buf[0..n], text_str[0..n]);
    tp.text_len = n;
    u.tooltip_pending = tp;
}

test "RetainedTree event bubbling and stopPropagation" {
    const gpa = std.testing.allocator;
    var tree = RetainedTree.init(gpa);
    defer tree.deinit();

    const Log = struct {
        count: usize = 0,
        order: [8]u8 = undefined,
        stop_at_child: bool = false,
        fn onParent(raw: ?*anyopaque, ev: *PointerEvent) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.order[self.count] = if (ev.phase == .capture) 'P' else 'p';
            self.count += 1;
        }
        fn onChild(raw: ?*anyopaque, ev: *PointerEvent) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.order[self.count] = 'C';
            self.count += 1;
            if (self.stop_at_child) ev.stop_propagation = true;
        }
    };

    var log: Log = .{};
    const root_id = try tree.allocNode(1, .root);
    const parent_id = try tree.allocNode(2, .{ .column = .{} });
    const child_id = try tree.allocNode(3, .{ .sized_box = .{ .width = 100, .height = 40 } });
    tree.appendChild(root_id, parent_id);
    tree.appendChild(parent_id, child_id);
    tree.root_id = root_id;

    tree.getMut(parent_id).?.on_pointer = Log.onParent;
    tree.getMut(parent_id).?.handler_ctx = &log;
    tree.getMut(child_id).?.on_pointer = Log.onChild;
    tree.getMut(child_id).?.handler_ctx = &log;

    var ev: PointerEvent = .{ .kind = .down, .pos = v2(10, 10) };
    tree.dispatchPointer(child_id, &ev);
    try std.testing.expectEqualStrings("PCp", log.order[0..log.count]);

    log.count = 0;
    log.stop_at_child = true;
    var ev2: PointerEvent = .{ .kind = .down, .pos = v2(10, 10) };
    tree.dispatchPointer(child_id, &ev2);
    try std.testing.expectEqualStrings("PC", log.order[0..log.count]);
}

test "FocusManager Tab and Shift+Tab wrapping" {
    const gpa = std.testing.allocator;
    var tree = RetainedTree.init(gpa);
    defer tree.deinit();

    const root_id = try tree.allocNode(1, .root);
    const b1 = try tree.allocNode(10, .divider);
    const b2 = try tree.allocNode(20, .divider);
    tree.getMut(b1).?.focusable = true;
    tree.getMut(b2).?.focusable = true;
    tree.appendChild(root_id, b1);
    tree.appendChild(root_id, b2);
    tree.root_id = root_id;

    tree.focus.collect(&tree, root_id);
    tree.focus.step(&tree, false);
    try std.testing.expectEqual(@as(u64, 10), tree.focus.focused_key);
    tree.focus.step(&tree, false);
    try std.testing.expectEqual(@as(u64, 20), tree.focus.focused_key);
    tree.focus.step(&tree, false);
    try std.testing.expectEqual(@as(u64, 10), tree.focus.focused_key);
    tree.focus.step(&tree, true);
    try std.testing.expectEqual(@as(u64, 20), tree.focus.focused_key);
}

test "RetainedTree handles >128 children without truncation" {
    const gpa = std.testing.allocator;
    var tree = RetainedTree.init(gpa);
    defer tree.deinit();

    const root_id = try tree.allocNode(1, .root);
    const col_id = try tree.allocNode(2, .{ .column = .{} });
    tree.appendChild(root_id, col_id);
    tree.root_id = root_id;

    var i: usize = 0;
    while (i < 200) : (i += 1) {
        const cid = try tree.allocNode(@as(u64, i + 10), .{ .sized_box = .{ .width = 100, .height = 20 } });
        tree.appendChild(col_id, cid);
    }
    tree.positionNode(root_id, Rect.xywh(0, 0, 200, 6000));
    try std.testing.expectEqual(@as(usize, 202), tree.nodeCount());
    try std.testing.expect(tree.hitTest(root_id, v2(50, 50)) != null);
}

test "RetainedTree state pointers stay valid while new states are added" {
    var tree = RetainedTree.init(std.testing.allocator);
    defer tree.deinit();

    const first = tree.stateOf(1);
    first.scroll_y = 42;
    var k: u64 = 2;
    while (k < 2000) : (k += 1) _ = tree.stateOf(k);

    try std.testing.expectEqual(first, tree.stateOf(1));
    try std.testing.expectEqual(@as(f32, 42), first.scroll_y);
}

test "a modal host blocks the nodes painted before it" {
    var tree = RetainedTree.init(std.testing.allocator);
    defer tree.deinit();
    const Noop = struct {
        fn paint(_: *anyopaque, _: Rect) void {}
    };
    var dummy: u8 = 0;
    const root_id = try tree.allocNode(1, .root);
    const host_id = try tree.allocNode(2, .{ .host = .{ .ctx = &dummy, .paint = Noop.paint, .modal = true } });
    tree.appendChild(root_id, host_id);
    tree.root_id = root_id;

    tree.collectOverlays(root_id);
    try std.testing.expect(tree.has_modal_overlay);
}

test "RetainedTree delivers a click when press and release are in separate frames" {
    const gpa = std.testing.allocator;
    var u = ui.UiContext.init(gpa, undefined, @import("../theme.zig").presets.midnight);
    defer u.deinit();
    const prev_ctx = ui.ctx;
    ui.ctx = &u;
    defer ui.ctx = prev_ctx;

    var tree = RetainedTree.init(gpa);
    defer tree.deinit();
    const Count = struct {
        fn onClick(raw: ?*anyopaque) void {
            const n: *u32 = @ptrCast(@alignCast(raw.?));
            n.* += 1;
        }
    };
    var clicks: u32 = 0;
    const root_id = try tree.allocNode(1, .root);
    const target = try tree.allocNode(2, .{ .clickable = .{ .ctx = &clicks, .on_click = Count.onClick } });
    tree.appendChild(root_id, target);
    tree.root_id = root_id;
    const viewport = Rect.xywh(0, 0, 100, 100);

    u.input.mouse_pos = v2(50, 50);
    u.input.mouse_down = true;
    u.input.mouse_pressed = true;
    tree.layoutAndPaint(viewport);
    u.input.endFrame();

    u.input.mouse_down = false;
    u.input.mouse_released = true;
    tree.layoutAndPaint(viewport);

    try std.testing.expectEqual(@as(u32, 1), clicks);
    try std.testing.expectEqual(@as(u64, 0), tree.active_key);
}
