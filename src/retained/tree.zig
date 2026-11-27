//! Retained widget tree core: generational NodeId pool, persistent per-key state,
//! BoxConstraints layout engine, Capture->Target->Bubble event bubbling,
//! FocusManager (Tab/Shift+Tab + FocusTrap), and internal DragDropManager.
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const icons = @import("../icons.zig");
const textedit = @import("../textedit.zig");
const clipboard = @import("../clipboard.zig");
const layout_mod = @import("layout.zig");
const style_mod = @import("style.zig");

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

pub const PersistentState = struct {
    scroll_x: f32 = 0,
    scroll_y: f32 = 0,
    split_ratio: ?f32 = null,
    caret: usize = 0,
    anchor: usize = 0,
    edit_scroll: f32 = 0,
};

pub const EventPhase = enum { capture, target, bubble };

pub const PointerKind = enum { move, down, up, dblclick, wheel };

pub const PointerEvent = struct {
    kind: PointerKind,
    pos: Vec2,
    wheel_y: f32 = 0,
    button: u8 = 0, // 0=left, 1=right, 2=middle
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

pub const PointerHandler = *const fn (?*anyopaque, *PointerEvent) void;
pub const KeyHandler = *const fn (?*anyopaque, *KeyEvent) void;
pub const ClickHandler = *const fn (?*anyopaque) void;
pub const BoolHandler = *const fn (?*anyopaque, bool) void;
pub const FloatHandler = *const fn (?*anyopaque, f32) void;
pub const DropHandler = *const fn (?*anyopaque, []const u8, u64) void;
pub const ImRegionFn = *const fn (?*anyopaque, Rect) void;
pub const VirtualItemFn = *const fn (?*anyopaque, usize, Rect) void;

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
    toggle,
    checkbox,
    slider,
    text_field,
    badge,
    progress,
    divider,
    im_region,
    drag_source,
    drop_target,
    style_scope,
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
    sized_box: struct { width: ?f32 = null, height: ?f32 = null },
    container: struct {
        bg: ?Color = null,
        border: ?Color = null,
        rounding: f32 = 8,
        padding: layout_mod.EdgeInsets = .{},
    },
    card: struct { padding: f32 = 16, elevated: bool = true },
    split: struct {
        axis: layout_mod.Axis = .horizontal,
        ratio_ptr: ?*f32 = null,
        initial_ratio: f32 = 0.28,
        min_first: f32 = 120,
        min_second: f32 = 120,
        thickness: f32 = 6,
    },
    scroll: struct { padding: f32 = 0, horizontal: bool = false },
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
    },
    icon: struct { ic: icons.Icon, size: f32 = 18, color: ?Color = null },
    button: struct {
        label: []const u8,
        variant: @import("../widgets.zig").Variant = .secondary,
        ic: ?icons.Icon = null,
        disabled: bool = false,
        ctx: ?*anyopaque = null,
        on_click: ?ClickHandler = null,
    },
    toggle: struct {
        label: []const u8,
        value: *bool,
        ctx: ?*anyopaque = null,
        on_change: ?BoolHandler = null,
    },
    checkbox: struct {
        label: []const u8,
        value: *bool,
        ctx: ?*anyopaque = null,
        on_change: ?BoolHandler = null,
    },
    slider: struct {
        label: []const u8,
        value: *f32,
        min: f32,
        max: f32,
        ctx: ?*anyopaque = null,
        on_change: ?FloatHandler = null,
    },
    text_field: struct {
        buf: []u8,
        placeholder: []const u8 = "",
        password: bool = false,
    },
    badge: struct { label: []const u8, tone: ui.Tone = .neutral },
    progress: struct { value: f32, height: f32 = 6 },
    divider: void,
    im_region: struct { ctx: ?*anyopaque = null, draw_fn: ImRegionFn },
    drag_source: struct { tag: []const u8, payload_id: u64, label: []const u8 },
    drop_target: struct {
        accept_tag: []const u8,
        ctx: ?*anyopaque = null,
        on_drop: ?DropHandler = null,
    },
    style_scope: struct { override: style_mod.StyleOverride },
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
            return was_active; // true = dropped this frame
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
    states: std.AutoHashMap(u64, PersistentState),
    root_id: NodeId = NodeId.invalid,
    dirty: @import("signal.zig").DirtyFlag = .{},
    focus: FocusManager = .{},
    drag: DragDropManager = .{},
    style_stack: style_mod.StyleStack = .{},
    active_key: u64 = 0,
    hot_key: u64 = 0,
    dropped_this_frame: bool = false,
    inspector_hovered_key: u64 = 0,

    pub fn init(gpa: Allocator) RetainedTree {
        return .{
            .allocator = gpa,
            .arena = std.heap.ArenaAllocator.init(gpa),
            .states = std.AutoHashMap(u64, PersistentState).init(gpa),
        };
    }

    pub fn deinit(self: *RetainedTree) void {
        self.focus.deinit(self.allocator);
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
        if (!gop.found_existing) gop.value_ptr.* = .{};
        return gop.value_ptr;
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

    /// Hit-tests deepest visible node containing `pos` (front-to-back order).
    pub fn hitTest(self: *const RetainedTree, nid: NodeId, pos: Vec2) ?NodeId {
        const node = self.getConst(nid) orelse return null;
        if (!node.rect.contains(pos)) return null;

        // Collect children to traverse reverse (last painted = topmost)
        var kids: [128]NodeId = undefined;
        var count: usize = 0;
        var c = node.first_child;
        while (c.isValid() and count < kids.len) {
            kids[count] = c;
            count += 1;
            const cn = self.getConst(c) orelse break;
            c = cn.next_sibling;
        }
        var i: usize = count;
        while (i > 0) {
            i -= 1;
            if (self.hitTest(kids[i], pos)) |hit| return hit;
        }
        return nid;
    }

    fn getConst(self: *const RetainedTree, id: NodeId) ?*const RetainedNode {
        if (!id.isValid() or id.index >= self.nodes.items.len) return null;
        const n = &self.nodes.items[id.index];
        if (!n.alive or n.id.gen != id.gen) return null;
        return n;
    }

    /// Dispatches a PointerEvent along Capture -> Target -> Bubble path.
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

        // 1. Capture (root -> target parent)
        ev.phase = .capture;
        var i: usize = len;
        while (i > 1) {
            i -= 1;
            if (self.getConst(chain[i])) |n| {
                if (n.on_pointer) |h| h(n.handler_ctx, ev);
                if (ev.stop_propagation) return;
            }
        }
        // 2. Target
        ev.phase = .target;
        if (self.getConst(chain[0])) |n| {
            if (n.on_pointer) |h| h(n.handler_ctx, ev);
            if (ev.stop_propagation) return;
        }
        // 3. Bubble (target parent -> root)
        ev.phase = .bubble;
        for (chain[1..len]) |nid| {
            if (self.getConst(nid)) |n| {
                if (n.on_pointer) |h| h(n.handler_ctx, ev);
                if (ev.stop_propagation) return;
            }
        }
    }

    /// Dispatches a KeyEvent along Capture -> Target -> Bubble path.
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

    // ---- Layout & Paint Execution ----

    pub fn layoutAndPaint(self: *RetainedTree, viewport_rect: Rect) void {
        const u = ui.get();
        if (!self.root_id.isValid()) return;

        self.hot_key = 0;
        if (!u.input.mouse_down and self.active_key != 0) self.active_key = 0;
        self.dropped_this_frame = self.drag.update(u.input.mouse_pos, u.input.mouse_down);

        // 1. Measure & Layout Pass
        const root_cs = layout_mod.BoxConstraints.tight(viewport_rect.w(), viewport_rect.h());
        _ = self.measureNode(self.root_id, root_cs, u);
        self.positionNode(self.root_id, viewport_rect);

        // 2. Focus ring collection & Tab handling
        const focus_start = self.focus.trap_root orelse self.root_id;
        self.focus.collect(self, focus_start);
        if (u.input.key_tab and u.focused_id == 0) {
            self.focus.step(self, u.input.shift_down);
        }

        // 3. Pointer bubbling dispatch when mouse event occurs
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

        // 4. Paint Pass
        self.paintNode(self.root_id, u);

        // 5. Drag Ghost Overlay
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
            .expanded, .align_box => blk: {
                const c = node.first_child;
                if (c.isValid()) {
                    const csz = self.measureNode(c, cs, u);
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
                const tight_cs: layout_mod.BoxConstraints = .{
                    .min_w = sb.width orelse cs.min_w,
                    .max_w = sb.width orelse cs.max_w,
                    .min_h = sb.height orelse cs.min_h,
                    .max_h = sb.height orelse cs.max_h,
                };
                const csz = if (node.first_child.isValid()) self.measureNode(node.first_child, tight_cs, u) else v2(sb.width orelse 0, sb.height orelse 0);
                break :blk cs.constrain(v2(sb.width orelse csz.x, sb.height orelse csz.y));
            },
            .container => |ct| blk: {
                const inner_cs = cs.deflate(ct.padding);
                const csz = if (node.first_child.isValid()) self.measureNode(node.first_child, inner_cs, u) else v2(0, 0);
                break :blk cs.constrain(v2(csz.x + ct.padding.horizontal(), csz.y + ct.padding.vertical()));
            },
            .card => |cd| blk: {
                const ins = layout_mod.EdgeInsets.all(cd.padding);
                const inner_cs = cs.deflate(ins);
                const csz = if (node.first_child.isValid()) self.measureNode(node.first_child, inner_cs, u) else v2(0, 0);
                break :blk cs.constrain(v2(csz.x + ins.horizontal(), csz.y + ins.vertical()));
            },
            .wrap => |wr| blk: {
                var sizes: [128]Vec2 = undefined;
                var positions: [128]Vec2 = undefined;
                var count: usize = 0;
                const max_w = if (cs.hasBoundedW()) cs.max_w else 600;
                var c = node.first_child;
                while (c.isValid() and count < sizes.len) {
                    sizes[count] = self.measureNode(c, layout_mod.BoxConstraints.loose(max_w, cs.max_h), u);
                    count += 1;
                    const cn = self.getConst(c) orelse break;
                    c = cn.next_sibling;
                }
                const total = layout_mod.solveWrap(max_w, wr.spacing, wr.run_spacing, sizes[0..count], positions[0..count]);
                break :blk cs.constrain(total);
            },
            .split, .scroll, .virtual_list, .im_region => cs.biggest(),
            .positioned, .drag_source, .drop_target, .style_scope => blk: {
                const csz = if (node.first_child.isValid()) self.measureNode(node.first_child, cs, u) else v2(0, 0);
                break :blk cs.constrain(csz);
            },
            .text => |tx| blk: {
                const ts = u.renderer.measureText(tx.str, .{ .size = tx.size, .weight = tx.weight, .mono = tx.mono, .wrap = tx.wrap }, if (tx.wrap and cs.hasBoundedW()) cs.max_w else 0);
                break :blk cs.constrain(ts);
            },
            .icon => |ic| cs.constrain(v2(ic.size, ic.size)),
            .button => |bt| blk: {
                const ts = u.renderer.measureText(bt.label, .{ .size = u.theme.type.body, .weight = .medium }, 0);
                const extra: f32 = if (bt.ic != null) 24 else 0;
                break :blk cs.constrain(v2(ts.x + 28 + extra, u.theme.control_height));
            },
            .toggle => |tg| blk: {
                const ts = u.renderer.measureText(tg.label, .{ .size = u.theme.type.body }, 0);
                break :blk cs.constrain(v2(46 + ts.x, u.theme.control_height));
            },
            .checkbox => |cb| blk: {
                const ts = u.renderer.measureText(cb.label, .{ .size = u.theme.type.body }, 0);
                break :blk cs.constrain(v2(28 + ts.x, u.theme.control_height));
            },
            .slider => cs.constrain(v2(if (cs.hasBoundedW()) @min(cs.max_w, 260) else 200, 44)),
            .text_field => cs.constrain(v2(if (cs.hasBoundedW()) @min(cs.max_w, 280) else 220, u.theme.control_height)),
            .badge => |bg| blk: {
                const ts = u.renderer.measureText(bg.label, .{ .size = u.theme.type.caption, .weight = .medium }, 0);
                break :blk cs.constrain(v2(ts.x + 16, 22));
            },
            .progress => |pr| cs.constrain(v2(if (cs.hasBoundedW()) @min(cs.max_w, 240) else 180, pr.height)),
            .divider => cs.constrain(v2(if (cs.hasBoundedW()) cs.max_w else 100, 1)),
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
        var inputs: [64]layout_mod.FlexChildInput = undefined;
        var outputs: [64]layout_mod.FlexChildOutput = undefined;
        var child_ids: [64]NodeId = undefined;
        var count: usize = 0;

        const child_loose = layout_mod.BoxConstraints{
            .max_w = if (axis == .horizontal) std.math.inf(f32) else cs.max_w,
            .max_h = if (axis == .vertical) std.math.inf(f32) else cs.max_h,
        };

        var c = node.first_child;
        while (c.isValid() and count < inputs.len) {
            const cn = self.getConst(c) orelse break;
            var flex: f32 = 0;
            switch (cn.payload) {
                .expanded => |ex| flex = ex.flex,
                .spacer => |sp| flex = sp.flex,
                else => {},
            }
            const sz = if (flex > 0) v2(0, 0) else self.measureNode(c, child_loose, u);
            inputs[count] = .{ .flex = flex, .intrinsic = sz };
            child_ids[count] = c;
            count += 1;
            c = cn.next_sibling;
        }

        const res = layout_mod.solveFlex(axis, cs, gap, main_align, cross_align, inputs[0..count], outputs[0..count]);
        // Re-measure expanded children with their resolved tight allocation
        for (child_ids[0..count], 0..) |cid, i| {
            if (inputs[i].flex > 0) {
                const tight = layout_mod.BoxConstraints.tight(outputs[i].size.x, outputs[i].size.y);
                _ = self.measureNode(cid, tight, u);
            }
        }
        return res.total_size;
    }

    fn positionNode(self: *RetainedTree, nid: NodeId, rect: Rect) void {
        const node = self.getMut(nid) orelse return;
        node.rect = rect;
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
            .align_box => |al| if (first_child.isValid()) {
                const cn = self.getConst(first_child) orelse return;
                const off = al.alignment.resolve(rect.size(), cn.content_size);
                self.positionNode(first_child, Rect.fromSize(rect.min.add(off), cn.content_size));
            },
            .wrap => |wr| {
                var sizes: [128]Vec2 = undefined;
                var positions: [128]Vec2 = undefined;
                var cids: [128]NodeId = undefined;
                var count: usize = 0;
                var c = first_child;
                while (c.isValid() and count < sizes.len) {
                    const cn = self.getConst(c) orelse break;
                    sizes[count] = cn.content_size;
                    cids[count] = c;
                    count += 1;
                    c = cn.next_sibling;
                }
                _ = layout_mod.solveWrap(rect.w(), wr.spacing, wr.run_spacing, sizes[0..count], positions[0..count]);
                for (cids[0..count], 0..) |cid, i| {
                    self.positionNode(cid, Rect.fromSize(rect.min.add(positions[i]), sizes[i]));
                }
            },
            .stack, .root => {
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
                            self.positionNode(c, Rect.xywh(x, y, @max(w, 0), @max(h, 0)));
                        },
                        else => self.positionNode(c, rect),
                    }
                    c = next_s;
                }
            },
            .split => |sp| {
                const st = self.stateOf(node.key);
                const cur_ratio = if (sp.ratio_ptr) |rp| rp.* else (st.split_ratio orelse sp.initial_ratio);
                const sr = layout_mod.solveSplitPane(rect, sp.axis, cur_ratio, sp.min_first, sp.min_second, sp.thickness);
                if (first_child.isValid()) {
                    const c1 = first_child;
                    const c2 = (self.getConst(c1) orelse return).next_sibling;
                    // Re-measure children for their split pane rectangles
                    _ = self.measureNode(c1, layout_mod.BoxConstraints.tight(sr.first.w(), sr.first.h()), ui.get());
                    self.positionNode(c1, sr.first);
                    if (c2.isValid()) {
                        _ = self.measureNode(c2, layout_mod.BoxConstraints.tight(sr.second.w(), sr.second.h()), ui.get());
                        self.positionNode(c2, sr.second);
                    }
                }
            },
            .scroll => |sc| if (first_child.isValid()) {
                const st = self.stateOf(node.key);
                const child_cs = layout_mod.BoxConstraints{
                    .min_w = if (sc.horizontal) 0 else @max(rect.w() - sc.padding * 2, 0),
                    .max_w = if (sc.horizontal) std.math.inf(f32) else @max(rect.w() - sc.padding * 2, 0),
                    .max_h = std.math.inf(f32),
                };
                const csz = self.measureNode(first_child, child_cs, ui.get());
                const max_y = @max(csz.y + sc.padding * 2 - rect.h(), 0);
                st.scroll_y = std.math.clamp(st.scroll_y, 0, max_y);
                self.positionNode(first_child, Rect.xywh(
                    rect.min.x + sc.padding - st.scroll_x,
                    rect.min.y + sc.padding - st.scroll_y,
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
        var inputs: [64]layout_mod.FlexChildInput = undefined;
        var outputs: [64]layout_mod.FlexChildOutput = undefined;
        var cids: [64]NodeId = undefined;
        var count: usize = 0;

        var c = first_child;
        while (c.isValid() and count < inputs.len) {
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

    fn paintNode(self: *RetainedTree, nid: NodeId, u: *ui.UiContext) void {
        const node = self.getConst(nid) orelse return;
        const r = node.rect;
        const p = &u.theme.palette;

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
            },
            .card => |cd| {
                if (cd.elevated) u.dl().shadow(r, u.theme.radius.lg, p.shadow.fade(0.65), 14, 4);
                u.dl().rectFilled(r, p.surface, u.theme.radius.lg);
                u.dl().rectStroke(r, p.border, u.theme.radius.lg, u.theme.border_width);
            },
            .split => |sp| {
                const st = self.stateOf(node.key);
                const cur_ratio = if (sp.ratio_ptr) |rp| rp.* else (st.split_ratio orelse sp.initial_ratio);
                const sr = layout_mod.solveSplitPane(r, sp.axis, cur_ratio, sp.min_first, sp.min_second, sp.thickness);
                const hit = self.nodeHit(node.key, sr.handle.expand(3), false, u);
                if (hit.hovered or hit.held) {
                    u.cursor_kind = if (sp.axis == .horizontal) .resize_ew else .resize_ns;
                }
                if (hit.held) {
                    const total = @max((if (sp.axis == .horizontal) r.w() else r.h()) - sp.thickness, 1);
                    const pos_rel = if (sp.axis == .horizontal) u.input.mouse_pos.x - r.min.x else u.input.mouse_pos.y - r.min.y;
                    const clamped = layout_mod.solveSplitPane(r, sp.axis, pos_rel / total, sp.min_first, sp.min_second, sp.thickness);
                    st.split_ratio = clamped.ratio;
                    if (sp.ratio_ptr) |rp| rp.* = clamped.ratio;
                    u.anim.markActive();
                }
                if (u.input.mouse_double_clicked and sr.handle.expand(3).contains(u.input.mouse_pos)) {
                    st.split_ratio = sp.initial_ratio;
                    if (sp.ratio_ptr) |rp| rp.* = sp.initial_ratio;
                }
                if (node.first_child.isValid()) {
                    const c1 = node.first_child;
                    u.dl().pushClip(sr.first);
                    self.paintNode(c1, u);
                    u.dl().popClip();
                    if (self.getConst(c1)) |c1n| {
                        if (c1n.next_sibling.isValid()) {
                            u.dl().pushClip(sr.second);
                            self.paintNode(c1n.next_sibling, u);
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
            .scroll => {
                const st = self.stateOf(node.key);
                if (u.input.mouse_wheel != 0 and r.contains(u.input.mouse_pos) and !u.modal_active) {
                    const csz = if (self.getConst(node.first_child)) |cn| cn.content_size else v2(0, 0);
                    const max_y = @max(csz.y - r.h(), 0);
                    st.scroll_y = std.math.clamp(st.scroll_y - u.input.mouse_wheel * 48.0, 0, max_y);
                    u.input.mouse_wheel = 0;
                    u.anim.markActive();
                }
                u.dl().pushClip(r);
                if (node.first_child.isValid()) self.paintNode(node.first_child, u);
                u.dl().popClip();
                return;
            },
            .virtual_list => |vl| {
                const st = self.stateOf(node.key);
                const vr = layout_mod.computeVisibleRange(st.scroll_y, r.h(), vl.item_height, vl.count, 2);
                if (u.input.mouse_wheel != 0 and r.contains(u.input.mouse_pos) and !u.modal_active) {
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
                u.dl().text(r.min, col, tx.str, .{ .size = tx.size, .weight = tx.weight, .mono = tx.mono, .wrap = tx.wrap }, if (tx.wrap) r.w() else 0);
            },
            .icon => |ic| {
                icons.draw(u.dl(), ic.ic, r.center(), ic.size, ic.color orelse p.text);
            },
            .button => |bt| {
                const hit = self.nodeHit(node.key, r, bt.disabled, u);
                const hover_t = u.anim.toggle(node.key, 1, hit.hovered, u.theme.motion.fast);
                const bg = switch (bt.variant) {
                    .primary => p.accent.lighten(0.08 * hover_t),
                    .danger => p.danger.lighten(0.08 * hover_t),
                    .ghost => p.text.withAlpha(0.08 * hover_t),
                    else => Color.mix(p.surface_raised, p.border_strong, hover_t * 0.55),
                };
                const fg = switch (bt.variant) {
                    .primary => p.on_accent,
                    .danger => p.danger.contrastText(),
                    else => p.text,
                };
                u.dl().rectFilled(r, bg, u.theme.radius.md);
                if (bt.variant != .primary and bt.variant != .danger and bt.variant != .ghost) {
                    u.dl().rectStroke(r, p.border, u.theme.radius.md, u.theme.border_width);
                }
                const ts = u.renderer.measureText(bt.label, .{ .size = u.theme.type.body, .weight = .medium }, 0);
                const tx_x = r.center().x - ts.x * 0.5 + (if (bt.ic != null) @as(f32, 10) else 0);
                if (bt.ic) |ic| {
                    icons.draw(u.dl(), ic, v2(tx_x - 14, r.center().y), 16, fg);
                }
                u.dl().text(v2(tx_x, r.center().y - ts.y * 0.5), fg, bt.label, .{ .size = u.theme.type.body, .weight = .medium }, 0);
                const k_act = self.focus.focused_key == node.key and (u.input.key_enter or u.input.isKeyPressed(.space));
                if (hit.clicked or k_act) {
                    if (bt.on_click) |cb| cb(bt.ctx);
                }
            },
            .toggle => |tg| {
                const hit = self.nodeHit(node.key, r, false, u);
                const k_act = self.focus.focused_key == node.key and (u.input.key_enter or u.input.isKeyPressed(.space));
                if (hit.clicked or k_act) {
                    tg.value.* = !tg.value.*;
                    if (tg.on_change) |cb| cb(tg.ctx, tg.value.*);
                }
                const on_t = u.anim.toggle(node.key, 2, tg.value.*, u.theme.motion.normal);
                const tr = Rect.xywh(r.min.x, r.center().y - 10, 36, 20);
                u.dl().rectFilled(tr, Color.mix(p.border_strong, p.accent, on_t), 10);
                u.dl().circleFilled(v2(tr.min.x + 10 + 16 * on_t, tr.center().y), 7.5, Color.white);
                const ts = u.renderer.measureText(tg.label, .{ .size = u.theme.type.body }, 0);
                u.dl().text(v2(tr.max.x + 10, r.center().y - ts.y * 0.5), p.text, tg.label, .{ .size = u.theme.type.body }, 0);
            },
            .checkbox => |cb| {
                const hit = self.nodeHit(node.key, r, false, u);
                const k_act = self.focus.focused_key == node.key and (u.input.key_enter or u.input.isKeyPressed(.space));
                if (hit.clicked or k_act) {
                    cb.value.* = !cb.value.*;
                    if (cb.on_change) |f| f(cb.ctx, cb.value.*);
                }
                const box = Rect.xywh(r.min.x, r.center().y - 9, 18, 18);
                u.dl().rectFilled(box, if (cb.value.*) p.accent else p.surface_raised, 4);
                u.dl().rectStroke(box, if (cb.value.*) p.accent else p.border_strong, 4, 1);
                if (cb.value.*) icons.draw(u.dl(), .check, box.center(), 13, p.on_accent);
                const ts = u.renderer.measureText(cb.label, .{ .size = u.theme.type.body }, 0);
                u.dl().text(v2(box.max.x + 8, r.center().y - ts.y * 0.5), p.text, cb.label, .{ .size = u.theme.type.body }, 0);
            },
            .slider => |sl| {
                const track = Rect.xywh(r.min.x, r.center().y - 2, r.w(), 4);
                const hit = self.nodeHit(node.key, r, false, u);
                if (hit.held) {
                    const frac = std.math.clamp((u.input.mouse_pos.x - track.min.x) / @max(track.w(), 1), 0, 1);
                    const nv = sl.min + frac * (sl.max - sl.min);
                    if (nv != sl.value.*) {
                        sl.value.* = nv;
                        if (sl.on_change) |f| f(sl.ctx, nv);
                    }
                }
                const frac = std.math.clamp((sl.value.* - sl.min) / @max(sl.max - sl.min, 1e-6), 0, 1);
                u.dl().rectFilled(track, p.border_strong, 2);
                u.dl().rectFilled(Rect.xywh(track.min.x, track.min.y, track.w() * frac, 4), p.accent, 2);
                u.dl().circleFilled(v2(track.min.x + track.w() * frac, track.center().y), 7, p.accent);
            },
            .badge => |bg| {
                const col = u.theme.tone(bg.tone);
                u.dl().rectFilled(r, col.withAlpha(0.16), u.theme.radius.full);
                const ts = u.renderer.measureText(bg.label, .{ .size = u.theme.type.caption, .weight = .medium }, 0);
                u.dl().text(v2(r.center().x - ts.x * 0.5, r.center().y - ts.y * 0.5), col, bg.label, .{ .size = u.theme.type.caption, .weight = .medium }, 0);
            },
            .progress => |pr| {
                const v = std.math.clamp(pr.value, 0, 1);
                u.dl().rectFilled(r, p.border, r.h() * 0.5);
                if (v > 0) u.dl().rectFilled(Rect.xywh(r.min.x, r.min.y, r.w() * v, r.h()), p.accent, r.h() * 0.5);
            },
            .divider => {
                u.dl().line(v2(r.min.x, r.min.y + 0.5), v2(r.max.x, r.min.y + 0.5), p.border, 1);
            },
            .im_region => |im| {
                u.dl().pushClip(r);
                im.draw_fn(im.ctx, r);
                u.dl().popClip();
            },
            .drag_source => |ds| {
                if (r.contains(u.input.mouse_pos) and u.input.mouse_pressed) {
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

        if (self.focus.focused_key == node.key and node.focusable) {
            u.dl().focusRing(r, u.theme.radius.md, p.accent, 0.85);
        }
        if (self.inspector_hovered_key == node.key and node.key != 0) {
            u.dl().rectStroke(r, Color.hex(0x38BDF8), 2, 1.5);
        }

        var c = node.first_child;
        while (c.isValid()) {
            self.paintNode(c, u);
            const cn = self.getConst(c) orelse break;
            c = cn.next_sibling;
        }
    }

    fn nodeHit(self: *RetainedTree, key: u64, r: Rect, disabled: bool, u: *ui.UiContext) ui.UiContext.HitResult {
        const hovered = !disabled and r.contains(u.input.mouse_pos) and (self.active_key == 0 or self.active_key == key);
        if (hovered) {
            self.hot_key = key;
            u.cursor_kind = .hand;
            if (u.input.mouse_pressed) {
                self.active_key = key;
                self.focus.focused_key = key;
            }
        }
        const held = !disabled and self.active_key == key and u.input.mouse_down;
        const clicked = !disabled and self.active_key == key and u.input.mouse_released and r.contains(u.input.mouse_pos);
        return .{ .id = key, .hovered = hovered, .held = held, .clicked = clicked, .focused = self.focus.focused_key == key };
    }
};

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
