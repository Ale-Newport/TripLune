import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import MapKit
import SwiftUI
import UIKit

/// Everything the off-main video encoder needs. Text and cards are rendered with SwiftUI on the main actor beforehand;
/// photos are loaded lazily inside the encoder so memory stays low.
nonisolated struct RecapPlan: Sendable {
    nonisolated struct Slide: Sendable {
        let photoID: UUID
        let assetID: String
        let caption: CGImage?
        let index: Int
    }

    nonisolated struct Label: Sendable {
        let image: CGImage
        let point: CGPoint  // top-left coordinates, pixels
    }

    nonisolated struct Route: Sendable {
        let base: CGImage
        let header: CGImage?
        let points: [CGPoint]  // top-left coordinates, pixels
        let labels: [Label]
        let color: CGColor
    }

    var title: CGImage
    var route: Route?
    var slides: [Slide]
    var stats: CGImage
    var outro: CGImage
}

nonisolated enum RecapVideoRenderer {
    static let width = 1080
    static let height = 1920
    static let fps: Int32 = 30
    static let fade = 0.5

    nonisolated enum RenderError: LocalizedError {
        case writer(String)
        var errorDescription: String? {
            switch self { case .writer(let m): String(localized: "The video couldn't be created (\(m)).") }
        }
    }

    nonisolated private enum Segment {
        case title, route, slide(Int), stats, outro
    }

    nonisolated private final class SlideImages {
        let fg: CGImage?
        let bg: CGImage?
        init(fg: CGImage?, bg: CGImage?) { self.fg = fg; self.bg = bg }
    }

    /// Renders a vertical 1080×1920 H.264 MP4 off the main actor.
    @concurrent
    static func render(plan: RecapPlan, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 9_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: 60,
            ] as [String: Any],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ])
        guard writer.canAdd(input) else { throw RenderError.writer("input") }
        writer.add(input)
        guard writer.startWriting() else { throw RenderError.writer(writer.error?.localizedDescription ?? "start") }
        writer.startSession(atSourceTime: .zero)

        var segments: [(Segment, Double)] = [(.title, 3.2)]
        if plan.route != nil { segments.append((.route, 5.5)) }
        for i in plan.slides.indices { segments.append((.slide(i), 2.9)) }
        segments.append((.stats, 3.8))
        segments.append((.outro, 2.6))
        var starts: [Double] = []
        var acc = 0.0
        for s in segments { starts.append(acc); acc += s.1 }
        let total = acc
        let frameCount = Int(total * Double(fps))
        var cache: [Int: SlideImages] = [:]
        let ciContext = CIContext(options: [.cacheIntermediates: false])
        let space = CGColorSpaceCreateDeviceRGB()

        func images(for i: Int) -> SlideImages {
            if let hit = cache[i] { return hit }
            let slide = plan.slides[i]
            var fg = MemoryPhotoSource.cgImageSync(assetID: slide.assetID, maxPixel: 1600)
            if fg == nil { fg = MemoryPhotoSource.cgImage(contentsOf: MemoryThumbCache.url(for: slide.photoID), maxPixel: 1600) }
            let bg = fg.flatMap { blurredBackground($0, context: ciContext) }
            let loaded = SlideImages(fg: fg, bg: bg)
            cache[i] = loaded
            for k in cache.keys where k < i - 1 { cache[k] = nil }
            return loaded
        }

        func draw(_ seg: Segment, local t: Double, duration: Double, in ctx: CGContext) {
            switch seg {
            case .title: drawCard(plan.title, t: t, duration: duration, zoom: (1.08, 1.0), in: ctx)
            case .stats: drawCard(plan.stats, t: t, duration: duration, zoom: (1.0, 1.04), in: ctx)
            case .outro: drawCard(plan.outro, t: t, duration: duration, zoom: (1.0, 1.03), in: ctx)
            case .route: if let route = plan.route { drawRoute(route, t: t, duration: duration, in: ctx) }
            case .slide(let i): drawSlide(plan.slides[i], images: images(for: i), t: t, duration: duration, in: ctx)
            }
        }

        for frame in 0..<frameCount {
            try Task.checkCancellation()
            let t = Double(frame) / Double(fps)
            var idx = segments.count - 1
            while idx > 0 && starts[idx] > t { idx -= 1 }
            let local = t - starts[idx]
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(3))
            }
            guard let pool = adaptor.pixelBufferPool else { throw RenderError.writer("pool") }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let buffer = pb else { throw RenderError.writer("buffer") }
            CVPixelBufferLockBaseAddress(buffer, [])
            guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else {
                CVPixelBufferUnlockBaseAddress(buffer, [])
                throw RenderError.writer("context")
            }
            ctx.setFillColor(CGColor(red: 0.06, green: 0.05, blue: 0.14, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.interpolationQuality = .high
            if idx > 0, local < fade {
                let prev = segments[idx - 1]
                draw(prev.0, local: prev.1 + local, duration: prev.1, in: ctx)
                ctx.saveGState()
                ctx.setAlpha(CGFloat(ease(local / fade)))
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                draw(segments[idx].0, local: local, duration: segments[idx].1, in: ctx)
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            } else {
                draw(segments[idx].0, local: local, duration: segments[idx].1, in: ctx)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            if !adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps)) {
                throw RenderError.writer(writer.error?.localizedDescription ?? "append")
            }
            if frame % 6 == 0 { progress(Double(frame) / Double(frameCount)) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw RenderError.writer(writer.error?.localizedDescription ?? "finish") }
        progress(1)
    }

    // MARK: Drawing (CoreGraphics origin is bottom-left; layouts are computed top-left and flipped)

    static func ease(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    static func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: CGFloat(height) - r.maxY, width: r.width, height: r.height) }
    static func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: CGFloat(height) - p.y) }

    static func aspectFill(_ size: CGSize, in frame: CGSize) -> CGSize {
        let s = max(frame.width / size.width, frame.height / size.height)
        return CGSize(width: size.width * s, height: size.height * s)
    }

    private static func drawCard(_ image: CGImage, t: Double, duration: Double, zoom: (Double, Double), in ctx: CGContext) {
        let p = ease(t / duration)
        let s = CGFloat(zoom.0 + (zoom.1 - zoom.0) * p)
        let w = CGFloat(width) * s, h = CGFloat(height) * s
        ctx.draw(image, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
    }

    private static func drawSlide(_ slide: RecapPlan.Slide, images: SlideImages, t: Double, duration: Double, in ctx: CGContext) {
        let frame = CGSize(width: width, height: height)
        let p = CGFloat(ease(t / duration))
        if let bg = images.bg {
            let size = aspectFill(CGSize(width: bg.width, height: bg.height), in: frame)
            ctx.draw(bg, in: CGRect(x: (frame.width - size.width) / 2, y: (frame.height - size.height) / 2, width: size.width, height: size.height))
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.25))
            ctx.fill(CGRect(origin: .zero, size: frame))
        }
        guard let fg = images.fg else { return }
        let imgSize = CGSize(width: fg.width, height: fg.height)
        let zoomIn = slide.index % 2 == 0
        let scale = zoomIn ? 1.0 + 0.12 * p : 1.12 - 0.12 * p
        let dir: CGFloat = slide.index % 4 < 2 ? 1 : -1
        if imgSize.height >= imgSize.width * 1.1 {
            // Portrait: full-bleed Ken Burns.
            let base = aspectFill(imgSize, in: frame)
            let w = base.width * scale, h = base.height * scale
            let panX = (w - frame.width) / 2 * dir * (p - 0.5)
            let panY = (h - frame.height) / 2 * (zoomIn ? 1 : -1) * (p - 0.5) * 0.6
            ctx.draw(fg, in: CGRect(x: (frame.width - w) / 2 + panX, y: (frame.height - h) / 2 + panY, width: w, height: h))
        } else {
            // Landscape/square: framed photo over its own blurred backdrop, gently drifting.
            let maxW = frame.width - 96
            let fitted = CGSize(width: maxW, height: maxW * imgSize.height / imgSize.width)
            let w = fitted.width * scale * 0.96, h = fitted.height * scale * 0.96
            let x = (frame.width - w) / 2 + 24 * dir * (p - 0.5)
            let topY = (frame.height - h) / 2 - 140
            let rect = flip(CGRect(x: x, y: topY, width: w, height: h))
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 50, color: CGColor(gray: 0, alpha: 0.55))
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 36, cornerHeight: 36, transform: nil))
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 36, cornerHeight: 36, transform: nil))
            ctx.clip()
            ctx.draw(fg, in: rect)
            ctx.restoreGState()
        }
        if let caption = slide.caption {
            let a = CGFloat(ease((t - 0.25) / 0.6))
            let w = CGFloat(caption.width), h = CGFloat(caption.height)
            ctx.saveGState()
            ctx.setAlpha(a)
            ctx.draw(caption, in: flip(CGRect(x: (frame.width - w) / 2, y: frame.height - h + (1 - a) * 40, width: w, height: h)))
            ctx.restoreGState()
        }
    }

    private static func drawRoute(_ route: RecapPlan.Route, t: Double, duration: Double, in ctx: CGContext) {
        let frame = CGSize(width: width, height: height)
        let zoom = 1.0 + 0.05 * CGFloat(ease(t / duration))
        ctx.saveGState()
        // Zoom around the centre: apply the same transform to the map and the route.
        ctx.translateBy(x: frame.width / 2, y: frame.height / 2)
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.translateBy(x: -frame.width / 2, y: -frame.height / 2)
        ctx.draw(route.base, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        let pts = route.points.map(flip)
        let progress = ease(min(1, max(0, (t - 0.4) / (duration - 1.4))))
        var lengths: [CGFloat] = [0]
        if pts.count > 1 {
            for i in 1..<pts.count { lengths.append(lengths[i - 1] + hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)) }
        }
        let totalLength = lengths.last ?? 0
        let target = totalLength * CGFloat(progress)
        var head = pts.first ?? .zero
        if pts.count > 1 {
            let path = CGMutablePath()
            path.move(to: pts[0])
            for i in 1..<pts.count {
                if lengths[i] <= target {
                    path.addLine(to: pts[i]); head = pts[i]
                } else {
                    let seg = lengths[i] - lengths[i - 1]
                    let f = seg > 0 ? (target - lengths[i - 1]) / seg : 0
                    head = CGPoint(x: pts[i - 1].x + (pts[i].x - pts[i - 1].x) * f, y: pts[i - 1].y + (pts[i].y - pts[i - 1].y) * f)
                    path.addLine(to: head)
                    break
                }
            }
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(path)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
            ctx.setLineWidth(22)
            ctx.strokePath()
            ctx.addPath(path)
            ctx.setStrokeColor(route.color)
            ctx.setLineWidth(11)
            ctx.strokePath()
        }
        for (i, p) in pts.enumerated() where lengths.indices.contains(i) && lengths[i] <= target + 0.5 {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: p.x - 17, y: p.y - 17, width: 34, height: 34))
            ctx.setFillColor(route.color)
            ctx.fillEllipse(in: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20))
        }
        if pts.count > 1 && progress < 1 {
            let pulse = 1 + 0.25 * CGFloat(sin(t * 8))
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.5))
            ctx.fillEllipse(in: CGRect(x: head.x - 26 * pulse, y: head.y - 26 * pulse, width: 52 * pulse, height: 52 * pulse))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: head.x - 14, y: head.y - 14, width: 28, height: 28))
        }
        for (i, label) in route.labels.enumerated() where i < lengths.count && lengths[i] <= target + 0.5 {
            let reachedAt = totalLength > 0 ? Double(lengths[i] / totalLength) : 0
            let appear = min(1, max(0, (progress - reachedAt) * 6 + (i == 0 ? 1 : 0)))
            let lw = CGFloat(label.image.width), lh = CGFloat(label.image.height)
            ctx.saveGState()
            ctx.setAlpha(CGFloat(appear))
            ctx.draw(label.image, in: flip(CGRect(x: min(max(label.point.x - lw / 2, 24), frame.width - lw - 24),
                                                  y: label.point.y - lh - 30, width: lw, height: lh)))
            ctx.restoreGState()
        }
        ctx.restoreGState()
        if let header = route.header {
            let hw = CGFloat(header.width), hh = CGFloat(header.height)
            ctx.draw(header, in: flip(CGRect(x: 0, y: 0, width: hw, height: hh)))
        }
    }

    /// Small, heavily blurred copy used behind landscape photos.
    static func blurredBackground(_ image: CGImage, context: CIContext) -> CGImage? {
        let target = CGSize(width: 270, height: 480)
        let ci = CIImage(cgImage: image)
        let scale = max(target.width / ci.extent.width, target.height / ci.extent.height)
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = scaled.clampedToExtent()
        blur.radius = 14
        guard let output = blur.outputImage?.cropped(to: scaled.extent) else { return nil }
        return context.createCGImage(output, from: output.extent)
    }
}

// MARK: - Planner (main actor): cards, captions and the map snapshot

enum RecapPlanner {
    nonisolated struct Options: Sendable {
        var showDates = true
        var includeHome = false
        var maxPhotos = 20
    }

    static func make(trip: Trip, options: Options) async -> RecapPlan? {
        let hue = trip.themeHue
        let stats = MemoryModelBridge.stats(trip, includeOrigin: options.includeHome)
        let photos = trip.photos.filter { !$0.isHidden }.sorted { ($0.takenAt ?? .distantFuture) < ($1.takenAt ?? .distantFuture) }
        let chosen = MemoryOrganizer.pick(photos, limit: options.maxPhotos) { $0.isFavorite }
        let coverPhoto = chosen.first(where: \.isFavorite) ?? chosen.first
        var cover: UIImage?
        if let coverPhoto { cover = await MemoryImageLoader.image(for: coverPhoto, pixel: 1400) }
        if cover == nil, let data = trip.coverImageData { cover = UIImage(data: data) }
        let dates = options.showDates ? RecapText.dateRange(trip) : nil
        guard let title = cgImage(RecapTitleCard(title: trip.title, dates: dates, stops: trip.liveStops.map(\.name), hue: hue, cover: cover)),
              let statsCard = cgImage(RecapStatsCard(title: trip.title, stats: stats, hue: hue)),
              let outro = cgImage(RecapOutroCard(hue: hue)) else { return nil }
        let cal = MemoryModelBridge.calendar(for: trip)
        let tripStart = trip.startDate.map { Calendar.current.dateComponents([.year, .month, .day], from: $0) }.flatMap(cal.date(from:))
        let slides: [RecapPlan.Slide] = chosen.enumerated().map { i, p in
            var line1: String?
            if let t = p.takenAt, let start = tripStart, let n = cal.dateComponents([.day], from: start, to: cal.startOfDay(for: t)).day,
               n >= 0, n < max(trip.days.count, 1) {
                line1 = String(localized: "Day \(n + 1)")
            }
            let place = p.placeName ?? trip.liveStops.first { $0.id == p.stopID }?.name
            let line = [line1, place].compactMap { $0 }.joined(separator: " · ")
            let date = options.showDates ? p.takenAt.map { $0.formatted(.dateTime.weekday(.wide).day().month(.wide)) } : nil
            let caption = cgImage(RecapCaption(line: line.isEmpty ? nil : line, caption: p.caption, date: date),
                                  size: CGSize(width: 360, height: 220))
            return RecapPlan.Slide(photoID: p.id, assetID: p.assetID, caption: caption, index: i)
        }
        let route = await routeFrame(trip: trip, includeHome: options.includeHome)
        return RecapPlan(title: title, route: route, slides: slides, stats: statsCard, outro: outro)
    }

    static func cgImage<V: View>(_ view: V, size: CGSize = CGSize(width: 360, height: 640)) -> CGImage? {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        renderer.scale = 3
        return renderer.cgImage
    }

    /// Map snapshot of the route (stops, optionally starting from home) with label pills for each stop.
    static func routeFrame(trip: Trip, includeHome: Bool) async -> RecapPlan.Route? {
        var named: [(String, CLLocationCoordinate2D)] = []
        if includeHome, let lat = trip.originLat, let lon = trip.originLon {
            named.append((trip.originName ?? String(localized: "Home town"), CLLocationCoordinate2D(latitude: lat, longitude: lon)))
        }
        for s in trip.liveStops { if let lat = s.lat, let lon = s.lon { named.append((s.name, CLLocationCoordinate2D(latitude: lat, longitude: lon))) } }
        guard !named.isEmpty else { return nil }
        let size = CGSize(width: 360, height: 640)
        var rect = named.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.1), size: MKMapSize(width: 1, height: 1))) }
        let minSpan = MKMapPointsPerMeterAtLatitude(named[0].1.latitude) * 25_000
        let w = max(rect.width, minSpan), h = max(rect.height, minSpan * 16 / 9)
        rect = MKMapRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
        rect = rect.insetBy(dx: -rect.width * 0.35, dy: -rect.height * 0.3)
        let options = MKMapSnapshotter.Options()
        options.mapRect = rect
        options.size = size
        options.traitCollection = UITraitCollection { traits in
            traits.displayScale = 3
            traits.userInterfaceStyle = .dark
        }
        options.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        options.pointOfInterestFilter = .excludingAll
        guard let snapshot = try? await MKMapSnapshotter(options: options).start(), let base = snapshot.image.cgImage else { return nil }
        let points = named.map { pair in
            let p = snapshot.point(for: pair.1)
            return CGPoint(x: p.x * 3, y: p.y * 3)
        }
        let labels: [RecapPlan.Label] = zip(named, points).compactMap { pair, point in
            cgImage(RecapMapLabel(text: pair.0), size: CGSize(width: 240, height: 44)).map { RecapPlan.Label(image: $0, point: point) }
        }
        let header = cgImage(RecapRouteHeader(title: trip.title, stops: named.count), size: CGSize(width: 360, height: 150))
        return RecapPlan.Route(base: base, header: header, points: points, labels: labels,
                               color: UIColor(Lune.tripColor(hue: trip.themeHue)).cgColor)
    }
}

enum RecapText {
    static func dateRange(_ trip: Trip) -> String? {
        guard let s = trip.startDate else { return nil }
        guard let e = trip.endDate, e > s, !Calendar.current.isDate(s, inSameDayAs: e) else { return s.formatted(date: .long, time: .omitted) }
        return (s..<e).formatted(.interval.day().month(.wide).year())
    }
}

// MARK: - Card views (rendered at 3× → 1080 px wide)

struct RecapTitleCard: View {
    let title: String
    let dates: String?
    let stops: [String]
    let hue: Double
    let cover: UIImage?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Lune.tripColor(hue: hue), Color(red: 0.10, green: 0.08, blue: 0.26)], startPoint: .top, endPoint: .bottom)
            if let cover {
                Image(uiImage: cover).resizable().scaledToFill().frame(width: 360, height: 640).clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.2), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("A TRIP TO REMEMBER").font(.system(size: 11, weight: .bold, design: .rounded)).tracking(2.5)
                    .foregroundStyle(.white.opacity(0.8))
                Text(title).font(.system(size: 38, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    .lineLimit(4).minimumScaleFactor(0.6)
                if let dates { Text(dates).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.9)) }
                if !stops.isEmpty {
                    Text(stops.prefix(6).joined(separator: " → ")).font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                }
            }
            .padding(28)
            .padding(.bottom, 40)
        }
        .frame(width: 360, height: 640)
    }
}

struct RecapStatsCard: View {
    let title: String
    let stats: MemoryTripStats
    let hue: Double

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.08, green: 0.07, blue: 0.20), Lune.tripColor(hue: hue).opacity(0.9)],
                           startPoint: .top, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 22) {
                Text("By the numbers").font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                Text(title).font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 22) {
                    GridRow {
                        stat("\(stats.days)", stats.days == 1 ? "day" : "days", "sun.max.fill")
                        stat("\(stats.cities)", stats.cities == 1 ? "city" : "cities", "building.2.fill")
                    }
                    GridRow {
                        stat(Int(stats.kmBetweenStops.rounded()).formatted(), "km travelled", "point.topleft.down.to.point.bottomright.curvepath.fill")
                        stat("\(stats.photos)", "photos", "camera.fill")
                    }
                    GridRow {
                        stat("\(stats.flights)", stats.flights == 1 ? "flight" : "flights", "airplane")
                        stat("\(stats.trains)", stats.trains == 1 ? "train" : "trains", "tram.fill")
                    }
                }
            }
            .padding(30)
        }
        .frame(width: 360, height: 640)
    }

    private func stat(_ value: String, _ label: LocalizedStringKey, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
            Text(value).font(.system(size: 40, weight: .heavy, design: .rounded)).foregroundStyle(.white).minimumScaleFactor(0.5).lineLimit(1)
            Text(label).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.75))
        }
        .frame(width: 136, alignment: .leading)
    }
}

struct RecapOutroCard: View {
    let hue: Double
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.13, green: 0.10, blue: 0.33), Color(red: 0.42, green: 0.36, blue: 0.91),
                                    Lune.tripColor(hue: hue)], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 14) {
                Image(systemName: "moon.stars.fill").font(.system(size: 54, weight: .semibold)).foregroundStyle(.white)
                Text("Until the next trip").font(.system(size: 26, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                Text("Made with TripLune").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.75))
            }
        }
        .frame(width: 360, height: 640)
    }
}

struct RecapCaption: View {
    let line: String?
    let caption: String?
    let date: String?
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                if let line { Text(line).font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(.white).lineLimit(2) }
                if let caption, !caption.isEmpty {
                    Text(caption).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.92)).lineLimit(3)
                }
                if let date { Text(date).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.7)) }
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 34)
        }
        .frame(width: 360, height: 220)
    }
}

struct RecapMapLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.black.opacity(0.65), in: .capsule)
            .overlay(Capsule().stroke(.white.opacity(0.3), lineWidth: 1))
            .frame(width: 240, height: 44)
            .background(Color.clear)
    }
}

struct RecapRouteHeader: View {
    let title: String
    let stops: Int
    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Text("THE ROUTE").font(.system(size: 11, weight: .bold, design: .rounded)).tracking(2.5).foregroundStyle(.white.opacity(0.8))
                Text(title).font(.system(size: 24, weight: .heavy, design: .rounded)).foregroundStyle(.white).lineLimit(2)
            }
            .padding(.horizontal, 26).padding(.top, 50)
        }
        .frame(width: 360, height: 150)
    }
}
