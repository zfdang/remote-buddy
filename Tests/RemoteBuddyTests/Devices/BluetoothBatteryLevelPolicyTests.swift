import Foundation
import Testing
@testable import RemoteBuddy

@Suite("BLE battery level validation")
struct BluetoothBatteryLevelPolicyTests {
    @Test(arguments: [0, 1, 25, 50, 100])
    func acceptsSingleBytePercentages(value: UInt8) {
        #expect(BluetoothBatteryLevelPolicy.decodePercentage(Data([value])) == Int(value))
    }

    @Test(arguments: [101, 110, 111, 112, 255])
    func clampsSingleBytePercentagesAboveOneHundred(value: UInt8) {
        #expect(BluetoothBatteryLevelPolicy.decodePercentage(Data([value])) == 100)
    }

    @Test(arguments: [
        (-50, 0),
        (-1, 0),
        (0, 0),
        (50, 50),
        (100, 100),
        (101, 100),
        (111, 100)
    ])
    func clampsIntegerPercentagesIntoZeroToOneHundred(input: Int, expected: Int) {
        #expect(BluetoothBatteryLevelPolicy.clampPercentage(input) == expected)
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
