import SwiftUI

/// 版本：跟随 App 版本（见 Config.swift，iOS v0.7 新增）
///
/// 地图与天气服务配置页：Key 只保存在这台手机上。
/// 缺少地图所需 Key 时自动提示；和风天气可选，保存后即可使用。
struct KeySetupView: View {
    var embedded = false
    @ObservedObject private var settings = Settings.shared
    @Environment(\.dismiss) private var dismiss
    @State private var amapIn = Settings.shared.amapKey
    @State private var copied = false

    private var bundleID: String { Bundle.main.bundleIdentifier ?? "" }

    var body: some View {
        Group {
            if embedded { setupContents }
            else { AppNavigationContainer { setupContents } }
        }
        .appScreen()
    }

    private var setupContents: some View {
        Form {
            Section {
                AppPageHeader(title: "地图与天气", subtitle: "", systemImage: "map.fill")
            }
            .listRowBackground(Color.clear)

            Section {
                HStack {
                    Label("高德地图", systemImage: "map")
                    Spacer(minLength: 12)
                    Text(settings.keysMissing ? "未配置" : "已配置")
                        .foregroundStyle(settings.keysMissing ? AppPalette.warning : AppPalette.success)
                }
                keyField("粘贴高德 Key", text: $amapIn)
                Button(action: save) {
                    Label("保存地图 Key", systemImage: "checkmark")
                }
                .accessibilityIdentifier("map.key.save")
            } header: {
                Text("导航服务")
            } footer: {
                Text("Key 仅保存在这台 iPhone。")
            }

            Section {
                NavigationLink {
                    WeatherSettingsView()
                        .navigationTitle("天气")
                        .navigationBarTitleDisplayMode(.inline)
                        .appScreen()
                } label: {
                    WeatherConfigurationRow()
                }
            } header: {
                Text("天气服务")
            }

            Section {
                DisclosureGroup {
                    Text("在高德开放平台创建应用，添加 iOS 平台 Key，并将安全码设为下方的应用标识。")
                        .font(.footnote).foregroundStyle(AppPalette.secondary)
                    Text(bundleID)
                        .font(.footnote).textSelection(.enabled)
                        .foregroundStyle(AppPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        UIPasteboard.general.string = bundleID
                        copied = true
                    } label: {
                        Label(copied ? "已复制应用标识" : "复制应用标识", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    Link(destination: URL(string: "https://console.amap.com/dev/key/app")!) {
                        Label("打开高德开放平台", systemImage: "arrow.up.right.square")
                    }
                } label: {
                    Label("获取地图授权", systemImage: "key")
                }
            }

            if !embedded {
                Section {
                    Button("以后再说") { dismiss() }
                        .foregroundStyle(AppPalette.secondary)
                }
            }
        }
        .appListSurface()
        .navigationTitle("地图与天气")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func keyField(_ placeholder: String, text: Binding<String>) -> some View {
        HStack {
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .foregroundStyle(AppPalette.text)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("map.key.input")
            Button {
                if let value = UIPasteboard.general.string { text.wrappedValue = value.trimmingCharacters(in: .whitespacesAndNewlines) }
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .accessibilityLabel("粘贴")
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("map.key.paste")
        }
    }

    private func save() {
        let oldAmap = settings.amapKeyInUse
        settings.amapKey = amapIn
        if settings.amapKeyInUse != oldAmap { settings.applyAmapKey() }     // 马上生效，不用重启
        dismiss()
    }
}

private struct WeatherConfigurationRow: View {
    @ObservedObject private var weather = Weather.shared

    var body: some View {
        HStack {
            Label("和风天气", systemImage: "cloud.sun")
            Spacer(minLength: 12)
            Text(weather.host.isEmpty || weather.key.isEmpty ? "未配置" : "已配置")
                .foregroundStyle(AppPalette.secondary)
        }
    }
}
