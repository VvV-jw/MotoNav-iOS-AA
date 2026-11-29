import SwiftUI

struct NotificationSettingsView: View {
    let connected: Bool
    let state: NotificationLinkState
    let test: () -> Void
    let refresh: () -> Void

    var body: some View {
        Form {
            Section {
                AppPageHeader(title: "iPhone 通知", subtitle: "", systemImage: "bell.badge.fill")
            }
            .listRowBackground(Color.clear)

            Section {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.status(connected: connected))
                            .foregroundStyle(connected && state.ready ? AppPalette.success : AppPalette.text)
                            .accessibilityIdentifier("notifications.connection.status")
                        if connected && state.supported && !state.ready {
                            Text("iPhone 设置 → 蓝牙 → MotoNav → 共享系统通知")
                                .font(.footnote).foregroundStyle(AppPalette.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: connected && state.ready ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right")
                        .foregroundStyle(connected && state.ready ? AppPalette.success : AppPalette.accent)
                }
                Button(action: refresh) {
                    Label("检查连接", systemImage: "arrow.clockwise")
                }
                .disabled(!connected)
                .accessibilityIdentifier("notifications.connection.refresh")
            } header: {
                Text("连接状态")
            }

            Section {
                Button(action: test) {
                    Label("圆屏测试通知", systemImage: "bell.badge")
                }
                .disabled(!connected || !state.supported)
                .accessibilityIdentifier("notifications.preview.test")
            } header: {
                Text("消息预览")
            } footer: {
                Text("实际消息内容遵循 iPhone 的通知预览设置。")
            }

        }
        .appListSurface()
        .tint(AppPalette.accent)
    }
}
