import Testing
@testable import StarfenKit

@Test func theLocalAddressIsStarfensOwnPort() {
    #expect(StarfenKit.localAddress.hasSuffix(":7827"))
}
