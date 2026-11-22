import ImageIO
import Metal
import Photos
import UIKit

/// 순정 사진 앱이 그리드에 쓰는 썸네일 표를 그대로 읽음 (Tungsten PXGThumbnailRequestQueue →
/// PXPhotoKitUIMediaProvider → -[PHAssetResourceQualityClass tableThumbnailDataForAsset:dataSpecification:]).
/// 사진 라이브러리가 미리 만들어 둔 ASTC 압축 그림을 디코딩 없이 그대로 Metal 텍스처에 올림 (한 장 0.5ms 안팎).
/// 혼자 쓰는 앱이라 PhotoKit 내부 API 사용. 못 쓰면 nil
final class StockThumbs {
    static let shared = StockThumbs()

    struct Entry {
        let data: Data
        let side: Int
        let bytesPerRow: Int
        let format: MTLPixelFormat
    }

    /// 정사각형 표 (작은 것부터): (그림 한 변, 품질 클래스)
    private var squares: [(side: Int, qualityClass: NSObject, format: MTLPixelFormat)] = []
    private let lock = NSLock()
    private var loaded = false

    private init() {}

    private func loadIfNeeded() {
        lock.lock(); defer { lock.unlock() }
        guard !loaded else { return }
        loaded = true
        guard let cls = NSClassFromString("PHAssetResourceQualityClass") as AnyObject? else { return }
        let sel = NSSelectorFromString("_thumbnailAssetResourceQualityClassesForCurrentDeviceInLibrary:")
        guard cls.responds(to: sel),
              let classes = cls.perform(sel, with: PHPhotoLibrary.shared())?.takeUnretainedValue() as? [NSObject] else { return }
        let device = MTLCreateSystemDefaultDevice()
        for qc in classes {
            guard (qc.value(forKey: "table") as? Bool) == true,
                  let side = qc.value(forKey: "maxSideLengthIfSquare") as? Int, side > 0,
                  let raw = qc.value(forKey: "metalPixelFormat") as? UInt,
                  let format = MTLPixelFormat(rawValue: raw) else { continue }
            // 비율 그대로인 표(정사각형이 아닌 것)는 순정도 정사각형 칸에 쓰지 않음 → 그림 크기 정보로 거름
            guard let probe = Self.read(qc, side: side), probe.side == side else { continue }
            // ASTC 를 못 쓰는 GPU 면 쓰지 않음
            if format.rawValue >= 186, format.rawValue <= 218, device?.supportsFamily(.apple2) != true { continue }
            squares.append((side, qc, format))
        }
        squares.sort { $0.side < $1.side }
    }

    /// 표에 있는 정사각형 크기들
    var sides: [Int] { loadIfNeeded(); return squares.map(\.side) }

    /// 순정 _getQualityClass: 필요한 화소(긴 변)보다 크거나 같은 첫 표, 없으면 가장 큰 표
    func entry(_ asset: PHAsset, pixels: CGFloat) -> Entry? {
        loadIfNeeded()
        guard let pick = squares.first(where: { CGFloat($0.side) >= pixels }) ?? squares.last,
              let got = Self.read(pick.qualityClass, asset: asset) else { return nil }
        return Entry(data: got.data, side: got.side, bytesPerRow: got.bytesPerRow, format: pick.format)
    }

    /// 여러 장 (한 장씩 표에서 읽음. 결과는 assets 와 같은 차례)
    func entries(_ assets: [PHAsset], pixels: CGFloat) -> [Entry?] {
        assets.map { entry($0, pixels: pixels) }
    }

    /// 표 크기 중 그 화소에 쓰일 것
    func side(for pixels: CGFloat) -> Int? {
        loadIfNeeded()
        return (squares.first(where: { CGFloat($0.side) >= pixels }) ?? squares.last)?.side
    }

    /// 셀(UIImageView)용: 표 그림을 바로 CGImage 로 (ImageIO 가 ASTC 를 읽음 → .astc 머리 16바이트를 붙여 넘김)
    func image(_ asset: PHAsset, pixels: CGFloat) -> UIImage? {
        guard let entry = entry(asset, pixels: pixels), entry.format.rawValue >= 186, entry.format.rawValue <= 218 else { return nil }
        var file = Data(capacity: 16 + entry.data.count)
        let side = UInt32(entry.side)
        file.append(contentsOf: [0x13, 0xAB, 0xA1, 0x5C, 4, 4, 1])
        for value in [side, side, 1] {
            file.append(contentsOf: [UInt8(value & 0xff), UInt8((value >> 8) & 0xff), UInt8((value >> 16) & 0xff)])
        }
        let blocks = (entry.side + 3) / 4
        file.append(entry.data.prefix(blocks * blocks * 16))
        guard let source = CGImageSourceCreateWithData(file as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private static let probeAsset: PHAsset? = {
        let options = PHFetchOptions()
        options.fetchLimit = 1
        return PHAsset.fetchAssets(with: .image, options: options).firstObject
    }()

    private static func read(_ qc: NSObject, side: Int) -> (data: Data, side: Int, bytesPerRow: Int)? {
        guard let asset = probeAsset else { return nil }
        return read(qc, asset: asset)
    }

    /// spec: [0] 너비·높이(32비트씩), [1] 한 줄 바이트(아래 32비트)·높이, [2] 최대 변, [3] 플래그
    private static func read(_ qc: NSObject, asset: PHAsset) -> (data: Data, side: Int, bytesPerRow: Int)? {
        let sel = NSSelectorFromString("tableThumbnailDataForAsset:dataSpecification:")
        guard qc.responds(to: sel) else { return nil }
        let spec = UnsafeMutableRawPointer.allocate(byteCount: 256, alignment: 16)
        defer { spec.deallocate() }
        spec.initializeMemory(as: UInt8.self, repeating: 0, count: 256)
        typealias Read = @convention(c) (AnyObject, Selector, AnyObject, UnsafeMutableRawPointer) -> Unmanaged<AnyObject>?
        guard let data = unsafeBitCast(qc.method(for: sel), to: Read.self)(qc, sel, asset, spec)?.takeUnretainedValue() as? Data else { return nil }
        let size = spec.load(fromByteOffset: 0, as: UInt64.self)
        let width = Int(size & 0xffff_ffff), height = Int(size >> 32)
        let bytesPerRow = Int(spec.load(fromByteOffset: 8, as: UInt64.self) & 0xffff_ffff)
        guard width > 0, width == height, bytesPerRow > 0, data.count >= bytesPerRow * ((height + 3) / 4) else { return nil }
        return (data, width, bytesPerRow)
    }
}
