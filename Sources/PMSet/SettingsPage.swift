import AppKit
import SwiftUI

enum AppVersion {
    static func text(_ version: String?) -> String {
        guard let version, !version.isEmpty else { return "开发版" }
        return "v\(version)"
    }

    static func text(bundle: Bundle = .main) -> String {
        text(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    }
}

struct SettingsPage: View {
    static let repositoryURL = URL(string: "https://github.com/JosephusZhou/PMSet")!

    @EnvironmentObject private var app: PMSetAppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("设置").font(.largeTitle.bold())
                    Text("辅助工具、当前版本与项目地址。").font(.callout).foregroundStyle(.secondary)
                }
                helperCard
                aboutCard
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { app.refreshPresets() }
    }

    private var helperStateText: String {
        if app.isManagingHelper { return "处理中…" }
        return app.helperInstalled ? "已安装" : "未安装"
    }

    private var helperCard: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("辅助工具").font(.headline)
                Text("状态：\(helperStateText)")
                Text("安装后切换方案不再需要输入管理员密码。").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(app.helperInstalled ? "卸载" : "安装") { app.confirmHelperChange() }
                .disabled(app.isManagingHelper)
        }
        .padding(16)
        .background(LibraryCardBackground())
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("当前版本").font(.headline)
                Spacer()
                Text(AppVersion.text()).foregroundStyle(.secondary)
            }
            HStack {
                Text("项目地址").font(.headline)
                Spacer()
                Link(Self.repositoryURL.absoluteString, destination: Self.repositoryURL)
            }
        }
        .padding(16)
        .background(LibraryCardBackground())
    }
}
