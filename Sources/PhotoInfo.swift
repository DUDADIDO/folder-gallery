import CoreLocation
import ImageIO
import MapKit
import Photos
import UIKit
import UniformTypeIdentifiers

// MARK: - 날짜 글자 (순정 사진 앱처럼: 오늘 · 어제 · 요일 · 올해는 연도 생략)

enum DateText {
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = format
        return formatter
    }

    private static let fullDay = formatter("yyyy년 M월 d일")
    private static let yearlessDay = formatter("M월 d일")
    private static let weekday = formatter("EEEE")
    private static let clock = formatter("a h:mm")
    private static let longDate = formatter("yyyy년 M월 d일 EEEE a h:mm")

    /// 오늘 / 어제 / 월요일(지난 며칠) / 10월 10일(올해) / 2025년 9월 26일
    static func day(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 99
        if days == 0 { return "오늘" }
        if days == 1 { return "어제" }
        if days > 1 && days < 7 { return weekday.string(from: date) }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return yearlessDay.string(from: date)
        }
        return fullDay.string(from: date)
    }

    /// 오후 4:51
    static func time(_ date: Date) -> String {
        clock.string(from: date)
    }

    /// 2025년 9월 26일 오후 4:51 (위의 규칙대로 줄임)
    static func dayAndTime(_ date: Date) -> String {
        day(date) + " " + time(date)
    }

    /// 정보 카드의 첫 줄: 2025년 9월 26일 금요일 오후 4:49
    static func long(_ date: Date) -> String {
        longDate.string(from: date)
    }
}

// MARK: - 장소 이름 (역지오코딩, 결과는 기억해 둠. 위치 권한은 필요 없음)

final class PlaceNames {
    static let shared = PlaceNames()

    private let geocoder = CLGeocoder()
    /// "" = 이름을 못 찾음. 바꾸기는 메인 줄에서만, 검색이 뒤에서 읽으므로 잠그고 씀.
    /// 한 번 알아본 이름은 기기 안에 저장해서 앱을 다시 켜도 장소 검색에 나오게 함 (다시 묻지도 않음)
    private var names: [String: String] = PlaceNames.load()
    private let lock = NSLock()
    private var saveScheduled = false

    private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("place-names.json")

    private static func load() -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))) ?? [:]
    }

    private func name(for key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return names[key]
    }

    private func remember(_ name: String, for key: String) {
        lock.lock()
        names[key] = name
        lock.unlock()
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.saveScheduled = false
            self.lock.lock()
            let copy = self.names
            self.lock.unlock()
            DispatchQueue.global(qos: .utility).async {
                try? JSONEncoder().encode(copy).write(to: PlaceNames.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }
    private var waiting: [String: [(String?) -> Void]] = [:]
    private var queue: [(key: String, location: CLLocation)] = []
    private var busy = false
    private var inFlight: String?

    private func cacheKey(_ location: CLLocation) -> String {
        String(format: "%.4f,%.4f", location.coordinate.latitude, location.coordinate.longitude)
    }

    /// 이미 알아본 곳인지 (이름이 없다는 결과도 포함)
    func isKnown(_ location: CLLocation) -> Bool {
        name(for: cacheKey(location)) != nil
    }

    /// 기억해 둔 이름 (없으면 nil)
    func cachedName(_ location: CLLocation) -> String? {
        guard let name = name(for: cacheKey(location)), !name.isEmpty else { return nil }
        return name
    }

    /// 이름을 알아봄. 기억해 둔 것이 있으면 바로 부름. 메인 줄에서만 씀
    func lookup(_ location: CLLocation, completion: @escaping (String?) -> Void) {
        let key = cacheKey(location)
        if let name = name(for: key) {
            completion(name.isEmpty ? nil : name)
            return
        }
        waiting[key, default: []].append(completion)
        if inFlight == key { return }
        queue.removeAll { $0.key == key }
        queue.append((key, location))
        // 빨리 넘기면 줄이 길어지므로 가장 최근 것 몇 개만 남김 (애플 서버는 요청 횟수를 제한함)
        while queue.count > 4 {
            let dropped = queue.removeFirst()
            waiting[dropped.key] = nil
        }
        next()
    }

    private func next() {
        guard !busy, let item = queue.popLast() else { return }
        busy = true
        inFlight = item.key
        geocoder.reverseGeocodeLocation(item.location, preferredLocale: Locale(identifier: "ko_KR")) { [weak self] placemarks, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.inFlight = nil
                var name: String?
                if let placemark = placemarks?.first {
                    name = PlaceNames.describe(placemark)
                    self.remember(name ?? "", for: item.key)
                } else if error == nil {
                    self.remember("", for: item.key)
                }
                // 오류(네트워크·요청 제한)면 기억하지 않아서 다음에 다시 알아봄
                let callbacks = self.waiting.removeValue(forKey: item.key) ?? []
                for callback in callbacks {
                    callback(name)
                }
                self.next()
            }
        }
    }

    /// 순정처럼: 건물·장소 이름이 있으면 그것, 없으면 "부산광역시 - 신호동"
    static func describe(_ placemark: CLPlacemark) -> String? {
        if let place = placemark.areasOfInterest?.first, !place.isEmpty {
            return place
        }
        let city = placemark.administrativeArea ?? placemark.locality
        let district = placemark.subLocality ?? placemark.locality
        if let name = placemark.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
           name.range(of: #"\d+(-\d+)?$"#, options: .regularExpression) == nil,   // "…동 123-4" 같은 주소는 뺌
           !name.contains("대한민국"),
           name != city, name != district, name != placemark.thoroughfare, name != placemark.country {
            return name
        }
        var parts: [String] = []
        if let city, !city.isEmpty { parts.append(city) }
        if let district, !district.isEmpty, district != city { parts.append(district) }
        return parts.isEmpty ? nil : parts.joined(separator: " - ")
    }
}

// MARK: - 촬영 정보 (원본 파일에서 읽음)

struct PhotoDetails {
    var make: String?
    var model: String?
    var lensModel: String?
    var format: String?
    var fileSize: Int?
    var iso: Int?
    var focal: Double?
    var focal35: Double?
    var bias: Double?
    var aperture: Double?
    var shutter: Double?
    /// 원본을 못 읽음 (iCloud 에서 못 받음). 기억해 두지 않고 다음에 다시 읽음
    var unread = false
}

private final class DataBox {
    private let lock = NSLock()
    private var stored = Data()
    private var total = 0
    private let cap: Int

    init(cap: Int) {
        self.cap = cap
    }

    func append(_ chunk: Data) {
        lock.lock()
        total += chunk.count
        if stored.count < cap { stored.append(chunk) }
        lock.unlock()
    }

    var data: Data {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return total
    }

    var truncated: Bool {
        lock.lock(); defer { lock.unlock() }
        return total > stored.count
    }
}

enum DetailsLoader {
    /// 사진 ID → 읽은 정보 (메인 줄에서만)
    private static var cache: [String: PhotoDetails] = [:]
    private static var waiting: [String: [(PhotoDetails) -> Void]] = [:]
    /// 앞부분만 읽어도 촬영 정보는 나옴. 큰 파일(ProRAW 등)을 통째로 메모리에 올리지 않게
    private static let readCap = 16 * 1024 * 1024

    static func cached(_ asset: PHAsset) -> PhotoDetails? {
        cache[asset.localIdentifier]
    }

    /// 원본 파일(iCloud 에만 있으면 받아서)을 읽어 촬영 정보와 파일 크기를 알아냄. completion 은 메인 줄
    static func load(_ asset: PHAsset, completion: @escaping (PhotoDetails) -> Void) {
        let id = asset.localIdentifier
        if let hit = cache[id] {
            completion(hit)
            return
        }
        if waiting[id] != nil {
            waiting[id]?.append(completion)
            return
        }
        waiting[id] = [completion]

        let finish: (PhotoDetails) -> Void = { details in
            DispatchQueue.main.async {
                if !details.unread { cache[id] = details }
                let callbacks = waiting.removeValue(forKey: id) ?? []
                for callback in callbacks {
                    callback(details)
                }
            }
        }

        let resources = PHAssetResource.assetResources(for: asset)
        let isVideo = asset.mediaType == .video
        let preferred: [PHAssetResourceType] = isVideo ? [.video, .fullSizeVideo] : [.photo, .fullSizePhoto, .alternatePhoto]
        var chosen: PHAssetResource?
        for type in preferred {
            if let match = resources.first(where: { $0.type == type }) {
                chosen = match
                break
            }
        }
        var start = PhotoDetails()
        if let resource = chosen ?? resources.first {
            start.format = formatName(resource.uniformTypeIdentifier)
        }
        let base = start
        guard !isVideo, let resource = chosen ?? resources.first else {
            // 영상은 파일 전체를 읽지 않음 (크기가 클 수 있음)
            finish(base)
            return
        }

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let box = DataBox(cap: readCap)
        PHAssetResourceManager.default().requestData(for: resource, options: options, dataReceivedHandler: { chunk in
            box.append(chunk)
        }, completionHandler: { error in
            DispatchQueue.global(qos: .userInitiated).async {
                var details = base
                let data = box.data
                var parsed = false
                if error == nil, !data.isEmpty {
                    details.fileSize = box.count
                    parsed = parse(data, into: &details)
                }
                if parsed {
                    finish(details)
                } else {
                    // 원본을 못 읽었거나(오류) 앞부분만으로 모자람 → 사진 앱이 주는 이미지 데이터로 다시
                    fallback(asset, base: details, finish: finish)
                }
            }
        })
    }

    private static func fallback(_ asset: PHAsset, base: PhotoDetails, finish: @escaping (PhotoDetails) -> Void) {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .original
        PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, uti, _, _ in
            DispatchQueue.global(qos: .userInitiated).async {
                var details = base
                if let data {
                    if details.fileSize == nil { details.fileSize = data.count }
                    if details.format == nil, let uti { details.format = formatName(uti) }
                    _ = parse(data, into: &details)
                } else {
                    details.unread = true
                }
                finish(details)
            }
        }
    }

    /// JPEG / HEIF / PNG …
    static func formatName(_ uti: String) -> String? {
        guard let type = UTType(uti) else { return nil }
        if type.conforms(to: .heic) || type.conforms(to: .heif) { return "HEIF" }
        if type.conforms(to: .jpeg) { return "JPEG" }
        if type.conforms(to: .rawImage) { return "RAW" }
        guard let ext = type.preferredFilenameExtension, !ext.isEmpty else { return nil }
        return ext.uppercased()
    }

    /// 읽은 게 하나라도 있으면 true
    @discardableResult
    private static func parse(_ data: Data, into details: inout PhotoDetails) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return false }
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        func text(_ value: Any?) -> String? {
            guard let string = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty else { return nil }
            return string
        }
        func number(_ value: Any?) -> Double? {
            (value as? NSNumber)?.doubleValue
        }
        details.make = text(tiff?[kCGImagePropertyTIFFMake])
        details.model = text(tiff?[kCGImagePropertyTIFFModel])
        details.lensModel = text(exif?[kCGImagePropertyExifLensModel])
        if let iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first {
            details.iso = iso.intValue
        }
        details.focal = number(exif?[kCGImagePropertyExifFocalLength])
        details.focal35 = number(exif?[kCGImagePropertyExifFocalLenIn35mmFilm])
        details.bias = number(exif?[kCGImagePropertyExifExposureBiasValue])
        details.aperture = number(exif?[kCGImagePropertyExifFNumber])
        details.shutter = number(exif?[kCGImagePropertyExifExposureTime])
        return true
    }

    // MARK: 글자로

    /// Apple iPhone 14 Pro
    static func cameraText(_ details: PhotoDetails) -> String? {
        let make = details.make ?? ""
        let model = details.model ?? ""
        if model.isEmpty { return make.isEmpty ? nil : make }
        if make.isEmpty || model.lowercased().hasPrefix(make.lowercased()) { return model }
        return make + " " + model
    }

    /// 메인 카메라 — 24 mm ƒ1.78.
    /// 순정 iOS 27 규칙 (기종·렌즈 정보를 바꿔 가며 확인): 렌즈 모델이 없으면 정보 없음.
    /// 아는 아이폰 렌즈는 종류 이름 + 그 렌즈 고유의 mm (48 mm 로 잘라 찍어도 24 mm, 울트라 와이드는 13 mm).
    /// 모르는 렌즈는 렌즈 모델에서 기종을 떼고 첫 글자를 크게
    static func lensText(_ details: PhotoDetails) -> String? {
        guard let lens = details.lensModel, !lens.isEmpty else { return nil }
        let model = details.model ?? ""
        let apple = (details.make ?? "").lowercased() == "apple"
        let aperture = details.aperture.map { " ƒ" + String(format: "%g", $0) } ?? ""
        if apple, let known = knownLens(model: model, lens: lens, focal: details.focal) {
            return "\(known.name) — \(known.mm) mm" + aperture
        }
        if apple {
            var name = lens
            if name.hasPrefix(model) { name = String(name.dropFirst(model.count)) }
            // 뒤의 "3.99mm f/1.8" 은 떼고 35mm 환산 값으로
            if let cut = name.range(of: #"\s[0-9.]+\s?mm.*$"#, options: .regularExpression) { name.removeSubrange(cut) }
            name = name.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            let focal = (details.focal35 ?? details.focal).map { "\(Int($0.rounded())) mm" } ?? ""
            let specs = (focal + aperture).trimmingCharacters(in: .whitespaces)
            if name.isEmpty { return specs.isEmpty ? nil : specs }
            return specs.isEmpty ? name : name + " — " + specs
        }
        // 다른 회사 렌즈: 적힌 그대로, 조리개 표시만 ƒ 로
        return lens.replacingOccurrences(of: "f/", with: "ƒ")
    }

    /// 아이폰 렌즈 표: 실제 초점 거리 → 종류와 35mm 환산 값
    private static func knownLens(model: String, lens: String, focal: Double?) -> (name: String, mm: Int)? {
        guard model.hasPrefix("iPhone "), let focal else { return nil }
        func near(_ value: Double) -> Bool { abs(focal - value) < 0.02 }
        if lens.lowercased().contains("front") {
            return near(2.69) || near(2.71) ? ("전면 카메라", 23) : nil
        }
        // "iPhone 14 Pro" → 14. 8·X·SE 처럼 세대를 모르면 0
        let number = Int(model.dropFirst("iPhone ".count).prefix { $0.isNumber }) ?? 0
        if model.hasPrefix("iPhone SE") { return nil }
        if [1.54, 1.55, 1.57, 2.22].contains(where: near) { return ("울트라 와이드 카메라", 13) }
        for (value, mm) in [(6.0, 52), (6.6, 57), (7.5, 65), (9.0, 77), (15.66, 120)] where near(value) { return ("망원 카메라", mm) }
        for (value, mm) in [(3.99, 28), (4.0, 28), (4.2, 26), (4.25, 26), (5.1, 26), (5.7, 26), (5.96, 26), (6.765, 24), (6.86, 24)]
        where near(value) {
            return (number >= 14 ? "메인 카메라" : "와이드 카메라", mm)
        }
        return nil
    }

    /// ISO · 초점 거리(35mm 환산) · ev · ƒ · 셔터. 하나도 없으면 nil
    static func exifValues(_ details: PhotoDetails) -> [String]? {
        var values: [String?] = []
        values.append(details.iso.map { "ISO \($0)" })
        // 35mm 환산 값이 없으면 실제 초점 거리를 소수 둘째 자리까지 (순정: 6.76 mm)
        values.append(details.focal35.map { "\(Int($0.rounded())) mm" } ?? details.focal.map { value in
            String(format: "%g", (value * 100).rounded(.down) / 100) + " mm"
        })
        values.append(details.bias.map { value in
            (value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)) + " ev"
        })
        values.append(details.aperture.map { "ƒ" + String(format: "%g", $0) })
        values.append(details.shutter.flatMap { value in
            guard value > 0 else { return nil }
            return value < 1 ? "1/\(Int((1 / value).rounded())) s" : String(format: "%g s", value)
        })
        guard values.contains(where: { $0 != nil }) else { return nil }
        return values.map { $0 ?? "-" }
    }
}

// MARK: - 정보 카드 (사진 바로 아래에 이어지는 부분)

/// 정보 카드에서 누른 것 (보기 화면이 처리)
enum InfoAction {
    /// 날짜·시간 조정
    case adjustDate
    /// 장소를 지도 앱에서 열기
    case openPlace
    /// 저장한 앱의 자동 분류 앨범 열기 (앨범 ID)
    case openSource(String)
    /// 보관함 탭에서 이 사진 보기
    case showInLibrary
    /// 위치가 없는 사진에 장소 넣기
    case addLocation
}

/// 누를 수 있는 줄 (누르는 동안 살짝 어두워짐)
private final class TapRow: UIControl {
    private let action: () -> Void

    init(content: UIView, vertical: CGFloat, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = .button
        func text(_ view: UIView) -> [String] {
            if let label = view as? UILabel { return [label.text ?? ""] }
            return view.subviews.flatMap(text)
        }
        accessibilityLabel = text(content).filter { !$0.isEmpty }.joined(separator: ", ")
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: InfoPanelView.textInset),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -InfoPanelView.textInset),
        ])
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? .systemFill : .clear }
    }

    @objc private func tapped() {
        action()
    }
}

/// 지도 위의 핀: 그 사진을 흰 테두리의 작은 둥근 네모에 넣고 아래에 꼬리 (꼬리 끝이 찍은 자리)
private final class PhotoPinView: UIView {
    static let side: CGFloat = 48
    static let tail: CGFloat = 7

    private let imageView = UIImageView()
    private let tailLayer = CAShapeLayer()

    init(image: UIImage?) {
        super.init(frame: CGRect(x: 0, y: 0, width: PhotoPinView.side, height: PhotoPinView.side + PhotoPinView.tail))
        let body = UIView(frame: CGRect(x: 0, y: 0, width: PhotoPinView.side, height: PhotoPinView.side))
        body.backgroundColor = .white
        body.layer.cornerRadius = 6
        body.layer.cornerCurve = .continuous
        addSubview(body)
        imageView.image = image
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .systemGray5
        imageView.layer.cornerRadius = 4
        imageView.layer.cornerCurve = .continuous
        imageView.frame = body.bounds.insetBy(dx: 3, dy: 3)
        body.addSubview(imageView)

        let path = UIBezierPath()
        let mid = PhotoPinView.side / 2
        path.move(to: CGPoint(x: mid - 6, y: PhotoPinView.side - 0.5))
        path.addLine(to: CGPoint(x: mid, y: PhotoPinView.side + PhotoPinView.tail))
        path.addLine(to: CGPoint(x: mid + 6, y: PhotoPinView.side - 0.5))
        path.close()
        tailLayer.path = path.cgPath
        tailLayer.fillColor = UIColor.white.cgColor
        layer.addSublayer(tailLayer)

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: PhotoPinView.side, height: PhotoPinView.side + PhotoPinView.tail)
    }
}

/// 순정 사진 앱의 정보 화면처럼 둥근 회색 카드들. 사진 페이지 안에서 사진 아래에 붙음.
/// 순서(순정과 같음): 날짜·파일 이름 / 카메라·형식 / 렌즈·크기 / 촬영 값 → 지도·장소 → 저장한 앱 → 모든 사진에서 보기 → (이 앱만) 들어 있는 앨범.
/// 캡션·키워드는 사진 앱 공개 API 로 읽고 쓸 수 없어서 넣지 않음
final class InfoPanelView: UIView {
    /// '모든 사진에서 보기' 줄을 둘지 (보관함 탭이 없는 사진 정리 앱은 끔)
    static var showsLibraryLink = true
    /// 사진 앱 앨범 말고 더 보여 줄 앨범 이름 (사진 정리 앱의 숨김 목록)
    static var extraAlbumNames: ((PHAsset) -> [String])?

    private(set) var asset: PHAsset
    private let stack = UIStackView()
    private var details: PhotoDetails?
    private var placeName: String?
    private var mapImage: UIImage?
    private var mapPoint: CGPoint = .zero
    private var mapWidth: CGFloat = 0
    private var mapLoading = false
    private var snapshotter: MKMapSnapshotter?
    private var pinImage: UIImage?
    /// 들어 있는 앨범 (ID, 이름, 표지). nil 이면 아직 찾는 중
    private var albums: [(id: String, title: String, cover: PHAsset?)]?
    /// 내용이 바뀌어 높이가 달라졌을 때
    var onContentChange: (() -> Void)?
    /// 카드 안의 버튼·줄을 눌렀을 때
    var onAction: ((InfoAction) -> Void)?

    /// 화면 가장자리 ~ 카드 (순정 화면에서 잰 값)
    static let sideInset: CGFloat = 17
    /// 카드 가장자리 ~ 글자
    static let textInset: CGFloat = 16
    static let cardSpacing: CGFloat = 18
    static let cornerRadius: CGFloat = 24
    private static let mapHeight: CGFloat = 160

    /// 아이패드의 떠 있는 판: 글자가 조금 작고 카드는 비치는 회색 (순정)
    private let floating: Bool

    init(asset: PHAsset, floating: Bool = false) {
        self.asset = asset
        self.floating = floating
        super.init(frame: .zero)
        backgroundColor = .clear
        stack.axis = .vertical
        stack.spacing = floating ? 16.5 : InfoPanelView.cardSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: InfoPanelView.sideInset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -InfoPanelView.sideInset),
        ])
        details = DetailsLoader.cached(asset)
        if let location = asset.location {
            placeName = PlaceNames.shared.cachedName(location)
        }
        rebuild()
        load()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (panel: InfoPanelView, _: UITraitCollection) in
            panel.rebuild()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 사진 정보가 바뀌었을 때 (날짜 조정 등). 같은 사진의 새 값
    func update(asset fresh: PHAsset) {
        guard fresh.localIdentifier == asset.localIdentifier else { return }
        let moved = !InfoPanelView.samePlace(asset.location, fresh.location)
        asset = fresh
        if moved {
            // 위치가 바뀌었으면 옛 장소 이름·지도를 버리고 다시 받음
            snapshotter?.cancel()
            snapshotter = nil
            mapLoading = false
            mapImage = nil
            mapWidth = 0
            placeName = fresh.location.flatMap { PlaceNames.shared.cachedName($0) }
        }
        rebuild()
        loadAlbumNames()
        if moved {
            loadPlace()
            setNeedsLayout()
        }
    }

    private static func samePlace(_ a: CLLocation?, _ b: CLLocation?) -> Bool {
        a?.coordinate.latitude == b?.coordinate.latitude && a?.coordinate.longitude == b?.coordinate.longitude
    }

    private func load() {
        loadAlbumNames()
        if details == nil {
            DetailsLoader.load(asset) { [weak self] found in
                guard let self else { return }
                self.details = found
                self.rebuild()
            }
        }
        loadPlace()
    }

    /// 장소 이름과 지도에 꽂을 사진
    private func loadPlace() {
        if let location = asset.location, placeName == nil, !PlaceNames.shared.isKnown(location) {
            PlaceNames.shared.lookup(location) { [weak self] name in
                guard let self, let name, InfoPanelView.samePlace(self.asset.location, location) else { return }
                self.placeName = name
                self.rebuild()
            }
        }
        if asset.location != nil {
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            Thumbs.manager.requestImage(for: asset, targetSize: CGSize(width: 150, height: 150), contentMode: .aspectFill,
                                        options: options) { [weak self] image, _ in
                guard let self, let image else { return }
                self.pinImage = image
                if self.mapImage != nil { self.rebuild() }
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        startMapIfNeeded(width: bounds.width - InfoPanelView.sideInset * 2)
    }

    /// 이 사진이 든 사진 앱 앨범 이름 (앨범 목록을 하나하나 훑지 않고 사진 앱에 물음. 뒤에서)
    private func loadAlbumNames() {
        let asset = self.asset
        DispatchQueue.global(qos: .userInitiated).async {
            let collections = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
            var ids: [String] = []
            collections.enumerateObjects { collection, _, _ in
                ids.append(Folder.albumPrefix + collection.localIdentifier)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.asset.localIdentifier == asset.localIdentifier else { return }
                // 앨범 목록에 있는 것만 (이름순 — 예전과 같은 차례)
                let snapshot = Library.shared.snapshot
                let hidden = snapshot.hiddenIDs
                let found = ids.filter { !hidden.contains($0) }
                    .compactMap { id in snapshot.nodes[id].map { (id: id, title: $0.title, cover: snapshot.cover(id)) } }
                    .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                // 그대로면 다시 그리지 않음
                if let old = self.albums, old.map(\.id) == found.map(\.id), old.map(\.title) == found.map(\.title) { return }
                self.albums = found
                self.rebuild()
            }
        }
    }

    /// 작은 지도 그림 (MapKit 스냅숏, 위치 권한 필요 없음)
    private func startMapIfNeeded(width: CGFloat) {
        guard let location = asset.location, width > 40, !mapLoading, abs(width - mapWidth) > 1 else { return }
        mapLoading = true
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 700, longitudinalMeters: 700)
        options.size = CGSize(width: width, height: InfoPanelView.mapHeight)
        options.traitCollection = traitCollection
        let snapshotter = MKMapSnapshotter(options: options)
        self.snapshotter = snapshotter   // 끝날 때까지 붙잡아 둠
        snapshotter.start { [weak self, weak snapshotter] snapshot, _ in
            // 그사이 위치가 바뀌어 새로 받는 중이면 옛 지도는 버림
            guard let self, let snapshotter, self.snapshotter === snapshotter else { return }
            self.mapLoading = false
            self.snapshotter = nil
            // 실패해도 같은 너비로는 다시 요청하지 않음 (오프라인일 때 배치할 때마다 반복 요청하지 않게)
            self.mapWidth = width
            guard let snapshot else { return }
            self.mapImage = snapshot.image
            self.mapPoint = snapshot.point(for: location.coordinate)
            self.rebuild()
        }
    }

    // MARK: 카드 만들기

    /// 기기 글자 크기를 따르는 글꼴 (순정처럼)
    private static func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
        UIFontMetrics(forTextStyle: size >= 17 ? .body : (size >= 15 ? .subheadline : .footnote))
            .scaledFont(for: .systemFont(ofSize: size, weight: weight))
    }

    private func bodySize(_ size: CGFloat) -> CGFloat { floating && size == 17 ? 15 : size }

    private func label(_ text: String, size: CGFloat = 17, weight: UIFont.Weight = .regular, color: UIColor = .label) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = InfoPanelView.font(bodySize(size), weight)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        return label
    }

    private func padded(_ content: UIView, vertical: CGFloat) -> UIView {
        let box = UIView()
        content.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: box.topAnchor, constant: vertical),
            content.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -vertical),
            content.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: InfoPanelView.textInset),
            content.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -InfoPanelView.textInset),
        ])
        return box
    }

    /// 가는 선 두께 (화면에 붙기 전이면 0.5)
    private var hairline: CGFloat {
        let scale = traitCollection.displayScale
        return scale > 0 ? 1 / scale : 0.5
    }

    /// 카드 끝에서 끝까지 이어지는 가는 가로선
    private func separator() -> UIView {
        let line = UIView()
        line.backgroundColor = .separator
        line.heightAnchor.constraint(equalToConstant: hairline).isActive = true
        return line
    }

    /// 줄들을 가는 선으로 나눈 둥근 카드
    private func card(_ rows: [UIView], separators: Bool = true) -> UIView {
        let column = UIStackView()
        column.axis = .vertical
        for (index, row) in rows.enumerated() {
            if index > 0 && separators { column.addArrangedSubview(separator()) }
            column.addArrangedSubview(row)
        }
        column.backgroundColor = floating ? .tertiarySystemFill : .secondarySystemBackground
        column.layer.cornerRadius = InfoPanelView.cornerRadius
        column.layer.cornerCurve = .continuous
        column.clipsToBounds = true
        return column
    }

    /// 한 줄짜리 카드 (모든 사진에서 보기 · 저장한 앱 · 앨범)
    private func singleRowCard(_ content: UIView, action: (() -> Void)?) -> UIView {
        if let action {
            return card([TapRow(content: content, vertical: floating ? 17 : 15, action: action)])
        }
        return card([padded(content, vertical: floating ? 17 : 15)])
    }

    /// 파란 글자 버튼 ("조정")
    private func adjustButton(_ action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle("조정", for: .normal)
        button.titleLabel?.font = InfoPanelView.font(bodySize(17))
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.tintColor = .systemBlue
        button.contentHorizontalAlignment = .trailing
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    /// 형식 배지 (JPEG · HEIF …)
    private func badge(_ text: String) -> UIView {
        let box = UIView()
        box.backgroundColor = .tertiarySystemFill
        box.layer.cornerRadius = 6
        box.layer.cornerCurve = .continuous
        let label = UILabel()
        label.text = text
        label.font = InfoPanelView.font(13, .semibold)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        // 상자는 제 크기가 없어서 글자에 걸어야 안 늘어남
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -3),
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -7),
        ])
        box.setContentHuggingPriority(.required, for: .horizontal)
        box.setContentCompressionResistancePriority(.required, for: .horizontal)
        return box
    }

    /// Live Photo 배지 (동그라미 안에 Live 모양)
    private func liveBadge() -> UIView {
        let box = UIView()
        box.backgroundColor = .tertiarySystemFill
        box.layer.cornerRadius = 11
        let glyph = UIImageView(image: UIImage(systemName: "livephoto"))
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        glyph.tintColor = .secondaryLabel
        glyph.contentMode = .center
        glyph.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(glyph)
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalToConstant: 22),
            box.heightAnchor.constraint(equalToConstant: 22),
            glyph.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        box.setContentHuggingPriority(.required, for: .horizontal)
        box.setContentCompressionResistancePriority(.required, for: .horizontal)
        return box
    }

    /// 촬영 값 다섯 칸. 칸 사이에 짧은 세로선, 첫 칸은 왼쪽·끝 칸은 오른쪽 정렬
    private func exifRow(_ values: [String]) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.distribution = .fillEqually
        var labels: [UILabel] = []
        for value in values {
            let item = label(value, size: 13, color: .secondaryLabel)
            item.numberOfLines = 1
            item.adjustsFontSizeToFitWidth = true
            item.minimumScaleFactor = 0.7
            // 순정처럼 다섯 칸 모두 칸 가운데에
            item.textAlignment = .center
            row.addArrangedSubview(item)
            labels.append(item)
        }
        let box = padded(row, vertical: 12)
        for item in labels.dropLast() {
            let line = UIView()
            line.backgroundColor = .separator
            line.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(line)
            NSLayoutConstraint.activate([
                line.centerXAnchor.constraint(equalTo: item.trailingAnchor),
                line.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                line.widthAnchor.constraint(equalToConstant: hairline),
                line.heightAnchor.constraint(equalToConstant: 18),
            ])
        }
        return box
    }

    /// 카드 위쪽을 채우는 지도 + 그 자리에 사진 핀. 누르면 지도 앱에서 열기
    private func mapView() -> UIView {
        let container = UIControl()
        container.backgroundColor = .tertiarySystemFill
        container.clipsToBounds = true
        container.heightAnchor.constraint(equalToConstant: InfoPanelView.mapHeight).isActive = true
        container.addAction(UIAction { [weak self] _ in self?.onAction?(.openPlace) }, for: .touchUpInside)
        container.isAccessibilityElement = true
        container.accessibilityTraits = .button
        container.accessibilityLabel = "지도에서 보기"
        guard let mapImage else { return container }
        let imageView = UIImageView(image: mapImage)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(imageView)
        let pin = PhotoPinView(image: pinImage)
        pin.isUserInteractionEnabled = false
        pin.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(pin)
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: container.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            imageView.widthAnchor.constraint(equalToConstant: mapImage.size.width),
            imageView.heightAnchor.constraint(equalToConstant: mapImage.size.height),
            pin.widthAnchor.constraint(equalToConstant: PhotoPinView.side),
            pin.heightAnchor.constraint(equalToConstant: PhotoPinView.side + PhotoPinView.tail),
            // 꼬리 끝이 찍은 자리
            pin.centerXAnchor.constraint(equalTo: container.leadingAnchor, constant: mapPoint.x),
            pin.bottomAnchor.constraint(equalTo: container.topAnchor, constant: mapPoint.y),
        ])
        return container
    }

    /// 작은 표지 + 앨범 이름 + 꺾쇠 (순정)
    private func albumRow(_ title: String, cover: PHAsset?) -> UIView {
        let image = UIImageView()
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        image.backgroundColor = .tertiarySystemFill
        image.layer.cornerRadius = 6
        image.layer.cornerCurve = .continuous
        image.widthAnchor.constraint(equalToConstant: floating ? 32 : 36).isActive = true
        image.heightAnchor.constraint(equalToConstant: floating ? 32 : 36).isActive = true
        if let cover {
            Thumbs.manager.requestImage(for: cover, targetSize: CGSize(width: 120, height: 120), contentMode: .aspectFill,
                                        options: Thumbs.options) { [weak image] got, _ in if let got { image?.image = got } }
        }
        let name = label(title)
        name.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        chevron.tintColor = .tertiaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [image, name, chevron])
        row.alignment = .center
        row.spacing = 12
        return row
    }

    private func rebuild() {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let isVideo = asset.mediaType == .video
        let isScreenshot = asset.mediaSubtypes.contains(.photoScreenshot)
        let isLive = asset.mediaType == .image && asset.mediaSubtypes.contains(.photoLive)
        let resources = PHAssetResource.assetResources(for: asset)
        let primaryType: PHAssetResourceType = isVideo ? .video : .photo
        let primary = resources.first { $0.type == primaryType } ?? resources.first
        let fileName = primary?.originalFilename ?? ""
        let entry = Library.shared.classifier.entry(for: asset.localIdentifier)

        // 1) 날짜·파일 이름 / 카메라·형식 / 렌즈·크기 / 촬영 값
        var rows: [UIView] = []

        let header = UIStackView()
        header.axis = .vertical
        header.spacing = floating ? -1 : 2
        let dateText = asset.creationDate.map { DateText.long($0) } ?? "날짜 없음"
        let dateLabel = label(dateText)
        let dateLine = UIStackView(arrangedSubviews: [dateLabel])
        dateLine.axis = .horizontal
        dateLine.alignment = .firstBaseline
        dateLine.spacing = 8
        // 날짜 조정은 사진 앱이 허락하는 사진만 (공유 앨범 사진 등은 안 됨)
        if asset.canPerform(.properties) {
            dateLine.addArrangedSubview(adjustButton { [weak self] in self?.onAction?(.adjustDate) })
        }
        header.addArrangedSubview(dateLine)
        if !fileName.isEmpty {
            // 순정의 iCloud 표시는 공개 API 로 상태를 알 수 없어서 넣지 않음
            header.addArrangedSubview(label((fileName as NSString).deletingPathExtension, size: 15, color: .secondaryLabel))
        }
        let headerBox = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        headerBox.addSubview(header)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: headerBox.topAnchor, constant: floating ? 15 : 14),
            header.bottomAnchor.constraint(equalTo: headerBox.bottomAnchor, constant: -15),
            header.leadingAnchor.constraint(equalTo: headerBox.leadingAnchor, constant: InfoPanelView.textInset),
            header.trailingAnchor.constraint(equalTo: headerBox.trailingAnchor, constant: -InfoPanelView.textInset),
        ])
        rows.append(headerBox)

        var cameraText = details.flatMap { DetailsLoader.cameraText($0) } ?? ""
        if cameraText.isEmpty {
            if isScreenshot {
                cameraText = "스크린샷"
            } else if isVideo {
                cameraText = entry?.cat == .recording ? "화면 녹화" : "비디오"
            } else {
                cameraText = details == nil ? "정보를 불러오는 중…" : (details?.unread == true ? "정보를 불러오지 못했어요" : "카메라 정보 없음")
            }
        }
        var format = details?.format ?? ""
        if format.isEmpty { format = (fileName as NSString).pathExtension.uppercased() }
        if format == "JPG" { format = "JPEG" }
        if format == "HEIC" { format = "HEIF" }
        let cameraLabel = label(cameraText, color: details == nil && !isScreenshot && !isVideo ? .secondaryLabel : .label)
        cameraLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let cameraRow = UIStackView(arrangedSubviews: [cameraLabel])
        cameraRow.axis = .horizontal
        cameraRow.alignment = .center
        cameraRow.spacing = 6
        if !format.isEmpty { cameraRow.addArrangedSubview(badge(format)) }
        if isLive { cameraRow.addArrangedSubview(liveBadge()) }
        rows.append(padded(cameraRow, vertical: floating ? 10.5 : 12))

        let pixels = Double(asset.pixelWidth * asset.pixelHeight) / 1_000_000
        var sizeParts = [pixels >= 1 ? "\(Int(pixels.rounded()))MP" : String(format: "%.1fMP", pixels),
                         "\(asset.pixelWidth) × \(asset.pixelHeight)"]
        if let bytes = details?.fileSize {
            // 순정처럼 숫자와 단위를 붙여서 (3.3MB)
            let text = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            sizeParts.append(text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00A0}", with: ""))
        }
        if isVideo {
            let total = Int(asset.duration.rounded())
            sizeParts.append(String(format: "%d:%02d", total / 60, total % 60))
        }
        let lensColumn = UIStackView()
        lensColumn.axis = .vertical
        lensColumn.spacing = 4
        if !isVideo, let details {
            if let lens = DetailsLoader.lensText(details) {
                lensColumn.addArrangedSubview(label(lens, size: 15, color: .secondaryLabel))
            } else if !isScreenshot {
                lensColumn.addArrangedSubview(label("렌즈 정보 없음", size: 15, color: .secondaryLabel))
            }
        }
        lensColumn.addArrangedSubview(label(sizeParts.joined(separator: " • "), size: 15, color: .secondaryLabel))
        rows.append(padded(lensColumn, vertical: 14))

        if !isVideo, let details {
            if let values = DetailsLoader.exifValues(details) {
                rows.append(exifRow(values))
            } else if !isScreenshot {
                rows.append(exifRow(Array(repeating: "-", count: 5)))
            }
        }
        stack.addArrangedSubview(card(rows))

        // 2) 지도 + 장소 이름 (파란 글자 + 꺾쇠, 누르면 지도 앱에서). 위치 조정은 넣지 않음
        if let location = asset.location {
            let place = placeName ?? String(format: "%.5f, %.5f", location.coordinate.latitude, location.coordinate.longitude)
            let placeLabel = label(place, color: .systemBlue)
            placeLabel.numberOfLines = 1
            placeLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
            chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            chevron.tintColor = .tertiaryLabel
            chevron.setContentHuggingPriority(.required, for: .horizontal)
            chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
            let placeRow = UIStackView(arrangedSubviews: [placeLabel, chevron, UIView()])
            placeRow.axis = .horizontal
            placeRow.alignment = .center
            placeRow.spacing = 6
            let row = TapRow(content: placeRow, vertical: 12) { [weak self] in self?.onAction?(.openPlace) }
            stack.addArrangedSubview(card([mapView(), row], separators: false))
        }

        if asset.location == nil, asset.canPerform(.properties) {
            stack.addArrangedSubview(singleRowCard(label("위치 추가…", color: .systemBlue)) { [weak self] in
                self?.onAction?(.addLocation)
            })
        }

        // 3) 어디서 저장됐는지: "[앱 이름(굵게)]에서 저장됨 ›" (앱 아이콘은 공개 API 로 못 얻어서 뺌)
        if let app = entry?.app {
            let text = NSMutableAttributedString(string: app, attributes: [
                .font: InfoPanelView.font(bodySize(17), .semibold), .foregroundColor: UIColor.label,
            ])
            text.append(NSAttributedString(string: "에서 저장됨", attributes: [
                .font: InfoPanelView.font(bodySize(17)), .foregroundColor: UIColor.secondaryLabel,
            ]))
            let sourceLabel = UILabel()
            sourceLabel.attributedText = text
            sourceLabel.numberOfLines = 0
            sourceLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            // 그 앱의 자동 분류 앨범이 있고 숨기지 않았을 때만 눌러서 열 수 있음 (숨긴 앨범은 Face ID 를 거쳐야 하므로)
            let folderID = "app:" + app
            let canOpen = Library.shared.snapshot.folders.contains { $0.id == folderID }
                && !Prefs.hiddenAlbums.contains(folderID)
            let sourceRow = UIStackView(arrangedSubviews: [sourceLabel])
            sourceRow.axis = .horizontal
            sourceRow.alignment = .center
            sourceRow.spacing = 6
            if canOpen {
                let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
                chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
                chevron.tintColor = .tertiaryLabel
                chevron.setContentHuggingPriority(.required, for: .horizontal)
                sourceRow.addArrangedSubview(chevron)
            }
            sourceRow.addArrangedSubview(UIView())
            var open: (() -> Void)?
            if canOpen {
                open = { [weak self] in self?.onAction?(.openSource(folderID)) }
            }
            stack.addArrangedSubview(singleRowCard(sourceRow, action: open))
        }

        // 4) 모든 사진에서 보기
        if InfoPanelView.showsLibraryLink {
            stack.addArrangedSubview(singleRowCard(label("모든 사진에서 보기", color: .systemBlue)) { [weak self] in
                self?.onAction?(.showInLibrary)
            })
        }

        // 5) 들어 있는 앨범 (이 앱에서 더한 것. 맨 끝). 찾는 것은 load() 가 뒤에서
        let extra = InfoPanelView.extraAlbumNames?(asset) ?? []
        if let albums, !(albums.isEmpty && extra.isEmpty) {
            var rows: [UIView] = extra.map { padded(label($0), vertical: 15) }
            rows += albums.map { album in
                TapRow(content: albumRow(album.title, cover: album.cover), vertical: floating ? 16 : 10) { [weak self] in self?.onAction?(.openSource(album.id)) }
            }
            stack.addArrangedSubview(card(rows))
        } else {
            let text = albums == nil ? "앨범 확인 중" : (asset.isHidden ? "가려진 항목" : "앨범 없음 (미분류)")
            stack.addArrangedSubview(singleRowCard(label(text, color: .secondaryLabel), action: nil))
        }

        onContentChange?()
    }
}

// MARK: - 아이패드 정보 창 (순정 iOS 27: 사진 위에 떠 있는 폭 375pt 판)

/// 제목 줄을 끌면 옮기고 놓으면 가까운 모서리로, 아래 손잡이를 끌면 높이를 바꿈. 열어 둔 채 사진을 넘기면 내용만 바뀜
final class FloatingInfoPanel: UIView, UIGestureRecognizerDelegate {
    var onAction: ((InfoAction) -> Void)?
    var onClose: (() -> Void)?

    private var panel: InfoPanelView
    private let scroll = UIScrollView()
    private let header = UIView()
    private let footer = UIView()
    private let content = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    /// 순정 화면에서 잰 값
    private static let width: CGFloat = 375
    private static let headerHeight: CGFloat = 79
    private static let footerHeight: CGFloat = 21
    private static let minHeight: CGFloat = 148
    private static let portraitHeight: CGFloat = 593
    private static let margin: CGFloat = 20
    private static let top: CGFloat = 132
    /// 마지막에 둔 모서리 (앱을 켜 둔 동안 기억)
    private static var corner = (right: true, bottom: false)
    /// 손으로 바꾼 높이. nil 이면 내용만큼
    private var chosenHeight: CGFloat?
    private var dragStart: CGRect = .zero
    /// 아래 모서리에서 높이를 바꾸면 위쪽 자리를 그대로 둠 (순정. 다시 옮길 때까지)
    private var keptTop: CGFloat?

    init(asset: PHAsset) {
        panel = InfoPanelView(asset: asset, floating: true)
        super.init(frame: .zero)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.12
        layer.shadowRadius = 10
        layer.shadowOffset = .zero
        content.layer.cornerRadius = 10
        content.layer.cornerCurve = .continuous
        content.clipsToBounds = true
        addSubview(content)
        let title = UILabel()
        title.text = "정보"
        title.font = .systemFont(ofSize: 22, weight: .bold)
        title.accessibilityTraits = .header
        let close = UIButton(type: .system, primaryAction: UIAction(image: UIImage(systemName: "xmark")) { [weak self] _ in
            self?.onClose?()
        })
        close.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 19), forImageIn: .normal)
        close.tintColor = .label
        close.accessibilityLabel = "닫기"
        title.sizeToFit()
        title.frame.origin = CGPoint(x: InfoPanelView.sideInset, y: 31 - title.bounds.height / 2)
        close.frame = CGRect(x: FloatingInfoPanel.width - 49, y: 9, width: 44, height: 44)
        header.addSubview(title)
        header.addSubview(close)
        let line = UIView(frame: CGRect(x: 0, y: 0, width: FloatingInfoPanel.width, height: 0.5))
        line.backgroundColor = .separator
        let grabber = UIView(frame: CGRect(x: (FloatingInfoPanel.width - 60) / 2, y: 8, width: 60, height: 4))
        grabber.backgroundColor = .tertiaryLabel
        grabber.layer.cornerRadius = 2
        footer.addSubview(line)
        footer.addSubview(grabber)
        for part in [scroll, header, footer] { content.contentView.addSubview(part) }
        let move = UIPanGestureRecognizer(target: self, action: #selector(moved(_:)))
        header.addGestureRecognizer(move)
        let resize = UIPanGestureRecognizer(target: self, action: #selector(resized(_:)))
        footer.addGestureRecognizer(resize)
        // 판 위의 누름·끌기가 뒤의 사진으로 새지 않게
        let shieldTap = UITapGestureRecognizer()
        let shieldPan = UIPanGestureRecognizer()
        for shield in [shieldTap, shieldPan] as [UIGestureRecognizer] {
            shield.cancelsTouchesInView = false
            shield.delegate = self
            addGestureRecognizer(shield)
        }
        attachPanel()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 판 안의 제스처끼리는 같이 (가로막는 것은 뒤의 사진 쪽만)
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other.view?.isDescendant(of: self) == true
    }

    private func attachPanel() {
        scroll.addSubview(panel)
        panel.onContentChange = { [weak self] in self?.superview?.setNeedsLayout() }
        panel.onAction = { [weak self] action in self?.onAction?(action) }
    }

    /// 지금 사진의 정보로 (같은 사진이면 새 값만)
    func show(_ asset: PHAsset) {
        if asset.localIdentifier == panel.asset.localIdentifier {
            panel.update(asset: asset)
            return
        }
        panel.removeFromSuperview()
        panel = InfoPanelView(asset: asset, floating: true)
        attachPanel()
        superview?.setNeedsLayout()
    }

    /// 내용이 다 보이는 높이 (화면에 들어가는 만큼)
    private func maxHeight(in bounds: CGRect) -> CGFloat {
        let full = FloatingInfoPanel.headerHeight + panel.frame.height + 18 + FloatingInfoPanel.footerHeight
        let room = bounds.height - FloatingInfoPanel.top - 34
        let cap = bounds.height > bounds.width ? min(room, FloatingInfoPanel.portraitHeight) : room
        return max(FloatingInfoPanel.minHeight, min(full, cap))
    }

    func place(in bounds: CGRect, bottomInset: CGFloat) {
        guard !dragging else { return }
        if placedSize != bounds.size {
            placedSize = bounds.size
            keptTop = nil
        }
        let height = panel.systemLayoutSizeFitting(CGSize(width: FloatingInfoPanel.width, height: UIView.layoutFittingCompressedSize.height),
                                                   withHorizontalFittingPriority: .required,
                                                   verticalFittingPriority: .fittingSizeLevel).height
        panel.frame = CGRect(x: 0, y: 0, width: FloatingInfoPanel.width, height: height)
        scroll.contentSize = CGSize(width: FloatingInfoPanel.width, height: height + 18)
        let limit = maxHeight(in: bounds)
        let size = CGSize(width: FloatingInfoPanel.width, height: min(limit, chosenHeight ?? limit))
        let corner = FloatingInfoPanel.corner
        let bottom = bounds.height - bottomInset - FloatingInfoPanel.margin - size.height
        frame = CGRect(x: corner.right ? bounds.width - FloatingInfoPanel.margin - size.width : FloatingInfoPanel.margin,
                       y: corner.bottom ? (keptTop ?? max(FloatingInfoPanel.top, bottom)) : FloatingInfoPanel.top, width: size.width, height: size.height)
        bottomSpace = bottomInset
        layoutParts()
    }

    private var bottomSpace: CGFloat = 0
    private var placedSize: CGSize = .zero
    private var dragging = false

    private func layoutParts() {
        content.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 10).cgPath
        header.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 64)
        footer.frame = CGRect(x: 0, y: bounds.height - FloatingInfoPanel.footerHeight, width: bounds.width, height: FloatingInfoPanel.footerHeight)
        scroll.frame = CGRect(x: 0, y: FloatingInfoPanel.headerHeight, width: bounds.width,
                              height: max(0, bounds.height - FloatingInfoPanel.headerHeight - FloatingInfoPanel.footerHeight))
    }

    @objc private func moved(_ gesture: UIPanGestureRecognizer) {
        guard let host = superview else { return }
        switch gesture.state {
        case .began:
            dragging = true
            dragStart = frame
        case .changed:
            let move = gesture.translation(in: host)
            frame = dragStart.offsetBy(dx: move.x, dy: move.y)
        case .ended, .cancelled, .failed:
            dragging = false
            keptTop = nil
            // 놓는 속도까지 보태 가까운 모서리로
            let speed = gesture.velocity(in: host)
            let target = CGPoint(x: frame.midX + speed.x * 0.15, y: frame.midY + speed.y * 0.15)
            FloatingInfoPanel.corner = (target.x > host.bounds.midX, target.y > host.bounds.midY)
            UIView.animate(springDuration: 0.4, bounce: 0.1, options: [.allowUserInteraction]) {
                self.place(in: host.bounds, bottomInset: self.bottomSpace)
            }
        default:
            break
        }
    }

    @objc private func resized(_ gesture: UIPanGestureRecognizer) {
        guard let host = superview else { return }
        switch gesture.state {
        case .began:
            dragging = true
            dragStart = frame
        case .changed:
            let limit = maxHeight(in: host.bounds)
            let height = min(limit, max(FloatingInfoPanel.minHeight, dragStart.height + gesture.translation(in: host).y))
            chosenHeight = height >= limit - 1 ? nil : height
            frame.size.height = height
            layoutParts()
        case .ended, .cancelled, .failed:
            dragging = false
            if FloatingInfoPanel.corner.bottom { keptTop = frame.minY }
        default:
            break
        }
    }
}

// MARK: - 날짜·시간 조정 시트

/// 정보 카드의 "조정" → 날짜와 시간을 고르는 시트. "조정" 을 누르면 onSave
final class DateAdjustViewController: UIViewController {
    private let original: Date
    private let picker = UIDatePicker()
    /// 달력에서 고르면 초가 버려지므로 원래 초를 다시 붙임 (여러 장을 옮길 때 간격이 어긋나지 않게)
    private var picked: Date {
        func minute(_ date: Date) -> TimeInterval { (date.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60 }
        return Date(timeIntervalSinceReferenceDate: minute(picker.date) + original.timeIntervalSinceReferenceDate - minute(original))
    }
    var onSave: ((Date) -> Void)?

    init(date: Date) {
        original = date
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private let adjustedValue = UILabel()

    /// "2026. 11. 17. 오후 9:47:06" (순정 표기)
    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        title = "날짜 및 시간 조정"
        // 순정 iOS 27: 왼쪽 X, 오른쪽 파란 "조정"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "조정", style: .done, target: self, action: #selector(saveTapped))

        func row(_ title: String, _ value: UILabel, valueColor: UIColor) -> UIView {
            let titleLabel = UILabel()
            titleLabel.text = title
            titleLabel.font = .preferredFont(forTextStyle: .body)
            value.font = .preferredFont(forTextStyle: .body)
            value.textColor = valueColor
            value.textAlignment = .right
            value.adjustsFontSizeToFitWidth = true
            value.minimumScaleFactor = 0.7
            let stack = UIStackView(arrangedSubviews: [titleLabel, value])
            stack.spacing = 12
            titleLabel.setContentHuggingPriority(.required, for: .horizontal)
            titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
            return stack
        }
        func divider() -> UIView {
            let line = UIView()
            line.backgroundColor = .separator
            line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
            return line
        }
        func card(_ views: [UIView]) -> UIView {
            let stack = UIStackView(arrangedSubviews: views)
            stack.axis = .vertical
            stack.translatesAutoresizingMaskIntoConstraints = false
            let card = UIView()
            card.backgroundColor = .secondarySystemGroupedBackground
            card.layer.cornerRadius = 26
            card.layer.cornerCurve = .continuous
            card.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 4),
                stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -4),
                stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
                stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            ])
            return card
        }

        // 위 카드: 원본 / 조정 후
        let originalValue = UILabel()
        originalValue.text = Self.stamp.string(from: original)
        adjustedValue.text = Self.stamp.string(from: original)
        let top = card([row("원본", originalValue, valueColor: .tertiaryLabel), divider(),
                        row("조정 후", adjustedValue, valueColor: .secondaryLabel)])

        // 아래 카드: 달력 + 시간, 시간대
        picker.datePickerMode = .dateAndTime
        picker.preferredDatePickerStyle = .inline
        picker.locale = Locale(identifier: "ko_KR")
        picker.date = original
        picker.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.adjustedValue.text = Self.stamp.string(from: self.picked)
        }, for: .valueChanged)
        let zoneValue = UILabel()
        zoneValue.text = Self.zoneName(TimeZone.current)
        let bottom = card([picker, divider(), row("시간대", zoneValue, valueColor: .secondaryLabel)])

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)
        let content = UIStackView(arrangedSubviews: [top, bottom])
        content.axis = .vertical
        content.spacing = 28
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            content.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -16),
        ])
    }

    /// 시간대 도시 이름 (순정처럼 "서울")
    private static func zoneName(_ zone: TimeZone) -> String {
        let known = ["Asia/Seoul": "서울", "Asia/Tokyo": "도쿄", "America/Los_Angeles": "로스앤젤레스",
                     "America/New_York": "뉴욕", "Europe/London": "런던", "Europe/Paris": "파리"]
        if let name = known[zone.identifier] { return name }
        return zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") }
            ?? zone.localizedName(for: .generic, locale: Locale(identifier: "ko_KR")) ?? zone.identifier
    }

    @objc private func cancel() {
        dismiss(animated: true)
    }

    @objc private func saveTapped() {
        let date = picked
        let onSave = self.onSave
        dismiss(animated: true) {
            onSave?(date)
        }
    }
}

// MARK: - 위치 추가 시트 (순정처럼: 장소를 검색해서 고름)

final class LocationSearchViewController: UITableViewController, UISearchBarDelegate, MKLocalSearchCompleterDelegate {
    var onPick: ((CLLocation) -> Void)?
    private let completer = MKLocalSearchCompleter()
    private var results: [MKLocalSearchCompletion] = []
    /// 순정 iOS 27: 제목 바로 밑에 검색창 (아래쪽 검색이 아님)
    private let searchBar = UISearchBar()
    private var searching = false

    init() {
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if title == nil { title = "위치 조정" }
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(cancel))
        view.backgroundColor = .systemBackground
        searchBar.placeholder = "새로운 위치 입력"
        searchBar.searchBarStyle = .minimal
        searchBar.delegate = self
        // 순정처럼 비어 있을 때 오른쪽에 마이크 (누르면 입력 시작, 받아쓰기는 키보드의 마이크)
        searchBar.setImage(UIImage(systemName: "mic.fill"), for: .bookmark, state: .normal)
        searchBar.showsBookmarkButton = true
        // 순정처럼 양옆 여백을 더 두고, 위아래에 가는 선
        let header = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 64))
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(searchBar)
        var constraints = [
            searchBar.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 8),
            searchBar.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            searchBar.centerYAnchor.constraint(equalTo: header.centerYAnchor),
        ]
        for top in [true, false] {
            let line = UIView()
            line.backgroundColor = .separator
            line.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(line)
            constraints += [
                line.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
                line.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
                line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
                top ? line.topAnchor.constraint(equalTo: header.topAnchor) : line.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        tableView.tableHeaderView = header
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "place")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 바로 입력할 수 있게
        DispatchQueue.main.async { self.searchBar.becomeFirstResponder() }
    }

    @objc private func cancel() {
        dismiss(animated: true)
    }

    func searchBarBookmarkButtonClicked(_ searchBar: UISearchBar) {
        searchBar.becomeFirstResponder()
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        searchBar.showsBookmarkButton = searchText.isEmpty
        let text = searchText.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            results = []
            tableView.reloadData()
        } else {
            completer.queryFragment = text
        }
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = completer.results
        tableView.reloadData()
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        results = []
        tableView.reloadData()
        // 글자를 이어 치며 앞 검색이 취소된 것은 빼고
        if (error as? MKError)?.code != .loadingThrottled, searchBar.text?.isEmpty == false, !completer.isSearching {
            toast("장소를 검색하지 못했어요. 인터넷 연결을 확인해 주세요")
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        results.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "place", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        let result = results[indexPath.row]
        content.text = result.title
        content.secondaryText = result.subtitle
        content.secondaryTextProperties.color = .secondaryLabel
        content.image = UIImage(systemName: "mappin.circle.fill")
        content.imageProperties.tintColor = .systemRed
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !searching else { return }
        searching = true
        let request = MKLocalSearch.Request(completion: results[indexPath.row])
        MKLocalSearch(request: request).start { [weak self] response, _ in
            guard let self else { return }
            self.searching = false
            guard let coordinate = response?.mapItems.first?.placemark.coordinate else {
                self.toast("위치를 찾지 못했어요. 인터넷 연결을 확인하고 다시 골라 주세요")
                return
            }
            let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            let onPick = self.onPick
            self.searchBar.resignFirstResponder()
            self.dismiss(animated: true) { onPick?(location) }
        }
    }
}
