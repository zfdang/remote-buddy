import Foundation
import Testing
@testable import RemoteBuddy

@Suite("BLE battery level validation")
struct BluetoothBatteryLevelPolicyTests {
    @Test(arguments: [1, 25, 50, 100])
    func acceptsSingleBytePercentages(value: UInt8) {
        #expect(BluetoothBatteryLevelPolicy.decodePercentage(Data([value])) == Int(value))
    }

    @Test(arguments: [0, 101, 110, 111, 112, 255])
    func rejectsOutOfRangePercentages(value: UInt8) {
        #expect(BluetoothBatteryLevelPolicy.decodePercentage(Data([value])) == nil)
    }

    @Test(arguments: [
        Data(),
        Data([50, 0]),
        Data([110, 0x01])
    ])
    func rejectsNonStandardPayloadLengths(data: Data) {
        #expect(BluetoothBatteryLevelPolicy.decodePercentage(data) == nil)
    }

    @Test func diagnosticDescriptionRetainsRawByteAndLength() {
        #expect(BluetoothBatteryLevelPolicy.diagnosticDescription(Data([110])) == "raw=0x6E bytes=1")
        #expect(BluetoothBatteryLevelPolicy.diagnosticDescription(Data()) == "raw=none bytes=0")
        #expect(BluetoothBatteryLevelPolicy.diagnosticDescription(Data([110, 0])) == "raw=0x6E bytes=2")
    }
}
