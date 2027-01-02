import AVFoundation
import GoSkiKit
import MapKit
import UIKit

/// Draws a ride as a short portrait video.
enum ReplayRenderer {
    struct Failure: LocalizedError {
        var errorDescription: String? { "This ride couldn't be turned into a video." }
    }

    private static let size = CGSize(width: 720, height: 1280)
    private static let framesPerSecond = 30
    private static let endingFrames = 75

    static func render(_ ride: Ride, units: UnitSystem, showsMap: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let replay = Replay(ride, framesPerSecond: framesPerSecond) else { throw Failure() }
        let (background, project) = try await scene(ride.track, showsMap: showsMap)
        let points = ride.track.map { project($0.coordinate) }

        let url = FileManager.default.temporaryDirectory.appending(path: "PWC-Tracker-replay-\(UUID().uuidString.prefix(6)).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure() }
        writer.startSession(atSourceTime: .zero)

        // The ridden part is drawn once, a little more each frame.
        guard let trail = context(data: nil, bytesPerRow: 0, isOpaque: false) else { throw Failure() }
        trail.setLineWidth(8)
        trail.setLineCap(.round)
        let slowest = ride.track.map(\.speed).min() ?? 0
        let range = max(0.1, (ride.track.map(\.speed).max() ?? 0) - slowest)
        let colors = Style.speeds.map { UIColor($0).cgColor }
        var drawn = 0

        let total = replay.frameCount + endingFrames
        for number in 0..<total {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Failure() }
                try await Task.sleep(for: .milliseconds(4))
            }
            let frame = replay.frame(number)
            while drawn < frame.index {
                drawn += 1
                guard ride.track[drawn].segment == ride.track[drawn - 1].segment else { continue }
                let share = (ride.track[drawn].speed - slowest) / range
                trail.setStrokeColor(colors[min(colors.count - 1, Int(share * Double(colors.count)))])
                trail.move(to: points[drawn - 1])
                trail.addLine(to: points[drawn])
                trail.strokePath()
            }
            guard let pool = adaptor.pixelBufferPool else { throw Failure() }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw Failure() }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let canvas = context(data: CVPixelBufferGetBaseAddress(buffer), bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), isOpaque: true) {
                // Or the pictures from hundreds of frames pile up in memory until the end.
                autoreleasepool {
                    UIGraphicsPushContext(canvas)
                    background.draw(in: CGRect(origin: .zero, size: size))
                    if let image = trail.makeImage() { UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size)) }
                    draw(frame, at: project(frame.coordinate), ride: ride.summary, units: units, isEnding: number >= replay.frameCount)
                    UIGraphicsPopContext()
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(number), timescale: CMTimeScale(framesPerSecond))) else {
                throw writer.error ?? Failure()
            }
            if number % 10 == 0 { progress(Double(number) / Double(total)) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure() }
        return url
    }

    /// A bitmap with UIKit's top-left origin.
    private static func context(data: UnsafeMutableRawPointer?, bytesPerRow: Int, isOpaque: Bool) -> CGContext? {
        let alpha: CGImageAlphaInfo = isOpaque ? .noneSkipFirst : .premultipliedFirst
        let context = CGContext(data: data, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        context?.translateBy(x: 0, y: size.height)
        context?.scaleBy(x: 1, y: -1)
        return context
    }

    /// The still background, with the whole route faint on it, and where coordinates fall in the frame.
    private static func scene(_ track: [TrackPoint], showsMap: Bool) async throws -> (UIImage, (Coordinate) -> CGPoint) {
        let latitudes = track.map(\.coordinate.latitude)
        let longitudes = track.map(\.coordinate.longitude)
        let (south, north) = (latitudes.min()!, latitudes.max()!)
        let (west, east) = (longitudes.min()!, longitudes.max()!)
        let (middleLatitude, middleLongitude) = ((south + north) / 2, (west + east) / 2)

        var map: UIImage?
        let project: (Coordinate) -> CGPoint
        if showsMap {
            let options = MKMapSnapshotter.Options()
            options.size = size
            // Extra height keeps the route clear of the numbers above and below it.
            options.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: middleLatitude, longitude: middleLongitude),
                                                span: MKCoordinateSpan(latitudeDelta: max(0.002, (north - south) * 2.2), longitudeDelta: max(0.002, (east - west) * 1.3)))
            options.traitCollection = UITraitCollection {
                $0.userInterfaceStyle = .dark
                $0.displayScale = 1
            }
            let snapshot = try await MKMapSnapshotter(options: options).start()
            map = snapshot.image
            project = { snapshot.point(for: $0.location) }
        } else {
            let squeeze = cos(middleLatitude * .pi / 180)
            let scale = min(580 / max(1e-6, (east - west) * squeeze), 600 / max(1e-6, north - south))
            project = { place in
                let x: Double = (place.longitude - middleLongitude) * squeeze * scale
                let y: Double = (middleLatitude - place.latitude) * scale
                return CGPoint(x: size.width / 2 + x, y: size.height / 2 + y)
            }
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let canvas = renderer.cgContext
            if let map { map.draw(in: CGRect(origin: .zero, size: size)) }
            let strength: CGFloat = map == nil ? 1 : 0.9
            let shades = [UIColor(red: 0.01, green: 0.06, blue: 0.16, alpha: strength).cgColor,
                          UIColor(red: 0.01, green: 0.1, blue: 0.2, alpha: map == nil ? 1 : 0).cgColor,
                          UIColor(red: 0.01, green: 0.1, blue: 0.2, alpha: map == nil ? 1 : 0).cgColor,
                          UIColor(red: 0.01, green: 0.22, blue: 0.32, alpha: strength).cgColor]
            if let gradient = CGGradient(colorsSpace: nil, colors: shades as CFArray, locations: [0, 0.3, 0.7, 1]) {
                canvas.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            canvas.setStrokeColor(UIColor.white.withAlphaComponent(0.16).cgColor)
            canvas.setLineWidth(5)
            canvas.setLineJoin(.round)
            for (i, point) in track.enumerated() {
                let position = project(point.coordinate)
                if i == 0 || track[i - 1].segment != point.segment { canvas.move(to: position) } else { canvas.addLine(to: position) }
            }
            canvas.strokePath()
        }
        return (image, project)
    }

    private static func draw(_ frame: Replay.Frame, at position: CGPoint, ride: RideSummary, units: UnitSystem, isEnding: Bool) {
        let accent = UIColor(Style.accent)
        text("PWC TRACKER", size: 26, color: accent, x: 48, y: 48, alignment: .left)
        text(ride.start.formatted(date: .abbreviated, time: .omitted), size: 26, color: .white.withAlphaComponent(0.7), x: 672, y: 48, alignment: .right)

        if isEnding {
            text(units.speedText(ride.topSpeed), size: 96, weight: .black, color: .white, x: 360, y: 110, alignment: .center)
            text("max speed", size: 30, color: accent, x: 360, y: 222, alignment: .center)
        } else {
            text("\(Int(units.speed(frame.speed).rounded()))", size: 140, weight: .black, color: .white, x: 360, y: 84, alignment: .center)
            text(units.speedLabel, size: 34, color: accent, x: 360, y: 236, alignment: .center)
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: position.x - 13, y: position.y - 13, width: 26, height: 26)).fill()
            accent.setFill()
            UIBezierPath(ovalIn: CGRect(x: position.x - 8, y: position.y - 8, width: 16, height: 16)).fill()
            if let jump = frame.jump {
                text(String(format: "JUMP %.1fs", jump.airtime), size: 44, weight: .black, color: UIColor(Style.violet), x: 360, y: 985, alignment: .center)
            }
        }
        // Ends on the same totals as the ride's own page.
        let (distance, time, jumps) = isEnding ? (ride.distance, ride.activeDuration, ride.jumps.count) : (frame.distance, frame.elapsed, frame.jumpCount)
        let stats = [("Distance", units.distanceText(distance)), ("Time", Format.duration(time)), ("Jumps", "\(jumps)")]
        for (i, stat) in stats.enumerated() {
            let x = 130 + CGFloat(i) * 230
            text(stat.1, size: 38, weight: .bold, color: .white, x: x, y: 1100, alignment: .center)
            text(stat.0, size: 24, color: .white.withAlphaComponent(0.7), x: x, y: 1150, alignment: .center)
        }
    }

    private static func text(_ string: String, size: CGFloat, weight: UIFont.Weight = .semibold, color: UIColor, x: CGFloat, y: CGFloat, alignment: NSTextAlignment) {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
        let line = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        let width = line.size().width
        let left = alignment == .left ? x : alignment == .right ? x - width : x - width / 2
        line.draw(at: CGPoint(x: left, y: y))
    }
}
