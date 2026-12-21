//
//  Pager.swift
//  PureDesk
//
//  场景化分页：桌面按窗口服务器的场景层组织（壁纸场景、分页场景、Dock 场景、
//  文件夹场景、搜索场景分层，焦点场景激活时其余场景盖焦点填充层）。
//  分页不用 TabView：自有偏移分页器，轴向锁定区分横滑翻页与下拉搜索，
//  图标拾起后分页器让路——27.0.0.1 图标拖不动、编辑卡住的根源即 TabView
//  分页手势与图标长按拖动的冲突。
//

import SwiftUI
import UIKit

/// 分页状态：拖动偏移 + 轴向锁定。页面吸附走 iOS 分页同款弹簧。
@MainActor
final class PagerState: ObservableObject {
    @Published var dragOffset: Double = 0
    private(set) var axis: Axis?
    private var startPage = 0

    enum Axis { case horizontal, vertical }

    /// 横滑处理：返回 true 表示本次拖动归分页（或已锁定横向）。
    /// 拾起图标后分页器停手（偏移归零），边缘翻页由拖动引擎驱动页码。
    func handleChanged(translation: CGSize, pageWidth: Double,
                       page: Int, pageCount: Int, iconLifted: Bool) -> Axis? {
        if axis == nil {
            let dx = abs(translation.width), dy = abs(translation.height)
            guard max(dx, dy) > 12 else { return nil }
            axis = dx > dy ? .horizontal : .vertical
            startPage = page
        }
        guard axis == .horizontal else { return axis }
        if iconLifted {
            if dragOffset != 0 { dragOffset = 0 }
            return axis
        }
        var offset = translation.width
        let atFirst = startPage <= 0 && offset > 0
        let atLast = startPage >= pageCount - 1 && offset < 0
        if atFirst || atLast { offset *= PDDesign.pageRubberBand }
        dragOffset = offset
        return axis
    }

    /// 横滑结束：按位移与预测落点吸附到目标页，返回目标页。
    func handleEnded(translation: CGSize, predicted: CGSize,
                     pageWidth: Double, pageCount: Int) -> Int? {
        defer { axis = nil; dragOffset = 0 }
        guard axis == .horizontal else { return nil }
        var target = startPage
        if translation.width < -pageWidth * 0.22 || predicted.width < -pageWidth * 0.45 {
            target += 1
        } else if translation.width > pageWidth * 0.22 || predicted.width > pageWidth * 0.45 {
            target -= 1
        }
        return min(max(target, 0), max(pageCount - 1, 0))
    }

    func reset() {
        axis = nil
        dragOffset = 0
    }
}

// MARK: - 状态栏真隐藏桥

/// 编辑模式真隐藏状态栏：子 VC 声明 prefersStatusBarHidden 并触发
/// 状态栏外观更新链（SwiftUI 的 statusBarHidden 在容器客体里不一定生效，
/// 这里双路并行；宿主仍不隐藏时胶囊位置按可见状态下移避让）。
struct StatusBarBridge: UIViewControllerRepresentable {
    var hidden: Bool

    func makeUIViewController(context: Context) -> BridgeViewController {
        let vc = BridgeViewController()
        vc.view.isUserInteractionEnabled = false
        vc.view.backgroundColor = .clear
        return vc
    }

    func updateUIViewController(_ vc: BridgeViewController, context: Context) {
        guard vc.hidden != hidden else { return }
        vc.hidden = hidden
        vc.setNeedsStatusBarAppearanceUpdate()
        vc.parent?.setNeedsStatusBarAppearanceUpdate()
        vc.view.window?.rootViewController?.setNeedsStatusBarAppearanceUpdate()
    }

    final class BridgeViewController: UIViewController {
        var hidden = false
        override var prefersStatusBarHidden: Bool { hidden }
        override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    }
}
