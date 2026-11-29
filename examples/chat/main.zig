//! MoonUI IM demo: conversation list, grouped message bubbles, quotes,
//! delivery status and a growing composer, built with the retained API.
//! A background thread simulates the server acknowledging each sent message
//! and wakes the UI loop with `ui.wake()`.
const std = @import("std");
const ui = @import("moonui");
const el = ui.el;
const r = ui.retained;

const Node = r.Node;
const Cx = r.BuildContext;
const Insets = r.EdgeInsets;

extern "kernel32" fn Sleep(ms: u32) callconv(.winapi) void;

const ChatMsg = struct {
    own: bool,
    author: []const u8,
    text_buf: [512]u8 = undefined,
    text_len: usize = 0,
    time: []const u8,
    quote_author: ?[]const u8 = null,
    quote_text: ?[]const u8 = null,
    status: r.MsgStatus = .read,

    fn init(own: bool, author: []const u8, txt: []const u8, time: []const u8, qa: ?[]const u8, qt: ?[]const u8) ChatMsg {
        var m: ChatMsg = .{
            .own = own,
            .author = author,
            .time = time,
            .quote_author = qa,
            .quote_text = qt,
        };
        const n = @min(txt.len, m.text_buf.len);
        @memcpy(m.text_buf[0..n], txt[0..n]);
        m.text_len = n;
        return m;
    }

    fn text(self: *const ChatMsg) []const u8 {
        return self.text_buf[0..self.text_len];
    }
};

const Conversation = struct {
    name: []const u8,
    role: []const u8,
    time: []const u8,
    unread: u32,
    online: bool,
    msgs: [32]ChatMsg = undefined,
    msg_count: usize = 0,

    fn push(self: *Conversation, m: ChatMsg) void {
        if (self.msg_count < self.msgs.len) {
            self.msgs[self.msg_count] = m;
            self.msg_count += 1;
        }
    }

    fn preview(self: *const Conversation) []const u8 {
        if (self.msg_count == 0) return "";
        return self.msgs[self.msg_count - 1].text();
    }
};

const State = struct {
    convs: [4]Conversation = undefined,
    selected: usize = 0,
    search: ui.TextBuffer(64) = .{},
    draft: [512]u8 = @splat(0),
    theme_idx: usize = 0,
    acks: [16]Ack = @splat(.{}),
};

/// A sent message waiting for its (simulated) server acknowledgement.
/// Only `done` is shared with the worker thread.
const Ack = struct {
    active: bool = false,
    conv_idx: usize = 0,
    msg_idx: usize = 0,
    done: std.atomic.Value(bool) = .init(false),
};

fn ackWorker(ack: *Ack) void {
    Sleep(260); // simulated network round trip
    ack.done.store(true, .release);
    ui.wake(); // thread-safe: renders one more frame
}

fn startAck(s: *State, conv_idx: usize, msg_idx: usize) void {
    for (&s.acks) |*a| {
        if (a.active) continue;
        a.* = .{ .active = true, .conv_idx = conv_idx, .msg_idx = msg_idx };
        const t = std.Thread.spawn(.{}, ackWorker, .{a}) catch {
            a.active = false;
            s.convs[conv_idx].msgs[msg_idx].status = .failed;
            return;
        };
        t.detach();
        return;
    }
    s.convs[conv_idx].msgs[msg_idx].status = .sent;
}

/// Runs on the UI thread at the start of every frame.
fn collectAcks(s: *State) void {
    for (&s.acks) |*a| {
        if (!a.active or !a.done.load(.acquire)) continue;
        const conv = &s.convs[a.conv_idx];
        if (a.msg_idx < conv.msg_count) conv.msgs[a.msg_idx].status = .read;
        a.active = false;
    }
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i .. i + needle.len], needle)) return true;
    }
    return false;
}

pub fn main(init: std.process.Init) !void {
    var capture: ?[]const u8 = null;
    var theme_idx: usize = 0;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var i: usize = 1;
    while (i + 1 < args.len) : (i += 2) {
        if (std.mem.eql(u8, args[i], "--capture")) {
            capture = args[i + 1];
        } else if (std.mem.eql(u8, args[i], "--theme")) {
            theme_idx = @min(std.fmt.parseInt(usize, args[i + 1], 10) catch 0, ui.themes.all.len - 1);
        }
    }

    var state: State = .{ .theme_idx = theme_idx };
    seedData(&state);

    try ui.runApp(.{
        .title = "MoonChat (moonui demo)",
        .width = 1280,
        .height = 820,
        .theme = ui.themes.all[theme_idx].*,
        .capture_path = capture,
        .capture_frames = 8,
    }, &state, build);
}

fn seedData(s: *State) void {
    s.convs[0] = .{ .name = "Moon Ecosystem", .role = "4 members · Direct2D + DirectWrite", .time = "14:32", .unread = 0, .online = true };
    s.convs[0].push(ChatMsg.init(false, "Grace Hopper", "纯 Zig 原生 Direct2D + DirectComposition 皮肤已经跑通了！零 ImGui 依赖，空闲 CPU 占用 0%。", "14:28", null, null));
    s.convs[0].push(ChatMsg.init(false, "Alan Turing", "长聊天记录也不卡：DirectWrite 排版跨帧缓存，屏幕外的消息直接剔除。", "14:30", "Grace Hopper", "纯 Zig 原生 Direct2D + DirectComposition 皮肤已经跑通了！"));
    s.convs[0].push(ChatMsg.init(true, "Me", "太棒了！其他项目只要一条 zig fetch --save 就能用上 moonui。", "14:32", null, null));

    s.convs[1] = .{ .name = "Ada Lovelace", .role = "Online · Graphics Engineer", .time = "13:15", .unread = 2, .online = true };
    s.convs[1].push(ChatMsg.init(false, "Ada Lovelace", "DirectWrite 的中文字体回退（Segoe UI + 微软雅黑）在 150% DPI 下非常锐利。", "13:15", null, null));

    s.convs[2] = .{ .name = "Design System", .role = "Midnight · Daylight · Ember · Aurora", .time = "Yesterday", .unread = 0, .online = false };
    s.convs[2].push(ChatMsg.init(false, "Margaret H.", "四套内置主题色板与 58 个矢量图标已全部对齐。", "Yesterday", null, null));

    s.convs[3] = .{ .name = "Build Bot", .role = "CI / zig build test", .time = "Tue", .unread = 1, .online = true };
    s.convs[3].push(ChatMsg.init(false, "Build Bot", "zig build test 全部通过。", "Tue", null, null));
}

// ---------------------------------------------------------------- callbacks

const Selection = struct { state: *State, index: usize };

fn onSelect(raw: ?*anyopaque) void {
    const sel: *Selection = @ptrCast(@alignCast(raw.?));
    sel.state.selected = sel.index;
    sel.state.convs[sel.index].unread = 0;
    r.scrollToBottom(r.key("timeline"));
}

fn onTheme(raw: ?*anyopaque) void {
    const s: *State = @ptrCast(@alignCast(raw.?));
    s.theme_idx = (s.theme_idx + 1) % ui.themes.all.len;
    ui.setTheme(ui.themes.all[s.theme_idx].*);
}

fn onAttach(_: ?*anyopaque) void {
    ui.toast(.info, "Attachment", .{ .description = "Hook up a file picker or AppOptions.accept_files here." });
}

fn onSend(raw: ?*anyopaque) void {
    const s: *State = @ptrCast(@alignCast(raw.?));
    const conv = &s.convs[s.selected];
    const body = std.mem.trim(u8, std.mem.sliceTo(&s.draft, 0), " \t\r\n");
    if (body.len == 0 or conv.msg_count >= conv.msgs.len) return;
    var msg = ChatMsg.init(true, "Me", body, "Now", null, null);
    msg.status = .sending;
    const msg_idx = conv.msg_count;
    conv.push(msg);
    @memset(&s.draft, 0);
    startAck(s, s.selected, msg_idx);
    r.scrollToBottom(r.key("timeline"));
}

// ---------------------------------------------------------------- view

fn build(cx: *Cx, s: *State) Node {
    collectAcks(s);
    return el.row(.{ .gap = 0, .cross_align = .stretch }, &.{
        sidebar(cx, s),
        el.expanded(1, &.{chatPane(cx, s)}),
    });
}

fn sidebar(cx: *Cx, s: *State) Node {
    const query = s.search.slice();
    var items: [16]Node = undefined;
    var n: usize = 0;
    items[n] = el.brand("MoonChat", "moonui demo", .layers, .{});
    n += 1;
    items[n] = el.textField(.{ .key = r.key("conv-search"), .buf = &s.search.buf, .hint = "Search conversations...", .icon = .search, .size = .sm });
    n += 1;
    for (&s.convs, 0..) |*c, idx| {
        if (query.len > 0 and !containsIgnoreCase(c.name, query)) continue;
        items[n] = el.conversationRow(.{
            .key = r.keyIdx("conv", idx),
            .name = c.name,
            .preview = c.preview(),
            .time = c.time,
            .unread = c.unread,
            .online = c.online,
            .selected = s.selected == idx,
            .ctx = cx.create(Selection, .{ .state = s, .index = idx }),
            .on_click = onSelect,
        });
        n += 1;
    }
    items[n] = el.spacer(1);
    n += 1;
    items[n] = el.row(.{}, &.{el.button(cx.fmt("Theme: {s}", .{ui.themes.all[s.theme_idx].name}), .{
        .key = r.key("theme"),
        .variant = .soft,
        .size = .sm,
        .icon = .palette,
        .ctx = s,
        .on_click = onTheme,
    })});
    n += 1;
    return el.sidebar(.{ .width = 300, .padding = 12, .gap = 4 }, cx.children(items[0..n]));
}

fn chatPane(cx: *Cx, s: *State) Node {
    const p = ui.palette();
    const size = ui.currentTheme().type;
    const conv = &s.convs[s.selected];

    const header = el.container(.{ .bg = p.bg_subtle.withAlpha(0.7), .rounding = 0, .height = 63, .padding = Insets.symmetric(20, 12) }, &.{
        el.row(.{ .gap = 12 }, &.{
            el.avatar(conv.name, .{ .size = 38, .status = if (conv.online) .success else null }),
            el.expanded(1, &.{el.column(.{ .gap = 2 }, &.{
                el.text(conv.name, .{ .size = size.title, .weight = .semibold }),
                el.text(conv.role, .{ .size = size.caption, .muted = true }),
            })}),
            el.badgeEx("Connected", .{ .tone = .success, .dot = true }),
        }),
    });

    const items = cx.alloc().alloc(Node, conv.msg_count + 2) catch return header;
    items[0] = el.timeDivider("Today");
    items[1] = el.systemNotice("Messages are acknowledged by a simulated server thread", .{});
    for (conv.msgs[0..conv.msg_count], 0..) |*m, mi| {
        const prev_same = mi > 0 and conv.msgs[mi - 1].own == m.own and std.mem.eql(u8, conv.msgs[mi - 1].author, m.author);
        const next_same = mi + 1 < conv.msg_count and conv.msgs[mi + 1].own == m.own and std.mem.eql(u8, conv.msgs[mi + 1].author, m.author);
        const pos: r.GroupPos = if (!prev_same and !next_same) .single else if (!prev_same) .first else if (!next_same) .last else .middle;
        items[mi + 2] = el.messageBubble(.{
            .key = r.keyIdx("message", s.selected * 64 + mi),
            .own = m.own,
            .author = m.author,
            .text = m.text(),
            .time = m.time,
            .quote_author = m.quote_author,
            .quote_text = m.quote_text,
            .status = m.status,
            .pos = pos,
        });
    }
    const timeline = el.scrollView(.{ .key = r.key("timeline"), .stick_to_bottom = true, .start_at_bottom = true }, &.{
        el.padding(Insets.symmetric(24, 16), &.{el.column(.{ .gap = 6 }, items)}),
    });

    const composer = el.container(.{ .bg = p.bg_subtle.withAlpha(0.75), .rounding = 0, .padding = Insets.symmetric(20, 15) }, &.{
        el.composer(.{
            .buf = &s.draft,
            .hint = "Message (Enter to send, Shift+Enter for a new line)",
            .ctx = s,
            .on_send = onSend,
            .on_attach = onAttach,
        }),
    });

    return el.column(.{ .gap = 0 }, &.{
        header,
        el.divider(),
        el.expanded(1, &.{timeline}),
        el.divider(),
        composer,
    });
}
