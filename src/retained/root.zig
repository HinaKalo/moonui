//! Declarative / Retained UI Layer (`moonui.retained` / `moonui.el`).
pub const signal = @import("signal.zig");
pub const layout = @import("layout.zig");
pub const style = @import("style.zig");
pub const tree = @import("tree.zig");
pub const dsl = @import("dsl.zig");
pub const text_input = @import("text_input.zig");
pub const chat = @import("chat.zig");
pub const hosted = @import("hosted.zig");

pub const Signal = signal.Signal;
pub const BoxConstraints = layout.BoxConstraints;
pub const EdgeInsets = layout.EdgeInsets;
pub const Axis = layout.Axis;
pub const MainAxisAlignment = layout.MainAxisAlignment;
pub const CrossAxisAlignment = layout.CrossAxisAlignment;
pub const Alignment = layout.Alignment;
pub const Density = style.Density;
pub const StyleOverride = style.StyleOverride;
pub const StyleStack = style.StyleStack;
pub const RetainedTree = tree.RetainedTree;
pub const NodeId = tree.NodeId;
pub const ScrollMetrics = tree.ScrollMetrics;
pub const CanvasState = tree.CanvasState;
pub const TextAlign = tree.TextAlign;
pub const GroupPos = chat.GroupPos;
pub const MsgStatus = chat.MsgStatus;
pub const Node = dsl.Node;
pub const BuildContext = dsl.BuildContext;
pub const el = dsl.el;
pub const runApp = dsl.runApp;
pub const mountRetained = dsl.mountRetained;
pub const openWindow = dsl.openWindow;
pub const KeyEvent = tree.KeyEvent;
pub const PointerEvent = tree.PointerEvent;
pub const TabAction = @import("../components/workbench.zig").TabAction;

pub const key = dsl.key;
pub const keyIdx = dsl.keyIdx;
pub const activeTree = dsl.activeTree;
pub const isActive = dsl.isActive;
pub const requestFrame = dsl.requestFrame;
pub const scrollToBottom = dsl.scrollToBottom;
pub const keepScrollFromBottom = dsl.keepScrollFromBottom;
pub const scrollToY = dsl.scrollToY;
pub const scrollMetrics = dsl.scrollMetrics;
pub const nodeRect = dsl.nodeRect;
pub const focus = dsl.focus;
pub const isFocused = dsl.isFocused;
pub const getCaret = dsl.getCaret;
pub const setCaret = dsl.setCaret;

test {
    _ = signal;
    _ = layout;
    _ = style;
    _ = tree;
    _ = dsl;
    _ = text_input;
    _ = chat;
    _ = hosted;
}
