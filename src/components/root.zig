//! Heavyweight Desktop Workbench & Enterprise Components (`moonui.components`).
pub const undo = @import("undo.zig");
pub const command = @import("command.zig");
pub const menubar = @import("menubar.zig");
pub const workbench = @import("workbench.zig");
pub const datatable = @import("datatable.zig");
pub const treeview = @import("treeview.zig");
pub const code_editor = @import("code_editor.zig");
pub const markdown = @import("markdown.zig");
pub const pickers = @import("pickers.zig");
pub const charts = @import("charts.zig");
pub const canvas = @import("canvas.zig");

test {
    _ = undo;
    _ = command;
    _ = menubar;
    _ = workbench;
    _ = datatable;
    _ = treeview;
    _ = code_editor;
    _ = markdown;
    _ = pickers;
    _ = charts;
    _ = canvas;
}
