import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Notification.Name {
    static let openExternalURLs = Notification.Name("openExternalURLs")
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: FolderStore?
    weak var annotations: AnnotationStore?
    /// 冷启动时 openFile(s) 可能早于 MainContentView.onAppear 到达，先暂存待 bind 时消费
    private var pendingURLs: [URL] = []

    func bind(store: FolderStore, annotations: AnnotationStore) {
        self.store = store
        self.annotations = annotations
        store.onImageDeleted = { [weak annotations] url in
            annotations?.setSession(EditSession(), for: url)
        }
        if !pendingURLs.isEmpty {
            let queued = pendingURLs
            pendingURLs.removeAll()
            dispatch(urls: queued, to: store)
        }
    }

    func application(_ application: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        handle(urls: [url])
        return true
    }

    func application(_ application: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        handle(urls: urls)
        application.reply(toOpenOrPrint: .success)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let annotations, annotations.hasUnsavedSessions else { return .terminateNow }
        let count = annotations.unsavedSessionCount
        let alert = NSAlert()
        alert.messageText = "仍有 \(count) 张图片的编辑尚未导出"
        alert.informativeText = "直接退出将丢弃尚未导出或覆盖保存的裁切与标记内容。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "仍要退出")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    private func handle(urls: [URL]) {
        guard let store else {
            pendingURLs.append(contentsOf: urls)
            return
        }
        dispatch(urls: urls, to: store)
    }

    private func dispatch(urls: [URL], to store: FolderStore) {
        let imageURLs = urls.filter { ImageDiscovery.isImageFile($0) }
        let dirURLs = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        if !imageURLs.isEmpty {
            store.revealExternalImages(imageURLs)
        } else if let dir = dirURLs.first {
            store.openFolder(dir)
        }
        NSApp.activate()
        if let w = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) {
            w.makeKeyAndOrderFront(nil)
        }
    }
}

@main
struct PictoolApp: App {

    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var store = FolderStore()
    @State private var annotations = AnnotationStore()

    /// 文本输入(缩略图过滤框)是否获得焦点。菜单里所有**裸键与编辑类**快捷键据此让路,
    /// 否则用户打字时会误触发切图/裁切/删文件。
    private var textInputActive: Bool { store.isTextInputFocused }

    var body: some Scene {
        Window("PureView", id: "main") {
            MainContentView()
                .environment(store)
                .environment(annotations)
                .ignoresSafeArea(.container, edges: .top)
                .onAppear {
                    delegate.bind(store: store, annotations: annotations)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 640)
        .handlesExternalEvents(matching: Set(arrayLiteral: "*"))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开文件夹…") { store.openFolderPanel() }
                    .keyboardShortcut("o", modifiers: .command)
                    .disabled(store.isModalPresented)
                Button("刷新") { store.refreshCurrentFolder() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(store.selectedFolder == nil || store.isModalPresented)
                Menu("最近打开的文件夹") {
                    if store.recentFolders.isEmpty {
                        Button("无记录") {}
                            .disabled(true)
                    } else {
                        ForEach(store.recentFolders) { item in
                            Button(item.name) { store.openRecentFolder(item.url) }
                                .help(item.displayPath)
                                .disabled(store.isModalPresented)
                        }
                    }
                    Divider()
                    Button("清除最近记录") { store.clearRecentFolders() }
                        .disabled(store.recentFolders.isEmpty)
                }
            }
            CommandGroup(replacing: .printItem) {
                Button(store.hasMultiSelection
                       ? "打印已选 \(store.orderedSelectedImages.count) 张…"
                       : "打印…") {
                    store.requestPrint()
                }
                    .keyboardShortcut("p", modifiers: .command)
                    .disabled(store.activePrintTargets.isEmpty || store.isModalPresented)
                Button(store.hasMultiSelection
                       ? "拼版打印已选 \(store.orderedSelectedImages.count) 张…"
                       : "拼版打印…") {
                    store.requestContactSheet()
                }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(store.currentImage == nil || store.isModalPresented
                              || store.contactSheetCandidateImages.count < 2)
            }
            // 顶栏那个侧栏按钮的提示写着 ⌃⌘S,但快捷键一直只在按钮上、没进菜单 ——
            // 菜单栏快捷键是 AppKit 那条路径,按钮的 tooltip 不会注册任何东西,按下去自然没反应。
            // 挂到系统标准的 .sidebar 位置(「显示」菜单),对齐 Finder / Xcode 的同名命令。
            CommandGroup(replacing: .sidebar) {
                Button(store.sidebarVisible ? "隐藏侧栏" : "显示侧栏") {
                    store.toggleSidebar()
                }
                .keyboardShortcut("s", modifiers: [.control, .command])
                // toggleSidebar 自身在纯净模式里是空操作,菜单项如实置灰,
                // 免得按下去没反应让人以为快捷键坏了
                .disabled(store.isImmersive || store.isModalPresented)
            }
            CommandMenu("图片") {
                // 裸键与方向键在模态面板打开时一律失效,否则会在面板背后改动浏览状态。
                // 另外还要让位给文本输入:缩略图过滤框是本窗口唯一的输入框,
                // 它一旦拿到焦点,敲 "i" 会切信息面板、敲 "c" 会进裁切、⌘⌫ 会去废纸篓删文件
                // —— 全是用户想打字却动了别的东西。这个坑以前不存在,因为主窗口没有输入框。
                Button("上一张") { store.step(-1) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(!store.canStep(-1) || store.isModalPresented || textInputActive)
                Button("下一张") { store.step(1) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(!store.canStep(1) || store.isModalPresented || textInputActive)
                Button("过滤文件名…") { store.requestFocusFilter() }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(store.images.isEmpty || store.isImmersive || store.isModalPresented)
                Button("全选图片") { store.selectAllVisibleImages() }
                    .keyboardShortcut("a", modifiers: .command)
                    .disabled(store.visibleImages.isEmpty || store.isImmersive
                              || store.isModalPresented || textInputActive)
                Button("取消多选") { store.clearMultiSelection() }
                    .disabled(!store.isMultiSelectActive || store.isModalPresented)
                Divider()
                Button("适配窗口") { store.requestZoom(.fit) }
                    .keyboardShortcut("0", modifiers: [])
                    .disabled(store.currentImage == nil || store.isModalPresented || textInputActive)
                Button("实际大小") { store.requestZoom(.actualSize) }
                    .keyboardShortcut("1", modifiers: [])
                    .disabled(store.currentImage == nil || store.isModalPresented || textInputActive)
                Button("放大") { store.requestZoom(.zoomIn) }
                    .keyboardShortcut("=", modifiers: .command)
                    .disabled(store.currentImage == nil || store.isModalPresented)
                Button("缩小") { store.requestZoom(.zoomOut) }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(store.currentImage == nil || store.isModalPresented)
                Divider()
                Button("信息面板") { store.showInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [])
                    .disabled(store.isModalPresented || textInputActive)
                Button(store.isImmersive ? "退出纯净模式" : "纯净模式") {
                    store.toggleImmersive()
                }
                    .keyboardShortcut("f", modifiers: [])
                    .disabled((store.currentImage == nil && !store.isImmersive)
                              || store.isModalPresented || textInputActive)
                Button(
                    store.isSlideshowActive
                        ? (store.isSlideshowPaused ? "继续幻灯片" : "暂停幻灯片")
                        : "幻灯片播放"
                ) {
                    store.toggleSlideshow()
                }
                    .keyboardShortcut(.space, modifiers: [])
                    .disabled(store.currentImage == nil || store.isModalPresented
                              || store.visibleImages.count < 2 || textInputActive)
                Button("裁切…") { store.requestCrop() }
                    .keyboardShortcut("c", modifiers: [])
                    .disabled(store.currentImage == nil
                              || (store.isModalPresented && !store.isEditing)
                              || store.isTextDraftActive
                              || textInputActive)
                Button("标记…") { store.requestMarkup() }
                    .keyboardShortcut("d", modifiers: [])
                    .disabled(store.currentImage == nil
                              || (store.isModalPresented && !store.isEditing)
                              || store.isTextDraftActive
                              || textInputActive)
                Divider()
                Button("顺时针旋转 90°") { store.requestRotate() }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                    .disabled(store.currentImage == nil || store.isModalPresented)
                Divider()
                // 编辑中有选中标注时 ⌘C 留给编辑器;没选中才复制图片。两个快捷键不会同时可用。
                Button("复制图片") { store.copyCurrentImage() }
                    .keyboardShortcut("c", modifiers: .command)
                    .disabled(!store.canCopyCurrentImage || textInputActive)
                Button("隐藏") { store.hideCurrentImage() }
                    .keyboardShortcut("h", modifiers: [])
                    .disabled(!store.canActOnCurrentImage || store.isTextDraftActive || textInputActive)
                Button("移到废纸篓…") { store.deleteCurrentImage() }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(!store.canActOnCurrentImage || store.isTextDraftActive || textInputActive)
                Button("在 Finder 中显示") { store.revealCurrentInFinder() }
                    .keyboardShortcut("j", modifiers: [.command, .shift])
                    .disabled(!store.canActOnCurrentImage || store.isTextDraftActive || textInputActive)
            }
        }
        Settings {
            SettingsView()
        }
    }
}
