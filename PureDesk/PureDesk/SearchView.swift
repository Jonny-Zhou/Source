//
//  SearchView.swift
//  PureDesk
//
//  聚焦搜索：桌面缩小模糊压暗，Spotlight 版式（建议面板 + 结果行 + 底部搜索框）。
//

import SwiftUI

struct SearchView: View {
    let metrics: PDMetrics
    @EnvironmentObject private var store: DeskStore
    @State private var query = ""
    @FocusState private var fieldFocused: Bool

    private var results: [DeskApp] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return Catalog.all.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(PDDesign.searchDimming * store.searchPresence)
                .frame(width: metrics.size.width, height: metrics.size.height)
                .contentShape(.rect)
                .onTapGesture { close() }
                .gesture(
                    DragGesture(minimumDistance: 30)
                        .onEnded { value in
                            if value.translation.height < -40 { close() }
                        })

            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if query.trimmingCharacters(in: .whitespaces).isEmpty {
                            suggestions
                        } else {
                            resultRows
                        }
                    }
                    .padding(.horizontal, PDDesign.searchMargin)
                    .padding(.top, metrics.safeAreaTop + 8)
                    .padding(.bottom, 90)
                }
                .scrollDismissesKeyboard(.interactively)

                searchField
            }
            .frame(width: metrics.size.width, height: metrics.size.height)
            .offset(y: (1 - store.searchPresence) * -PDDesign.searchPullOffset)
            .opacity(store.searchPresence)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                fieldFocused = true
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

    private var suggestions: some View {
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
                ForEach(Catalog.all) { app in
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

    // MARK: 搜索框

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
        .padding(.bottom, PDDesign.searchFieldBottomGap + metrics.safeAreaBottom)
        .animation(PDDesign.modeChange, value: fieldFocused)
    }
}
