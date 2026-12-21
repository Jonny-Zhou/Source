//
//  WallpaperPickerView.swift
//  PureDesk
//
//  编辑壁纸：iOS 27 内置风格全屏预览，浅色深色随系统自动切换。
//

import SwiftUI

struct WallpaperPickerView: View {
    @EnvironmentObject private var store: DeskStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var selected: WallpaperStyle = .aurora

    var body: some View {
        ZStack {
            LinearGradient(colors: selected.colors(dark: colorScheme == .dark),
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            RadialGradient(colors: [.white.opacity(colorScheme == .dark ? 0.10 : 0.28), .clear],
                           center: UnitPoint(x: 0.72, y: 0.16),
                           startRadius: 10, endRadius: 400)
                .ignoresSafeArea()

            VStack {
                HStack {
                    Button("取消") { dismiss() }
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .pdGlass(isInteractive: true, isCapsule: true)
                        .buttonStyle(.plain)
                    Spacer()
                    Button("完成") {
                        store.wallpaper = selected
                        dismiss()
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .pdGlass(isInteractive: true, isCapsule: true)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)

                Spacer()

                Text(selected.title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.3), radius: 4)
                    .padding(.bottom, 16)

                HStack(spacing: 14) {
                    ForEach(WallpaperStyle.allCases, id: \.self) { style in
                        Button {
                            withAnimation(PDDesign.modeChange) { selected = style }
                        } label: {
                            LinearGradient(colors: style.colors(dark: colorScheme == .dark),
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                                .frame(width: 62, height: 110)
                                .clipShape(.rect(cornerRadius: 14))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(.white, lineWidth: selected == style ? 2.5 : 0)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(style.title)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .pdGlass(cornerRadius: 28)
                .padding(.bottom, 24)
            }
        }
        .onAppear { selected = store.wallpaper }
    }
}
