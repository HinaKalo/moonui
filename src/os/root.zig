//! Windows Native OS Integration Suite (`moonui.os`).
pub const dialog = @import("dialog.zig");
pub const fs = @import("fs.zig");
pub const watcher = @import("watcher.zig");
pub const hotkey = @import("hotkey.zig");
pub const system = @import("system.zig");
pub const config = @import("config.zig");
pub const @"async" = @import("async.zig");

test {
    _ = dialog;
    _ = fs;
    _ = watcher;
    _ = hotkey;
    _ = system;
    _ = config;
    _ = @"async";
}
