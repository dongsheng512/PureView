import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 选区被拖动的部位。角手柄同时驱动两个轴,边手柄只驱动一个轴,整体拖移不改变尺寸。
enum CropHandle: String, CaseIterable {
    case move, topLeft, topRight, bottomLeft, bottomRight, top, bottom, left, right
}

/// 某一轴上的锚定方式:贴最小边、贴最大边,或保持中心不动。
/// 拖上/下边时水平方向应锚中心;拖左/右边时垂直方向应锚中心——
/// 早期实现把中心当成了 max 处理,导致选区每帧横向/纵向跳半个身位。
enum CropAnchor {
    case min, max, center
}

/// 裁切坐标换算(纯函数,单元测试覆盖)
enum CropMath {

    /// 归一化选区(0...1,原点在图片左上,与 CGImage 像素行序一致)→ 整数像素矩形,夹取到图像范围内
    static func pixelRect(normalized: CGRect, pixelSize: CGSize) -> CGRect {
        let w = max(1, Int(pixelSize.width.rounded()))
        let h = max(1, Int(pixelSize.height.rounded()))
        let px = min(max(0, Int((normalized.minX * CGFloat(w)).rounded())), w - 1)
        let py = min(max(0, Int((normalized.minY * CGFloat(h)).rounded())), h - 1)
        let pw = min(max(1, Int((normalized.width * CGFloat(w)).rounded())), w - px)
        let ph = min(max(1, Int((normalized.height * CGFloat(h)).rounded())), h - py)
        return CGRect(x: px, y: py, width: pw, height: ph)
    }

    /// 选区夹取到 0...1,并保证最小尺寸。
    /// 尺寸也要夹到 1 以内:否则 `1 - size` 变负,origin 会被推到负区间,选区整体跑出图片。
    static func clampedNormalized(_ rect: CGRect, minSize: CGFloat) -> CGRect {
        var r = rect
        let floor = min(max(minSize, 0), 1)
        r.size.width = min(max(r.size.width, floor), 1)
        r.size.height = min(max(r.size.height, floor), 1)
        r.origin.x = min(max(0, r.origin.x), 1 - r.size.width)
        r.origin.y = min(max(0, r.origin.y), 1 - r.size.height)
        return r
    }

    // MARK: 比例约束

    /// 各部位的锚点:拖动边的对侧固定;单轴拖动时另一轴保持中心不动;整体拖移两轴都锚中心。
    static func anchor(of handle: CropHandle) -> (x: CropAnchor, y: CropAnchor) {
        switch handle {
        case .move:        return (.center, .center)
        case .topLeft:     return (.max, .max)
        case .topRight:    return (.min, .max)
        case .bottomLeft:  return (.max, .min)
        case .bottomRight: return (.min, .min)
        case .top:         return (.center, .max)
        case .bottom:      return (.center, .min)
        case .left:        return (.max, .center)
        case .right:       return (.min, .center)
        }
    }

    /// 锚点在轴上的具体坐标
    static func anchorValue(_ kind: CropAnchor, min: CGFloat, max: CGFloat) -> CGFloat {
        switch kind {
        case .min:    return min
        case .max:    return max
        case .center: return (min + max) / 2
        }
    }

    /// 从锚点沿锚定方向最多能铺开多少
    static func available(_ kind: CropAnchor, anchor: CGFloat) -> CGFloat {
        let raw: CGFloat
        switch kind {
        case .min:    raw = 1 - anchor                    // 向右铺到 1
        case .max:    raw = anchor                        // 向左铺到 0
        case .center: raw = 2 * min(anchor, 1 - anchor)   // 向两侧各铺到较近的边界
        }
        return max(0, raw)
    }

    /// 按锚定方式,由锚点与尺寸反推原点
    static func placement(_ kind: CropAnchor, anchor: CGFloat, size: CGFloat) -> CGFloat {
        switch kind {
        case .min:    return anchor
        case .max:    return anchor - size
        case .center: return anchor - size / 2
        }
    }

    /// 像素空间的宽高比 → 归一化空间的宽高比。
    ///
    /// 选区存的是 0...1 归一化坐标,而比例预设(1:1 / 16:9 …)说的是**像素**宽高比。
    /// 归一化矩形 (w, h) 对应的像素尺寸是 (w·W, h·H),要让像素比等于 `aspect`,
    /// 归一化比必须是 `aspect·H/W = aspect / imageAspect`。
    ///
    /// 漏掉这一步的后果(实测):16:9 的整图选区归一化是 1:1,被判成「不合 16:9」,
    /// 手柄只要动 1% 选区高度就从 1.000 塌到 0.557——也就是「一点就缩小一半」。
    static func normalizedAspect(_ aspect: CGFloat, imageAspect: CGFloat) -> CGFloat {
        guard imageAspect > 0, imageAspect.isFinite else { return aspect }
        return aspect / imageAspect
    }

    /// 比例约束下的尺寸求解。
    /// - 边手柄:被拖的那一轴驱动,另一轴按比例跟随。
    /// - 角手柄:宽度驱动 / 高度驱动各算一次,**取较大的那个**。
    ///   只取内接的较小解时,沿单一轴拖动会完全没反应(另一轴一直卡住),手感像卡死。
    static func lockedSize(free: CGRect, base: CGRect, handle: CropHandle,
                           aspect: CGFloat, minSize: CGFloat) -> (width: CGFloat, height: CGFloat) {
        switch handle {
        case .move:
            return (base.width, base.height)
        case .top, .bottom:
            let height = max(free.height, minSize)
            return (height * aspect, height)
        case .left, .right:
            let width = max(free.width, minSize)
            return (width, width / aspect)
        default:
            let byWidth = max(free.width, minSize)
            let byHeight = max(free.height, minSize) * aspect
            let width = max(byWidth, byHeight)
            return (width, width / aspect)
        }
    }

    /// 比例约束下求解选区。
    /// - Parameters:
    ///   - free: 未套比例、按拖动位移直接得到的矩形
    ///   - base: 本次拖动开始时的选区(锚点来源)
    ///   - handle: 被拖动的部位
    ///   - aspect: 目标宽高比(width / height),**像素空间**
    ///   - imageAspect: 图片自身像素宽高比。选区在归一化空间,比例在像素空间,
    ///     必须先经 `normalizedAspect` 折算,否则宽幅图上选区会被瞬间压扁
    ///   - minSize: 归一化最小边长
    static func ratioLockedRect(free: CGRect, base: CGRect, handle: CropHandle,
                                aspect: CGFloat, imageAspect: CGFloat = 1,
                                minSize: CGFloat) -> CGRect {
        let floor = min(max(minSize, 0), 1)
        let ratio = normalizedAspect(aspect, imageAspect: imageAspect)
        guard ratio > 0, ratio.isFinite else {
            return clampedNormalized(free, minSize: floor)
        }

        let (axKind, ayKind) = anchor(of: handle)
        let anchorX = anchorValue(axKind, min: base.minX, max: base.maxX)
        let anchorY = anchorValue(ayKind, min: base.minY, max: base.maxY)

        let availW = available(axKind, anchor: anchorX)
        let availH = available(ayKind, anchor: anchorY)
        guard availW > 0, availH > 0 else {
            return clampedNormalized(base, minSize: floor)
        }

        // 由被拖动的那一维决定尺寸,另一维按比例跟随
        var (width, height) = lockedSize(free: free, base: base, handle: handle,
                                         aspect: ratio, minSize: floor)

        // 沿锚定方向的可用空间有限时等比收缩,保持比例
        if width > availW || height > availH {
            let k = min(availW / width, availH / height)
            width *= k
            height *= k
        }
        // 最小尺寸:任一维不足就整体放大(直接各自取 max 会破坏比例),再夹一次可用空间
        let grow = max(floor / max(width, .leastNonzeroMagnitude),
                       floor / max(height, .leastNonzeroMagnitude))
        if grow > 1 {
            width *= grow
            height *= grow
            if width > availW || height > availH {
                let k = min(availW / width, availH / height)
                width *= k
                height *= k
            }
        }

        let x = placement(axKind, anchor: anchorX, size: width)
        let y = placement(ayKind, anchor: anchorY, size: height)
        return clampedNormalized(CGRect(x: x, y: y, width: width, height: height), minSize: floor)
    }
}

enum CropRatio: String, CaseIterable, Identifiable {
    case free = "自由"
    case original = "原始"
    case square = "1:1"
    case fourBy3 = "4:3"
    case threeBy4 = "3:4"
    case sixteenBy9 = "16:9"
    case nineBy16 = "9:16"
    case threeBy2 = "3:2"
    case twoBy3 = "2:3"
    case fiveBy4 = "5:4"
    case fourBy5 = "4:5"
    case custom = "自定义"
    var id: String { rawValue }

    /// 目标宽高比(width / height,**像素空间**);nil = 不锁形状,自由拖动。
    /// 「原始」跟随图片自身比例;自定义解析不出(≤0)时返回 nil,按自由处理。
    /// 「自由」必须返回 nil:比例一旦非 nil,拖动时另一轴就会被比例拖着走,形状改不了。
    func aspect(imageAspect: CGFloat, customAspect: CGFloat?) -> CGFloat? {
        switch self {
        case .free: return nil
        case .original: return imageAspect
        case .square: return 1
        case .fourBy3: return 4.0 / 3.0
        case .threeBy4: return 3.0 / 4.0
        case .sixteenBy9: return 16.0 / 9.0
        case .nineBy16: return 9.0 / 16.0
        case .threeBy2: return 3.0 / 2.0
        case .twoBy3: return 2.0 / 3.0
        case .fiveBy4: return 5.0 / 4.0
        case .fourBy5: return 4.0 / 5.0
        case .custom: return customAspect
        }
    }

    /// 同比例翻转横竖后的预设(4:3 ↔ 3:4);非数字预设返回自身。
    /// 预设行用它决定同一槽位在竖向下选中哪个 case。
    var flipped: CropRatio {
        switch self {
        case .fourBy3: return .threeBy4
        case .threeBy4: return .fourBy3
        case .sixteenBy9: return .nineBy16
        case .nineBy16: return .sixteenBy9
        case .threeBy2: return .twoBy3
        case .twoBy3: return .threeBy2
        case .fiveBy4: return .fourBy5
        case .fourBy5: return .fiveBy4
        default: return self
        }
    }

    /// 切换方向时当前选中值如何跟随。
    /// 数字预设翻到对向家族(4:3 → 3:4);模式档与 1:1 无方向,返回 nil 表示不动。
    /// 自定义由调用方交换宽高字段,不走这里。
    func flippedAsPreset(from oldLandscape: Bool, to newLandscape: Bool) -> CropRatio? {
        guard oldLandscape != newLandscape else { return nil }
        switch self {
        case .square, .free, .original, .custom: return nil
        default: return flipped
        }
    }
}

enum CropFormat: String, CaseIterable, Identifiable {
    case png = "PNG"
    case jpeg = "JPEG"
    case heic = "HEIC"
    case tiff = "TIFF"
    var id: String { rawValue }
    var uti: String {
        switch self {
        case .png: return UTType.png.identifier
        case .jpeg: return UTType.jpeg.identifier
        case .heic: return "public.heic"
        case .tiff: return UTType.tiff.identifier
        }
    }
    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .tiff: return "tif"
        }
    }
    var isLossy: Bool { self == .jpeg || self == .heic }

    /// 依据源文件扩展名给出默认导出格式(源格式可编码则沿用,否则 PNG)
    static func `default`(forSourceExt ext: String) -> CropFormat {
        switch ext.lowercased() {
        case "jpg", "jpeg": return .jpeg
        case "heic": return .heic
        case "tif", "tiff": return .tiff
        default: return .png
        }
    }

    /// 扩展名与格式严格对应时返回格式;否则 nil(覆盖原图只允许同格式写回,
    /// 避免把 .gif 覆盖成 PNG 内容却挂着 .gif 扩展名)
    static func exactSourceExt(_ ext: String) -> CropFormat? {
        switch ext.lowercased() {
        case "png": return .png
        case "jpg", "jpeg": return .jpeg
        case "heic": return .heic
        case "tif", "tiff": return .tiff
        default: return nil
        }
    }
}

/// 导出尺寸缩放预设。
enum ExportResizePreset: String, CaseIterable, Identifiable, Sendable {
    case original = "原尺寸"
    case percent75 = "75%"
    case percent50 = "50%"
    case max1920 = "长边 1920px"
    case max1280 = "长边 1280px"
    case custom = "自定义长边"
    var id: String { rawValue }

    /// 计算导出给 `CropTransform.downscaled` 的最大长边像素；nil 表示不缩放。
    func maxLongestSide(sourcePixelSize: CGSize, customPixels: Int) -> Int? {
        let longest = max(sourcePixelSize.width, sourcePixelSize.height)
        guard longest > 0 else { return nil }
        switch self {
        case .original: return nil
        case .percent75: return max(1, Int((longest * 0.75).rounded()))
        case .percent50: return max(1, Int((longest * 0.50).rounded()))
        case .max1920: return 1920
        case .max1280: return 1280
        case .custom: return customPixels > 0 ? customPixels : nil
        }
    }

    /// 预估缩放后的输出像素宽高（与 `CropTransform.downscaled` 口径一致）。
    func outputPixelSize(sourcePixelSize: CGSize, customPixels: Int) -> CGSize {
        let w = max(1, sourcePixelSize.width.rounded())
        let h = max(1, sourcePixelSize.height.rounded())
        guard let cap = maxLongestSide(sourcePixelSize: CGSize(width: w, height: h), customPixels: customPixels),
              max(w, h) > CGFloat(cap) else {
            return CGSize(width: w, height: h)
        }
        let k = CGFloat(cap) / max(w, h)
        return CGSize(width: max(1, (w * k).rounded()), height: max(1, (h * k).rounded()))
    }
}

/// 几何变换(纯函数,单测覆盖):四分旋转、翻转、拉直、按最长边降采样。
/// 全部输出"已经摆正"的位图,选区归一化坐标始终基于变换后的图幅。
enum CropTransform {

    /// 奇数档旋转会交换宽高(选区所在坐标系的尺寸)
    static func transformedSize(width: Int, height: Int, quarterTurns: Int) -> CGSize {
        (((quarterTurns % 2) + 2) % 2 == 1)
            ? CGSize(width: height, height: width)
            : CGSize(width: width, height: height)
    }

    /// 拉直所需的最小放大倍数:旋转 θ 后位图包围盒为 (w·cos+h·sin, w·sin+h·cos),
    /// 要让原尺寸画框内没有空角,需按包围盒与画框的比值放大。
    static func coverScale(degrees: Double, width: CGFloat, height: CGFloat) -> CGFloat {
        let rad = abs(degrees) * .pi / 180
        guard rad > 0.0001, width > 0, height > 0 else { return 1 }
        let s = CGFloat(sin(rad)), c = CGFloat(cos(rad))
        return max((width * c + height * s) / width,
                   (width * s + height * c) / height)
    }

    /// 在当前几何状态 `(quarterTurns, flipH, flipV)` 上叠加一次 90° 旋转（遵循二面体群 D4 规则）。
    /// 因为 `apply` 固定按「先四分旋转 → 后翻转」执行：
    /// - 无翻转或双翻转（等价于 180°，与旋转可交换）：直接顺/逆时针叠加 `quarterTurns`；
    /// - 单翻转（水平或垂直，反射变换）：`R(±1) ∘ F = F ∘ R(∓1)`，需反向叠加 `quarterTurns`。
    static func quarterTurnsAfterRotation(_ quarterTurns: Int, flipH: Bool, flipV: Bool,
                                          clockwise: Bool) -> Int {
        let delta = clockwise ? 1 : -1
        return quarterTurns + (flipH != flipV ? -delta : delta)
    }

    /// CoreGraphics 32-bit RGBA/BGRA 位图上下文仅支持 RGB 色彩空间；
    /// 灰度、CMYK、索引色等非 RGB 图像透传源色彩空间会导致 `CGContext(...)` 返回 nil，
    /// 必须回退到 sRGB。
    static func safeRGBColorSpace(for colorSpace: CGColorSpace?) -> CGColorSpace {
        if let cs = colorSpace, cs.model == .rgb { return cs }
        return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    /// 依次应用四分旋转(顺时针为正)→ 翻转 → 拉直。各步独立成图,最多三次绘制,
    /// 导出全尺寸时也在毫秒级,不值得为省两次拷贝写成单一仿射。
    static func apply(to image: CGImage, quarterTurns: Int, flipH: Bool, flipV: Bool,
                      straightenDegrees: Double) -> CGImage {
        var current = image
        let turns = ((quarterTurns % 4) + 4) % 4
        if turns != 0, let rotated = rotateQuarter(current, turns) { current = rotated }
        if flipH || flipV, let flipped = flipped(current, horizontal: flipH, vertical: flipV) {
            current = flipped
        }
        if abs(straightenDegrees) > 0.0001,
           let straightened = straightened(current, degrees: straightenDegrees) {
            current = straightened
        }
        return current
    }

    /// 按最长边降采样;已不超长或参数非法时原样返回
    static func downscaled(_ image: CGImage, longestSide: Int) -> CGImage {
        let longest = max(image.width, image.height)
        guard longestSide > 0, longest > longestSide else { return image }
        let k = CGFloat(longestSide) / CGFloat(longest)
        let outW = max(1, Int((CGFloat(image.width) * k).rounded()))
        let outH = max(1, Int((CGFloat(image.height) * k).rounded()))
        guard let ctx = makeContext(width: outW, height: outH,
                                    colorSpace: safeRGBColorSpace(for: image.colorSpace)) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: outW, height: outH))
        return ctx.makeImage() ?? image
    }

    // MARK: 私有

    private static func makeContext(width: Int, height: Int, colorSpace: CGColorSpace) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: safeRGBColorSpace(for: colorSpace),
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    /// turns = 顺时针 90° 的次数。CG 坐标系原点在左下、y 轴向上，顺时针为负角 (-.pi/2)。
    private static func rotateQuarter(_ image: CGImage, _ turns: Int) -> CGImage? {
        let w = image.width, h = image.height
        let out = transformedSize(width: w, height: h, quarterTurns: turns)
        guard let ctx = makeContext(width: Int(out.width), height: Int(out.height),
                                    colorSpace: safeRGBColorSpace(for: image.colorSpace)) else { return nil }
        switch turns {
        case 1:  ctx.translateBy(x: 0, y: out.height); ctx.rotate(by: -.pi / 2)
        case 2:  ctx.translateBy(x: out.width, y: out.height); ctx.rotate(by: .pi)
        case 3:  ctx.translateBy(x: out.width, y: 0); ctx.rotate(by: .pi / 2)
        default: break
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private static func flipped(_ image: CGImage, horizontal: Bool, vertical: Bool) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = makeContext(width: w, height: h,
                                    colorSpace: safeRGBColorSpace(for: image.colorSpace)) else { return nil }
        ctx.translateBy(x: horizontal ? CGFloat(w) : 0, y: vertical ? CGFloat(h) : 0)
        ctx.scaleBy(x: horizontal ? -1 : 1, y: vertical ? -1 : 1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// 拉直:围绕中心旋转并按 coverScale 放大,输出与输入同尺寸(空角被裁掉)。
    /// 正角度 = 显示上顺时针（CG 坐标系 y 轴向上，顺时针为负弧度）。
    private static func straightened(_ image: CGImage, degrees: Double) -> CGImage? {
        let w = image.width, h = image.height
        let scale = coverScale(degrees: degrees, width: CGFloat(w), height: CGFloat(h))
        guard scale > 1, let ctx = makeContext(width: w, height: h,
                                               colorSpace: safeRGBColorSpace(for: image.colorSpace)) else { return nil }
        ctx.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        ctx.rotate(by: CGFloat(-degrees * .pi / 180))
        ctx.scaleBy(x: scale, y: scale)
        ctx.draw(image, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2,
                                   width: CGFloat(w), height: CGFloat(h)))
        return ctx.makeImage()
    }
}

enum CropError: LocalizedError {
    case decodeFailed, encodeFailed
    var errorDescription: String? {
        switch self {
        case .decodeFailed: return "无法解码原图(裁切需要完整图像数据)"
        case .encodeFailed: return "图像编码失败"
        }
    }
}

/// 裁切 + 编码导出(尽量保留原 EXIF;方向已在解码时摆正,导出时重置 orientation)
enum CropService {

    /// 渲染管线:解码 → 变换 → 烙印标记(整张变换图)→ 裁切 → 降采样 → 水印。
    /// 产出最终位图,**编码导出与"打印当前编辑结果"共用这一条**,保证两者像素一致。
    /// `includeGPS` 只决定写出的元数据,与像素无关,所以不在这里。
    /// 标记坐标是变换后整图的归一化 0...1;裁掉的部分连同框外笔迹一起丢掉。
    /// `maxDecodePixel` 只给打印用:按纸张和裁切比例少解一点。导出保持 nil,仍是全尺寸。
    static func render(sourceURL: URL,
                       normalizedRect: CGRect,
                       quarterTurns: Int = 0,
                       flipH: Bool = false,
                       flipV: Bool = false,
                       straightenDegrees: Double = 0,
                       adjustments: ImageAdjustments = ImageAdjustments(),
                       maxLongestSide: Int? = nil,
                       maxDecodePixel: CGFloat? = nil,
                       annotations: [Annotation] = [],
                       watermark: WatermarkSettings? = nil) throws -> CGImage {
        let full: CGImage
        if let maxDecodePixel, maxDecodePixel > 0 {
            guard let source = ImageLoader.makeSource(sourceURL),
                  let cg = ImageLoader.makeCGImage(source: source, maxPixelSize: maxDecodePixel) else {
                throw CropError.decodeFailed
            }
            full = cg
        } else {
            full = try ImageLoader.decodeFullCGImage(url: sourceURL)
        }
        var canvas = CropTransform.apply(
            to: full, quarterTurns: quarterTurns, flipH: flipH, flipV: flipV,
            straightenDegrees: straightenDegrees
        )
        canvas = ImageAdjustmentService.apply(adjustments, to: canvas)
        if !annotations.isEmpty {
            let size = CGSize(width: canvas.width, height: canvas.height)
            if let ctx = CGContext(
                data: nil, width: canvas.width, height: canvas.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CropTransform.safeRGBColorSpace(for: canvas.colorSpace),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) {
                ctx.draw(canvas, in: CGRect(origin: .zero, size: size))
                // 导出只画这一次,base 又是全尺寸位图:不进效果缓存,避免它被长期驻留
                AnnotationRenderer.draw(annotations, in: ctx, canvasSize: size, base: canvas,
                                        cacheEffects: false)
                if let stamped = ctx.makeImage() { canvas = stamped }
            }
        }
        let rect = CropMath.pixelRect(
            normalized: normalizedRect,
            pixelSize: CGSize(width: canvas.width, height: canvas.height)
        )
        guard let cropped = canvas.cropping(to: rect), rect.width > 0, rect.height > 0 else {
            throw CropError.decodeFailed
        }
        let output = CropTransform.downscaled(cropped, longestSide: maxLongestSide ?? 0)

        // 水印烙在最終输出像素上(裁切/缩放之后),九宫格与平铺都相对最终画幅
        guard let watermark, watermark.enabled, watermark.hasContent else { return output }
        let size = CGSize(width: output.width, height: output.height)
        guard let ctx = CGContext(
            data: nil, width: output.width, height: output.height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CropTransform.safeRGBColorSpace(for: output.colorSpace),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return output }
        ctx.draw(output, in: CGRect(origin: .zero, size: size))
        WatermarkRenderer.draw(watermark, in: ctx, canvasSize: size)
        return ctx.makeImage() ?? output
    }

    /// 返回编码后的图片数据,由调用方负责保存面板与写盘。
    static func encode(sourceURL: URL,
                       normalizedRect: CGRect,
                       format: CropFormat,
                       quality: Double,
                       quarterTurns: Int = 0,
                       flipH: Bool = false,
                       flipV: Bool = false,
                       straightenDegrees: Double = 0,
                       adjustments: ImageAdjustments = ImageAdjustments(),
                       maxLongestSide: Int? = nil,
                       includeGPS: Bool = true,
                       stripMetadata: Bool = false,
                       annotations: [Annotation] = [],
                       watermark: WatermarkSettings? = nil) throws -> Data {
        let finalOutput = try render(
            sourceURL: sourceURL, normalizedRect: normalizedRect,
            quarterTurns: quarterTurns, flipH: flipH, flipV: flipV,
            straightenDegrees: straightenDegrees, adjustments: adjustments,
            maxLongestSide: maxLongestSide,
            annotations: annotations, watermark: watermark
        )

        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data, format.uti as CFString, 1, nil
        ) else { throw CropError.encodeFailed }

        var properties: [CFString: Any] = [:]
        properties[kCGImagePropertyOrientation] = 1  // 像素已按 EXIF 方向摆正
        if format.isLossy {
            properties[kCGImageDestinationLossyCompressionQuality] = quality
        }
        // 携带原 EXIF / IPTC / TIFF（剔除旧方向）与 DPI;隐私开关 stripMetadata 开启时全部剥离
        if !stripMetadata,
           let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            for key in [kCGImagePropertyExifDictionary, kCGImagePropertyIPTCDictionary] {
                if var value = props[key] as? [CFString: Any] {
                    // 原始尺寸键已因裁切/降采样失效,保留会让看图软件显示错误尺寸
                    value.removeValue(forKey: kCGImagePropertyExifPixelXDimension)
                    value.removeValue(forKey: kCGImagePropertyExifPixelYDimension)
                    properties[key] = value
                }
            }
            if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff.removeValue(forKey: kCGImagePropertyTIFFOrientation)
                properties[kCGImagePropertyTIFFDictionary] = tiff
            }
            if let dpiW = props[kCGImagePropertyDPIWidth] {
                properties[kCGImagePropertyDPIWidth] = dpiW
            }
            if let dpiH = props[kCGImagePropertyDPIHeight] {
                properties[kCGImagePropertyDPIHeight] = dpiH
            }
            if includeGPS, let gps = props[kCGImagePropertyGPSDictionary] {
                properties[kCGImagePropertyGPSDictionary] = gps
            }
        }
        // JPEG 不支持 Alpha：透明 PNG 转 JPEG 时先在白底上合成，避免透明区域被压成纯黑
        let imageToEncode: CGImage = (format == .jpeg) ? flattenedOnWhiteIfHasAlpha(finalOutput) : finalOutput
        CGImageDestinationAddImage(dest, imageToEncode, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CropError.encodeFailed }
        return data as Data
    }

    private static func flattenedOnWhiteIfHasAlpha(_ image: CGImage) -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return image
        default:
            break
        }
        let w = image.width, h = image.height
        guard w > 0, h > 0,
              let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CropTransform.safeRGBColorSpace(for: image.colorSpace),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ) else { return image }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    /// 基于当前预览图快速估算导出体积(字节)。目标尺寸不大于预览图时先按目标尺寸缩略再编码，
    /// 目标尺寸大于预览图时按像素面积幂律外推，兼顾速度与准确度。
    static func estimateEncodedSize(preview: CGImage,
                                    normalizedRect: CGRect,
                                    targetPixelSize: CGSize,
                                    format: CropFormat,
                                    quality: Double) -> Int? {
        let previewRect = CropMath.pixelRect(
            normalized: normalizedRect,
            pixelSize: CGSize(width: preview.width, height: preview.height)
        )
        guard let cropped = preview.cropping(to: previewRect) else { return nil }
        let targetLongest = Int(max(targetPixelSize.width, targetPixelSize.height).rounded())
        let sample = CropTransform.downscaled(cropped, longestSide: targetLongest)

        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, format.uti as CFString, 1, nil) else {
            return nil
        }
        var props: [CFString: Any] = [:]
        if format.isLossy {
            props[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(dest, sample, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }

        let sampleArea = Double(max(1, sample.width * sample.height))
        let targetArea = Double(max(1, targetPixelSize.width * targetPixelSize.height))
        if targetArea <= sampleArea * 1.02 {
            return data.length
        }
        let ratio = targetArea / sampleArea
        // 真实照片压缩后体积大致按面积的 ~0.85 次方增长（高频细节增多但相邻像素仍具相关性）
        let estimated = Double(data.length) * pow(ratio, 0.85)
        return max(data.length, Int(estimated.rounded()))
    }
}
