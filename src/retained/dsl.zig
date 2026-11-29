//! Declarative Zig DSL (`el.*`) and retained application lifecycle (`runApp`, `mountRetained`).
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const app = @import("../app.zig");
const icons = @import("../icons.zig");
const widgets = @import("../widgets.zig");
const qr_mod = @import("../qr.zig");
const layout_mod = @import("layout.zig");
const style_mod = @import("style.zig");
const tree_mod = @import("tree.zig");
const text_input = @import("text_input.zig");
const chat_mod = @import("chat.zig");
const hosted = @import("hosted.zig");
const window_mod = @import("../window.zig");
const workbench_mod = @import("../components/workbench.zig");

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

    /// Returns the node with a key handler (capture / target / bubble phases).
    pub fn onKey(self: Node, ctx: ?*anyopaque, handler: tree_mod.KeyHandler) Node {
        var n = self;
        n.on_key = handler;
        n.handler_ctx = ctx;
        return n;
    }

    /// Returns the node with a raw pointer handler.
    pub fn onPointer(self: Node, ctx: ?*anyopaque, handler: tree_mod.PointerHandler) Node {
        var n = self;
        n.on_pointer = handler;
        n.handler_ctx = ctx;
        return n;
    }
};

var g_build_arena: ?std.mem.Allocator = null;
var g_active_tree: ?*RetainedTree = null;

fn dupeSlices(items: []const []const u8) []const []const u8 {
    if (g_build_arena) |a| return a.dupe([]const u8, items) catch items;
    return items;
}

fn dupeKids(kids: []const Node) []const Node {
    if (kids.len == 0) return &.{};
    if (g_build_arena) |a| return a.dupe(Node, kids) catch kids;
    return kids;
}

/// Frame arena of the tree being built. Only valid inside a build function.
pub fn buildAlloc() std.mem.Allocator {
    return g_build_arena orelse @panic("moonui.el: this node can only be created inside a build function");
}

/// Stable FNV-1a non-zero key helper for retained nodes.
pub fn key(label: []const u8) u64 {
    var h: u64 = 14695981039346656037;
    for (label) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    return if (h == 0) 1 else h;
}

/// Stable non-zero key combining a base label with a numeric index.
pub fn keyIdx(label: []const u8, idx: usize) u64 {
    var h = key(label);
    var v: u64 = @intCast(idx);
    var i: usize = 0;
    while (i < 8) : (i += 1) {
        h ^= (v & 0xff);
        h *%= 1099511628211;
        v >>= 8;
    }
    return if (h == 0) 1 else h;
}

pub fn activeTree() ?*RetainedTree {
    return g_active_tree;
}

pub fn isActive() bool {
    return ui.ctx != null and g_active_tree != null;
}

pub fn requestFrame() void {
    if (g_active_tree) |t| t.dirty.mark();
    app.wake();
}

pub fn scrollToBottom(target_key: u64) void {
    const t = g_active_tree orelse return;
    t.stateOf(target_key).pending_bottom = true;
    t.dirty.mark();
}

pub fn keepScrollFromBottom(target_key: u64, from_bottom: f32) void {
    const t = g_active_tree orelse return;
    const st = t.stateOf(target_key);
    st.keep_from_bottom = true;
    st.from_bottom = from_bottom;
    t.dirty.mark();
}

pub fn scrollToY(target_key: u64, y: f32) void {
    const t = g_active_tree orelse return;
    t.stateOf(target_key).pending_scroll_y = @max(0, y);
    t.dirty.mark();
}

pub fn scrollMetrics(target_key: u64) tree_mod.ScrollMetrics {
    const t = g_active_tree orelse return .{};
    const st = t.stateOfConst(target_key) orelse return .{};
    return .{
        .y = st.scroll_y,
        .target = st.scroll_target_y,
        .max = st.scroll_max_y,
        .view_h = st.view_h,
        .content_h = st.content_h,
    };
}

pub fn nodeRect(target_key: u64) Rect {
    const t = g_active_tree orelse return Rect.xywh(0, 0, 0, 0);
    const st = t.stateOfConst(target_key) orelse return Rect.xywh(0, 0, 0, 0);
    return st.rect;
}

pub fn focus(target_key: u64) void {
    const t = g_active_tree orelse return;
    t.focus.focused_key = target_key;
    t.dirty.mark();
}

pub fn isFocused(target_key: u64) bool {
    const t = g_active_tree orelse return false;
    return target_key != 0 and t.focus.focused_key == target_key;
}

pub fn getCaret(target_key: u64) usize {
    const t = g_active_tree orelse return 0;
    const st = t.stateOfConst(target_key) orelse return 0;
    return st.caret;
}

pub fn setCaret(target_key: u64, pos: usize) void {
    const t = g_active_tree orelse return;
    const st = t.stateOf(target_key);
    st.caret = pos;
    st.anchor = pos;
    t.dirty.mark();
}

pub const BuildContext = struct {
    tree: *RetainedTree,

    pub fn alloc(self: *BuildContext) std.mem.Allocator {
        return self.tree.arena.allocator();
    }

    pub fn fmt(self: *BuildContext, comptime format: []const u8, args: anytype) []const u8 {
        return std.fmt.allocPrint(self.alloc(), format, args) catch "";
    }

    pub fn dupeStr(self: *BuildContext, s: []const u8) []const u8 {
        return self.alloc().dupe(u8, s) catch "";
    }

    pub fn children(self: *BuildContext, items: []const Node) []const Node {
        return self.alloc().dupe(Node, items) catch &.{};
    }

    /// Arena-allocates a small callback context struct valid for the current frame.
    pub fn create(self: *BuildContext, comptime T: type, val: T) *T {
        const ptr = self.alloc().create(T) catch @panic("BuildContext OOM");
        ptr.* = val;
        return ptr;
    }

    /// Automatic keys follow the path from the root (parent key, sibling index,
    /// kind), so changes inside one subtree do not re-key the others.
    fn autoKey(parent_key: u64, index: usize, tag: []const u8) u64 {
        var h: u64 = 14695981039346656037 ^ parent_key;
        h *%= 1099511628211;
        h ^= @as(u64, index) +% 1;
        h *%= 1099511628211;
        for (tag) |b| {
            h ^= b;
            h *%= 1099511628211;
        }
        return if (h == 0) 1 else h;
    }

    pub fn realize(self: *BuildContext, desc: Node, parent: NodeId) NodeId {
        return self.realizeAt(desc, parent, 0, 0);
    }

    fn realizeAt(self: *BuildContext, desc: Node, parent: NodeId, parent_key: u64, index: usize) NodeId {
        const k = if (desc.key != 0) desc.key else autoKey(parent_key, index, @tagName(desc.payload));
        const nid = self.tree.allocNode(k, desc.payload) catch return NodeId.invalid;
        if (self.tree.getMut(nid)) |nd| {
            nd.focusable = desc.focusable;
            nd.on_pointer = desc.on_pointer;
            nd.on_key = desc.on_key;
            nd.handler_ctx = desc.handler_ctx;
        }
        if (parent.isValid()) self.tree.appendChild(parent, nid);
        for (desc.children, 0..) |child, i| {
            _ = self.realizeAt(child, nid, k, i);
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

    pub fn wrap(o: struct { key: u64 = 0, spacing: f32 = 8, run_spacing: f32 = 8 }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .wrap = .{ .spacing = o.spacing, .run_spacing = o.run_spacing } }, .children = dupeKids(kids) };
    }

    pub fn stack(kids: []const Node) Node {
        return .{ .payload = .stack, .children = dupeKids(kids) };
    }

    pub fn positioned(o: struct { key: u64 = 0, left: ?f32 = null, top: ?f32 = null, right: ?f32 = null, bottom: ?f32 = null, width: ?f32 = null, height: ?f32 = null }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .positioned = .{ .left = o.left, .top = o.top, .right = o.right, .bottom = o.bottom, .width = o.width, .height = o.height } }, .children = dupeKids(kids) };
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

    pub fn constrainedBox(o: struct { key: u64 = 0, width: ?f32 = null, height: ?f32 = null, max_width: ?f32 = null }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .sized_box = .{ .width = o.width, .height = o.height, .max_width = o.max_width } }, .children = dupeKids(kids) };
    }

    pub fn container(o: struct {
        key: u64 = 0,
        bg: ?Color = null,
        border: ?Color = null,
        rounding: f32 = 8,
        padding: layout_mod.EdgeInsets = .{},
        width: ?f32 = null,
        height: ?f32 = null,
    }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .container = .{ .bg = o.bg, .border = o.border, .rounding = o.rounding, .padding = o.padding, .width = o.width, .height = o.height } }, .children = dupeKids(kids) };
    }

    /// With `on_click` the card lifts on hover and is clickable where no child is.
    pub fn card(o: struct {
        key: u64 = 0,
        padding: f32 = 16,
        elevated: bool = true,
        border: bool = true,
        background: ?Color = null,
        width: ?f32 = null,
        ctx: ?*anyopaque = null,
        on_click: ?tree_mod.ClickHandler = null,
    }, kids: []const Node) Node {
        return .{
            .key = o.key,
            .payload = .{ .card = .{ .padding = o.padding, .elevated = o.elevated, .border = o.border, .background = o.background, .width = o.width, .ctx = o.ctx, .on_click = o.on_click } },
            .children = dupeKids(kids),
        };
    }

    /// Equal-width columns; each row is as tall as its tallest cell.
    pub fn grid(o: struct { key: u64 = 0, columns: u32 = 2, gap: f32 = 16, run_gap: ?f32 = null }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .grid = .{ .columns = o.columns, .gap = o.gap, .run_gap = o.run_gap orelse o.gap } }, .children = dupeKids(kids) };
    }

    /// Fixed-width navigation column. Put it in `el.row(.{ .gap = 0,
    /// .cross_align = .stretch })`; an `el.spacer` inside pushes a footer down.
    pub fn sidebar(o: struct { key: u64 = 0, width: f32 = 240, padding: f32 = 14, gap: f32 = 2 }, kids: []const Node) Node {
        const body = dupeKids(&.{column(.{ .gap = o.gap }, kids)});
        return .{
            .key = o.key,
            .payload = .{ .container = .{
                .bg = ui.get().theme.palette.bg_subtle,
                .rounding = 0,
                .width = o.width,
                .padding = .{ .left = o.padding, .top = o.padding + 4, .right = o.padding, .bottom = o.padding },
                .border_right = true,
            } },
            .children = body,
        };
    }

    pub fn pageHeader(title: []const u8, subtitle: ?[]const u8) Node {
        const size = ui.get().theme.type;
        const head = text(title, .{ .size = size.display, .weight = .bold });
        const sub = subtitle orelse return head;
        return column(.{ .gap = 6 }, &.{ head, text(sub, .{ .size = size.body, .muted = true, .wrap = true }) });
    }

    pub fn section(title: []const u8, subtitle: ?[]const u8) Node {
        const size = ui.get().theme.type;
        const head = text(title, .{ .size = size.title, .weight = .semibold });
        const sub = subtitle orelse return head;
        return column(.{ .gap = 4 }, &.{ head, text(sub, .{ .size = size.label, .muted = true, .wrap = true }) });
    }

    /// Chat composer: attach button, growing text area and send button. Enter
    /// sends, Shift+Enter breaks the line. `on_send` fires only for a non-blank
    /// draft; clear `buf` there.
    pub fn composer(o: struct {
        key: u64 = 0,
        buf: []u8,
        hint: []const u8 = "Message",
        send_label: []const u8 = "Send",
        attach_tooltip: ?[]const u8 = "Attach file",
        show_attach: bool = true,
        max_lines: u32 = 6,
        disabled: bool = false,
        ctx: ?*anyopaque = null,
        on_send: ?tree_mod.ClickHandler = null,
        on_attach: ?tree_mod.ClickHandler = null,
        on_change: ?tree_mod.ClickHandler = null,
    }) Node {
        const Send = struct {
            buf: []u8,
            ctx: ?*anyopaque,
            on_send: ?tree_mod.ClickHandler,
            on_change: ?tree_mod.ClickHandler,

            fn blank(buf: []u8) bool {
                return std.mem.trim(u8, std.mem.sliceTo(buf, 0), " \t\r\n").len == 0;
            }
            fn fire(raw: ?*anyopaque) void {
                const s: *@This() = @ptrCast(@alignCast(raw.?));
                if (!blank(s.buf)) if (s.on_send) |cb| cb(s.ctx);
            }
            fn changed(raw: ?*anyopaque) void {
                const s: *@This() = @ptrCast(@alignCast(raw.?));
                if (s.on_change) |cb| cb(s.ctx);
            }
        };
        const send = buildAlloc().create(Send) catch @panic("BuildContext OOM");
        send.* = .{ .buf = o.buf, .ctx = o.ctx, .on_send = o.on_send, .on_change = o.on_change };

        // Stable keys: the draft keeps focus while the timeline above changes.
        const base = if (o.key != 0) o.key else key("moonui.composer");
        const input = textArea(.{
            .key = base +% 1,
            .buf = o.buf,
            .hint = o.hint,
            .max_lines = o.max_lines,
            .disabled = o.disabled,
            .ctx = send,
            .on_submit = Send.fire,
            .on_change = Send.changed,
        });
        const send_button = button(o.send_label, .{
            .key = base +% 2,
            .variant = .primary,
            .width = 84,
            .disabled = o.disabled or Send.blank(o.buf),
            .ctx = send,
            .on_click = Send.fire,
        });
        const grow = expanded(1, &.{input});
        if (!o.show_attach) return row(.{ .key = base, .gap = 8, .cross_align = .end }, &.{ grow, send_button });
        const attach = iconButton(.plus, .{
            .key = base +% 3,
            .variant = .outline,
            .tooltip = o.attach_tooltip,
            .disabled = o.disabled,
            .ctx = o.ctx,
            .on_click = o.on_attach,
        });
        return row(.{ .key = base, .gap = 8, .cross_align = .end }, &.{ attach, grow, send_button });
    }

    /// Five-zone IDE layout with resizable side and bottom panes. A pane is shown
    /// when `state.show_*` is set and its node is given.
    pub fn workbench(o: struct {
        key: u64 = 0,
        state: *workbench_mod.WorkbenchState,
        activities: []const workbench_mod.ActivityItem = &.{},
        ctx: ?*anyopaque = null,
        on_activity: ?tree_mod.ActivityHandler = null,
        center: Node,
        left: ?Node = null,
        right: ?Node = null,
        bottom: ?Node = null,
    }) Node {
        var panes: tree_mod.PaneMask = .{};
        var kids: [4]Node = undefined;
        var n: usize = 0;
        kids[n] = o.center;
        n += 1;
        if (o.state.show_left) if (o.left) |pane| {
            panes.left = true;
            kids[n] = pane;
            n += 1;
        };
        if (o.state.show_right) if (o.right) |pane| {
            panes.right = true;
            kids[n] = pane;
            n += 1;
        };
        if (o.state.show_bottom) if (o.bottom) |pane| {
            panes.bottom = true;
            kids[n] = pane;
            n += 1;
        };
        const activities = buildAlloc().dupe(workbench_mod.ActivityItem, o.activities) catch &.{};
        return .{
            .key = o.key,
            .payload = .{ .workbench = .{ .state = o.state, .activities = activities, .panes = panes, .ctx = o.ctx, .on_activity = o.on_activity } },
            .children = dupeKids(kids[0..n]),
        };
    }

    /// Tab strip over one content node (build it for the active tab).
    pub fn tabWorkspace(o: struct {
        key: u64 = 0,
        tabs: *workbench_mod.TabWorkspace,
        height: f32 = 34,
        show_new_button: bool = false,
        ctx: ?*anyopaque = null,
        on_action: ?tree_mod.TabHandler = null,
    }, content: []const Node) Node {
        return .{
            .key = o.key,
            .payload = .{ .tab_strip = .{ .tabs = o.tabs, .height = o.height, .show_new_button = o.show_new_button, .ctx = o.ctx, .on_action = o.on_action } },
            .children = dupeKids(content),
        };
    }

    // Controls and components hosted from the internal engine.
    pub const link = hosted.link;
    pub const kbd = hosted.kbd;
    pub const radio = hosted.radio;
    pub const radioGroup = hosted.radioGroup;
    pub const tabs = hosted.tabs;
    pub const select = hosted.select;
    pub const progressIndeterminate = hosted.progressIndeterminate;
    pub const sparkline = hosted.sparkline;
    pub const stat = hosted.stat;
    pub const brand = hosted.brand;
    pub const navSection = hosted.navSection;
    pub const navItem = hosted.navItem;
    pub const numberInput = hosted.numberInput;
    pub const colorPicker = hosted.colorPicker;
    pub const calendar = hosted.calendar;
    pub const comboBox = hosted.comboBox;
    pub const tagInput = hosted.tagInput;
    pub const pathPicker = hosted.pathPicker;
    pub const pagination = hosted.pagination;
    pub const stepper = hosted.stepper;
    pub const accordion = hosted.accordion;
    pub const lineChart = hosted.lineChart;
    pub const barChart = hosted.barChart;
    pub const donutChart = hosted.donutChart;
    pub const markdownView = hosted.markdownView;
    pub const dataGrid = hosted.dataGrid;
    pub const treeView = hosted.treeView;
    pub const codeEditor = hosted.codeEditor;
    pub const zoomCanvas = hosted.zoomCanvas;
    pub const imageViewer = hosted.imageViewer;
    pub const titleBar = hosted.titleBar;
    pub const menuBar = hosted.menuBar;
    pub const toolBar = hosted.toolBar;
    pub const breadcrumbBar = hosted.breadcrumbBar;
    pub const statusBar = hosted.statusBar;
    pub const commandPalette = hosted.commandPalette;
    pub const inspector = hosted.inspector;

    pub fn splitH(o: struct { key: u64 = 0, ratio: ?*f32 = null, initial_ratio: f32 = 0.28, min_first: f32 = 120, min_second: f32 = 120 }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .split = .{ .axis = .horizontal, .ratio_ptr = o.ratio, .initial_ratio = o.initial_ratio, .min_first = o.min_first, .min_second = o.min_second } }, .children = dupeKids(kids) };
    }

    pub fn splitV(o: struct { key: u64 = 0, ratio: ?*f32 = null, initial_ratio: f32 = 0.72, min_first: f32 = 120, min_second: f32 = 100 }, kids: []const Node) Node {
        return .{ .key = o.key, .payload = .{ .split = .{ .axis = .vertical, .ratio_ptr = o.ratio, .initial_ratio = o.initial_ratio, .min_first = o.min_first, .min_second = o.min_second } }, .children = dupeKids(kids) };
    }

    pub fn scrollView(o: struct {
        key: u64 = 0,
        padding: f32 = 0,
        horizontal: bool = false,
        stick_to_bottom: bool = false,
        start_at_bottom: bool = false,
        scrollbar: bool = true,
        near_top_threshold: f32 = 60,
        ctx: ?*anyopaque = null,
        on_near_top: ?tree_mod.ClickHandler = null,
    }, kids: []const Node) Node {
        return .{
            .key = o.key,
            .payload = .{ .scroll = .{
                .padding = o.padding,
                .horizontal = o.horizontal,
                .stick_to_bottom = o.stick_to_bottom,
                .start_at_bottom = o.start_at_bottom,
                .scrollbar = o.scrollbar,
                .near_top_threshold = o.near_top_threshold,
                .ctx = o.ctx,
                .on_near_top = o.on_near_top,
            } },
            .children = dupeKids(kids),
        };
    }

    pub fn virtualList(o: struct { key: u64 = 0, count: usize, item_height: f32 = 28, ctx: ?*anyopaque = null, render_item: tree_mod.VirtualItemFn }) Node {
        return .{ .key = o.key, .payload = .{ .virtual_list = .{ .count = o.count, .item_height = o.item_height, .ctx = o.ctx, .render_item = o.render_item } } };
    }

    pub fn text(str: []const u8, o: struct {
        key: u64 = 0,
        size: f32 = 14,
        weight: ui.TextWeight = .regular,
        color: ?Color = null,
        muted: bool = false,
        wrap: bool = false,
        mono: bool = false,
        clip_ellipsis: bool = false,
        align_h: tree_mod.TextAlign = .start,
    }) Node {
        return .{
            .key = o.key,
            .payload = .{ .text = .{
                .str = str,
                .size = o.size,
                .weight = o.weight,
                .color = o.color,
                .muted = o.muted,
                .wrap = o.wrap,
                .mono = o.mono,
                .clip_ellipsis = o.clip_ellipsis,
                .align_h = o.align_h,
            } },
        };
    }

    pub fn icon(ic: icons.Icon, size: f32, col: ?Color) Node {
        return .{ .payload = .{ .icon = .{ .ic = ic, .size = size, .color = col } } };
    }

    pub fn button(lbl: []const u8, o: struct {
        key: u64 = 0,
        variant: widgets.Variant = .secondary,
        size: widgets.ControlSize = .md,
        icon: ?icons.Icon = null,
        icon_right: ?icons.Icon = null,
        width: ?f32 = null,
        fill_width: bool = false,
        disabled: bool = false,
        loading: bool = false,
        tooltip: ?[]const u8 = null,
        ctx: ?*anyopaque = null,
        on_click: ?tree_mod.ClickHandler = null,
    }) Node {
        return .{
            .key = o.key,
            .focusable = !o.disabled,
            .payload = .{ .button = .{
                .label = lbl,
                .variant = o.variant,
                .size = o.size,
                .ic = o.icon,
                .ic_right = o.icon_right,
                .width = o.width,
                .fill_width = o.fill_width,
                .disabled = o.disabled,
                .loading = o.loading,
                .tooltip = o.tooltip,
                .ctx = o.ctx,
                .on_click = o.on_click,
            } },
        };
    }

    pub fn iconButton(ic: icons.Icon, o: struct {
        key: u64 = 0,
        variant: widgets.Variant = .ghost,
        size: widgets.ControlSize = .md,
        active: bool = false,
        disabled: bool = false,
        tooltip: ?[]const u8 = null,
        ctx: ?*anyopaque = null,
        on_click: ?tree_mod.ClickHandler = null,
    }) Node {
        return .{
            .key = o.key,
            .focusable = !o.disabled,
            .payload = .{ .icon_button = .{
                .ic = ic,
                .variant = o.variant,
                .size = o.size,
                .active = o.active,
                .disabled = o.disabled,
                .tooltip = o.tooltip,
                .ctx = o.ctx,
                .on_click = o.on_click,
            } },
        };
    }

    pub fn clickable(o: struct {
        key: u64 = 0,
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
        on_click: ?tree_mod.ClickHandler = null,
        on_right_click: ?tree_mod.RightClickHandler = null,
        on_double_click: ?tree_mod.ClickHandler = null,
    }, kids: []const Node) Node {
        return .{
            .key = o.key,
            .focusable = !o.disabled,
            .payload = .{ .clickable = .{
                .bg = o.bg,
                .hover_bg = o.hover_bg,
                .active_bg = o.active_bg,
                .border = o.border,
                .rounding = o.rounding,
                .padding = o.padding,
                .disabled = o.disabled,
                .selected = o.selected,
                .cursor = o.cursor,
                .tooltip = o.tooltip,
                .ctx = o.ctx,
                .on_click = o.on_click,
                .on_right_click = o.on_right_click,
                .on_double_click = o.on_double_click,
            } },
            .children = dupeKids(kids),
        };
    }

    pub fn canvas(o: struct {
        key: u64 = 0,
        width: ?f32 = null,
        height: ?f32 = null,
        interactive: bool = true,
        disabled: bool = false,
        cursor: ui.CursorKind = .hand,
        tooltip: ?[]const u8 = null,
        ctx: ?*anyopaque = null,
        draw_fn: tree_mod.CanvasDrawFn,
        on_click: ?tree_mod.ClickHandler = null,
        on_right_click: ?tree_mod.RightClickHandler = null,
        on_double_click: ?tree_mod.ClickHandler = null,
    }) Node {
        return .{
            .key = o.key,
            .focusable = o.interactive and !o.disabled,
            .payload = .{ .canvas = .{
                .width = o.width,
                .height = o.height,
                .interactive = o.interactive,
                .disabled = o.disabled,
                .cursor = o.cursor,
                .tooltip = o.tooltip,
                .ctx = o.ctx,
                .draw_fn = o.draw_fn,
                .on_click = o.on_click,
                .on_right_click = o.on_right_click,
                .on_double_click = o.on_double_click,
            } },
        };
    }

    pub fn toggle(lbl: []const u8, value: anytype, o: struct {
        key: u64 = 0,
        disabled: bool = false,
        ctx: ?*anyopaque = null,
        on_change: ?tree_mod.BoolHandler = null,
    }) Node {
        const T = @TypeOf(value);
        const val_bool: bool = if (T == *bool) value.* else value;
        const val_ptr: ?*bool = if (T == *bool) value else null;
        return .{
            .key = o.key,
            .focusable = !o.disabled,
            .payload = .{ .toggle = .{
                .label = lbl,
                .value = val_bool,
                .value_ptr = val_ptr,
                .disabled = o.disabled,
                .ctx = o.ctx,
                .on_change = o.on_change,
            } },
        };
    }

    pub fn checkbox(lbl: []const u8, value: anytype, o: struct {
        key: u64 = 0,
        disabled: bool = false,
        ctx: ?*anyopaque = null,
        on_change: ?tree_mod.BoolHandler = null,
    }) Node {
        const T = @TypeOf(value);
        const val_bool: bool = if (T == *bool) value.* else value;
        const val_ptr: ?*bool = if (T == *bool) value else null;
        return .{
            .key = o.key,
            .focusable = !o.disabled,
            .payload = .{ .checkbox = .{
                .label = lbl,
                .value = val_bool,
                .value_ptr = val_ptr,
                .disabled = o.disabled,
                .ctx = o.ctx,
                .on_change = o.on_change,
            } },
        };
    }

    /// `labeled` also draws `lbl` and the current value above the track.
    pub fn slider(lbl: []const u8, value: anytype, min_v: f32, max_v: f32, o: struct {
        key: u64 = 0,
        step: f32 = 0,
        disabled: bool = false,
        width: ?f32 = null,
        labeled: bool = false,
        decimals: u8 = 0,
        suffix: []const u8 = "",
        ctx: ?*anyopaque = null,
        on_change: ?tree_mod.FloatHandler = null,
    }) Node {
        if (o.labeled) return hosted.sliderField(lbl, value, min_v, max_v, .{
            .key = o.key,
            .step = o.step,
            .decimals = o.decimals,
            .suffix = o.suffix,
            .disabled = o.disabled,
            .width = o.width,
            .ctx = o.ctx,
            .on_change = o.on_change,
        });
        const T = @TypeOf(value);
        const val_f32: f32 = if (T == *f32) value.* else value;
        const val_ptr: ?*f32 = if (T == *f32) value else null;
        return .{
            .key = o.key,
            .focusable = !o.disabled,
            .payload = .{ .slider = .{
                .label = lbl,
                .value = val_f32,
                .value_ptr = val_ptr,
                .min = min_v,
                .max = max_v,
                .step = o.step,
                .disabled = o.disabled,
                .width = o.width,
                .ctx = o.ctx,
                .on_change = o.on_change,
            } },
        };
    }

    /// `value` is an `i32`, or a `*i32` updated in place. With `label` the name
    /// and current value are drawn above the track.
    pub fn sliderInt(value: anytype, min_v: i32, max_v: i32, o: struct {
        key: u64 = 0,
        step: i32 = 1,
        disabled: bool = false,
        width: ?f32 = null,
        label: ?[]const u8 = null,
        ctx: ?*anyopaque = null,
        on_change: ?tree_mod.IntHandler = null,
    }) Node {
        const by_pointer = @TypeOf(value) == *i32;
        if (o.label != null or by_pointer) return hosted.sliderIntField(o.label orelse "##value", value, min_v, max_v, .{
            .key = o.key,
            .step = o.step,
            .disabled = o.disabled,
            .width = o.width,
            .ctx = o.ctx,
            .on_change = o.on_change,
        });
        const current: i32 = if (by_pointer) value.* else value;
        return .{
            .key = o.key,
            .focusable = !o.disabled,
            .payload = .{ .slider_int = .{
                .value = current,
                .min = min_v,
                .max = max_v,
                .step = o.step,
                .disabled = o.disabled,
                .width = o.width,
                .ctx = o.ctx,
                .on_change = o.on_change,
            } },
        };
    }

    pub fn segmented(items: []const []const u8, index: usize, o: struct {
        key: u64 = 0,
        size: widgets.ControlSize = .md,
        width: ?f32 = null,
        ctx: ?*anyopaque = null,
        on_change: ?tree_mod.IndexHandler = null,
    }) Node {
        return .{
            .key = o.key,
            .focusable = true,
            .payload = .{ .segmented = .{
                .items = dupeSlices(items),
                .index = index,
                .size = o.size,
                .width = o.width,
                .ctx = o.ctx,
                .on_change = o.on_change,
            } },
        };
    }

    pub fn textField(o: struct {
        key: u64 = 0,
        buf: []u8,
        hint: []const u8 = "",
        icon: ?icons.Icon = null,
        width: ?f32 = null,
        password: bool = false,
        read_only: bool = false,
        submit_on_enter: bool = false,
        size: widgets.ControlSize = .md,
        disabled: bool = false,
        ctx: ?*anyopaque = null,
        on_change: ?tree_mod.ClickHandler = null,
        on_submit: ?tree_mod.ClickHandler = null,
    }) Node {
        return .{
            .key = o.key,
            .focusable = !o.disabled,
            .payload = .{ .text_field = .{
                .buf = o.buf,
                .hint = o.hint,
                .icon = o.icon,
                .width = o.width,
                .password = o.password,
                .read_only = o.read_only,
                .submit_on_enter = o.submit_on_enter,
                .size = o.size,
                .disabled = o.disabled,
                .ctx = o.ctx,
                .on_change = o.on_change,
                .on_submit = o.on_submit,
            } },
        };
    }

    pub fn textArea(o: struct {
        key: u64 = 0,
        buf: []u8,
        hint: []const u8 = "",
        width: ?f32 = null,
        min_lines: u32 = 1,
        max_lines: u32 = 6,
        submit_on_enter: bool = true,
        disabled: bool = false,
        read_only: bool = false,
        chrome: bool = true,
        size: widgets.TextSize = .body,
        ctx: ?*anyopaque = null,
        on_change: ?tree_mod.ClickHandler = null,
        on_submit: ?tree_mod.ClickHandler = null,
        on_paste_non_text: ?tree_mod.ClickHandler = null,
    }) Node {
        return .{
            .key = o.key,
            .focusable = !o.disabled,
            .payload = .{ .text_area = .{
                .buf = o.buf,
                .hint = o.hint,
                .width = o.width,
                .min_lines = o.min_lines,
                .max_lines = o.max_lines,
                .submit_on_enter = o.submit_on_enter,
                .disabled = o.disabled,
                .read_only = o.read_only,
                .chrome = o.chrome,
                .size = o.size,
                .ctx = o.ctx,
                .on_change = o.on_change,
                .on_submit = o.on_submit,
                .on_paste_non_text = o.on_paste_non_text,
            } },
        };
    }

    pub fn badge(lbl: []const u8, tone: ui.Tone) Node {
        return .{ .payload = .{ .badge = .{ .label = lbl, .tone = tone } } };
    }

    pub fn badgeEx(lbl: []const u8, o: struct { key: u64 = 0, tone: ui.Tone = .neutral, solid: bool = false, dot: bool = false }) Node {
        return .{ .key = o.key, .payload = .{ .badge = .{ .label = lbl, .tone = o.tone, .solid = o.solid, .dot = o.dot } } };
    }

    pub fn progress(value: f32, height: f32) Node {
        return .{ .payload = .{ .progress = .{ .value = value, .height = height } } };
    }

    pub fn progressEx(value: f32, o: struct { key: u64 = 0, height: f32 = 6, width: ?f32 = null, tone: ui.Tone = .accent }) Node {
        return .{ .key = o.key, .payload = .{ .progress = .{ .value = value, .height = o.height, .width = o.width, .tone = o.tone } } };
    }

    pub fn spinner(o: struct { key: u64 = 0, size: f32 = 20, tone: ui.Tone = .accent }) Node {
        return .{ .key = o.key, .payload = .{ .spinner = .{ .size = o.size, .tone = o.tone } } };
    }

    pub fn avatar(name: []const u8, o: struct { key: u64 = 0, size: f32 = 36, color: ?Color = null, status: ?ui.Tone = null, image: u32 = 0 }) Node {
        return .{ .key = o.key, .payload = .{ .avatar = .{ .name = name, .size = o.size, .color = o.color, .status = o.status, .image = o.image } } };
    }

    pub fn image(image_id: u32, width: f32, height: f32, o: struct { key: u64 = 0, rounding: f32 = 6, alpha: f32 = 1.0 }) Node {
        return .{ .key = o.key, .payload = .{ .image_box = .{ .image_id = image_id, .width = width, .height = height, .rounding = o.rounding, .alpha = o.alpha } } };
    }

    pub fn qrCode(content: []const u8, o: struct { key: u64 = 0, size: f32 = 200, ecc: qr_mod.Ecc = .medium, quiet: u8 = 3 }) Node {
        return .{ .key = o.key, .payload = .{ .qr_code = .{ .content = content, .size = o.size, .ecc = o.ecc, .quiet = o.quiet } } };
    }

    pub fn divider() Node {
        return .{ .payload = .divider };
    }

    pub fn dividerText(str: []const u8) Node {
        return .{ .payload = .{ .divider_text = .{ .str = str } } };
    }

    pub fn dialog(o: struct {
        key: u64 = 0,
        title: []const u8,
        description: ?[]const u8 = null,
        width: f32 = 420,
        max_height: ?f32 = null,
        close_on_scrim: bool = true,
        ctx: ?*anyopaque = null,
        on_close: ?tree_mod.ClickHandler = null,
    }, kids: []const Node) Node {
        return .{
            .key = o.key,
            .payload = .{ .dialog = .{
                .title = o.title,
                .description = o.description,
                .width = o.width,
                .max_height = o.max_height,
                .close_on_scrim = o.close_on_scrim,
                .ctx = o.ctx,
                .on_close = o.on_close,
            } },
            .children = dupeKids(kids),
        };
    }

    pub fn popover(o: struct {
        key: u64 = 0,
        anchor: Rect,
        width: ?f32 = null,
        padding: f32 = 6,
        flip_above: bool = true,
        ctx: ?*anyopaque = null,
        on_close: ?tree_mod.ClickHandler = null,
    }, kids: []const Node) Node {
        return .{
            .key = o.key,
            .payload = .{ .popover = .{
                .anchor = o.anchor,
                .width = o.width,
                .padding = o.padding,
                .flip_above = o.flip_above,
                .ctx = o.ctx,
                .on_close = o.on_close,
            } },
            .children = dupeKids(kids),
        };
    }

    pub fn menuLabel(title: []const u8) Node {
        return .{ .payload = .{ .menu_label = .{ .title = title } } };
    }

    pub fn menuItem(lbl: []const u8, o: struct {
        key: u64 = 0,
        icon: ?icons.Icon = null,
        shortcut: ?[]const u8 = null,
        danger: bool = false,
        disabled: bool = false,
        ctx: ?*anyopaque = null,
        on_click: ?tree_mod.ClickHandler = null,
    }) Node {
        return .{
            .key = o.key,
            .focusable = !o.disabled,
            .payload = .{ .menu_item = .{
                .label = lbl,
                .ic = o.icon,
                .shortcut = o.shortcut,
                .danger = o.danger,
                .disabled = o.disabled,
                .ctx = o.ctx,
                .on_click = o.on_click,
            } },
        };
    }

    pub fn menuSeparator() Node {
        return .{ .payload = .menu_separator };
    }

    pub fn overlayLayer(o: struct {
        key: u64 = 0,
        modal: bool = false,
        block_underneath: bool = true,
        ctx: ?*anyopaque = null,
        on_escape: ?tree_mod.ClickHandler = null,
        on_backdrop_click: ?tree_mod.ClickHandler = null,
    }, kids: []const Node) Node {
        return .{
            .key = o.key,
            .payload = .{ .overlay_layer = .{
                .modal = o.modal,
                .block_underneath = o.block_underneath,
                .ctx = o.ctx,
                .on_escape = o.on_escape,
                .on_backdrop_click = o.on_backdrop_click,
            } },
            .children = dupeKids(kids),
        };
    }

    pub fn conversationRow(o: struct {
        key: u64 = 0,
        name: []const u8,
        preview: []const u8 = "",
        time: []const u8 = "",
        unread: u32 = 0,
        muted: bool = false,
        pinned: bool = false,
        online: bool = false,
        selected: bool = false,
        avatar_image: u32 = 0,
        ctx: ?*anyopaque = null,
        on_click: ?tree_mod.ClickHandler = null,
    }) Node {
        return .{
            .key = o.key,
            .focusable = true,
            .payload = .{ .conv_row = .{
                .name = o.name,
                .preview = o.preview,
                .time = o.time,
                .unread = o.unread,
                .muted = o.muted,
                .pinned = o.pinned,
                .online = o.online,
                .selected = o.selected,
                .avatar_image = o.avatar_image,
                .ctx = o.ctx,
                .on_click = o.on_click,
            } },
        };
    }

    pub fn messageBubble(o: struct {
        key: u64 = 0,
        own: bool = false,
        author: []const u8 = "",
        text: []const u8 = "",
        time: []const u8 = "",
        quote_author: ?[]const u8 = null,
        quote_text: ?[]const u8 = null,
        status: chat_mod.MsgStatus = .none,
        edited: bool = false,
        edited_label: []const u8 = "edited",
        placeholder: bool = false,
        highlight: bool = false,
        pinned: bool = false,
        essence: bool = false,
        pos: chat_mod.GroupPos = .single,
        show_author: bool = true,
        avatar_image: u32 = 0,
        max_width_ratio: f32 = 0.68,
        ctx: ?*anyopaque = null,
        on_click: ?tree_mod.ClickHandler = null,
        on_quote_click: ?tree_mod.ClickHandler = null,
        on_right_click: ?tree_mod.RightClickHandler = null,
        on_double_click: ?tree_mod.ClickHandler = null,
    }) Node {
        return .{
            .key = o.key,
            .payload = .{ .msg_bubble = .{
                .own = o.own,
                .author = o.author,
                .text = o.text,
                .time = o.time,
                .quote_author = o.quote_author,
                .quote_text = o.quote_text,
                .status = o.status,
                .edited = o.edited,
                .edited_label = o.edited_label,
                .placeholder = o.placeholder,
                .highlight = o.highlight,
                .pinned = o.pinned,
                .essence = o.essence,
                .pos = o.pos,
                .show_author = o.show_author,
                .avatar_image = o.avatar_image,
                .max_width_ratio = o.max_width_ratio,
                .ctx = o.ctx,
                .on_click = o.on_click,
                .on_quote_click = o.on_quote_click,
                .on_right_click = o.on_right_click,
                .on_double_click = o.on_double_click,
            } },
        };
    }

    pub fn timeDivider(str: []const u8) Node {
        return .{ .payload = .{ .time_divider = .{ .str = str } } };
    }

    pub fn systemNotice(str: []const u8, o: struct { key: u64 = 0, ctx: ?*anyopaque = null, on_right_click: ?tree_mod.RightClickHandler = null }) Node {
        return .{ .key = o.key, .payload = .{ .sys_notice = .{ .str = str, .ctx = o.ctx, .on_right_click = o.on_right_click } } };
    }

    pub fn imRegion(k: u64, ctx: ?*anyopaque, draw_fn: tree_mod.ImRegionFn) Node {
        return .{ .key = k, .payload = .{ .im_region = .{ .ctx = ctx, .draw_fn = draw_fn } } };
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

/// Embeds a retained declarative subtree inside any layout rectangle.
pub fn mountRetained(
    rect: Rect,
    tree: *RetainedTree,
    state_ptr: anytype,
    comptime build_fn: fn (*BuildContext, @TypeOf(state_ptr)) Node,
) void {
    const prev_tree = g_active_tree;
    g_active_tree = tree;
    defer g_active_tree = prev_tree;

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

/// Mounts a tree that owns its whole window.
fn mountWindow(tree: *RetainedTree, state_ptr: anytype, comptime build_fn: fn (*BuildContext, @TypeOf(state_ptr)) Node) void {
    const u = ui.get();
    mountRetained(Rect.xywh(0, 0, u.viewport.x, u.viewport.y), tree, state_ptr, build_fn);
    // A drop-down whose owner was not painted (scrolled away, page changed)
    // would otherwise keep blocking the area it covered.
    if (!u.popup_drawn) u.open_popup_id = 0;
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
            mountWindow(&self.tree, self.user_state, build_fn);
        }
    };
    var gpa_inst: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa_inst.deinit();
    var wrap: Wrapper = .{
        .user_state = state_ptr,
        .tree = RetainedTree.init(gpa_inst.allocator()),
    };
    defer wrap.tree.deinit();
    const prev_tree = g_active_tree;
    g_active_tree = &wrap.tree;
    defer g_active_tree = prev_tree;
    try app.run(opts, &wrap, Wrapper.frame);
}

/// Opens a secondary window driven by its own retained tree. Needs a running app.
pub fn openWindow(
    opts: window_mod.WindowOptions,
    state_ptr: anytype,
    comptime build_fn: fn (*BuildContext, @TypeOf(state_ptr)) Node,
) !window_mod.WindowId {
    const wm = window_mod.activeManager() orelse return error.NoActiveApp;
    const StatePtr = @TypeOf(state_ptr);
    const Hosted = struct {
        user_state: StatePtr,
        tree: RetainedTree,
        allocator: std.mem.Allocator,

        fn frame(raw: ?*anyopaque, _: window_mod.WindowId) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            mountWindow(&self.tree, self.user_state, build_fn);
        }

        fn destroy(raw: ?*anyopaque) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.tree.deinit();
            self.allocator.destroy(self);
        }
    };
    const self = try wm.allocator.create(Hosted);
    self.* = .{ .user_state = state_ptr, .tree = RetainedTree.init(wm.allocator), .allocator = wm.allocator };
    errdefer Hosted.destroy(self);

    var options = opts;
    options.on_destroy = Hosted.destroy;
    return wm.openWindow(options, self, Hosted.frame);
}

test "automatic keys do not shift when an earlier sibling subtree grows" {
    var tree = RetainedTree.init(std.testing.allocator);
    defer tree.deinit();
    var cx: BuildContext = .{ .tree = &tree };

    const Lookup = struct {
        fn divider_key(t: *const RetainedTree) u64 {
            for (t.nodes.items) |n| if (n.alive and n.payload == .divider) return n.key;
            return 0;
        }
    };
    const one = [_]Node{el.badge("a", .info)};
    const two = [_]Node{ el.badge("a", .info), el.badge("b", .info) };
    var keys: [2]u64 = undefined;
    for ([_][]const Node{ &one, &two }, 0..) |messages, pass| {
        tree.clearNodes();
        const timeline: Node = .{ .payload = .{ .column = .{} }, .children = messages };
        const page: Node = .{ .payload = .{ .column = .{} }, .children = &.{ timeline, el.divider() } };
        _ = cx.realize(page, NodeId.invalid);
        keys[pass] = Lookup.divider_key(&tree);
    }
    try std.testing.expect(keys[0] != 0);
    try std.testing.expectEqual(keys[0], keys[1]);
}

test "BuildContext realizes declarative hierarchy into RetainedTree" {
    const gpa = std.testing.allocator;
    var tree = RetainedTree.init(gpa);
    defer tree.deinit();

    var flag = false;
    var input_buf: [64]u8 = undefined;
    var cx: BuildContext = .{ .tree = &tree };
    const ctx_ptr = cx.create(u32, 42);
    try std.testing.expectEqual(@as(u32, 42), ctx_ptr.*);
    try std.testing.expect(key("timeline") != 0);
    try std.testing.expect(keyIdx("row", 1) != keyIdx("row", 2));

    const desc = el.column(.{ .gap = 12 }, &.{
        el.text("Hello MoonUI 2.0", .{ .size = 20, .weight = .bold }),
        el.row(.{ .gap = 8 }, &.{
            el.toggle("Enable", &flag, .{}),
            el.badge("Ready", .success),
        }),
        el.textField(.{ .key = key("search"), .buf = &input_buf, .hint = "Search" }),
        el.dialog(.{ .key = key("dlg"), .title = "Highlights" }, &.{
            el.messageBubble(.{ .key = keyIdx("m", 0), .author = "Alice", .text = "Pinned note", .pinned = true, .essence = true }),
        }),
    });
    const root_id = cx.realize(.{ .key = 1, .payload = .root, .children = &.{desc} }, NodeId.invalid);
    tree.root_id = root_id;
    try std.testing.expectEqual(@as(usize, 9), tree.nodeCount());
}
