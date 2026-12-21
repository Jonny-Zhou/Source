//
//  SearchView.swift
//  PureDesk
//
//  聚焦搜索：桌面缩小模糊压暗，Spotlight 版式（建议面板 + 结果行 + 底部搜索框）。
//  布局在安全区内（建议区不压状态栏），搜索框走 safeAreaInset 停在键盘上方；
//  退出：点空白、上滑（在顶部时）、点结果。27.0.0.1 的问题是安全区被清零
//  导致顶部贴状态栏、搜索框压底边，且滚动层盖住退出点击。
//

import SwiftUI

struct SearchView: View {
    let metrics: PDMetrics
    @EnvironmentObject private var store: DeskStore
    @State private var query = ""
    @State private var scrollAtTop = true
    @FocusState private var fieldFocused: Bool

    private var results: [DeskApp] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return Catalog.all.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var suggestions: [DeskApp] {
        Catalog.suggestionIDs.compactMap { Catalog.app($0) }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(PDDesign.searchDimming * store.searchPresence)
                .frame(width: metrics.size.width, height: metrics.size.height)
                .contentShape(.rect)
                .onTapGesture { close() }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        suggestionSection
                    } else {
                        resultRows
                    }
                    // 空白区点击退出（内容不满屏时也能点）。
                    Color.clear
                        .frame(height: 240)
                        .contentShape(.rect)
                        .onTapGesture { close() }
                }
                .padding(.horizontal, PDDesign.searchMargin)
                .padding(.top, metrics.safeAreaTop + 8)
                .padding(.bottom, 24)
                .frame(minHeight: metrics.size.height - metrics.safeAreaTop - metrics.safeAreaBottom - 90,
                       alignment: .topLeading)
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(ScrollTopTracker(atTop: $scrollAtTop))
            .safeAreaInset(edge: .bottom) {
                searchField
            }
            .frame(width: metrics.size.width, height: metrics.size.height)
            .offset(y: (1 - store.searchPresence) * -PDDesign.searchPullOffset)
            .opacity(store.searchPresence)
            .simultaneousGesture(exitSwipe)
        }
        .ignoresSafeArea(.container, edges: .all)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                fieldFocused = true
            }
        }
    }

    /// 上滑退出：内容在顶部时上滑关闭搜索（iOS Spotlight 同款）；
    /// 内容已滚动时上滑只滚动，不退出。
    private var exitSwipe: some Gesture {
        DragGesture(minimumDistance: 50)
            .onEnded { value in
                if value.translation.height < -80, scrollAtTop {
                    close()
                }
            }
    }

    private func close() {
        fieldFocused = false
        withAnimation(PDDesign.modeChange) {
            store.searchOpen = false
            store.searchPresence = 0
        }
        query = ""
    }

    // MARK: 建议

    private var suggestionSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("建议")
                .font(.system(size: PDDesign.searchHeaderFontSize, weight: .medium))
                .foregroundStyle(.white.opacity(PDDesign.searchHeaderOpacity))
                .frame(height: PDDesign.searchFirstHeaderHeight, alignment: .bottomLeading)

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 0),
                               count: PDDesign.searchPanelColumns),
                spacing: PDDesign.searchPanelRowSpacing
            ) {
                ForEach(suggestions) { app in
                    suggestionCell(app)
                }
            }
            .padding(.horizontal, PDDesign.searchPanelPadding)
            .padding(.top, PDDesign.searchPanelPadding)
            .padding(.bottom, PDDesign.searchPanelBottomPadding)
            .background(.white.opacity(PDDesign.searchPanelOpacity),
                        in: .rect(cornerRadius: metrics.iconCornerRadius + PDDesign.searchPanelPadding))

            if !store.layout.removedApps.isEmpty {
                Text("已移除的应用")
                    .font(.system(size: PDDesign.searchHeaderFontSize, weight: .medium))
                    .foregroundStyle(.white.opacity(PDDesign.searchHeaderOpacity))
                    .frame(height: PDDesign.searchHeaderHeight, alignment: .bottomLeading)
                ForEach(store.layout.removedApps, id: \.self) { appID in
                    if let app = Catalog.app(appID) {
                        resultRow(app, showAdd: true)
                    }
                }
            }
        }
    }

    private func suggestionCell(_ app: DeskApp) -> some View {
        Button {
            close()
            store.launch(app)
        } label: {
            VStack(spacing: 6) {
                AppIconImage(app: app, size: metrics.iconSize,
                             cornerRadius: metrics.iconCornerRadius)
                Text(app.name)
                    .font(.system(size: PDDesign.labelFontSize, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(height: PDDesign.searchCellLabelRoom)
            }
        }
        .buttonStyle(IconPressStyle())
    }

    // MARK: 结果

    private var resultRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            if results.isEmpty {
                Text("无结果")
                    .font(.system(size: PDDesign.searchHeaderFontSize, weight: .medium))
                    .foregroundStyle(.white.opacity(PDDesign.searchHeaderOpacity))
                    .frame(height: PDDesign.searchFirstHeaderHeight, alignment: .bottomLeading)
            } else {
                Text("应用")
                    .font(.system(size: PDDesign.searchHeaderFontSize, weight: .medium))
                    .foregroundStyle(.white.opacity(PDDesign.searchHeaderOpacity))
                    .frame(height: PDDesign.searchFirstHeaderHeight, alignment: .bottomLeading)
                ForEach(Array(results.enumerated()), id: \.element.id) { index, app in
                    resultRow(app, showAdd: store.layout.removedApps.contains(app.id),
                              isTopHit: index == 0)
                    if index < results.count - 1 {
                        Rectangle()
                            .fill(.white.opacity(PDDesign.searchSeparatorOpacity))
                            .frame(height: 0.5)
                            .padding(.leading, metrics.iconSize + PDDesign.searchRowSpacing)
                    }
                }
            }
        }
    }

    private func resultRow(_ app: DeskApp, showAdd: Bool, isTopHit: Bool = false) -> some View {
        HStack(spacing: PDDesign.searchRowSpacing) {
            AppIconImage(app: app, size: metrics.iconSize,
                         cornerRadius: metrics.iconCornerRadius)
                .background {
                    if isTopHit {
                        RoundedRectangle(cornerRadius: metrics.iconCornerRadius + PDDesign.searchTopHitHighlightOutset,
                                         style: .continuous)
                            .fill(.white.opacity(PDDesign.searchTopHitHighlightOpacity))
                            .padding(-PDDesign.searchTopHitHighlightOutset)
                    }
                }
            Text(app.name)
                .font(.system(size: PDDesign.searchRowFontSize, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            if showAdd {
                Button("添加") {
                    withAnimation(PDDesign.reflow) {
                        store.restoreApp(app.id)
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .pdGlass(isInteractive: true, isCapsule: true)
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, PDDesign.searchRowPadding)
        .contentShape(.rect)
        .onTapGesture {
            close()
            store.launch(app)
        }
    }

    // MARK: 搜索框（safeAreaInset：键盘起时停在键盘上方，收起时停在安全区底）

    private var searchField: some View {
        HStack(spacing: PDDesign.searchFieldIconSpacing) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
            TextField("", text: $query, prompt: Text("搜索")
                .foregroundColor(.white.opacity(PDDesign.searchFieldPlaceholderOpacity)))
                .font(.system(size: PDDesign.searchFieldFontSize, weight: .medium))
                .foregroundStyle(.white)
                .focused($fieldFocused)
                .submitLabel(.search)
                .onSubmit {
                    if let first = results.first {
                        close()
                        store.launch(first)
                    }
                }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: PDDesign.minimumTouchSize, height: PDDesign.minimumTouchSize)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, PDDesign.searchFieldLeadingInset)
        .padding(.trailing, query.isEmpty ? PDDesign.searchFieldLeadingInset : 0)
        .frame(height: PDDesign.searchFieldHeight)
        .pdGlass(isInteractive: true, isCapsule: true)
        .padding(.horizontal, fieldFocused ? PDDesign.searchFieldKeyboardMargin : PDDesign.searchFieldMargin)
        .padding(.bottom, 8)
        .animation(PDDesign.modeChange, value: fieldFocused)
    }
}

/// 滚动位置跟踪：iOS 18+ 用 onScrollGeometryChange；低系统默认视为在顶部
/// （上滑退出在低系统靠点空白兜底）。
struct ScrollTopTracker: ViewModifier {
    @Binding var atTop: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y <= 4
            } action: { _, isAtTop in
                atTop = isAtTop
            }
        } else {
            content
        }
    }
}
