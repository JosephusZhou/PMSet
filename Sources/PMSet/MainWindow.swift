import AppKit
import SwiftUI

@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    /// 窗口最小内容尺寸。
    ///
    /// 刻意只在 AppKit 这一层卡，不写成 SwiftUI 的 `.frame(minWidth:)`：那个最小宽度会被
    /// NavigationSplitView 当成 detail 列的最小宽度，侧栏展开时 detail 拒绝收缩，
    /// 整块 split view 被撑出窗口——右侧内容被裁掉、侧栏按钮被移除后等动画结束才补回来。
    static let minContentSize = NSSize(width: 800, height: 540)

    private let model: PMSetAppModel
    private(set) var window: NSWindow?

    init(model: PMSetAppModel) {
        self.model = model
    }

    func show() {
        let window = self.window ?? makeWindow()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        if !NSApp.isActive {
            // macOS 14 起 NSApp.activate() 是协作式请求，后台启动（双击 / 启动台 / 程序坞）时
            // 系统会直接丢掉，窗口只显示不聚焦；只有强制版本才会真正把 App 带到最前面。
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func makeWindow() -> NSWindow {
        let size = NSSize(width: 920, height: 620)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        // 侧栏需要延伸到标题栏，系统才会把红绿灯和折叠按钮放在同一列。
        if #available(macOS 26, *) {
            window.styleMask.insert(.fullSizeContentView)
            window.toolbarStyle = .unified
        }
        window.title = "PMSet"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        let controller = NSHostingController(rootView: MainWindowView(model: model))
        controller.sizingOptions = .minSize
        // AppKit 托管窗口需要桥接 SwiftUI 工具栏，才能显示侧栏按钮。
        if #available(macOS 14, *) { controller.sceneBridgingOptions = [.toolbars] }
        window.contentViewController = controller
        window.setContentSize(size)
        window.center()
        window.delegate = self
        model.followAppearance(of: window)
        self.window = window
        return window
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.attachedSheet == nil && !model.isDismissingPrompt
    }

    /// 拖拽缩放时兜住最小尺寸：托管视图会把 SwiftUI 的最小尺寸写回 `contentMinSize`，
    /// 覆盖掉窗口上设的值，所以最小尺寸只能在这里按窗口边框换算后自己卡。
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let content = sender.contentRect(forFrameRect: NSRect(origin: .zero, size: frameSize)).size
        let chrome = NSSize(width: frameSize.width - content.width, height: frameSize.height - content.height)
        return NSSize(width: max(frameSize.width, Self.minContentSize.width + chrome.width),
                      height: max(frameSize.height, Self.minContentSize.height + chrome.height))
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        model.handleWindowClosed()
    }
}

struct MainWindowView: View {
    private struct EditorRoute: Identifiable {
        let id = UUID()
        let mode: PresetEditorView.Mode
    }

    static let sidebarMinWidth: CGFloat = 168
    static let sidebarIdealWidth: CGFloat = 190
    /// 侧栏最宽能拖到 250；窗口最小宽度必须给它留出位置，见 `MainWindow.minContentSize`。
    static let sidebarMaxWidth: CGFloat = 250

    @ObservedObject var model: PMSetAppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var editor: EditorRoute?
    @State private var openedCombinations = false

    /// 选中页签由模型持有，窗口重开后保持上一次的位置。
    private var selection: Binding<MainWindowSection?> {
        Binding(get: { model.selectedSection }, set: { model.selectedSection = $0 ?? .presets })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: selection) {
                Label("方案", systemImage: "moon.zzz").tag(MainWindowSection.presets)
                Label("组合", systemImage: "clock").tag(MainWindowSection.combinations)
                Label("设置", systemImage: "gearshape").tag(MainWindowSection.settings)
            }
            .listStyle(.sidebar)
            .scrollIndicators(.hidden)
            .navigationSplitViewColumnWidth(min: Self.sidebarMinWidth,
                                            ideal: Self.sidebarIdealWidth,
                                            max: Self.sidebarMaxWidth)
        } detail: {
            detail
                .safeAreaInset(edge: .top, alignment: .leading, spacing: 0) {
                    if #unavailable(macOS 14) {
                        Button {
                            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
                        } label: {
                            Label(columnVisibility == .detailOnly ? "显示侧边栏" : "隐藏侧边栏", systemImage: "sidebar.left")
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    Divider().allowsHitTesting(false)
                }
        }
        .navigationSplitViewStyle(.balanced)
        // 这里不能加 `.frame(minWidth:)`：最小宽度会落到 detail 列上，侧栏展开时 detail 不肯收缩，
        // split view 被撑出窗口，展开动画就会先裁内容、再把侧栏按钮移除后补回。最小尺寸由 `MainWindow.windowWillResize` 卡。
        .environmentObject(model)
        .preferredColorScheme(model.appearanceMode.resolvedColorScheme)
        .onChange(of: model.selectedSection) { value in
            if value == .combinations { openedCombinations = true }
        }
        .sheet(isPresented: Binding(get: { model.prompt != nil }, set: { presented in
            if !presented { model.resolvePrompt(confirmed: false) }
        }), onDismiss: model.presentNextPrompt) {
            if let prompt = model.prompt {
                PromptView(prompt: prompt, resolve: model.resolvePrompt)
                    .modifier(AllowTerminationBehindSheet())
            }
        }
    }

    private var detail: some View {
        ZStack(alignment: .topLeading) {
            if openedCombinations || model.selectedSection == .combinations {
                CombinationPage(isActive: model.selectedSection == .combinations)
                    .opacity(model.selectedSection == .combinations ? 1 : 0)
                    .disabled(model.selectedSection != .combinations)
                    .allowsHitTesting(model.selectedSection == .combinations)
                    .accessibilityHidden(model.selectedSection != .combinations)
            }
            if let editor {
                PresetEditorView(mode: editor.mode,
                                 onExit: { if self.editor?.id == editor.id { self.editor = nil } },
                                 onCreateFromBuiltin: { openEditor(.new) },
                                 isActive: model.selectedSection == .presets)
                    .id(editor.id)
                    .opacity(model.selectedSection == .presets ? 1 : 0)
                    .disabled(model.selectedSection != .presets)
                    .allowsHitTesting(model.selectedSection == .presets)
                    .accessibilityHidden(model.selectedSection != .presets)
            } else if model.selectedSection == .presets {
                PresetLibrary(onSelect: openPreset, onCreate: { openEditor(.new) })
            }
            if model.selectedSection == .settings {
                SettingsPage()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func openPreset(_ preset: Preset) {
        openEditor(preset.isBuiltin ? .builtin : .existing(preset))
    }

    private func openEditor(_ mode: PresetEditorView.Mode) {
        editor = EditorRoute(mode: mode)
    }
}

/// sheet 默认会挡住 App 退出：在 sheet 的按钮回调里调 `NSApp.terminate` 会被吞掉。
/// macOS 15.4 起可以显式声明这张 sheet 不阻止退出。
private struct AllowTerminationBehindSheet: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 15.4, *) {
            content.presentationPreventsAppTermination(false)
        } else {
            content
        }
    }
}

private struct PromptView: View {
    let prompt: PMSetAppModel.Prompt
    let resolve: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(prompt.title).font(.title2.bold())
            if !prompt.message.isEmpty {
                ScrollView {
                    Text(prompt.message)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                if prompt.cancel != nil {
                    Button("取消") { resolve(false) }
                        .keyboardShortcut(.cancelAction)
                }
                Button(prompt.confirmTitle, role: prompt.destructive ? .destructive : nil) { resolve(true) }
                    .keyboardShortcut(prompt.cancel == nil ? .defaultAction : nil)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}
