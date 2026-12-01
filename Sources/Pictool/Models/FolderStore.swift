import Foundation
import Observation
import AppKit
import Darwin

@Observable
final class FolderNode: Identifiable {
    let id = UUID()
    let url: URL
    let depth: Int
    var children: [FolderNode] = []
    var childrenLoaded = false

    init(url: URL, depth: Int) {
        self.url = url
        self.depth = depth
    }
    var name: String { url.lastPathComponent }
}

enum ZoomAction: Equatable {
    case fit, actualSize, zoomIn, zoomOut
    /// 直接跳到某个百分比(1.0 = 实际大小,与状态栏读数同一套语义)
    case scale(CGFloat)
}

/// 当前图片的基本显示信息(状态栏/信息面板头部用)
struct DisplayImageInfo: Equatable {
    var pixelWidth = 0
    var pixelHeight = 0
    var frameCount = 1
    var formatName = ""
    var isAnimated: Bool { frameCount > 1 }
}

@MainActor
@Observable
final class FolderStore {

    private(set) var roots: [FolderNode] = []
    var selectedFolderID: FolderNode.ID?

    private(set) var images: [ImageFile] = [] {
        didSet { rebuildVisibleImages() }
    }
    var selectedImageID: ImageFile.ID?

    var imageLoading = false
    var displayScale: CGFloat = 1
    var displayInfo = DisplayImageInfo()
    /// 当前显示位图已被用户旋转(纯显示态,切图即丢、不写回文件)
    var isDisplayRotated = false

    var showInspector = false
    /// 只看图:窗口内隐藏顶栏/侧栏/状态栏/信息面板
    var isImmersive = false
    /// 当前是否有模态占用(编辑模式 / 打印面板)。
    /// 裸键快捷键(I/F/0/1/←/→)此时必须失效,否则会在编辑背后改动浏览状态。
    /// `C`/`D` 在编辑中仍可用,用来切换裁切/文字工具。
    var isModalPresented = false
    /// 主窗口内编辑(不弹 sheet)。为 true 时详情区换成 EditView。
    var isEditing = false
    /// 文字草稿输入中:裸键菜单(C/D 等)让位给文本输入
    var isTextDraftActive = false
    /// 编辑器里是否选中了标注。没有选中时 ⌘C 复制图片,有选中时留给编辑器复制标注。
    var editHasSelection = false
    /// 侧栏是否可见。启动默认收起,打开文件夹或点侧栏按钮后再展开。
    var sidebarVisible = false
    private var sidebarBeforeImmersive = false

    /// 切图到首尾后是否循环(偏好设置)
    var wrapNavigation: Bool = {
        guard UserDefaults.standard.object(forKey: WrapNavigation.storageKey) != nil else {
            return WrapNavigation.defaultValue
        }
        return UserDefaults.standard.bool(forKey: WrapNavigation.storageKey)
    }()
    /// 当前列表排序(偏好设置;列表变更时沿用)
    private(set) var sortPreference = ImageSortPreference.load()
    /// 最近打开的文件夹(落盘,最多 5 条)
    private(set) var recentFolders: [RecentFolders.Item] = RecentFolders.load()

    /// 单张/少量打开模式：默认不加载同目录所有图片，侧边提示按需加载
    private(set) var isSingleImageMode = false
    private(set) var singleImageSourceFolder: URL?
    /// 文件夹图片总数缓存,避免 pendingOtherCount 每次扫盘
    private var folderImageCountCache: [URL: Int] = [:]
    private var sortGeneration = 0
    /// 切夹/刷新扫盘代数;过期结果丢弃,避免快切时旧夹列表盖上来
    private var folderScanGeneration = 0
    /// 当前 `images` 对应的文件夹(standardized)。切到别的夹时先清空列表。
    private var listedFolder: URL?
    /// 后台正在枚举当前选中夹
    private(set) var folderScanning = false

    /// 同目录还有多少张未加载。只读缓存,绝不在此触发扫盘——
    /// 这个属性被 body 直接求值,走主线程,上千文件的目录会卡住渲染。
    var pendingOtherCount: Int {
        guard isSingleImageMode, let folder = singleImageSourceFolder else { return 0 }
        guard let all = folderImageCountCache[standardized(folder)] else { return 0 }
        let hidden = hiddenByFolder[standardized(folder)]?.count ?? 0
        return max(0, all - hidden - images.count)
    }

    /// 当前文件夹被隐藏的张数(用于侧栏的「恢复」入口)
    var hiddenCountInCurrentFolder: Int {
        guard let folder = selectedFolder?.url else { return 0 }
        return hiddenByFolder[standardized(folder)]?.count ?? 0
    }

    /// 当前文件夹隐藏列表(按文件名自然排序)。会话内有效,不落盘。
    var hiddenFilesInCurrentFolder: [URL] {
        guard let folder = selectedFolder?.url else { return [] }
        let set = hiddenByFolder[standardized(folder)] ?? []
        return set.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }

    /// 恢复当前文件夹所有被隐藏的图片(隐藏仅作用于本次浏览)
    func unhideAllInCurrentFolder() {
        guard let node = selectedFolder else { return }
        let key = standardized(node.url)
        guard hiddenByFolder[key] != nil else { return }
        hiddenByFolder.removeValue(forKey: key)
        hiddenByFolderOrder.removeAll { $0 == key }
        selectFolder(node)
    }

    /// 单张取消隐藏并选中(文件已不在磁盘则只从 hidden 集合剔除)
    func unhideImage(_ id: URL) {
        guard let node = selectedFolder else { return }
        let key = standardized(node.url)
        let target = standardized(id)
        hiddenByFolder[key]?.remove(target)
        if hiddenByFolder[key]?.isEmpty == true {
            hiddenByFolder.removeValue(forKey: key)
            hiddenByFolderOrder.removeAll { $0 == key }
        }
        selectFolder(node, prefer: target)
    }

    private func rememberFolderCount(_ folder: URL, _ count: Int) {
        folderImageCountCache[standardized(folder)] = count
    }

    func toggleImmersive() {
        if !isImmersive, currentImage == nil { return }
        isImmersive.toggle()
        if isImmersive {
            showInspector = false
            sidebarBeforeImmersive = sidebarVisible
            sidebarVisible = false
        } else {
            sidebarVisible = sidebarBeforeImmersive
            // 退出只看图即结束幻灯片会话(重置状态即可,不用走 endSlideshow 的退出循环)
            if isSlideshowActive {
                isSlideshowActive = false
                isSlideshowPaused = false
                slideshowGeneration += 1
                slideshowQueue.removeAll()
                updateSlideshowSleepAssertion()
            }
        }
    }

    func toggleSidebar() {
        guard !isImmersive else { return }
        sidebarVisible.toggle()
    }

    /// 打开文件夹/外部图后展开侧栏;纯净模式中不抢显示。
    func revealSidebar() {
        guard !isImmersive else { return }
        sidebarVisible = true
    }
    private(set) var printRequestToken = 0
    private(set) var contactSheetRequestToken = 0
    private(set) var cropRequestToken = 0
    private(set) var markupRequestToken = 0
    private(set) var editRequestToken = 0

    // MARK: 多选状态（供多选打印 / 多选拼版）

    /// 是否开启缩略图显式多选开关；开启后单击缩略图直接切换勾选状态。
    var isMultiSelectMode = false
    /// 多选集合。主焦点 `selectedImageID` 始终保留供画布预览。
    private(set) var selectedImageIDs: Set<ImageFile.ID> = []
    /// Shift 范围连选的锚点。
    private(set) var selectionAnchorID: ImageFile.ID?

    /// 当前可见且被多选的图片（按当前排序与过滤顺序排列）。
    var orderedSelectedImages: [ImageFile] {
        guard !selectedImageIDs.isEmpty else { return [] }
        return visibleImages.filter { selectedImageIDs.contains($0.id) }
    }

    var hasMultiSelection: Bool { orderedSelectedImages.count > 1 }
    var isMultiSelectActive: Bool { isMultiSelectMode || !selectedImageIDs.isEmpty }

    /// 实际打印目标：多选 > 1 张时取多选列表，否则取当前单图。
    var activePrintTargets: [ImageFile] {
        let selected = orderedSelectedImages
        if selected.count > 1 { return selected }
        if selected.count == 1 { return selected }
        return currentImage.map { [$0] } ?? []
    }

    /// 拼版打印候选集：多选 > 1 张时用已选图片，否则回退为从当前图起连续排列。
    var contactSheetCandidateImages: [ImageFile] {
        let selected = orderedSelectedImages
        if selected.count > 1 { return selected }
        return imagesFromCurrent
    }

    func toggleMultiSelectMode() {
        if isMultiSelectMode {
            clearMultiSelection()
        } else {
            isMultiSelectMode = true
            if selectedImageIDs.isEmpty, let current = selectedImageID,
               visibleImages.contains(where: { $0.id == current }) {
                selectedImageIDs.insert(current)
                selectionAnchorID = current
            }
        }
    }

    func toggleSelection(_ id: ImageFile.ID) {
        guard visibleImages.contains(where: { $0.id == id }) else { return }
        // 首次按 ⌘ 点另一张图时，顺带把当前主图并入集合（对齐 Finder / 照片 习惯）
        if selectedImageIDs.isEmpty, !isMultiSelectMode,
           let current = selectedImageID, current != id,
           visibleImages.contains(where: { $0.id == current }) {
            selectedImageIDs.insert(current)
        }
        if selectedImageIDs.contains(id) {
            selectedImageIDs.remove(id)
        } else {
            selectedImageIDs.insert(id)
        }
        selectionAnchorID = id
        selectImage(id)
    }

    func extendSelection(to id: ImageFile.ID) {
        let list = visibleImages
        guard let targetIdx = list.firstIndex(where: { $0.id == id }) else { return }
        let anchorID = selectionAnchorID ?? selectedImageID ?? id
        let anchorIdx = list.firstIndex(where: { $0.id == anchorID }) ?? targetIdx
        let lower = min(anchorIdx, targetIdx)
        let upper = max(anchorIdx, targetIdx)
        for idx in lower...upper {
            selectedImageIDs.insert(list[idx].id)
        }
        if selectionAnchorID == nil {
            selectionAnchorID = list[anchorIdx].id
        }
        selectImage(id)
    }

    func selectAllVisibleImages() {
        let list = visibleImages
        guard !list.isEmpty else { return }
        selectedImageIDs = Set(list.map(\.id))
        if selectionAnchorID == nil {
            selectionAnchorID = selectedImageID ?? list.first?.id
        }
    }

    func clearMultiSelection() {
        selectedImageIDs.removeAll()
        selectionAnchorID = nil
        isMultiSelectMode = false
    }

    /// 统一处理缩略图点击：Shift 范围连选 / Cmd 或多选模式切换勾选 / 普通点击单选。
    func handleThumbnailClick(_ id: ImageFile.ID, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.shift) {
            extendSelection(to: id)
        } else if modifiers.contains(.command) || isMultiSelectMode {
            toggleSelection(id)
        } else {
            if !selectedImageIDs.isEmpty {
                selectedImageIDs.removeAll()
            }
            selectionAnchorID = id
            selectImage(id)
        }
    }

    private func pruneMultiSelection() {
        guard !selectedImageIDs.isEmpty else { return }
        let visibleSet = Set(visibleImages.map(\.id))
        selectedImageIDs.formIntersection(visibleSet)
        if let anchor = selectionAnchorID, !visibleSet.contains(anchor) {
            selectionAnchorID = nil
        }
    }
    /// 打开统一编辑 sheet 时停在哪一档工具(`C` 裁切 / `D` 文字);
    /// 编辑器顶栏切换时回写,供菜单 C/D 门禁与状态栏使用
    var editTool: EditTool = .text
    /// 当前图累计显示旋转次数(每格 90°;显示层状态,不写回文件)。
    /// 传次数而不是递增 token:纯净模式/普通模式是两个画布实例,切换时新画布
    /// 按「次数 - 已应用次数」补齐差值,才能重放完整角度(token 只能重放一刀)。
    private(set) var rotationCount = 0
    /// 单图内容被覆盖写回磁盘后的修订号(key 已 standardized),用于触发缩略图重新解码。
    private(set) var imageRevisions: [URL: Int] = [:]

    func imageRevision(for url: URL) -> Int {
        imageRevisions[standardized(url)] ?? 0
    }

    /// 覆盖原图成功后调用:失效缩略图与显示缓存,刷新缩略图修订号,并归零显示旋转态。
    func didOverwriteImage(_ url: URL) {
        let key = standardized(url)
        ThumbnailProvider.shared.invalidate(url: key)
        DisplayImageCache.shared.invalidate(url: key)
        imageRevisions[key, default: 0] += 1
        if let sel = selectedImageID, standardized(sel) == key {
            rotationCount = 0
            isDisplayRotated = false
        }
    }
    /// 最近一次选图的步进方向:+1 向后,-1 向前,0 点选/无变化
    private(set) var lastStepDirection = 0

    // MARK: 幻灯片播放
    // 绑定只看图模式:开启即进纯净模式,退出纯净模式即结束会话。
    // 计时是"单飞链":到点 step(1),step 末尾重新调度,形成链条;
    // 手动步进/暂停/改间隔都会使 generation 作废旧链,自然实现"手动切图重置计时"。

    /// 幻灯片会话进行中(暂停也算进行中,HUD 仍显示)
    private(set) var isSlideshowActive = false
    private(set) var isSlideshowPaused = false
    /// 播放间隔(偏好;MainContentView 把 @AppStorage 的变更同步进来)
    var slideshowInterval = SlideShowInterval.load()
    /// 随机播放开关
    var slideshowShuffle = false {
        didSet {
            guard oldValue != slideshowShuffle else { return }
            if slideshowShuffle {
                rebuildSlideshowQueue()
            } else {
                slideshowQueue.removeAll()
            }
            if isSlideshowActive, !isSlideshowPaused {
                prefetchNextSlideshowImage()
            }
        }
    }
    /// 循环播放开关(幻灯片独立于全局翻页循环)
    var slideshowLoop = true
    /// 动态缓动缩放开关(Ken Burns)
    var slideshowKenBurns = false
    /// 本轮倒计时起点与令牌(供 HUD 圆环进度条平滑渲染)
    private(set) var slideshowTickStart = Date()
    private(set) var slideshowTickToken = 0
    private var slideshowGeneration = 0
    private var slideshowQueue: [ImageFile.ID] = []
    /// 播放期间防止屏幕息屏的系统活动令牌
    private var slideshowSleepActivity: NSObjectProtocol?

    /// 菜单/HUD 的开关入口:未开启则开始,已开启则在暂停/继续间切换
    func toggleSlideshow() {
        if isSlideshowActive {
            isSlideshowPaused.toggle()
            if isSlideshowPaused {
                slideshowGeneration += 1
                updateSlideshowSleepAssertion()
            } else {
                scheduleSlideshowTick()
            }
        } else {
            startSlideshow()
        }
    }

    func startSlideshow() {
        guard currentImage != nil, visibleImages.count > 1 else { return }
        isSlideshowActive = true
        isSlideshowPaused = false
        if slideshowShuffle { rebuildSlideshowQueue() }
        if !isImmersive { toggleImmersive() }
        scheduleSlideshowTick()
    }

    /// 结束会话并退出只看图(开启时进的,退出时一并还原)
    func endSlideshow() {
        guard isSlideshowActive else { return }
        isSlideshowActive = false
        isSlideshowPaused = false
        slideshowGeneration += 1
        slideshowQueue.removeAll()
        updateSlideshowSleepAssertion()
        if isImmersive { toggleImmersive() }
    }

    /// 播放间隔变更后重排计时(暂停中不排,继续时自然用新值)
    func slideshowIntervalChanged() {
        guard isSlideshowActive, !isSlideshowPaused else { return }
        scheduleSlideshowTick()
    }

    /// HUD 进度条跳转至指定可见下标，并在播放中重置倒计时。
    func jumpToVisibleIndex(_ index: Int) {
        let list = visibleImages
        guard index >= 0, index < list.count else { return }
        let current = visibleIndex
        guard index != current else { return }
        let dir = index > current ? 1 : -1
        lastStepDirection = dir
        selectImage(list[index].id, direction: dir)
        if slideshowShuffle {
            slideshowQueue.removeAll { $0 == list[index].id }
        }
        rescheduleSlideshowAfterStep()
    }

    /// 幻灯片自动前进一张（支持随机队列与独立循环开关）。
    func advanceSlideshow() {
        let list = visibleImages
        guard list.count > 1 else {
            pauseSlideshow()
            return
        }
        if slideshowShuffle {
            let validIDs = Set(list.map(\.id))
            slideshowQueue.removeAll { !validIDs.contains($0) || $0 == selectedImageID }
            if slideshowQueue.isEmpty {
                if slideshowLoop {
                    rebuildSlideshowQueue()
                } else {
                    pauseSlideshow()
                    return
                }
            }
            guard let nextID = slideshowQueue.first else {
                pauseSlideshow()
                return
            }
            slideshowQueue.removeFirst()
            lastStepDirection = 1
            selectImage(nextID, direction: 1)
            rescheduleSlideshowAfterStep()
            return
        }

        let current = visibleIndex
        guard let idx = ImageNavigation.nextIndex(
            current: current, count: list.count, delta: 1, wrap: slideshowLoop
        ), idx != current else {
            pauseSlideshow()
            return
        }
        lastStepDirection = 1
        selectImage(list[idx].id, direction: 1)
        rescheduleSlideshowAfterStep()
    }

    private func pauseSlideshow() {
        isSlideshowPaused = true
        slideshowGeneration += 1
        updateSlideshowSleepAssertion()
    }

    private func rebuildSlideshowQueue() {
        let currentID = selectedImageID
        var ids = visibleImages.map(\.id).filter { $0 != currentID }
        ids.shuffle()
        slideshowQueue = ids
    }

    private func updateSlideshowSleepAssertion() {
        let shouldHold = isSlideshowActive && !isSlideshowPaused
        if shouldHold {
            if slideshowSleepActivity == nil {
                slideshowSleepActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.idleDisplaySleepDisabled, .userInitiated],
                    reason: "PureView Slideshow Playback"
                )
            }
        } else if let activity = slideshowSleepActivity {
            ProcessInfo.processInfo.endActivity(activity)
            slideshowSleepActivity = nil
        }
    }

    /// 预解码下一张幻灯片目标图（兼容随机队列），确保高像素照片到点零延迟切换。
    private func prefetchNextSlideshowImage() {
        let list = visibleImages
        guard list.count > 1 else { return }
        let nextURL: URL?
        if slideshowShuffle {
            if let nextID = slideshowQueue.first,
               let file = list.first(where: { $0.id == nextID }) {
                nextURL = file.url
            } else {
                nextURL = nil
            }
        } else {
            let current = visibleIndex
            if let idx = ImageNavigation.nextIndex(
                current: current, count: list.count, delta: 1, wrap: slideshowLoop
            ), idx != current {
                nextURL = list[idx].url
            } else {
                nextURL = nil
            }
        }
        guard let nextURL else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let scale = screen?.backingScaleFactor ?? 2
        let maxSide = max(screen?.frame.width ?? 1920, screen?.frame.height ?? 1080) * scale
        ImageLoader.prefetchDisplay(url: nextURL, maxPixelSize: max(1800, maxSide))
    }

    private func scheduleSlideshowTick() {
        guard isSlideshowActive, !isSlideshowPaused else { return }
        updateSlideshowSleepAssertion()
        slideshowGeneration += 1
        slideshowTickStart = Date()
        slideshowTickToken += 1
        prefetchNextSlideshowImage()
        let gen = slideshowGeneration
        let seconds = slideshowInterval.seconds
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, gen == self.slideshowGeneration,
                  self.isSlideshowActive, !self.isSlideshowPaused else { return }
            // 模态面板(裁切/打印)打开时到点:自动暂停,避免在面板背后切图
            guard !self.isModalPresented else {
                self.pauseSlideshow()
                return
            }
            self.advanceSlideshow()
        }
    }

    func requestRotate() {
        guard currentImage != nil else { return }
        rotationCount += 1
    }

    /// 清除当前图的临时显示旋转(恢复文件原始方向)
    func resetDisplayRotation() {
        guard currentImage != nil, (rotationCount != 0 || isDisplayRotated) else { return }
        rotationCount = 0
        isDisplayRotated = false
    }

    /// 聚焦缩略图过滤框通道(⌘F)
    private(set) var filterFocusToken = 0

    func requestFocusFilter() {
        guard !images.isEmpty, !isImmersive, !isModalPresented else { return }
        if !sidebarVisible { sidebarVisible = true }
        filterFocusToken += 1
    }

    /// 缩放指令通道(token 递增表示新指令)
    private(set) var zoomRequest: (action: ZoomAction, token: Int)?
    /// 编辑画布缩放通道:状态栏下发请求,EditView 回报当前倍率(1.0 = 适应窗口)
    private(set) var editZoomRequest: (action: ZoomAction, token: Int)?
    var editDisplayScale: CGFloat = 1
    private var editZoomToken = 0

    func requestEditZoom(_ action: ZoomAction) {
        guard isEditing else { return }
        editZoomToken += 1
        editZoomRequest = (action, editZoomToken)
    }
    private var zoomToken = 0

    /// folder -> 上次选中的图片,切回文件夹时恢复（key 已 standardized）
    private var selectionMemory: [URL: URL] = [:]
    /// folder -> 被隐藏的图片(会话级,不写盘;重启后恢复。刷新不清空。最多 100 文件夹 LRU)
    private var hiddenByFolder: [URL: Set<URL>] = [:]
    private var hiddenByFolderOrder: [URL] = []
    /// 当前选中目录的文件系统监听;只听这一层,事件合并后刷新
    private var folderWatch: DispatchSourceFileSystemObject?
    private var watchedFolder: URL?
    private var folderWatchGeneration = 0
    private var folderWatchPending = false

    private func standardized(_ url: URL) -> URL { url.standardizedFileURL }
    private func rememberHidden(folder: URL, id: URL) {
        let key = standardized(folder)
        if hiddenByFolder[key] == nil { hiddenByFolderOrder.append(key) }
        hiddenByFolder[key, default: []].insert(standardized(id))
        if hiddenByFolderOrder.count > 100, let oldest = hiddenByFolderOrder.first {
            hiddenByFolderOrder.removeFirst()
            hiddenByFolder.removeValue(forKey: oldest)
        }
    }

    var currentImage: ImageFile? {
        guard let id = selectedImageID else { return nil }
        return images.first { $0.id == id }
    }

    /// 当前图前后各 1 张,供主视图预解码和跟手翻页。
    /// 跟着**过滤后的**序列走:过滤生效时不该去读被筛掉的图。
    /// 开了循环时,首尾会绕到另一端;只有一张时两侧都空。
    var neighbors: ImageNeighbors {
        let list = visibleImages
        let idx = visibleIndex
        guard selectedImageID != nil, list.count > 1, idx >= 0 else { return ImageNeighbors() }
        func url(delta: Int) -> URL? {
            guard let target = ImageNavigation.nextIndex(
                current: idx, count: list.count, delta: delta, wrap: wrapNavigation
            ), target != idx else { return nil }
            return list[target].url
        }
        return ImageNeighbors(previous: url(delta: -1), next: url(delta: 1))
    }

    var currentIndex: Int {
        guard let id = selectedImageID else { return -1 }
        return images.firstIndex { $0.id == id } ?? -1
    }

    // MARK: - 文件夹内快速过滤

    /// 缩略图网格的临时过滤词(空白分隔多词,AND)。空串 = 不过滤。
    ///
    /// **刻意不落盘**:它是"当下找一张图"的临时手段,粘到下次启动只会让人困惑。
    /// 只能通过 `setFilter` 改 —— 改过滤词必须顺手把被筛掉的选中项挪回来,
    /// 不能指望每个调用方都记得。
    private(set) var filterText = "" {
        didSet { rebuildVisibleImages() }
    }

    /// 缩略图过滤框是否正在输入。
    ///
    /// 主窗口此前没有任何文本输入,所以菜单里那批**裸键**快捷键(i / f / c / d / 空格 …)
    /// 从来没有和输入冲突过。过滤框是第一个输入框,它一拿到焦点就必须让那些键让路,
    /// 否则用户敲 "i" 会切信息面板、敲 "c" 会进裁切、⌘⌫ 会去废纸篓删文件。
    var isTextInputFocused = false

    /// 网格实际展示的序列(= `images` 按过滤词筛过)。缓存存储属性,避免单次渲染期重复过滤。
    ///
    /// `images` 本身**绝不动**:它同时喂着文件夹计数、隐藏/删除、排序与选中记忆,
    /// 就地改写会连累一圈。浏览类操作(上/下一张、预解码、幻灯片、拼版打印)
    /// 一律改走这里。
    private(set) var visibleImages: [ImageFile] = []

    private func rebuildVisibleImages() {
        visibleImages = ImageFilter.apply(to: images, query: filterText)
    }

    /// 当前选中项在 `visibleImages` 中的位置;不在其中(或没选中)返回 -1。
    var visibleIndex: Int {
        guard let id = selectedImageID else { return -1 }
        return visibleImages.firstIndex { $0.id == id } ?? -1
    }

    var isFiltering: Bool { !ImageFilter.terms(in: filterText).isEmpty }

    /// 更新过滤词,并把被筛掉的选中项收拢到第一个可见项。
    ///
    /// 过滤词一张都匹配不上时**保留原选中不动** —— 网格显示"无匹配",
    /// 画布继续显示原来那张,而不是突然空屏。
    func setFilter(_ text: String) {
        guard text != filterText else { return }
        filterText = text
        pruneMultiSelection()
        let list = visibleImages
        guard let first = list.first else { return }
        if let id = selectedImageID, list.contains(where: { $0.id == id }) { return }
        setSelectedImage(first.id)
        prefetchNeighbors()
    }

    func clearFilter() {
        setFilter("")
    }

    var selectedFolder: FolderNode? { node(id: selectedFolderID) }

    // MARK: - 打开 / 选择

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.title = L10n.openFolderTitle
        panel.message = L10n.openFolderMessage
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openFolder(url)
    }

    func openFolder(_ url: URL, prefer: URL? = nil) {
        isSingleImageMode = false
        singleImageSourceFolder = nil
        selectFolder(ensureRoot(url), prefer: prefer)
        recentFolders = RecentFolders.remember(url)
        revealSidebar()
    }

    /// 从最近记录打开。路径不在则剔除并提示。
    func openRecentFolder(_ url: URL) {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            openFolder(url)
            return
        }
        recentFolders = RecentFolders.remove(url)
        let alert = NSAlert()
        alert.messageText = "找不到该文件夹"
        alert.informativeText = "“\(url.lastPathComponent)” 已从最近记录中移除。"
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    func clearRecentFolders() {
        RecentFolders.clear()
        recentFolders = []
    }

    /// 打开外部图片文件（单张/少量）：默认仅加载所选图，侧边提示按需加载同目录其余图片
    func revealExternalImage(_ url: URL) {
        revealExternalImages([url])
    }

    func revealExternalImages(_ urls: [URL]) {
        let imageURLs = urls.filter { ImageDiscovery.isImageFile($0) }
            .map { $0.standardizedFileURL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
        guard !imageURLs.isEmpty else { return }
        revealSidebar()
        // 统一用 standardized，便于去重与比较
        let unique = ImageDiscovery.sorted(
            Array(Set(imageURLs)),
            by: ImageSortPreference(key: .name, direction: sortPreference.direction)
        )
        // 是否同目录
        let firstFolder = unique[0].deletingLastPathComponent().standardizedFileURL
        let sameFolder = unique.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == firstFolder }

        // 同路径已打开时的增量/跳转逻辑。
        // 全量扫盘(目录枚举 + 并行类型判定)不能在主线程做——双击单图/拖入同目录图
        // 都会走到这里,大文件夹会让 UI 卡住;扫描在后台完成后回主线程执行分支。
        if sameFolder {
            folderScanGeneration += 1
            let scanGen = folderScanGeneration
            let pref = sortPreference
            Task { @MainActor in
                let allImages = await Task.detached(priority: .userInitiated) {
                    ImageDiscovery.images(in: firstFolder, sortedBy: pref)
                }.value
                guard self.folderScanGeneration == scanGen else { return }
                self.applySameFolderReveal(unique: unique, firstFolder: firstFolder, allImages: allImages)
            }
            return
        }
        // 非同目录多选：作为临时虚拟相册（不关联文件夹，仅展示所选）
        if unique.count > 1 && !sameFolder {
            // 仍需一个根用于侧栏展示，选首图所在目录为关联目录但不自动加载
            stopFolderWatch()
            let node = ensureRoot(firstFolder)
            selectedFolderID = node.id
            listedFolder = nil
            isSingleImageMode = true
            singleImageSourceFolder = nil
            ThumbnailProvider.shared.cancelAll()
            DisplayImageCache.shared.cancelAll()
            images = unique.map { ImageFile(id: $0) }
            if let first = images.first?.id { setSelectedImage(first) }
            prefetchNeighbors()
            return
        }
        // 回退：同目录且已全选 / 单张且目录仅一张 → 直接走文件夹全量
        isSingleImageMode = false
        singleImageSourceFolder = nil
        openFolder(firstFolder, prefer: unique.first)
    }

    /// 同目录外部打开的三个分支:增量合并 / 已全量直接跳转 / 首次进入单图模式。
    /// 只做状态修改;扫盘由调用方在后台完成后传入 allImages。
    private func applySameFolderReveal(unique: [URL], firstFolder: URL, allImages: [ImageFile]) {
        rememberFolderCount(firstFolder, allImages.count)
        let hidden = hiddenByFolder[standardized(firstFolder)] ?? []
        let filteredAll = allImages.filter { !hidden.contains(standardized($0.url)) }
        let filteredSet = Set(filteredAll.map { $0.id })
        let currentSet = Set(images.map { $0.id })
        let isSameFolderAlreadyOpen = selectedFolder?.url.standardizedFileURL == firstFolder || roots.contains(where: { $0.url.standardizedFileURL == firstFolder })

        // 情况1：已在单图模式且同目录 -> 合并保留已打开的，新增本次选择
        if isSingleImageMode, let src = singleImageSourceFolder, src.standardizedFileURL == firstFolder {
            var combinedSet = currentSet
            for u in unique { combinedSet.insert(u) }
            // 若合并后已全量，且原本就是该目录的单图模式，则直接展示新图（保留已打开的）
            if combinedSet == filteredSet {
                // 已全量：退出单图模式并全量展示，直接跳转
                isSingleImageMode = false
                singleImageSourceFolder = nil
                filterText = ""
                let node = ensureRoot(firstFolder)
                selectedFolderID = node.id
                listedFolder = standardized(firstFolder)
                startFolderWatch(firstFolder)
                ThumbnailProvider.shared.cancelAll()
                DisplayImageCache.shared.cancelAll()
                images = filteredAll
                if let target = unique.first(where: { filteredSet.contains($0) }) {
                    selectImage(target)
                } else if let first = unique.first {
                    selectImage(first)
                }
                return
            }
            // 未全量：合并后仍保持单图模式，保留之前已打开的
            let combined = ImageDiscovery.sorted(Array(combinedSet), by: sortPreference).map { ImageFile(id: $0) }
            let node = ensureRoot(firstFolder)
            selectedFolderID = node.id
            // 保持单图模式
            isSingleImageMode = true
            singleImageSourceFolder = firstFolder
            ThumbnailProvider.shared.cancelAll()
            DisplayImageCache.shared.cancelAll()
            images = combined
            // 跳转到本次新打开的首张（若已在列表则选中它）
            if let target = unique.first, combinedSet.contains(target) {
                setSelectedImage(target)
                lastStepDirection = 0
                selectionMemory[standardized(firstFolder)] = target
            } else if let first = combined.first?.id {
                setSelectedImage(first)
            }
            prefetchNeighbors()
            return
        }

        // 情况2：已在全量模式且同目录已全量展示 -> 直接跳转
        if !isSingleImageMode, isSameFolderAlreadyOpen, currentSet == filteredSet, let target = unique.first, filteredSet.contains(target) {
            // 确保选中该文件夹
            if let node = roots.first(where: { $0.url.standardizedFileURL == firstFolder }) {
                selectedFolderID = node.id
            } else {
                let node = ensureRoot(firstFolder)
                selectedFolderID = node.id
            }
            // 直接选中目标图
            if images.contains(where: { $0.id == target }) {
                selectImage(target)
            } else {
                // 理论上已全量不应走到这里，兜底全量后选中
                isSingleImageMode = false
                singleImageSourceFolder = nil
                let node = ensureRoot(firstFolder)
                selectedFolderID = node.id
                images = filteredAll
                selectImage(target)
            }
            return
        }

        // 情况3：同目录但尚未全量，且本次非增量单图模式 -> 首次进入单图模式
        if filteredAll.count > unique.count {
            stopFolderWatch()
            let node = ensureRoot(firstFolder)
            selectedFolderID = node.id
            listedFolder = standardized(firstFolder)
            isSingleImageMode = true
            singleImageSourceFolder = firstFolder
            ThumbnailProvider.shared.cancelAll()
            DisplayImageCache.shared.cancelAll()
            images = unique.map { ImageFile(id: $0) }
            if let first = images.first?.id { setSelectedImage(first) }
            if let sel = selectedImageID { selectionMemory[standardized(firstFolder)] = sel }
            prefetchNeighbors()
            return
        }

        // 回退：同目录且已全选 / 单张且目录仅一张 → 直接走文件夹全量
        isSingleImageMode = false
        singleImageSourceFolder = nil
        openFolder(firstFolder, prefer: unique.first)
    }

    /// 单图模式下，按需加载同目录所有图片
    func loadAllFromCurrentFolder() {
        guard isSingleImageMode, let folder = singleImageSourceFolder else { return }
        let current = selectedImageID
        isSingleImageMode = false
        singleImageSourceFolder = nil
        let node = ensureRoot(folder)
        selectFolder(node, prefer: current)
    }

    func selectFolder(_ node: FolderNode, prefer: URL? = nil) {
        selectedFolderID = node.id
        isSingleImageMode = false
        singleImageSourceFolder = nil
        // 换文件夹就丢掉过滤词:留着它很可能把新文件夹筛成空网格,让人以为图没了。
        // 直接改字段而不是走 setFilter —— 此时新文件夹还没扫,visibleImages 还是旧的。
        filterText = ""
        let key = standardized(node.url)
        if let prefer {
            selectionMemory[key] = standardized(prefer)
        }
        ThumbnailProvider.shared.cancelAll()
        DisplayImageCache.shared.cancelAll()
        startFolderWatch(node.url)

        // 切到别的夹立刻清空,避免缩略图还显示上一夹;同一夹刷新则保留到新列表到达。
        // 编辑中不清空,否则 currentImage 变 nil 会把 EditView 卸掉却留下 isEditing。
        if listedFolder != key {
            listedFolder = key
            clearMultiSelection()
            if !isEditing {
                images = []
                selectedImageID = nil
                displayInfo = DisplayImageInfo()
            }
        }

        folderScanGeneration += 1
        let gen = folderScanGeneration
        folderScanning = true
        let remembered = selectionMemory[key]

        Task { @MainActor in
            let urls = await Task.detached(priority: .userInitiated) {
                ImageDiscovery.imageURLs(in: key)
            }.value
            guard FolderListing.shouldApply(
                scanGeneration: gen,
                currentGeneration: self.folderScanGeneration,
                scanned: key,
                selected: self.selectedFolder?.url
            ) else {
                if gen == self.folderScanGeneration {
                    self.folderScanning = false
                }
                return
            }

            self.rememberFolderCount(key, urls.count)
            let onDisk = Set(urls.map { $0.standardizedFileURL })
            self.applyPrunedHidden(folder: key, onDisk: onDisk)
            let hiddenNow = self.hiddenByFolder[key] ?? []
            let visible = FolderListing.excludingHidden(urls, hidden: hiddenNow)
            self.listedFolder = key
            self.folderScanning = false
            self.applySortedURLs(visible, remembered: remembered)
        }
    }

        /// 直选图片的所有路径统一走这里:切到不同图时丢弃当前图的旋转显示态
    func setSelectedImage(_ id: ImageFile.ID) {
        if selectedImageID != id {
            rotationCount = 0
            isDisplayRotated = false
        }
        selectedImageID = id
    }

    func selectImage(_ id: ImageFile.ID, direction: Int = 0) {
        guard images.contains(where: { $0.id == id }) else { return }
        setSelectedImage(id)
        lastStepDirection = direction
        if let folder = selectedFolder?.url {
            selectionMemory[standardized(folder)] = standardized(id)
        }
        prefetchNeighbors()
    }

    /// 步进切换;循环由 wrapNavigation 控制。
    /// 播放中每次成功步进都会重排计时(计时到点走这里,手动 ←/→ 也走这里,
    /// 因此手动切图天然重置计时);不循环时到达端点则停在当前张并转为暂停。
    /// 走 `visibleImages`:过滤生效时只在可见项之间走。
    func step(_ delta: Int) {
        let list = visibleImages
        guard !list.isEmpty else { return }
        let current = visibleIndex
        if current < 0 {
            selectImage(list[0].id, direction: delta)
            rescheduleSlideshowAfterStep()
            return
        }
        guard let idx = ImageNavigation.nextIndex(
            current: current, count: list.count, delta: delta, wrap: wrapNavigation
        ), idx != current else {
            if isSlideshowActive { pauseSlideshow() }
            return
        }
        lastStepDirection = delta > 0 ? 1 : (delta < 0 ? -1 : 0)
        selectImage(list[idx].id, direction: lastStepDirection)
        rescheduleSlideshowAfterStep()
    }

    private func rescheduleSlideshowAfterStep() {
        guard isSlideshowActive, !isSlideshowPaused else { return }
        scheduleSlideshowTick()
    }

    func canStep(_ delta: Int) -> Bool {
        let list = visibleImages
        let current = visibleIndex
        guard let idx = ImageNavigation.nextIndex(
            current: current, count: list.count, delta: delta, wrap: wrapNavigation
        ) else { return false }
        return idx != current
    }

    func applySortPreference(_ preference: ImageSortPreference) {
        guard preference != sortPreference else { return }
        sortPreference = preference
        guard !images.isEmpty else { return }
        applySortedURLs(images.map(\.url), remembered: selectedImageID)
    }

    /// 同步排出即时序(文件名/时间/大小);拍摄时间先按文件名显示,后台读 EXIF 再重排。
    private func applySortedURLs(_ urls: [URL], remembered: URL?) {
        sortGeneration += 1
        let gen = sortGeneration
        let pref = sortPreference

        func finish(_ files: [ImageFile], preferredSelection: URL?) {
            images = files
            pruneMultiSelection()
            if images.isEmpty {
                selectedImageID = nil
                if let folder = selectedFolder?.url {
                    selectionMemory.removeValue(forKey: standardized(folder))
                }
                return
            }
            if let target = preferredSelection,
               let matched = images.first(where: { standardized($0.id) == standardized(target) }) {
                setSelectedImage(matched.id)
            } else if selectedImageID == nil || !images.contains(where: { $0.id == selectedImageID }) {
                if let first = images.first?.id { setSelectedImage(first) }
            }
            if let sel = selectedImageID, let folder = selectedFolder?.url {
                selectionMemory[standardized(folder)] = standardized(sel)
            }
            prefetchNeighbors()
        }

        if pref.key == .captured {
            let namePref = ImageSortPreference(key: .name, direction: pref.direction)
            finish(ImageDiscovery.sorted(urls, by: namePref).map { ImageFile(id: $0) }, preferredSelection: remembered)
            Task { [weak self] in
                let sorted = await Task.detached(priority: .utility) {
                    ImageDiscovery.sorted(urls, by: pref)
                }.value
                await MainActor.run {
                    guard let self, self.sortGeneration == gen else { return }
                    // 使用最新的选中项，避免异步 EXIF 排序完成时把用户刚切的新图弹回旧图
                    finish(sorted.map { ImageFile(id: $0) }, preferredSelection: self.selectedImageID ?? remembered)
                }
            }
        } else {
            finish(ImageDiscovery.sorted(urls, by: pref).map { ImageFile(id: $0) }, preferredSelection: remembered)
        }
    }

    /// 重扫当前文件夹。隐藏集合保留;磁盘上已消失的 hidden 条目在扫盘完成后剔除。
    func refreshCurrentFolder() {
        guard let node = selectedFolder else { return }
        folderImageCountCache.removeValue(forKey: standardized(node.url))
        selectFolder(node)
    }

    private func applyPrunedHidden(folder: URL, onDisk: Set<URL>) {
        let key = standardized(folder)
        guard let hidden = hiddenByFolder[key] else { return }
        let pruned = FolderListing.pruneHidden(hidden, onDisk: onDisk)
        if pruned.isEmpty {
            hiddenByFolder.removeValue(forKey: key)
            hiddenByFolderOrder.removeAll { $0 == key }
        } else {
            hiddenByFolder[key] = pruned
        }
    }

    private func startFolderWatch(_ url: URL) {
        let key = standardized(url)
        if watchedFolder == key, folderWatch != nil { return }
        stopFolderWatch()
        watchedFolder = key
        var fd: Int32 = -1
        key.withUnsafeFileSystemRepresentation { ptr in
            guard let ptr else { return }
            fd = Darwin.open(ptr, O_EVTONLY)
        }
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.scheduleFolderRefreshFromWatch()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        source.resume()
        folderWatch = source
    }

    private func stopFolderWatch() {
        folderWatch?.cancel()
        folderWatch = nil
        watchedFolder = nil
    }

    private func scheduleFolderRefreshFromWatch() {
        folderWatchGeneration += 1
        let gen = folderWatchGeneration
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard gen == self.folderWatchGeneration else { return }
            if self.isEditing {
                self.folderWatchPending = true
                return
            }
            self.refreshCurrentFolder()
        }
    }

    // MARK: - 文件夹树

    func ensureChildren(of node: FolderNode) {
        guard !node.childrenLoaded else { return }
        node.childrenLoaded = true
        let url = node.url
        let nextDepth = node.depth + 1
        Task { @MainActor in
            let subfolders = await Task.detached(priority: .userInitiated) {
                ImageDiscovery.subfolders(in: url)
            }.value
            node.children = subfolders.map { FolderNode(url: $0, depth: nextDepth) }
        }
    }

    func removeRoot(id: FolderNode.ID) {
        roots.removeAll { $0.id == id }
        if roots.isEmpty {
            sidebarVisible = false
        }
        // 移除根目录时，若当前选中的是该根或其任意子目录（已在树中找不到），一并清理状态与监听
        guard selectedFolderID == id || (selectedFolderID != nil && node(id: selectedFolderID) == nil) else { return }
        selectedFolderID = nil
        listedFolder = nil
        isSingleImageMode = false
        singleImageSourceFolder = nil
        clearMultiSelection()
        images = []
        selectedImageID = nil
        if let first = roots.first {
            selectFolder(first)
        } else {
            stopFolderWatch()
        }
    }

    func node(id: FolderNode.ID?) -> FolderNode? {
        guard let id else { return nil }
        return findNode(in: roots, id: id)
    }

    private func findNode(in nodes: [FolderNode], id: FolderNode.ID) -> FolderNode? {
        for n in nodes {
            if n.id == id { return n }
            if let found = findNode(in: n.children, id: id) { return found }
        }
        return nil
    }

    // MARK: - 画布交互指令

    func requestZoom(_ action: ZoomAction) {
        zoomToken += 1
        zoomRequest = (action, zoomToken)
    }

    func requestPrint() {
        guard currentImage != nil else { return }
        printRequestToken += 1
    }

    /// 打开「拼版打印」选项弹层。
    func requestContactSheet() {
        guard currentImage != nil else { return }
        contactSheetRequestToken += 1
    }

    /// 拼版打印的候选集:当前图起、按浏览顺序连续排列(跟随过滤词)。
    /// 没有选中项时退化为整个可见序列(与 `visibleIndex < 0` 的语义一致)。
    var imagesFromCurrent: [ImageFile] {
        let list = visibleImages
        let idx = visibleIndex
        guard selectedImageID != nil, !list.isEmpty, idx >= 0 else { return list }
        return Array(list[idx...])
    }

    func requestCrop() {
        beginEdit(tool: .crop)
        cropRequestToken += 1
    }

    /// 标记编辑器(文字/画笔/马赛克);与裁切共用主窗口编辑模式
    func requestMarkup() {
        beginEdit(tool: .text)
        markupRequestToken += 1
    }

    /// 顶栏编辑按钮:未编辑则展开工具条,已编辑则退出。
    func toggleEditing() {
        if isEditing {
            endEditing()
        } else {
            beginEdit(tool: .crop)
        }
    }

    func beginEdit(tool: EditTool) {
        guard currentImage != nil else { return }
        editTool = tool
        guard !isEditing else { return }
        isEditing = true
        isModalPresented = true
        if isSlideshowActive { pauseSlideshow() }
    }

    func endEditing() {
        isEditing = false
        isModalPresented = false
        isTextDraftActive = false
        editHasSelection = false
        if folderWatchPending {
            folderWatchPending = false
            refreshCurrentFolder()
        }
    }

    // MARK: - 缩略图右键操作(复制 / 隐藏 / 删除)

    /// 复制图片:先同步写入文件引用(Finder 粘贴立即可用),再后台异步补写图像数据
    /// (富文本/聊天应用粘贴得到图像),避免 40MP 大图在主线程同步转 TIFF 造成卡顿。
    func copyImageToPasteboard(_ id: ImageFile.ID) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([id as NSURL])
        let expectedChangeCount = pasteboard.changeCount
        Task.detached(priority: .userInitiated) {
            guard let image = NSImage(contentsOf: id),
                  let tiff = image.tiffRepresentation else { return }
            await MainActor.run {
                let pb = NSPasteboard.general
                guard pb.changeCount == expectedChangeCount else { return }
                pb.addTypes([.tiff], owner: nil)
                pb.setData(tiff, forType: .tiff)
            }
        }
    }

    // MARK: - 浏览态单图操作(「图片」菜单 D2 快捷键的落点)

    /// 菜单门禁:有当前图,且不在模态/编辑态。
    var canActOnCurrentImage: Bool {
        currentImage != nil && !isModalPresented
    }

    /// ⌘C 复制图片:浏览态可用;编辑中只有没选中标注、且不在打字时才可用。
    var canCopyCurrentImage: Bool {
        guard currentImage != nil, !isTextDraftActive else { return false }
        if isEditing { return !editHasSelection }
        return !isModalPresented
    }

    func copyCurrentImage() {
        guard let id = currentImage?.id else { return }
        copyImageToPasteboard(id)
    }

    func hideCurrentImage() {
        guard let id = currentImage?.id else { return }
        hideImage(id)
    }

    /// 走 `deleteImage`:里面有废纸篓确认弹窗,⌘⌫ 不该比右键菜单更"顺手"地删文件。
    func deleteCurrentImage() {
        guard let id = currentImage?.id else { return }
        deleteImage(id)
    }

    func revealCurrentInFinder() {
        guard let url = currentImage?.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// 隐藏图片:仅从当前浏览列表移除,文件保留在磁盘
    func hideImage(_ id: ImageFile.ID) {
        guard let folder = selectedFolder?.url,
              images.contains(where: { $0.id == id }) else { return }
        rememberHidden(folder: folder, id: id)
        removeFromImages(id)
    }

    /// 图片移入废纸篓后的回调（供外部清理 AnnotationStore 脏编辑会话）
    var onImageDeleted: ((URL) -> Void)?

    /// 删除图片:移到废纸篓(可从 Finder 恢复);失败时弹窗说明并保留在列表
    func deleteImage(_ id: ImageFile.ID) {
        guard images.contains(where: { $0.id == id }) else { return }
        // 右键菜单里的破坏性操作,先确认,避免误触
        let confirm = NSAlert()
        confirm.messageText = "要把“\(id.lastPathComponent)”移到废纸篓吗?"
        confirm.informativeText = "可以从废纸篓恢复。"
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: "移到废纸篓")
        confirm.addButton(withTitle: "取消")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        do {
            try FileManager.default.trashItem(at: id, resultingItemURL: nil)
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法将“\(id.lastPathComponent)”移到废纸篓"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return
        }
        onImageDeleted?(id)
        if let folder = selectedFolder?.url {
            let key = standardized(folder)
            if let count = folderImageCountCache[key] {
                folderImageCountCache[key] = max(0, count - 1)
            }
        }
        removeFromImages(id)
    }

    /// 从浏览列表移除一张图;若被移除的是当前图,选中同位置的后继项（过滤态优先在可见项中选后继）
    private func removeFromImages(_ id: ImageFile.ID) {
        guard let index = images.firstIndex(where: { $0.id == id }) else { return }
        // 递增 sortGeneration 防止在飞的异步 EXIF 排序把已删/已隐藏图片复活写回
        sortGeneration += 1
        selectedImageIDs.remove(id)
        if selectionAnchorID == id { selectionAnchorID = nil }
        let wasSelected = selectedImageID == id
        let visibleBefore = isFiltering ? visibleImages : []
        let visibleIdxBefore = isFiltering ? visibleBefore.firstIndex(where: { $0.id == id }) : nil
        images.remove(at: index)
        guard wasSelected else { return }
        if images.isEmpty {
            selectedImageID = nil
            // 编辑中删掉最后一张图:必须退出编辑态,否则 isModalPresented 卡死全部门禁
            if isEditing { endEditing() }
        } else if isFiltering {
            let remainingVisible = visibleImages
            if let vIdx = visibleIdxBefore, !remainingVisible.isEmpty {
                selectImage(remainingVisible[min(vIdx, remainingVisible.count - 1)].id)
            } else if let firstVisible = remainingVisible.first {
                selectImage(firstVisible.id)
            } else {
                selectedImageID = nil
                if isEditing { endEditing() }
            }
        } else {
            selectImage(images[min(index, images.count - 1)].id)
        }
        if let folder = selectedFolder?.url {
            let key = standardized(folder)
            if let sel = selectedImageID { selectionMemory[key] = standardized(sel) }
            else { selectionMemory.removeValue(forKey: key) }
        }
    }

    // MARK: - 私有

    private func ensureRoot(_ url: URL) -> FolderNode {
        let std = url.standardizedFileURL
        if let existing = roots.first(where: { $0.url.standardizedFileURL == std }) {
            return existing
        }
        let node = FolderNode(url: url, depth: 0)
        roots.append(node)
        return node
    }

    /// 预取相邻图片缩略图,切换零等待
    private func prefetchNeighbors() {
        let around: [URL] = [-2, -1, 1, 2].compactMap { offset in
            let idx = currentIndex + offset
            guard images.indices.contains(idx) else { return nil }
            return images[idx].url
        }
        guard !around.isEmpty else { return }
        Task.detached(priority: .utility) {
            for url in around {
                _ = await ThumbnailProvider.shared.asyncThumbnail(for: url, maxPixel: 180)
            }
        }
    }
}
