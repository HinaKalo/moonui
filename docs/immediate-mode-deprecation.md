# Immediate mode is deprecated

MoonUI is moving to the retained / declarative API (`moonui.el`, `runApp`) as its only programming model.

## Status

- The retained layer now covers the widgets, components, multi-window support and layouts. All examples and all scaffold templates use it.
- The immediate-mode API is **deprecated and not recommended for new code**.
- It **still works and stays compatible for now**, so existing apps keep building.
- It **will be removed** in a future release. No date or version is set.
- New widgets and features go into the retained layer.

Zig has no compiler warning for deprecated declarations, so nothing changes at build time. The marker is a `/// Deprecated:` doc comment, which editors show on hover and generated docs include.

## What is deprecated

| Area | Deprecated |
| --- | --- |
| Entry points | `run`, `openWindow`, `openWindowEx` |
| Frame helpers | `fmt` |
| Layout (`layout.zig`) | every flat layout function |
| Widgets (`widgets.zig`) | every widget, menu and dialog function, except `toast` |
| Chat (`chat.zig`) | `conversation`, `message`, `timeDivider`, `systemNotice`, `searchBox`, `Composer`, `avatarAt`, `avatarImageAt` |
| Components | the draw functions of `moonui.components.*` |
| DevTools | `devtools.drawDocked` |
| `UiContext` plumbing | `pushId`, `pushIdInt`, `popId`, `box`, `pushBox`, `popBox`, `availW`, `allocRect`, `placeSameLine`, `alignRight`, `canInteract`, `buttonBehavior`, `setTooltip` |

## What is not deprecated

- `runApp`, `openRetainedWindow`, `el.*`, `Signal`, and everything else in `moonui.retained`.
- `mountRetained`: the bridge for migrating an immediate-mode app one region at a time.
- `toast`: a fire-and-forget command that also works from retained event handlers.
- `DrawList` and the renderer, themes, colors, icons, animation.
- Window control (`setTitle`, `maximize`, `setBackdrop`, ...), `wake`, `quit`.
- `moonui.os.*`, `shell`, `clipboard`, `image`, Windows notifications.
- Component state and data types (`DataGridState`, `TreeViewState`, `CodeEditorState`, `CommandRegistry`, `MenuBarState`, `WorkbenchState`, `TabWorkspace`, `TextBuffer`, ...).

`el.imRegion` stays as a custom-paint hook for `DrawList` drawing. Calling deprecated widgets inside it is only a temporary bridge and will stop working at removal.

## Migrating

### Entry and frame

| Immediate | Retained |
| --- | --- |
| `ui.run(opts, &state, frame)` | `ui.runApp(opts, &state, build)` |
| `ui.openWindow` | `ui.openRetainedWindow(opts, &state, build)` |
| `if (ui.button("Save", .{})) save(s);` | `el.button("Save", .{ .ctx = s, .on_click = onSave })` |
| `ui.fmt` | `cx.fmt` |
| work done at the top of `frame` | do it at the top of `build` |

### Layout

| Immediate | Retained |
| --- | --- |
| `beginRow` / `endRow` | `el.row` |
| `beginGroup` / `endGroup` | `el.column` |
| `beginCard` / `endCard` | `el.card(.{}, &.{el.column(.{}, &.{ ... })})` (`.on_click` for a hoverable card) |
| `beginGrid` | `el.grid(.{ .columns = 3 }, ...)` |
| `beginSidebar`, `sidebarBrand`, `navSection`, `navItem` | `el.sidebar`, `el.brand`, `el.navSection`, `el.navItem`; the root is `el.row(.{ .gap = 0, .cross_align = .stretch }, ...)` |
| `sidebarFooter` | `el.spacer(1)` before the footer |
| `beginMain(.{ .max_width = w })` | `el.scrollView` > `el.alignBox(.top_center)` > `el.constrainedBox(.{ .max_width = w })` |
| `beginScroll`, `scrollToBottom`, `keepScrollFromBottom` | `el.scrollView`, `ui.retained.scrollToBottom`, `ui.retained.keepScrollFromBottom` |
| `pageHeader`, `section`, `field` | `el.pageHeader`, `el.section`, `el.text` |
| `space`, `alignRight` | `gap`, `el.sizedBox`, `el.spacer` |

### Widgets

| Immediate | Retained |
| --- | --- |
| `text`, `heading`, `muted`, `caption`, `label` | `el.text` |
| `button`, `iconButton`, `link`, `kbd` | `el.button`, `el.iconButton`, `el.link`, `el.kbd` |
| `toggle`, `checkbox`, `radio`, `radioGroup` | `el.toggle`, `el.checkbox`, `el.radio`, `el.radioGroup` (an index instead of an enum) |
| `slider`, `sliderInt` | `el.slider(.., .{ .labeled = true })`, `el.sliderInt(&v, .., .{ .label = .. })` |
| `textField`, `textArea`, `searchBox` | `el.textField`, `el.textArea` |
| `segmented`, `tabs`, `select` | `el.segmented`, `el.tabs`, `el.select` |
| `badge`, `progress`, `progressIndeterminate`, `spinner` | `el.badge` / `el.badgeEx`, `el.progressEx`, `el.progressIndeterminate`, `el.spinner` |
| `avatar`, `qrCode`, `icon`, `imageAt` | `el.avatar`, `el.qrCode`, `el.icon`, `el.image` |
| `divider`, `dividerText`, `sparkline`, `stat` | `el.divider`, `el.dividerText`, `el.sparkline`, `el.stat` |
| `tooltip` | the `tooltip` option of the node, or wrap it in `el.clickable` |
| `openMenu` / `beginMenu` / `menuItem` | `el.popover` with `el.menuItem`; anchor it with `ui.retained.nodeRect(key)` |
| `beginDialog` | `el.dialog` |

### Chat and components

| Immediate | Retained |
| --- | --- |
| `chat.conversation`, `chat.message`, `chat.timeDivider`, `chat.systemNotice` | `el.conversationRow`, `el.messageBubble`, `el.timeDivider`, `el.systemNotice` |
| `chat.Composer` | `el.composer` over your own `[N]u8` draft |
| `dataGrid`, `treeView`, `codeEditor`, `markdownView` | `el.dataGrid`, `el.treeView`, `el.codeEditor`, `el.markdownView` |
| `titleBar`, `menuBar`, `toolBar`, `breadcrumbBar`, `statusBar` | the `el` node of the same name |
| `commandPalette` | `el.commandPalette` (last child of the root `el.stack`) |
| `layoutWorkbench`, `TabWorkspace.drawStrip` | `el.workbench`, `el.tabWorkspace` |
| `numberInput`, `colorPicker`, `calendar`, `comboBox`, `tagInput`, `pathPicker`, `pagination`, `stepper`, `accordion` | the `el` node of the same name |
| `lineChart`, `barChart`, `donutChart` | `el.lineChart`, `el.barChart`, `el.donutChart` |
| `beginCanvas` / `endCanvas`, `imageViewer` | `el.zoomCanvas`, `el.imageViewer` |
| `devtools.drawDocked` | `el.inspector` |
| custom widgets (`allocRect` + `buttonBehavior`) | `el.canvas` (hover and click state are passed to the draw function) or `el.clickable` |

## Things that behave differently

- **Columns stretch their children.** Put a button in an `el.row` if it should keep its own width.
- **Single child.** `el.card`, `el.padding`, `el.container`, `el.clickable`, `el.sizedBox`, `el.scrollView`, `el.dialog` and `el.popover` lay out only their first child. Wrap several in `el.column` or `el.row`.
- **Callbacks run while the tree is painted.** The tree still points at the data it was built from, so do not free or reallocate that data inside a callback. Record what to do and apply it at the top of the next `build` (see `examples/studio`).
- **Lifetimes.** Strings must stay valid until the frame ends (literals, your state, or `cx.fmt`). Item lists, menus, tree nodes and chart series passed as temporaries are copied for you; `dataGrid` columns and all component state must live in your state.
- **Keys.** Automatic keys follow a node's path in the tree. Give an explicit `key` to stateful nodes that appear conditionally or move within a list.
- **Filling components.** `el.dataGrid`, `el.treeView`, `el.codeEditor` and zoom canvases without a `height` take the space offered. Inside a column wrap them in `el.expanded`.

## Known limits

- Hosted controls (those that share the internal drawing routines, such as `el.select` or `el.dataGrid`) are not part of the retained Tab focus ring.
- Hosted controls measure their height from the previous paint, so a first frame can show an estimate.
- `openRetainedWindow` does not pass the `WindowId` to `build`; use `ui.currentWindowId()`.

## Before removal

Removal means taking the immediate API out of the public surface, not deleting the drawing code: the retained layer runs on `app.run`, `UiContext` and `DrawList`, and hosted nodes call the widget and component routines internally.

- [ ] Give downstream apps time to migrate.
- [ ] Make the immediate functions internal and drop their re-exports from `root.zig`.
- [ ] Keep DevTools (docked inspector and pop-out window) on internal calls only.
- [ ] Decide whether `mountRetained` stays as a low-level entry point.
