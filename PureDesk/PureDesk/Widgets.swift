import SwiftUI
import UIKit

// 小组件（2×2 / 4×2）：系统材质/玻璃底，内容用系统字体与符号。
struct WidgetView: View {
    var item: DeskItem
    var width: CGFloat
    var height: CGFloat
    var body: some View {
        let kind = WidgetKind(rawValue: item.widgetKind ?? "clock") ?? .clock
        ZStack {
            switch kind {
            case .clock: ClockWidget()
            case .calendar: CalendarWidget()
            case .weather: WeatherWidget()
            case .battery: BatteryWidget()
            case .photos: PhotosWidget()
            case .notes: NotesWidget()
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .systemGlass(cornerRadius: 22)
    }
}

struct ClockWidget: View {
    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { ctx in
            VStack(spacing: 4) {
                Text(Self.timeText(ctx.date)).font(.system(size: 34, weight: .semibold, design: .rounded))
                Text(Self.dateText(ctx.date)).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    static func timeText(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "HH:mm"
        return f.string(from: d)
    }
    static func dateText(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "M月d日 EEEE"
        return f.string(from: d)
    }
}

struct CalendarWidget: View {
    var body: some View {
        VStack(spacing: 2) {
            Text(Self.weekdayText()).font(.subheadline.weight(.semibold)).foregroundStyle(.red)
            Text("\(Calendar.current.component(.day, from: Date()))").font(.system(size: 40, weight: .light))
            Text("今天没有日程").font(.caption).foregroundStyle(.secondary)
        }
    }
    static func weekdayText() -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "EEEE"
        return f.string(from: Date())
    }
}

struct WeatherWidget: View {
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("上海").font(.headline)
                Text("23°").font(.system(size: 36, weight: .light))
                Text("晴 · 最高 26° 最低 19°").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "sun.max.fill").font(.system(size: 40)).foregroundStyle(.yellow)
        }
        .padding(.horizontal, 18)
    }
}

struct BatteryWidget: View {
    var body: some View {
        let level = UIDevice.current.batteryLevel
        let pct = level < 0 ? 100 : Int(level * 100)
        VStack(spacing: 6) {
            Image(systemName: "iphone").font(.title2)
            Text("\(pct)%").font(.title.weight(.semibold))
            ProgressView(value: Double(pct), total: 100).tint(.green).padding(.horizontal, 16)
        }
        .onAppear { UIDevice.current.isBatteryMonitoringEnabled = true }
    }
}

struct PhotosWidget: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.orange, .pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack {
                Spacer()
                HStack {
                    Text("回忆").font(.headline).foregroundStyle(.white)
                    Spacer()
                }.padding(14)
            }
        }
    }
}

struct NotesWidget: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("备忘录").font(.headline)
            Text("PureDesk 第一版：纯桌面，全系统组件。").font(.subheadline).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// 添加小组件（系统 Sheet + 系统列表）
struct AddWidgetSheet: View {
    @EnvironmentObject var store: DeskStore
    @Environment(\.dismiss) var dismiss
    var page: Int
    var body: some View {
        NavigationStack {
            List {
                ForEach(WidgetKind.allCases, id: \.rawValue) { kind in
                    Section(kind.title) {
                        Button {
                            store.addWidget(kind: kind, size: "2x2", page: page); dismiss()
                        } label: {
                            Label("小号 2×2", systemImage: kind.symbol)
                        }
                        Button {
                            store.addWidget(kind: kind, size: "4x2", page: page); dismiss()
                        } label: {
                            Label("中号 4×2", systemImage: kind.symbol)
                        }
                    }
                }
            }
            .navigationTitle("添加小组件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}
