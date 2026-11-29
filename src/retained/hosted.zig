//! Retained constructors for controls and components whose drawing routine is
//! shared with the internal engine. Each one is a `.host` node: the tree lays it
//! out, masks its input when an overlay covers it, and runs the routine inside
//! the node's rect. Use them through `moonui.el`.
//!
//! Strings and slices passed to these constructors are copied where they are
//! typically stack temporaries (item lists, menus, tree nodes, chart series).
//! Other strings must stay valid until the frame ends (literals or `cx.fmt`).
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const icons = @import("../icons.zig");
const widgets = @import("../widgets.zig");
const layout = @import("../layout.zig");
const drawlist = @import("../drawlist.zig");
const devtools = @import("../devtools.zig");
const command = @import("../components/command.zig");
const menubar = @import("../components/menubar.zig");
const datatable = @import("../components/datatable.zig");
const treeview = @import("../components/treeview.zig");
const code_editor = @import("../components/code_editor.zig");
const markdown = @import("../components/markdown.zig");
const pickers = @import("../components/pickers.zig");
const charts = @import("../components/charts.zig");
const canvas_mod = @import("../components/canvas.zig");
const tree_mod = @import("tree.zig");
const dsl = @import("dsl.zig");

const Rect = math.Rect;
const Vec2 = math.Vec2;
const v2 = math.v2;
const Node = dsl.Node;
const Extent = tree_mod.Extent;
const ClickHandler = tree_mod.ClickHandler;
const BoolHandler = tree_mod.BoolHandler;
const FloatHandler = tree_mod.FloatHandler;
const IntHandler = tree_mod.IntHandler;
const IndexHandler = tree_mod.IndexHandler;

pub const IdHandler = *const fn (?*anyopaque, u32) void;
pub const DataGridHandler = *const fn (?*anyopaque, datatable.DataGridEvent) void;
pub const TreeHandler = *const fn (?*anyopaque, treeview.TreeEvent) void;
pub const DrawHandler = *const fn (?*anyopaque, *drawlist.DrawList) void;

// ---- Hosting helpers ----

const Placement = struct {
    key: u64 = 0,
    width: Extent = .fill,
    height: Extent = .fit,
    estimate: Vec2 = v2(200, 32),
    modal: bool = false,
};

/// Boxes `params` in the frame arena and wraps its `draw` method in a host node.
fn host(params: anytype, place: Placement) Node {
    const P = @TypeOf(params);
    const Thunk = struct {
        fn paint(raw: *anyopaque, r: Rect) void {
            const self: *P = @ptrCast(@alignCast(raw));
            self.draw(r);
        }
    };
    const boxed = dsl.buildAlloc().create(P) catch @panic("BuildContext OOM");
    boxed.* = params;
    return .{
        .key = place.key,
        .payload = .{ .host = .{
            .ctx = boxed,
            .paint = Thunk.paint,
            .width = place.width,
            .height = place.height,
            .estimate = place.estimate,
            .modal = place.modal,
        } },
    };
}

/// A value given either by pointer (updated in place) or by value.
fn Bound(comptime T: type) type {
    return struct {
        ptr: ?*T,
        val: T,

        fn of(v: anytype) @This() {
            if (@TypeOf(v) == *T) return .{ .ptr = v, .val = v.* };
            return .{ .ptr = null, .val = v };
        }

        fn get(self: @This()) T {
            return if (self.ptr) |p| p.* else self.val;
        }

        fn set(self: @This(), v: T) void {
            if (self.ptr) |p| p.* = v;
        }
    };
}

fn dupe(comptime T: type, items: []const T) []const T {
    return dsl.buildAlloc().dupe(T, items) catch &.{};
}

fn dupeZ(s: []const u8) [:0]const u8 {
    return dsl.buildAlloc().dupeSentinel(u8, s, 0) catch "";
}

fn dupeLabels(items: []const []const u8) []const [:0]const u8 {
    const out = dsl.buildAlloc().alloc([:0]const u8, items.len) catch return &.{};
    for (items, out) |item, *slot| slot.* = dupeZ(item);
    return out;
}

fn dupeStrings(items: []const []const u8) []const []const u8 {
    const out = dsl.buildAlloc().alloc([]const u8, items.len) catch return &.{};
    for (items, out) |item, *slot| slot.* = dsl.buildAlloc().dupe(u8, item) catch "";
    return out;
}

fn fixed(px: ?f32) Extent {
    return if (px) |v| .{ .px = v } else .fill;
}

fn widgetWidth(px: ?f32) widgets.Width {
    return if (px) |v| .{ .px = v } else .fill;
}

// ---- Text-like controls ----

pub fn link(lbl: []const u8, o: struct { key: u64 = 0, ctx: ?*anyopaque = null, on_click: ?ClickHandler = null }) Node {
    const P = struct {
        label: [:0]const u8,
        ctx: ?*anyopaque,
        on_click: ?ClickHandler,
        fn draw(self: *const @This(), _: Rect) void {
            if (widgets.link(self.label)) if (self.on_click) |cb| cb(self.ctx);
        }
    };
    return host(P{ .label = dupeZ(lbl), .ctx = o.ctx, .on_click = o.on_click }, .{ .key = o.key, .width = .fit, .estimate = v2(80, 20) });
}

pub fn kbd(str: []const u8, o: struct { key: u64 = 0 }) Node {
    const P = struct {
        str: []const u8,
        fn draw(self: *const @This(), _: Rect) void {
            widgets.kbd(self.str);
        }
    };
    return host(P{ .str = str }, .{ .key = o.key, .width = .fit, .estimate = v2(32, 20) });
}

// ---- Selection ----

pub fn radio(lbl: []const u8, selected: bool, o: struct { key: u64 = 0, ctx: ?*anyopaque = null, on_click: ?ClickHandler = null }) Node {
    const P = struct {
        label: [:0]const u8,
        selected: bool,
        ctx: ?*anyopaque,
        on_click: ?ClickHandler,
        fn draw(self: *const @This(), _: Rect) void {
            if (widgets.radio(self.label, self.selected)) if (self.on_click) |cb| cb(self.ctx);
        }
    };
    return host(P{ .label = dupeZ(lbl), .selected = selected, .ctx = o.ctx, .on_click = o.on_click }, .{ .key = o.key, .width = .fit, .estimate = v2(100, 28) });
}

/// `index` is a `usize`, or a `*usize` that is updated in place.
pub fn radioGroup(labels: []const []const u8, index: anytype, o: struct {
    key: u64 = 0,
    horizontal: bool = false,
    ctx: ?*anyopaque = null,
    on_change: ?IndexHandler = null,
}) Node {
    const P = struct {
        labels: []const [:0]const u8,
        index: Bound(usize),
        horizontal: bool,
        ctx: ?*anyopaque,
        on_change: ?IndexHandler,
        fn draw(self: *const @This(), _: Rect) void {
            const current = self.index.get();
            for (self.labels, 0..) |lbl, i| {
                if (self.horizontal and i > 0) layout.sameLine(.lg);
                ui.get().pushIdInt(i);
                defer ui.get().popId();
                if (widgets.radio(lbl, current == i) and current != i) {
                    self.index.set(i);
                    if (self.on_change) |cb| cb(self.ctx, i);
                }
            }
        }
    };
    return host(P{ .labels = dupeLabels(labels), .index = .of(index), .horizontal = o.horizontal, .ctx = o.ctx, .on_change = o.on_change }, .{
        .key = o.key,
        .width = if (o.horizontal) .fit else .fill,
        .estimate = v2(240, 28),
    });
}

/// Underlined tab strip. `index` is a `usize` or a `*usize`.
pub fn tabs(items: []const []const u8, index: anytype, o: struct { key: u64 = 0, ctx: ?*anyopaque = null, on_change: ?IndexHandler = null }) Node {
    const P = struct {
        items: []const [:0]const u8,
        index: Bound(usize),
        ctx: ?*anyopaque,
        on_change: ?IndexHandler,
        fn draw(self: *const @This(), _: Rect) void {
            var i = self.index.get();
            if (widgets.tabs("##tabs", self.items, &i)) {
                self.index.set(i);
                if (self.on_change) |cb| cb(self.ctx, i);
            }
        }
    };
    return host(P{ .items = dupeLabels(items), .index = .of(index), .ctx = o.ctx, .on_change = o.on_change }, .{ .key = o.key, .estimate = v2(320, 36) });
}

/// Drop-down list. `index` is a `usize` or a `*usize`.
pub fn select(items: []const []const u8, index: anytype, o: struct {
    key: u64 = 0,
    width: ?f32 = null,
    size: widgets.ControlSize = .md,
    placeholder: []const u8 = "Select...",
    ctx: ?*anyopaque = null,
    on_change: ?IndexHandler = null,
}) Node {
    const P = struct {
        items: []const [:0]const u8,
        index: Bound(usize),
        size: widgets.ControlSize,
        placeholder: [:0]const u8,
        ctx: ?*anyopaque,
        on_change: ?IndexHandler,
        width: ?f32,
        fn draw(self: *const @This(), r: Rect) void {
            var i = self.index.get();
            if (widgets.select("##select", self.items, &i, .{ .width = .{ .px = self.width orelse r.w() }, .size = self.size, .placeholder = self.placeholder })) {
                self.index.set(i);
                if (self.on_change) |cb| cb(self.ctx, i);
            }
        }
    };
    return host(P{ .items = dupeLabels(items), .index = .of(index), .size = o.size, .placeholder = dupeZ(o.placeholder), .ctx = o.ctx, .on_change = o.on_change, .width = o.width }, .{
        .key = o.key,
        .width = fixed(o.width),
        .height = .{ .px = o.size.height() },
        .estimate = v2(200, o.size.height()),
    });
}

/// Slider with its label and current value (`el.slider` with `.labeled`).
pub fn sliderField(lbl: []const u8, value: anytype, min_v: f32, max_v: f32, o: struct {
    key: u64 = 0,
    step: f32 = 0,
    decimals: u8 = 0,
    suffix: []const u8 = "",
    disabled: bool = false,
    width: ?f32 = null,
    ctx: ?*anyopaque = null,
    on_change: ?FloatHandler = null,
}) Node {
    const P = struct {
        label: [:0]const u8,
        value: Bound(f32),
        min: f32,
        max: f32,
        step: f32,
        decimals: u8,
        suffix: []const u8,
        disabled: bool,
        ctx: ?*anyopaque,
        on_change: ?FloatHandler,
        width: ?f32,
        fn draw(self: *const @This(), r: Rect) void {
            var v = self.value.get();
            if (widgets.slider(self.label, &v, self.min, self.max, .{
                .step = self.step,
                .decimals = self.decimals,
                .suffix = self.suffix,
                .disabled = self.disabled,
                .width = .{ .px = self.width orelse r.w() },
            })) {
                self.value.set(v);
                if (self.on_change) |cb| cb(self.ctx, v);
            }
        }
    };
    return host(P{
        .label = dupeZ(lbl),
        .value = .of(value),
        .min = min_v,
        .max = max_v,
        .step = o.step,
        .decimals = o.decimals,
        .suffix = o.suffix,
        .disabled = o.disabled,
        .ctx = o.ctx,
        .on_change = o.on_change,
        .width = o.width,
    }, .{ .key = o.key, .width = fixed(o.width), .estimate = v2(240, 44) });
}

/// Integer slider with its label (`el.sliderInt` with `.label`).
pub fn sliderIntField(lbl: []const u8, value: anytype, min_v: i32, max_v: i32, o: struct {
    key: u64 = 0,
    step: i32 = 1,
    disabled: bool = false,
    width: ?f32 = null,
    ctx: ?*anyopaque = null,
    on_change: ?IntHandler = null,
}) Node {
    const P = struct {
        label: [:0]const u8,
        value: Bound(i32),
        min: i32,
        max: i32,
        step: i32,
        disabled: bool,
        ctx: ?*anyopaque,
        on_change: ?IntHandler,
        width: ?f32,
        fn draw(self: *const @This(), r: Rect) void {
            var v = self.value.get();
            const before = v;
            _ = widgets.sliderInt(self.label, &v, self.min, self.max, .{
                .step = @floatFromInt(self.step),
                .disabled = self.disabled,
                .width = .{ .px = self.width orelse r.w() },
            });
            if (v != before) {
                self.value.set(v);
                if (self.on_change) |cb| cb(self.ctx, v);
            }
        }
    };
    return host(P{
        .label = dupeZ(lbl),
        .value = .of(value),
        .min = min_v,
        .max = max_v,
        .step = o.step,
        .disabled = o.disabled,
        .ctx = o.ctx,
        .on_change = o.on_change,
        .width = o.width,
    }, .{ .key = o.key, .width = fixed(o.width), .estimate = v2(240, 44) });
}

// ---- Display ----

pub fn progressIndeterminate(o: struct { key: u64 = 0, tone: ui.Tone = .accent, height: f32 = 6, width: ?f32 = null }) Node {
    const P = struct {
        tone: ui.Tone,
        height: f32,
        fn draw(self: *const @This(), r: Rect) void {
            widgets.progressIndeterminate(.{ .tone = self.tone, .height = self.height, .width = .{ .px = r.w() } });
        }
    };
    return host(P{ .tone = o.tone, .height = o.height }, .{ .key = o.key, .width = fixed(o.width), .height = .{ .px = o.height }, .estimate = v2(160, o.height) });
}

pub fn sparkline(values: []const f32, o: struct {
    key: u64 = 0,
    height: f32 = 48,
    width: ?f32 = null,
    tone: ui.Tone = .accent,
    fill: bool = true,
    thickness: f32 = 2,
}) Node {
    const P = struct {
        values: []const f32,
        height: f32,
        tone: ui.Tone,
        fill: bool,
        thickness: f32,
        fn draw(self: *const @This(), r: Rect) void {
            widgets.sparkline(self.values, .{ .height = self.height, .width = .{ .px = r.w() }, .tone = self.tone, .fill = self.fill, .thickness = self.thickness });
        }
    };
    return host(P{ .values = dupe(f32, values), .height = o.height, .tone = o.tone, .fill = o.fill, .thickness = o.thickness }, .{
        .key = o.key,
        .width = fixed(o.width),
        .height = .{ .px = o.height },
        .estimate = v2(160, o.height),
    });
}

/// Metric: label, large value and an optional percent change.
pub fn stat(lbl: []const u8, value: []const u8, delta_pct: ?f32, o: struct { key: u64 = 0 }) Node {
    const P = struct {
        label: []const u8,
        value: []const u8,
        delta: ?f32,
        fn draw(self: *const @This(), _: Rect) void {
            widgets.stat(self.label, self.value, self.delta);
        }
    };
    return host(P{ .label = lbl, .value = value, .delta = delta_pct }, .{ .key = o.key, .estimate = v2(160, 76) });
}

// ---- Navigation ----

pub fn brand(title: []const u8, subtitle: ?[]const u8, ic: icons.Icon, o: struct { key: u64 = 0 }) Node {
    const P = struct {
        title: []const u8,
        subtitle: ?[]const u8,
        ic: icons.Icon,
        fn draw(self: *const @This(), _: Rect) void {
            layout.sidebarBrand(self.title, self.subtitle, self.ic);
        }
    };
    return host(P{ .title = title, .subtitle = subtitle, .ic = ic }, .{ .key = o.key, .height = .{ .px = 44 }, .estimate = v2(200, 44) });
}

pub fn navSection(title: []const u8, o: struct { key: u64 = 0 }) Node {
    const P = struct {
        title: []const u8,
        fn draw(self: *const @This(), _: Rect) void {
            layout.navSection(self.title);
        }
    };
    return host(P{ .title = title }, .{ .key = o.key, .estimate = v2(200, 28) });
}

pub fn navItem(ic: icons.Icon, lbl: []const u8, active: bool, o: struct {
    key: u64 = 0,
    count: u32 = 0,
    tooltip: ?[]const u8 = null,
    ctx: ?*anyopaque = null,
    on_click: ?ClickHandler = null,
}) Node {
    const P = struct {
        ic: icons.Icon,
        label: [:0]const u8,
        active: bool,
        count: u32,
        tooltip: ?[:0]const u8,
        ctx: ?*anyopaque,
        on_click: ?ClickHandler,
        fn draw(self: *const @This(), _: Rect) void {
            if (layout.navItem(self.ic, self.label, self.active, .{ .count = self.count, .tooltip = self.tooltip })) {
                if (self.on_click) |cb| cb(self.ctx);
            }
        }
    };
    return host(P{
        .ic = ic,
        .label = dupeZ(lbl),
        .active = active,
        .count = o.count,
        .tooltip = if (o.tooltip) |t| dupeZ(t) else null,
        .ctx = o.ctx,
        .on_click = o.on_click,
    }, .{ .key = o.key, .height = .{ .px = 36 }, .estimate = v2(200, 36) });
}

// ---- Pickers ----

pub fn numberInput(lbl: []const u8, value: *f32, o: struct {
    key: u64 = 0,
    options: pickers.NumberInputOptions = .{},
    ctx: ?*anyopaque = null,
    on_change: ?FloatHandler = null,
}) Node {
    const P = struct {
        label: [:0]const u8,
        value: *f32,
        options: pickers.NumberInputOptions,
        ctx: ?*anyopaque,
        on_change: ?FloatHandler,
        fn draw(self: *const @This(), _: Rect) void {
            if (pickers.numberInput(self.label, self.value, self.options)) {
                if (self.on_change) |cb| cb(self.ctx, self.value.*);
            }
        }
    };
    return host(P{ .label = dupeZ(lbl), .value = value, .options = o.options, .ctx = o.ctx, .on_change = o.on_change }, .{ .key = o.key, .estimate = v2(240, 56) });
}

pub fn colorPicker(value: *Color, o: struct { key: u64 = 0, ctx: ?*anyopaque = null, on_change: ?ClickHandler = null }) Node {
    const P = struct {
        value: *Color,
        ctx: ?*anyopaque,
        on_change: ?ClickHandler,
        fn draw(self: *const @This(), _: Rect) void {
            if (pickers.colorPicker("##color", self.value)) if (self.on_change) |cb| cb(self.ctx);
        }
    };
    return host(P{ .value = value, .ctx = o.ctx, .on_change = o.on_change }, .{ .key = o.key, .estimate = v2(240, 220) });
}

pub fn calendar(date: *pickers.Date, o: struct { key: u64 = 0, ctx: ?*anyopaque = null, on_change: ?ClickHandler = null }) Node {
    const P = struct {
        date: *pickers.Date,
        ctx: ?*anyopaque,
        on_change: ?ClickHandler,
        fn draw(self: *const @This(), _: Rect) void {
            if (pickers.calendar("##calendar", self.date)) if (self.on_change) |cb| cb(self.ctx);
        }
    };
    return host(P{ .date = date, .ctx = o.ctx, .on_change = o.on_change }, .{ .key = o.key, .estimate = v2(260, 260) });
}

pub fn comboBox(lbl: []const u8, items: []const []const u8, selected: *usize, filter_buf: []u8, o: struct {
    key: u64 = 0,
    ctx: ?*anyopaque = null,
    on_change: ?IndexHandler = null,
}) Node {
    const P = struct {
        label: [:0]const u8,
        items: []const [:0]const u8,
        selected: *usize,
        filter: []u8,
        ctx: ?*anyopaque,
        on_change: ?IndexHandler,
        fn draw(self: *const @This(), _: Rect) void {
            if (pickers.comboBox(self.label, self.items, self.selected, self.filter)) {
                if (self.on_change) |cb| cb(self.ctx, self.selected.*);
            }
        }
    };
    return host(P{ .label = dupeZ(lbl), .items = dupeLabels(items), .selected = selected, .filter = filter_buf, .ctx = o.ctx, .on_change = o.on_change }, .{
        .key = o.key,
        .estimate = v2(280, 56),
    });
}

pub fn tagInput(lbl: []const u8, tags: *std.ArrayList([]const u8), gpa: std.mem.Allocator, input_buf: []u8, o: struct {
    key: u64 = 0,
    ctx: ?*anyopaque = null,
    on_change: ?ClickHandler = null,
}) Node {
    const P = struct {
        label: [:0]const u8,
        tags: *std.ArrayList([]const u8),
        gpa: std.mem.Allocator,
        buf: []u8,
        ctx: ?*anyopaque,
        on_change: ?ClickHandler,
        fn draw(self: *const @This(), _: Rect) void {
            if (pickers.tagInput(self.label, self.tags, self.gpa, self.buf)) {
                if (self.on_change) |cb| cb(self.ctx);
            }
        }
    };
    return host(P{ .label = dupeZ(lbl), .tags = tags, .gpa = gpa, .buf = input_buf, .ctx = o.ctx, .on_change = o.on_change }, .{
        .key = o.key,
        .estimate = v2(320, 90),
    });
}

pub fn pathPicker(lbl: []const u8, buf: []u8, o: struct {
    key: u64 = 0,
    pick_folder: bool = false,
    ctx: ?*anyopaque = null,
    on_change: ?ClickHandler = null,
}) Node {
    const P = struct {
        label: [:0]const u8,
        buf: []u8,
        pick_folder: bool,
        ctx: ?*anyopaque,
        on_change: ?ClickHandler,
        fn draw(self: *const @This(), _: Rect) void {
            if (pickers.pathPicker(self.label, self.buf, self.pick_folder)) {
                if (self.on_change) |cb| cb(self.ctx);
            }
        }
    };
    return host(P{ .label = dupeZ(lbl), .buf = buf, .pick_folder = o.pick_folder, .ctx = o.ctx, .on_change = o.on_change }, .{
        .key = o.key,
        .estimate = v2(320, 56),
    });
}

pub fn pagination(page: *usize, total_pages: usize, o: struct { key: u64 = 0, ctx: ?*anyopaque = null, on_change: ?IndexHandler = null }) Node {
    const P = struct {
        page: *usize,
        total: usize,
        ctx: ?*anyopaque,
        on_change: ?IndexHandler,
        fn draw(self: *const @This(), _: Rect) void {
            if (pickers.pagination("##pages", self.page, self.total)) {
                if (self.on_change) |cb| cb(self.ctx, self.page.*);
            }
        }
    };
    return host(P{ .page = page, .total = total_pages, .ctx = o.ctx, .on_change = o.on_change }, .{ .key = o.key, .estimate = v2(280, 32) });
}

pub fn stepper(steps: []const []const u8, current: usize, o: struct { key: u64 = 0 }) Node {
    const P = struct {
        steps: []const []const u8,
        current: usize,
        fn draw(self: *const @This(), _: Rect) void {
            pickers.stepper(self.steps, self.current);
        }
    };
    return host(P{ .steps = dupeStrings(steps), .current = current }, .{ .key = o.key, .estimate = v2(320, 40) });
}

/// Accordion header; add the body to the tree yourself while `open.*` is true.
pub fn accordion(title: []const u8, open: *bool, o: struct { key: u64 = 0, ctx: ?*anyopaque = null, on_change: ?BoolHandler = null }) Node {
    const P = struct {
        title: [:0]const u8,
        open: *bool,
        ctx: ?*anyopaque,
        on_change: ?BoolHandler,
        fn draw(self: *const @This(), _: Rect) void {
            const before = self.open.*;
            _ = pickers.accordion(self.title, self.open);
            if (self.open.* != before) if (self.on_change) |cb| cb(self.ctx, self.open.*);
        }
    };
    return host(P{ .title = dupeZ(title), .open = open, .ctx = o.ctx, .on_change = o.on_change }, .{ .key = o.key, .estimate = v2(320, 36) });
}

// ---- Charts ----

fn dupeSeries(series: []const charts.Series) []const charts.Series {
    const out = dsl.buildAlloc().alloc(charts.Series, series.len) catch return &.{};
    for (series, out) |s, *slot| {
        slot.* = s;
        slot.values = dupe(f32, s.values);
    }
    return out;
}

pub fn lineChart(series: []const charts.Series, o: struct {
    key: u64 = 0,
    height: ?f32 = 220,
    x_labels: []const []const u8 = &.{},
    show_grid: bool = true,
    show_legend: bool = true,
}) Node {
    const P = struct {
        series: []const charts.Series,
        options: charts.ChartOptions,
        fn draw(self: *const @This(), r: Rect) void {
            var opts = self.options;
            opts.height = r.h();
            charts.lineChart("##line", r, self.series, opts);
        }
    };
    return host(P{
        .series = dupeSeries(series),
        .options = .{ .x_labels = dupeStrings(o.x_labels), .show_grid = o.show_grid, .show_legend = o.show_legend },
    }, .{ .key = o.key, .height = fixed(o.height), .estimate = v2(360, 220) });
}

pub fn barChart(labels: []const []const u8, values: []const f32, o: struct { key: u64 = 0, height: ?f32 = 220, color: ?Color = null }) Node {
    const P = struct {
        labels: []const []const u8,
        values: []const f32,
        color: Color,
        fn draw(self: *const @This(), r: Rect) void {
            charts.barChart(r, self.labels, self.values, self.color);
        }
    };
    return host(P{ .labels = dupeStrings(labels), .values = dupe(f32, values), .color = o.color orelse ui.get().theme.palette.accent }, .{
        .key = o.key,
        .height = fixed(o.height),
        .estimate = v2(360, 220),
    });
}

pub fn donutChart(slices: []const charts.PieSlice, o: struct { key: u64 = 0, height: ?f32 = 220, width: ?f32 = null, thickness: f32 = 16 }) Node {
    const P = struct {
        slices: []const charts.PieSlice,
        thickness: f32,
        fn draw(self: *const @This(), r: Rect) void {
            charts.donutChart(r, self.slices, self.thickness);
        }
    };
    return host(P{ .slices = dupe(charts.PieSlice, slices), .thickness = o.thickness }, .{
        .key = o.key,
        .width = fixed(o.width),
        .height = fixed(o.height),
        .estimate = v2(220, 220),
    });
}

// ---- Data & document views ----

pub fn markdownView(md: []const u8, o: struct { key: u64 = 0 }) Node {
    const P = struct {
        md: []const u8,
        fn draw(self: *const @This(), _: Rect) void {
            markdown.markdownView("##markdown", self.md);
        }
    };
    return host(P{ .md = md }, .{ .key = o.key, .estimate = v2(480, 320) });
}

/// Virtualized table. `state` and `columns` (resized in place) must outlive the
/// frame. `ctx` is passed to both `cell` and `on_event`. Without `height` it fills
/// the space it is given, so wrap it in `el.expanded` inside a column.
pub fn dataGrid(o: struct {
    key: u64 = 0,
    state: *datatable.DataGridState,
    columns: []datatable.Column,
    row_count: usize,
    cell: datatable.CellTextFn,
    ctx: ?*anyopaque = null,
    on_event: ?DataGridHandler = null,
    height: ?f32 = null,
}) Node {
    const P = struct {
        state: *datatable.DataGridState,
        columns: []datatable.Column,
        row_count: usize,
        cell: datatable.CellTextFn,
        ctx: ?*anyopaque,
        on_event: ?DataGridHandler,
        fn draw(self: *const @This(), r: Rect) void {
            const ev = datatable.dataGrid("##grid", r, self.state, self.columns, self.row_count, self.ctx, self.cell);
            const happened = ev.sorted_col != null or ev.activated_row != null or ev.context_row != null or ev.selection_changed;
            if (happened) if (self.on_event) |cb| cb(self.ctx, ev);
        }
    };
    return host(P{ .state = o.state, .columns = o.columns, .row_count = o.row_count, .cell = o.cell, .ctx = o.ctx, .on_event = o.on_event }, .{
        .key = o.key,
        .height = fixed(o.height),
        .estimate = v2(480, 320),
    });
}

fn dupeNodes(nodes: []const treeview.TreeNode) []const treeview.TreeNode {
    if (nodes.len == 0) return &.{};
    const out = dsl.buildAlloc().alloc(treeview.TreeNode, nodes.len) catch return &.{};
    for (nodes, out) |n, *slot| {
        slot.* = n;
        slot.children = dupeNodes(n.children);
    }
    return out;
}

pub fn treeView(o: struct {
    key: u64 = 0,
    state: *treeview.TreeViewState,
    roots: []const treeview.TreeNode,
    ctx: ?*anyopaque = null,
    on_event: ?TreeHandler = null,
    height: ?f32 = null,
}) Node {
    const P = struct {
        state: *treeview.TreeViewState,
        roots: []const treeview.TreeNode,
        ctx: ?*anyopaque,
        on_event: ?TreeHandler,
        fn draw(self: *const @This(), r: Rect) void {
            const ev = treeview.treeView("##tree", r, self.roots, self.state);
            const happened = ev.selected_id != null or ev.activated_id != null or ev.toggled_expand_id != null;
            if (happened) if (self.on_event) |cb| cb(self.ctx, ev);
        }
    };
    return host(P{ .state = o.state, .roots = dupeNodes(o.roots), .ctx = o.ctx, .on_event = o.on_event }, .{
        .key = o.key,
        .height = fixed(o.height),
        .estimate = v2(240, 320),
    });
}

pub fn codeEditor(o: struct {
    key: u64 = 0,
    state: *code_editor.CodeEditorState,
    ctx: ?*anyopaque = null,
    on_change: ?ClickHandler = null,
    height: ?f32 = null,
}) Node {
    const P = struct {
        state: *code_editor.CodeEditorState,
        ctx: ?*anyopaque,
        on_change: ?ClickHandler,
        fn draw(self: *const @This(), r: Rect) void {
            if (code_editor.codeEditor("##code", r, self.state)) if (self.on_change) |cb| cb(self.ctx);
        }
    };
    return host(P{ .state = o.state, .ctx = o.ctx, .on_change = o.on_change }, .{
        .key = o.key,
        .height = fixed(o.height),
        .estimate = v2(480, 320),
    });
}

/// Pan / zoom canvas; `draw` paints in world coordinates.
pub fn zoomCanvas(o: struct {
    key: u64 = 0,
    state: *canvas_mod.CanvasState,
    draw: DrawHandler,
    ctx: ?*anyopaque = null,
    height: ?f32 = null,
}) Node {
    const P = struct {
        state: *canvas_mod.CanvasState,
        draw_fn: DrawHandler,
        ctx: ?*anyopaque,
        fn draw(self: *const @This(), r: Rect) void {
            canvas_mod.beginCanvas("##canvas", r, self.state);
            defer canvas_mod.endCanvas();
            self.draw_fn(self.ctx, ui.get().dl());
        }
    };
    return host(P{ .state = o.state, .draw_fn = o.draw, .ctx = o.ctx }, .{ .key = o.key, .height = fixed(o.height), .estimate = v2(360, 240) });
}

pub fn imageViewer(o: struct {
    key: u64 = 0,
    state: *canvas_mod.CanvasState,
    image: u32,
    image_width: f32,
    image_height: f32,
    height: ?f32 = null,
}) Node {
    const P = struct {
        state: *canvas_mod.CanvasState,
        image: u32,
        w: f32,
        h: f32,
        fn draw(self: *const @This(), r: Rect) void {
            canvas_mod.imageViewer("##image", r, self.image, self.w, self.h, self.state);
        }
    };
    return host(P{ .state = o.state, .image = o.image, .w = o.image_width, .h = o.image_height }, .{
        .key = o.key,
        .height = fixed(o.height),
        .estimate = v2(360, 240),
    });
}

// ---- Desktop chrome ----

fn dupeEntries(entries: []const menubar.MenuEntry) []const menubar.MenuEntry {
    if (entries.len == 0) return &.{};
    const out = dsl.buildAlloc().alloc(menubar.MenuEntry, entries.len) catch return &.{};
    for (entries, out) |e, *slot| {
        slot.* = e;
        slot.children = dupeEntries(e.children);
    }
    return out;
}

fn dupeMenus(menus: []const menubar.TopMenu) []const menubar.TopMenu {
    const out = dsl.buildAlloc().alloc(menubar.TopMenu, menus.len) catch return &.{};
    for (menus, out) |m, *slot| slot.* = .{ .label = m.label, .items = dupeEntries(m.items) };
    return out;
}

/// Frameless window title bar. Make it the first node of the window's root column.
pub fn titleBar(o: struct {
    key: u64 = 0,
    title: []const u8,
    subtitle: ?[]const u8 = null,
    height: f32 = 38,
    icon: icons.Icon = .layers,
    menus: []const menubar.TopMenu = &.{},
    menu_state: ?*menubar.MenuBarState = null,
    search_hint: ?[]const u8 = "Search commands (Ctrl+K)",
    ctx: ?*anyopaque = null,
    on_menu: ?IdHandler = null,
    on_search: ?ClickHandler = null,
}) Node {
    const P = struct {
        options: menubar.TitleBarOptions,
        ctx: ?*anyopaque,
        on_menu: ?IdHandler,
        on_search: ?ClickHandler,
        fn draw(self: *const @This(), _: Rect) void {
            const res = menubar.titleBar(self.options);
            if (res.menu_id) |id| if (self.on_menu) |cb| cb(self.ctx, id);
            if (res.search_clicked) if (self.on_search) |cb| cb(self.ctx);
        }
    };
    return host(P{
        .options = .{
            .title = o.title,
            .subtitle = o.subtitle,
            .height = o.height,
            .icon = o.icon,
            .menus = dupeMenus(o.menus),
            .menu_state = o.menu_state,
            .search_hint = o.search_hint,
        },
        .ctx = o.ctx,
        .on_menu = o.on_menu,
        .on_search = o.on_search,
    }, .{
        .key = o.key,
        .height = .{ .px = o.height },
        .estimate = v2(640, o.height),
        .modal = if (o.menu_state) |m| m.open_top != null else false,
    });
}

pub fn menuBar(o: struct {
    key: u64 = 0,
    menus: []const menubar.TopMenu,
    state: *menubar.MenuBarState,
    height: f32 = 30,
    ctx: ?*anyopaque = null,
    on_menu: ?IdHandler = null,
}) Node {
    const P = struct {
        menus: []const menubar.TopMenu,
        state: *menubar.MenuBarState,
        ctx: ?*anyopaque,
        on_menu: ?IdHandler,
        fn draw(self: *const @This(), r: Rect) void {
            if (menubar.menuBar(r, self.menus, self.state)) |id| if (self.on_menu) |cb| cb(self.ctx, id);
        }
    };
    return host(P{ .menus = dupeMenus(o.menus), .state = o.state, .ctx = o.ctx, .on_menu = o.on_menu }, .{
        .key = o.key,
        .height = .{ .px = o.height },
        .estimate = v2(640, o.height),
        .modal = o.state.open_top != null,
    });
}

pub fn toolBar(items: []const menubar.ToolBarItem, o: struct { key: u64 = 0, height: f32 = 36, ctx: ?*anyopaque = null, on_click: ?IdHandler = null }) Node {
    const P = struct {
        items: []const menubar.ToolBarItem,
        ctx: ?*anyopaque,
        on_click: ?IdHandler,
        fn draw(self: *const @This(), r: Rect) void {
            if (menubar.toolBar(r, self.items)) |id| if (self.on_click) |cb| cb(self.ctx, id);
        }
    };
    return host(P{ .items = dupe(menubar.ToolBarItem, items), .ctx = o.ctx, .on_click = o.on_click }, .{
        .key = o.key,
        .height = .{ .px = o.height },
        .estimate = v2(640, o.height),
    });
}

pub fn breadcrumbBar(segments: []const []const u8, o: struct { key: u64 = 0, height: f32 = 28, ctx: ?*anyopaque = null, on_click: ?IndexHandler = null }) Node {
    const P = struct {
        segments: []const []const u8,
        ctx: ?*anyopaque,
        on_click: ?IndexHandler,
        fn draw(self: *const @This(), r: Rect) void {
            if (menubar.breadcrumbBar(r, self.segments)) |i| if (self.on_click) |cb| cb(self.ctx, i);
        }
    };
    return host(P{ .segments = dupeStrings(segments), .ctx = o.ctx, .on_click = o.on_click }, .{
        .key = o.key,
        .height = .{ .px = o.height },
        .estimate = v2(480, o.height),
    });
}

pub fn statusBar(segments: []const menubar.StatusSegment, o: struct { key: u64 = 0, height: f32 = 26 }) Node {
    const P = struct {
        segments: []const menubar.StatusSegment,
        fn draw(self: *const @This(), r: Rect) void {
            menubar.statusBar(r, self.segments);
        }
    };
    return host(P{ .segments = dupe(menubar.StatusSegment, segments) }, .{
        .key = o.key,
        .height = .{ .px = o.height },
        .estimate = v2(640, o.height),
    });
}

/// Command palette overlay. Place it last inside the root `el.stack`; it draws
/// nothing while `state.open` is false.
pub fn commandPalette(o: struct {
    key: u64 = 0,
    registry: *const command.CommandRegistry,
    state: *command.PaletteState,
    ctx: ?*anyopaque = null,
    on_execute: ?ClickHandler = null,
}) Node {
    const P = struct {
        registry: *const command.CommandRegistry,
        state: *command.PaletteState,
        ctx: ?*anyopaque,
        on_execute: ?ClickHandler,
        fn draw(self: *const @This(), _: Rect) void {
            if (command.commandPalette(self.registry, self.state)) if (self.on_execute) |cb| cb(self.ctx);
        }
    };
    return host(P{ .registry = o.registry, .state = o.state, .ctx = o.ctx, .on_execute = o.on_execute }, .{
        .key = o.key,
        .width = .{ .px = 0 },
        .height = .{ .px = 0 },
        .modal = o.state.open,
    });
}

/// Docked UI inspector. Inspects `tree`, or the window's own tree when null.
pub fn inspector(state: *devtools.InspectorState, o: struct { key: u64 = 0, tree: ?*tree_mod.RetainedTree = null }) Node {
    const P = struct {
        state: *devtools.InspectorState,
        tree: ?*tree_mod.RetainedTree,
        fn draw(self: *const @This(), r: Rect) void {
            devtools.drawDocked(r, self.state, self.tree);
        }
    };
    return host(P{ .state = state, .tree = o.tree orelse dsl.activeTree() }, .{
        .key = o.key,
        .height = .fill,
        .estimate = v2(280, 480),
    });
}
