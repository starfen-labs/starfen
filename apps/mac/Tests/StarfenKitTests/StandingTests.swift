import Testing
@testable import StarfenKit

@Suite("How a computer is reached") struct StandingTests {
    @Test("The address to copy is whole, and there is none while nothing gets through")
    func link() {
        #expect(Standing.address("mias-mac.example.ts.net").link == "https://mias-mac.example.ts.net")
        #expect(Standing.address("http://192.168.1.20:7827").link == "http://192.168.1.20:7827")
        #expect([Standing.off, .settingUp, .paused, .noNetwork, .trouble("Why")].allSatisfy { $0.link == nil })
    }
}
