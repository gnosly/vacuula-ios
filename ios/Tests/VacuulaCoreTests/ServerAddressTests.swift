import Foundation
import Testing
@testable import VacuulaCore

struct ServerAddressTests {
    @Test func homeAndVpnPersistIndependently() throws {
        let suite = "VacuulaAddressTests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var addresses = SavedServerAddresses()
        addresses = addresses.setting(.home, text: "192.168.1.100")
        addresses.save(defaults: defaults)
        addresses = addresses.setting(.vpn, text: "10.8.0.5:8080")
        addresses.save(defaults: defaults)
        let reopened = try #require(UserDefaults(suiteName: suite))
        let loaded = SavedServerAddresses.load(defaults: reopened)
        #expect(loaded == SavedServerAddresses(home: "192.168.1.100", vpn: "10.8.0.5:8080"))
        #expect(try loaded.origin(.home).absoluteString == "http://192.168.1.100")
        #expect(try loaded.origin(.vpn).absoluteString == "http://10.8.0.5:8080")
    }

    @Test func oneAddressCanStayEmpty() throws {
        let addresses = SavedServerAddresses(home: "vacuula.local", vpn: "  ")
        #expect(try addresses.origin(.home).host == "vacuula.local")
        #expect(throws: (any Error).self) { try addresses.origin(.vpn) }
    }

    @Test func pastedWebURLNormalizesWithoutChangingTheOtherAddress() throws {
        let addresses = SavedServerAddresses(home: "", vpn: "https://10.8.0.5/web/map?x=1#top")
        #expect(try addresses.origin(.vpn).absoluteString == "https://10.8.0.5")
        #expect(throws: (any Error).self) { try addresses.origin(.home) }
    }

    @Test func missingStoreLoadsEmptyAddresses() throws {
        let suite = "VacuulaAddressTests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(SavedServerAddresses.load(defaults: defaults) == SavedServerAddresses())
    }
}
