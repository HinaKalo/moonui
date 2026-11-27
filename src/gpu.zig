//! Process-wide shared Direct3D 11 / DXGI / DirectComposition / Direct2D 1.1 / DirectWrite
//! graphics device, plus process-private custom font loading.
const std = @import("std");
const com = @import("win32/com.zig");
const win32 = @import("win32/win32.zig");
const d3d = @import("win32/d3d_dxgi.zig");
const dcomp = @import("win32/dcomp.zig");
const d2d = @import("win32/d2d1.zig");
const dwrite = @import("win32/dwrite.zig");

const FR_PRIVATE: u32 = 0x10;

extern "gdi32" fn AddFontResourceExW(name: [*:0]const u16, fl: u32, res: ?*anyopaque) callconv(.winapi) i32;
extern "gdi32" fn RemoveFontResourceExW(name: [*:0]const u16, fl: u32, res: ?*anyopaque) callconv(.winapi) win32.BOOL;
extern "gdi32" fn AddFontMemResourceEx(file_view: *const anyopaque, cj_size: u32, pv_reserved: ?*anyopaque, num_fonts: *u32) callconv(.winapi) ?win32.HANDLE;
extern "gdi32" fn RemoveFontMemResourceEx(fh: win32.HANDLE) callconv(.winapi) win32.BOOL;

pub const GraphicsDevice = struct {
    allocator: std.mem.Allocator,
    d3d_device: *d3d.ID3D11Device,
    d3d_ctx: *d3d.ID3D11DeviceContext,
    dxgi_device: *d3d.IDXGIDevice,
    dxgi_factory: *d3d.IDXGIFactory2,
    dcomp_device: *dcomp.IDCompositionDevice,
    d2d_factory: *d2d.ID2D1Factory1,
    d2d_device: *d2d.ID2D1Device,
    dwrite_factory: *dwrite.IDWriteFactory,
    font_paths: std.ArrayList([:0]u16) = .empty,
    mem_fonts: std.ArrayList(win32.HANDLE) = .empty,

    pub fn init(allocator: std.mem.Allocator) !GraphicsDevice {
        var d3d_dev: ?*d3d.ID3D11Device = null;
        var d3d_ctx: ?*d3d.ID3D11DeviceContext = null;
        errdefer {
            com.safeRelease(&d3d_ctx);
            com.safeRelease(&d3d_dev);
        }

        var hr = d3d.D3D11CreateDevice(
            null,
            d3d.D3D_DRIVER_TYPE_HARDWARE,
            null,
            d3d.D3D11_CREATE_DEVICE_BGRA_SUPPORT,
            null,
            0,
            d3d.D3D11_SDK_VERSION,
            &d3d_dev,
            null,
            &d3d_ctx,
        );
        if (com.failed(hr)) {
            hr = d3d.D3D11CreateDevice(
                null,
                d3d.D3D_DRIVER_TYPE_WARP,
                null,
                d3d.D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                null,
                0,
                d3d.D3D11_SDK_VERSION,
                &d3d_dev,
                null,
                &d3d_ctx,
            );
            if (com.failed(hr)) return error.D3D11InitFailed;
        }

        const unk: *com.IUnknown = @ptrCast(@alignCast(d3d_dev.?));
        var dxgi_dev: ?*d3d.IDXGIDevice = unk.queryInterface(d3d.IDXGIDevice, &d3d.IID_IDXGIDevice) orelse return error.DXGIInitFailed;
        errdefer com.safeRelease(&dxgi_dev);

        var adapter: ?*d3d.IDXGIAdapter = dxgi_dev.?.getAdapter() orelse return error.DXGIInitFailed;
        defer com.safeRelease(&adapter);

        var dxgi_factory: ?*d3d.IDXGIFactory2 = adapter.?.getParentFactory2() orelse return error.DXGIInitFailed;
        errdefer com.safeRelease(&dxgi_factory);

        var dcomp_dev: ?*dcomp.IDCompositionDevice = dcomp.createDevice(dxgi_dev.?) orelse return error.DCompInitFailed;
        errdefer com.safeRelease(&dcomp_dev);

        var d2d_factory: ?*d2d.ID2D1Factory1 = d2d.createFactory1() orelse return error.D2DInitFailed;
        errdefer com.safeRelease(&d2d_factory);

        var d2d_dev: ?*d2d.ID2D1Device = d2d_factory.?.createDevice(dxgi_dev.?) orelse return error.D2DInitFailed;
        errdefer com.safeRelease(&d2d_dev);

        const dwrite_factory = dwrite.createFactory() orelse return error.DWriteInitFailed;

        return .{
            .allocator = allocator,
            .d3d_device = d3d_dev.?,
            .d3d_ctx = d3d_ctx.?,
            .dxgi_device = dxgi_dev.?,
            .dxgi_factory = dxgi_factory.?,
            .dcomp_device = dcomp_dev.?,
            .d2d_factory = d2d_factory.?,
            .d2d_device = d2d_dev.?,
            .dwrite_factory = dwrite_factory,
        };
    }

    pub fn deinit(self: *GraphicsDevice) void {
        for (self.font_paths.items) |p| {
            _ = RemoveFontResourceExW(p.ptr, FR_PRIVATE, null);
            self.allocator.free(p);
        }
        self.font_paths.deinit(self.allocator);
        for (self.mem_fonts.items) |h| {
            _ = RemoveFontMemResourceEx(h);
        }
        self.mem_fonts.deinit(self.allocator);

        var dw: ?*dwrite.IDWriteFactory = self.dwrite_factory;
        com.safeRelease(&dw);
        var d2d_dev: ?*d2d.ID2D1Device = self.d2d_device;
        com.safeRelease(&d2d_dev);
        var d2d_fac: ?*d2d.ID2D1Factory1 = self.d2d_factory;
        com.safeRelease(&d2d_fac);
        var dc_dev: ?*dcomp.IDCompositionDevice = self.dcomp_device;
        com.safeRelease(&dc_dev);
        var dx_fac: ?*d3d.IDXGIFactory2 = self.dxgi_factory;
        com.safeRelease(&dx_fac);
        var dx_dev: ?*d3d.IDXGIDevice = self.dxgi_device;
        com.safeRelease(&dx_dev);
        var d3d_ctx: ?*d3d.ID3D11DeviceContext = self.d3d_ctx;
        com.safeRelease(&d3d_ctx);
        var d3d_dev: ?*d3d.ID3D11Device = self.d3d_device;
        com.safeRelease(&d3d_dev);
    }

    /// Loads a private TTF/OTF font file into the current process so DirectWrite can
    /// select its family name without installing it system-wide.
    pub fn loadFontFile(self: *GraphicsDevice, path_utf8: []const u8) bool {
        const w = std.unicode.utf8ToUtf16LeAllocZ(self.allocator, path_utf8) catch return false;
        if (AddFontResourceExW(w.ptr, FR_PRIVATE, null) == 0) {
            self.allocator.free(w);
            return false;
        }
        self.font_paths.append(self.allocator, w) catch {};
        return true;
    }

    /// Loads a private font from an in-memory TTF/OTF buffer (e.g. `@embedFile`).
    pub fn loadFontMemory(self: *GraphicsDevice, bytes: []const u8) bool {
        if (bytes.len == 0) return false;
        var count: u32 = 0;
        const h = AddFontMemResourceEx(bytes.ptr, @intCast(bytes.len), null, &count) orelse return false;
        self.mem_fonts.append(self.allocator, h) catch {
            _ = RemoveFontMemResourceEx(h);
            return false;
        };
        return count > 0;
    }
};
