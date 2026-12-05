// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum NewRemoteProbeStep: Int, CaseIterable, Identifiable {
    case selectDevice = 0
    case probeBluetooth = 1
    case captureButtons = 2
    case captureVoice = 3
    case reviewAndExport = 4

    var id: Int { rawValue }

    var titleKey: String {
        switch self {
        case .selectDevice: "new_remote_probe.step.select_device"
        case .probeBluetooth: "new_remote_probe.step.probe_bluetooth"
        case .captureButtons: "new_remote_probe.step.capture_buttons"
        case .captureVoice: "new_remote_probe.step.capture_voice"
        case .reviewAndExport: "new_remote_probe.step.review_export"
        }
    }
}

enum NewRemoteProbeButtonSlot: String, CaseIterable, Identifiable, Codable {
    case ok
    case up
    case down
    case left
    case right
    case back
    case home
    case menu
    case volumeUp
    case volumeDown
    case mute
    case power
    case custom
    case voice

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .ok: "remote.button.full.ok"
        case .up: "remote.button.full.up"
        case .down: "remote.button.full.down"
        case .left: "remote.button.full.left"
        case .right: "remote.button.full.right"
        case .back: "remote.button.full.back"
        case .home: "remote.button.full.home"
        case .menu: "remote.button.full.menu"
        case .volumeUp: "remote.button.full.volume_up"
        case .volumeDown: "remote.button.full.volume_down"
        case .mute: "remote.button.full.mute"
        case .power: "remote.button.full.power"
        case .custom: "new_remote_probe.button.custom"
        case .voice: "button_mapping.voice_button.title"
        }
    }
}

struct NewRemoteProbeBLECandidate: Identifiable, Equatable {
    let id: UUID
    let name: String
    let matchedServiceUUIDs: [String]
}

struct NewRemoteProbeHIDCandidate: Identifiable, Equatable {
    let id: String
    let name: String
    let identity: RemoteHIDIdentity
    let versionNumber: UInt16?
    let primaryUsagePage: Int?
    let primaryUsage: Int?
    let maxInputReportSize: Int?
    let reportDescriptorHex: String?
    let transport: String?

    var vidPidLabel: String {
        String(format: "%04X:%04X", identity.vendorID, identity.productID)
    }
}

struct NewRemoteProbeGATTCharacteristic: Equatable, Codable {
    let uuid: String
    let properties: [String]
    let readValueHex: String?
    let readValueUTF8: String?
}

struct NewRemoteProbeGATTService: Equatable, Codable {
    let uuid: String
    let characteristics: [NewRemoteProbeGATTCharacteristic]
}

struct NewRemoteProbeHIDEventSample: Equatable, Codable {
    let elapsedMilliseconds: Int
    let kind: String // "report" or "value"
    let reportID: Int
    let byteCount: Int?
    let rawHex: String?
    let usagePage: Int?
    let usage: Int?
    let integerValue: Int?
}

enum NewRemoteProbeButtonStatus: String, Equatable, Codable {
    case pending
    case captured
    case noIOHIDEvent = "no_iohid_event"
    case skipped
}

struct NewRemoteProbeButtonRecord: Equatable, Codable {
    let slot: NewRemoteProbeButtonSlot
    var status: NewRemoteProbeButtonStatus
    var events: [NewRemoteProbeHIDEventSample]
}

struct NewRemoteProbeVoicePacketEvent: Equatable, Codable {
    let elapsedMilliseconds: Int
    let direction: String // "tx" or "rx"
    let characteristicUUID: String
    let byteCount: Int
    let payloadHex: String
}

/// Privacy-safe summary of BLE audio stream packets.
/// Never stores full audio payloads or decoded speech; keeps packet counts, sizes,
/// timing, and only a short 4-byte header prefix from the first few packets to inspect framing.
struct NewRemoteProbeAudioStreamStats: Equatable, Codable {
    var characteristicUUIDs: [String] = []
    var packetCount: Int = 0
    var totalBytes: Int = 0
    var minPacketBytes: Int?
    var maxPacketBytes: Int?
    var firstPacketElapsedMilliseconds: Int?
    var lastPacketElapsedMilliseconds: Int?
    var sampleHeaderPrefixesHex: [String] = []

    static let maxSampleHeaderCount = 5
    static let maxHeaderPrefixBytes = 4

    mutating func recordPacket(
        characteristicUUID: String,
        data: Data,
        elapsedMilliseconds: Int
    ) {
        if !characteristicUUIDs.contains(characteristicUUID) {
            characteristicUUIDs.append(characteristicUUID)
        }
        packetCount += 1
        totalBytes += data.count
        minPacketBytes = min(minPacketBytes ?? data.count, data.count)
        maxPacketBytes = max(maxPacketBytes ?? data.count, data.count)
        if firstPacketElapsedMilliseconds == nil {
            firstPacketElapsedMilliseconds = elapsedMilliseconds
        }
        lastPacketElapsedMilliseconds = elapsedMilliseconds
        if sampleHeaderPrefixesHex.count < Self.maxSampleHeaderCount {
            let prefix = data.prefix(Self.maxHeaderPrefixBytes)
            let hex = prefix.map { String(format: "%02X", $0) }.joined(separator: " ")
            sampleHeaderPrefixesHex.append("\(data.count)B: \(hex)")
        }
    }
}

struct NewRemoteProbeDeviceMetadata: Equatable, Codable {
    var bleName: String?
    var manufacturerName: String?
    var modelNumber: String?
    var firmwareRevision: String?
    var hardwareRevision: String?
    var softwareRevision: String?
    var pnpIDRawHex: String?
    var pnpVID: String?
    var pnpPID: String?
    var pnpProductVersion: String?
    var batteryLevelPercent: Int?
    var maxWriteWithoutResponseBytes: Int?
    var maxWriteWithResponseBytes: Int?
}

struct NewRemoteProbeATVVSummary: Equatable, Codable {
    var serviceDetected: Bool = false
    var transmitCharacteristicFound: Bool = false
    var audioCharacteristicFound: Bool = false
    var controlCharacteristicFound: Bool = false
    var getCapsRequestHex: String?
    var getCapsResponseHex: String?
    var parsedVersion: String?
    var parsedCodecsHex: String?
    var parsedInteractionHex: String?
    var parsedFrameSize: Int?
    var parsedSampleRateHz: Int?
    var errorDescription: String?
}

struct NewRemoteProbeReport: Equatable {
    var generatedAt: Date = Date()
    var appVersion: String
    var appBuild: String
    var macOSVersion: String
    var macOSBuild: String
    var architecture: String
    var userModelLabel: String
    var userNotes: String
    var bleMetadata: NewRemoteProbeDeviceMetadata
    var gattServices: [NewRemoteProbeGATTService]
    var atvv: NewRemoteProbeATVVSummary
    var hidCandidate: NewRemoteProbeHIDCandidate?
    var buttonRecords: [NewRemoteProbeButtonRecord]
    var voiceControlEvents: [NewRemoteProbeVoicePacketEvent]
    var voiceHIDEvents: [NewRemoteProbeHIDEventSample]
    var audioStreamStats: NewRemoteProbeAudioStreamStats
    var probeLogLines: [String]

    var suggestedIssueTitle: String {
        let model = userModelLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = bleMetadata.bleName ?? hidCandidate?.name ?? "Unknown Remote"
        let displayModel = model.isEmpty ? fallbackName : model
        let vidPid = resolvedVIDPID ?? "unknown"
        return "[New Remote]: \(displayModel) (\(vidPid))"
    }

    var resolvedVIDPID: String? {
        if let vid = bleMetadata.pnpVID, let pid = bleMetadata.pnpPID {
            return "\(vid):\(pid)"
        }
        return hidCandidate?.vidPidLabel
    }

    var suggestedFilename: String {
        let rawToken = (resolvedVIDPID ?? bleMetadata.bleName ?? "unknown")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: " ", with: "-")
        let allowed = rawToken.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
        }
        let safeToken = allowed.isEmpty ? "unknown" : String(String.UnicodeScalarView(allowed))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "remote-buddy-probe-\(safeToken)-\(formatter.string(from: generatedAt)).log"
    }

    var githubNewIssueURL: URL {
        var components = URLComponents(string: "https://github.com/zfdang/remote-buddy/issues/new")!
        components.queryItems = [
            URLQueryItem(name: "title", value: suggestedIssueTitle),
        ]
        return components.url ?? AppLinks.feedback
    }

    func renderedLogText() -> String {
        let timestampFormatter = ISO8601DateFormatter()
        timestampFormatter.formatOptions = [.withInternetDateTime]
        timestampFormatter.timeZone = TimeZone(secondsFromGMT: 0)

        var lines: [String] = []
        lines.append("RemoteBuddy New Remote Probe Log")
        lines.append("probe_schema=1")
        lines.append("privacy_note=gatt_hid_protocol_metadata_only_no_audio_or_transcripts")
        lines.append("generated_at=\(timestampFormatter.string(from: generatedAt))")
        lines.append("app_version=\(appVersion)")
        lines.append("app_build=\(appBuild)")
        lines.append("macos_version=\(macOSVersion)")
        lines.append("macos_build=\(macOSBuild)")
        lines.append("architecture=\(architecture)")
        let trimmedModel = userModelLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("user_model_label=\(trimmedModel.isEmpty ? "not_provided" : trimmedModel)")
        let trimmedNotes = userNotes.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        lines.append("user_notes=\(trimmedNotes.isEmpty ? "none" : trimmedNotes)")
        lines.append("")

        lines.append("[BLE_IDENTITY]")
        lines.append("ble_name=\(bleMetadata.bleName ?? "none")")
        lines.append("manufacturer_2A29=\(bleMetadata.manufacturerName ?? "unavailable")")
        lines.append("model_number_2A24=\(bleMetadata.modelNumber ?? "unavailable")")
        lines.append("firmware_revision_2A26=\(bleMetadata.firmwareRevision ?? "unavailable")")
        lines.append("hardware_revision_2A27=\(bleMetadata.hardwareRevision ?? "unavailable")")
        lines.append("software_revision_2A28=\(bleMetadata.softwareRevision ?? "unavailable")")
        if let vid = bleMetadata.pnpVID, let pid = bleMetadata.pnpPID {
            let ver = bleMetadata.pnpProductVersion ?? "none"
            lines.append("pnp_id_2A50=\(vid):\(pid) version=\(ver) raw=\(bleMetadata.pnpIDRawHex ?? "none")")
        } else {
            lines.append("pnp_id_2A50=\(bleMetadata.pnpIDRawHex ?? "unavailable")")
        }
        if let battery = bleMetadata.batteryLevelPercent {
            lines.append("battery_2A19=\(battery)%")
        }
        if let mtuNoResp = bleMetadata.maxWriteWithoutResponseBytes,
           let mtuResp = bleMetadata.maxWriteWithResponseBytes {
            lines.append("max_write_without_response_bytes=\(mtuNoResp)")
            lines.append("max_write_with_response_bytes=\(mtuResp)")
        }
        lines.append("")

        lines.append("[GATT_SERVICES]")
        if gattServices.isEmpty {
            lines.append("none")
        } else {
            for service in gattServices {
                lines.append("SERVICE uuid=\(service.uuid)")
                for characteristic in service.characteristics {
                    let props = characteristic.properties.joined(separator: ",")
                    var detail = "  CHAR uuid=\(characteristic.uuid) props=\(props)"
                    if let utf8 = characteristic.readValueUTF8, !utf8.isEmpty {
                        detail += " utf8=\(RemoteDeviceInformation.formatLogValue(utf8))"
                    }
                    if let hex = characteristic.readValueHex, !hex.isEmpty {
                        detail += " hex=\(hex)"
                    }
                    lines.append(detail)
                }
            }
        }
        lines.append("")

        lines.append("[ATVV_PROBE]")
        lines.append("service_uuid=\(ATVVProtocol.serviceUUID)")
        lines.append("service_detected=\(atvv.serviceDetected)")
        lines.append("tx_found=\(atvv.transmitCharacteristicFound) audio_found=\(atvv.audioCharacteristicFound) control_found=\(atvv.controlCharacteristicFound)")
        if let req = atvv.getCapsRequestHex {
            lines.append("get_caps_tx=\(req)")
        }
        if let resp = atvv.getCapsResponseHex {
            lines.append("get_caps_rx=\(resp)")
        }
        if let version = atvv.parsedVersion {
            lines.append("parsed_version=\(version) codecs=\(atvv.parsedCodecsHex ?? "unknown") interaction=\(atvv.parsedInteractionHex ?? "unknown") frame_size=\(atvv.parsedFrameSize.map(String.init) ?? "unknown") sample_rate_hz=\(atvv.parsedSampleRateHz.map(String.init) ?? "unknown")")
        }
        if let error = atvv.errorDescription {
            lines.append("error=\(error)")
        }
        lines.append("")

        lines.append("[IOHID_DEVICE]")
        if let hid = hidCandidate {
            lines.append("product_name=\(hid.name)")
            lines.append("vid_pid=\(hid.vidPidLabel)")
            lines.append("hid_version=\(hid.versionNumber.map { String(format: "0x%04X", $0) } ?? "unknown")")
            lines.append("transport=\(hid.transport ?? "unknown")")
            lines.append("primary_usage_page=\(hid.primaryUsagePage.map { String(format: "0x%02X", $0) } ?? "unknown")")
            lines.append("primary_usage=\(hid.primaryUsage.map { String(format: "0x%02X", $0) } ?? "unknown")")
            lines.append("max_input_report_bytes=\(hid.maxInputReportSize.map(String.init) ?? "unknown")")
            lines.append("report_descriptor_hex=\(hid.reportDescriptorHex ?? "unavailable")")
        } else {
            lines.append("none")
        }
        lines.append("")

        lines.append("[BUTTON_CAPTURE]")
        if buttonRecords.isEmpty {
            lines.append("none")
        } else {
            for record in buttonRecords {
                lines.append("BUTTON slot=\(record.slot.rawValue) status=\(record.status.rawValue) event_count=\(record.events.count)")
                for event in record.events.prefix(12) {
                    if event.kind == "report" {
                        lines.append("  +\(event.elapsedMilliseconds)ms REPORT id=\(event.reportID) bytes=\(event.byteCount ?? 0) hex=\(event.rawHex ?? "")")
                    } else {
                        let page = event.usagePage.map { String(format: "0x%02X", $0) } ?? "unknown"
                        let usage = event.usage.map { String(format: "0x%02X", $0) } ?? "unknown"
                        lines.append("  +\(event.elapsedMilliseconds)ms VALUE id=\(event.reportID) page=\(page) usage=\(usage) val=\(event.integerValue ?? 0)")
                    }
                }
            }
        }
        lines.append("")

        lines.append("[VOICE_TRACE]")
        lines.append("audio_packet_count=\(audioStreamStats.packetCount)")
        lines.append("audio_total_bytes=\(audioStreamStats.totalBytes)")
        if let minB = audioStreamStats.minPacketBytes, let maxB = audioStreamStats.maxPacketBytes {
            lines.append("audio_packet_bytes_range=\(minB)..\(maxB)")
        }
        if !audioStreamStats.characteristicUUIDs.isEmpty {
            lines.append("audio_characteristics=\(audioStreamStats.characteristicUUIDs.joined(separator: ","))")
        }
        if let firstMs = audioStreamStats.firstPacketElapsedMilliseconds,
           let lastMs = audioStreamStats.lastPacketElapsedMilliseconds {
            lines.append("audio_stream_span_ms=\(firstMs)..\(lastMs) duration_ms=\(max(0, lastMs - firstMs))")
        }
        if !audioStreamStats.sampleHeaderPrefixesHex.isEmpty {
            lines.append("audio_header_prefixes=\(audioStreamStats.sampleHeaderPrefixesHex.joined(separator: " | "))")
        }
        for event in voiceControlEvents.prefix(50) {
            lines.append("GATT +\(event.elapsedMilliseconds)ms \(event.direction.uppercased()) uuid=\(event.characteristicUUID) bytes=\(event.byteCount) hex=\(event.payloadHex)")
        }
        for event in voiceHIDEvents.prefix(30) {
            if event.kind == "report" {
                lines.append("HID +\(event.elapsedMilliseconds)ms REPORT id=\(event.reportID) bytes=\(event.byteCount ?? 0) hex=\(event.rawHex ?? "")")
            } else {
                let page = event.usagePage.map { String(format: "0x%02X", $0) } ?? "unknown"
                let usage = event.usage.map { String(format: "0x%02X", $0) } ?? "unknown"
                lines.append("HID +\(event.elapsedMilliseconds)ms VALUE id=\(event.reportID) page=\(page) usage=\(usage) val=\(event.integerValue ?? 0)")
            }
        }
        lines.append("")

        if !probeLogLines.isEmpty {
            lines.append("[TIMELINE]")
            lines.append(contentsOf: probeLogLines.suffix(100))
        }

        return lines.joined(separator: "\n")
    }
}

enum NewRemoteProbeCandidateMatcher {
    static func bestHIDMatch(
        for bleCandidate: NewRemoteProbeBLECandidate,
        among hidCandidates: [NewRemoteProbeHIDCandidate]
    ) -> NewRemoteProbeHIDCandidate? {
        guard !hidCandidates.isEmpty else { return nil }
        let normalizedBLE = bleCandidate.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalizedBLE.isEmpty {
            if let exact = hidCandidates.first(where: {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedBLE
            }) {
                return exact
            }
            if let partial = hidCandidates.first(where: {
                let hidName = $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return hidName.contains(normalizedBLE) || normalizedBLE.contains(hidName)
            }) {
                return partial
            }
        }
        return hidCandidates.count == 1 ? hidCandidates.first : nil
    }
}
