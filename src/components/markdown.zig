//! Pure Zig streaming Markdown parser & DirectWrite renderer.
//! Supports headings, paragraphs, bold/inline code/links, lists, quotes,
//! fenced code blocks with copy button, and horizontal rules.
const std = @import("std");
const math = @import("../math.zig");
const ui = @import("../ui.zig");
const icons = @import("../icons.zig");
const clipboard = @import("../clipboard.zig");

const Rect = math.Rect;
const v2 = math.v2;

pub const BlockKind = enum {
    heading,
    paragraph,
    list_item,
    blockquote,
    code_block,
    hr,
};

pub const MdBlock = struct {
    kind: BlockKind,
    level: u8 = 0, // heading level 1..4
    text: []const u8,
};

pub fn parseBlocks(md: []const u8, out: []MdBlock) usize {
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, md, '\n');
    var in_code = false;
    var code_start: usize = 0;
    var code_end: usize = 0;

    while (it.next()) |raw_line| {
        if (count >= out.len) break;
        const line = std.mem.trimEnd(u8, raw_line, "\r");
        const trimmed = std.mem.trimStart(u8, line, " \t");

        if (std.mem.startsWith(u8, trimmed, "```")) {
            if (!in_code) {
                in_code = true;
                code_start = @intFromPtr(line.ptr) - @intFromPtr(md.ptr) + line.len + 1;
                code_end = code_start;
            } else {
                in_code = false;
                const s = @min(code_start, md.len);
                const e = @min(code_end, md.len);
                out[count] = .{ .kind = .code_block, .text = if (e >= s) md[s..e] else "" };
                count += 1;
            }
            continue;
        }
        if (in_code) {
            code_end = @intFromPtr(line.ptr) - @intFromPtr(md.ptr) + line.len;
            continue;
        }
        if (trimmed.len == 0) continue;

        if (std.mem.eql(u8, trimmed, "---") or std.mem.eql(u8, trimmed, "***")) {
            out[count] = .{ .kind = .hr, .text = "" };
            count += 1;
        } else if (trimmed[0] == '#') {
            var lvl: u8 = 0;
            while (lvl < 4 and lvl < trimmed.len and trimmed[lvl] == '#') : (lvl += 1) {}
            const body = std.mem.trimStart(u8, trimmed[lvl..], " ");
            out[count] = .{ .kind = .heading, .level = lvl, .text = body };
            count += 1;
        } else if (trimmed[0] == '>') {
            const body = std.mem.trimStart(u8, trimmed[1..], " ");
            out[count] = .{ .kind = .blockquote, .text = body };
            count += 1;
        } else if (std.mem.startsWith(u8, trimmed, "- ") or std.mem.startsWith(u8, trimmed, "* ")) {
            out[count] = .{ .kind = .list_item, .text = trimmed[2..] };
            count += 1;
        } else {
            out[count] = .{ .kind = .paragraph, .text = trimmed };
            count += 1;
        }
    }
    if (in_code and count < out.len) {
        const s = @min(code_start, md.len);
        const e = @min(code_end, md.len);
        out[count] = .{ .kind = .code_block, .text = if (e >= s) md[s..e] else "" };
        count += 1;
    }
    return count;
}

/// Renders Markdown inside the current layout box (call inside `beginScroll` or `beginMain`).
///
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn markdownView(id_str: []const u8, md: []const u8) void {
    const u = ui.get();
    const p = &u.theme.palette;
    u.pushId(id_str);
    defer u.popId();

    var blocks: [256]MdBlock = undefined;
    const count = parseBlocks(md, &blocks);
    const avail_w = u.availW();

    for (blocks[0..count], 0..) |blk, idx| {
        switch (blk.kind) {
            .hr => {
                const r = u.allocRect(v2(avail_w, 12));
                u.dl().line(v2(r.min.x, r.center().y), v2(r.max.x, r.center().y), p.border, 1);
            },
            .heading => {
                const sz: f32 = switch (blk.level) {
                    1 => 24,
                    2 => 19,
                    3 => 16,
                    else => 14.5,
                };
                const st: ui.TextStyle = .{ .size = sz, .weight = .bold, .wrap = true };
                const ts = u.renderer.measureText(blk.text, st, avail_w);
                const r = u.allocRect(v2(avail_w, ts.y + 4));
                u.dl().text(r.min, p.text, blk.text, st, avail_w);
                if (blk.level <= 2) {
                    u.dl().line(v2(r.min.x, r.max.y), v2(r.max.x, r.max.y), p.border.withAlpha(0.6), 1);
                }
            },
            .paragraph => {
                renderInlineParagraph(u, blk.text, avail_w, p.text);
            },
            .list_item => {
                const st: ui.TextStyle = .{ .size = 14, .wrap = true };
                const bw = @max(avail_w - 20, 40);
                const ts = u.renderer.measureText(blk.text, st, bw);
                const r = u.allocRect(v2(avail_w, ts.y));
                u.dl().circleFilled(v2(r.min.x + 7, r.min.y + 9), 2.8, p.accent);
                u.dl().text(v2(r.min.x + 18, r.min.y), p.text, blk.text, st, bw);
            },
            .blockquote => {
                const st: ui.TextStyle = .{ .size = 14, .wrap = true };
                const bw = @max(avail_w - 28, 40);
                const ts = u.renderer.measureText(blk.text, st, bw);
                const r = u.allocRect(v2(avail_w, ts.y + 12));
                u.dl().rectFilled(r, p.surface_raised.withAlpha(0.55), 6);
                u.dl().rectFilled(Rect.xywh(r.min.x, r.min.y, 3.5, r.h()), p.accent, 2);
                u.dl().text(v2(r.min.x + 14, r.min.y + 6), p.text_muted, blk.text, st, bw);
            },
            .code_block => {
                const st: ui.TextStyle = .{ .size = 13, .mono = true, .wrap = true };
                const bw = @max(avail_w - 28, 40);
                const ts = u.renderer.measureText(blk.text, st, bw);
                const r = u.allocRect(v2(avail_w, ts.y + 24));
                u.dl().rectFilled(r, p.bg_subtle, u.theme.radius.md);
                u.dl().rectStroke(r, p.border, u.theme.radius.md, 1);
                u.dl().text(v2(r.min.x + 12, r.min.y + 12), p.text, blk.text, st, bw);

                // Copy button
                const cbr = Rect.xywh(r.max.x - 32, r.min.y + 6, 24, 24);
                const hit = u.buttonBehavior(u.hashInt(0xC0DE00 + idx), cbr, false);
                if (hit.hovered) u.dl().rectFilled(cbr, p.text.withAlpha(0.08), 4);
                icons.draw(u.dl(), .copy, cbr.center(), 13, p.text_muted);
                if (hit.clicked) {
                    _ = clipboard.setText(blk.text);
                    u.addToast(.success, "Copied code block", null);
                }
            },
        }
    }
}

fn renderInlineParagraph(u: *ui.UiContext, text: []const u8, avail_w: f32, default_col: @import("../color.zig").Color) void {
    // Detect [label](https://...) clickable link cleanly or render wrapped text
    if (std.mem.indexOf(u8, text, "](")) |mid| {
        if (std.mem.lastIndexOfScalar(u8, text[0..mid], '[')) |lb| {
            if (std.mem.indexOfScalarPos(u8, text, mid + 2, ')')) |rb| {
                const lbl = text[lb + 1 .. mid];
                const url = text[mid + 2 .. rb];
                const st: ui.TextStyle = .{ .size = 14, .weight = .medium };
                const ts = u.renderer.measureText(lbl, st, 0);
                const r = u.allocRect(v2(ts.x, ts.y));
                const hit = u.buttonBehavior(u.hashId(url), r, false);
                const col = u.theme.palette.accent;
                u.dl().text(r.min, col, lbl, st, 0);
                u.dl().line(v2(r.min.x, r.max.y), v2(r.max.x, r.max.y), col, 1);
                if (hit.clicked) _ = clipboard.openUrl(url);
                return;
            }
        }
    }
    const st: ui.TextStyle = .{ .size = 14, .wrap = true };
    const ts = u.renderer.measureText(text, st, avail_w);
    const r = u.allocRect(v2(avail_w, ts.y + 2));
    u.dl().text(r.min, default_col, text, st, avail_w);
}

test "parseBlocks handles headings, lists, quotes, code blocks" {
    const sample =
        \\# Title
        \\Hello world
        \\- Item A
        \\> Note
        \\```zig
        \\const x = 1;
        \\```
        \\---
    ;
    var blocks: [16]MdBlock = undefined;
    const n = parseBlocks(sample, &blocks);
    try std.testing.expectEqual(@as(usize, 6), n);
    try std.testing.expectEqual(BlockKind.heading, blocks[0].kind);
    try std.testing.expectEqual(@as(u8, 1), blocks[0].level);
    try std.testing.expectEqual(BlockKind.code_block, blocks[4].kind);
    try std.testing.expectEqual(BlockKind.hr, blocks[5].kind);
}
