import Foundation
import Testing
@testable import Runner

struct RunnerTests {
  @Test
  func recognizesBundledEthanolFixture() throws {
    let bundle = Bundle(for: AppDelegate.self)
    let model = try #require(OfflineStructureModel(bundle: bundle))
    #expect(bundle.url(forResource: "NOTICE", withExtension: "txt", subdirectory: "ocsr") != nil)
    let testBundle = Bundle(for: FixtureBundle.self)
    let file = try #require(testBundle.url(forResource: "labeled-ethanol", withExtension: "png"))
    let request = OfflineStructureRequest(id: "ethanol")
    let smiles = try model.recognize(Data(contentsOf: file), request: request)
    #expect(smiles == "[13CH3]CO")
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
