import SwiftUI

/// 边栏下半区:当前文件夹的缩略图网格(异步加载、当前项高亮、切换跟随滚动)
struct ThumbnailGridView: View {

    @Environment(FolderStore.self) private var store
    @Environment(AnnotationStore.self) private var annotationStore
    /// 是否处于向上扩展态(由 SidebarView 持有,联动压缩文件夹树)
    @Binding var expanded: Bool
    @State private var headerHovering = false
    /// 过滤框焦点。写回 `store.isTextInputFocused`,让菜单里的裸键快捷键整体让路。
    @FocusState private var filterFocused: Bool
    @AppStorage(ImageSortKey.storageKey) private var sortKey = ImageSortKey.defaultValue
    @AppStorage(ImageSortDirection.storageKey) private var sortDirection = ImageSortDirection.defaultValue

    private let columns = [GridItem(.adaptive(minimum: 72, maximum: 120), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 左:标题+计数一组;右:恢复链接与箭头。整行可点切换展开
            HStack(spacing: 8) {
                Text(filterHeaderText)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                if store.folderScanning {
                    ProgressView()
                        .controlSize(.mini)
                }
                Spacer()
                if store.hiddenCountInCurrentFolder > 0 {
                    Menu {
                        ForEach(store.hiddenFilesInCurrentFolder, id: \.self) { url in
                            Button(url.lastPathComponent) {
                                store.unhideImage(url)
                            }
                        }
                        Divider()
                        Button("全部恢复") {
                            store.unhideAllInCurrentFolder()
                        }
                    } label: {
                        Text("已隐藏 \(store.hiddenCountInCurrentFolder)")
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .foregroundStyle(Color.accentColor)
                    .help("显示被隐藏的图片,或全部恢复")
                }
                if !store.images.isEmpty {
                    Button {
                        store.toggleMultiSelectMode()
                    } label: {
                        Image(systemName: store.isMultiSelectActive ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(store.isMultiSelectActive ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(store.isMultiSelectActive ? "退出多选模式" : "多选图片（也可 ⌘ 点选 / ⇧ 连选）")
                    sortMenuButton
                }
                Image(systemName: expanded ? "chevron.down" : "chevron.up")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(headerHovering ? Color.primary : Color.secondary)
            }
            .contentShape(Rectangle())
            .onHover { headerHovering = $0 }
            .onTapGesture { expanded.toggle() }
            .help(expanded ? "复原缩略图区域" : "扩大缩略图区域")
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            // 整行 hover 反馈:暗示"这一行是开关",而非只有箭头可点;高亮吃满内边距,外留 4pt
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(headerHovering ? 0.05 : 0))
            )
            .padding(.horizontal, 4)

            if !store.images.isEmpty { filterField }

            if store.folderScanning && store.images.isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.images.isEmpty {
                // 空态:一张虚线描边的“空缩略图”占位;已选文件夹但无图时才补文字说明
                VStack(spacing: 10) {
                    EmptyThumbnailPlaceholder()
                    if store.selectedFolder != nil {
                        Text("此文件夹没有图片")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.visibleImages.isEmpty {
                noMatchView
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(Array(store.visibleImages.enumerated()), id: \.element.id) { idx, file in
                                let isMultiSelected = store.selectedImageIDs.contains(file.id)
                                ThumbCell(
                                    file: file,
                                    isCurrent: file.id == store.selectedImageID,
                                    isMultiSelected: isMultiSelected,
                                    showCheckBadge: store.isMultiSelectActive,
                                    isVisible: idx < 30,
                                    revision: store.imageRevision(for: file.url),
                                    hasUnsavedEdit: annotationStore.hasSession(for: file.url)
                                )
                                    .id(file.id)
                                    .onTapGesture {
                                        store.handleThumbnailClick(file.id, modifiers: NSEvent.modifierFlags)
                                    }
                                    .contextMenu {
                                        if store.hasMultiSelection && isMultiSelected {
                                            let count = store.orderedSelectedImages.count
                                            Button {
                                                store.requestPrint()
                                            } label: {
                                                Label("打印已选 \(count) 张…", systemImage: "printer")
                                            }
                                            Button {
                                                store.requestContactSheet()
                                            } label: {
                                                Label("拼版打印已选 \(count) 张…", systemImage: "square.grid.2x2")
                                            }
                                            Button {
                                                store.clearMultiSelection()
                                            } label: {
                                                Label("取消多选", systemImage: "xmark.circle")
                                            }
                                            Divider()
                                        }
                                        Button {
                                            store.copyImageToPasteboard(file.id)
                                        } label: {
                                            Label("复制图片", systemImage: "doc.on.doc")
                                        }
                                        ShareLink(item: file.url) {
                                            Label("共享…", systemImage: "square.and.arrow.up")
                                        }
                                        Button {
                                            store.hideImage(file.id)
                                        } label: {
                                            Label("隐藏", systemImage: "eye.slash")
                                        }
                                        Divider()
                                        Button(role: .destructive) {
                                            store.deleteImage(file.id)
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                        .padding(12)
                    }
                    .onChange(of: store.selectedImageID) { _, id in
                        guard let id else { return }
                        withAnimation(.easeInOut(duration: 0.18)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }
            if store.isMultiSelectActive {
                multiSelectBar
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// 多选底部紧凑操作条：显示已选张数、全选、打印、拼版打印与退出多选。
    private var multiSelectBar: some View {
        let selectedCount = store.orderedSelectedImages.count
        let allSelected = !store.visibleImages.isEmpty && selectedCount == store.visibleImages.count
        return VStack(spacing: 6) {
            Divider()
            HStack(spacing: 6) {
                Text("已选 \(selectedCount) 张")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button(allSelected ? "取消全选" : "全选") {
                    if allSelected {
                        store.clearMultiSelection()
                        store.isMultiSelectMode = true
                    } else {
                        store.selectAllVisibleImages()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(Color.accentColor)
                .disabled(store.visibleImages.isEmpty)
                Button {
                    store.clearMultiSelection()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("退出多选")
            }
            HStack(spacing: 6) {
                Button {
                    store.requestPrint()
                } label: {
                    Label("打印", systemImage: "printer")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(selectedCount == 0 || store.isModalPresented)
                .help(selectedCount > 1 ? "一图一页打印已选 \(selectedCount) 张 (⌘P)" : "打印选中图片 (⌘P)")

                Button {
                    store.requestContactSheet()
                } label: {
                    Label("拼版", systemImage: "square.grid.2x2")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .disabled(selectedCount < 2 || store.isModalPresented)
                .help("将已选 \(selectedCount) 张排入拼版打印 (⇧⌘P)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    /// 标题计数:过滤中显示「可见/总数」,一眼看出被筛掉了多少。
    private var filterHeaderText: String {
        store.isFiltering
            ? "缩略图 · \(store.visibleImages.count)/\(store.images.count)"
            : "缩略图 · \(store.images.count)"
    }

    /// 快捷排序下拉菜单(直接写回 AppStorage,与偏好设置双向同步)
    private var sortMenuButton: some View {
        Menu {
            ForEach(ImageSortKey.allCases) { key in
                Button {
                    sortKey = key
                } label: {
                    if sortKey == key {
                        Label(key.label, systemImage: "checkmark")
                    } else {
                        Text(key.label)
                    }
                }
            }
            Divider()
            ForEach(ImageSortDirection.allCases) { dir in
                Button {
                    sortDirection = dir
                } label: {
                    if sortDirection == dir {
                        Label(dir.label, systemImage: "checkmark")
                    } else {
                        Text(dir.label)
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("排序: \(sortKey.label) · \(sortDirection.label)")
    }

    /// 过滤输入框。绑定走 `store.setFilter` 而不是直接写字段 ——
    /// 改过滤词必须顺手收拢被筛掉的选中项,这个不变式由 store 自己守。
    private var filterField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            TextField("过滤文件名", text: Binding(
                get: { store.filterText },
                set: { store.setFilter($0) }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 11))
            .focused($filterFocused)
            if store.isFiltering {
                Button {
                    store.clearFilter()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清除过滤")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
        .onChange(of: filterFocused) { _, focused in
            store.isTextInputFocused = focused
        }
        .onChange(of: store.filterFocusToken) { _, _ in
            filterFocused = true
        }
        .onExitCommand { filterFocused = false }
        .onDisappear {
            // 侧栏收起、切到编辑态、文件夹清空都会让这个输入框消失,
            // 而焦点回调不一定再触发一次 —— 别把"正在输入"留成 true 把菜单全锁死。
            if store.isTextInputFocused { store.isTextInputFocused = false }
        }
        .padding(.horizontal, 12)
        // 顶上留一拍:标题行自带 6pt 底内边距,不加这个过滤框会贴着标题行的 hover 高亮
        .padding(.top, 6)
        .padding(.bottom, 6)
    }

    /// 过滤词一个都没匹配上。此时**画布仍显示原来那张图**(store 保留选中不动),
    /// 所以这里只是网格的局部空态,不是"文件夹空了"。
    private var noMatchView: some View {
        VStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text("没有匹配「\(store.filterText)」的图片")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Button("清除过滤") { store.clearFilter() }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 空缩略图占位:虚线圆角框 + 淡色图片图标,尺寸与缩略图格子一致
private struct EmptyThumbnailPlaceholder: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color.primary.opacity(0.05))
            .overlay(
                Image(systemName: "photo")
                    .font(.system(size: 20))
                    .foregroundStyle(.tertiary)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.primary.opacity(0.14),
                                  style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            .frame(width: 96, height: 76)
    }
}

/// 扁平小胶囊按钮:固定 28×16(与 callout 文字行高一致),半透明底 + 细描边
struct FlatPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.primary.opacity(0.7))
            .frame(width: 42, height: 16)
            .background(Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.16 : 0.08)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeInOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct ThumbCell: View {

    let file: ImageFile
    let isCurrent: Bool
    var isMultiSelected: Bool = false
    var showCheckBadge: Bool = false
    var isVisible: Bool = false
    var revision: Int = 0
    var hasUnsavedEdit: Bool = false
    @State private var thumb: NSImage?
    /// 解码失败标记。不记这个的话 thumb 永远是 nil,
    /// .task(id:) 只在 id 变化时重跑,失败项会永远卡在转圈。
    @State private var failed = false
    @State private var loadedRevision = -1

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let thumb {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)   // 完整显示整张图,不裁切
                        .padding(2)
                } else if failed {
                    // 权限受限 / 文件损坏 / 无法解码的 RAW 会走到这里
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 16))
                        .foregroundStyle(.tertiary)
                } else {
                    ZStack {
                        Rectangle().fill(.quaternary)
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .frame(height: 76)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(
                        isMultiSelected ? Color.accentColor : (isCurrent ? Color.accentColor : .clear),
                        lineWidth: isMultiSelected || isCurrent ? 2.5 : 0
                    )
            )
            .overlay(alignment: .topLeading) {
                if showCheckBadge {
                    ZStack {
                        Circle()
                            .fill(isMultiSelected ? Color.accentColor : Color.black.opacity(0.35))
                            .frame(width: 16, height: 16)
                        Circle()
                            .strokeBorder(Color.white.opacity(0.9), lineWidth: 1.2)
                            .frame(width: 16, height: 16)
                        if isMultiSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(4)
                }
            }
            .overlay(alignment: .topTrailing) {
                if hasUnsavedEdit {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1))
                        .padding(5)
                        .help("有尚未导出的编辑")
                }
            }

            Text(file.name)
                .font(.system(size: 10))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle((isCurrent || isMultiSelected) ? .primary : .secondary)
        }
        .padding(5)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isMultiSelected
                      ? Color.accentColor.opacity(0.20)
                      : (isCurrent ? Color.accentColor.opacity(0.15) : Color.clear))
        )
        .contentShape(Rectangle())
        .task(id: "\(file.id.path)#\(revision)") {
            guard loadedRevision != revision || (thumb == nil && !failed) else { return }
            if loadedRevision != revision {
                failed = false
            }
            let loaded = await ThumbnailProvider.shared.asyncThumbnail(
                for: file.url, maxPixel: 180, isVisible: isVisible
            )
            // 切换目录 / cancelAll 触发的取消不应把正常图片永久标为解码失败
            guard !Task.isCancelled else { return }
            if let loaded {
                loadedRevision = revision
                thumb = loaded
                failed = false
            } else {
                loadedRevision = revision
                thumb = nil
                failed = true
            }
        }
    }
}
