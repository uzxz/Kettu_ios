import AVFoundation
import CoreMedia
import KettuKit
import VideoToolbox

/// Decodes one device's frames with VideoToolbox off the main thread and shows each at once in
/// its display layer. Everything but the layer belongs to the decoder's queue; results come back
/// on the main thread in the order the frames went in.
nonisolated final class DeviceDecoder: @unchecked Sendable {
  enum Outcome: Sendable {
    /// The frame is on screen, at this size in pixels.
    case shown(CGSize)
    case failed
  }

  let layer: AVSampleBufferDisplayLayer
  private let rendererBox: AnyObject?
  private let queue = DispatchQueue(label: "sh.kettu.device-decoder", qos: .userInteractive)
  /// 独立的低优录屏串行队列，避免视频编码写入阻塞实时解码与上屏渲染。
  private let recordQueue = DispatchQueue(label: "sh.kettu.device-recorder", qos: .utility)
  private var video: MobileDeviceVideoFormat?
  private var format: CMVideoFormatDescription?
  private var session: VTDecompressionSession?
  private var imageFormat: CMVideoFormatDescription?
  private var shownCount: Int64 = 0
  private var recorder: DeviceRecorder?

  @MainActor init() {
    layer = AVSampleBufferDisplayLayer()
    layer.videoGravity = .resizeAspect
    if #available(iOS 17.0, *) {
      rendererBox = layer.sampleBufferRenderer
    } else {
      rendererBox = nil
    }
  }

  deinit {
    if let session { VTDecompressionSessionInvalidate(session) }
  }

  /// Makes the decoder again from a description; nil when the record cannot be decoded here.
  func configure(record: Data, codec: MobileDeviceCodec?, done: @escaping @MainActor (CGSize?) -> Void) {
    queue.async { [self] in
      endSession()
      var size: CGSize?
      do {
        let video = try MobileDeviceVideoFormat(record: record, codec: codec)
        let format = try video.formatDescription()
        self.video = video
        self.format = format
        session = try makeSession(format)
        size = CMVideoFormatDescriptionGetPresentationDimensions(
          format, usePixelAspectRatio: true, useCleanAperture: true)
      } catch {
        video = nil
        format = nil
      }
      Self.onMain { [size] in done(size) }
    }
  }

  func decode(_ unit: Data, done: @escaping @MainActor (Outcome) -> Void) {
    queue.async { [self] in
      let outcome = decodeNow(unit)
      Self.onMain { done(outcome) }
    }
  }

  /// Records each frame shown from now on, until `stopRecording`.
  func startRecording() {
    recordQueue.async { [self] in recorder = DeviceRecorder() }
  }

  /// Ends the recording and gives its movie.
  func stopRecording(done: @escaping @MainActor (Result<URL, DeviceRecorder.Failure>) -> Void) {
    recordQueue.async { [self] in
      guard let recorder else { return Self.onMain { done(.failure(.noFrames)) } }
      self.recorder = nil
      recorder.finish { result in Self.onMain { done(result) } }
    }
  }

  /// Forgets the configuration, as when the stream stops; the last picture stays on screen.
  func reset() {
    queue.async { [self] in
      endSession()
      video = nil
      format = nil
    }
  }

  private static func onMain(_ work: @escaping @MainActor () -> Void) {
    DispatchQueue.main.async { MainActor.assumeIsolated { work() } }
  }

  private func makeSession(_ format: CMVideoFormatDescription) throws -> VTDecompressionSession {
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
    var session: VTDecompressionSession?
    let status = VTDecompressionSessionCreate(
      allocator: kCFAllocatorDefault, formatDescription: format, decoderSpecification: nil,
      imageBufferAttributes: attributes, outputCallback: nil, decompressionSessionOut: &session)
    guard status == noErr, let session else { throw MobileDeviceVideoFormat.Failure.rejected(status) }
    VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
    return session
  }

  private func endSession() {
    if let session { VTDecompressionSessionInvalidate(session) }
    session = nil
  }

  private final class Box: @unchecked Sendable {
    var image: CVImageBuffer?
  }

  private struct FrameBox: @unchecked Sendable {
    let image: CVImageBuffer
  }

  private func decodeNow(_ unit: Data) -> Outcome {
    guard let video, let format else { return .failed }
    // The system ends a session while the app is in the background; the next keyframe needs a new one.
    if session == nil { session = try? makeSession(format) }
    guard let session, let sample = try? video.sampleBuffer(unit, format: format) else { return .failed }
    let box = Box()
    let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) {
      status, _, image, _, _ in
      if status == noErr { box.image = image }
    }
    VTDecompressionSessionWaitForAsynchronousFrames(session)
    if status == kVTInvalidSessionErr { endSession() }
    guard status == noErr, let image = box.image else { return .failed }
    return show(image).map(Outcome.shown) ?? .failed
  }

  private func show(_ image: CVImageBuffer) -> CGSize? {
    if imageFormat.map({ !CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: image) }) ?? true {
      var made: CMVideoFormatDescription?
      CMVideoFormatDescriptionCreateForImageBuffer(
        allocator: kCFAllocatorDefault, imageBuffer: image, formatDescriptionOut: &made)
      imageFormat = made
    }
    guard let imageFormat else { return nil }
    shownCount += 1
    var timing = CMSampleTimingInfo(
      duration: .invalid, presentationTimeStamp: CMTime(value: shownCount, timescale: 60), decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard
      CMSampleBufferCreateReadyWithImageBuffer(
        allocator: kCFAllocatorDefault, imageBuffer: image, formatDescription: imageFormat, sampleTiming: &timing,
        sampleBufferOut: &sample) == noErr, let sample
    else { return nil }
    sample.sampleAttachments[0][.displayImmediately] = true
    // The renderer fails while the app is in the background, and takes frames again once flushed.
    if #available(iOS 17.0, *), let renderer = rendererBox as? AVSampleBufferVideoRenderer {
      if renderer.status == .failed { renderer.flush() }
      renderer.enqueue(sample)
    } else {
      if layer.status == .failed { layer.flush() }
      layer.enqueue(sample)
    }
    // 异步将帧交给低优录屏队列，不拖慢解码主链路。
    let frame = FrameBox(image: image)
    recordQueue.async { [self] in recorder?.append(frame.image) }
    return CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
  }
}
