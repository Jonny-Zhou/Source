//
//  Glass.swift
//  PureDesk
//
//  主屏幕玻璃：iOS 26+ 用系统 Liquid Glass（Dock 与胶囊 clear、按钮 regular、
//  文件夹 UIKit UIGlassEffect clear，与 SpringBoard 同款）；低系统回退为
//  深色填充 + 光边（玻璃在黑壁纸上的样子）。
//

import SwiftUI
import UIKit

enum PDGlassStyle {
    case regular
    case dock
}

struct PDGlass: ViewModifier {
    let cornerRadius: Double
    var isInteractive = false
    var style = PDGlassStyle.regular
    var isCapsule = false

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if isCapsule {
                content.glassEffect(glass, in: Capsule())
            } else {
                content.glassEffect(glass, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        } else {
            content.background {
                shapeView
                    .fill(PDDesign.fallbackGlassFill)
                    .overlay { shapeView.strokeBorder(PDDesign.fallbackGlassRim, lineWidth: 1) }
            }
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        style == .dock ? clearGlass : (isInteractive ? .regular.interactive() : .regular)
    }

    @available(iOS 26.0, *)
    private var clearGlass: Glass {
        let glass: Glass = colorScheme == .dark ? .clear : .clear.tint(PDDesign.lightModeClearGlassTint)
        return isInteractive ? glass.interactive() : glass
    }

    private var shapeView: AnyShape {
        isCapsule
            ? AnyShape(Capsule())
            : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    func pdGlass(cornerRadius: Double = 0, isInteractive: Bool = false,
                 style: PDGlassStyle = .regular, isCapsule: Bool = false) -> some View {
        modifier(PDGlass(cornerRadius: cornerRadius, isInteractive: isInteractive,
                         style: style, isCapsule: isCapsule))
    }
}

/// 文件夹玻璃：iOS 26+ 用 UIKit 的 UIGlassEffect（与 SpringBoard 一致，
/// 抖动时随图标整体倾斜）；低系统用 ultraThinMaterial + 光边。
struct PDFolderGlass: ViewModifier {
    let cornerRadius: Double
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.background {
                PDFolderGlassView(cornerRadius: cornerRadius, isDark: colorScheme == .dark)
            }
        } else {
            content
                .background(.ultraThinMaterial, in: .rect(cornerRadius: cornerRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(PDDesign.folderGlassRim, lineWidth: PDDesign.folderGlassRimWidth)
                }
        }
    }
}

@available(iOS 26.0, *)
private struct PDFolderGlassView: UIViewRepresentable, Animatable {
    var cornerRadius: Double
    let isDark: Bool

    var animatableData: Double {
        get { cornerRadius }
        set { cornerRadius = newValue }
    }

    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: UIGlassEffect(style: .clear))
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {
        view.cornerConfiguration = .corners(radius: .fixed(cornerRadius))
        view.overrideUserInterfaceStyle = isDark ? .dark : .light
    }
}

extension View {
    func pdFolderGlass(cornerRadius: Double) -> some View {
        modifier(PDFolderGlass(cornerRadius: cornerRadius))
    }
}

/// 图标边缘内侧的光边（iOS 26 起每个主屏幕图标都有）。
struct PDIconRim: ViewModifier {
    let cornerRadius: Double
    func body(content: Content) -> some View {
        content.overlay {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(PDDesign.iconRimOpacity), lineWidth: PDDesign.iconRimWidth)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(PDDesign.iconRimOpacity), lineWidth: PDDesign.iconRimWidth / 2)
            }
            .blendMode(.plusLighter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

extension View {
    func pdIconRim(cornerRadius: Double) -> some View {
        modifier(PDIconRim(cornerRadius: cornerRadius))
    }
}
