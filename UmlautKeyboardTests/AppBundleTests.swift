import Foundation
import Testing
@testable import Umlaut
import UmlautLanguage

@MainActor
struct LanguageDataTests {
    @Test func packsShipWithTheApp() {
        #expect(LanguageData.pack(.german) != nil)
        #expect(LanguageData.pack(.english) != nil)
    }
}

@MainActor
struct LegalFilesTests {
    @Test func noticesShipWithTheApp() throws {
        let url = try #require(Bundle.main.url(forResource: "NOTICES", withExtension: nil))
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("UNICODE LICENSE V3"))
        #expect(text.contains("made available under the ODC Attribution License"))
    }

    /// App Store Connect refuses builds whose app or extension uses these without a reason.
    @Test func appAndExtensionDeclareWhatTheyUse() throws {
        let plugIns = try #require(Bundle.main.builtInPlugInsURL)
        for bundle in [Bundle.main.bundleURL, plugIns.appending(path: "UmlautKeyboard.appex")] {
            let data = try Data(contentsOf: bundle.appending(path: "PrivacyInfo.xcprivacy"))
            let manifest = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            #expect(manifest["NSPrivacyTracking"] as? Bool == false)
            let types = try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
            #expect(Set(types.compactMap { $0["NSPrivacyAccessedAPIType"] as? String })
                == ["NSPrivacyAccessedAPICategoryUserDefaults", "NSPrivacyAccessedAPICategoryFileTimestamp", "NSPrivacyAccessedAPICategorySystemBootTime"])
        }
    }
}
