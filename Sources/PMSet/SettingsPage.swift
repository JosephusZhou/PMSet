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

    /// 外观模式绑定：读当前模式，写入走 `setAppearanceMode`（立即生效并落盘），界面与测试共用。
    static func appearanceBinding(_ app: PMSetAppModel) -> Binding<AppearanceMode> {
        Binding(get: { app.appearanceMode }, set: { app.setAppearanceMode($0) })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("设置").font(.largeTitle.bold())
                    Text("外观、辅助工具、当前版本与项目地址。").font(.callout).foregroundStyle(.secondary)
                }
                AppearanceCard(model: app)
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
            VStack(alignment: .leading, spacing: 8) {
                // 标题与状态行都是纯文字，没有下拉控件把行撑高（外观卡片有），间距给到 16 才和外观读起来一样松。
                VStack(alignment: .leading, spacing: 16) {
                    Text("辅助工具").font(.headline)
                    Text("状态：\(helperStateText)")
                }
                // 说明文字贴紧上一行，只留 8pt。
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
        // 两行都是纯文字，没有下拉控件把行撑高，间距给到 16 才和外观卡片读起来一样松。
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("当前版本").font(.headline)
                Spacer()
                Text(AppVersion.text()).foregroundStyle(.secondary)
            }
            HStack {
                Text("项目地址").font(.headline)
                Spacer()
                Link(Self.repositoryURL.absoluteString, destination: Self.repositoryURL)
                    .modifier(LinkPointer())
            }
        }
        .padding(16)
        .background(LibraryCardBackground())
    }
}

/// 链接悬停时显示手型指针：macOS 15+ 用系统的 `pointerStyle`，
/// macOS 13 / 14 退回 `onHover` 推指针栈（离开时弹回，视图消失时兜底弹回）。
private struct LinkPointer: ViewModifier {
    @State private var isHovering = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(.link)
        } else {
            content
                .onHover { hovering in
                    guard hovering != isHovering else { return }
                    isHovering = hovering
                    if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                }
                .onDisappear {
                    guard isHovering else { return }
                    isHovering = false
                    NSCursor.pop()
                }
        }
    }
}

/// 外观卡片：下拉切换跟随系统 / 深色 / 浅色，切换后立即生效并持久化。
struct AppearanceCard: View {
    @ObservedObject var model: PMSetAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 12) {
                Text("外观").font(.headline)
                HStack {
                    Text("外观模式")
                    Spacer()
                    Picker("外观模式", selection: SettingsPage.appearanceBinding(model)) {
                        ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            // 内容行含下拉控件（24pt）比纯文字行（16pt）高 8pt，下半多出 4pt：
            // 这里写 4，视觉上才和辅助工具卡片的 8 一致。
            Text("「跟随系统」时随 macOS 外观自动切换（浅色 / 深色）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(LibraryCardBackground())
    }
}
