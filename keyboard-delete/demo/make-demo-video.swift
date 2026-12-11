// make-demo-video.swift
//
// Composites a raw iPhone 17 Pro simulator recording of the keyboard-delete prototype
// into a square promo video: drawn iPhone frame, dark grey grid background, and a
// camera that zooms into the deletions and back out. No audio track.
//
// Usage:
//   swift demo/make-demo-video.swift <raw-recording.mp4> <output.mp4>
//
// The two scrub gestures are found automatically: while scrubbing, the keyboard's
// letter glyphs are hidden, so the script looks for the two stretches of footage
// where the top key row has no dark glyph pixels.

import AVFoundation
import CoreGraphics
import CoreImage
import Foundation

// MARK: - Settings

let outputSize = 1600
let fps: Int32 = 60

// Timeline (seconds of output). The first deletion plays fully zoomed out; the
// camera zooms in slowly between the two, and back out after the second.
let introHold = 2.0        // still, fully zoomed out, so the text and keyboard can be read first
let leadIn = 0.45          // press-and-hold before the scrub visibly starts
let settle = 0.35          // after release, while the caret fades back to black
let beforeZoomIn = 0.5     // pause after the first deletion before the camera moves
let zoomInDuration = 1.8
let afterZoomIn = 0.4      // settled, zoomed in, before the second press
let pauseAfter = 1.0       // pause after the second deletion, still zoomed in
let zoomOutDuration = 1.8
let outroHold = 1.0        // still, fully zoomed out, at the end

// Camera. Focus points are in screen points (402 × 874).
let restPhoneHeight: CGFloat = 1420          // phone body height in output px when zoomed out
// The second paragraph, framed low enough that the top of the phone stays in shot.
let secondFocus = CGPoint(x: 201, y: 190)
// Zoomed in, the recording is shown at exactly 1:1 (one source pixel per output
// pixel), so the close-up is as sharp as the simulator itself.

// Encoding: quality-targeted rather than an average bitrate, so the encoder spends
// whatever each frame needs. 1.0 is effectively lossless.
let encodeQuality: Double = 1.0

// iPhone 17 Pro geometry, in points.
let screenPoints = CGSize(width: 402, height: 874)
let screenCornerRadius: CGFloat = 58
let bezelWidth: CGFloat = 7.5
let bandWidth: CGFloat = 3
let canvasMargin: CGFloat = 10               // room around the phone for the side buttons

// MARK: - Input

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    print("usage: swift make-demo-video.swift <raw.mp4> <out.mp4>")
    exit(1)
}
let inputURL = URL(fileURLWithPath: arguments[1])
let outputURL = URL(fileURLWithPath: arguments[2])

let asset = AVURLAsset(url: inputURL)
guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
    print("no video track")
    exit(1)
}
let naturalSize = try await videoTrack.load(.naturalSize)
let pixelsPerPoint = naturalSize.width / screenPoints.width

func makeReader() throws -> (AVAssetReader, AVAssetReaderTrackOutput) {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
    ])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    reader.startReading()
    return (reader, output)
}

// MARK: - Pass 1: find the two scrubs

/// Fraction of dark pixels across the top key row. Glyphs are dark; while
/// scrubbing they are hidden, so this drops to ~0.
func glyphCoverage(_ buffer: CVPixelBuffer) -> Double {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return 1 }
    let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
    let pixels = base.assumingMemoryBound(to: UInt8.self)

    let rows = Int(622 * pixelsPerPoint)..<Int(646 * pixelsPerPoint)
    let columns = Int(16 * pixelsPerPoint)..<Int(386 * pixelsPerPoint)
    var dark = 0
    var total = 0
    for y in stride(from: rows.lowerBound, to: rows.upperBound, by: 2) {
        let row = pixels + (y * bytesPerRow)
        for x in stride(from: columns.lowerBound, to: columns.upperBound, by: 2) {
            let p = row + (x * 4)
            let luminance = (Int(p[0]) + Int(p[1]) + Int(p[2])) / 3
            if luminance < 90 { dark += 1 }
            total += 1
        }
    }
    return Double(dark) / Double(max(1, total))
}

var frameTimes: [Double] = []
var scrubbing: [Bool] = []
var appReadyTime: Double?
do {
    let (reader, output) = try makeReader()
    while let sample = output.copyNextSampleBuffer() {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let coverage = glyphCoverage(buffer)
        frameTimes.append(time)
        scrubbing.append(coverage < 0.004)
        // The keyboard's letters are visible (and the launch animation, which is
        // mostly dark, is over): from here on the footage is usable.
        if appReadyTime == nil, coverage > 0.004, coverage < 0.25 {
            appReadyTime = time
        }
    }
    guard reader.status == .completed else {
        print("reading failed: \(String(describing: reader.error))")
        exit(1)
    }
}

var scrubs: [(start: Double, end: Double)] = []
var openStart: Double?
for (index, isScrubbing) in scrubbing.enumerated() {
    if isScrubbing, openStart == nil {
        openStart = frameTimes[index]
    } else if !isScrubbing, let start = openStart {
        scrubs.append((start, frameTimes[index]))
        openStart = nil
    }
}
scrubs = scrubs.filter { $0.end - $0.start > 0.5 }
guard scrubs.count >= 2, let firstFrameTime = frameTimes.first, let lastFrameTime = frameTimes.last else {
    print("expected two scrubs, found \(scrubs.count)")
    exit(1)
}
let scrubA = scrubs[0]
let scrubB = scrubs[1]
print(String(format: "scrub 1: %.2f–%.2f s, scrub 2: %.2f–%.2f s (source %.2f–%.2f)",
             scrubA.start, scrubA.end, scrubB.start, scrubB.end, firstFrameTime, lastFrameTime))

// MARK: - Timeline

/// Output time → source time. Two continuous segments with a cut during the pause.
struct Segment {
    let outputStart: Double
    let duration: Double
    let sourceStart: Double
}

let segmentAPrefix = introHold + leadIn
let pauseBetween = beforeZoomIn + zoomInDuration + afterZoomIn
let segmentA = Segment(
    outputStart: 0,
    duration: segmentAPrefix + (scrubA.end - scrubA.start) + settle + pauseBetween,
    sourceStart: scrubA.start - segmentAPrefix
)
let segmentBTail = settle + pauseAfter + zoomOutDuration + outroHold
let segmentB = Segment(
    outputStart: segmentA.duration,
    duration: leadIn + (scrubB.end - scrubB.start) + segmentBTail,
    sourceStart: scrubB.start - leadIn
)
let totalDuration = segmentA.outputStart + segmentA.duration + segmentB.duration

if segmentA.sourceStart + segmentA.duration > segmentB.sourceStart {
    print("warning: not enough footage between the scrubs; the pause will overlap the second press")
}

// If the recording started too close to the first press, the intro holds the
// first settled frame of the app instead of showing the launch animation.
let earliestUsableTime = max(firstFrameTime, (appReadyTime ?? firstFrameTime) + 0.4)

func sourceTime(at t: Double) -> Double {
    let segment = t < segmentB.outputStart ? segmentA : segmentB
    let source = segment.sourceStart + (t - segment.outputStart)
    return min(max(source, earliestUsableTime), lastFrameTime)
}

// MARK: - Camera

struct Camera {
    var scale: CGFloat
    var focus: CGPoint // phone-canvas pixels, top-left origin
}

func smootherstep(_ x: Double) -> CGFloat {
    let t = min(max(x, 0), 1)
    return CGFloat(t * t * t * (t * (t * 6 - 15) + 10))
}

func blend(_ a: Camera, _ b: Camera, _ t: CGFloat) -> Camera {
    // Zoom interpolates in log space so it feels even; focus follows the same curve.
    let scale = exp(log(a.scale) + ((log(b.scale) - log(a.scale)) * t))
    let focus = CGPoint(x: a.focus.x + ((b.focus.x - a.focus.x) * t),
                        y: a.focus.y + ((b.focus.y - a.focus.y) * t))
    return Camera(scale: scale, focus: focus)
}

// MARK: - Phone canvas geometry (pixels, top-left origin)

let k = pixelsPerPoint
// Whole pixels, so the recording lands exactly on the pixel grid. A half-pixel
// offset here (10.5pt × 3 = 31.5px) blurs every frame of the screen.
let margin = (canvasMargin * k).rounded()
let border = ((bezelWidth + bandWidth) * k).rounded()
let bodyRect = CGRect(x: margin, y: margin,
                      width: (screenPoints.width * k) + (border * 2),
                      height: (screenPoints.height * k) + (border * 2))
let screenRect = bodyRect.insetBy(dx: border, dy: border)
let canvasSize = CGSize(width: bodyRect.maxX + margin, height: bodyRect.maxY + margin)

func canvasPoint(forScreenPoint p: CGPoint) -> CGPoint {
    CGPoint(x: screenRect.minX + (p.x * k), y: screenRect.minY + (p.y * k))
}

let restCamera = Camera(scale: restPhoneHeight / bodyRect.height,
                        focus: CGPoint(x: bodyRect.midX, y: bodyRect.midY))
let secondCamera = Camera(scale: 1, focus: canvasPoint(forScreenPoint: secondFocus))

let zoomInStart = segmentB.outputStart - afterZoomIn - zoomInDuration
let zoomOutStart = totalDuration - outroHold - zoomOutDuration

func camera(at t: Double) -> Camera {
    if t < zoomInStart { return restCamera }
    if t < zoomInStart + zoomInDuration {
        return blend(restCamera, secondCamera, smootherstep((t - zoomInStart) / zoomInDuration))
    }
    if t < zoomOutStart { return secondCamera }
    if t < zoomOutStart + zoomOutDuration {
        return blend(secondCamera, restCamera, smootherstep((t - zoomOutStart) / zoomOutDuration))
    }
    return restCamera
}

// MARK: - Static artwork (drawn once with Core Graphics)

let rgb = CGColorSpaceCreateDeviceRGB()

func drawImage(size: CGSize, _ draw: (CGContext) -> Void) -> CGImage {
    let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                            bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Flip so drawing code can use top-left coordinates like the rest of the script.
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)
    draw(context)
    return context.makeImage()!
}

func roundedPath(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func color(_ white: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [white, white, white * 1.02, alpha])!
}

/// Flat dark grey with an evenly coloured, subtle grid.
let background = drawImage(size: CGSize(width: outputSize, height: outputSize)) { context in
    let size = CGFloat(outputSize)
    context.setFillColor(color(0.075))
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))

    let spacing: CGFloat = 64
    let offset = (size.truncatingRemainder(dividingBy: spacing)) / 2
    context.setStrokeColor(color(1, 0.05))
    context.setLineWidth(1)
    var position = offset
    while position <= size {
        context.move(to: CGPoint(x: position + 0.5, y: 0))
        context.addLine(to: CGPoint(x: position + 0.5, y: size))
        context.move(to: CGPoint(x: 0, y: position + 0.5))
        context.addLine(to: CGPoint(x: size, y: position + 0.5))
        position += spacing
    }
    context.strokePath()
}

let bodyRadius = (screenCornerRadius + bezelWidth + bandWidth) * k

/// Side buttons, titanium band and black bezel. The screen is composited on top.
let phoneFrame = drawImage(size: canvasSize) { context in
    // Side buttons, drawn first so the body covers their inner edge.
    let buttonDepth = 3.2 * k
    let buttonColor = color(0.27)
    func button(left: Bool, top: CGFloat, length: CGFloat) {
        let x = left ? bodyRect.minX - buttonDepth + (1 * k) : bodyRect.maxX - (1 * k)
        let rect = CGRect(x: x, y: bodyRect.minY + (top * k), width: buttonDepth, height: length * k)
        context.addPath(roundedPath(rect, buttonDepth / 2))
        context.setFillColor(buttonColor)
        context.fillPath()
    }
    button(left: true, top: 178, length: 34)    // action button
    button(left: true, top: 246, length: 62)    // volume up
    button(left: true, top: 322, length: 62)    // volume down
    button(left: false, top: 268, length: 98)   // side button
    button(left: false, top: 548, length: 64)   // camera control

    // Titanium band.
    context.saveGState()
    context.addPath(roundedPath(bodyRect, bodyRadius))
    context.clip()
    let band = CGGradient(colorsSpace: rgb,
                          colors: [color(0.42), color(0.26), color(0.36), color(0.22), color(0.40)] as CFArray,
                          locations: [0, 0.25, 0.5, 0.75, 1])!
    context.drawLinearGradient(band, start: CGPoint(x: bodyRect.minX, y: bodyRect.minY),
                               end: CGPoint(x: bodyRect.maxX, y: bodyRect.maxY), options: [])
    context.restoreGState()

    // Fine highlight along the outer edge.
    context.addPath(roundedPath(bodyRect.insetBy(dx: 0.5 * k, dy: 0.5 * k), bodyRadius - (0.5 * k)))
    context.setStrokeColor(color(1, 0.18))
    context.setLineWidth(0.6 * k)
    context.strokePath()

    // Black bezel.
    let bezelRect = bodyRect.insetBy(dx: bandWidth * k, dy: bandWidth * k)
    context.addPath(roundedPath(bezelRect, bodyRadius - (bandWidth * k)))
    context.setFillColor(color(0.02))
    context.fillPath()
}

/// Dynamic Island, drawn over the screen.
let island = drawImage(size: canvasSize) { context in
    let size = CGSize(width: 126 * k, height: 37 * k)
    let rect = CGRect(x: screenRect.midX - (size.width / 2), y: screenRect.minY + (11 * k),
                      width: size.width, height: size.height)
    context.addPath(roundedPath(rect, size.height / 2))
    context.setFillColor(color(0))
    context.fillPath()
}

/// Rounds the screen recording's corners.
let screenMask = drawImage(size: screenRect.size) { context in
    context.setFillColor(color(0))
    context.fill(CGRect(origin: .zero, size: screenRect.size))
    context.addPath(roundedPath(CGRect(origin: .zero, size: screenRect.size), screenCornerRadius * k))
    context.setFillColor(color(1))
    context.fillPath()
}

// MARK: - Render

// No colour management: recording, artwork and output all stay in the same
// display-referred values, so nothing shifts.
let ciContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
let backgroundImage = CIImage(cgImage: background, options: [.colorSpace: NSNull()])
let frameImage = CIImage(cgImage: phoneFrame, options: [.colorSpace: NSNull()])
let islandImage = CIImage(cgImage: island, options: [.colorSpace: NSNull()])
let maskImage = CIImage(cgImage: screenMask, options: [.colorSpace: NSNull()])
let outputRect = CGRect(x: 0, y: 0, width: outputSize, height: outputSize)

// Core Image uses a bottom-left origin; the screen sits symmetrically in the canvas.
let screenOriginCI = CGPoint(x: screenRect.minX, y: canvasSize.height - screenRect.maxY)

func composite(screen buffer: CVPixelBuffer, camera: Camera) -> CIImage {
    let screen = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        .applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: maskImage
        ])
        .transformed(by: CGAffineTransform(translationX: screenOriginCI.x, y: screenOriginCI.y))

    let phone = islandImage
        .composited(over: screen)
        .composited(over: frameImage)
        .cropped(to: CGRect(origin: .zero, size: canvasSize))

    let center = CGFloat(outputSize) / 2
    var dx = center - (camera.scale * camera.focus.x)
    var dy = center - (camera.scale * (canvasSize.height - camera.focus.y))

    let placed: CIImage
    if abs(camera.scale - 1) < 0.0001 {
        // Fully zoomed in: whole-pixel offset, no resampling, so it's pixel-exact.
        dx = dx.rounded()
        dy = dy.rounded()
        placed = phone.transformed(by: CGAffineTransform(translationX: dx, y: dy))
    } else {
        // Lanczos for the scale (keeps text crisp while shrinking), then a sub-pixel
        // translation so the camera glides instead of stepping.
        placed = phone
            .applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: camera.scale,
                kCIInputAspectRatioKey: 1
            ])
            .transformed(by: CGAffineTransform(translationX: dx, y: dy))
    }
    return placed
        .composited(over: backgroundImage)
        .cropped(to: outputRect)
}

try? FileManager.default.removeItem(at: outputURL)
let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: outputSize,
    AVVideoHeightKey: outputSize,
    AVVideoCompressionPropertiesKey: [
        AVVideoQualityKey: encodeQuality,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        AVVideoExpectedSourceFrameRateKey: fps,
        AVVideoMaxKeyFrameIntervalKey: fps
    ],
    AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
    ]
])
writerInput.expectsMediaDataInRealTime = false
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: writerInput, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: outputSize,
    kCVPixelBufferHeightKey as String: outputSize,
    kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
])
writer.add(writerInput)
writer.startWriting()
writer.startSession(atSourceTime: .zero)

let (sourceReader, sourceOutput) = try makeReader()
func nextSourceFrame() -> (time: Double, buffer: CVPixelBuffer)? {
    while let sample = sourceOutput.copyNextSampleBuffer() {
        if let buffer = CMSampleBufferGetImageBuffer(sample) {
            return (CMSampleBufferGetPresentationTimeStamp(sample).seconds, buffer)
        }
    }
    return nil
}
var pending = nextSourceFrame()
var current: CVPixelBuffer? = pending?.buffer

let frameCount = Int((totalDuration * Double(fps)).rounded())
print(String(format: "rendering %d frames (%.2f s)…", frameCount, totalDuration))

for index in 0..<frameCount {
    let t = Double(index) / Double(fps)
    let source = sourceTime(at: t)
    // The source is variable frame rate: show the latest frame at or before `source`.
    while let next = pending, next.time <= source + 1e-6 {
        current = next.buffer
        pending = nextSourceFrame()
    }
    guard let screenBuffer = current, let pool = adaptor.pixelBufferPool else { break }

    var outputBuffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outputBuffer)
    guard let outputBuffer else { break }
    ciContext.render(composite(screen: screenBuffer, camera: camera(at: t)), to: outputBuffer,
                     bounds: outputRect, colorSpace: nil)

    while !writerInput.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
    adaptor.append(outputBuffer, withPresentationTime: CMTime(value: Int64(index), timescale: fps))
    if index % 120 == 0 { print("  \(index)/\(frameCount)") }
}

sourceReader.cancelReading()
writerInput.markAsFinished()
await writer.finishWriting()
if writer.status == .completed {
    print("wrote \(outputURL.path)")
} else {
    print("failed: \(String(describing: writer.error))")
    exit(1)
}
