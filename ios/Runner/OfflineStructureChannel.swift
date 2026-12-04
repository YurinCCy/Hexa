import CoreGraphics
import Flutter
import Foundation
import ImageIO
import UIKit

final class OfflineStructureChannel {
  private let channel: FlutterMethodChannel
  private let model = OfflineStructureModel(bundle: .main)
  private let worker = DispatchQueue(label: "hexa.offline_structure", qos: .userInitiated)
  private var active: (request: OfflineStructureRequest, result: FlutterResult)?
  private var closed = false
  private var memoryWarning: NSObjectProtocol?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "hexa/offline_structure", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: OfflineStructureError.unavailable.rawValue, message: nil, details: nil))
        return
      }
      self.handle(call, result: result)
    }
    memoryWarning = NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.clearModel()
    }
  }

  func close() {
    guard !closed else { return }
    closed = true
    channel.setMethodCallHandler(nil)
    let pending = active
    active = nil
    pending?.request.cancel()
    pending?.result(flutterError(.cancelled))
    if let memoryWarning {
      NotificationCenter.default.removeObserver(memoryWarning)
      self.memoryWarning = nil
    }
    clearModel()
  }

  private func clearModel() {
    worker.async { [model] in model?.clearSessions() }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard !closed else {
      result(flutterError(.unavailable))
      return
    }
    let arguments = call.arguments as? [String: Any]
    let id = arguments?["id"] as? String
    switch call.method {
    case "available":
      result(model != nil)
    case "cancel":
      if let request = active?.request, request.id == id {
        request.cancel()
      }
      result(nil)
    case "recognize":
      guard let model else {
        result(flutterError(.unavailable))
        return
      }
      guard let id, let image = arguments?["image"] as? FlutterStandardTypedData,
        (1...OfflineStructureModel.maxImageBytes).contains(image.data.count)
      else {
        result(flutterError(.image))
        return
      }
      guard active == nil else {
        result(flutterError(.busy))
        return
      }
      let request = OfflineStructureRequest(id: id)
      active = (request, result)
      let data = image.data
      worker.async { [weak self] in
        let outcome = autoreleasepool {
          Result { try model.recognize(data, request: request) }
        }
        DispatchQueue.main.async { [weak self] in
          guard let self, let pending = self.active, pending.request === request else { return }
          self.active = nil
          if request.isCancelled {
            pending.result(self.flutterError(.cancelled))
          } else {
            switch outcome {
            case .success(let smiles):
              pending.result(smiles)
            case .failure(let error):
              pending.result(self.flutterError(error as? OfflineStructureError ?? .inference))
            }
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func flutterError(_ error: OfflineStructureError) -> FlutterError {
    FlutterError(code: error.rawValue, message: nil, details: nil)
  }
}

enum OfflineStructureError: String, Error {
  case busy, cancelled, image, incomplete, inference, unavailable, unsupported
}

final class OfflineStructureRequest: @unchecked Sendable {
  let id: String
  let inference = HexaOfflineInference()
  private let lock = NSLock()
  private var cancelled = false

  init(id: String) {
    self.id = id
  }

  var isCancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }

  func cancel() {
    lock.lock()
    cancelled = true
    lock.unlock()
    inference.cancel()
  }

  func check() throws {
    if isCancelled { throw OfflineStructureError.cancelled }
  }
}

struct OfflineStructureModel: @unchecked Sendable {
  static let maxImageBytes = 20 * 1024 * 1024
  private static let imageSide = 384
  private let encoder: URL
  private let decoder: URL
  private let tokens: [String]
  private let sessions = HexaOfflineSessions()

  init?(bundle: Bundle) {
    guard let encoder = bundle.url(forResource: "encoder", withExtension: "onnx", subdirectory: "ocsr"),
      let decoder = bundle.url(forResource: "decoder", withExtension: "onnx", subdirectory: "ocsr"),
      let tokenizer = bundle.url(forResource: "tokens", withExtension: "json", subdirectory: "ocsr"),
      let data = try? Data(contentsOf: tokenizer),
      let tokens = try? JSONDecoder().decode([String].self, from: data),
      tokens.count >= 4
    else { return nil }
    self.encoder = encoder
    self.decoder = decoder
    self.tokens = tokens
  }

  func clearSessions() {
    sessions.discard()
  }

  func recognize(_ image: Data, request: OfflineStructureRequest) throws -> String {
    try request.check()
    let pixels = try autoreleasepool { try Self.imageTensor(image) }
    try request.check()
    let candidate: String
    do {
      candidate = try request.inference.recognize(
        sessions: sessions, encoderPath: encoder.path, decoderPath: decoder.path,
        pixels: pixels, tokens: tokens
      )
    } catch let error as NSError {
      if error.domain == "hexa.offline_structure",
        let reason = error.userInfo["reason"] as? String,
        let failure = OfflineStructureError(rawValue: reason)
      {
        throw failure
      }
      throw OfflineStructureError.inference
    }
    try request.check()
    // Accept a plain SMILES, with an optional empty E-SMILES metadata suffix.
    let smiles = candidate.hasSuffix("<sep>") ? String(candidate.dropLast(5)) : candidate
    let allowed = #"\A[A-Za-z0-9@+\-\[\]()=#$%./\\:]{1,400}\z"#
    guard smiles.range(of: allowed, options: .regularExpression) != nil else {
      throw OfflineStructureError.unsupported
    }
    return smiles
  }

  private static func imageTensor(_ bytes: Data) throws -> NSMutableData {
    guard (1...maxImageBytes).contains(bytes.count),
      let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
      let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
      let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
      (12...4096).contains(width), (12...4096).contains(height),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
    else { throw OfflineStructureError.image }

    let side = imageSide
    let count = side * side
    var rgba = [UInt8](repeating: 0, count: count * 4)
    try rgba.withUnsafeMutableBytes { buffer in
      let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
      guard let context = CGContext(
        data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: side * 4, space: colorSpace, bitmapInfo: bitmapInfo
      ) else { throw OfflineStructureError.image }
      let rect = CGRect(x: 0, y: 0, width: side, height: side)
      context.setFillColor(CGColor(gray: 1, alpha: 1))
      context.fill(rect)
      context.interpolationQuality = .low
      context.draw(image, in: rect)
    }
    guard let normalized = NSMutableData(length: 3 * count * MemoryLayout<Float>.size) else {
      throw OfflineStructureError.inference
    }
    let values = normalized.mutableBytes.bindMemory(to: Float.self, capacity: count * 3)
    var minimum = 255
    var maximum = 0
    for index in 0..<count {
      let red = Int(rgba[index * 4])
      let green = Int(rgba[index * 4 + 1])
      let blue = Int(rgba[index * 4 + 2])
      let luminance = (red * 54 + green * 183 + blue * 19) / 256
      minimum = min(minimum, luminance)
      maximum = max(maximum, luminance)
      values[index] = (Float(red) / 255 - 0.485) / 0.229
      values[index + count] = (Float(green) / 255 - 0.456) / 0.224
      values[index + 2 * count] = (Float(blue) / 255 - 0.406) / 0.225
    }
    guard maximum - minimum >= 25 else { throw OfflineStructureError.image }
    return normalized
  }
}
