import SwiftUI

struct ContentView: View {
    @State private var status: String = "点下面按钮，一键整理 ZC 桌面"
    @State private var busy = false
    @State private var done = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: 72))
                .foregroundStyle(.blue)
            Text("桌面整理")
                .font(.largeTitle.bold())
            VStack(alignment: .leading, spacing: 8) {
                Label("iOS 应用排在前面，按名称排序", systemImage: "iphone")
                Label("安卓应用跟在后面，按名称排序", systemImage: "apps.iphone")
                Label("Dock 不动，文件夹不动", systemImage: "dock.rectangle")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            Spacer()
            Text(status)
                .font(.footnote)
                .foregroundStyle(done ? .green : .secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button {
                organize()
            } label: {
                HStack {
                    if busy { ProgressView().tint(.white) }
                    Text(busy ? "整理中…" : "一键整理桌面")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(busy ? Color.gray : Color.blue)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .disabled(busy)
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
    }

    private func organize() {
        busy = true
        done = false
        status = "正在发送整理请求…"
        Task {
            let result = await OrganizeChannel.request()
            await MainActor.run {
                busy = false
                switch result {
                case .success(let message):
                    done = true
                    status = message
                case .failure(let message):
                    status = message
                }
            }
        }
    }
}
