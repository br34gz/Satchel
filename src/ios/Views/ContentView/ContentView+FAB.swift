//
//  ContentView+FAB.swift
//  Minis - home screen (session list, navigation, settings entry)
//
//  ContentView, floating buttons: the draggable new-chat and search FABs and
//  the search bar they expand into (Liquid Glass on iOS 26+). Their drag /
//  focus state and glass namespace are stored in ContentView.swift.
//
//  Map of the ContentView files: ContentView/ContentView.swift.
//

import SwiftUI

extension ContentView {
    // MARK: - FAB Row (New Chat + Search)



    /// Brand fill for the new-chat FAB. On iOS 26 this becomes the glass TINT
    /// rather than an opaque fill, so the button keeps its colour identity while
    /// the system material supplies the depth. Below 26 it stays the flat fill
    /// it has always been.
    private static let newChatBrandColor = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 80/255, green: 76/255, blue: 66/255, alpha: 1)
        : UIColor(red: 183/255, green: 175/255, blue: 150/255, alpha: 1) })

    /// Glass TINT for the new-chat FAB — deliberately NOT `newChatBrandColor`.
    ///
    /// Tinting with the raw brand colour at full strength produced an opaque
    /// disc with no refraction at all (measured on device: ring pixel std 1.1
    /// against ~20 for untinted glass), which is what read as "not glass".
    /// Simply lowering that colour's alpha fixed light mode but vanished in
    /// dark: the dark brand value (80/76/66) sits so close to the near-black
    /// page that 0.15–0.25 alpha yielded a warmth (R−B) of only 1.6–3.1,
    /// indistinguishable from the untinted button.
    ///
    /// So the dark variant is lifted and warmed rather than just faded. At
    /// alpha 0.30 the measured result is better than the old opaque version on
    /// BOTH axes in dark mode — warmth 22.6 vs 14.0 (more brand identity) with
    /// ring std 9.3 vs 1.1 (real show-through) — and light mode keeps a warm
    /// cast (warmth 9.9) while staying visibly translucent.
    /// `Glass.tint` honours the colour's alpha, so the strength is baked in here.
    private static let newChatGlassTint = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 196/255, green: 176/255, blue: 120/255, alpha: 0.30)
        : UIColor(red: 183/255, green: 175/255, blue: 150/255, alpha: 0.30) })

    /// Clear/dismiss control inside the expanded search capsule.
    ///
    /// A bare glyph with NO background of its own, which is what system search
    /// fields do. The alternatives were compared on device: `.buttonStyle(.glass)`
    /// and a small `glassEffect` circle both put a second glass surface INSIDE
    /// the already-glass capsule, and glass-on-glass read as a raised, competing
    /// control — noticeably so in dark mode — for what is only a small clear
    /// action. Letting the capsule stay the single glass surface keeps the row
    /// coherent with the FABs beside it.
    ///
    /// `xmark` rather than the old `xmark.circle.fill`: the filled circle was
    /// itself a solid background, the very thing that clashed with the glass.
    /// Sub-26 keeps the original filled-circle look, where there is no glass for
    /// it to fight with.
    @ViewBuilder
    private var searchClearButton: some View {
        if #available(iOS 26.0, *) {
            Button { dismissSearch() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    // [T-ios-search-bar-glass-hit-hole] The frame alone was not
                    // a tap target: with `.buttonStyle(.plain)` and no fill,
                    // hit-testing follows the DRAWN GLYPH, so only the ~13pt
                    // strokes of the "xmark" were live and the rest of this box
                    // was a hole. Height goes to 44 (Apple's minimum) and
                    // `contentShape` makes the whole box tappable; the glyph is
                    // unchanged, so this is hit area only, no visual change.
                    // The bar is 56pt tall, so 44 fits without growing it.
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Button { dismissSearch() } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// Glyph colour for the new-chat FAB.
    ///
    /// Was hardcoded `.white`, which worked when the button was an opaque
    /// mid-tone brand disc. Once the fill became 0.30-alpha glass the light-mode
    /// surface turned pale and a white glyph nearly vanished into it.
    ///
    /// Note this can't simply be `Color(UIColor.label)` like the search FAB uses:
    /// that FAB is glass on 26+ AND `secondarySystemBackground` below it, both
    /// light-ish surfaces, so `label` is right in every case. The new-chat FAB's
    /// sub-26 fallback is still the OPAQUE brand colour (183/175/150 light,
    /// 80/76/66 dark) — mid-tone in light mode, where `label` (near-black) has
    /// less contrast than the white that shipped there for years. So the choice
    /// is made per rendering path: adaptive on glass, unchanged white on the
    /// opaque fallback.
    private static var newChatIconColor: Color {
        if #available(iOS 26.0, *) {
            // Translucent glass: follow the interface style. Not pure black in
            // light mode — the brand surface is warm, so a slightly softened
            // near-black sits better on it than #000 while still reading clearly.
            return Color(UIColor { $0.userInterfaceStyle == .dark
                ? UIColor.white
                : UIColor(white: 0.13, alpha: 1) })
        } else {
            // Opaque brand disc, as before.
            return .white
        }
    }

    /// Circular FAB surface wrapping its `icon`.
    ///
    /// The icon has to be passed IN rather than `.overlay`-ed on afterwards:
    /// `.glassEffect` draws the material over the view it modifies, so an
    /// overlay applied to the surface ends up UNDER the glass and disappears
    /// (verified on device — the tinted disc rendered with no glyph, pixel
    /// variance ~1.2 across its centre). Putting the icon inside means the glass
    /// is the background and the glyph rides on top of it.
    ///
    /// iOS 26+: `.glassEffect(.regular[.tint], in: .circle)`. The old manual
    /// `.shadow` is dropped on that path on purpose — Liquid Glass renders its
    /// own shadow/edge, and stacking the hand-rolled one on top reads as a dark
    /// halo rather than depth. Sub-26 keeps the original opaque circle AND its
    /// shadow, unchanged.
    ///
    /// Unlike `FolderSurface`, live glass is safe here: the FAB floats in a
    /// `safeAreaInset` over a stable backdrop and never scrolls past
    /// heterogeneous content, so the flicker that forced that type onto a
    /// sampled constant does not apply.
    @ViewBuilder
    /// [T-ios-crash-objectdestroy-fab-uaf] `static`, deliberately.
    ///
    /// This is a pure function of its parameters — it reads no instance state.
    /// But as an INSTANCE method, calling it from inside `DraggableFAB`'s
    /// stored `label` closure captured `self`, which drags an entire
    /// ContentView struct copy into that closure's heap context. When SwiftUI
    /// tears the graph down it releases the closure, destroying the stale copy
    /// field by field — and its `@State` boxes are already gone. That is the
    /// `objectdestroy.90Tm` crash (owner: ContentView), still arriving on
    /// 1.14(21) after `e3579b381` fixed only the `onTap` half.
    ///
    /// Making it static removes the last `self` capture from `label`: every
    /// other reference in there is `Self.`-qualified, a singleton, or the
    /// `fabActions` channel, and `Namespace.ID` is a value type that copies.
    ///
    /// Keep it static. Adding an instance reference here silently reintroduces
    /// the capture and the crash.
    private static func fabCircleSurface<Icon: View>(
        tint: Color?,
        fallbackFill: Color,
        fallbackShadowOpacity: Double,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        if #available(iOS 26.0, *) {
            icon()
                .frame(width: 56, height: 56)
                .glassEffect(
                    tint.map { Glass.regular.tint($0) } ?? Glass.regular,
                    in: .circle
                )
                // [T-fab-glass-contextmenu-regression] Without this the long-press
                // menu on the new-chat FAB stops opening.
                //
                // The pre-glass label was `Circle().fill(...)`, a filled shape,
                // so its hit-test region was the whole 56x56 disc and
                // `.contextMenu` (attached to that same view) picked up a
                // long-press anywhere on the button. The glass version's content
                // is a bare `Image` — `.frame` only reserves space, and
                // `.glassEffect` draws a material without contributing a
                // hit-testable shape — so the only interactive pixels left were
                // the glyph's own strokes. A long press on the surrounding
                // (visually filled) area hit nothing and no menu appeared.
                //
                // Tapping still worked, which is what made this look like a
                // gesture-priority fight with glassEffect rather than a hit-test
                // hole: DraggableFAB re-applies `.frame` and `.onTapGesture` at
                // ITS level, one layer out, so taps were being caught there.
                // `.contextMenu` is the only one of the three attached inside.
                //
                // Restoring an explicit circular content shape gives the glass
                // surface the same hit region the filled Circle had. Applied
                // AFTER glassEffect so it covers the rendered disc.
                .contentShape(.circle)
                // …and the same shape again for the context-menu PREVIEW.
                // `.contentShape(_:)` only sets the INTERACTION region; the
                // lifted platter resolves its shape separately and otherwise
                // falls back to the view's rectangular bounds, which is what
                // showed a grey rounded-rect slab peeking out from under the
                // circular button on long press. `ChatMessageRow` already
                // declares the two shapes separately for the same reason.
                .contentShape(.contextMenuPreview, Circle())
        } else {
            Circle()
                .fill(fallbackFill)
                .overlay { icon() }
                .shadow(color: .black.opacity(fallbackShadowOpacity), radius: 8, x: 0, y: 4)
        }
    }

    @ViewBuilder
    var fabRow: some View {
        // [T-fab-glass-contextmenu-regression] NO GlassEffectContainer here.
        //
        // The row was briefly wrapped in `GlassEffectContainer(spacing: 10)` so the
        // search FAB and the expanded search bar (which share a `glassEffectID`)
        // would morph into one another like the system Dock. That container is what
        // broke the new-chat FAB's long-press "New Chat with Group" menu.
        //
        // Verified on device by A/B-ing the view tree with the debug inspector, same
        // screen both times, looking for views owning a `UIContextMenuInteraction`:
        //   with the container:  [WKContentView, UpdateCoalescingCollectionView]
        //   without it:          [WKContentView, HostingView, UpdateCoalescingCollectionView]
        // The `HostingView` that hosts this row only gets its context-menu
        // interaction when the container is absent — inside it, SwiftUI never
        // materialises one, so no long press can ever raise the menu no matter how
        // the hit region is shaped. (That is why the earlier `.contentShape(.circle)`
        // fix did not help: it widened a hit region for an interaction that was
        // never created.)
        //
        // Dropping the container costs only the FAB→search-bar morph animation,
        // which falls back to the scale+opacity transition the row already declares.
        // The glass MATERIAL is unaffected — `.glassEffect` does not require a
        // container, and the FABs still render as glass (verified by screenshot).
        fabRowContent
    }

    // [Satchel menu] One fixed bar along the bottom of the home list:
    // settings, a wide search field, new chat. Replaces the two draggable
    // floating buttons (their drag state stays declared but unused). Every
    // control talks to the home screen through `fabActions` only, for the
    // reason given on `fabCircleSurface`.

    /// Satchel's accent on glass. The alpha is the tint strength.
    private static let satchelNewChatTint = Color.accentColor.opacity(0.55)

    /// A 48pt round bar button: Liquid Glass on iOS 26, a flat disc before it.
    @ViewBuilder
    private static func satchelBarCircle<Icon: View>(
        tint: Color?,
        fallbackFill: Color,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        if #available(iOS 26.0, *) {
            icon()
                .frame(width: 48, height: 48)
                .glassEffect(tint.map { Glass.regular.tint($0) } ?? Glass.regular, in: .circle)
                .contentShape(.circle)
                .contentShape(.contextMenuPreview, Circle())
        } else {
            Circle()
                .fill(fallbackFill)
                .frame(width: 48, height: 48)
                .overlay { icon() }
                .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 2)
                .contentShape(Circle())
        }
    }

    @ViewBuilder
    private var fabRowContent: some View {
        HStack(spacing: 10) {
            if !showSearchBar {
                Button { [fabActions] in
                    fabActions.send(.openSettings)
                } label: {
                    Self.satchelBarCircle(tint: nil, fallbackFill: Color(UIColor.secondarySystemBackground)) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(Color(UIColor.label))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Settings"))
            }

            if showSearchBar {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Search chats...", text: $searchText)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .focused($searchFocused)
                        .onChange(of: searchText) { _ in scheduleSearch() }
                    searchClearButton
                }
                .padding(.leading, 16)
                .padding(.trailing, 6)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .modifier(SearchBarSurface())
                .contentShape(.capsule)
                .onAppear { searchFocused = true }
            } else {
                Button { [fabActions] in
                    fabActions.send(.openSearch)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                        Text("Search")
                            .font(.system(size: 16))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color(UIColor.secondaryLabel))
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .modifier(SearchBarSurface())
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Search chats"))
            }

            Button { [fabActions] in
                fabActions.send(.newChat)
            } label: {
                Self.satchelBarCircle(tint: Self.satchelNewChatTint, fallbackFill: Color.accentColor) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Color.white)
                }
                .contextMenu {
                    Button { [fabActions] in
                        fabActions.send(.newIncognitoChat)
                    } label: {
                        Label("New Incognito Chat", systemImage: "eye.slash")
                    }
                    let groups = Array(ProviderConfigStore.shared.config.modelGroups.prefix(10))
                    if !groups.isEmpty {
                        Section(AppLocalized("New Chat with Group")) {
                            ForEach(groups) { group in
                                Button { [fabActions] in
                                    fabActions.send(.newChatInGroup(group.id))
                                } label: {
                                    Label(group.name, systemImage: "square.stack.3d.up")
                                }
                            }
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("New chat"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

// [Satchel] Upstream 1.16 moved its floating buttons into toolbar items for the
// layouts that have a vertical bar. Satchel keeps its own bottom bar, so these
// are the plain forms of what those layouts ask for.
extension ContentView {
    /// Search, as a toolbar item. Hidden while searching or with nothing to search.
    @ViewBuilder
    var homeSearchToolbarButton: some View {
        if !sessions.isEmpty && !showSearchBar {
            Button { [fabActions] in
                fabActions.send(.openSearch)
            } label: {
                Label("Search chats...", systemImage: "magnifyingglass")
            }
        }
    }

    /// New chat, as a toolbar item.
    @ViewBuilder
    var homeNewChatToolbarButton: some View {
        Button { [fabActions] in
            fabActions.send(.newChat)
        } label: {
            Label("New Chat", systemImage: "square.and.pencil")
        }
    }

    /// The search bar at the foot of the list in upstream's vertical-bar
    /// layout. Satchel's bottom bar already holds the search field.
    @ViewBuilder
    var homeSearchRow: some View {
        EmptyView()
    }
}
