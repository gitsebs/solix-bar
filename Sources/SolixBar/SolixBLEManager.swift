import Foundation
@preconcurrency import CoreBluetooth
import Combine
import SolixCore

public struct DiscoveredSolixDevice: Identifiable, Equatable {
    public let id: UUID
    public let peripheral: CBPeripheral
    public var name: String
    public var rssi: Int
    public var advInfo: SolixAdvertisementInfo?
    public var lastSeen: Date

    public static func == (lhs: DiscoveredSolixDevice, rhs: DiscoveredSolixDevice) -> Bool {
        lhs.id == rhs.id &&
        lhs.name == rhs.name &&
        lhs.rssi == rhs.rssi &&
        lhs.advInfo == rhs.advInfo
    }
}

public enum PopoverRoute: Equatable {
    case dashboard
    case onboarding
    case repair
    case diagnostics
}

public enum ConnectionPhase: Equatable {
    case bluetoothUnavailable(CBManagerState, String)
    case needsOnboarding
    case scanning
    case connecting(String)
    case negotiating(String)
    case awaitingButtonConfirmation(secondsLeft: Int)
    case connected
    case disconnected(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .scanning, .connecting, .negotiating, .awaitingButtonConfirmation:
            return true
        default:
            return false
        }
    }

    public var shortStatus: String {
        switch self {
        case .bluetoothUnavailable(_, let msg): return msg
        case .needsOnboarding: return "Setup Required"
        case .scanning: return "Scanning…"
        case .connecting: return "Connecting…"
        case .negotiating: return "Securing Link…"
        case .awaitingButtonConfirmation(let s): return "Press IoT Button (\(s)s)"
        case .connected: return "Connected"
        case .disconnected: return "Disconnected"
        }
    }
}

@MainActor
public final class SolixBLEManager: NSObject, ObservableObject {
    @Published public var phase: ConnectionPhase = .needsOnboarding
    @Published public var route: PopoverRoute = .dashboard
    @Published public var bluetoothState: CBManagerState = .unknown
    @Published public var discoveredDevices: [DiscoveredSolixDevice] = []
    @Published public var telemetry: SolixTelemetry?
    @Published public var hasFreshSessionTelemetry: Bool = false
    @Published public var rssi: Int?
    @Published public var lastConnectedAt: Date?

    @Published public var pendingDC: Bool = false
    @Published public var pendingScreenTarget: ScreenControlOption? = nil
    @Published public var pendingLightTarget: LightModeOption? = nil
    @Published public var lastCommandResult: String?
    @Published public var logLines: [String] = []

    // Persisted paired device metadata (committed ONLY after authorization succeeds)
    @Published public var savedDeviceID: UUID?
    @Published public var savedDeviceName: String = "Anker SOLIX C300 DC"
    @Published public var savedSerial: String = ""
    @Published public var savedBLEMAC: String = ""
    @Published public var savedSKU: String = ""

    @Published public var autoReconnect: Bool = true {
        didSet {
            UserDefaults.standard.set(autoReconnect, forKey: Keys.autoReconnect)
            if !autoReconnect && isAutoScanning {
                stopScan()
            }
        }
    }

    // CoreBluetooth + attempt-scoped state
    private var central: CBCentralManager!
    private var connectionGeneration: UInt64 = 0
    private var activePeripheral: CBPeripheral?
    private var commandChar: CBCharacteristic?
    private var telemetryChar: CBCharacteristic?
    private let engine: SolixProtocolEngine

    // Staged onboarding/repair candidate — never committed until .authorized
    private struct PendingCandidate {
        let peripheralID: UUID
        let name: String
        let adv: SolixAdvertisementInfo?
        let tokenOverride: String?
    }
    private var stagedCandidate: PendingCandidate?

    // Structured, attempt-scoped tasks (eliminates Timer retain / race issues)
    private var phaseDeadlineTask: Task<Void, Never>?
    private var rssiTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var confirmTask: Task<Void, Never>?

    // Session-scoped command transactions
    private struct PendingTransaction {
        let command: SolixCommand
        let generation: UInt64
        let timeoutTask: Task<Void, Never>
    }
    private var pendingTransactions: [UInt16: PendingTransaction] = [:]
    private var pendingFollowUpBrightness: DisplayBrightnessOption?

    private var isManualDisconnect = false
    private var isAutoScanning = false
    private var reconnectAttemptCount = 0

    private enum Keys {
        static let deviceID = "SolixBar.savedDeviceID"
        static let deviceName = "SolixBar.savedDeviceName"
        static let serial = "SolixBar.savedSerial"
        static let bleMAC = "SolixBar.savedBLEMAC"
        static let sku = "SolixBar.savedSKU"
        static let clientToken = "SolixBar.clientToken"
        static let autoReconnect = "SolixBar.autoReconnect"
        static let onboarded = "SolixBar.hasCompletedOnboarding"
    }

    public override init() {
        let ud = UserDefaults.standard
        let token: String
        if let existing = ud.string(forKey: Keys.clientToken), !existing.isEmpty {
            token = existing
        } else {
            // Per-install random client token by default; users can opt into the shared SolixBLE token in Repair.
            let generated = UUID().uuidString.lowercased()
            ud.set(generated, forKey: Keys.clientToken)
            token = generated
        }
        self.engine = SolixProtocolEngine(clientToken: token)
        super.init()

        loadPersistedState()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    deinit {
        phaseDeadlineTask?.cancel()
        rssiTask?.cancel()
        reconnectTask?.cancel()
        confirmTask?.cancel()
        for tx in pendingTransactions.values { tx.timeoutTask.cancel() }
    }

    private func loadPersistedState() {
        let ud = UserDefaults.standard
        if let idStr = ud.string(forKey: Keys.deviceID), let uuid = UUID(uuidString: idStr) {
            savedDeviceID = uuid
        }
        if let name = ud.string(forKey: Keys.deviceName), !name.isEmpty {
            savedDeviceName = name
        }
        savedSerial = ud.string(forKey: Keys.serial) ?? ""
        savedBLEMAC = ud.string(forKey: Keys.bleMAC) ?? ""
        savedSKU = ud.string(forKey: Keys.sku) ?? ""

        if ud.object(forKey: Keys.autoReconnect) != nil {
            autoReconnect = ud.bool(forKey: Keys.autoReconnect)
        }

        let hasOnboarded = ud.bool(forKey: Keys.onboarded)
        if !hasOnboarded || savedDeviceID == nil {
            route = .onboarding
            phase = .needsOnboarding
        } else {
            route = .dashboard
            phase = .disconnected("Waiting for device")
        }
    }

    private func commitAuthorizedCandidate() {
        let ud = UserDefaults.standard
        if let cand = stagedCandidate {
            savedDeviceID = cand.peripheralID
            savedDeviceName = cand.name
            ud.set(cand.peripheralID.uuidString, forKey: Keys.deviceID)
            ud.set(cand.name, forKey: Keys.deviceName)
            ud.set(true, forKey: Keys.onboarded)
            if let adv = cand.adv {
                savedBLEMAC = adv.macAddress
                savedSKU = adv.sku
                ud.set(adv.macAddress, forKey: Keys.bleMAC)
                ud.set(adv.sku, forKey: Keys.sku)
            }
            if let token = cand.tokenOverride {
                ud.set(token, forKey: Keys.clientToken)
            }
            stagedCandidate = nil
        }
        if !engine.serialNumber.isEmpty {
            savedSerial = engine.serialNumber
            ud.set(engine.serialNumber, forKey: Keys.serial)
        }
        if !engine.bleMAC.isEmpty {
            savedBLEMAC = engine.bleMAC
            ud.set(engine.bleMAC, forKey: Keys.bleMAC)
        }
    }

    private func appendLog(_ message: String) {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        logLines.append("[\(fmt.string(from: Date()))] \(message)")
        if logLines.count > 80 {
            logLines.removeFirst(logLines.count - 80)
        }
    }

    // MARK: Public Lifecycle & Onboarding Actions

    public func startScan(forOnboarding: Bool = false, automatic: Bool = false) {
        guard bluetoothState == .poweredOn else {
            updateBluetoothUnavailablePhase()
            return
        }
        isManualDisconnect = false
        isAutoScanning = automatic
        cancelAttemptTasks()
        if forOnboarding {
            discoveredDevices.removeAll()
        }
        phase = .scanning
        appendLog("Scanning for Anker SOLIX BLE broadcasts…")
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    public func stopScan() {
        isAutoScanning = false
        central.stopScan()
        if case .scanning = phase {
            phase = savedDeviceID == nil ? .needsOnboarding : .disconnected("Scan stopped")
        }
    }

    public func cancelOnboarding() {
        stagedCandidate = nil
        // Restore persisted token if an onboarding/repair attempt was aborted
        engine.clientToken = UserDefaults.standard.string(forKey: Keys.clientToken) ?? engine.clientToken
        if !phase.isConnected {
            teardownConnection(reason: "Setup cancelled", shouldReconnect: false)
        }
        route = .dashboard
    }

    public func connectToDiscovered(_ device: DiscoveredSolixDevice) {
        guard bluetoothState == .poweredOn else { return }
        isManualDisconnect = false
        isAutoScanning = false
        central.stopScan()
        stagedCandidate = PendingCandidate(
            peripheralID: device.id,
            name: device.name,
            adv: device.advInfo,
            tokenOverride: nil
        )
        rssi = device.rssi
        beginConnectionAttempt(to: device.peripheral, displayName: device.name)
    }

    public func reconnectNow() {
        guard bluetoothState == .poweredOn else {
            updateBluetoothUnavailablePhase()
            return
        }
        isManualDisconnect = false
        reconnectAttemptCount = 0
        teardownConnection(reason: "Reconnecting…", shouldReconnect: false)
        // Brief pause allows CoreBluetooth to finish asynchronous cancellation before rescanning.
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled, !self.isManualDisconnect else { return }
            self.startScan(forOnboarding: false, automatic: false)
        }
    }

    public func disconnect() {
        isManualDisconnect = true
        stagedCandidate = nil
        teardownConnection(reason: "Disconnected manually", shouldReconnect: false)
        appendLog("Disconnected manually")
    }

    public func forgetDeviceLocallyAndStartOnboarding() {
        disconnect()
        let ud = UserDefaults.standard
        ud.removeObject(forKey: Keys.deviceID)
        ud.removeObject(forKey: Keys.deviceName)
        ud.removeObject(forKey: Keys.serial)
        ud.removeObject(forKey: Keys.bleMAC)
        ud.removeObject(forKey: Keys.sku)
        ud.set(false, forKey: Keys.onboarded)

        savedDeviceID = nil
        savedDeviceName = "Anker SOLIX C300 DC"
        savedSerial = ""
        savedBLEMAC = ""
        savedSKU = ""
        telemetry = nil
        hasFreshSessionTelemetry = false
        discoveredDevices.removeAll()
        route = .onboarding
        phase = .needsOnboarding
        appendLog("Cleared local device pairing; starting onboarding")
        if bluetoothState == .poweredOn {
            startScan(forOnboarding: true, automatic: false)
        }
    }

    public func repairWithFreshToken() {
        let newToken = UUID().uuidString.lowercased()
        stageTokenRepair(newToken, label: "new per-install token")
    }

    public func repairWithSolixBLECompatToken() {
        stageTokenRepair(SolixConstants.solixBLECompatToken, label: "shared SolixBLE token")
    }

    private func stageTokenRepair(_ token: String, label: String) {
        guard let devID = savedDeviceID else {
            forgetDeviceLocallyAndStartOnboarding()
            return
        }
        // Only persisted if the new token successfully authorizes.
        stagedCandidate = PendingCandidate(
            peripheralID: devID,
            name: savedDeviceName,
            adv: nil,
            tokenOverride: token
        )
        engine.clientToken = token
        appendLog("Staging \(label) for re-pairing")
        reconnectNow()
    }

    // MARK: Controls (In-place Loading + ACK Sequencing)

    public var canSendControls: Bool {
        phase.isConnected && hasFreshSessionTelemetry
    }

    public func setDCOutput(on: Bool) {
        guard canSendControls, !pendingDC else { return }
        pendingDC = true
        sendCommand(.dcOutput(on))
    }

    public func setDisplay(on: Bool) {
        guard canSendControls, pendingScreenTarget == nil else { return }
        pendingFollowUpBrightness = nil
        pendingScreenTarget = on ? .brightness(telemetry?.displayBrightness ?? .medium) : .off
        sendCommand(.displayPower(on))
    }

    public func setDisplayBrightness(_ option: DisplayBrightnessOption) {
        guard canSendControls, pendingScreenTarget == nil else { return }
        pendingScreenTarget = .brightness(option)
        if telemetry?.isDisplayOn == false {
            // Sequence brightness strictly after the Display ON ACK (never a blind timer).
            pendingFollowUpBrightness = option
            sendCommand(.displayPower(true))
        } else {
            pendingFollowUpBrightness = nil
            sendCommand(.displayBrightness(option))
        }
    }

    public func setLightMode(_ option: LightModeOption) {
        guard canSendControls, pendingLightTarget == nil else { return }
        pendingLightTarget = option
        sendCommand(.lightMode(option))
    }

    private func sendCommand(_ command: SolixCommand) {
        let gen = connectionGeneration
        guard phase.isConnected else {
            clearPendingUI(for: command)
            return
        }
        do {
            let frame = try engine.makeCommandPacket(command)
            let ackOpcode = command.expectedAckOpcode
            pendingTransactions[ackOpcode]?.timeoutTask.cancel()

            let timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(4.5))
                guard let self, !Task.isCancelled, self.connectionGeneration == gen else { return }
                if let tx = self.pendingTransactions.removeValue(forKey: ackOpcode), tx.generation == gen {
                    self.clearPendingUI(for: tx.command)
                    self.pendingFollowUpBrightness = nil
                    self.lastCommandResult = "No response for \(tx.command.label)"
                    self.appendLog("Timed out waiting for ACK 0x\(String(format: "%04x", ackOpcode))")
                }
            }
            pendingTransactions[ackOpcode] = PendingTransaction(command: command, generation: gen, timeoutTask: timeoutTask)
            lastCommandResult = nil
            try writeFrame(frame)
            appendLog("Sent 0x\(String(format: "%04x", command.opcode)) (\(command.label))")
        } catch {
            clearPendingUI(for: command)
            pendingFollowUpBrightness = nil
            lastCommandResult = error.localizedDescription
            appendLog("Command error (\(command.label)): \(error.localizedDescription)")
        }
    }

    private func clearPendingUI(for command: SolixCommand) {
        switch command {
        case .dcOutput:
            pendingDC = false
        case .displayPower:
            if pendingFollowUpBrightness == nil {
                pendingScreenTarget = nil
            }
        case .displayBrightness:
            pendingScreenTarget = nil
        case .lightMode:
            pendingLightTarget = nil
        case .displayTimeout:
            break
        }
    }

    private func clearAllPendingTransactions() {
        for tx in pendingTransactions.values { tx.timeoutTask.cancel() }
        pendingTransactions.removeAll()
        pendingDC = false
        pendingScreenTarget = nil
        pendingLightTarget = nil
        pendingFollowUpBrightness = nil
    }

    // MARK: Connection Attempt & Teardown

    private func beginConnectionAttempt(to peripheral: CBPeripheral, displayName: String) {
        cancelAttemptTasks()
        clearAllPendingTransactions()
        connectionGeneration &+= 1
        let gen = connectionGeneration

        if let prev = activePeripheral, prev.identifier != peripheral.identifier {
            prev.delegate = nil
            central.cancelPeripheralConnection(prev)
        }

        activePeripheral = peripheral
        peripheral.delegate = self
        commandChar = nil
        telemetryChar = nil
        hasFreshSessionTelemetry = false
        engine.reset()

        phase = .connecting("Connecting to \(displayName)…")
        appendLog("Attempt #\(gen): connecting to \(displayName)")
        central.connect(peripheral, options: nil)
        armPhaseDeadline(generation: gen, seconds: 15, label: "Connection")
    }

    private func startNegotiation(generation gen: UInt64) {
        guard gen == connectionGeneration else { return }
        do {
            let initFrame = try engine.makeInitPacket()
            phase = .negotiating("Starting encrypted handshake (4001)…")
            appendLog("Sending encrypted 4001 init")
            try writeFrame(initFrame)
            armPhaseDeadline(generation: gen, seconds: 12, label: "Handshake")
        } catch {
            appendLog("Init failed: \(error.localizedDescription)")
            teardownConnection(reason: error.localizedDescription, shouldReconnect: true)
        }
    }

    private func writeFrame(_ data: Data) throws {
        guard let p = activePeripheral, let ch = commandChar else {
            throw SolixProtocolError.invalidFrame("BLE command characteristic unavailable")
        }
        let writeType: CBCharacteristicWriteType
        if ch.properties.contains(.write) {
            writeType = .withResponse
        } else if ch.properties.contains(.writeWithoutResponse) {
            writeType = .withoutResponse
        } else {
            throw SolixProtocolError.invalidFrame("Command characteristic is not writable")
        }
        let maxLen = p.maximumWriteValueLength(for: writeType)
        if maxLen > 0 && data.count > maxLen {
            appendLog("Warning: writing \(data.count)B (reported GATT max \(maxLen)B)")
        }
        p.writeValue(data, for: ch, type: writeType)
    }

    private func armPhaseDeadline(generation gen: UInt64, seconds: Double, label: String) {
        phaseDeadlineTask?.cancel()
        phaseDeadlineTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, self.connectionGeneration == gen, !self.phase.isConnected else { return }
            self.appendLog("\(label) timed out after \(Int(seconds))s")
            self.teardownConnection(reason: "\(label) timed out", shouldReconnect: true)
        }
    }

    private func startConfirmCountdown(generation gen: UInt64, seconds: Int) {
        phaseDeadlineTask?.cancel()
        confirmTask?.cancel()
        let deadline = Date().addingTimeInterval(TimeInterval(max(seconds, 10)))
        phase = .awaitingButtonConfirmation(secondsLeft: max(seconds, 10))
        appendLog("Awaiting physical IoT button confirmation (\(seconds)s window)")

        confirmTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.connectionGeneration == gen, !self.phase.isConnected else { return }
                let remaining = Int(ceil(deadline.timeIntervalSinceNow))
                if remaining <= 0 {
                    self.appendLog("Confirmation window expired; retrying handshake")
                    self.startNegotiation(generation: gen)
                    return
                }
                self.phase = .awaitingButtonConfirmation(secondsLeft: remaining)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func startRSSIPolling(generation gen: UInt64) {
        rssiTask?.cancel()
        rssiTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled, self.connectionGeneration == gen, self.phase.isConnected else { return }
                self.activePeripheral?.readRSSI()
            }
        }
    }

    private func teardownConnection(reason: String, shouldReconnect: Bool) {
        cancelAttemptTasks()
        clearAllPendingTransactions()
        connectionGeneration &+= 1
        isAutoScanning = false
        central.stopScan()

        if let p = activePeripheral {
            p.delegate = nil
            central.cancelPeripheralConnection(p)
        }
        activePeripheral = nil
        commandChar = nil
        telemetryChar = nil
        hasFreshSessionTelemetry = false
        rssi = nil
        engine.reset()

        // If a token repair failed before auth, revert engine to persisted token.
        if stagedCandidate?.tokenOverride != nil {
            engine.clientToken = UserDefaults.standard.string(forKey: Keys.clientToken) ?? engine.clientToken
        }

        if bluetoothState != .poweredOn {
            updateBluetoothUnavailablePhase()
            return
        }

        phase = savedDeviceID == nil ? .needsOnboarding : .disconnected(reason)

        guard shouldReconnect, autoReconnect, !isManualDisconnect, savedDeviceID != nil, route != .onboarding else {
            return
        }

        reconnectAttemptCount = min(reconnectAttemptCount + 1, 5)
        let backoff = min(Double(reconnectAttemptCount) * 2.0, 10.0)
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(backoff))
            guard let self, !Task.isCancelled, self.autoReconnect, !self.isManualDisconnect, self.bluetoothState == .poweredOn else { return }
            self.startScan(forOnboarding: false, automatic: true)
        }
    }

    private func cancelAttemptTasks() {
        phaseDeadlineTask?.cancel(); phaseDeadlineTask = nil
        rssiTask?.cancel(); rssiTask = nil
        reconnectTask?.cancel(); reconnectTask = nil
        confirmTask?.cancel(); confirmTask = nil
    }

    private func updateBluetoothUnavailablePhase() {
        let msg: String
        switch bluetoothState {
        case .poweredOff: msg = "Bluetooth is Off"
        case .unauthorized: msg = "Bluetooth Permission Denied"
        case .unsupported: msg = "Bluetooth Unsupported"
        default: msg = "Bluetooth Initializing…"
        }
        phase = .bluetoothUnavailable(bluetoothState, msg)
    }

    private func isCurrentPeripheral(_ peripheral: CBPeripheral) -> Bool {
        activePeripheral?.identifier == peripheral.identifier
    }
}

// MARK: - CBCentralManagerDelegate (Main Queue — Preserves FIFO Event Order)

extension SolixBLEManager: CBCentralManagerDelegate {
    nonisolated public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated {
            self.bluetoothState = state
            self.appendLog("Bluetooth state: \(state.rawValue)")
            if state == .poweredOn {
                if self.route == .onboarding || self.savedDeviceID == nil {
                    self.startScan(forOnboarding: true, automatic: false)
                } else if self.autoReconnect && !self.isManualDisconnect && !self.phase.isConnected {
                    self.startScan(forOnboarding: false, automatic: true)
                }
            } else {
                self.teardownConnection(reason: "Bluetooth unavailable", shouldReconnect: false)
            }
        }
    }

    nonisolated public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let mfgData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let svcUUIDs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map { $0.uuidString.uppercased() }
        let advInfo = mfgData.flatMap { SolixAdvertisementInfo.parse(manufacturerData: $0) }
        let rssiVal = RSSI.intValue
        let pid = peripheral.identifier

        // Require Solix identifier service FF09, parsed 0xFFFF Anker record, or explicit C300/SOLIX name.
        let isSolix = svcUUIDs.contains(where: { $0.contains("FF09") })
            || advInfo != nil
            || localName.localizedCaseInsensitiveContains("SOLIX")
            || localName.localizedCaseInsensitiveContains("C300")
        guard isSolix else { return }

        nonisolated(unsafe) let discoveredPeripheral = peripheral
        MainActor.assumeIsolated {
            let displayName = !localName.isEmpty ? localName : (advInfo.map { "Anker SOLIX (\($0.sku))" } ?? "Anker SOLIX")
            if let idx = self.discoveredDevices.firstIndex(where: { $0.id == pid }) {
                let prev = self.discoveredDevices[idx]
                self.discoveredDevices[idx] = DiscoveredSolixDevice(
                    id: pid,
                    peripheral: discoveredPeripheral,
                    name: !localName.isEmpty ? localName : prev.name,
                    rssi: rssiVal,
                    advInfo: advInfo ?? prev.advInfo,
                    lastSeen: Date()
                )
            } else {
                self.discoveredDevices.append(
                    DiscoveredSolixDevice(
                        id: pid,
                        peripheral: discoveredPeripheral,
                        name: displayName,
                        rssi: rssiVal,
                        advInfo: advInfo,
                        lastSeen: Date()
                    )
                )
                self.appendLog("Discovered \(displayName) (RSSI \(rssiVal) dBm)")
            }

            // Auto-connect to saved device only when currently scanning (never duplicate an active attempt).
            if self.route != .onboarding,
               case .scanning = self.phase,
               let savedID = self.savedDeviceID,
               savedID == pid {
                self.isAutoScanning = false
                self.central.stopScan()
                self.rssi = rssiVal
                self.beginConnectionAttempt(to: discoveredPeripheral, displayName: displayName)
            }
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let pid = peripheral.identifier
        nonisolated(unsafe) let connectedPeripheral = peripheral
        MainActor.assumeIsolated {
            guard self.activePeripheral?.identifier == pid else { return }
            self.appendLog("BLE connected; discovering GATT services…")
            self.phase = .negotiating("Discovering GATT services…")
            self.armPhaseDeadline(generation: self.connectionGeneration, seconds: 10, label: "GATT discovery")
            connectedPeripheral.discoverServices([CBUUID(string: SolixConstants.gattServiceUUID)])
            connectedPeripheral.readRSSI()
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let pid = peripheral.identifier
        let msg = error?.localizedDescription ?? "Connection failed"
        MainActor.assumeIsolated {
            guard self.activePeripheral?.identifier == pid else { return }
            self.appendLog("Failed to connect: \(msg)")
            self.teardownConnection(reason: msg, shouldReconnect: true)
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let pid = peripheral.identifier
        let msg = error?.localizedDescription ?? "Link closed"
        MainActor.assumeIsolated {
            guard self.activePeripheral?.identifier == pid else { return }
            self.appendLog("Disconnected: \(msg)")
            if !self.isManualDisconnect {
                self.teardownConnection(reason: msg, shouldReconnect: true)
            }
        }
    }
}

// MARK: - CBPeripheralDelegate (Main Queue)

extension SolixBLEManager: CBPeripheralDelegate {
    nonisolated public func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil else { return }
        let pid = peripheral.identifier
        let rssiVal = RSSI.intValue
        MainActor.assumeIsolated {
            guard self.activePeripheral?.identifier == pid else { return }
            self.rssi = rssiVal
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let pid = peripheral.identifier
        let errMsg = error?.localizedDescription
        nonisolated(unsafe) let targetPeripheral = peripheral
        nonisolated(unsafe) let matchedService = peripheral.services?.first(where: { $0.uuid.uuidString.uppercased() == SolixConstants.gattServiceUUID })
        MainActor.assumeIsolated {
            guard self.activePeripheral?.identifier == pid else { return }
            if let errMsg {
                self.appendLog("Service discovery error: \(errMsg)")
                self.teardownConnection(reason: errMsg, shouldReconnect: true)
                return
            }
            guard let svc = matchedService else {
                self.appendLog("Anker GATT service 8C850001 not found")
                self.teardownConnection(reason: "Missing Solix service", shouldReconnect: true)
                return
            }
            targetPeripheral.discoverCharacteristics(
                [CBUUID(string: SolixConstants.commandCharUUID), CBUUID(string: SolixConstants.telemetryCharUUID)],
                for: svc
            )
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let pid = peripheral.identifier
        let errMsg = error?.localizedDescription
        nonisolated(unsafe) let targetPeripheral = peripheral
        nonisolated(unsafe) let chars = service.characteristics ?? []
        MainActor.assumeIsolated {
            guard self.activePeripheral?.identifier == pid else { return }
            if let errMsg {
                self.appendLog("Characteristic discovery error: \(errMsg)")
                self.teardownConnection(reason: errMsg, shouldReconnect: true)
                return
            }
            for ch in chars {
                let u = ch.uuid.uuidString.uppercased()
                if u == SolixConstants.commandCharUUID {
                    self.commandChar = ch
                } else if u == SolixConstants.telemetryCharUUID {
                    self.telemetryChar = ch
                }
            }
            guard let notifyCh = self.telemetryChar, self.commandChar != nil else {
                self.appendLog("Required command/telemetry characteristics missing")
                self.teardownConnection(reason: "Incomplete GATT profile", shouldReconnect: true)
                return
            }
            targetPeripheral.setNotifyValue(true, for: notifyCh)
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let pid = peripheral.identifier
        let charUUID = characteristic.uuid.uuidString.uppercased()
        let isNotifying = characteristic.isNotifying
        let errMsg = error?.localizedDescription
        MainActor.assumeIsolated {
            guard self.activePeripheral?.identifier == pid,
                  charUUID == SolixConstants.telemetryCharUUID else { return }
            if let errMsg {
                self.appendLog("Notify subscribe error: \(errMsg)")
                self.teardownConnection(reason: errMsg, shouldReconnect: true)
                return
            }
            if isNotifying {
                self.appendLog("Subscribed to telemetry notifications")
                self.startNegotiation(generation: self.connectionGeneration)
            } else {
                self.appendLog("Telemetry notifications disabled by peripheral")
                self.teardownConnection(reason: "Notifications disabled", shouldReconnect: true)
            }
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        let pid = peripheral.identifier
        let charUUID = characteristic.uuid.uuidString.uppercased()
        let errMsg = error?.localizedDescription
        MainActor.assumeIsolated {
            guard self.activePeripheral?.identifier == pid,
                  charUUID == SolixConstants.commandCharUUID else { return }
            if let errMsg {
                self.appendLog("GATT write failed: \(errMsg)")
                self.lastCommandResult = "Write failed: \(errMsg)"
                self.clearAllPendingTransactions()
            }
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value else { return }
        let pid = peripheral.identifier
        let charUUID = characteristic.uuid.uuidString.uppercased()
        MainActor.assumeIsolated {
            guard self.activePeripheral?.identifier == pid,
                  charUUID == SolixConstants.telemetryCharUUID else { return }

            let gen = self.connectionGeneration
            let events = self.engine.handleIncomingNotification(value)
            for ev in events {
                switch ev {
                case .sendPacket(let data, let step):
                    self.phase = .negotiating(step)
                    self.appendLog(step)
                    do {
                        try self.writeFrame(data)
                        self.armPhaseDeadline(generation: gen, seconds: 12, label: step)
                    } catch {
                        self.appendLog("Write error during \(step): \(error.localizedDescription)")
                        self.teardownConnection(reason: error.localizedDescription, shouldReconnect: true)
                    }

                case .identityUpdated(let serial, let mac, let platform, let sdk):
                    let redactedSN = serial.count > 4 ? "…\(serial.suffix(4))" : serial
                    self.appendLog("Identity: \(platform) SDK \(sdk) · S/N \(redactedSN) · MAC \(mac.suffix(5))")

                case .awaitingButtonConfirmation(let window):
                    self.startConfirmCountdown(generation: gen, seconds: window)

                case .authorized:
                    self.phaseDeadlineTask?.cancel()
                    self.confirmTask?.cancel()
                    self.reconnectAttemptCount = 0
                    self.commitAuthorizedCandidate()
                    self.phase = .connected
                    self.route = .dashboard
                    self.lastConnectedAt = Date()
                    self.startRSSIPolling(generation: gen)
                    self.appendLog("Authorized! Encrypted AES-GCM session active")

                case .telemetry(let t):
                    self.telemetry = t
                    self.hasFreshSessionTelemetry = true
                    self.lastConnectedAt = Date()

                case .commandAck(let cmd, let status):
                    let hexCmd = String(format: "0x%04x", cmd)
                    guard let tx = self.pendingTransactions.removeValue(forKey: cmd), tx.generation == gen else {
                        self.appendLog("Ignored unmatched ACK \(hexCmd) (status 0x\(String(format: "%02x", status)))")
                        continue
                    }
                    tx.timeoutTask.cancel()
                    if status == 0 {
                        self.lastCommandResult = nil
                        if let current = self.telemetry {
                            self.telemetry = current.applyingConfirmed(tx.command)
                        }
                        self.appendLog("ACK \(hexCmd): OK (\(tx.command.label))")

                        // If Display ON just succeeded for a Brightness change while screen was off, send Brightness now.
                        if case .displayPower(true) = tx.command, let followUp = self.pendingFollowUpBrightness {
                            self.pendingFollowUpBrightness = nil
                            self.sendCommand(.displayBrightness(followUp))
                        } else {
                            self.clearPendingUI(for: tx.command)
                        }
                    } else {
                        self.pendingFollowUpBrightness = nil
                        self.clearPendingUI(for: tx.command)
                        self.lastCommandResult = "Rejected (\(tx.command.label))"
                        self.appendLog("ACK \(hexCmd): rejected (0x\(String(format: "%02x", status)))")
                    }

                case .ignored:
                    break

                case .error(let err):
                    self.appendLog("Protocol error: \(err.localizedDescription)")
                    if !self.phase.isConnected {
                        self.teardownConnection(reason: err.localizedDescription, shouldReconnect: true)
                    }
                }
            }
        }
    }
}
