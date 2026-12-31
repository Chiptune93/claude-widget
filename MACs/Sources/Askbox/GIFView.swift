import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers
import AskCore

/// **GIF 를 프레임 목록으로 펼쳐 둔 것.**
///
/// `NSImageView(animates:)` 를 쓰면 한 줄이면 되지만, 그건 AppKit 뷰라
/// `ImageRenderer` 가 못 그린다 — 오프스크린으로 뜨면 «이미지 없음» 사각형이 나온다
/// (실측 2026-09-21). 화면 기록 권한이 없는 환경에서 이 앱을 검증하는 유일한 길이
/// 오프스크린 렌더라, **검증할 수 없는 구현은 쓸 수 없다.** 그래서 프레임을 직접
/// 펼쳐 SwiftUI 로 돌린다.
struct AnimatedImage: Equatable {
    let frames: [NSImage]
    let durations: [Double]

    var totalDuration: Double { durations.reduce(0, +) }
    var isAnimated: Bool { frames.count > 1 }

    /// 경과 시간에 맞는 프레임. **총 길이가 0 이면 첫 장**으로 — 나눗셈에서 터지지 않게.
    func frame(at elapsed: Double) -> NSImage? {
        guard !frames.isEmpty else { return nil }
        guard totalDuration > 0 else { return frames[0] }
        var remaining = elapsed.truncatingRemainder(dividingBy: totalDuration)
        for (index, duration) in durations.enumerated() {
            if remaining < duration { return frames[index] }
            remaining -= duration
        }
        return frames[frames.count - 1]
    }

    static func == (lhs: AnimatedImage, rhs: AnimatedImage) -> Bool {
        lhs.frames.count == rhs.frames.count && lhs.durations == rhs.durations
    }
}

/// 파일을 프레임으로 펼치고 기억해 둔다. 폴링마다 다시 읽으면 애니메이션이 매번
/// 처음으로 돌아가 «움직이지 않는 것처럼» 보인다.
@MainActor
enum ImageLoader {

    private static var cache: [String: AnimatedImage?] = [:]

    static func load(_ path: String) -> AnimatedImage? {
        if let cached = cache[path] { return cached }
        let loaded = read(path)
        cache[path] = loaded
        return loaded
    }

    static func isReadable(_ path: String) -> Bool { load(path) != nil }

    /// 캐시를 비운다 — 사용자가 같은 경로의 파일을 갈아 끼웠을 때.
    static func forget(_ path: String) { cache[path] = nil }

    /// **`CGImageSource` 로 읽는다. `NSBitmapImageRep` 은 알파를 잃는다.**
    ///
    /// 실측 2026-09-21: 알파가 있는 GIF(모서리 alpha=0)를 `NSBitmapImageRep` 의
    /// `currentFrame` + `cgImage` 로 뽑으면 **프레임 전체가 불투명**해진다
    /// (144×144 전부 alpha 255). 그래서 배경을 지워도 캐릭터가 네모 상자에 담겨
    /// 보였다 — 상자를 그린 것이 우리가 아니라 **추출 과정**이었다.
    ///
    /// `CGImageSourceCreateImageAtIndex` 는 프레임의 알파를 그대로 준다.
    private static func read(_ path: String) -> AnimatedImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, nil) else {
            return single(path)
        }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return single(path) }

        var frames: [NSImage] = []
        var durations: [Double] = []
        for index in 0..<count {
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, index, nil)
            else { continue }
            let sized = downsampled(cgImage)
            frames.append(
                NSImage(cgImage: sized, size: NSSize(width: sized.width, height: sized.height)))
            durations.append(delay(of: source, at: index))
        }
        guard !frames.isEmpty else { return single(path) }
        return AnimatedImage(frames: frames, durations: durations)
    }

    /// 한 장짜리 그림(PNG 등)도 받는다 — 움직이지 않는 애니메이션으로 본다.
    private static func single(_ path: String) -> AnimatedImage? {
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        return AnimatedImage(frames: [image], durations: [1])
    }

    /// 마스코트는 72pt(=144px) 로 그려지는데 원본은 480×480 이다. 원본 크기로 들고
    /// 있으면 프레임 12장에 10.5MB 다 — 늘 떠 있는 앱에서는 그냥 낭비다.
    ///
    /// **그림은 달라지지 않는다.** 어차피 그릴 때 최근접으로 축소하고 있어서
    /// (픽셀아트가 뭉개지지 않게 `.interpolation(.none)`), 같은 방식으로 미리
    /// 줄여 두는 것과 결과가 같다.
    private static let maxPixel = 192

    private static func downsampled(_ image: CGImage) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > maxPixel else { return image }
        let scale = Double(maxPixel) / Double(longest)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))

        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        // 그릴 때와 같은 방식 — 픽셀아트의 각을 살린다.
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    /// 프레임 간격. **`0` 으로 적힌 GIF 가 실제로 있다** — 브라우저와 같은 하한을 쓴다.
    private static func delay(of source: CGImageSource, at index: Int) -> Double {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil)
            as? [CFString: Any],
            let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        else { return 0.1 }
        let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double
        let clamped = gif[kCGImagePropertyGIFDelayTime] as? Double
        let value = unclamped ?? clamped ?? 0.1
        return value < 0.02 ? 0.1 : value
    }
}


/// 움직이는 그림 한 장. 프레임이 하나면 그냥 정지화면이다.
///
/// **`TimelineView(.animation)` 을 쓰지 않는다.** 화면에서는 돌지만 `ImageRenderer`
/// 안에서는 프레임을 만들지 못해 「이미지 없음」 사각형이 나온다(실측 2026-09-21:
/// 노랑·빨강 빗금이 그려졌다). 이 기기에는 화면 기록 권한이 없어 오프스크린 렌더가
/// **이 앱을 눈으로 확인하는 유일한 길**이라, 거기서 안 보이는 구현은 쓸 수 없다.
///
/// 그래서 경과 시간을 직접 들고 타이머로 넘긴다. 렌더에서는 타이머가 안 돌아
/// 첫 장이 그려진다 — 그림이 맞는지 판정하기에는 그것으로 충분하다.
struct GIFView: View {
    let path: String
    let size: CGFloat

    @State private var elapsed: Double = 0

    var body: some View {
        if let animation = ImageLoader.load(path) {
            frame(animation)
                // **그림 자기 속도로만 돌린다.**
                //
                // 24fps 고정으로 돌리던 때가 있었는데, 기본 마스코트는 5.2fps(12장/2.3초)라
                // 필요한 것보다 4.6배 자주 다시 그렸다 — 대기 상태에서 CPU 2.3% 를
                // 계속 먹었다(실측 2026-09-21). 데스크톱에 늘 떠 있는 것이라 그대로 배터리다.
                //
                // `task(id:)` 라서 그림이 바뀌면 알아서 새로 시작하고, 창이 사라지면 취소된다.
                .task(id: path) {
                    guard animation.isAnimated else { return }
                    let step = max(0.05, animation.durations.min() ?? 0.1)
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(step))
                        if Task.isCancelled { return }
                        elapsed += step
                    }
                }
        }
    }

    private func frame(_ animation: AnimatedImage) -> some View {
        Group {
            if let image = animation.frame(at: elapsed) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.none)  // 픽셀아트가 뭉개지지 않게
                    .aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: size, height: size)
    }

    @MainActor
    static func isReadable(_ path: String) -> Bool { ImageLoader.isReadable(path) }
}

/// 앱이 함께 싣고 다니는 기본 마스코트를 찾는 자리.
///
/// **고른 그림이 없어도, 고른 그림이 사라져도 얼굴이 있어야 한다.** 사용자가
/// `~/Downloads` 를 비우면 설정에 남은 경로는 가리키는 것이 없고, 그때 위젯이
/// 글자 상자로 돌아가면 «망가졌다» 로 보인다.
@MainActor
enum DefaultMascot {

    /// 개발 빌드는 SwiftPM 리소스 번들(`Bundle.module`), 설치본은 앱 번들 안.
    /// 둘 다 보는 이유는 `make install` 전에도 그대로 돌아야 하기 때문이다.
    static func path(for state: WidgetState) -> String? {
        let name = state.defaultMascotName
        let candidates = [
            Bundle.module.url(forResource: "Mascots/\((name as NSString).deletingPathExtension)", withExtension: "gif"),
            Bundle.main.resourceURL?.appendingPathComponent("Mascots/\(name)"),
        ]
        return candidates.compactMap { $0 }
            .first { FileManager.default.fileExists(atPath: $0.path) }?.path
    }

    /// 지금 이 상태에 쓸 그림. 사용자가 고른 것이 우선이고, 읽을 수 없으면 기본으로 내려간다.
    static func resolve(_ chosen: String?, for state: WidgetState) -> String? {
        if let chosen, GIFView.isReadable(chosen) { return chosen }
        return path(for: state)
    }
}

/// 평소에 떠 있는 얼굴. **GIF 가 없어도 자리를 지킨다** — 여기가 설정으로 들어가는
/// 유일한 문이고 창을 옮기는 손잡이라, 사라지면 위젯을 다시 부를 방법이 없다.
struct Mascot: View {
    let state: WidgetStateVisual
    let gifPath: String?

    /// 박스가 없으니 조금 크게 둔다 — 72pt. 테두리가 없는 만큼 실루엣이 곧 크기다.
    static let size: CGFloat = 72

    var body: some View {
        Group {
            if let gifPath, GIFView.isReadable(gifPath) {
                // **바탕도 테두리도 그림자도 없다.** 고른 그림이 그대로 보여야 한다 —
                // 알파가 있는 GIF 를 상자에 넣으면 그 상자가 곧 배경이 된다.
                GIFView(path: gifPath, size: Self.size)
            } else {
                fallback
            }
        }
        .frame(width: Self.size, height: Self.size)
        .overlay(alignment: .topTrailing) { badge }
    }

    /// GIF 를 안 골랐거나 못 읽을 때만 그린다.
    ///
    /// 여기가 설정으로 들어가는 유일한 문이라 **아무것도 안 그리면 앱을 조작할 수
    /// 없다.** 그래서 이때만 최소한의 표식을 둔다 — 그림이 있으면 사라진다.
    private var fallback: some View {
        VStack(spacing: 3) {
            Text(state.mark)
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .foregroundStyle(state.tint)
            Text("Ask")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Design.secondary)
        }
        .frame(width: Self.size, height: Self.size)
        .background(Design.base.opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: Design.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Design.radiusCard, style: .continuous)
                .strokeBorder(Design.border, lineWidth: 1))
    }

    /// 대기 건수. 마스코트만 보고도 «몇 개 밀렸는지» 를 알아야 한다.
    /// 투명 배경 위에 얹히므로 **자기 바탕을 갖는다** — 캐릭터 색과 겹쳐도 읽히게.
    @ViewBuilder
    private var badge: some View {
        if state.count > 1 {
            Text("\(state.count)")
                .font(Design.badge)
                .foregroundStyle(Design.base)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Design.waiting, in: Capsule())
                .overlay(Capsule().strokeBorder(Design.base.opacity(0.5), lineWidth: 1))
                .offset(x: 4, y: -2)
        }
    }
}

/// 마스코트가 그릴 것. 상태와 건수를 한 덩어리로 넘긴다.
struct WidgetStateVisual: Equatable {
    let state: WidgetState
    let count: Int

    var tint: Color {
        switch state {
        // 대기 중에도 **읽을 수 있을 만큼**은 밝아야 한다. 액센트(앰버)는 쓰지 않는다 —
        // 그건 «묻고 있다» 전용이라, 평소에 켜 두면 신호가 죽는다.
        case .idle: return Design.secondary
        case .asking, .queued: return Design.waiting
        }
    }

    /// GIF 가 없을 때 쓰는 표시. 이모지를 쓰지 않는다 — 터미널 쪽 세계의 기호를 쓴다.
    var mark: String {
        switch state {
        case .idle: return "·"
        case .asking, .queued: return "?"
        
        }
    }
}
