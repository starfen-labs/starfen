import Foundation
import Testing
import StarfenDemo
import StarfenKit

@Suite struct PairingTests {
    let request: PairingRequest

    init() throws { request = try DemoWorld.load().pairing }

    private func step(_ status: String) -> PairingStep {
        let device: JSON = ["name": .string(request.name), "platform": .string(request.system), "from": .string(request.through)]
        return PairingStep(["id": .string(request.id), "status": .string(status), "check": .string(request.code), "device": device], for: .cantManage)
    }

    @Test func aDeviceThatSentTheCodeAsks() {
        var asked = request
        asked.would = DeviceScope.cantManage.would
        #expect(step("claimed") == .asks(asked))
        #expect(step("waiting") == .waits)
        #expect(step("approved") == .isLetIn)
    }

    /// Whoever waits for such a one would ask without end, since the server answers at once.
    @Test(arguments: ["expired", "denied", "", "something new"])
    func whatIsOverIsNotWaitedFor(status: String) {
        #expect(step(status) == .isOver)
    }
}
