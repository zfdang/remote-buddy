// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreBluetooth
import Foundation
import IOKit.hid

private final class NewRemoteProbeHIDContext {
    weak var controller: NewRemoteProbeController?
    init(_ controller: NewRemoteProbeController) {
        self.controller = controller
    }
}

private func probeHIDInputReportCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex
) {
    nonisolated(unsafe) let context = context
    let data = reportLength > 0 ? Data(bytes: report, count: reportLength) : Data()
    MainActor.assumeIsolated {
        guard result == kIOReturnSuccess, let context else { return }
        let holder = Unmanaged<NewRemoteProbeHIDContext>.fromOpaque(context).takeUnretainedValue()
        holder.controller?.handleHIDInputReport(reportID: Int(reportID), data: data)
    }
}

private func probeHIDInputValueCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    value: IOHIDValue
) {
    nonisolated(unsafe) let context = context
    let element = IOHIDValueGetElement(value)
    let reportID = Int(IOHIDElementGetReportID(element))
    let usagePage = Int(IOHIDElementGetUsagePage(element))
    let usage = Int(IOHIDElementGetUsage(element))
    let intValue = IOHIDValueGetIntegerValue(value)
    MainActor.assumeIsolated {
        guard result == kIOReturnSuccess, let context else { return }
        let holder = Unmanaged<NewRemoteProbeHIDContext>.fromOpaque(context).takeUnretainedValue()
        holder.controller?.handleHIDInputValue(
            reportID: reportID,
            usagePage: usagePage,
            usage: usage,
            integerValue: intValue
        )
    }
}

@MainActor
final class NewRemoteProbeController: NSObject, ObservableObject {
    @Published var step: NewRemoteProbeStep = .selectDevice
    @Published var userModelLabel: String = ""
    @Published var userNotes: String = ""

    @Published private(set) var bluetoothAuthorization: CBManagerAuthorization = CBManager.authorization
    @Published private(set) var bluetoothState: CBManagerState = .unknown
    @Published private(set) var inputMonitoringGranted: Bool = HIDRemoteMonitor.isInputMonitoringGranted

    @Published private(set) var bleCandidates: [NewRemoteProbeBLECandidate] = []
    @Published private(set) var hidCandidates: [NewRemoteProbeHIDCandidate] = []
    @Published var selectedBLEID: UUID? {
        didSet {
            if let selectedBLEID,
               let ble = bleCandidates.first(where: { $0.id == selectedBLEID }),
               selectedHIDID == nil,
               let match = NewRemoteProbeCandidateMatcher.bestHIDMatch(for: ble, among: hidCandidates) {
                selectedHIDID = match.id
            }
        }
    }
    @Published var selectedHIDID: String?

    @Published private(set) var isProbingBluetooth = false
    @Published private(set) var bleProbeCompleted = false
    @Published private(set) var bleProbeError: String?
    @Published private(set) var bleMetadata = NewRemoteProbeDeviceMetadata()
    @Published private(set) var gattServices: [NewRemoteProbeGATTService] = []
    @Published private(set) var atvvSummary = NewRemoteProbeATVVSummary()

    @Published private(set) var isCapturingHID = false
    @Published private(set) var hidCaptureError: String?
    @Published var activeButtonSlot: NewRemoteProbeButtonSlot = .ok
    @Published private(set) var buttonRecords: [NewRemoteProbeButtonRecord] = NewRemoteProbeButtonSlot.allCases.map {
        NewRemoteProbeButtonRecord(slot: $0, status: .pending, events: [])
    }

    @Published private(set) var isCapturingVoice = false
    @Published private(set) var voiceControlEvents: [NewRemoteProbeVoicePacketEvent] = []
    @Published private(set) var voiceHIDEvents: [NewRemoteProbeHIDEventSample] = []
    @Published private(set) var audioStreamStats = NewRemoteProbeAudioStreamStats()

    @Published private(set) var probeLogLines: [String] = []
    @Published private(set) var renderedReportText: String = ""

    private var centralManager: CBCentralManager?
    private var peripheralsByID: [UUID: CBPeripheral] = [:]
    private var connectedPeripheral: CBPeripheral?
    private var atvvTransmitCharacteristic: CBCharacteristic?
    private var atvvAudioCharacteristic: CBCharacteristic?
    private var atvvControlCharacteristic: CBCharacteristic?
    private var parsedATVVCapabilities: ATVVCapabilities?
    private var pendingServiceDiscoveries = 0
    private var pendingCharacteristicReads = 0
    private var bleProbeTimeoutTask: Task<Void, Never>?
    private var voiceCaptureStartUptime: TimeInterval = 0
    private var buttonCaptureStartUptime: TimeInterval = 0
    private var sessionStartUptime: TimeInterval = ProcessInfo.processInfo.systemUptime

    private var hidManager: IOHIDManager?
    private var hidContext: NewRemoteProbeHIDContext?
    private var hidOpaqueContext: Unmanaged<NewRemoteProbeHIDContext>?

    private static let discoveryServiceUUIDs: [CBUUID] = [
        CBUUID(string: ATVVProtocol.serviceUUID),
        CBUUID(string: "1812"), // HID over GATT
        CBUUID(string: "180A"), // Device Information
        CBUUID(string: "180F"), // Battery
    ]

    private static let readableDISCharacteristicUUIDs: Set<String> = [
        "2A29", "2A24", "2A26", "2A27", "2A28", "2A50", "2A19",
    ]

    var selectedBLECandidate: NewRemoteProbeBLECandidate? {
        guard let selectedBLEID else { return nil }
        return bleCandidates.first { $0.id == selectedBLEID }
    }

    var selectedHIDCandidate: NewRemoteProbeHIDCandidate? {
        guard let selectedHIDID else { return nil }
        return hidCandidates.first { $0.id == selectedHIDID }
    }

    var canProceedFromDeviceSelection: Bool {
        selectedBLECandidate != nil || selectedHIDCandidate != nil
    }

    func startSession() {
        sessionStartUptime = ProcessInfo.processInfo.systemUptime
        refreshPermissionsAndCandidates()
        if centralManager == nil, CBManager.authorization == .allowedAlways {
            centralManager = CBCentralManager(
                delegate: self,
                queue: nil,
                options: [CBCentralManagerOptionShowPowerAlertKey: false]
            )
        }
    }

    func stopAll() {
        bleProbeTimeoutTask?.cancel()
        bleProbeTimeoutTask = nil
        stopVoiceCapture()
        stopHIDCapture()
        if let peripheral = connectedPeripheral {
            centralManager?.cancelPeripheralConnection(peripheral)
            connectedPeripheral = nil
        }
        isProbingBluetooth = false
    }

    isolated deinit {
        stopAll()
    }

    func refreshPermissionsAndCandidates() {
        bluetoothAuthorization = CBManager.authorization
        inputMonitoringGranted = HIDRemoteMonitor.isInputMonitoringGranted
        refreshHIDCandidates()
        refreshBLECandidates()
    }

    func refreshHIDCandidates() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, nil)
        let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let pairedNames = RemoteDeviceNameReader.readHIDNames()
        var byID: [String: NewRemoteProbeHIDCandidate] = [:]

        for device in devices {
            guard let transport = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String,
                  transport.lowercased().contains("bluetooth"),
                  let identity = RemoteHIDIdentity.read(from: device)
            else { continue }

            let page = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsagePageKey as CFString) as? NSNumber)?.intValue
            let usage = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue
            let fingerprint = HIDRemoteMonitor.fingerprint(for: device)
            let product = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = (fingerprint.flatMap { pairedNames[$0]?.name } ?? product)
                .flatMap { $0.isEmpty ? nil : $0 } ?? String(format: "HID %04X:%04X", identity.vendorID, identity.productID)
            let version = RemoteHIDIdentity.readVersionNumber(from: device)
            let maxInput = (IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? NSNumber)?.intValue
            let descriptorData = IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data
            let descriptorHex = descriptorData.flatMap { $0.isEmpty ? nil : $0.map { String(format: "%02X", $0) }.joined() }
            let key = "\(fingerprint ?? resolvedName)-\(identity.vendorID)-\(identity.productID)"

            // Prefer the Consumer Control (0x0C) or Keyboard (0x01/0x06) interface with a descriptor.
            if let existing = byID[key] {
                let existingHasDescriptor = existing.reportDescriptorHex != nil
                let candidateHasDescriptor = descriptorHex != nil
                if existingHasDescriptor && !candidateHasDescriptor { continue }
                if existing.primaryUsagePage == 0x0C && page != 0x0C { continue }
            }

            byID[key] = NewRemoteProbeHIDCandidate(
                id: key,
                name: resolvedName,
                identity: identity,
                versionNumber: version,
                primaryUsagePage: page,
                primaryUsage: usage,
                maxInputReportSize: maxInput,
                reportDescriptorHex: descriptorHex,
                transport: transport
            )
        }

        hidCandidates = byID.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        if let selectedHIDID, !hidCandidates.contains(where: { $0.id == selectedHIDID }) {
            self.selectedHIDID = nil
        }
        if selectedHIDID == nil, hidCandidates.count == 1 {
            selectedHIDID = hidCandidates.first?.id
        }
    }

    func refreshBLECandidates() {
        guard let central = centralManager, central.state == .poweredOn else {
            bleCandidates = []
            return
        }
        var matchedServicesByID: [UUID: Set<String>] = [:]
        var discoveredPeripherals: [UUID: CBPeripheral] = [:]

        for serviceUUID in Self.discoveryServiceUUIDs {
            let peripherals = central.retrieveConnectedPeripherals(withServices: [serviceUUID])
            for peripheral in peripherals {
                discoveredPeripherals[peripheral.identifier] = peripheral
                matchedServicesByID[peripheral.identifier, default: []].insert(serviceUUID.uuidString)
            }
        }

        peripheralsByID = discoveredPeripherals
        bleCandidates = discoveredPeripherals.values.map { peripheral in
            let name = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (name?.isEmpty == false ? name! : "Unnamed BLE (\(peripheral.identifier.uuidString.prefix(8)))")
            let services = Array(matchedServicesByID[peripheral.identifier] ?? []).sorted()
            return NewRemoteProbeBLECandidate(
                id: peripheral.identifier,
                name: displayName,
                matchedServiceUUIDs: services
            )
        }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        if let selectedBLEID, !bleCandidates.contains(where: { $0.id == selectedBLEID }) {
            self.selectedBLEID = nil
        }
        if selectedBLEID == nil, bleCandidates.count == 1 {
            selectedBLEID = bleCandidates.first?.id
        }
    }

    // MARK: - Step Navigation

    func advanceFromDeviceSelection() {
        step = .probeBluetooth
        startBluetoothProbe()
    }

    func advanceToButtonCapture() {
        bleProbeTimeoutTask?.cancel()
        bleProbeTimeoutTask = nil
        isProbingBluetooth = false
        step = .captureButtons
        startHIDCapture()
    }

    func advanceToVoiceCapture() {
        step = .captureVoice
        if selectedHIDCandidate != nil, !isCapturingHID {
            startHIDCapture()
        }
    }

    func advanceToReviewAndExport() {
        stopVoiceCapture()
        stopHIDCapture()
        rebuildRenderedReport()
        step = .reviewAndExport
    }

    // MARK: - Step 2: BLE / GATT / ATVV Probe

    func startBluetoothProbe() {
        bleProbeTimeoutTask?.cancel()
        bleProbeError = nil
        bleProbeCompleted = false
        bleMetadata = NewRemoteProbeDeviceMetadata()
        gattServices = []
        atvvSummary = NewRemoteProbeATVVSummary()
        atvvTransmitCharacteristic = nil
        atvvAudioCharacteristic = nil
        atvvControlCharacteristic = nil
        parsedATVVCapabilities = nil
        pendingServiceDiscoveries = 0
        pendingCharacteristicReads = 0

        guard let selectedBLEID, let peripheral = peripheralsByID[selectedBLEID], let central = centralManager else {
            log("BLE probe skipped: no BLE peripheral selected")
            bleProbeCompleted = true
            return
        }

        bleMetadata.bleName = peripheral.name ?? selectedBLECandidate?.name
        isProbingBluetooth = true
        connectedPeripheral = peripheral
        peripheral.delegate = self
        log("BLE connecting peripheral=\(bleMetadata.bleName ?? "unknown")")
        central.connect(peripheral, options: nil)

        bleProbeTimeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(12))
            } catch {
                return
            }
            guard let self, self.isProbingBluetooth else { return }
            self.isProbingBluetooth = false
            self.bleProbeCompleted = true
            if self.atvvSummary.serviceDetected && self.atvvSummary.getCapsResponseHex == nil {
                self.atvvSummary.errorDescription = "get_caps_timeout"
            }
            self.log("BLE probe finished via timeout")
        }
    }

    // MARK: - Step 3: Non-Exclusive HID Capture

    func startHIDCapture() {
        stopHIDCapture()
        hidCaptureError = nil

        guard let hidCandidate = selectedHIDCandidate else {
            hidCaptureError = "no_hid_device_selected"
            log("HID capture skipped: no HID candidate selected")
            return
        }

        guard HIDRemoteMonitor.isInputMonitoringGranted else {
            hidCaptureError = "input_monitoring_not_granted"
            log("HID capture blocked: input monitoring permission not granted")
            return
        }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let holder = NewRemoteProbeHIDContext(self)
        hidContext = holder
        let unmanaged = Unmanaged.passRetained(holder)
        hidOpaqueContext = unmanaged
        let context = unmanaged.toOpaque()

        IOHIDManagerSetDeviceMatching(manager, hidCandidate.identity.matchingDictionary as CFDictionary)
        IOHIDManagerRegisterInputReportCallback(manager, probeHIDInputReportCallback, context)
        IOHIDManagerRegisterInputValueCallback(manager, probeHIDInputValueCallback, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        let openResult = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openResult == kIOReturnSuccess else {
            IOHIDManagerRegisterInputReportCallback(manager, nil, nil)
            IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            unmanaged.release()
            hidOpaqueContext = nil
            hidContext = nil
            hidCaptureError = "iohid_open_failed_\(openResult)"
            log("HID capture open failed result=\(openResult)")
            return
        }

        hidManager = manager
        isCapturingHID = true
        buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
        log("HID capture started vid_pid=\(hidCandidate.vidPidLabel) exclusive=false")
    }

    func stopHIDCapture() {
        if let manager = hidManager {
            IOHIDManagerRegisterInputReportCallback(manager, nil, nil)
            IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            hidManager = nil
        }
        hidContext?.controller = nil
        hidContext = nil
        if let opaque = hidOpaqueContext {
            opaque.release()
            hidOpaqueContext = nil
        }
        isCapturingHID = false
    }

    func selectButtonSlot(_ slot: NewRemoteProbeButtonSlot) {
        activeButtonSlot = slot
        buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
    }

    func markActiveButtonNoIOHIDEvent() {
        guard let index = buttonRecords.firstIndex(where: { $0.slot == activeButtonSlot }) else { return }
        buttonRecords[index].status = .noIOHIDEvent
        log("BUTTON slot=\(activeButtonSlot.rawValue) marked=no_iohid_event")
        advanceToNextPendingButtonSlot()
    }

    func skipActiveButtonSlot() {
        guard let index = buttonRecords.firstIndex(where: { $0.slot == activeButtonSlot }) else { return }
        if buttonRecords[index].status == .pending {
            buttonRecords[index].status = .skipped
        }
        advanceToNextPendingButtonSlot()
    }

    func clearActiveButtonSlot() {
        guard let index = buttonRecords.firstIndex(where: { $0.slot == activeButtonSlot }) else { return }
        buttonRecords[index].status = .pending
        buttonRecords[index].events.removeAll()
        buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
    }

    private func advanceToNextPendingButtonSlot() {
        let slots = NewRemoteProbeButtonSlot.allCases
        if let currentIdx = slots.firstIndex(of: activeButtonSlot) {
            for offset in 1..<slots.count {
                let nextSlot = slots[(currentIdx + offset) % slots.count]
                if buttonRecords.first(where: { $0.slot == nextSlot })?.status == .pending {
                    selectButtonSlot(nextSlot)
                    return
                }
            }
        }
    }

    func handleHIDInputReport(reportID: Int, data: Data) {
        let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
        if step == .captureVoice, isCapturingVoice {
            let elapsed = elapsedMs(since: voiceCaptureStartUptime)
            if voiceHIDEvents.count < 40 {
                voiceHIDEvents.append(NewRemoteProbeHIDEventSample(
                    elapsedMilliseconds: elapsed,
                    kind: "report",
                    reportID: reportID,
                    byteCount: data.count,
                    rawHex: hex,
                    usagePage: nil,
                    usage: nil,
                    integerValue: nil
                ))
            }
            return
        }

        guard step == .captureButtons,
              let index = buttonRecords.firstIndex(where: { $0.slot == activeButtonSlot })
        else { return }

        let elapsed = elapsedMs(since: buttonCaptureStartUptime)
        if buttonRecords[index].events.count < 20 {
            buttonRecords[index].events.append(NewRemoteProbeHIDEventSample(
                elapsedMilliseconds: elapsed,
                kind: "report",
                reportID: reportID,
                byteCount: data.count,
                rawHex: hex,
                usagePage: nil,
                usage: nil,
                integerValue: nil
            ))
            buttonRecords[index].status = .captured
        }
    }

    func handleHIDInputValue(reportID: Int, usagePage: Int, usage: Int, integerValue: Int) {
        if step == .captureVoice, isCapturingVoice {
            let elapsed = elapsedMs(since: voiceCaptureStartUptime)
            if voiceHIDEvents.count < 40 {
                voiceHIDEvents.append(NewRemoteProbeHIDEventSample(
                    elapsedMilliseconds: elapsed,
                    kind: "value",
                    reportID: reportID,
                    byteCount: nil,
                    rawHex: nil,
                    usagePage: usagePage,
                    usage: usage,
                    integerValue: integerValue
                ))
            }
            return
        }

        guard step == .captureButtons,
              let index = buttonRecords.firstIndex(where: { $0.slot == activeButtonSlot })
        else { return }

        let elapsed = elapsedMs(since: buttonCaptureStartUptime)
        if buttonRecords[index].events.count < 20 {
            buttonRecords[index].events.append(NewRemoteProbeHIDEventSample(
                elapsedMilliseconds: elapsed,
                kind: "value",
                reportID: reportID,
                byteCount: nil,
                rawHex: nil,
                usagePage: usagePage,
                usage: usage,
                integerValue: integerValue
            ))
            buttonRecords[index].status = .captured
        }
    }

    // MARK: - Step 4: Voice Protocol Trace

    func startVoiceCapture() {
        voiceControlEvents.removeAll()
        voiceHIDEvents.removeAll()
        audioStreamStats = NewRemoteProbeAudioStreamStats()
        voiceCaptureStartUptime = ProcessInfo.processInfo.systemUptime
        isCapturingVoice = true
        log("VOICE trace started")

        guard let peripheral = connectedPeripheral, peripheral.state == .connected else {
            log("VOICE trace running without active BLE connection")
            return
        }

        if let audio = atvvAudioCharacteristic {
            peripheral.setNotifyValue(true, for: audio)
        }
        if let control = atvvControlCharacteristic {
            peripheral.setNotifyValue(true, for: control)
        }

        // If no standard ATVV service was detected, subscribe to non-standard notifiable characteristics
        // so proprietary voice services become visible when the user presses the voice button.
        if !atvvSummary.serviceDetected, let services = peripheral.services {
            let standardSkip: Set<String> = ["1800", "1801", "180A", "180F", "1812"]
            for service in services where !standardSkip.contains(service.uuid.uuidString.uppercased()) {
                for characteristic in service.characteristics ?? [] {
                    if characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate) {
                        peripheral.setNotifyValue(true, for: characteristic)
                    }
                }
            }
        }
    }

    func stopVoiceCapture() {
        guard isCapturingVoice else { return }
        isCapturingVoice = false
        if let peripheral = connectedPeripheral, peripheral.state == .connected,
           let tx = atvvTransmitCharacteristic, let caps = parsedATVVCapabilities {
            let closeCmd = ATVVProtocol.microphoneClose(version: caps.version, sessionID: 0)
            let writeType: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            peripheral.writeValue(closeCmd, for: tx, type: writeType)
            recordVoiceControlPacket(direction: "tx", uuid: tx.uuid.uuidString, data: closeCmd)
        }
        log("VOICE trace stopped audio_packets=\(audioStreamStats.packetCount) control_events=\(voiceControlEvents.count)")
    }

    // MARK: - Step 5: Report Generation

    func buildReport() -> NewRemoteProbeReport {
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "BuddyReleaseVersion") as? String) ??
            (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ??
            "unknown"
        let appBuild = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "unknown"
        return NewRemoteProbeReport(
            generatedAt: Date(),
            appVersion: appVersion,
            appBuild: appBuild,
            macOSVersion: FirstUseDiagnosticSnapshot.systemVersion,
            macOSBuild: FirstUseDiagnosticSnapshot.systemBuild,
            architecture: FirstUseDiagnosticSnapshot.architecture,
            userModelLabel: userModelLabel,
            userNotes: userNotes,
            bleMetadata: bleMetadata,
            gattServices: gattServices,
            atvv: atvvSummary,
            hidCandidate: selectedHIDCandidate,
            buttonRecords: buttonRecords,
            voiceControlEvents: voiceControlEvents,
            voiceHIDEvents: voiceHIDEvents,
            audioStreamStats: audioStreamStats,
            probeLogLines: probeLogLines
        )
    }

    func rebuildRenderedReport() {
        renderedReportText = buildReport().renderedLogText()
    }

    // MARK: - Helpers

    private func recordVoiceControlPacket(direction: String, uuid: String, data: Data) {
        guard voiceControlEvents.count < 80 else { return }
        let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
        voiceControlEvents.append(NewRemoteProbeVoicePacketEvent(
            elapsedMilliseconds: elapsedMs(since: voiceCaptureStartUptime),
            direction: direction,
            characteristicUUID: uuid,
            byteCount: data.count,
            payloadHex: hex
        ))
    }

    private func elapsedMs(since startUptime: TimeInterval) -> Int {
        max(0, Int(((ProcessInfo.processInfo.systemUptime - startUptime) * 1_000).rounded()))
    }

    private func log(_ message: String) {
        let ms = elapsedMs(since: sessionStartUptime)
        probeLogLines.append("+\(ms)ms \(message)")
    }

    private func finishBLEProbeIfReady() {
        guard isProbingBluetooth, pendingServiceDiscoveries == 0, pendingCharacteristicReads == 0 else { return }
        if atvvSummary.serviceDetected && atvvSummary.getCapsResponseHex == nil {
            // Wait briefly for GET_CAPS response before marking complete (handled by timeout or arrival).
            return
        }
        bleProbeTimeoutTask?.cancel()
        bleProbeTimeoutTask = nil
        isProbingBluetooth = false
        bleProbeCompleted = true
        log("BLE probe completed services=\(gattServices.count)")
    }

    private static func propertyNames(for properties: CBCharacteristicProperties) -> [String] {
        var names: [String] = []
        if properties.contains(.read) { names.append("read") }
        if properties.contains(.write) { names.append("write") }
        if properties.contains(.writeWithoutResponse) { names.append("writeNoResp") }
        if properties.contains(.notify) { names.append("notify") }
        if properties.contains(.indicate) { names.append("indicate") }
        return names.isEmpty ? ["none"] : names
    }
}

// MARK: - CoreBluetooth Delegates

extension NewRemoteProbeController: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.bluetoothState = state
            self.bluetoothAuthorization = CBManager.authorization
            self.log("BLE state=\(state.rawValue)")
            if state == .poweredOn {
                self.refreshBLECandidates()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        nonisolated(unsafe) let peripheral = peripheral
        Task { @MainActor [weak self] in
            guard let self, peripheral.identifier == self.connectedPeripheral?.identifier else { return }
            self.bleMetadata.maxWriteWithoutResponseBytes = peripheral.maximumWriteValueLength(for: .withoutResponse)
            self.bleMetadata.maxWriteWithResponseBytes = peripheral.maximumWriteValueLength(for: .withResponse)
            self.log("BLE connected mtu_no_resp=\(self.bleMetadata.maxWriteWithoutResponseBytes ?? 0)")
            peripheral.discoverServices(nil)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        let message = error?.localizedDescription ?? "connect_failed"
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.bleProbeError = message
            self.isProbingBluetooth = false
            self.bleProbeCompleted = true
            self.log("BLE connect_failed error=\(message)")
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        nonisolated(unsafe) let peripheral = peripheral
        let errorMessage = error?.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, peripheral.identifier == self.connectedPeripheral?.identifier else { return }
            if let errorMessage {
                self.bleProbeError = errorMessage
                self.isProbingBluetooth = false
                self.bleProbeCompleted = true
                self.log("BLE discover_services_failed error=\(errorMessage)")
                return
            }
            let services = peripheral.services ?? []
            self.pendingServiceDiscoveries = services.count
            self.log("BLE services_discovered count=\(services.count)")
            if services.isEmpty {
                self.finishBLEProbeIfReady()
                return
            }
            for service in services {
                if service.uuid.uuidString.caseInsensitiveCompare(ATVVProtocol.serviceUUID) == .orderedSame {
                    self.atvvSummary.serviceDetected = true
                }
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        nonisolated(unsafe) let peripheral = peripheral
        nonisolated(unsafe) let service = service
        Task { @MainActor [weak self] in
            guard let self, peripheral.identifier == self.connectedPeripheral?.identifier else { return }
            let characteristics = service.characteristics ?? []
            var recordedChars: [NewRemoteProbeGATTCharacteristic] = []

            for characteristic in characteristics {
                let uuid = characteristic.uuid.uuidString.uppercased()
                recordedChars.append(NewRemoteProbeGATTCharacteristic(
                    uuid: uuid,
                    properties: Self.propertyNames(for: characteristic.properties),
                    readValueHex: nil,
                    readValueUTF8: nil
                ))

                if Self.readableDISCharacteristicUUIDs.contains(uuid),
                   characteristic.properties.contains(.read) {
                    self.pendingCharacteristicReads += 1
                    peripheral.readValue(for: characteristic)
                }

                if uuid == ATVVProtocol.transmitUUID.uppercased() {
                    self.atvvTransmitCharacteristic = characteristic
                    self.atvvSummary.transmitCharacteristicFound = true
                } else if uuid == ATVVProtocol.audioUUID.uppercased() {
                    self.atvvAudioCharacteristic = characteristic
                    self.atvvSummary.audioCharacteristicFound = true
                } else if uuid == ATVVProtocol.controlUUID.uppercased() {
                    self.atvvControlCharacteristic = characteristic
                    self.atvvSummary.controlCharacteristicFound = true
                }
            }

            let serviceUUID = service.uuid.uuidString.uppercased()
            self.gattServices.removeAll { $0.uuid == serviceUUID }
            self.gattServices.append(NewRemoteProbeGATTService(uuid: serviceUUID, characteristics: recordedChars))
            self.gattServices.sort { $0.uuid < $1.uuid }

            self.pendingServiceDiscoveries = max(0, self.pendingServiceDiscoveries - 1)
            if self.pendingServiceDiscoveries == 0 {
                self.triggerATVVGetCapsIfAvailable(on: peripheral)
                self.finishBLEProbeIfReady()
            }
        }
    }

    private func triggerATVVGetCapsIfAvailable(on peripheral: CBPeripheral) {
        guard atvvSummary.serviceDetected,
              let tx = atvvTransmitCharacteristic,
              let control = atvvControlCharacteristic
        else { return }

        peripheral.setNotifyValue(true, for: control)
        if let audio = atvvAudioCharacteristic {
            peripheral.setNotifyValue(true, for: audio)
        }
        let request = ATVVProtocol.getCapabilitiesV10
        atvvSummary.getCapsRequestHex = request.map { String(format: "%02X", $0) }.joined(separator: " ")
        let writeType: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(request, for: tx, type: writeType)
        log("ATVV sent GET_CAPS hex=\(atvvSummary.getCapsRequestHex ?? "")")
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        nonisolated(unsafe) let peripheral = peripheral
        nonisolated(unsafe) let characteristic = characteristic
        let data = characteristic.value
        let uuid = characteristic.uuid.uuidString.uppercased()
        let serviceUUID = characteristic.service?.uuid.uuidString.uppercased() ?? ""
        Task { @MainActor [weak self] in
            guard let self, peripheral.identifier == self.connectedPeripheral?.identifier else { return }

            if Self.readableDISCharacteristicUUIDs.contains(uuid) {
                self.pendingCharacteristicReads = max(0, self.pendingCharacteristicReads - 1)
                if let data {
                    self.recordDISValue(uuid: uuid, serviceUUID: serviceUUID, data: data)
                }
                self.finishBLEProbeIfReady()
                return
            }

            guard let data else { return }

            if uuid == ATVVProtocol.controlUUID.uppercased() {
                let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
                if data.first == 0x0B {
                    self.atvvSummary.getCapsResponseHex = hex
                    if let caps = ATVVCapabilities.parse(data) {
                        self.parsedATVVCapabilities = caps
                        self.atvvSummary.parsedVersion = "\(caps.version >> 8).\(caps.version & 0xFF)"
                        self.atvvSummary.parsedCodecsHex = String(format: "0x%02X", caps.codecs)
                        self.atvvSummary.parsedInteractionHex = String(format: "0x%02X", caps.interaction)
                        self.atvvSummary.parsedFrameSize = caps.frameSize
                        self.atvvSummary.parsedSampleRateHz = Int(caps.sampleRate)
                    }
                    self.log("ATVV received CAPS_RESP hex=\(hex)")
                    self.finishBLEProbeIfReady()
                }
                if self.isCapturingVoice {
                    self.recordVoiceControlPacket(direction: "rx", uuid: uuid, data: data)
                    // If the remote sends START_SEARCH (0x08), reply with MIC_OPEN so we can verify
                    // whether audio packets stream back.
                    if data.first == 0x08,
                       let tx = self.atvvTransmitCharacteristic,
                       let caps = self.parsedATVVCapabilities {
                        let openCmd = ATVVProtocol.microphoneOpen(version: caps.version, codec: caps.selectedCodec)
                        let writeType: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
                        peripheral.writeValue(openCmd, for: tx, type: writeType)
                        self.recordVoiceControlPacket(direction: "tx", uuid: tx.uuid.uuidString.uppercased(), data: openCmd)
                    }
                }
                return
            }

            if uuid == ATVVProtocol.audioUUID.uppercased() {
                if self.isCapturingVoice {
                    self.audioStreamStats.recordPacket(
                        characteristicUUID: uuid,
                        data: data,
                        elapsedMilliseconds: self.elapsedMs(since: self.voiceCaptureStartUptime)
                    )
                }
                return
            }

            // Unknown non-ATVV notification during voice trace: treat large/high-rate packets as audio stats
            // and short control frames as control events.
            if self.isCapturingVoice {
                if data.count >= 20 {
                    self.audioStreamStats.recordPacket(
                        characteristicUUID: uuid,
                        data: data,
                        elapsedMilliseconds: self.elapsedMs(since: self.voiceCaptureStartUptime)
                    )
                } else {
                    self.recordVoiceControlPacket(direction: "rx", uuid: uuid, data: data)
                }
            }
        }
    }

    private func recordDISValue(uuid: String, serviceUUID: String, data: Data) {
        let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
        let utf8 = RemoteDeviceInformation.deviceString(data)

        switch uuid {
        case "2A29": bleMetadata.manufacturerName = utf8
        case "2A24": bleMetadata.modelNumber = utf8
        case "2A26": bleMetadata.firmwareRevision = utf8
        case "2A27": bleMetadata.hardwareRevision = utf8
        case "2A28": bleMetadata.softwareRevision = utf8
        case "2A50":
            bleMetadata.pnpIDRawHex = hex
            if let info = RemoteHIDIdentity.parsePnPInfo(data) {
                bleMetadata.pnpVID = String(format: "%04X", info.identity.vendorID)
                bleMetadata.pnpPID = String(format: "%04X", info.identity.productID)
                bleMetadata.pnpProductVersion = info.productVersion.map { String(format: "0x%04X", $0) }
            }
        case "2A19":
            if let level = data.first {
                bleMetadata.batteryLevelPercent = Int(level)
            }
        default:
            break
        }

        if let sIdx = gattServices.firstIndex(where: { $0.uuid == serviceUUID }),
           let cIdx = gattServices[sIdx].characteristics.firstIndex(where: { $0.uuid == uuid }) {
            let old = gattServices[sIdx].characteristics[cIdx]
            var updatedChars = gattServices[sIdx].characteristics
            updatedChars[cIdx] = NewRemoteProbeGATTCharacteristic(
                uuid: old.uuid,
                properties: old.properties,
                readValueHex: hex,
                readValueUTF8: uuid == "2A50" || uuid == "2A19" ? nil : utf8
            )
            gattServices[sIdx] = NewRemoteProbeGATTService(uuid: serviceUUID, characteristics: updatedChars)
        }
    }
}
