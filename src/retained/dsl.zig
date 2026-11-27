//! Declarative Zig DSL (`el.*`) and dual-paradigm bridge (`runApp`, `mountRetained`).
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const app = @import("../app.zig");
const icons = @import("../icons.zig");
const widgets = @import("../widgets.zig");
const layout_mod = @import("layout.zig");
const style_mod = @import("style.zig");
const tree_mod = @import("tree.zig");

const Rect = math.Rect;
const RetainedTree = tree_mod.RetainedTree;
const NodeId = tree_mod.NodeId;
const NodePayload = tree_mod.NodePayload;

pub const Node = struct {
    key: u64 = 0,
    payload: NodePayload,
    focusable: bool = false,
    children: []const Node = &.{},
    on_pointer: ?tree_mod.PointerHandler = null,
    on_key: ?tree_mod.KeyHandler = null,
    handler_ctx: ?*anyopaque = null,
};

var g_build_arena: ?std.mem.Allocator = null;

fn dupeKids(kids: []const Node) []const Node {
    if (kids.len == 0) return &.{};
    if (g_build_arena) |a| return a.dupe(Node, kids) catch kids;
    return kids;
}

pub const BuildContext = struct {
    tree: *RetainedTree,
    auto_seq: u64 = 0,

    pub fn alloc(self: *BuildContext) std.mem.Allocator {
        return self.tree.arena.allocator();
    }

    pub fn fmt(self: *BuildContext, comptime format: []const u8, args: anytype) []const u8 {
        return std.fmt.allocPrint(self.alloc(), format, args) catch "";
    }

    pub fn children(self: *BuildContext, items: []const Node) []const Node {
        return self.alloc().dupe(Node, items) catch &.{};
    }

    fn nextKey(self: *BuildContext, explicit: u64, tag: []const u8) u64 {
        if (explicit != 0) return explicit;
        self.auto_seq +%= 1;
        var h: u64 = 14695981039346656037 ^ self.auto_seq;
        for (tag) |b| {
            h ^= b;
            h *%= 1099511628211;
        }
        return h;
    }

    pub fn realize(self: *BuildContext, desc: Node, parent: NodeId) NodeId {
        const key = self.nextKey(desc.key, @tagName(desc.payload));
        const nid = self.tree.allocNode(key, desc.payload) catch return NodeId.invalid;
        if (self.tree.getMut(nid)) |nd| {
            nd.focusable = desc.focusable;
            nd.on_pointer = desc.on_pointer;
            nd.on_key = desc.on_key;
            nd.handler_ctx = desc.handler_ctx;
        }
        if (parent.isValid()) self.tree.appendChild(parent, nid);
        for (desc.children) |child| {
            _ = self.realize(child, nid);
        }
        return nid;
    }
};

// ---- Declarative Element Constructors (`el`) ----

pub const el = struct {
    pub fn column(o: struct {
        key: u64 = 0,
        gap: f32 = 8,
        main_align: layout_mod.MainAxisAlignment = .start,
        cross_align: layout_mod.CrossAxisAlignment = .stretch,
    }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .column = .{ .gap = o.gap, .main_align = o.main_align, .cross_align = o.cross_align } }, .children = dupeKids(kids) };
    }

    pub fn row(o: struct {
        key: u64 = 0,
        gap: f32 = 8,
        main_align: layout_mod.MainAxisAlignment = .start,
        cross_align: layout_mod.CrossAxisAlignment = .center,
    }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .row = .{ .gap = o.gap, .main_align = o.main_align, .cross_align = o.cross_align } }, .children = dupeKids(kids) };
    }

    pub fn expanded(flex_w: f32, child: []const Node) Node {
        return .{ .payload = .{ .expanded = .{ .flex = flex_w } }, .children = dupeKids(child) };
    }

    pub fn spacer(flex_w: f32) Node {
        return .{ .payload = .{ .spacer = .{ .flex = flex_w } } };
    }

    pub fn wrap(o: struct { spacing: f32 = 8, run_spacing: f32 = 8 }, kids: []const Node) Node {
        return .{ .payload = .{ .wrap = .{ .spacing = o.spacing, .run_spacing = o.run_spacing } }, .children = dupeKids(kids) };
    }

    pub fn stack(kids: []const Node) Node {
        return .{ .payload = .stack, .children = dupeKids(kids) };
    }

    pub fn positioned(o: struct { left: ?f32 = null, top: ?f32 = null, right: ?f32 = null, bottom: ?f32 = null, width: ?f32 = null, height: ?f32 = null }, kids: []const Node) Node {
        return .{ .payload = .{ .positioned = .{ .left = o.left, .top = o.top, .right = o.right, .bottom = o.bottom, .width = o.width, .height = o.height } }, .children = dupeKids(kids) };
    }

    pub fn padding(insets: layout_mod.EdgeInsets, kids: []const Node) Node {
        return .{ .payload = .{ .padding = .{ .insets = insets } }, .children = dupeKids(kids) };
    }

    pub fn alignBox(alignment: layout_mod.Alignment, kids: []const Node) Node {
        return .{ .payload = .{ .align_box = .{ .alignment = alignment } }, .children = dupeKids(kids) };
    }

    pub fn center(kids: []const Node) Node {
        return alignBox(.center, kids);
    }

    pub fn sizedBox(w: ?f32, h: ?f32, kids: []const Node) Node {
        return .{ .payload = .{ .sized_box = .{ .width = w, .height = h } }, .children = dupeKids(kids) };
    }

    pub fn container(o: struct { key: u64 = 0, bg: ?Color = null, border: ?Color = null, rounding: f32 = 8, padding: layout_mod.EdgeInsets = .{} }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .container = .{ .bg = o.bg, .border = o.border, .rounding = o.rounding, .padding = o.padding } }, .children = dupeKids(kids) };
    }

    pub fn card(o: struct { key: u64 = 0, padding: f32 = 16, elevated: bool = true }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .card = .{ .padding = o.padding, .elevated = o.elevated } }, .children = dupeKids(kids) };
    }

    pub fn splitH(o: struct { key: u64 = 0, ratio: ?*f32 = null, initial_ratio: f32 = 0.28, min_first: f32 = 120, min_second: f32 = 120 }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .split = .{ .axis = .horizontal, .ratio_ptr = o.ratio, .initial_ratio = o.initial_ratio, .min_first = o.min_first, .min_second = o.min_second } }, .children = dupeKids(kids) };
    }

    pub fn splitV(o: struct { key: u64 = 0, ratio: ?*f32 = null, initial_ratio: f32 = 0.72, min_first: f32 = 120, min_second: f32 = 100 }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .split = .{ .axis = .vertical, .ratio_ptr = o.ratio, .initial_ratio = o.initial_ratio, .min_first = o.min_first, .min_second = o.min_second } }, .children = dupeKids(kids) };
    }

    pub fn scrollView(o: struct { key: u64 = 0, padding: f32 = 0, horizontal: bool = false }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .scroll = .{ .padding = o.padding, .horizontal = o.horizontal } }, .children = dupeKids(kids) };
    }

    pub fn virtualList(o: struct { key: u64 = 0, count: usize, item_height: f32 = 28, ctx: ?*anyopaque = null, render_item: tree_mod.VirtualItemFn }) Node {
        return .{ .key = o.key, .payload = .{ .virtual_list = .{ .count = o.count, .item_height = o.item_height, .ctx = o.ctx, .render_item = o.render_item } } };
    }

    pub fn text(str: []const u8, o: struct { size: f32 = 14, weight: ui.TextWeight = .regular, color: ?Color = null, muted: bool = false, wrap: bool = false, mono: bool = false }) Node {
        return .{ .payload = .{ .text = .{ .str = str, .size = o.size, .weight = o.weight, .color = o.color, .muted = o.muted, .wrap = o.wrap, .mono = o.mono } } };
    }

    pub fn icon(ic: icons.Icon, size: f32, col: ?Color) Node {
        return .{ .payload = .{ .icon = .{ .ic = ic, .size = size, .color = col } } };
    }

    pub fn button(lbl: []const u8, o: struct { key: u64 = 0, variant: widgets.Variant = .secondary, icon: ?icons.Icon = null, disabled: bool = false, ctx: ?*anyopaque = null, on_click: ?tree_mod.ClickHandler = null }) Node {
        return .{ .key = o.key, .focusable = !o.disabled, .payload = .{ .button = .{ .label = lbl, .variant = o.variant, .ic = o.icon, .disabled = o.disabled, .ctx = o.ctx, .on_click = o.on_click } } };
    }

    pub fn toggle(lbl: []const u8, value: *bool, o: struct { key: u64 = 0, ctx: ?*anyopaque = null, on_change: ?tree_mod.BoolHandler = null }) Node {
        return .{ .key = o.key, .focusable = true, .payload = .{ .toggle = .{ .label = lbl, .value = value, .ctx = o.ctx, .on_change = o.on_change } } };
    }

    pub fn checkbox(lbl: []const u8, value: *bool, o: struct { key: u64 = 0, ctx: ?*anyopaque = null, on_change: ?tree_mod.BoolHandler = null }) Node {
        return .{ .key = o.key, .focusable = true, .payload = .{ .checkbox = .{ .label = lbl, .value = value, .ctx = o.ctx, .on_change = o.on_change } } };
    }

    pub fn slider(lbl: []const u8, value: *f32, min_v: f32, max_v: f32, o: struct { key: u64 = 0, ctx: ?*anyopaque = null, on_change: ?tree_mod.FloatHandler = null }) Node {
        return .{ .key = o.key, .focusable = true, .payload = .{ .slider = .{ .label = lbl, .value = value, .min = min_v, .max = max_v, .ctx = o.ctx, .on_change = o.on_change } } };
    }

    pub fn badge(lbl: []const u8, tone: ui.Tone) Node {
        return .{ .payload = .{ .badge = .{ .label = lbl, .tone = tone } } };
    }

    pub fn progress(value: f32, height: f32) Node {
        return .{ .payload = .{ .progress = .{ .value = value, .height = height } } };
    }

    pub fn divider() Node {
        return .{ .payload = .divider };
    }

    pub fn imRegion(key: u64, ctx: ?*anyopaque, draw_fn: tree_mod.ImRegionFn) Node {
        return .{ .key = key, .payload = .{ .im_region = .{ .ctx = ctx, .draw_fn = draw_fn } } };
    }

    pub fn dragSource(tag: []const u8, payload_id: u64, label: []const u8, kids: []const Node) Node {
        return .{ .payload = .{ .drag_source = .{ .tag = tag, .payload_id = payload_id, .label = label } }, .children = dupeKids(kids) };
    }

    pub fn dropTarget(accept_tag: []const u8, ctx: ?*anyopaque, on_drop: ?tree_mod.DropHandler, kids: []const Node) Node {
        return .{ .payload = .{ .drop_target = .{ .accept_tag = accept_tag, .ctx = ctx, .on_drop = on_drop } }, .children = dupeKids(kids) };
    }

    pub fn styleScope(ov: style_mod.StyleOverride, kids: []const Node) Node {
        return .{ .payload = .{ .style_scope = .{ .override = ov } }, .children = dupeKids(kids) };
    }
};

/// Embeds a retained declarative subtree inside any immediate-mode layout rectangle.
pub fn mountRetained(
    rect: Rect,
    tree: *RetainedTree,
    state_ptr: anytype,
    comptime build_fn: fn (*BuildContext, @TypeOf(state_ptr)) Node,
) void {
    tree.clearNodes();
    var cx: BuildContext = .{ .tree = tree };
    const prev_arena = g_build_arena;
    g_build_arena = cx.alloc();
    const desc = blk: {
        defer g_build_arena = prev_arena;
        break :blk build_fn(&cx, state_ptr);
    };
    const root_id = cx.realize(.{ .key = 1, .payload = .root, .children = &.{desc} }, NodeId.invalid);
    tree.root_id = root_id;
    tree.layoutAndPaint(rect);
}

/// Runs a full declarative Windows desktop application using `RetainedTree`.
pub fn runApp(
    opts: app.AppOptions,
    state_ptr: anytype,
    comptime build_fn: fn (*BuildContext, @TypeOf(state_ptr)) Node,
) !void {
    const StatePtr = @TypeOf(state_ptr);
    const Wrapper = struct {
        user_state: StatePtr,
        tree: RetainedTree,

        fn frame(self: *@This()) void {
            const u = ui.get();
            mountRetained(Rect.xywh(0, 0, u.viewport.x, u.viewport.y), &self.tree, self.user_state, build_fn);
        }
    };
    var gpa_inst: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa_inst.deinit();
    var wrap: Wrapper = .{
        .user_state = state_ptr,
        .tree = RetainedTree.init(gpa_inst.allocator()),
    };
    defer wrap.tree.deinit();
    try app.run(opts, &wrap, Wrapper.frame);
}

test "BuildContext realizes declarative hierarchy into RetainedTree" {
    const gpa = std.testing.allocator;
    var tree = RetainedTree.init(gpa);
    defer tree.deinit();

    var flag = false;
    var cx: BuildContext = .{ .tree = &tree };
    const desc = el.column(.{ .gap = 12 }, &.{
        el.text("Hello MoonUI 2.0", .{ .size = 20, .weight = .bold }),
        el.row(.{ .gap = 8 }, &.{
            el.toggle("Enable", &flag, .{}),
            el.badge("Ready", .success),
        }),
    });
    const root_id = cx.realize(.{ .key = 1, .payload = .root, .children = &.{desc} }, NodeId.invalid);
    tree.root_id = root_id;
    try std.testing.expectEqual(@as(usize, 6), tree.nodeCount());
}
