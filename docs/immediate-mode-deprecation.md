# Immediate mode is deprecated

MoonUI is moving to the retained / declarative API (`moonui.el`, `runApp`) as its only programming model.

## Status

- The immediate-mode API is **deprecated and not recommended for new code**.
- It **still works and stays behaviorally compatible for now**. This step adds doc comments only.
- It **will be removed** in a future release. No date or version is set; removal waits for the retained layer to cover the gaps listed below.
- New widgets and features should be added to the retained layer.

Zig has no compiler warning for deprecated declarations, so nothing changes at build time. The marker is a `/// Deprecated:` doc comment, which editors show on hover and generated docs include.

## What is deprecated

| Area | Deprecated |
| --- | --- |
| Entry points | `run`, `openWindow`, `openWindowEx` |
| Frame helpers | `fmt` |
| Layout (`layout.zig`) | every flat layout function, from `space` to `keepScrollFromBottom` |
| Widgets (`widgets.zig`) | every widget, menu and dialog function, except `toast` |
| Chat (`chat.zig`) | `conversation`, `message`, `timeDivider`, `systemNotice`, `searchBox`, `Composer`, `avatarAt`, `avatarImageAt` |
| Components | the draw functions: `dataGrid`, `treeView`, `codeEditor`, `markdownView`, `commandPalette`, menu / title / tool / status bars, pickers, charts, canvas, image viewer, `layoutWorkbench`, `TabWorkspace.drawStrip` |
| DevTools | `devtools.drawDocked` |
| `UiContext` plumbing | `pushId`, `pushIdInt`, `popId`, `box`, `pushBox`, `popBox`, `availW`, `allocRect`, `placeSameLine`, `alignRight`, `canInteract`, `buttonBehavior`, `setTooltip` |

## What is not deprecated

- `runApp`, `el.*`, `Signal`, and everything else in `moonui.retained`.
- `mountRetained`: the bridge for migrating an immediate-mode app one region at a time.
- `toast`: a fire-and-forget command that also works from retained event handlers.
- `DrawList` and the renderer, themes, colors, icons, animation.
- Window control (`setTitle`, `maximize`, `setBackdrop`, ...), `wake`, `quit`.
- `moonui.os.*`, `shell`, `clipboard`, `image`, Windows notifications.
- Component state and data types (`DataGridState`, `TreeViewState`, `CodeEditorState`, `CommandRegistry`, `TextBuffer`, ...).

`el.imRegion` stays as a custom-paint hook for `DrawList` drawing. Calling deprecated widgets inside it is only a temporary bridge and will stop working at removal.

## Migrating

| Immediate | Retained |
| --- | --- |
| `ui.run(opts, &state, frame)` | `ui.runApp(opts, &state, build)` |
| `if (ui.button("Save", .{})) save(s);` | `el.button("Save", .{ .ctx = s, .on_click = onSave })` |
| `ui.text`, `heading`, `muted`, `caption`, `label` | `el.text(str, .{ .size, .weight, .muted })` |
| `ui.toggle`, `ui.checkbox` | `el.toggle`, `el.checkbox` (with `on_change`) |
| `ui.slider` | `el.slider` (draws no label or value) |
| `ui.badge`, `ui.progress`, `ui.divider`, `ui.icon` | `el.badge`, `el.progress`, `el.divider`, `el.icon` |
| `beginRow` / `endRow` | `el.row(.{}, &.{ ... })` |
| `beginGroup` / `endGroup` | `el.column(.{}, &.{ ... })` |
| `beginCard` / `endCard` | `el.card(.{}, &.{el.column(.{}, &.{ ... })})` |
| `beginMain` / `beginScroll` | `el.scrollView(.{}, &.{el.column(.{}, &.{ ... })})` |
| `space`, `alignRight` | `gap`, `el.sizedBox`, `el.spacer` |
| `ui.fmt` | `cx.fmt` |

`el.card`, `el.padding`, `el.container`, `el.sizedBox` and `el.scrollView` lay out only their first child. Wrap several children in `el.column` or `el.row`.

## Gaps to close before removal

These have no complete retained replacement yet. Keep using the immediate API for them.

- [ ] Text input: `textField`, `textArea`. A `text_field` node kind exists, but it has no `el` constructor and is not painted.
- [ ] Keyboard events: `RetainedTree.dispatchKey` is never called by the frame loop, and `el` constructors cannot set `on_key`.
- [ ] Selection controls: `radio`, `radioGroup`, `segmented`, `tabs`, `select`.
- [ ] Buttons and display: `iconButton`, `link`, `kbd`, `avatar`, `spinner`, `progressIndeterminate`, `sparkline`, `stat`, `qrCode`, `dividerText`, integer slider, image node.
- [ ] Overlays: menus, dialogs, tooltips.
- [ ] Layout: grid, sidebar and navigation items, centered max-width page, programmatic scrolling (`scrollToBottom`, `keepScrollFromBottom`).
- [ ] Chat components.
- [ ] Enterprise components (`moonui.components.*`) and the docked inspector.
- [ ] Secondary windows: a retained counterpart to `openWindow`.
- [ ] Custom widgets: a supported way to write one without `UiContext` layout plumbing.
- [ ] Move `examples/gallery`, `examples/chat`, `examples/studio` and the `minimal`, `workbench`, `dashboard`, `utility` scaffold templates to the retained API.

## Removal notes

The retained layer currently runs on top of the immediate core: `runApp` calls `app.run`, and nodes paint through `UiContext` and `DrawList`. Components and DevTools also call widget functions internally. Removal therefore means taking the immediate API out of the public surface and moving internal users first, not deleting `ui.zig`.
