import Flutter
import Foundation
import Testing
@testable import Runner

struct RunnerTests {
  @Test @MainActor
  func closingRecognitionChannelRepliesImmediatelyAndOnlyOnce() throws {
    let messenger = OfflineTestMessenger()
    let channel = OfflineStructureChannel(messenger: messenger)
    defer { channel.close() }
    let handler = try #require(messenger.handler)
    // StandardMethodCodec's string, map, and byte-list encodings.
    let request = Data([7, 9]) + Data("recognize".utf8)
      + Data([13, 2, 7, 2]) + Data("id".utf8) + Data([7, 5]) + Data("close".utf8)
      + Data([7, 5]) + Data("image".utf8) + Data([8, 1, 0])
    let cancelled = Data([1, 7, 9]) + Data("cancelled".utf8) + Data([0, 0])
    var replies: [Data?] = []
    handler(request) { replies.append($0) }
    #expect(replies.isEmpty)
    channel.close()
    #expect(replies == [cancelled])
    channel.close()
    #expect(replies == [cancelled])
    #expect(messenger.handler == nil)
    let unavailable = Data([1, 7, 11]) + Data("unavailable".utf8) + Data([0, 0])
    var lateReply: Data?
    handler(request) { lateReply = $0 }
    #expect(lateReply == unavailable)
  }

  @Test
  func recognizesBundledEthanolFixture() throws {
    let bundle = Bundle(for: AppDelegate.self)
    let model = try #require(OfflineStructureModel(bundle: bundle))
    #expect(bundle.url(forResource: "NOTICE", withExtension: "txt", subdirectory: "ocsr") != nil)
    let testBundle = Bundle(for: FixtureBundle.self)
    let file = try #require(testBundle.url(forResource: "labeled-ethanol", withExtension: "png"))
    let request = OfflineStructureRequest(id: "ethanol")
    let image = try Data(contentsOf: file)
    let smiles = try model.recognize(image, request: request)
    #expect(smiles == "[13CH3]CO")
    request.cancel()
    #expect(try model.recognize(image, request: OfflineStructureRequest(id: "repeat")) == smiles)
    model.clearSessions()
    #expect(try model.recognize(image, request: OfflineStructureRequest(id: "reloaded")) == smiles)
  }

  @Test
  func rejectsInvalidImagesAndStopsCancelledRequests() throws {
    let model = try #require(OfflineStructureModel(bundle: Bundle(for: AppDelegate.self)))
    let request = OfflineStructureRequest(id: "cancel")
    #expect(throws: OfflineStructureError.image) {
      try model.recognize(Data([0]), request: request)
    }
    request.cancel()
    #expect(throws: OfflineStructureError.cancelled) {
      try model.recognize(Data([0]), request: request)
    }
  }
}

private final class FixtureBundle: NSObject {}

private final class OfflineTestMessenger: NSObject, FlutterBinaryMessenger {
  var handler: FlutterBinaryMessageHandler?

  func send(onChannel channel: String, message: Data?) {}

  func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) {}

  func setMessageHandlerOnChannel(
    _ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler?
  ) -> FlutterBinaryMessengerConnection {
    self.handler = handler
    return 1
  }

  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {
    handler = nil
  }
}
