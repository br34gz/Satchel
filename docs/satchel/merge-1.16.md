# Merging OpenMinis 1.16 into Satchel

Branch `merge-1.16` is `satchel` with upstream `main` (OpenMinis 1.16, 12 Dec
2026) merged in. The merge was resolved without a compiler, so it needs a build
on a Mac before it replaces `satchel`.

## How conflicts were settled

73 files conflicted, 52 of them Swift (101 places).

- Where Satchel's only change was the scripted style pass (corner radii, small
  text, animation timings), upstream's code was taken and the pass run again.
- Where the two sides changed neighbouring lines, both changes were kept.
- Text files: upstream's were taken, then `scripts/satchel_wording.py` and the
  app-name replacement were run again. Run that script after every merge.
- Project file: Satchel's bundle ids and version were kept.
- The Linux engine moves to upstream's commit `8a61cd5`. The Live JIT patch in
  `deps/build_ish.sh` still applies to it. The recorded speed-up code must be
  recorded again for this engine (`deps/aot/tools/record_ci.sh`).

## Judgement calls to check when building

Each of these may need a small fix once the compiler has its say. Keep
Satchel's interface and upstream's behaviour.

| File | What was done |
| --- | --- |
| `Views/ContentView/ContentView+FAB.swift` | Satchel's whole file kept (its bottom bar). Plain `homeSearchToolbarButton`, `homeNewChatToolbarButton` and `homeSearchRow` were added because upstream's toolbar and list now ask for them. Other upstream members of this file are gone; add a stub if something refers to one. |
| `Views/Settings/AppearanceSettingsView.swift` | Upstream's whole file taken, then Satchel's pieces put back on top: the `page` split into Appearance and Chat, the serif switch, alternate app icons hidden, the automatic-filing switch hidden. |
| `Views/ContentView/Sidebar/FolderPickerSheet.swift` | Upstream's whole file taken, the automatic-filing switch hidden behind `SatchelUI.showsProjectAutoFilingControls`, heading renamed to Projects. |
| `Agent/MessageList/ToolFoldPlanner.swift` | Satchel's live folding kept, joined to upstream's `closeCut()` and its new `.cancelled` case. Check the `switch` is still exhaustive and folding behaves. |
| `Views/Chat/AssistantBlockView.swift` | Satchel's text block kept. Upstream added a `fullReplyBlocks:` argument to `SelectableMarkdownView` for "Copy Full Reply"; pass it if the compiler asks or the menu item is missing. |
| `Views/Chat/WebPreviewSheet.swift` | Upstream's menu taken (adds Floating Window), Satchel's "Open in Browser" kept above it. |
| `Agent/BrowserUse/BrowserSheetView.swift` | Upstream's toolbar taken. Satchel's `onMenu` / `onSettings` properties remain but the old sheet no longer uses them. |
| `Agent/BrowserUse/BrowserTabPool.swift` | Satchel's action gate runs first, then upstream's activity tracking. |
| `Agent/Chat/UserAskCenter.swift` | Satchel's in-app notice kept, using upstream's `KeepAlive.userIsAway(fromSession:)`. |
| `Agent/Chat/AIChatViewModel+TitleGeneration.swift` | Upstream's new return shape, still guarded by `SatchelUI.showsProjectAutoFilingControls`. |
| `Views/ContentView/Sidebar/SessionRow.swift` | Satchel's row sizes joined with upstream's read and unread styling. |
| `MinisApp.swift` | Upstream's start-up code taken. Satchel had set automatic filing off by default; the guard above still keeps it off. |
| `Views/ContentView/ContentView+SidebarToolbar.swift` | Satchel's removal of the old settings button kept. |
| Model list caches, user agent, default name | Upstream's new helpers (`AppDirectories`, `DeviceInfo`, `SoulDiag`) with Satchel's names. |

## New from upstream, not yet fitted to Satchel's look

- Settings > Network (Tailscale, routing, proxies): present as upstream built it.
- Floating windows, the Unread section in the chat list, the built-in manual.
- Upstream's reworked sidebar pieces sit beside Satchel's drawer. If a control
  appears twice, Satchel's wins.

## Added on this branch after the merge

- `Views/ContentView/Satchel/SatchelDownloads.swift`: a download with no chat behind it goes to a shared Downloads workspace instead of being refused (`BrowserUseManager`'s download delegate). The browser menu has a Downloads row that lists them.
