//! MoonWin Native Component Gallery (Direct2D 1.1 + DirectComposition + DirectWrite),
//! built with the retained API (`ui.runApp` + `ui.el`).
const std = @import("std");
const mw = @import("moonui");
const el = mw.el;
const r = mw.retained;

const Node = r.Node;
const Cx = r.BuildContext;
const Insets = r.EdgeInsets;

const Page = enum { overview, components, forms, theming, performance };

const State = struct {
    page: Page = .overview,
    // components
    notifications: bool = true,
    autosave: bool = false,
    compact: bool = true,
    agree: bool = true,
    beta: bool = false,
    plan: usize = 1,
    volume: f32 = 64,
    quality: i32 = 3,
    range_tab: usize = 1,
    view_mode: usize = 0,
    tab: usize = 0,
    region: usize = 1,
    loading: bool = false,
    progress: f32 = 0.42,
    // forms
    name: mw.TextBuffer(64) = .init("Ada Lovelace"),
    email: mw.TextBuffer(96) = .init(""),
    password: mw.TextBuffer(64) = .init(""),
    search: mw.TextBuffer(64) = .init(""),
    bio: mw.TextBuffer(256) = .init(""),
    // overlays
    dialog_open: bool = false,
    menu_open: bool = false,
    menu_anchor: mw.Rect = mw.Rect.xywh(0, 0, 0, 0),
    // theming
    theme_index: usize = 0,
    accent_index: usize = 0,
    radius_scale: f32 = 1.0,
    motion: bool = true,
    clicks: u32 = 0,
};

const accents = [_]mw.Color{
    mw.Color.hex(0x7C6CFF), mw.Color.hex(0x3B82F6), mw.Color.hex(0x14B8A6),
    mw.Color.hex(0x22C55E), mw.Color.hex(0xF59E0B), mw.Color.hex(0xEF4444),
    mw.Color.hex(0xEC4899),
};

/// Usage: moonwin-native-gallery [--page overview|components|forms|theming|performance]
///                               [--theme 0..3] [--capture out.bmp]
pub fn main(init: std.process.Init) !void {
    var state: State = .{};
    var capture: ?[]const u8 = null;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var i: usize = 1;
    while (i + 1 < args.len) : (i += 2) {
        const k = args[i];
        const v = args[i + 1];
        if (std.mem.eql(u8, k, "--page")) {
            state.page = std.meta.stringToEnum(Page, v) orelse state.page;
        } else if (std.mem.eql(u8, k, "--capture")) {
            capture = v;
        } else if (std.mem.eql(u8, k, "--theme")) {
            state.theme_index = @min(std.fmt.parseInt(usize, v, 10) catch 0, mw.themes.all.len - 1);
        }
    }
    try mw.runApp(.{
        .title = "MoonWin Native Gallery (Direct2D + DirectComposition + DirectWrite)",
        .width = 1320,
        .height = 860,
        .theme = mw.themes.all[state.theme_index].*,
        .capture_path = capture,
        .capture_frames = 8,
    }, &state, build);
}

fn applyTheme(s: *State) void {
    var t = mw.themes.all[s.theme_index].*;
    if (s.accent_index > 0) t = t.withAccent(accents[s.accent_index - 1]);
    t = t.withRadius(s.radius_scale);
    t.motion.enabled = s.motion;
    mw.setTheme(t);
}

// ---------------------------------------------------------------- callbacks

/// Adapts `fn (*State) void` to a click handler.
fn act(comptime f: fn (*State) void) r.tree.ClickHandler {
    return struct {
        fn call(raw: ?*anyopaque) void {
            f(@ptrCast(@alignCast(raw.?)));
        }
    }.call;
}

fn countClick(s: *State) void {
    s.clicks += 1;
}
fn openDialog(s: *State) void {
    s.dialog_open = true;
}
fn closeDialog(s: *State) void {
    s.dialog_open = false;
}
fn deleteProject(s: *State) void {
    s.dialog_open = false;
    mw.toast(.danger, "Project deleted", .{ .description = "moonwin-demo was removed." });
}
fn startLoading(s: *State) void {
    s.loading = true;
}
fn stopLoading(s: *State) void {
    s.loading = false;
}
fn openMenu(s: *State) void {
    s.menu_anchor = r.nodeRect(r.key("more"));
    s.menu_open = true;
}
fn closeMenu(s: *State) void {
    s.menu_open = false;
}
fn menuRename(s: *State) void {
    s.menu_open = false;
    mw.toast(.info, "Rename", .{});
}
fn menuDuplicate(s: *State) void {
    s.menu_open = false;
    mw.toast(.info, "Duplicated", .{});
}
fn menuDelete(s: *State) void {
    s.menu_open = false;
    s.dialog_open = true;
}
fn upgradePlan(_: *State) void {
    mw.toast(.accent, "Upgrade started", .{ .description = "We'll email you when your new quota is active." });
}
fn manage(s: *State) void {
    s.page = .components;
}
fn openDocs(_: *State) void {
    mw.toast(.info, "Docs", .{ .description = "Opening documentation..." });
}
fn saveProfile(s: *State) void {
    if (s.email.slice().len == 0) {
        mw.toast(.warning, "Email required", .{ .description = "Please enter an email address." });
    } else {
        var buf: [128]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "Updated {s}", .{s.name.slice()}) catch "Updated";
        mw.toast(.success, "Profile saved", .{ .description = msg });
    }
}
fn resetProfile(s: *State) void {
    s.name.set("Ada Lovelace");
    s.email.clear();
    s.password.clear();
}
fn submitSearch(s: *State) void {
    var buf: [128]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "You searched for \"{s}\"", .{s.search.slice()}) catch "";
    mw.toast(.info, "Search", .{ .description = msg });
}
fn showToast(_: *State) void {
    mw.toast(.success, "Hello!", .{ .description = "Native Direct2D toast notification." });
}

fn onPlan(raw: ?*anyopaque, i: usize) void {
    const s: *State = @ptrCast(@alignCast(raw.?));
    s.plan = i;
}
fn onRange(raw: ?*anyopaque, i: usize) void {
    const s: *State = @ptrCast(@alignCast(raw.?));
    s.range_tab = i;
}
fn onView(raw: ?*anyopaque, i: usize) void {
    const s: *State = @ptrCast(@alignCast(raw.?));
    s.view_mode = i;
}
fn onPreset(raw: ?*anyopaque, i: usize) void {
    const s: *State = @ptrCast(@alignCast(raw.?));
    s.theme_index = i;
    applyTheme(s);
}
fn onRadius(raw: ?*anyopaque, _: f32) void {
    applyTheme(@ptrCast(@alignCast(raw.?)));
}
fn onMotion(raw: ?*anyopaque, _: bool) void {
    applyTheme(@ptrCast(@alignCast(raw.?)));
}

const NavTarget = struct { state: *State, page: Page };
fn onNav(raw: ?*anyopaque) void {
    const t: *NavTarget = @ptrCast(@alignCast(raw.?));
    t.state.page = t.page;
}

const Swatch = struct { state: *State, index: usize, color: mw.Color };
fn drawSwatch(raw: ?*anyopaque, dl: *mw.drawlist.DrawList, cs: r.CanvasState) void {
    const sw: *Swatch = @ptrCast(@alignCast(raw.?));
    const center = cs.rect.center();
    dl.circleFilled(center, 14, sw.color);
    if (sw.state.accent_index == sw.index) {
        dl.circleStroke(center, 17, sw.color, 2);
        mw.icons.draw(dl, .check, center, 16, sw.color.contrastText());
    }
}
fn onSwatch(raw: ?*anyopaque) void {
    const sw: *Swatch = @ptrCast(@alignCast(raw.?));
    sw.state.accent_index = sw.index;
    applyTheme(sw.state);
}

const KpiTitle = struct { title: []const u8 };
fn onKpi(raw: ?*anyopaque) void {
    const k: *KpiTitle = @ptrCast(@alignCast(raw.?));
    mw.toast(.info, k.title, .{ .description = "Opening detailed report..." });
}

// ---------------------------------------------------------------- building blocks

fn faint(str: []const u8) Node {
    return el.text(str, .{ .size = mw.currentTheme().type.caption, .color = mw.palette().text_faint });
}

fn label(str: []const u8) Node {
    return el.text(str, .{ .size = mw.currentTheme().type.label, .weight = .medium, .muted = true });
}

fn hrow(cx: *Cx, gap: f32, items: []const Node) Node {
    return el.row(.{ .gap = gap }, cx.children(items));
}

fn card(cx: *Cx, items: []const Node) Node {
    return el.card(.{ .padding = 20 }, &.{el.column(.{ .gap = 10 }, cx.children(items))});
}

// ---------------------------------------------------------------- root

fn build(cx: *Cx, s: *State) Node {
    const page = switch (s.page) {
        .overview => overview(cx, s),
        .components => components(cx, s),
        .forms => forms(cx, s),
        .theming => theming(cx, s),
        .performance => performance(cx, s),
    };
    const main_area = el.scrollView(.{ .key = r.key(@tagName(s.page)) }, &.{
        el.alignBox(.top_center, &.{
            el.constrainedBox(.{ .max_width = 1080 + 64 }, &.{
                el.padding(Insets.all(32), &.{page}),
            }),
        }),
    });
    const shell = el.row(.{ .gap = 0, .cross_align = .stretch }, &.{
        sidebar(cx, s),
        el.expanded(1, &.{main_area}),
    });

    var layers: [3]Node = undefined;
    var n: usize = 0;
    layers[n] = shell;
    n += 1;
    if (s.menu_open) {
        layers[n] = actionsMenu(s);
        n += 1;
    }
    if (s.dialog_open) {
        layers[n] = confirmDialog(s);
        n += 1;
    }
    return el.stack(cx.children(layers[0..n]));
}

// ---------------------------------------------------------------- sidebar

fn navEntry(cx: *Cx, s: *State, ic: mw.Icon, title: []const u8, page: Page, count: u32) Node {
    return el.navItem(ic, title, s.page == page, .{
        .key = r.keyIdx("nav", @intFromEnum(page)),
        .count = count,
        .ctx = cx.create(NavTarget, .{ .state = s, .page = page }),
        .on_click = onNav,
    });
}

fn sidebar(cx: *Cx, s: *State) Node {
    return el.sidebar(.{}, &.{
        el.brand("MoonWin", "Native Direct2D", .layers, .{}),
        el.navSection("Explore", .{}),
        navEntry(cx, s, .home, "Overview", .overview, 0),
        navEntry(cx, s, .grid, "Components", .components, 0),
        navEntry(cx, s, .edit, "Forms", .forms, 3),
        el.navSection("System", .{}),
        navEntry(cx, s, .palette, "Theming", .theming, 0),
        navEntry(cx, s, .activity, "Performance", .performance, 0),
        el.spacer(1),
        el.row(.{ .gap = 8 }, &.{
            el.avatar("Ada Lovelace", .{ .size = 36, .status = .success }),
            el.column(.{ .gap = 0 }, &.{
                el.text("Ada Lovelace", .{ .size = mw.currentTheme().type.label, .weight = .semibold }),
                faint("ada@moonwin.dev"),
            }),
        }),
    });
}

// ---------------------------------------------------------------- overview

const trend_a = [_]f32{ 12, 18, 15, 22, 28, 24, 31, 35, 33, 41, 46, 52 };
const trend_b = [_]f32{ 40, 38, 42, 37, 35, 39, 33, 30, 32, 28, 27, 25 };
const trend_c = [_]f32{ 5, 9, 7, 12, 10, 14, 13, 17, 21, 19, 24, 27 };

fn overview(cx: *Cx, s: *State) Node {
    return el.column(.{ .gap = 16 }, cx.children(&.{
        el.pageHeader("Overview", "A dashboard assembled from pure native Direct2D + DirectWrite primitives."),
        el.grid(.{ .columns = 3 }, &.{
            kpi(cx, "Monthly revenue", "$48,210", 12.4, &trend_a, .accent),
            kpi(cx, "p95 latency", "182 ms", -8.1, &trend_b, .success),
            kpi(cx, "Active users", "9,482", 4.7, &trend_c, .info),
        }),
        el.grid(.{ .columns = 2 }, &.{
            card(cx, &.{
                el.section("Recent activity", "Latest events across your workspace"),
                activityRow(cx, "Grace Hopper", "deployed v2.4.0 to production", "2m", .success),
                activityRow(cx, "Alan Turing", "opened a review on the parser", "18m", .info),
                activityRow(cx, "Linus T.", "flagged a failing nightly build", "1h", .danger),
                activityRow(cx, "Margaret H.", "updated the release checklist", "3h", .neutral),
            }),
            card(cx, &.{
                el.section("Storage", "Usage by category"),
                usageRow(cx, "Media", "68.2 GB", 0.68, .accent),
                usageRow(cx, "Documents", "21.4 GB", 0.21, .info),
                usageRow(cx, "Backups", "44.9 GB", 0.45, .warning),
                hrow(cx, 8, &.{
                    el.button("Upgrade plan", .{ .variant = .primary, .icon = .sparkles, .ctx = s, .on_click = act(upgradePlan) }),
                    el.button("Manage", .{ .variant = .ghost, .icon_right = .arrow_right, .ctx = s, .on_click = act(manage) }),
                }),
            }),
        }),
    }));
}

fn kpi(cx: *Cx, title: []const u8, value: []const u8, delta: f32, trend: []const f32, tone: mw.Tone) Node {
    return el.card(.{
        .key = r.key(title),
        .padding = 20,
        .ctx = cx.create(KpiTitle, .{ .title = title }),
        .on_click = onKpi,
    }, &.{el.column(.{ .gap = 10 }, &.{
        el.stat(title, value, delta, .{}),
        el.sparkline(trend, .{ .tone = tone, .height = 44 }),
    })});
}

fn activityRow(cx: *Cx, who: []const u8, what: []const u8, when: []const u8, tone: mw.Tone) Node {
    const size = mw.currentTheme().type.label;
    return hrow(cx, 12, &.{
        el.avatar(who, .{ .size = 32 }),
        el.expanded(1, &.{el.column(.{ .gap = 0 }, &.{
            el.text(who, .{ .size = size, .weight = .semibold }),
            el.text(what, .{ .size = size, .muted = true }),
        })}),
        el.badgeEx(when, .{ .tone = tone, .dot = true }),
    });
}

fn usageRow(cx: *Cx, name: []const u8, amount: []const u8, frac: f32, tone: mw.Tone) Node {
    const size = mw.currentTheme().type.label;
    return el.column(.{ .gap = 6 }, cx.children(&.{
        el.row(.{}, &.{
            el.text(name, .{ .size = size, .weight = .medium }),
            el.spacer(1),
            el.text(amount, .{ .size = size, .muted = true }),
        }),
        el.progressEx(frac, .{ .tone = tone }),
    }));
}

// ---------------------------------------------------------------- components

const icon_buttons = [_]mw.Icon{ .bell, .search, .settings, .heart, .star, .copy, .refresh, .external };

fn components(cx: *Cx, s: *State) Node {
    return el.column(.{ .gap = 16 }, cx.children(&.{
        el.pageHeader("Components", "Every control, every variant."),
        buttonsCard(cx, s),
        el.grid(.{ .columns = 2 }, &.{
            selectionCard(cx, s),
            rangeCard(cx, s),
        }),
        navigationCard(cx, s),
        displayCard(cx, s),
    }));
}

fn variantButton(s: *State, title: []const u8, variant: mw.widgets.Variant) Node {
    return el.button(title, .{ .variant = variant, .ctx = s, .on_click = act(countClick) });
}

fn buttonsCard(cx: *Cx, s: *State) Node {
    var icons_row: [icon_buttons.len + 2]Node = undefined;
    for (icon_buttons, 0..) |ic, i| {
        icons_row[i] = el.iconButton(ic, .{ .key = r.keyIdx("ib", i), .tooltip = @tagName(ic) });
    }
    icons_row[icon_buttons.len] = el.iconButton(.bolt, .{ .key = r.key("ib-active"), .active = true, .tooltip = "Active state" });
    icons_row[icon_buttons.len + 1] = el.iconButton(.more, .{
        .key = r.key("more"),
        .variant = .outline,
        .tooltip = "Open menu",
        .ctx = s,
        .on_click = act(openMenu),
    });

    return card(cx, &.{
        el.section("Buttons", "Six variants, three sizes, icons, loading and disabled states."),
        hrow(cx, 8, &.{
            variantButton(s, "Primary", .primary),
            variantButton(s, "Secondary", .secondary),
            variantButton(s, "Outline", .outline),
            variantButton(s, "Ghost", .ghost),
            variantButton(s, "Soft", .soft),
            el.button("Delete", .{ .variant = .danger, .icon = .trash, .ctx = s, .on_click = act(openDialog) }),
        }),
        hrow(cx, 8, &.{
            el.button("Small", .{ .size = .sm, .variant = .outline }),
            el.button("Medium", .{ .size = .md, .variant = .outline }),
            el.button("Large", .{ .size = .lg, .variant = .outline, .icon = .download }),
            el.button("Save changes", .{ .variant = .primary, .loading = s.loading, .icon = .check, .ctx = s, .on_click = act(startLoading) }),
            if (s.loading)
                el.button("Stop", .{ .variant = .ghost, .ctx = s, .on_click = act(stopLoading) })
            else
                el.button("Disabled", .{ .disabled = true }),
        }),
        hrow(cx, 4, &icons_row),
        faint(cx.fmt("Clicks: {d}", .{s.clicks})),
    });
}

fn actionsMenu(s: *State) Node {
    return el.popover(.{ .anchor = s.menu_anchor, .width = 200, .ctx = s, .on_close = act(closeMenu) }, &.{
        el.column(.{ .gap = 2 }, &.{
            el.menuLabel("Actions"),
            el.menuItem("Rename", .{ .key = r.key("m-rename"), .icon = .edit, .shortcut = "F2", .ctx = s, .on_click = act(menuRename) }),
            el.menuItem("Duplicate", .{ .key = r.key("m-dup"), .icon = .copy, .shortcut = "Ctrl+D", .ctx = s, .on_click = act(menuDuplicate) }),
            el.menuItem("Share", .{ .key = r.key("m-share"), .icon = .external, .ctx = s, .on_click = act(closeMenu) }),
            el.menuSeparator(),
            el.menuItem("Delete", .{ .key = r.key("m-delete"), .icon = .trash, .danger = true, .ctx = s, .on_click = act(menuDelete) }),
        }),
    });
}

fn selectionCard(cx: *Cx, s: *State) Node {
    return card(cx, &.{
        el.section("Selection", "Switches, checkboxes and radio groups."),
        el.toggle("Push notifications", &s.notifications, .{}),
        el.toggle("Autosave drafts", &s.autosave, .{}),
        el.toggle("Compact mode", &s.compact, .{}),
        el.checkbox("I agree to the terms", &s.agree, .{}),
        el.checkbox("Join the beta channel", &s.beta, .{}),
        el.radioGroup(&.{ "Starter", "Pro", "Team" }, s.plan, .{ .horizontal = true, .ctx = s, .on_change = onPlan }),
    });
}

fn rangeCard(cx: *Cx, s: *State) Node {
    return card(cx, &.{
        el.section("Range", "Sliders with keyboard support (← →)."),
        el.slider("Volume", &s.volume, 0, 100, .{ .labeled = true, .suffix = "%" }),
        el.sliderInt(&s.quality, 1, 5, .{ .label = "Quality" }),
        el.slider("Progress", &s.progress, 0, 1, .{ .labeled = true, .decimals = 2 }),
        el.progressEx(s.progress, .{}),
        el.progressIndeterminate(.{ .tone = .info, .height = 4 }),
    });
}

fn navigationCard(cx: *Cx, s: *State) Node {
    return card(cx, &.{
        el.section("Navigation", "Segmented controls, tabs and selects."),
        hrow(cx, 16, &.{
            el.segmented(&.{ "Day", "Week", "Month", "Year" }, s.range_tab, .{ .width = 300, .ctx = s, .on_change = onRange }),
            el.segmented(&.{ "Grid", "List" }, s.view_mode, .{ .size = .sm, .width = 120, .ctx = s, .on_change = onView }),
        }),
        el.tabs(&.{ "General", "Members", "Billing", "Integrations" }, &s.tab, .{}),
        label("Region"),
        el.select(&.{ "US East (Virginia)", "EU West (Frankfurt)", "Asia (Tokyo)", "Asia (Seoul)" }, &s.region, .{ .width = 280 }),
    });
}

fn displayCard(cx: *Cx, s: *State) Node {
    const all = std.enums.values(mw.Icon);
    const cells = cx.alloc().alloc(Node, all.len) catch return el.divider();
    for (all, cells, 0..) |ic, *cell, i| {
        cell.* = el.clickable(.{
            .key = r.keyIdx("icon", i),
            .rounding = 6,
            .padding = Insets.all(4),
            .cursor = .arrow,
            .tooltip = @tagName(ic),
        }, &.{el.icon(ic, 20, mw.palette().text_muted)});
    }
    return card(cx, &.{
        el.section("Display", "Badges, avatars, spinners, key caps, links and icons."),
        hrow(cx, 8, &.{
            el.badge("Neutral", .neutral),
            el.badge("Accent", .accent),
            el.badgeEx("Online", .{ .tone = .success, .dot = true }),
            el.badge("Pending", .warning),
            el.badgeEx("Failed", .{ .tone = .danger, .solid = true }),
            el.badgeEx("Beta", .{ .tone = .info, .solid = true }),
        }),
        hrow(cx, 8, &.{
            el.avatar("Grace Hopper", .{ .status = .success }),
            el.avatar("Alan Turing", .{ .status = .warning }),
            el.avatar("Katherine Johnson", .{}),
            el.avatar("Edsger Dijkstra", .{ .size = 28 }),
            el.spinner(.{}),
            el.spinner(.{ .size = 16, .tone = .success }),
            el.kbd("Ctrl", .{}),
            el.kbd("K", .{}),
            el.link("Read the docs", .{ .ctx = s, .on_click = act(openDocs) }),
        }),
        el.dividerText("ICONS"),
        el.wrap(.{ .spacing = 4, .run_spacing = 4 }, cells),
    });
}

// ---------------------------------------------------------------- forms

fn forms(cx: *Cx, s: *State) Node {
    return el.column(.{ .gap = 16 }, cx.children(&.{
        el.pageHeader("Forms", "Inputs with focus rings, icons and hints."),
        el.grid(.{ .columns = 2 }, &.{
            card(cx, &.{
                el.section("Profile", "This information is shown publicly."),
                label("Full name"),
                el.textField(.{ .key = r.key("name"), .buf = &s.name.buf, .icon = .user }),
                label("Email"),
                el.textField(.{ .key = r.key("email"), .buf = &s.email.buf, .hint = "you@example.com", .icon = .mail }),
                faint("We'll never share your email."),
                label("Password"),
                el.textField(.{ .key = r.key("password"), .buf = &s.password.buf, .hint = "At least 12 characters", .icon = .lock, .password = true }),
                hrow(cx, 8, &.{
                    el.button("Save profile", .{ .variant = .primary, .ctx = s, .on_click = act(saveProfile) }),
                    el.button("Reset", .{ .variant = .ghost, .ctx = s, .on_click = act(resetProfile) }),
                }),
            }),
            card(cx, &.{
                el.section("Search", "Submit with Enter."),
                el.textField(.{ .key = r.key("search"), .buf = &s.search.buf, .hint = "Search anything...", .icon = .search, .submit_on_enter = true, .ctx = s, .on_submit = act(submitSearch) }),
                label("Small / large sizes"),
                el.textField(.{ .key = r.key("sm"), .buf = &s.bio.buf, .hint = "Small input", .size = .sm }),
                el.textField(.{ .key = r.key("lg"), .buf = &s.bio.buf, .hint = "Large input (shares the buffer)", .size = .lg }),
                label("中文输入 / CJK text"),
                el.text("你好，世界 — 这是一段中文示例文本，由原生 DirectWrite 自动回退至微软雅黑矢量渲染。", .{ .wrap = true }),
            }),
        }),
    }));
}

// ---------------------------------------------------------------- theming

fn swatch(cx: *Cx, s: *State, index: usize, color: mw.Color) Node {
    const ctx = cx.create(Swatch, .{ .state = s, .index = index, .color = color });
    return el.sizedBox(36, 36, &.{
        el.canvas(.{ .key = r.keyIdx("swatch", index), .ctx = ctx, .draw_fn = drawSwatch, .on_click = onSwatch }),
    });
}

fn theming(cx: *Cx, s: *State) Node {
    const names = cx.alloc().alloc([]const u8, mw.themes.all.len) catch return el.divider();
    for (mw.themes.all, names) |t, *name| name.* = t.name;

    var swatches: [accents.len + 1]Node = undefined;
    swatches[0] = swatch(cx, s, 0, mw.themes.all[s.theme_index].palette.accent);
    for (accents, 0..) |col, i| swatches[i + 1] = swatch(cx, s, i + 1, col);

    return el.column(.{ .gap = 16 }, cx.children(&.{
        el.pageHeader("Theming", "Swap presets, accents, radius and motion live."),
        card(cx, &.{
            el.section("Preset", null),
            el.segmented(names, s.theme_index, .{ .ctx = s, .on_change = onPreset }),
            el.section("Accent", null),
            hrow(cx, 6, &swatches),
            el.section("Shape & motion", null),
            el.slider("Corner radius", &s.radius_scale, 0, 2, .{ .labeled = true, .decimals = 1, .suffix = "x", .step = 0.1, .width = 360, .ctx = s, .on_change = onRadius }),
            el.toggle("Animations", &s.motion, .{ .ctx = s, .on_change = onMotion }),
        }),
        card(cx, &.{
            el.section("Preview", "Components re-render with the active tokens."),
            hrow(cx, 8, &.{
                el.button("Primary", .{ .variant = .primary, .icon = .sparkles }),
                el.button("Soft", .{ .variant = .soft }),
                el.button("Outline", .{ .variant = .outline }),
                el.badge("Accent", .accent),
                el.spinner(.{ .size = 18 }),
            }),
        }),
    }));
}

// ---------------------------------------------------------------- performance

fn performance(cx: *Cx, s: *State) Node {
    const st = mw.stats();
    const size = mw.currentTheme().type;
    return el.column(.{ .gap = 16 }, cx.children(&.{
        el.pageHeader("Performance", "Pure native DirectComposition + event-driven 0% idle CPU loop."),
        el.grid(.{ .columns = 3 }, &.{
            card(cx, &.{
                el.stat("Frames presented", cx.fmt("{d}", .{st.frames_presented}), null, .{}),
                faint("Stops increasing when you stop moving the mouse."),
            }),
            card(cx, &.{
                label("Loop state"),
                el.text(if (st.animating) "Animating" else "Idle-ready", .{ .size = size.display, .weight = .bold }),
                hrow(cx, 0, &.{
                    el.badgeEx(if (st.animating) "rendering continuously" else "sleeping on input", .{ .tone = if (st.animating) .warning else .success, .dot = true }),
                }),
            }),
            card(cx, &.{
                el.stat("Rolling FPS (while active)", cx.fmt("{d:.0}", .{st.fps}), null, .{}),
                faint("Vsync-capped via DirectComposition."),
            }),
        }),
        card(cx, &.{
            el.section("How it works", null),
            el.text("Zero Dear ImGui, zero C/C++ dependencies. Direct2D 1.1 renders crisp vector shapes and DirectWrite handles native typography and CJK fallback directly onto a DirectComposition premultiplied-alpha flip swapchain. When idle, the loop blocks in MsgWaitForMultipleObjectsEx.", .{ .wrap = true, .muted = true }),
            hrow(cx, 8, &.{
                el.button("Trigger toast", .{ .icon = .bell, .ctx = s, .on_click = act(showToast) }),
                el.button("Open dialog", .{ .variant = .outline, .ctx = s, .on_click = act(openDialog) }),
            }),
        }),
    }));
}

// ---------------------------------------------------------------- dialog

fn confirmDialog(s: *State) Node {
    return el.dialog(.{
        .title = "Delete project?",
        .description = "This permanently removes the project and all of its data. This action cannot be undone.",
        .ctx = s,
        .on_close = act(closeDialog),
    }, &.{el.row(.{ .gap = 8, .main_align = .end }, &.{
        el.button("Cancel", .{ .variant = .ghost, .ctx = s, .on_click = act(closeDialog) }),
        el.button("Delete", .{ .variant = .danger, .icon = .trash, .ctx = s, .on_click = act(deleteProject) }),
    })});
}
