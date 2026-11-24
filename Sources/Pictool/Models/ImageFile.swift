import Foundation
import UniformTypeIdentifiers

struct ImageFile: Identifiable, Hashable {
    let id: URL
    var url: URL { id }
    var name: String { id.lastPathComponent }
}

/// 图片发现与排序(纯逻辑,便于单元测试)
enum ImageDiscovery {

    /// ImageIO 可解码格式的常见扩展名(快速路径;未列出的再走 UTType 判定)
    static let knownExtensions: Set<String> = [
        // 日常格式
        "jpg", "jpeg", "jpe", "png", "gif", "heic", "heif", "heics", "avif", "avis",
        "webp", "jxl", "jp2", "j2k", "jpf", "tif", "tiff", "bmp", "ico", "icns",
        // 专业/工程格式
        "psd", "exr", "tga", "pbm", "pgm", "ppm", "pnm", "pict", "pct", "sgi",
        "dds", "hdr", "pic", "mpo", "cur",
        // 相机 RAW
        "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "rw2",
        "raw", "dng", "orf", "3fr", "fff", "iiq", "rwl", "x3f", "pef", "srw",
        "kdc", "dcr", "mos", "mrw", "erf", "mef",
    ]

    static func isImageFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        if knownExtensions.contains(ext) { return true }
        return UTType(filenameExtension: ext)?.conforms(to: .image) == true
    }

    /// 自然排序:img2 排在 img10 前(本地化标准比较,兼顾数字与中文)
    static func naturalLess(_ a: String, _ b: String) -> Bool {
        a.localizedStandardCompare(b) == .orderedAscending
    }

    static func sortedByName(_ urls: [URL]) -> [URL] {
        urls.sorted { naturalLess($0.lastPathComponent, $1.lastPathComponent) }
    }

    /// 排序用的稳定键(缺失拍摄时间时回退到修改时间)
    struct SortRecord: Equatable {
        let url: URL
        let modified: Date
        let size: Int64
        let captured: Date?
        var name: String { url.lastPathComponent }
    }

    static func compare(_ a: SortRecord, _ b: SortRecord, by preference: ImageSortPreference) -> Bool {
        let nameLess = naturalLess(a.name, b.name)
        let ascending = preference.direction == .ascending
        func ordered<T: Comparable>(_ lhs: T, _ rhs: T) -> Bool {
            if lhs == rhs { return nameLess }
            return ascending ? lhs < rhs : lhs > rhs
        }
        switch preference.key {
        case .name:
            return ascending ? nameLess : naturalLess(b.name, a.name)
        case .modified:
            return ordered(a.modified, b.modified)
        case .size:
            return ordered(a.size, b.size)
        case .captured:
            let ad = a.captured ?? a.modified
            let bd = b.captured ?? b.modified
            return ordered(ad, bd)
        }
    }

    static func sorted(_ urls: [URL], by preference: ImageSortPreference) -> [URL] {
        switch preference.key {
        case .name:
            let named = sortedByName(urls)
            return preference.direction == .ascending ? named : Array(named.reversed())
        case .modified, .size, .captured:
            return makeRecords(urls, includeCapture: preference.key == .captured)
                .sorted { compare($0, $1, by: preference) }
                .map(\.url)
        }
    }

    /// 列出文件夹内图片 URL(不排序)。拍摄时间排序请先拿 URL 再在后台 `sorted`。
    static func imageURLs(in folder: URL) -> [URL] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        let collected = Locked<[URL]>([])
        collected.withLock { $0.reserveCapacity(items.count) }
        DispatchQueue.concurrentPerform(iterations: items.count) { i in
            let url = items[i]
            let ext = url.pathExtension.lowercased()
            let maybeImage = ext.isEmpty ? false : (knownExtensions.contains(ext) || UTType(filenameExtension: ext)?.conforms(to: .image) == true)
            if !maybeImage { return }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { return }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            if values?.isRegularFile == true {
                collected.withLock { $0.append(url) }
            }
        }
        return collected.read()
    }

    static func imageCount(in folder: URL) -> Int {
        imageURLs(in: folder).count
    }

    private static func makeRecords(_ urls: [URL], includeCapture: Bool) -> [SortRecord] {
        let records = Locked<[SortRecord?]>(Array(repeating: nil, count: urls.count))
        DispatchQueue.concurrentPerform(iterations: urls.count) { i in
            let url = urls[i]
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let record = SortRecord(
                url: url,
                modified: values?.contentModificationDate ?? .distantPast,
                size: Int64(values?.fileSize ?? 0),
                captured: includeCapture ? MetadataService.captureDate(of: url) : nil
            )
            records.withLock { $0[i] = record }
        }
        return records.read().compactMap { $0 }
    }

    /// 列出文件夹内的图片(不递归、跳过隐藏文件)
    /// 增量友好：先用 enumerator 快速拿 URL，再并行判文件类型，避免单线程 isDirectory 阻塞
    static func images(in folder: URL, sortedBy preference: ImageSortPreference = .default) -> [ImageFile] {
        let urls = imageURLs(in: folder)
        if preference.key == .captured {
            return sorted(urls, by: ImageSortPreference(key: .name, direction: preference.direction))
                .map { ImageFile(id: $0) }
        }
        return sorted(urls, by: preference).map { ImageFile(id: $0) }
    }

    static func subfolders(in folder: URL) -> [URL] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return items
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .sorted { naturalLess($0.lastPathComponent, $1.lastPathComponent) }
    }
}

/// 切文件夹扫盘的纯函数:generation 丢弃、hidden 过滤。单测覆盖。
enum FolderListing {
    /// 扫盘结果是否仍对应当前选中夹。generation 过期或已经切走则丢弃。
    static func shouldApply(scanGeneration: Int, currentGeneration: Int,
                            scanned: URL, selected: URL?) -> Bool {
        guard scanGeneration == currentGeneration else { return false }
        guard let selected else { return false }
        return pathKey(scanned) == pathKey(selected)
    }

    static func pathKey(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// hidden / urls 都按 pathKey 比较,兼容尾斜杠。
    static func excludingHidden(_ urls: [URL], hidden: Set<URL>) -> [URL] {
        guard !hidden.isEmpty else { return urls }
        let keys = Set(hidden.map(pathKey))
        return urls.filter { !keys.contains(pathKey($0)) }
    }

    static func pruneHidden(_ hidden: Set<URL>, onDisk: Set<URL>) -> Set<URL> {
        guard !hidden.isEmpty else { return [] }
        let onDiskKeys = Set(onDisk.map(pathKey))
        return Set(hidden.filter { onDiskKeys.contains(pathKey($0)) })
    }
}

/// 缩略图网格的即时过滤。纯函数,便于单测。
///
/// 语义刻意保持"朴素可预期":过滤词按空白拆成多个词,**全部**命中才算匹配(AND);
/// 每个词按「文件名包含该子串」判定,不区分大小写。
/// 文件名本身带扩展名,所以 `jpg` / `png` 天然就是可搜的扩展名过滤。
enum ImageFilter {

    /// 过滤词 → 小写词表。空串或纯空白 → 空数组(调用方按"不过滤"处理)。
    static func terms(in query: String) -> [String] {
        query.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }

    static func matches(name: String, query: String) -> Bool {
        let terms = terms(in: query)
        guard !terms.isEmpty else { return true }
        let haystack = name.lowercased()
        return terms.allSatisfy { haystack.contains($0) }
    }

    static func matches(_ file: ImageFile, query: String) -> Bool {
        matches(name: file.name, query: query)
    }

    /// 过滤后的序列。没有过滤词时**原样返回**,不做无谓的数组拷贝
    /// (网格有上千张图,每次 body 求值都拷贝一遍是纯浪费)。
    static func apply(to files: [ImageFile], query: String) -> [ImageFile] {
        let terms = terms(in: query)
        guard !terms.isEmpty else { return files }
        return files.filter { file in
            let haystack = file.name.lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }
}
