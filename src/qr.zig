//! QR Code encoder (ISO/IEC 18004), a faithful port of Project Nayuki's
//! "QR Code generator library" (MIT). No heap: every symbol is built on the
//! stack and returned by value as a packed bitset (~4 KiB).
//!
//! Supports numeric, alphanumeric and byte mode (single segment), ECC levels
//! L/M/Q/H, automatic smallest version 1..40, optional ECC boost, Reed-Solomon
//! ECC over GF(256)/0x11D with standard block interleaving, all function
//! patterns, format/version info and the 8 masks with standard penalty rules.
const std = @import("std");

pub const Ecc = enum(u2) {
    low,
    medium,
    quartile,
    high,

    /// The 2-bit value placed in the format information.
    fn formatBits(self: Ecc) u32 {
        return switch (self) {
            .low => 1,
            .medium => 0,
            .quartile => 3,
            .high => 2,
        };
    }
};

pub const Mode = enum {
    numeric,
    alphanumeric,
    byte,

    fn indicator(self: Mode) u32 {
        return switch (self) {
            .numeric => 0x1,
            .alphanumeric => 0x2,
            .byte => 0x4,
        };
    }

    fn charCountBits(self: Mode, ver: u8) u5 {
        const idx: usize = (@as(usize, ver) + 7) / 17;
        const table: [3]u5 = switch (self) {
            .numeric => .{ 10, 12, 14 },
            .alphanumeric => .{ 9, 11, 13 },
            .byte => .{ 8, 16, 16 },
        };
        return table[idx];
    }
};

pub const min_version: u8 = 1;
pub const max_version: u8 = 40;
pub const max_size: usize = 177;
const max_modules: usize = max_size * max_size;
const max_raw_codewords: usize = 3706;
const max_data_codewords: usize = 2956;
const max_blocks: usize = 81;
const max_ecc_per_block: usize = 30;

const penalty_n1: u32 = 3;
const penalty_n2: u32 = 3;
const penalty_n3: u32 = 40;
const penalty_n4: u32 = 10;

pub const Qr = struct {
    /// Side length in modules (21..177).
    size: u8,
    version: u8,
    /// Final ECC level (may be higher than requested when boosted).
    ecc: Ecc,
    mask: u3,
    /// Row-major, index y * size + x; set = dark.
    modules: std.bit_set.Static(max_modules),

    /// Dark module at column x, row y. Out-of-range coordinates are light.
    pub fn get(self: *const Qr, x: usize, y: usize) bool {
        if (x >= self.size or y >= self.size) return false;
        return self.modules.isSet(y * @as(usize, self.size) + x);
    }

    fn set(self: *Qr, x: usize, y: usize, dark: bool) void {
        self.modules.setValue(y * @as(usize, self.size) + x, dark);
    }
};

pub const Options = struct {
    /// Segment mode; null picks the most compact mode that fits the text.
    mode: ?Mode = .byte,
    min_version: u8 = min_version,
    max_version: u8 = max_version,
    /// Fixed mask, or null to pick the one with the lowest penalty.
    mask: ?u3 = null,
    /// Raise the ECC level if it does not grow the version (Nayuki boostEcl).
    boost_ecl: bool = true,
};

pub const EncodeError = error{ DataTooLong, InvalidCharacter, InvalidVersion };

/// Encode text in byte mode (UTF-8 bytes as-is) at the smallest version,
/// boosting the ECC level when it fits in the same version.
pub fn encodeText(text: []const u8, ecc: Ecc) error{DataTooLong}!Qr {
    return encode(text, ecc, .{}) catch |e| switch (e) {
        error.DataTooLong => error.DataTooLong,
        error.InvalidCharacter, error.InvalidVersion => unreachable,
    };
}

/// Full-control variant of `encodeText` (Nayuki encodeSegments).
pub fn encode(text: []const u8, ecc: Ecc, opts: Options) EncodeError!Qr {
    if (opts.min_version < min_version or opts.min_version > opts.max_version or opts.max_version > max_version)
        return error.InvalidVersion;
    const mode = opts.mode orelse autoMode(text);
    if (!fitsMode(text, mode)) return error.InvalidCharacter;

    // Find the smallest version that fits.
    var ver: u8 = opts.min_version;
    var used_bits: usize = 0;
    while (true) : (ver += 1) {
        const cap = numDataCodewords(ver, ecc) * 8;
        if (segmentBits(mode, text.len, ver)) |bits| {
            if (bits <= cap) {
                used_bits = bits;
                break;
            }
        }
        if (ver >= opts.max_version) return error.DataTooLong;
    }

    var ecl = ecc;
    if (opts.boost_ecl) {
        for ([_]Ecc{ .medium, .quartile, .high }) |e| {
            if (@backingInt(e) > @backingInt(ecl) and used_bits <= numDataCodewords(ver, e) * 8) ecl = e;
        }
    }

    // Build the data bit stream.
    var bb: BitBuffer = .{};
    bb.append(mode.indicator(), 4);
    bb.append(@intCast(text.len), mode.charCountBits(ver));
    appendSegmentData(&bb, mode, text);
    std.debug.assert(bb.len == used_bits);

    const cap_bytes = numDataCodewords(ver, ecl);
    const cap_bits = cap_bytes * 8;
    bb.append(0, @intCast(@min(4, cap_bits - bb.len)));
    bb.append(0, @intCast((8 - bb.len % 8) % 8));
    var pad: u32 = 0xEC;
    while (bb.len < cap_bits) : (pad ^= 0xEC ^ 0x11) bb.append(pad, 8);
    std.debug.assert(bb.len == cap_bits);

    return buildSymbol(ver, ecl, bb.bytes[0..cap_bytes], opts.mask);
}

/// Render rows of '#' (dark) / '.' (light) separated by '\n' (no trailing
/// newline). Needs size * (size + 1) - 1 bytes; renders only whole rows that fit.
pub fn toAscii(qr: *const Qr, buf: []u8) []const u8 {
    const n: usize = qr.size;
    var len: usize = 0;
    for (0..n) |y| {
        const need = n + @intFromBool(y > 0);
        if (len + need > buf.len) break;
        if (y > 0) {
            buf[len] = '\n';
            len += 1;
        }
        for (0..n) |x| {
            buf[len] = if (qr.get(x, y)) '#' else '.';
            len += 1;
        }
    }
    return buf[0..len];
}

// ---------------------------------------------------------------- segments

const alnum_charset = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:";

fn alnumValue(c: u8) ?u32 {
    const i = std.mem.indexOfScalar(u8, alnum_charset, c) orelse return null;
    return @intCast(i);
}

fn fitsMode(text: []const u8, mode: Mode) bool {
    switch (mode) {
        .byte => return true,
        .numeric => {
            for (text) |c| if (c < '0' or c > '9') return false;
            return true;
        },
        .alphanumeric => {
            for (text) |c| if (alnumValue(c) == null) return false;
            return true;
        },
    }
}

fn autoMode(text: []const u8) Mode {
    if (fitsMode(text, .numeric)) return .numeric;
    if (fitsMode(text, .alphanumeric)) return .alphanumeric;
    return .byte;
}

/// Total bits for one segment at a version, or null if the count overflows.
fn segmentBits(mode: Mode, n: usize, ver: u8) ?usize {
    const cc = mode.charCountBits(ver);
    if (n >= (@as(usize, 1) << cc)) return null;
    const data: usize = switch (mode) {
        .numeric => n / 3 * 10 + @as(usize, switch (n % 3) {
            0 => 0,
            1 => 4,
            else => 7,
        }),
        .alphanumeric => n / 2 * 11 + (n % 2) * 6,
        .byte => n * 8,
    };
    return 4 + @as(usize, cc) + data;
}

fn appendSegmentData(bb: *BitBuffer, mode: Mode, text: []const u8) void {
    switch (mode) {
        .byte => for (text) |c| bb.append(c, 8),
        .numeric => {
            var i: usize = 0;
            while (i < text.len) {
                const n: usize = @min(3, text.len - i);
                var v: u32 = 0;
                for (text[i .. i + n]) |c| v = v * 10 + (c - '0');
                bb.append(v, @intCast(n * 3 + 1));
                i += n;
            }
        },
        .alphanumeric => {
            var i: usize = 0;
            while (i + 2 <= text.len) : (i += 2) {
                bb.append(alnumValue(text[i]).? * 45 + alnumValue(text[i + 1]).?, 11);
            }
            if (i < text.len) bb.append(alnumValue(text[i]).?, 6);
        },
    }
}

const BitBuffer = struct {
    bytes: [max_data_codewords]u8 = @splat(0),
    len: usize = 0,

    fn append(self: *BitBuffer, val: u32, n: u5) void {
        var i: u5 = n;
        while (i > 0) {
            i -= 1;
            if ((val >> i) & 1 != 0) self.bytes[self.len >> 3] |= @as(u8, 0x80) >> @intCast(self.len & 7);
            self.len += 1;
        }
    }
};

// ------------------------------------------------------------------ tables

const ecc_codewords_per_block = [4][41]u8{
    .{ 0, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30 },
    .{ 0, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28 },
    .{ 0, 13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30 },
    .{ 0, 17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30 },
};

const num_error_correction_blocks = [4][41]u8{
    .{ 0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25 },
    .{ 0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49 },
    .{ 0, 1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68 },
    .{ 0, 1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81 },
};

fn eccPerBlock(ver: u8, ecl: Ecc) usize {
    return ecc_codewords_per_block[@backingInt(ecl)][ver];
}

fn numBlocks(ver: u8, ecl: Ecc) usize {
    return num_error_correction_blocks[@backingInt(ecl)][ver];
}

/// Modules available for data + ECC (incl. remainder bits) at a version.
fn numRawDataModules(ver: u8) usize {
    const v: usize = ver;
    var result: usize = (16 * v + 128) * v + 64;
    if (v >= 2) {
        const num_align = v / 7 + 2;
        result -= (25 * num_align - 10) * num_align - 55;
        if (v >= 7) result -= 36;
    }
    return result;
}

fn numDataCodewords(ver: u8, ecl: Ecc) usize {
    return numRawDataModules(ver) / 8 - eccPerBlock(ver, ecl) * numBlocks(ver, ecl);
}

/// Alignment pattern centre coordinates (ascending). Returns the count.
fn alignmentPositions(ver: u8, out: *[7]usize) usize {
    if (ver == 1) return 0;
    const v: usize = ver;
    const num_align = v / 7 + 2;
    const step = (v * 8 + num_align * 3 + 5) / (num_align * 4 - 4) * 2;
    var pos: usize = v * 4 + 17 - 7;
    var i: usize = num_align - 1;
    while (i >= 1) : (i -= 1) {
        out[i] = pos;
        pos -%= step;
    }
    out[0] = 6;
    return num_align;
}

// ------------------------------------------------------------ Reed-Solomon

fn gfMul(x: u8, y: u8) u8 {
    var z: u32 = 0;
    var i: u4 = 8;
    while (i > 0) {
        i -= 1;
        z = (z << 1) ^ ((z >> 7) * 0x11D);
        z ^= ((@as(u32, y) >> @intCast(i)) & 1) * x;
    }
    return @intCast(z);
}

/// Generator polynomial coefficients (highest-degree term omitted) for
/// prod_{i=0}^{degree-1} (x - alpha^i).
fn rsDivisor(out: []u8) void {
    const degree = out.len;
    @memset(out, 0);
    out[degree - 1] = 1;
    var root: u8 = 1;
    for (0..degree) |_| {
        for (0..degree) |j| {
            out[j] = gfMul(out[j], root);
            if (j + 1 < degree) out[j] ^= out[j + 1];
        }
        root = gfMul(root, 0x02);
    }
}

fn rsRemainder(data: []const u8, divisor: []const u8, out: []u8) void {
    @memset(out, 0);
    for (data) |b| {
        const factor = b ^ out[0];
        std.mem.copyForwards(u8, out[0 .. out.len - 1], out[1..]);
        out[out.len - 1] = 0;
        for (out, divisor) |*r, d| r.* ^= gfMul(d, factor);
    }
}

fn addEccAndInterleave(data: []const u8, ver: u8, ecl: Ecc, out: *[max_raw_codewords]u8) []const u8 {
    const nb = numBlocks(ver, ecl);
    const ecc_len = eccPerBlock(ver, ecl);
    const raw = numRawDataModules(ver) / 8;
    const num_short = nb - raw % nb;
    const short_len = raw / nb;
    const short_data = short_len - ecc_len;
    std.debug.assert(data.len == numDataCodewords(ver, ecl));

    var div_buf: [max_ecc_per_block]u8 = undefined;
    const div = div_buf[0..ecc_len];
    rsDivisor(div);

    var ecc_buf: [max_blocks * max_ecc_per_block]u8 = undefined;
    var k: usize = 0;
    for (0..nb) |j| {
        const dl = short_data + @intFromBool(j >= num_short);
        rsRemainder(data[k .. k + dl], div, ecc_buf[j * ecc_len ..][0..ecc_len]);
        k += dl;
    }
    std.debug.assert(k == data.len);

    var n: usize = 0;
    for (0..short_data + 1) |i| {
        for (0..nb) |j| {
            if (i == short_data and j < num_short) continue;
            const start = j * short_data + (if (j > num_short) j - num_short else 0);
            out[n] = data[start + i];
            n += 1;
        }
    }
    for (0..ecc_len) |i| {
        for (0..nb) |j| {
            out[n] = ecc_buf[j * ecc_len + i];
            n += 1;
        }
    }
    std.debug.assert(n == raw);
    return out[0..raw];
}

// ------------------------------------------------------------------ symbol

const Builder = struct {
    qr: Qr,
    is_fn: std.bit_set.Static(max_modules),

    fn size(self: *const Builder) usize {
        return self.qr.size;
    }

    fn isFunction(self: *const Builder, x: usize, y: usize) bool {
        return self.is_fn.isSet(y * self.size() + x);
    }

    fn setFunction(self: *Builder, x: usize, y: usize, dark: bool) void {
        self.qr.set(x, y, dark);
        self.is_fn.set(y * self.size() + x);
    }

    fn drawFunctionPatterns(self: *Builder) void {
        const n = self.size();
        for (0..n) |i| {
            self.setFunction(6, i, i % 2 == 0);
            self.setFunction(i, 6, i % 2 == 0);
        }
        self.drawFinder(3, 3);
        self.drawFinder(n - 4, 3);
        self.drawFinder(3, n - 4);

        var pos: [7]usize = undefined;
        const na = alignmentPositions(self.qr.version, &pos);
        for (0..na) |i| {
            for (0..na) |j| {
                if ((i == 0 and j == 0) or (i == 0 and j == na - 1) or (i == na - 1 and j == 0)) continue;
                self.drawAlignment(pos[i], pos[j]);
            }
        }
        self.drawFormatBits(0); // placeholder, overwritten after masking
        self.drawVersion();
    }

    fn drawFinder(self: *Builder, cx: usize, cy: usize) void {
        const n: isize = @intCast(self.size());
        var dy: isize = -4;
        while (dy <= 4) : (dy += 1) {
            var dx: isize = -4;
            while (dx <= 4) : (dx += 1) {
                const dist = @max(@abs(dx), @abs(dy));
                const xx = @as(isize, @intCast(cx)) + dx;
                const yy = @as(isize, @intCast(cy)) + dy;
                if (xx >= 0 and xx < n and yy >= 0 and yy < n)
                    self.setFunction(@intCast(xx), @intCast(yy), dist != 2 and dist != 4);
            }
        }
    }

    fn drawAlignment(self: *Builder, cx: usize, cy: usize) void {
        var dy: isize = -2;
        while (dy <= 2) : (dy += 1) {
            var dx: isize = -2;
            while (dx <= 2) : (dx += 1) {
                const x: usize = @intCast(@as(isize, @intCast(cx)) + dx);
                const y: usize = @intCast(@as(isize, @intCast(cy)) + dy);
                self.setFunction(x, y, @max(@abs(dx), @abs(dy)) != 1);
            }
        }
    }

    fn drawFormatBits(self: *Builder, mask: u3) void {
        const data: u32 = self.qr.ecc.formatBits() << 3 | mask;
        var rem: u32 = data;
        for (0..10) |_| rem = (rem << 1) ^ ((rem >> 9) * 0x537);
        const bits: u32 = (data << 10 | rem) ^ 0x5412;
        std.debug.assert(bits >> 15 == 0);
        const n = self.size();

        // First copy, around the top-left finder.
        for (0..6) |i| self.setFunction(8, i, getBit(bits, i));
        self.setFunction(8, 7, getBit(bits, 6));
        self.setFunction(8, 8, getBit(bits, 7));
        self.setFunction(7, 8, getBit(bits, 8));
        for (9..15) |i| self.setFunction(14 - i, 8, getBit(bits, i));

        // Second copy, split between top-right and bottom-left finders.
        for (0..8) |i| self.setFunction(n - 1 - i, 8, getBit(bits, i));
        for (8..15) |i| self.setFunction(8, n - 15 + i, getBit(bits, i));
        self.setFunction(8, n - 8, true); // dark module
    }

    fn drawVersion(self: *Builder) void {
        const ver: u32 = self.qr.version;
        if (ver < 7) return;
        var rem: u32 = ver;
        for (0..12) |_| rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
        const bits: u32 = ver << 12 | rem;
        std.debug.assert(bits >> 18 == 0);
        const n = self.size();
        for (0..18) |i| {
            const bit = getBit(bits, i);
            const a = n - 11 + i % 3;
            const b = i / 3;
            self.setFunction(a, b, bit);
            self.setFunction(b, a, bit);
        }
    }

    fn drawCodewords(self: *Builder, data: []const u8) void {
        const n = self.size();
        var i: usize = 0;
        var right: usize = n - 1;
        while (right >= 1) {
            if (right == 6) right = 5;
            for (0..n) |vert| {
                for (0..2) |j| {
                    const x = right - j;
                    const upward = ((right + 1) & 2) == 0;
                    const y = if (upward) n - 1 - vert else vert;
                    if (!self.isFunction(x, y) and i < data.len * 8) {
                        self.qr.set(x, y, getBit(data[i >> 3], 7 - (i & 7)));
                        i += 1;
                    }
                    // Remainder bits (0..7) stay light, as initialised.
                }
            }
            if (right < 2) break;
            right -= 2;
        }
        std.debug.assert(i == data.len * 8);
    }

    /// XOR the mask onto non-function modules; applying twice undoes it.
    fn applyMask(self: *Builder, mask: u3) void {
        const n = self.size();
        for (0..n) |y| {
            for (0..n) |x| {
                if (maskBit(mask, x, y) and !self.isFunction(x, y))
                    self.qr.modules.toggle(y * n + x);
            }
        }
    }
};

fn getBit(x: u32, i: usize) bool {
    return (x >> @intCast(i)) & 1 != 0;
}

fn maskBit(mask: u3, x: usize, y: usize) bool {
    return switch (mask) {
        0 => (x + y) % 2 == 0,
        1 => y % 2 == 0,
        2 => x % 3 == 0,
        3 => (x + y) % 3 == 0,
        4 => (x / 3 + y / 2) % 2 == 0,
        5 => x * y % 2 + x * y % 3 == 0,
        6 => (x * y % 2 + x * y % 3) % 2 == 0,
        7 => ((x + y) % 2 + x * y % 3) % 2 == 0,
    };
}

fn buildSymbol(ver: u8, ecl: Ecc, data: []const u8, forced_mask: ?u3) Qr {
    var b: Builder = .{
        .qr = .{
            .size = @intCast(@as(usize, ver) * 4 + 17),
            .version = ver,
            .ecc = ecl,
            .mask = 0,
            .modules = .empty,
        },
        .is_fn = .empty,
    };
    b.drawFunctionPatterns();
    var raw_buf: [max_raw_codewords]u8 = undefined;
    const all = addEccAndInterleave(data, ver, ecl, &raw_buf);
    b.drawCodewords(all);

    const mask: u3 = forced_mask orelse blk: {
        var best: u3 = 0;
        var min_penalty: u32 = std.math.maxInt(u32);
        for (0..8) |m| {
            const mm: u3 = @intCast(m);
            b.applyMask(mm);
            b.drawFormatBits(mm);
            const p = penaltyScore(&b.qr);
            if (p < min_penalty) {
                best = mm;
                min_penalty = p;
            }
            b.applyMask(mm); // undo
        }
        break :blk best;
    };
    b.applyMask(mask);
    b.drawFormatBits(mask);
    b.qr.mask = mask;
    return b.qr;
}

// ----------------------------------------------------------------- penalty

/// Nayuki's getPenaltyScore (N1..N4 rules) over the whole symbol.
pub fn penaltyScore(qr: *const Qr) u32 {
    const n: usize = qr.size;
    var result: u32 = 0;

    // Adjacent runs and finder-like patterns, rows then columns.
    for (0..2) |pass| {
        for (0..n) |a| {
            var run_color = false;
            var run_len: usize = 0;
            var history: [7]usize = @splat(0);
            for (0..n) |c| {
                const dark = if (pass == 0) qr.get(c, a) else qr.get(a, c);
                if (dark == run_color) {
                    run_len += 1;
                    if (run_len == 5) {
                        result += penalty_n1;
                    } else if (run_len > 5) {
                        result += 1;
                    }
                } else {
                    finderAddHistory(run_len, &history, n);
                    if (!run_color) result += finderCountPatterns(&history) * penalty_n3;
                    run_color = dark;
                    run_len = 1;
                }
            }
            result += finderTerminateAndCount(run_color, run_len, &history, n) * penalty_n3;
        }
    }

    // 2x2 blocks of one colour.
    for (0..n - 1) |y| {
        for (0..n - 1) |x| {
            const c = qr.get(x, y);
            if (c == qr.get(x + 1, y) and c == qr.get(x, y + 1) and c == qr.get(x + 1, y + 1))
                result += penalty_n2;
        }
    }

    // Dark/light balance.
    const dark: i64 = @intCast(qr.modules.count());
    const total: i64 = @intCast(n * n);
    const k: i64 = @divTrunc(@as(i64, @intCast(@abs(dark * 20 - total * 10))) + total - 1, total) - 1;
    std.debug.assert(k >= 0 and k <= 9);
    result += @as(u32, @intCast(k)) * penalty_n4;
    return result;
}

fn finderCountPatterns(h: *const [7]usize) u32 {
    const n = h[1];
    const core = n > 0 and h[2] == n and h[3] == n * 3 and h[4] == n and h[5] == n;
    return @as(u32, @intFromBool(core and h[0] >= n * 4 and h[6] >= n)) +
        @as(u32, @intFromBool(core and h[6] >= n * 4 and h[0] >= n));
}

fn finderTerminateAndCount(run_color: bool, run_len_in: usize, h: *[7]usize, size: usize) u32 {
    var run_len = run_len_in;
    if (run_color) {
        finderAddHistory(run_len, h, size);
        run_len = 0;
    }
    run_len += size; // light border to the final run
    finderAddHistory(run_len, h, size);
    return finderCountPatterns(h);
}

fn finderAddHistory(run_len_in: usize, h: *[7]usize, size: usize) void {
    var run_len = run_len_in;
    if (h[0] == 0) run_len += size; // light border to the initial run
    var i: usize = 6;
    while (i > 0) : (i -= 1) h[i] = h[i - 1];
    h[0] = run_len;
}

// =================================================================== tests
//
// The tests decode symbols with an independent reader: their own function
// module map (from the ISO alignment table, not the formula), their own
// GF(256) log/exp arithmetic and syndrome check, and a bit-stream parser.

const testing = std.testing;

/// ISO/IEC 18004 Annex E alignment pattern centres per version.
const iso_alignment = [41][]const u8{
    &.{},                               &.{},
    &.{ 6, 18 },                        &.{ 6, 22 },
    &.{ 6, 26 },                        &.{ 6, 30 },
    &.{ 6, 34 },                        &.{ 6, 22, 38 },
    &.{ 6, 24, 42 },                    &.{ 6, 26, 46 },
    &.{ 6, 28, 50 },                    &.{ 6, 30, 54 },
    &.{ 6, 32, 58 },                    &.{ 6, 34, 62 },
    &.{ 6, 26, 46, 66 },                &.{ 6, 26, 48, 70 },
    &.{ 6, 26, 50, 74 },                &.{ 6, 30, 54, 78 },
    &.{ 6, 30, 56, 82 },                &.{ 6, 30, 58, 86 },
    &.{ 6, 34, 62, 90 },                &.{ 6, 28, 50, 72, 94 },
    &.{ 6, 26, 50, 74, 98 },            &.{ 6, 30, 54, 78, 102 },
    &.{ 6, 28, 54, 80, 106 },           &.{ 6, 32, 58, 84, 110 },
    &.{ 6, 30, 58, 86, 114 },           &.{ 6, 34, 62, 90, 118 },
    &.{ 6, 26, 50, 74, 98, 122 },       &.{ 6, 30, 54, 78, 102, 126 },
    &.{ 6, 26, 52, 78, 104, 130 },      &.{ 6, 30, 56, 82, 108, 134 },
    &.{ 6, 34, 60, 86, 112, 138 },      &.{ 6, 30, 58, 86, 114, 142 },
    &.{ 6, 34, 62, 90, 118, 146 },      &.{ 6, 30, 54, 78, 102, 126, 150 },
    &.{ 6, 24, 50, 76, 102, 128, 154 }, &.{ 6, 28, 54, 80, 106, 132, 158 },
    &.{ 6, 32, 58, 84, 110, 136, 162 }, &.{ 6, 26, 54, 82, 110, 138, 166 },
    &.{ 6, 30, 58, 86, 114, 142, 170 },
};

const TestGf = struct {
    exp: [512]u8,
    log: [256]u8,
};

const test_gf: TestGf = blk: {
    var t: TestGf = .{ .exp = undefined, .log = @splat(0) };
    var x: u32 = 1;
    for (0..255) |i| {
        t.exp[i] = @intCast(x);
        t.log[x] = @intCast(i);
        x <<= 1;
        if (x & 0x100 != 0) x ^= 0x11D;
    }
    for (255..512) |i| t.exp[i] = t.exp[i - 255];
    break :blk t;
};

fn tMul(a: u8, b: u8) u8 {
    if (a == 0 or b == 0) return 0;
    return test_gf.exp[@as(usize, test_gf.log[a]) + test_gf.log[b]];
}

/// Remainder of polynomial division over GF(2).
fn tPolyMod(value: u32, gen: u32) u32 {
    const gdeg: u5 = @intCast(31 - @clz(gen));
    var v = value;
    while (v != 0 and 31 - @clz(v) >= gdeg) {
        const shift: u5 = @intCast(31 - @clz(v) - gdeg);
        v ^= gen << shift;
    }
    return v;
}

fn tIsAlignmentCentre(ver: u8, i: usize, j: usize) bool {
    const na = iso_alignment[ver].len;
    return !((i == 0 and j == 0) or (i == 0 and j == na - 1) or (i == na - 1 and j == 0));
}

fn tIsFunction(ver: u8, x: usize, y: usize) bool {
    const n: usize = @as(usize, ver) * 4 + 17;
    if (x < 9 and y < 9) return true; // top-left finder, separator, format
    if (x >= n - 8 and y < 9) return true; // top-right finder, separator, format
    if (x < 9 and y >= n - 8) return true; // bottom-left finder, separator, format, dark
    if (x == 6 or y == 6) return true; // timing
    if (ver >= 7) {
        if (x >= n - 11 and x < n - 8 and y < 6) return true;
        if (y >= n - 11 and y < n - 8 and x < 6) return true;
    }
    const pos = iso_alignment[ver];
    for (pos, 0..) |cy, i| {
        for (pos, 0..) |cx, j| {
            if (!tIsAlignmentCentre(ver, i, j)) continue;
            if (x + 2 >= cx and x <= cx + 2 and y + 2 >= cy and y <= cy + 2) return true;
        }
    }
    return false;
}

fn tAbsDiff(a: usize, b: usize) usize {
    return if (a > b) a - b else b - a;
}

/// Decode `qr` with the independent reader and check every invariant,
/// including that the payload round-trips to `text`.
fn checkSymbol(qr: *const Qr, text: []const u8, mode: Mode) !void {
    const ver = qr.version;
    try testing.expect(ver >= 1 and ver <= 40);
    const n: usize = qr.size;
    try testing.expectEqual(@as(usize, ver) * 4 + 17, n);

    // Finder patterns + separators at three corners.
    const corners = [_][2]usize{ .{ 3, 3 }, .{ n - 4, 3 }, .{ 3, n - 4 } };
    for (corners) |c| {
        for (0..9) |dy| {
            for (0..9) |dx| {
                const x = @as(isize, @intCast(c[0])) + @as(isize, @intCast(dx)) - 4;
                const y = @as(isize, @intCast(c[1])) + @as(isize, @intCast(dy)) - 4;
                const ni: isize = @intCast(n);
                if (x < 0 or y < 0 or x >= ni or y >= ni) continue;
                const d = @max(tAbsDiff(dx, 4), tAbsDiff(dy, 4));
                const expect_dark = d <= 3 and d != 2;
                try testing.expectEqual(expect_dark, qr.get(@intCast(x), @intCast(y)));
            }
        }
    }

    // Timing patterns.
    for (8..n - 8) |i| {
        try testing.expectEqual(i % 2 == 0, qr.get(i, 6));
        try testing.expectEqual(i % 2 == 0, qr.get(6, i));
    }

    // Dark module.
    try testing.expect(qr.get(8, n - 8));

    // Alignment patterns.
    const pos = iso_alignment[ver];
    for (pos, 0..) |cy, i| {
        for (pos, 0..) |cx, j| {
            if (!tIsAlignmentCentre(ver, i, j)) continue;
            for (0..5) |dy| {
                for (0..5) |dx| {
                    const d = @max(tAbsDiff(dx, 2), tAbsDiff(dy, 2));
                    try testing.expectEqual(d != 1, qr.get(cx + dx - 2, cy + dy - 2));
                }
            }
        }
    }

    // Format information, both copies.
    var fa: u32 = 0;
    var fb: u32 = 0;
    for (0..15) |i| {
        const a = switch (i) {
            0...5 => qr.get(8, i),
            6 => qr.get(8, 7),
            7 => qr.get(8, 8),
            8 => qr.get(7, 8),
            else => qr.get(14 - i, 8),
        };
        const b = if (i < 8) qr.get(n - 1 - i, 8) else qr.get(8, n - 15 + i);
        fa |= @as(u32, @intFromBool(a)) << @intCast(i);
        fb |= @as(u32, @intFromBool(b)) << @intCast(i);
    }
    try testing.expectEqual(fa, fb);
    const fmt = fa ^ 0x5412;
    try testing.expectEqual(@as(u32, 0), tPolyMod(fmt, 0x537));
    const fmt_data = fmt >> 10;
    const ecc_from_fmt: Ecc = switch (fmt_data >> 3) {
        1 => .low,
        0 => .medium,
        3 => .quartile,
        2 => .high,
        else => unreachable,
    };
    const mask: u3 = @intCast(fmt_data & 7);
    try testing.expectEqual(qr.ecc, ecc_from_fmt);
    try testing.expectEqual(qr.mask, mask);

    // Version information, both copies.
    if (ver >= 7) {
        var va: u32 = 0;
        var vb: u32 = 0;
        for (0..18) |i| {
            va |= @as(u32, @intFromBool(qr.get(n - 11 + i % 3, i / 3))) << @intCast(i);
            vb |= @as(u32, @intFromBool(qr.get(i / 3, n - 11 + i % 3))) << @intCast(i);
        }
        try testing.expectEqual(va, vb);
        try testing.expectEqual(@as(u32, ver), va >> 12);
        try testing.expectEqual(@as(u32, 0), tPolyMod(va, 0x1F25));
    }

    // Zigzag read of unmasked data modules.
    var raw: [max_raw_codewords]u8 = @splat(0);
    var nbits: usize = 0;
    var right: usize = n - 1;
    while (true) {
        if (right == 6) right = 5;
        for (0..n) |vert| {
            for (0..2) |j| {
                const x = right - j;
                const upward = ((right + 1) & 2) == 0;
                const y = if (upward) n - 1 - vert else vert;
                if (tIsFunction(ver, x, y)) continue;
                const bit = qr.get(x, y) != maskBit(mask, x, y);
                if (nbits / 8 < raw.len and bit) raw[nbits / 8] |= @as(u8, 0x80) >> @intCast(nbits % 8);
                nbits += 1;
            }
        }
        if (right < 2) break;
        right -= 2;
    }
    try testing.expectEqual(numRawDataModules(ver), nbits);
    const raw_len = nbits / 8;
    // Remainder bits must be zero (after unmasking).
    for (raw_len * 8..nbits) |i| try testing.expect(raw[i / 8] & (@as(u8, 0x80) >> @intCast(i % 8)) == 0);

    // De-interleave into blocks and check RS syndromes are all zero.
    const nb = numBlocks(ver, qr.ecc);
    const ecc_len = eccPerBlock(ver, qr.ecc);
    const num_short = nb - raw_len % nb;
    const short_data = raw_len / nb - ecc_len;
    var blocks: [max_blocks][256]u8 = undefined;
    var k: usize = 0;
    for (0..short_data + 1) |i| {
        for (0..nb) |j| {
            if (i == short_data and j < num_short) continue;
            blocks[j][i] = raw[k];
            k += 1;
        }
    }
    for (0..ecc_len) |i| {
        for (0..nb) |j| {
            const dl = short_data + @intFromBool(j >= num_short);
            blocks[j][dl + i] = raw[k];
            k += 1;
        }
    }
    try testing.expectEqual(raw_len, k);

    var data: [max_data_codewords]u8 = undefined;
    var dlen: usize = 0;
    for (0..nb) |j| {
        const dl = short_data + @intFromBool(j >= num_short);
        const block = blocks[j][0 .. dl + ecc_len];
        for (0..ecc_len) |i| {
            const root = test_gf.exp[i];
            var s: u8 = 0;
            for (block) |c| s = tMul(s, root) ^ c;
            try testing.expectEqual(@as(u8, 0), s);
        }
        @memcpy(data[dlen..][0..dl], block[0..dl]);
        dlen += dl;
    }
    try testing.expectEqual(numDataCodewords(ver, qr.ecc), dlen);

    // Parse the bit stream.
    var r: TestBitReader = .{ .bytes = data[0..dlen] };
    const expect_ind: u32 = switch (mode) {
        .numeric => 1,
        .alphanumeric => 2,
        .byte => 4,
    };
    try testing.expectEqual(expect_ind, r.read(4));
    const cc_bits: u5 = switch (mode) {
        .numeric => if (ver <= 9) 10 else if (ver <= 26) 12 else 14,
        .alphanumeric => if (ver <= 9) 9 else if (ver <= 26) 11 else 13,
        .byte => if (ver <= 9) 8 else 16,
    };
    try testing.expectEqual(@as(u32, @intCast(text.len)), r.read(cc_bits));
    var out: [8000]u8 = undefined;
    var olen: usize = 0;
    switch (mode) {
        .byte => for (0..text.len) |_| {
            out[olen] = @intCast(r.read(8));
            olen += 1;
        },
        .numeric => while (olen < text.len) {
            const cnt: usize = @min(3, text.len - olen);
            var v = r.read(@intCast(cnt * 3 + 1));
            var i = cnt;
            while (i > 0) {
                i -= 1;
                out[olen + i] = @intCast('0' + v % 10);
                v /= 10;
            }
            try testing.expectEqual(@as(u32, 0), v);
            olen += cnt;
        },
        .alphanumeric => while (olen < text.len) {
            if (text.len - olen >= 2) {
                const v = r.read(11);
                try testing.expect(v < 45 * 45);
                out[olen] = alnum_charset[v / 45];
                out[olen + 1] = alnum_charset[v % 45];
                olen += 2;
            } else {
                const v = r.read(6);
                try testing.expect(v < 45);
                out[olen] = alnum_charset[v];
                olen += 1;
            }
        },
    }
    try testing.expectEqualSlices(u8, text, out[0..olen]);
    // Terminator (up to 4 zero bits), zero fill to the byte, then EC/11 pads.
    const term: usize = @min(4, dlen * 8 - r.pos);
    try testing.expectEqual(@as(u32, 0), r.read(@intCast(term)));
    const fill = (8 - r.pos % 8) % 8;
    try testing.expectEqual(@as(u32, 0), r.read(@intCast(fill)));
    var pad: u32 = 0xEC;
    while (r.pos < dlen * 8) : (pad ^= 0xEC ^ 0x11) try testing.expectEqual(pad, r.read(8));
}

const TestBitReader = struct {
    bytes: []const u8,
    pos: usize = 0,

    fn read(self: *TestBitReader, n: u5) u32 {
        var v: u32 = 0;
        for (0..n) |_| {
            const bit = (self.bytes[self.pos / 8] >> @intCast(7 - self.pos % 8)) & 1;
            v = v << 1 | bit;
            self.pos += 1;
        }
        return v;
    }
};

const long_link = "moonchat-link:v1:0123456789abcdef0123456789abcdef:ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

fn fillText(buf: []u8, seed: u32) []u8 {
    var s: u32 = seed *% 2654435761 +% 1;
    for (buf) |*c| {
        s = s *% 1103515245 +% 12345;
        c.* = @truncate(s >> 16);
    }
    return buf;
}

test "capacity tables match ISO data codeword counts" {
    try testing.expectEqual(@as(usize, 26), numRawDataModules(1) / 8);
    try testing.expectEqual(@as(usize, 3706), numRawDataModules(40) / 8);
    const known = [_]struct { u8, [4]usize }{
        .{ 1, .{ 19, 16, 13, 9 } },
        .{ 2, .{ 34, 28, 22, 16 } },
        .{ 5, .{ 108, 86, 62, 46 } },
        .{ 7, .{ 156, 124, 88, 66 } },
        .{ 10, .{ 274, 216, 154, 122 } },
        .{ 20, .{ 861, 669, 485, 385 } },
        .{ 40, .{ 2956, 2334, 1666, 1276 } },
    };
    for (known) |row| {
        for (0..4) |e| try testing.expectEqual(row[1][e], numDataCodewords(row[0], @fromBackingInt(@intCast(e))));
    }
    for (1..41) |v| {
        const ver: u8 = @intCast(v);
        for (0..4) |e| {
            const ecl: Ecc = @fromBackingInt(@intCast(e));
            const raw = numRawDataModules(ver) / 8;
            const nb = numBlocks(ver, ecl);
            try testing.expect(nb >= 1 and nb <= max_blocks);
            try testing.expect(eccPerBlock(ver, ecl) <= max_ecc_per_block);
            // Every block holds at least one data codeword.
            try testing.expect(raw / nb > eccPerBlock(ver, ecl));
            if (e > 0) try testing.expect(numDataCodewords(ver, ecl) < numDataCodewords(ver, @fromBackingInt(@intCast(e - 1))));
        }
    }
}

test "alignment formula matches ISO table and module count" {
    for (1..41) |v| {
        const ver: u8 = @intCast(v);
        var pos: [7]usize = undefined;
        const na = alignmentPositions(ver, &pos);
        try testing.expectEqual(iso_alignment[ver].len, na);
        for (iso_alignment[ver], 0..) |p, i| try testing.expectEqual(@as(usize, p), pos[i]);
        const n: usize = v * 4 + 17;
        var count: usize = 0;
        for (0..n) |y| {
            for (0..n) |x| {
                if (!tIsFunction(ver, x, y)) count += 1;
            }
        }
        try testing.expectEqual(numRawDataModules(ver), count);
    }
}

test "GF multiply and RS generator agree with log tables" {
    for (0..256) |a| {
        for (0..256) |b| {
            try testing.expectEqual(tMul(@intCast(a), @intCast(b)), gfMul(@intCast(a), @intCast(b)));
        }
    }
    // Generator for degree 7 is well known: x^7 + 127x^6 + 122x^5 + 154x^4 + 164x^3 + 11x^2 + 68x + 117.
    var div: [7]u8 = undefined;
    rsDivisor(&div);
    try testing.expectEqualSlices(u8, &.{ 127, 122, 154, 164, 11, 68, 117 }, &div);
}

test "Hello, world! at LOW" {
    const qr = try encodeText("Hello, world!", .low);
    try testing.expectEqual(@as(u8, 1), qr.version);
    try testing.expectEqual(@as(u8, 21), qr.size);
    try testing.expectEqual(Ecc.medium, qr.ecc); // boosted like Nayuki
    try checkSymbol(&qr, "Hello, world!", .byte);

    const plain = try encode("Hello, world!", .low, .{ .boost_ecl = false });
    try testing.expectEqual(Ecc.low, plain.ecc);
    try checkSymbol(&plain, "Hello, world!", .byte);
}

test "100-byte link at MEDIUM is version 7 with version info" {
    try testing.expectEqual(@as(usize, 114), long_link.len);
    const qr = try encodeText(long_link, .medium);
    try testing.expectEqual(@as(u8, 7), qr.version);
    try testing.expectEqual(@as(u8, 45), qr.size);
    try testing.expectEqual(Ecc.medium, qr.ecc);
    try checkSymbol(&qr, long_link, .byte);
    for ([_]Ecc{ .low, .medium, .quartile, .high }) |e| {
        const q = try encode(long_link, e, .{ .boost_ecl = false });
        try testing.expectEqual(e, q.ecc);
        try checkSymbol(&q, long_link, .byte);
    }
}

test "byte mode round-trips across lengths and ECC levels" {
    var buf: [2953]u8 = undefined;
    const lengths = [_]usize{ 0, 1, 2, 7, 13, 17, 18, 32, 50, 77, 114, 150, 230, 321, 500, 777, 1000, 1273, 1500, 2000, 2331, 2953 };
    for (lengths, 0..) |len, li| {
        const text = fillText(buf[0..len], @intCast(li));
        for (0..4) |e| {
            const ecl: Ecc = @fromBackingInt(@intCast(e));
            const qr = encode(text, ecl, .{ .boost_ecl = false }) catch |err| {
                try testing.expectEqual(error.DataTooLong, err);
                try testing.expect(len > 1273); // only too long for the higher levels
                continue;
            };
            try testing.expectEqual(ecl, qr.ecc);
            try checkSymbol(&qr, text, .byte);
        }
    }
}

test "every version and ECC level decodes" {
    var buf: [64]u8 = undefined;
    for (1..41) |v| {
        const ver: u8 = @intCast(v);
        for (0..4) |e| {
            const ecl: Ecc = @fromBackingInt(@intCast(e));
            const len = @min(buf.len, numDataCodewords(ver, ecl) - 3);
            const text = fillText(buf[0..len], @intCast(v * 4 + e));
            const qr = try encode(text, ecl, .{ .min_version = ver, .max_version = ver, .boost_ecl = false });
            try testing.expectEqual(ver, qr.version);
            try checkSymbol(&qr, text, .byte);
        }
    }
}

test "capacity limits" {
    var buf: [2954]u8 = undefined;
    @memset(&buf, 'a');
    _ = try encodeText(buf[0..2953], .low);
    try testing.expectError(error.DataTooLong, encodeText(&buf, .low));
    try testing.expectError(error.DataTooLong, encodeText(buf[0..1274], .high));
    const h = try encodeText(buf[0..1273], .high);
    try testing.expectEqual(@as(u8, 40), h.version);
    const a = try encode(buf[0..17], .low, .{ .boost_ecl = false });
    try testing.expectEqual(@as(u8, 1), a.version);
    const b = try encode(buf[0..18], .low, .{ .boost_ecl = false });
    try testing.expectEqual(@as(u8, 2), b.version);
    try testing.expectError(error.DataTooLong, encode(buf[0..100], .low, .{ .max_version = 4 }));
    try testing.expectError(error.InvalidVersion, encode("x", .low, .{ .min_version = 0 }));
    try testing.expectError(error.InvalidCharacter, encode("abc", .low, .{ .mode = .numeric }));
}

test "numeric and alphanumeric modes" {
    var digits: [7089]u8 = undefined;
    for (&digits, 0..) |*c, i| c.* = @intCast('0' + (i * 7 + i / 3) % 10);
    for ([_]usize{ 1, 2, 3, 4, 5, 41, 100, 1000, 7089 }) |len| {
        const qr = try encode(digits[0..len], .low, .{ .mode = null, .boost_ecl = false });
        try checkSymbol(&qr, digits[0..len], .numeric);
    }
    try testing.expectEqual(@as(u8, 1), (try encode(digits[0..41], .low, .{ .mode = null })).version);
    var too_many: [7090]u8 = undefined;
    @memcpy(too_many[0..7089], &digits);
    too_many[7089] = '1';
    try testing.expectError(error.DataTooLong, encode(&too_many, .low, .{ .mode = null }));

    const alnum = "HTTPS://CHAT.MOONL.CLOUD/JOIN/$ABC%*+-./: 0123456789";
    for (1..alnum.len + 1) |len| {
        const qr = try encode(alnum[0..len], .quartile, .{ .mode = null, .boost_ecl = false });
        try checkSymbol(&qr, alnum[0..len], .alphanumeric);
    }
    try testing.expectEqual(@as(u8, 1), (try encode(alnum[0..25], .low, .{ .mode = .alphanumeric })).version);
}

test "auto mask has the lowest penalty and forced masks decode" {
    const inputs = [_][]const u8{ "Hello, world!", long_link, "https://chat.moonl.cloud/" };
    for (inputs) |text| {
        for (0..4) |e| {
            const ecl: Ecc = @fromBackingInt(@intCast(e));
            const auto = try encode(text, ecl, .{ .boost_ecl = false });
            const best = penaltyScore(&auto);
            for (0..8) |m| {
                const forced = try encode(text, ecl, .{ .boost_ecl = false, .mask = @intCast(m) });
                try testing.expectEqual(@as(u3, @intCast(m)), forced.mask);
                try checkSymbol(&forced, text, .byte);
                const p = penaltyScore(&forced);
                try testing.expect(best <= p);
                if (m < auto.mask) try testing.expect(best < p); // first minimum wins
            }
        }
    }
}

test "toAscii" {
    const qr = try encodeText("Hello, world!", .low);
    var buf: [21 * 22]u8 = undefined;
    const s = toAscii(&qr, &buf);
    try testing.expectEqual(@as(usize, 21 * 22 - 1), s.len);
    try testing.expectEqualStrings("#######.", s[0..8]);
    var rows = std.mem.splitScalar(u8, s, '\n');
    var y: usize = 0;
    while (rows.next()) |row| : (y += 1) {
        try testing.expectEqual(@as(usize, 21), row.len);
        for (row, 0..) |c, x| try testing.expectEqual(qr.get(x, y), c == '#');
    }
    try testing.expectEqual(@as(usize, 21), y);
    // Too-small buffer renders whole rows only.
    try testing.expectEqual(@as(usize, 21 + 22), toAscii(&qr, buf[0..50]).len);
}
