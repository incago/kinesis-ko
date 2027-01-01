import AppKit
import Combine
import Foundation
import KinesisCore
import OSLog
import simd

@MainActor
enum EnrollmentStage: Equatable {
    case idle, login, pairing
    case working(String)
    case done
    case failed(String)

    var isRunning: Bool { self == .pairing || workingText != nil }
    var workingText: String? { if case .working(let text) = self { return text } else { return nil } }
    var failedText: String? { if case .failed(let message) = self { return message } else { return nil } }
}

/// Where the one-button pair pipeline currently is. `.none` means no pair
/// run is in flight.
@MainActor
enum PairRoute: Equatable {
    case none, scanning, connecting, enrolling
}

struct DialSettings {
    var target: DialTarget
    var sensitivity: Double
    var reversed: Bool

    init(_ key: String, defaults: UserDefaults, fallback: DialTarget) {
        target = defaults.string(forKey: key + "Target").flatMap(DialTarget.init(rawValue:)) ?? fallback
        let value = defaults.double(forKey: key + "Sensitivity")
        sensitivity = (0.5...4).contains(value) ? value : 1
        reversed = defaults.bool(forKey: key + "Reversed")
    }

    func save(_ key: String, defaults: UserDefaults) {
        defaults.set(target.rawValue, forKey: key + "Target")
        defaults.set(sensitivity, forKey: key + "Sensitivity")
        defaults.set(reversed, forKey: key + "Reversed")
    }
}

@MainActor
final class BandModel: ObservableObject {
    let dialTurns = PassthroughSubject<Double, Never>()
    /// No replay or history outside the events page. Include even unmapped and synthetic packets.
    let incomingGestures = PassthroughSubject<BandGesture, Never>()
    @Published private(set) var devices: [BandDevice] = []
    @Published private(set) var discoveredAddresses: Set<String> = []
    @Published var selectedAddress = "" {
        didSet { saveBand(); refreshIdentity(); setAirCursorEnabled(false); loadPointerReach() }
    }
    @Published private(set) var activeMode: ActiveModeStatus = .waiting
    @Published private(set) var phase = "Disconnected"
    @Published private(set) var busy = false
    @Published private(set) var wantsConnection = false
    @Published private(set) var live = false
    @Published private(set) var controlsEnabled = false
    @Published var startsAutomatically = false {
        didSet {
            defaults.set(startsAutomatically, forKey: "startsAutomatically")
            if !startsAutomatically { automaticStartPending = false }
        }
    }
    @Published private(set) var bandHand = BandHand.right
    @Published private(set) var pendingHand: BandHand?
    @Published private(set) var handConfirmed = false
    @Published private(set) var handSettingError: String?
    @Published private(set) var showingSetup = true
    @Published private(set) var accessibilityAllowed = false
    @Published private(set) var hasBandIdentity = false
    @Published private(set) var enrollmentStage: EnrollmentStage = .idle
    @Published private(set) var hasSavedMetaSession = false
    /// The band refused this Mac's stored identity on recent connect attempts.
    @Published private(set) var bandRejectsIdentity = false
    @Published private(set) var pairRoute: PairRoute = .none
    /// The one lowercase failure line shown when a pair run ends badly.
    @Published private(set) var pairFailure: String?
    /// Consecutive pair-flow scans that found nothing.
    @Published private(set) var emptyScans = 0
    /// The stage a failed pair run stopped at, so the surface can mark it.
    @Published private(set) var pairFailedStep: PairStep?
    /// macOS is waiting for the user to accept its Bluetooth pairing request.
    @Published private(set) var awaitingSystemPairing = false
    /// True for a few seconds after a claim lands, for the band page's success beat.
    @Published private(set) var justPaired = false
    @Published private(set) var battery: Int?
    @Published private(set) var lastGesture = "Waiting for a gesture"
    @Published private(set) var lastDirection: SwipeDirection?
    @Published private(set) var gestureCount = 0
    @Published private(set) var totalGestureCount = 0
    @Published private(set) var recognizedGesture: RecognizedGesture?
    @Published private(set) var lastAction = "Controls are paused"
    @Published private(set) var dialFinger: DialFinger?
    var dialEngaged: Bool { dialFinger != nil }
    var activeDial: DialSettings { dialFinger == .middle ? middleDial : indexDial }
    @Published private(set) var pinchedFinger: String?
    // A pinch on the finger bound to the air cursor switch, waiting to be told apart from a click.
    private var switchPending: BandGesture?
    private var switchReleased = false
    private var switchSecondTapUntil: Double?
    private var switchWait: Task<Void, Never>?
    /// Turns handwriting on or off, for a gesture bound to it. Dev builds set it.
    var onToggleHandwriting: (() -> Void)?
    @Published var tapMappings: [TapGesture: MacAction] = [.indexTap: .none, .indexDoubleTap: .playPause, .middleTap: .none, .middleDoubleTap: .mute, .indexHold: .none, .middleHold: .none] {
        didSet {
            cancelDial()
            // Preserve the chosen dial across the first hold assignment on this Mac.
            if oldValue[.middleHold] != tapMappings[.middleHold] {
                middleDial.save("middleDial", defaults: defaults)
            }
            defaults.set(Dictionary(uniqueKeysWithValues: tapMappings.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: "tapMappings")
        }
    }
    @Published var indexDial: DialSettings {
        didSet { indexDial.save("dial", defaults: defaults); cancelDial() }
    }
    @Published var middleDial: DialSettings {
        didSet { middleDial.save("middleDial", defaults: defaults); cancelDial() }
    }
    @Published var error: String?
    @Published var developerMode = false {
        didSet {
            defaults.set(developerMode, forKey: "developerMode")
            if !developerMode { rawEMGEnabled = false; setAirCursorEnabled(false) }
        }
    }
    @Published private(set) var airCursorEnabled = false {
        didSet { if airCursorEnabled != oldValue { updateMotionStreams() } }
    }
    /// The readings page shows orientation, so it needs that stream while it is open.
    @Published private(set) var readingsVisible = false {
        didSet { if readingsVisible != oldValue { updateMotionStreams() } }
    }
    @Published private(set) var cursorRepositioning = false
    /// The cursor page is open. It shows the arm live, so it needs orientation too.
    @Published private(set) var cursorPageVisible = false {
        didSet { if cursorPageVisible != oldValue { updateMotionStreams() } }
    }
    /// While the cursor page is open, 20 times a second: how fast the arm turns, in
    /// degrees a second, smoothed over a quarter second so the picture stays calm.
    @Published private(set) var cursorArmSpeed = 0.0
    private var calmArmSpeed = 0.0
    /// While the cursor page is open, 20 times a second: where the forearm points.
    @Published private(set) var cursorAim: ForearmAim?
    private var cursorLiveAt = (armSpeed: -Double.infinity, aim: -Double.infinity)
    /// Pointer actions tried since the cursor page opened, so it can show them done.
    @Published private(set) var cursorSkills: Set<CursorSkill> = []
    enum CursorSkill: CaseIterable { case click, rightClick, doubleClick, drag }
    /// Points the pointer moves per degree of arm turn, before acceleration.
    @Published var cursorSpeed = PointerReach.standardSpeed {
        didSet { defaults.set(cursorSpeed, forKey: "pointerSpeed") }
    }
    /// How much quick moves speed up: the top acceleration factor.
    @Published var cursorFlickBoost = PointerAcceleration.fastFactor {
        didSet {
            defaults.set(cursorFlickBoost, forKey: "pointerFlickBoost")
            airPointer.tuning.fastFactor = cursorFlickBoost
        }
    }
    static let standardSteadiness = 0.5
    @Published var cursorSteadiness = standardSteadiness {
        didSet {
            defaults.set(cursorSteadiness, forKey: "pointerStillness")
            airPointer.steadiness = cursorSteadiness
        }
    }
    var canUseAirCursor: Bool { developerMode && live && controlsEnabled && handConfirmed && pendingHand == nil && !modelControlsUnavailable }
    /// How far the forearm turns to cross the screen: measured by calibration, or the standard reach.
    @Published private(set) var pointerReach = PointerReach.standard(for: .right) {
        didSet { pointerHome.reset() }
    }
    @Published private(set) var pointerCalibrated = false
    /// Non-nil while the three calibration targets are on screen.
    @Published private(set) var pointerCalibration: PointerCalibration? {
        didSet { if (pointerCalibration == nil) != (oldValue == nil) { updateMotionStreams() } }
    }
    @Published private(set) var pointerCalibrationProblem: String?
    /// The last half second of raw, on-time aim, so a calibration pinch can use the aim from just before it.
    private var recentAims: [(time: Double, aim: ForearmAim)] = []
    private var calibrationPinchDown = false
    private(set) var airPointer = AirPointer()
    private var cursorNeedsAnchor = true
    private var cursorMotionResumesAt = -Double.infinity
    private var cursorLastOrientation = -Double.infinity
    /// The mouse button a pinch is holding down, so moving drags and letting go releases.
    private var heldButton: (button: CGMouseButton, finger: String, clicks: Int)?
    private var lastPress: (time: Double, point: CGPoint, button: CGMouseButton, clicks: Int)?
    /// Two presses this close in time and space are a double-click, as with a trackpad.
    static let doubleClickTime = 0.45
    static let doubleClickDistance = 6.0
    private var cursorTicker: FrameTicker?
    private var cursorPacer: PointerPacer
    private var pointerHome = PointerHome()
    /// Where this app last put the pointer, to notice when the trackpad moves it.
    private var cursorLastPosted: CGPoint?
    private let cursorFrames: CursorFrames
    /// True while the band's data reaches the Mac late: a congested or blocked radio link.
    @Published private(set) var linkCongested = false
    /// Input later than this is never acted on: no click, shortcut, dial step, or pointer move.
    static let lateInput = 0.3
    private var motionDelay = ArrivalDelay()
    private var linkDelay = 0.0
    private var linkDelayAt = -Double.infinity
    private var linkLateSince: Double?
    private var linkOnTimeSince: Double?
    private var lastMotionRestart = -Double.infinity
    private var cursorPressedFingers: Set<String> = []
    private var cursorArmedAt = Double.infinity
    /// The readings page's switch for live EMG. Dev tools hold the stream with
    /// `holdRawEMG(_:_:)` instead, so none of them can turn it off under another.
    @Published var rawEMGEnabled = false {
        didSet {
            guard rawEMGEnabled != oldValue else { return }
            defaults.set(rawEMGEnabled, forKey: "rawEMGEnabled")
            if !rawEMGEnabled { stopRawRecording() }
            applyRawEMG(wasWanted: oldValue || !rawEMGHolders.isEmpty)
        }
    }
    /// Dev tools that need raw sEMG right now. Unlike the switch, a hold survives a
    /// reconnect: a recording keeps its stream after the link drops and returns.
    private(set) var rawEMGHolders: Set<String> = []
    /// Whether the band should stream raw sEMG: the switch is on, or a tool holds it.
    var rawEMGWanted: Bool { rawEMGEnabled || !rawEMGHolders.isEmpty }

    func holdRawEMG(_ holder: String, _ hold: Bool) {
        let wasWanted = rawEMGWanted
        if hold { rawEMGHolders.insert(holder) } else { rawEMGHolders.remove(holder) }
        applyRawEMG(wasWanted: wasWanted)
    }

    private func applyRawEMG(wasWanted: Bool) {
        guard rawEMGWanted != wasWanted else { return }
        let deferringDisable = rawEMGChanging && !rawEMGWanted
        rawEMGError = nil
        rawEMGChanging = live
        do { try connection.setRawEMGEnabled(rawEMGWanted) }
        catch {
            if deferringDisable {
                rawDisablePending = true
            } else {
                rawEMGChanging = false
                rawEMGError = error.localizedDescription
            }
        }
    }
    @Published private(set) var rawEMGActive = false
    @Published private(set) var rawEMGChanging = false
    @Published private(set) var rawEMGError: String?
    let readings = EMGReadings()
    /// Each decoded raw sEMG batch, with when it arrived. Dev tools listen here.
    var rawEMGListeners: [String: (EMGBatch, Double) -> Void] = [:]
    /// Each gyro sample in raw counts, with the band's time in µs and when it arrived.
    var gyroListeners: [String: (SIMD3<Double>, UInt64, Double) -> Void] = [:]
    @Published private(set) var modelCaptureStatus = BandModelCaptureStatus.idle
    @Published var recordingWearingID = "" {
        didSet { defaults.set(recordingWearingID, forKey: "recordingWearingID") }
    }
    var modelCaptureListeners: [String: (BandEvent) -> Void] = [:]
    @Published private(set) var modelRecordingOwner: UUID?
    @Published private(set) var modelRecoveryBands: Set<String> = []
    private var modelCaptureAddress: String?
    var modelRecoveryRequired: Bool {
        if case .connect(let address) = activeOperation { return modelRecoveryBands.contains(address) }
        return modelRecoveryBands.contains(selectedAddress)
    }
    var modelControlsUnavailable: Bool { recoveryProgress?.busy == true || modelRecordingOwner != nil || modelCaptureStatus.active || modelRecoveryRequired }

    func acquireModelRecording(_ owner: UUID) throws {
        guard !modelControlsUnavailable else { throw KinesisError(message: "finish the band model operation before starting another recording.") }
        modelRecordingOwner = owner
        pause()
        setAirCursorEnabled(false)
    }

    func releaseModelRecording(_ owner: UUID) {
        if modelRecordingOwner == owner { modelRecordingOwner = nil }
    }

    private func saveModelRecovery(_ bands: Set<String>) throws {
        let key = "modelRecoveryBands"
        defaults.set(bands.sorted(), forKey: key)
        // Flush the marker before issuing a band write: a process crash must
        // not lose the only record of an unfinished model switch.
        guard defaults.synchronize() else {
            defaults.set(modelRecoveryBands.sorted(), forKey: key)
            throw KinesisError(message: "couldn’t save the band’s recovery state.")
        }
        modelRecoveryBands = bands
    }

    func setModelCaptureEnabled(_ enabled: Bool) throws {
        guard !enabled || (live && developerMode) else {
            throw KinesisError(message: "connect the band and turn on developer mode first.")
        }
        if enabled {
            guard !modelCaptureStatus.active, !modelRecoveryRequired,
                  case .connect(let address) = activeOperation else {
                throw KinesisError(message: "restore the band’s normal mode before starting another recording.")
            }
            let before = modelRecoveryBands
            try saveModelRecovery(before.union([address]))
            modelCaptureAddress = address
            pause()
            setAirCursorEnabled(false)
            do {
                try connection.setModelCaptureEnabled(true)
            } catch {
                // Nothing was written to the band: no recovery is owed.
                try? saveModelRecovery(before)
                modelCaptureAddress = nil
                throw error
            }
            modelCaptureStatus = .init(phase: .preparing, message: "checking the band model…")
            return
        }
        try connection.setModelCaptureEnabled(enabled)
        if enabled { modelCaptureStatus = .init(phase: .preparing, message: "checking the band model…") }
    }

    private func recoverModelIfNeeded(address: String) {
        guard modelRecoveryBands.contains(address), !modelCaptureStatus.active else { return }
        modelCaptureAddress = address
        pause()
        setAirCursorEnabled(false)
        do {
            try connection.recoverNormalModelMode()
            modelCaptureStatus = .init(phase: .restoring, message: "recovering the band’s normal mode…")
        } catch {
            modelCaptureStatus = .init(phase: .finished, message: "normal band mode needs recovery", problem: error.localizedDescription)
            self.error = "normal band mode could not be verified. reconnect to retry."
        }
    }
    let motion = MotionReadings()
    var rawEMGFrames: Int { readings.frames }
    var rawEMGBytes: Int { readings.bytes }
    @Published private(set) var rawEMGRate = 0.0
    @Published private(set) var rawEMGSampleRate = 0.0
    @Published private(set) var rawEMGByteRate = 0.0
    @Published private(set) var rawRecordingURL: URL?
    @Published private(set) var rawRecordedFrames = 0
    /// One lowercase line in the connection surface when a subscription was
    /// acknowledged but no data frames followed.
    @Published private(set) var streamHint: String?
    @Published var mappings: [SwipeDirection: MacAction] = [.left: .previousDesktop, .right: .nextDesktop, .up: .missionControl, .down: .dismiss] {
        didSet {
            defaults.set(Dictionary(uniqueKeysWithValues: mappings.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: "swipeMappings")
        }
    }

    private let clock: () -> Double
    private let defaults: UserDefaults
    private let connection: any BandConnection
    private let controls: any MacControls
    private let pairClient: @Sendable (MetaSession) -> any BandPairClient
    @Published private(set) var backedUp = false
    @Published private(set) var protectionResult: Bool?
    @Published private(set) var otaChecks: [RecoveryItem: FileVerification] = [:]
    @Published private(set) var recoveryDetails: RecoveryDetails?
    private func resetOTAReport() {
        recoveryDetails = nil
        otaChecks = [:]
        otaReport = []
    }
    @Published private(set) var otaReport: [String] = []
    @Published private(set) var recoveryProgress: RecoveryProgress?
    @Published private(set) var previousFirmware: String?
    @Published private(set) var connectionGestureBase = 0
    @Published private(set) var connectionID = UUID()
    private var protectedKey: String { "protectedBand." + selectedAddress }
    var protectedPairing: Bool {
        !selectedAddress.isEmpty && (hasBandIdentity || backedUp || defaults.bool(forKey: protectedKey))
    }

    func backupIdentity() {
        guard live, hasBandIdentity, !bandRejectsIdentity, !backedUp else { return }
        do {
            try BandIdentity.backup(selectedAddress)
            backedUp = true
            protectionResult = true
        } catch { protectionResult = false }
    }

    func restoreIdentity() {
        guard !busy, !live, !wantsConnection, backedUp, !pairInProgress else { return }
        do {
            try BandIdentity.restoreMissing(selectedAddress)
            refreshIdentity()
            protectionResult = true
        } catch { protectionResult = false }
    }

    func readLocalStatus() {
        guard live, !queryingOTA, recoveryProgress?.busy != true, !modelControlsUnavailable, pendingHand == nil else { return }
        localStatusFailed = false
        firmwareStatus = nil
        queryingOTA = true
        do { try connection.queryFirmwareStatus() } catch { queryingOTA = false; localStatusFailed = true }
    }

    private var updateActivity: NSObjectProtocol?
    private var installTask: Task<Void, Never>?
    private var pendingInstallKey: String { "waitingFor1107599527." + selectedAddress }
    var updatePowerOK: Bool { (battery ?? 0) >= 50 && (charging == true || battery == 100) }
    var updateReady: Bool {
        live && wantsConnection && updatePowerOK && !selectedAddress.isEmpty && hasBandIdentity && backedUp
            && !bandRejectsIdentity && !rawEMGWanted && !rawEMGActive && !rawEMGChanging
            && !modelControlsUnavailable && pendingHand == nil && !queryingOTA && firmwareCheck != .checking
            && recoveryProgress?.busy != true && firmwareDevice?.software == "770435744" && firmwareStatus?.installAction != nil
            && !defaults.bool(forKey: pendingInstallKey) && installTask == nil
    }

    func confirmUpdate(package: VerifiedUpdate, expected: FirmwareStatus, session: UUID, action: InstallAction) {
        guard updateReady, session == connectionID, firmwareStatus == expected,
              expected.permits(action), let device = firmwareDevice else { return }
        let address = selectedAddress
        resetOTAReport()
        recoveryProgress = .checking
        installTask = Task { [weak self] in
            guard let self else { return }
            defer { if session == connectionID { installTask = nil } }
            do {
                guard BandIdentity.matchesBackup(address) else { throw KinesisError(message: "Backup mismatch") }
                var wrapped: Data?
                if expected.needsUpdateKey {
                    guard let login = sessionStore.restoreSession() else { throw KinesisError(message: "Meta login required") }
                    wrapped = try await FirmwareCheck.updateKey(for: device, session: login)
                }
                try Task.checkCancellation()
                guard live, wantsConnection, session == connectionID, selectedAddress == address, updatePowerOK,
                      firmwareDevice?.serial == device.serial, firmwareStatus == expected, !rawEMGWanted,
                      !rawEMGActive, pendingHand == nil, BandIdentity.matchesBackup(address) else {
                    throw KinesisError(message: "Connection changed")
                }
                try connection.beginUpdate(action, expected: expected, package: package, wrapped: wrapped)
                firmwareStatus = nil
                updateActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                                       reason: "Kinesis firmware transfer")
            } catch {
                if session == connectionID && !Task.isCancelled { recoveryProgress = .stopped }
            }
        }
    }

    private func finishUpdateActivity() {
        installTask?.cancel()
        installTask = nil
        if let updateActivity { ProcessInfo.processInfo.endActivity(updateActivity) }
        updateActivity = nil
    }

    func verifyFiles(modelOnly: Bool = false) {
        guard live, !queryingOTA, !modelControlsUnavailable, let status = firmwareStatus, status.canVerifyPair else { return }
        do {
            try connection.verifyFiles(status, modelOnly: modelOnly)
            resetOTAReport()
            recoveryProgress = .checking
        } catch { recoveryProgress = .stopped }
    }

    func recoverTransfer(file: RecoveryFile?, expected: FirmwareStatus, session: UUID) {
        guard live, connectionID == session, hasBandIdentity, backedUp, !modelControlsUnavailable,
              !defaults.bool(forKey: pendingInstallKey),
              !queryingOTA, recoveryProgress?.busy != true, firmwareStatus == expected,
              file == nil ? expected.canCancel : expected.canResume else { return }
        do {
            try connection.recoverTransfer(status: expected, file: file)
            resetOTAReport()
            recoveryProgress = .checking
        } catch { recoveryProgress = .stopped }
        firmwareStatus = nil
    }

    private func diagnoseConnection() {
        resetOTAReport()
        connectionID = UUID()
        connectionGestureBase = gestureCount
        previousFirmware = nil
        guard let version = connection.firmwareDevice?.software, !selectedAddress.isEmpty else { return }
        if defaults.bool(forKey: pendingInstallKey) {
            recoveryProgress = version == String(RecoveryFile.version) ? .installed : .unconfirmed
            if recoveryProgress == .installed { defaults.removeObject(forKey: pendingInstallKey) }
        }
        let key = "lastFirmware." + selectedAddress
        if let old = defaults.string(forKey: key), old != version { previousFirmware = old }
        defaults.set(version, forKey: key)
    }

    @Published private(set) var firmwareCheck = FirmwareCheck.Result.idle
    @Published private(set) var firmwareStatus: FirmwareStatus?
    @Published private(set) var localStatusFailed = false
    @Published private(set) var queryingOTA = false
    private var firmwareTask: Task<Void, Never>?
    var firmwareDevice: FirmwareDevice? { live ? connection.firmwareDevice : nil }

    private func clearFirmwareCheck() {
        localStatusFailed = false
        firmwareTask?.cancel()
        firmwareTask = nil
        firmwareCheck = .idle
        queryingOTA = false
        firmwareStatus = nil
    }

    func checkFirmware() {
        guard live, recoveryProgress?.busy != true, !queryingOTA, firmwareCheck != .checking, !modelControlsUnavailable, pendingHand == nil else { return }
        clearFirmwareCheck()
        queryingOTA = true
        do { try connection.queryFirmwareStatus() } catch { queryingOTA = false; localStatusFailed = true }
        guard let device = firmwareDevice else { firmwareCheck = .unavailable; return }
        firmwareCheck = .checking
        firmwareTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            guard let login = self?.sessionStore.restoreSession() else {
                self?.firmwareCheck = .noSession
                return
            }
            let result = await FirmwareCheck.check(device, session: login)
            guard !Task.isCancelled else { return }
            self?.firmwareCheck = result
        }
    }

    private let sessionStore: any MetaSessionStoring
    private var enrollSession: MetaSession?
    /// Set when a ceremony HTTP step failed with an auth-class error; the
    /// login sheet appears once the connection has wound down.
    private var pendingRelogin = false
    private var connectRejections = 0
    private var pairReconnectOnly = false
    private var activeOperation: BandOperation?
    private var router = GestureRouter()
    private var gate = ActionGate()
    private var dialGate = ActionGate(minimumInterval: 0)
    private var dialRouter = DialRouter()
    private var dialArmed = false
    private var pinchActions = PinchActions()
    private var heartbeat: Double?
    @Published private(set) var charging: Bool?
    private var started = 0.0
    private var retry: Task<Void, Never>?
    private var scanPending = false
    private var claimedThisRun = false
    private var celebration: Task<Void, Never>?
    private var ticker: AnyCancellable?
    private var sleepObserver: AnyCancellable?
    private var wakeObserver: AnyCancellable?
    private var sleeping = false
    private var quitting = false
    private var automaticStartPending = false
    private var retries = 0
    private let connectionLog = Logger(.disabled)
    private var metricsAt = 0.0
    private var maxDeliveryDelay = 0.0
    private var maxInputGap = 0.0
    /// When the subscription acknowledgement arrived, waiting for the first frame.
    private var subscribedAt: Double?
    private var lastSensorAt: Double?
    private var sensorHealthySince: Double?
    // Carry this budget across reconnects. An off-wrist band must not loop just
    // because status replies continue while sensors are asleep.
    private var sensorRecoveryUsed = false
    private var sensorRecoveryPending = false
    private var rateAt = 0.0
    private var rateFrames = 0
    private var rateSamples = 0
    private var rateBytes = 0
    private var recorder: RawEMGRecorder?
    private var rawDisablePending = false
    private var recordingTask: Task<Void, Never>?
    private var recordingID = UUID()
    private var pendingRawLines: [String] = []
    private let rawTimestamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let hexNibbles = Array("0123456789abcdef".map(String.init))

    var bandName: String { devices.first { $0.address == selectedAddress }?.name ?? "Neural Band" }
    enum ChargeState { case unknown, onBattery, charging, full
        var isCharging: Bool { self == .charging }
    }
    var chargeState: ChargeState {
        if charging == true { return .charging }
        if battery == 100 { return .full }
        return charging == false ? .onBattery : .unknown
    }
    var canScan: Bool { !quitting && !sleeping && (!busy || wantsConnection) }
    var canChangeHand: Bool { live && handConfirmed && pendingHand == nil && !modelControlsUnavailable }
    var handSettingStatus: String {
        if let handSettingError { return handSettingError }
        if pendingHand != nil { return "switching hands…" }
        if !live { return "connect your band to choose a hand." }
        if !handConfirmed { return "checking your band’s hand…" }
        return "\(bandHand.rawValue) hand · confirmed by your band"
    }

    /// The band page's two-action model: everything that isn't a usable
    /// paired band funnels into the one "pair band" action. Pairing surfaces
    /// hide while the band is connected, busy, or streaming.
    var showsPairAction: Bool {
        if pairRoute != .none || enrollmentStage != .idle || pairFailure != nil { return true }
        guard !busy, !live, !controlsEnabled else { return false }
        return selectedAddress.isEmpty || !hasBandIdentity || bandRejectsIdentity
    }

    var pairInProgress: Bool { pairRoute != .none }

    var canPair: Bool { !busy && !quitting && !sleeping && enrollmentStage == .idle }

    /// Inline progress shown next to the pair button.
    var pairProgressText: String? {
        switch pairRoute {
        case .none: return nil
        case .scanning: return "finding your band…"
        case .connecting: return "connecting to your band…"
        case .enrolling:
            if enrollmentStage == .login { return nil }
            return enrollmentStage.workingText.map { $0 + "…" } ?? "claiming your band…"
        }
    }

    /// The hold-button hint shows while a claim-needing pair run scans, and
    /// stays up once scans have come up empty twice in a row.
    var showsHoldHint: Bool { pairRoute == .scanning || emptyScans >= 2 }

    func deviceLabel(_ device: BandDevice) -> String {
        let status: String
        if device.address == selectedAddress && live {
            status = "connected"
        } else {
            status = discoveredAddresses.contains(device.address) ? "found in scan" : "remembered"
        }
        let duplicateName = devices.contains { $0.address != device.address && $0.name == device.name }
        return "\(device.name) · \(status)" + (duplicateName ? " · \(device.address)" : "")
    }

    init(defaults: UserDefaults = .standard,
         connection: any BandConnection = NativeBandConnection(),
         controls: any MacControls = MacShortcuts(),
         workspaceNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
         pairClient: @escaping @Sendable (MetaSession) -> any BandPairClient = { MetaPairClient(session: $0) },
         sessionStore: any MetaSessionStoring = MetaSessionStore(),
         clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
         cursorPacing: Double = PointerPacer.playbackSeconds,
         cursorFrames: CursorFrames = .display,
         cursorTuning: AirPointer.Tuning = .init()) {
        indexDial = DialSettings("dial", defaults: defaults, fallback: .volume)
        let savedHold = defaults.dictionary(forKey: "tapMappings")?["middleHold"] as? String
        let hasHold = (savedHold.flatMap(MacAction.init(rawValue:)) ?? .none) != .none
        middleDial = DialSettings("middleDial", defaults: defaults, fallback: hasHold ? .none : .scroll)
        self.clock = clock
        cursorPacer = PointerPacer(seconds: cursorPacing)
        self.cursorFrames = cursorFrames
        airPointer.tuning = cursorTuning
        self.defaults = defaults
        let wearingID = defaults.string(forKey: "recordingWearingID") ?? UUID().uuidString
        recordingWearingID = wearingID
        defaults.set(wearingID, forKey: "recordingWearingID")
        modelRecoveryBands = Set(defaults.stringArray(forKey: "modelRecoveryBands") ?? [])
        self.started = clock()
        self.metricsAt = clock()
        self.connection = connection
        self.controls = controls
        self.pairClient = pairClient
        self.sessionStore = sessionStore
        accessibilityAllowed = controls.trusted
        hasSavedMetaSession = sessionStore.hasSavedSession()
        startsAutomatically = defaults.bool(forKey: "startsAutomatically")
        developerMode = defaults.bool(forKey: "developerMode")
        let speed = defaults.double(forKey: "pointerSpeed")
        if PointerReach.speeds.contains(speed) {
            cursorSpeed = speed
        } else {
            // Before speed, a sensitivity multiplied a scale per display.
            let sensitivity = defaults.double(forKey: "pointerSensitivity")
            if (0.25...4).contains(sensitivity) {
                cursorSpeed = min(PointerReach.speeds.upperBound, max(PointerReach.speeds.lowerBound, PointerReach.standardSpeed * sensitivity))
            }
        }
        let boost = defaults.double(forKey: "pointerFlickBoost")
        if PointerAcceleration.flickBoosts.contains(boost) {
            cursorFlickBoost = boost
            airPointer.tuning.fastFactor = boost
        }
        if defaults.object(forKey: "pointerStillness") != nil {
            let steadiness = defaults.double(forKey: "pointerStillness")
            if (0...1).contains(steadiness) { cursorSteadiness = steadiness }
        }
        airPointer.steadiness = cursorSteadiness
        rawEMGEnabled = developerMode && defaults.bool(forKey: "rawEMGEnabled")
        try? connection.setRawEMGEnabled(rawEMGWanted)
        bandHand = BandHand(rawValue: defaults.string(forKey: "bandHand") ?? "") ?? .right
        showingSetup = !defaults.bool(forKey: "setupCompleted")
        if let data = defaults.data(forKey: "band"),
           let band = try? JSONDecoder().decode(BandDevice.self, from: data) {
            devices = [band]
            selectedAddress = band.address
        }
        if let saved = defaults.dictionary(forKey: "swipeMappings") as? [String: String] {
            for (key, value) in saved {
                if let direction = SwipeDirection(rawValue: key), let action = MacAction(rawValue: value) {
                    mappings[direction] = action
                }
            }
        }
        if let saved = defaults.dictionary(forKey: "tapMappings") as? [String: String] {
            for (key, value) in saved {
                if let tap = TapGesture(rawValue: key), let action = MacAction(rawValue: value) { tapMappings[tap] = action }
            }
        }
        refreshIdentity()
        // Observers don't run during init, so apply what they would have.
        loadPointerReach()
        updateMotionStreams()
        ticker = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        sleepObserver = workspaceNotifications.publisher(for: NSWorkspace.willSleepNotification).sink { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.sleeping = true
                self.retry?.cancel()
                self.scanPending = false
                self.live = false
                self.suspendActions()
                self.connection.stop()
            }
        }
        wakeObserver = workspaceNotifications.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.sleeping = false
                if !self.busy {
                    if self.wantsConnection { self.scheduleReconnect() }
                    else { self.phase = "Disconnected" }
                }
            }
        }
    }

    private func saveBand() {
        if selectedAddress.isEmpty {
            defaults.removeObject(forKey: "band")
            return
        }
        guard let band = devices.first(where: { $0.address == selectedAddress }),
              let data = try? JSONEncoder().encode(band) else { return }
        defaults.set(data, forKey: "band")
    }

    func scan() {
        startScan(registrationSource: nil)
    }

    private func startScan(registrationSource: String?) {
        guard canScan else { return }
        disconnect()
        if busy {
            self.registrationScanSource = registrationSource
            scanPending = true
            phase = "Disconnecting before scan…"
        } else {
            run(.scan, registrationSource: registrationSource)
        }
    }

    // Discovery never moves credentials. The new peripheral uses its own keychain account.
    nonisolated static func replacement(for old: BandDevice, among found: [BandDevice]) -> BandDevice? {
        let matches = found.filter { $0.name.caseInsensitiveCompare(old.name) == .orderedSame }
        guard old.name.lowercased().hasPrefix("meta band "), matches.count == 1,
              let candidate = matches.first, let id = UUID(uuidString: candidate.address),
              let previous = UUID(uuidString: old.address), id != previous else { return nil }
        return candidate
    }

    var canChangePeripheral: Bool {
        !busy && !live && !wantsConnection && !pairInProgress && enrollmentStage == .idle && !quitting && !sleeping
    }

    var replacementDevice: BandDevice? {
        guard canChangePeripheral, protectedPairing, hasBandIdentity || backedUp,
              let old = devices.first(where: { $0.address == selectedAddress }) else { return nil }
        return Self.replacement(for: old, among: devices.filter { discoveredAddresses.contains($0.address) })
    }

    var previousPeripheral: BandDevice? {
        guard let data = defaults.data(forKey: "previousPeripheral." + selectedAddress) else { return nil }
        return try? JSONDecoder().decode(BandDevice.self, from: data)
    }

    func reconnectDiscovered(_ candidate: BandDevice) {
        guard candidate == replacementDevice, hasBandIdentity,
              let target = UUID(uuidString: candidate.address),
              let native = connection as? NativeBandConnection else { return }
        guard BandIdentity.exists(for: selectedAddress) else {
            error = "이 Mac에 저장된 기존 등록 키에 접근할 수 없습니다."
            return
        }
        native.useDiscoveredPeripheral(target, for: selectedAddress)
        connect()
    }

    var canExportKey: Bool {
        live && hasBandIdentity && !bandRejectsIdentity && !pairInProgress && !quitting && !sleeping
    }

    var usingImportedKey: Bool {
        defaults.string(forKey: BandReconnect.hint(selectedAddress)) != nil
    }

    func importKey(_ archive: BandKeyArchive, expected: String,
                   store: (BandKeyArchive, String) throws -> String = BandIdentity.storeImport) throws {
        guard canChangePeripheral, selectedAddress == expected, UUID(uuidString: expected) != nil,
              let old = devices.first(where: { $0.address == expected }),
              old.name.caseInsensitiveCompare(archive.name) == .orderedSame,
              let local = BandReconnect.localTarget(expected, defaults: defaults) else {
            throw BandKeyArchive.Failure.mismatch
        }
        let matches = devices.filter {
            discoveredAddresses.contains($0.address) && $0.name.caseInsensitiveCompare(archive.name) == .orderedSame
        }
        guard matches.count <= 1 else { throw BandKeyArchive.Failure.mismatch }
        let target = matches.first.flatMap { UUID(uuidString: $0.address) } ?? local
        let previous = try JSONEncoder().encode(old)
        let account = try store(archive, expected)
        guard account != expected else {
            refreshIdentity()
            return
        }
        defaults.set(previous, forKey: "previousPeripheral." + account)
        defaults.set(target.uuidString, forKey: BandReconnect.hint(account))
        defaults.set(true, forKey: "protectedBand." + account)
        selectPeripheral(BandDevice(address: account, name: old.name))
    }

    func registerReplacement(_ candidate: BandDevice) {
        guard backedUp, candidate == replacementDevice, let old = devices.first(where: { $0.address == selectedAddress }),
              let data = try? JSONEncoder().encode(old) else { return }
        defaults.set(data, forKey: "previousPeripheral." + candidate.address)
        selectPeripheral(candidate)
        pairBand()
    }

    func returnToPreviousPeripheral() {
        guard canChangePeripheral, let old = previousPeripheral else { return }
        selectPeripheral(old)
    }

    private func selectPeripheral(_ band: BandDevice) {
        disconnect()
        devices = [band]
        discoveredAddresses.removeAll()
        selectedAddress = band.address
        pairFailure = nil
        pairFailedStep = nil
        error = nil
        battery = nil
        charging = nil
        clearFirmwareCheck()
    }

    func forgetBand() {
        guard !selectedAddress.isEmpty, !quitting else { return }
        disconnect()
        defaults.removeObject(forKey: BandReconnect.key(selectedAddress))
        selectedAddress = ""
        devices.removeAll()
        discoveredAddresses.removeAll()
        battery = nil
        charging = nil
        error = nil
    }

    func refreshIdentity() {
        hasBandIdentity = !selectedAddress.isEmpty && BandIdentity.exists(for: selectedAddress)
        backedUp = BandIdentity.hasSnapshot(selectedAddress)
        protectionResult = nil
        if hasBandIdentity || backedUp { defaults.set(true, forKey: protectedKey) }
        // A different band or a restored identity makes past rejections stale.
        bandRejectsIdentity = false
        connectRejections = 0
    }

    /// The band page's low-emphasis reset: one confirmed step clears the
    /// remembered band, its stored identity, and the Meta session. The band
    /// stays enrolled server-side; pairing again rebinds it.
    /// A clean slate on Kinesis's side: the band, its key, and the Meta sign-in. Two things
    /// stay out of reach, and the reminder names them: the band's own claim, and this Mac's
    /// Bluetooth entry. No call removes that entry. The unpublished IOBluetooth one reports
    /// success for the band and leaves the entry where it is.
    func forgetEverything() {
        cancelEnrollment()
        stopRawRecording()
        let address = selectedAddress
        if !address.isEmpty { forgetBand() }
        defaults.removeObject(forKey: BandReconnect.hint(address))
        defaults.removeObject(forKey: "previousPeripheral." + address)
        BandIdentity.delete(for: address)
        defaults.removeObject(forKey: "protectedBand." + address)
        defaults.removeObject(forKey: "lastFirmware." + address)
        sessionStore.deleteSession()
        hasSavedMetaSession = false
        pairFailure = nil
        pairFailedStep = nil
        emptyScans = 0
        celebration?.cancel()
        justPaired = false
        connectionLog.notice("Forgot the band, its identity, and the Meta session")
    }

    /// The privacy escape hatch beside the pairing progress: drops the saved
    /// session so the band can bind to a different account. With a ceremony
    /// in flight it winds the connection down and asks for one fresh sign-in;
    /// otherwise the next pair press starts at the sign-in sheet.
    func switchMetaAccount() {
        sessionStore.deleteSession()
        hasSavedMetaSession = false
        pendingRelogin = false
        guard enrollmentStage.isRunning else { return }
        enrollmentStage = .login
        connection.stop()
        connectionLog.notice("Switching Meta accounts; asking for a fresh sign-in")
    }

    // MARK: pairing

    /// The pairing surface reads only this value.
    var pairing: PairingPresentation {
        PairingPresentation(PairingInput(
            route: pairRoute, stage: enrollmentStage, failure: pairFailure, failedStep: pairFailedStep,
            emptyScans: emptyScans, hasRememberedBand: !selectedAddress.isEmpty,
            bandName: selectedAddress.isEmpty ? nil : bandName, identityRejected: hasBandIdentity && bandRejectsIdentity,
            claimedThisRun: claimedThisRun || pairReconnectOnly, awaitingSystemPairing: awaitingSystemPairing,
            hasSavedSession: hasSavedMetaSession, canPair: canPair))
    }

    // Registration retries must not reuse a peripheral cached before macOS
    // forgot the pairing. A standalone scan never starts ownership on its own.
    var canRescanForRegistration: Bool {
        // An automatic retry may be connecting or waiting for its next timer.
        // Either can be stopped by startScan without cancelling a pairing run.
        canScan && !live && !pairInProgress && enrollmentStage == .idle
            && !selectedAddress.isEmpty && !protectedPairing && pairFailedStep != .ready
    }

    @Published private(set) var registrationScanSource: String?
    private var scannedBands: [BandDevice] = []

    func rescanForRegistration() {
        guard canRescanForRegistration else { return }
        pairFailure = nil
        pairFailedStep = nil
        startScan(registrationSource: selectedAddress)
    }

    var registrationMatches: [BandDevice] {
        guard canRescanForRegistration, registrationScanSource == selectedAddress else { return [] }
        return scannedBands.filter { $0.name.caseInsensitiveCompare(bandName) == .orderedSame }
    }

    func cancelRegistrationScan() {
        guard registrationScanSource != nil else { return }
        scanPending = false
        if case .scan = activeOperation { disconnect() }
        registrationScanSource = nil
        scannedBands = []
    }

    @discardableResult
    func registerScannedBand(_ band: BandDevice) -> Bool {
        guard registrationMatches == [band], UUID(uuidString: band.address) != nil,
              !defaults.bool(forKey: "protectedBand." + band.address),
              BandIdentity.canEnrollNewIdentity(band.address) else { return false }
        registrationScanSource = nil
        selectPeripheral(band)
        pairBand()
        return true
    }

    /// Stops a pair run at any stage. A run that never reached the band just ends.
    func cancelPairing() {
        guard pairRoute != .none || enrollmentStage != .idle else { return }
        if enrollmentStage != .idle { cancelEnrollment() }
        pairRoute = .none
        claimedThisRun = false
        disconnect()
    }

    /// Only new, unprotected bands may enter enrollment.
    func pairBand() {
        guard !busy, !quitting, !sleeping, enrollmentStage == .idle else { return }
        if protectedPairing && !hasBandIdentity {
            failPair("Restore the saved identity before reconnecting.", at: .ready)
            return
        }
        pairReconnectOnly = protectedPairing || (!selectedAddress.isEmpty && pairFailedStep == .ready)
        disconnect()
        error = nil
        pairFailure = nil
        pairFailedStep = nil
        claimedThisRun = false
        pendingRelogin = false
        if pairReconnectOnly {
            startPairConnect()
        } else if selectedAddress.isEmpty {
            pairRoute = .scanning
            run(.scan)
        } else if BandIdentity.exists(for: selectedAddress) {
            startPairConnect()
        } else {
            startPairEnrollment()
        }
    }

    private func startPairConnect() {
        pairRoute = .connecting
        enrollmentStage = .idle
        run(.connect(selectedAddress))
    }

    private func startPairEnrollment() {
        guard !protectedPairing else { startPairConnect(); return }
        pairRoute = .enrolling
        // A saved session claims the band straight away; only its absence
        // opens the sign-in sheet.
        if let session = sessionStore.restoreSession() {
            startEnrollment(with: session)
        } else {
            enrollmentStage = .login
        }
    }

    /// Once a band is on record, its stored identity decides the route: trust
    /// unlocks an enrolled band, anything else runs the ownership ceremony.
    private func routeForSelectedBand() {
        if BandIdentity.exists(for: selectedAddress) {
            startPairConnect()
        } else {
            startPairEnrollment()
        }
    }

    private func startEnrollment(with session: MetaSession) {
        guard !protectedPairing, !BandIdentity.exists(for: selectedAddress), !BandIdentity.hasSnapshot(selectedAddress) else {
            pairRoute = .none
            failPair("Existing pairing protected", at: .ready)
            return
        }
        enrollSession = session
        let target = selectedAddress.isEmpty ? nil : selectedAddress
        run(.enroll(target))
        enrollmentStage = .pairing
    }

    /// Called after the Meta sign-in sheet returns a user session. The session
    /// persists for future enrollments; claiming starts immediately.
    func enroll(session: MetaSession) {
        guard enrollmentStage == .login else { return }
        sessionStore.saveSession(session)
        hasSavedMetaSession = true
        startEnrollment(with: session)
    }

    func cancelEnrollment() {
        guard enrollmentStage != .idle else { return }
        let running = enrollmentStage.isRunning
        enrollmentStage = .idle
        enrollSession = nil
        pendingRelogin = false
        pairRoute = .none
        if running { disconnect() }
    }

    func finishEnrollment() {
        claimedThisRun = true
        enrollmentStage = .done
        enrollSession = nil
        disconnect()
        refreshIdentity()
        connectionLog.notice("Band enrollment completed")
    }

    func startAutomatically() {
        guard startsAutomatically, !showingSetup, !selectedAddress.isEmpty else { return }
        automaticStartPending = true
        connect()
    }

    func connect() {
        guard !selectedAddress.isEmpty, !busy, !quitting, !protectedPairing || hasBandIdentity else { return }
        pairFailure = nil
        wantsConnection = true
        retries = 0
        sensorRecoveryUsed = false
        saveBand()
        run(.connect(selectedAddress))
    }

    func disconnect() {
        wantsConnection = false
        scanPending = false
        retry?.cancel()
        retry = nil
        pause()
        live = false
        handConfirmed = false
        pendingHand = nil
        subscribedAt = nil
        streamHint = nil
        phase = busy ? "Disconnecting…" : "Disconnected"
        connection.stop()
    }

    func toggleControls() {
        if controlsEnabled { pause(); return }
        guard !modelControlsUnavailable else { return }
        guard !showingSetup, pendingHand == nil else { return }
        accessibilityAllowed = controls.trusted
        guard accessibilityAllowed else {
            requestAccessibility()
            return
        }
        guard live else { return }
        automaticStartPending = false
        gate.arm(at: clock())
        cancelDial()
        controlsEnabled = true
        error = nil
        lastAction = "Ready for your next gesture"
    }

    func pause() {
        automaticStartPending = false
        suspendActions()
        controlsEnabled = false
        lastAction = "Controls are paused"
    }

    func setAirCursorEnabled(_ enabled: Bool) {
        if !enabled { cancelPointerCalibration(); releaseHeldButton() }
        guard !enabled || (canUseAirCursor && pointerCalibration == nil) else { return }
        guard enabled != airCursorEnabled else { return }
        airCursorEnabled = enabled
        cursorRepositioning = false
        // Start from wherever the pointer is.
        cursorNeedsAnchor = true
        cursorMotionResumesAt = -.infinity
        cursorTicker?.stop()
        cursorTicker = nil
        cursorPacer.clear()
        pointerHome.reset()
        cursorLastPosted = nil
        if enabled {
            // One move per display frame. The orientation arrives at 128 Hz.
            switch cursorFrames {
            case .display: cursorTicker = FrameTicker { [weak self] in self?.flushCursorMovement() }
            case .timer(let interval): cursorTicker = FrameTicker(timerInterval: interval) { [weak self] in self?.flushCursorMovement() }
            case .manual: break
            }
        }
        cursorPressedFingers = Set(pinchedFinger.map { [$0] } ?? [])
        cursorArmedAt = enabled ? clock() : .infinity
        router.reset()
        cancelDial()
        if controlsEnabled { gate.arm(at: clock()) }
        lastAction = enabled ? "Air cursor on · Escape to stop" : "Air cursor off"
    }

    func setCursorRepositioning(_ repositioning: Bool) {
        let active = airCursorEnabled && repositioning
        guard active != cursorRepositioning else { return }
        cursorRepositioning = active
        // The arm was set down somewhere new, like a lifted mouse: that is home now.
        if !active { pointerHome.reset() }
        // Pinches are ignored while Option is down, so a drag could never be let go. End it now.
        if active { releaseHeldButton() }
        cursorPressedFingers.removeAll()
        pinchedFinger = nil
        // Like lifting a mouse: movement while Option is down is dropped.
        steadyCursor(until: clock() + 0.12)
    }

    /// What moves the pointer on each frame.
    enum CursorFrames {
        /// Every refresh of the display under the pointer.
        case display
        /// A timer, for tests written around a fake clock.
        case timer(Double)
        /// Whoever calls `cursorFrame()`, as the pointer lab does to replay at any refresh rate.
        case manual
    }

    /// Records every motion and gesture event to a file, or stops recording. The
    /// orientation stream stays on while it records.
    func setMotionLog(path: String?) {
        if let path { MotionLog.shared.start(at: path) } else { MotionLog.shared.stop() }
        updateMotionStreams()
    }

    /// One display frame, for `CursorFrames.manual`.
    func cursorFrame() {
        flushCursorMovement()
    }

    /// Posts this frame's share of the movement.
    private func flushCursorMovement() {
        let now = clock()
        guard airCursorEnabled, canUseAirCursor, now - cursorLastOrientation <= 0.15 else { cursorPacer.clear(); return }
        guard controls.trusted else { pause(); return }
        guard let movement = airPointer.timedMovement() else { return }
        // A pinch, Option, or the first frame drops what moved meanwhile, like lifting
        // a mouse. The first frame after a hold drops the settling that came with it.
        guard !cursorRepositioning, now >= cursorMotionResumesAt, !cursorNeedsAnchor else {
            if !cursorRepositioning, now >= cursorMotionResumesAt { cursorNeedsAnchor = false }
            cursorPacer.clear()
            return
        }
        // Stillness and acceleration are already in the movement, sample by sample.
        let scale = SIMD2(repeating: cursorSpeed)
        guard let location = controls.cursorLocation else { return }
        // The trackpad moved the pointer: where it is now is home.
        if let last = cursorLastPosted, hypot(location.x - last.x, location.y - last.y) > 2 { pointerHome.reset() }
        let pointer = SIMD2(Double(location.x), Double(location.y)) / scale
        let arm = airPointer.aim.map { pointerReach.screenDegrees(SIMD2($0.azimuth, $0.elevation)) }
        for step in movement {
            var degrees = pointerReach.screenDegrees(step.step)
            if let arm { degrees = pointerHome.adjust(degrees, pointer: pointer, arm: arm, strength: airPointer.tuning.recentering) }
            cursorPacer.add(degrees * scale, at: step.time)
        }
        guard let delta = cursorPacer.take(at: now) else { return }
        do {
            let target = CGPoint(x: location.x + delta.x, y: location.y + delta.y)
            if heldButton != nil { learned(.drag) }
            let posted = try controls.moveCursor(to: target, dragging: heldButton?.button)
            cursorLastPosted = posted
            if let arm {
                let postedDegrees = SIMD2(Double(posted.x), Double(posted.y)) / scale
                if abs(posted.x - target.x) > 0.5 { pointerHome.rehome(axis: 0, pointer: postedDegrees, arm: arm) }
                if abs(posted.y - target.y) > 0.5 { pointerHome.rehome(axis: 1, pointer: postedDegrees, arm: arm) }
            }
        } catch {
            self.error = error.localizedDescription
            pause()
        }
    }


    func selectHand(_ hand: BandHand) {
        guard canChangeHand, hand != bandHand else { return }
        pause()
        router.reset()
        recognizedGesture = nil
        lastDirection = nil
        lastGesture = "Waiting for a gesture"
        pendingHand = hand
        handSettingError = nil
        do {
            try connection.setHandedness(hand)
        } catch {
            pendingHand = nil
            handConfirmed = false
            handSettingError = error.localizedDescription
        }
    }

    func beginSetup() {
        pause()
        showingSetup = true
    }

    func finishSetup(enableControls: Bool = false) {
        showingSetup = false
        defaults.set(true, forKey: "setupCompleted")
        if enableControls { toggleControls() }
    }

    func requestAccessibility() {
        lastAction = "Accessibility access needed"
        error = "Enable Kinesis in Accessibility. If it is already enabled, quit and reopen Kinesis to refresh macOS’s approval."
        controls.requestAccess()
    }

    private func resetDial() {
        dialArmed = false
        dialGate.pause()
        dialRouter.reset()
    }

    private func cancelDial() {
        pinchActions.end(at: clock())
        dialFinger = nil
        resetDial()
    }

    private func suspendActions() {
        setAirCursorEnabled(false)
        gate.pause()
        cancelDial()
        pinchedFinger = nil
    }

    private func run(_ command: BandOperation, registrationSource: String? = nil) {
        guard !busy else { return }
        registrationScanSource = registrationSource
        scannedBands = []
        busy = true
        error = nil
        activeOperation = command
        if case .scan = command {
            phase = "Finding your band…"
            discoveredAddresses.removeAll()
            devices.removeAll { $0.address != selectedAddress }
        } else if case .enroll = command {
            phase = "Enrolling…"
        } else { phase = "Preparing…" }
        live = false
        heartbeat = nil
        airPointer.discard()
        cursorNeedsAnchor = true
        clearFirmwareCheck()
        recoveryProgress = recoveryProgress?.busy == true ? .stopped : nil
        activeMode = .waiting
        motionDelay.reset()
        linkDelay = 0
        linkDelayAt = -.infinity
        linkLateSince = nil
        linkOnTimeSince = nil
        linkCongested = false
        lastSensorAt = nil
        sensorHealthySince = nil
        sensorRecoveryPending = false
        handConfirmed = false
        pendingHand = nil
        handSettingError = nil
        subscribedAt = nil
        streamHint = nil
        charging = nil
        readings.reset()
        motion.reset()
        rawEMGActive = false
        rawEMGChanging = false
        rawDisablePending = false
        rawEMGError = nil
        rawEMGRate = 0
        rawEMGSampleRate = 0
        rawEMGByteRate = 0
        rateAt = clock()
        rateFrames = 0
        rateSamples = 0
        rateBytes = 0
        started = clock()
        router.reset()
        suspendActions()
        do {
            if let native = connection as? NativeBandConnection {
                native.reconnect = nil
                if case .connect(let account) = command, account == selectedAddress, hasBandIdentity, pairRoute == .none || usingImportedKey {
                    native.prepareReconnect(account: account, name: bandName, defaults: defaults) { [weak self] in
                        self?.phase = "Finding your band…"
                    }
                }
            }
            try connection.start(command, onEvent: { [weak self] event in
                self?.receive(event)
            }, onEnd: { [weak self] error in
                self?.connectionEnded(error, operation: command)
            })
        } catch {
            connectionEnded(error, operation: command)
        }
    }

    private func connectionEnded(_ failure: Error?, operation: BandOperation) {
        clearFirmwareCheck()
        finishUpdateActivity()
        if recoveryProgress?.busy == true {
            recoveryProgress = defaults.bool(forKey: pendingInstallKey) ? .unconfirmed : .stopped
        }
        if modelCaptureStatus.active {
            modelCaptureStatus = .init(phase: .finished, message: "band disconnected",
                problem: "recording stopped; normal band mode could not be verified")
            let event = BandEvent(.modelCaptureState(modelCaptureStatus), at: clock())
            for listener in modelCaptureListeners.values { listener(event) }
        }
        // Readings are opt-in again after a dropped session; an unsupported
        // combined subscription must never create a reconnect loop.
        rawEMGEnabled = false
        charging = nil
        rawEMGActive = false
        rawEMGChanging = false
        rawDisablePending = false
        stopRawRecording()
        // While the pair pipeline owns the flow it makes the routing
        // decisions itself; interim failures never reach the error note.
        let routing = pairRoute != .none
        if let failure, !quitting, error == nil, !routing {
            switch operation {
            case .scan:
                registrationScanSource = nil
                error = failure.localizedDescription
            case .connect:
                if wantsConnection {
                    error = failure.localizedDescription
                    noteConnectRejection(failure)
                }
            case .enroll:
                error = failure.localizedDescription
                if enrollmentStage.isRunning { enrollmentStage = .failed(failure.localizedDescription) }
            }
        }
        // An expired session mid-ceremony waits for the connection to wind
        // down, then asks for one sign-in. The ceremony restarts afterwards:
        // its state machine lived in the closed connection.
        if case .enroll = operation, pendingRelogin, !quitting, !routing {
            pendingRelogin = false
            error = nil
            enrollmentStage = .login
        }
        activeOperation = nil
        enrollSession = nil
        awaitingSystemPairing = false
        busy = false
        live = false
        handConfirmed = false
        pendingHand = nil
        suspendActions()
        let shouldScan = scanPending && !quitting && !sleeping
        scanPending = false
        if routing {
            advancePairRoute(failure, operation: operation)
        } else if shouldScan {
            run(.scan, registrationSource: registrationScanSource)
        } else if wantsConnection && !quitting && !sleeping {
            scheduleReconnect()
        } else {
            phase = sleeping ? "Mac is asleep" : "Disconnected"
        }
    }

    /// The pair pipeline's decision after one connection attempt ends.
    private func advancePairRoute(_ failure: Error?, operation: BandOperation) {
        let step = pairing.current
        switch pairRoute {
        case .none:
            break
        case .scanning:
            pairRoute = .none
            if let failure { failPair(failure.localizedDescription, at: step); return }
            guard !selectedAddress.isEmpty else {
                emptyScans += 1
                phase = "Disconnected"
                pairFailure = "no band found. put the band in pairing mode and pair again."
                pairFailedStep = .find
                return
            }
            emptyScans = 0
            routeForSelectedBand()
        case .connecting:
            guard let failure else {
                // The connection stopped without a verdict (a manual stop or
                // a watchdog stall); the run is over either way.
                pairRoute = .none
                return
            }
            pairRoute = .none
            if isIdentityRejection(failure) {
                bandRejectsIdentity = true
                failPair(failure.localizedDescription, at: .find)
            } else {
                failPair(failure.localizedDescription, at: pairReconnectOnly || failure is BandLinkUnavailable ? .ready : step)
            }
        case .enrolling:
            if enrollmentStage == .login { return } // waiting for a sign-in
            if pendingRelogin {
                pendingRelogin = false
                enrollmentStage = .login
                return
            }
            if let failure = failure as? BandLinkUnavailable {
                refreshIdentity()
                pairRoute = .none
                failPair(failure.localizedDescription, at: .ready)
                return
            }
            if let message = enrollmentStage.failedText ?? failure?.localizedDescription {
                pairRoute = .none
                failPair(message, at: step)
                return
            }
            // The ceremony finished and the band streams with its new key;
            // reconnect to settle the band on the fresh identity.
            startPairConnect()
        }
    }

    private func failPair(_ message: String, at step: PairStep?) {
        pairFailure = message.lowercased()
        pairFailedStep = step ?? .find
        claimedThisRun = false
        enrollmentStage = .idle
        phase = "Disconnected"
    }

    private func isIdentityRejection(_ failure: Error) -> Bool {
        failure is BandIdentityMismatchError || failure.localizedDescription.hasPrefix("The band rejected")
    }

    /// Remember when a connect attempt ended with the band refusing this Mac:
    /// the EnableTrust proof was rejected, or the startup kept failing after
    /// the legacy fallback. Used by plain connects; the pair pipeline counts
    /// its own attempts.
    private func noteConnectRejection(_ failure: Error) {
        guard isIdentityRejection(failure) else {
            connectRejections = 0
            return
        }
        connectRejections += 1
        // One legacy-protocol rejection can be a flake; two in a row are not.
        if connectRejections >= 2 {
            bandRejectsIdentity = true
            wantsConnection = false
        }
    }

    /// A successful connect during a pair run: the band is usable, so the
    /// page moves to its paired surface and keeps the connection managed.
    private func completePairing() {
        if claimedThisRun { celebrate() }
        claimedThisRun = false
        pairFailedStep = nil
        pairRoute = .none
        pairFailure = nil
        enrollmentStage = .idle
        wantsConnection = true
        retries = 0
    }

    private func celebrate() {
        celebration?.cancel()
        justPaired = true
        celebration = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.justPaired = false
        }
    }

    private func recognize(_ gesture: RecognizedGesture, at time: Double, now: Double) {
        let action: MacAction
        lastDirection = nil
        switch gesture {
        case .swipe(let direction):
            lastDirection = direction
            action = mappings[direction] ?? .none
        case .tap(let tap): action = tapMappings[tap] ?? .none
        }
        // The bound gesture must still be able to exit handwriting.
        if modelCaptureStatus.active && action == .toggleHandwriting {
            recognizedGesture = gesture
            onToggleHandwriting?()
            return
        }
        if airCursorEnabled { steadyCursor(until: now + 0.12) }
        lastGesture = gesture.label
        recognizedGesture = gesture
        gestureCount += 1
        totalGestureCount += 1
        guard controlsEnabled, action != .none,
              gate.allows(eventTime: time, now: now, live: live, trusted: controls.trusted) else { return }
        dispatch(action)
    }

    private func receive(_ event: BandEvent) {
        let now = clock()
        #if KINESIS_DEV
        MotionLog.shared.record(event)
        #endif
        switch event.payload {
        case .modelCaptureState(let status):
            modelCaptureStatus = status
            if status.phase == .finished, status.restorationVerified, let address = modelCaptureAddress {
                do { try saveModelRecovery(modelRecoveryBands.subtracting([address])); modelCaptureAddress = nil }
                catch { self.error = error.localizedDescription }
            } else if status.phase == .finished, modelRecoveryRequired {
                error = "normal band mode could not be verified. reconnect to retry."
            }
            for listener in modelCaptureListeners.values { listener(event) }
        case .inferenceFrame, .inferenceConfiguration:
            for listener in modelCaptureListeners.values { listener(event) }
        case .devices(let discovered):
            if registrationScanSource != nil {
                scannedBands = discovered
                return
            }
            // Preserve the remembered band if it isn't advertising during this scan.
            let remembered = devices.first { $0.address == selectedAddress }
            discoveredAddresses = Set(discovered.map(\.address))
            devices = discovered
            if let remembered, !devices.contains(where: { $0.address == remembered.address }) { devices.append(remembered) }
            if selectedAddress.isEmpty, let first = discovered.first { selectedAddress = first.address }
            if discovered.isEmpty, pairRoute == .none {
                error = "No band found. Put it in pairing mode, keep it nearby, and try again."
            }
        case .battery(let value):
            battery = value
        case .batteryStatus(let status):
            if let status { battery = status.level }
            charging = status?.charging
        case .handedness(let hand):
            guard wantsConnection, !sleeping else { return }
            bandHand = hand
            loadPointerReach()
            defaults.set(hand.rawValue, forKey: "bandHand")
            handConfirmed = true
            pendingHand = nil
            handSettingError = nil
            if previousFirmware != nil && localStatusFailed { readLocalStatus() }
        case .handednessFailure(let message):
            setAirCursorEnabled(false)
            handConfirmed = false
            pendingHand = nil
            handSettingError = message
        case .recoveryDetails(let details): recoveryDetails = details
        case .otaReport(let report, let checks):
            otaReport = report
            otaChecks = checks
        case .recovery(let progress):
            if progress == .committing { defaults.set(true, forKey: pendingInstallKey) }
            if progress == .restarting {
                let committingSession = connectionID
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(120))
                    guard let self, self.connectionID == committingSession, self.recoveryProgress == .restarting else { return }
                    self.recoveryProgress = .unconfirmed
                    self.finishUpdateActivity()
                }
            }
            if !progress.busy { finishUpdateActivity() }
            if recoveryProgress != progress { recoveryProgress = progress }
        case .firmwareStatus(let result):
            queryingOTA = false
            firmwareStatus = result
            localStatusFailed = result == nil
        case .activeMode(let status): activeMode = status
        case .preparing: phase = "Preparing…"
        case .systemPairingPending:
            awaitingSystemPairing = true
            phase = "Accept the Bluetooth request…"
        case .connected:
            diagnoseConnection()
            phase = "Connected"
            retries = 0
            error = nil
            awaitingSystemPairing = false
            pairFailure = nil
            pairFailedStep = nil
            bandRejectsIdentity = false
            connectRejections = 0
            if heartbeat == nil { subscribedAt = now }
            if case .enroll = activeOperation, enrollmentStage.isRunning {
                // Streams ready after the ceremony: the band now trusts the
                // new key. Finishing winds the ceremony connection down and
                // starts the settling reconnect.
                finishEnrollment()
            } else if case .connect = activeOperation, pairRoute == .connecting {
                completePairing()
            }
            rawEMGChanging = rawEMGWanted
            if case .connect(let address) = activeOperation { recoverModelIfNeeded(address: address) }
            if controlsEnabled { gate.arm(at: now) }
        case .disconnected: live = false; charging = nil; suspendActions()
        case .rawEMGFrame(let payload):
            guard wantsConnection, !sleeping else { return }
            readings.receive(payload, at: now)
            if !rawEMGListeners.isEmpty, let configuration = readings.configuration, configuration.isSupported,
               let batch = try? EMGBatch(payload: payload, configuration: configuration) {
                for listener in rawEMGListeners.values { listener(batch, event.receivedAt) }
            }
            markDataArrived(at: event.receivedAt)
            receivedInput()
            recordRawFrame(payload, at: now)
        case .rawEMGConfiguration(let configuration):
            readings.configure(configuration)
        case .rawEMGState(let active):
            rawDisablePending = false
            rawEMGActive = active
            rawEMGChanging = false
            rawEMGError = nil
            // Developer mode may have been disabled while an enable was in flight.
            if active != rawEMGWanted {
                do {
                    try connection.setRawEMGEnabled(rawEMGWanted)
                    rawEMGChanging = true
                } catch { rawEMGError = error.localizedDescription }
            }
        case .rawEMGFailure(let message):
            rawEMGChanging = false
            rawEMGError = message
            if rawDisablePending {
                rawDisablePending = false
                do {
                    try connection.setRawEMGEnabled(false)
                    rawEMGChanging = true
                } catch { rawEMGError = error.localizedDescription }
            } else if !developerMode {
                error = message
            }
        case .ceremonyStage(let text):
            guard case .enroll = activeOperation, enrollmentStage.isRunning else { return }
            enrollmentStage = .working(text)
        case .ceremonyHTTP(let request):
            guard case .enroll = activeOperation, enrollmentStage.isRunning else { return }
            performCeremony(request)
        case .heartbeat:
            if abs(now - event.receivedAt) < 0.6 { receivedInput() }
        case .dataSeen:
            markDataArrived(at: event.receivedAt)
        case .gesture(let message):
            guard wantsConnection, !sleeping else { return }
            incomingGestures.send(message)
            guard now - message.receivedAt <= 0.35, now - message.receivedAt >= -0.1 else { return }
            markDataArrived(at: message.receivedAt)
            receivedInput()
            guard pendingHand == nil else { return }
            // Gestures share one pipe with motion, so they are exactly as late as the
            // motion around them. A pinch from seconds ago must not click now.
            if linkIsLate(at: now) {
                cancelDial()
                if heldButton?.finger == message.finger { releaseHeldButton() }
                // Forget this finger's pinch too: a dropped release would otherwise swallow the next press.
                cursorPressedFingers.remove(message.finger)
                if pinchedFinger == message.finger { pinchedFinger = nil }
                connectionLog.notice("Dropped a \(message.finger, privacy: .public) \(message.action, privacy: .public) that arrived \(self.linkDelay, privacy: .public)s late")
                return
            }
            if pointerCalibration != nil {
                receiveCalibrationGesture(message, now: now)
                return
            }
            if let label = message.gestureLabel, lastGesture != label { lastGesture = label }
            if airCursorEnabled {
                guard !cursorRepositioning else { return }
                if message.finger != "thumb" {
                    if !holdForCursorSwitch(message, now: now) { receiveCursorGesture(message, now: now) }
                    return
                }
            }
            if !message.synthetic, ["index", "middle"].contains(message.finger) {
                let finger = message.finger
                if message.isRelease {
                    if pinchedFinger == finger { pinchedFinger = nil }
                } else if message.isPress || message.action == "hold" || message.derivedAction == "buttonHold" {
                    if pinchedFinger != finger { pinchedFinger = finger }
                }
            }
            let candidate = router.gesture(from: message, now: now)
            let dial = message.finger == "middle" ? middleDial : indexDial
            guard let gesture = pinchActions.resolve(candidate, message: message,
                dialEnabled: dial.target != .none && !modelCaptureStatus.active, now: now) else { return }
            recognize(gesture, at: message.receivedAt, now: now)
        case .dialState(let finger):
            guard !airCursorEnabled, pointerCalibration == nil, !modelControlsUnavailable,
                  live, pendingHand == nil, abs(now - event.receivedAt) <= 0.35, !linkIsLate(at: now),
                  let finger else { cancelDial(); return }
            resetDial()
            if finger == .middle && (middleDial.target == .none || showingSetup) { return }
            dialFinger = finger
            if controlsEnabled {
                dialArmed = true
                dialGate.arm(at: event.receivedAt)
            }
        case .dialTurn(let rotation):
            guard !airCursorEnabled, pointerCalibration == nil, !modelControlsUnavailable,
                  live, handConfirmed, let dialFinger else { return }
            guard abs(now - event.receivedAt) <= 0.35, rotation.isFinite,
                  !linkIsLate(at: now) else { cancelDial(); return }
            let dial = activeDial
            let delta = bandHand == .left ? -rotation : rotation
            if dial.target != .none { pinchActions.turn(dialFinger) }
            dialTurns.send(delta)
            guard controlsEnabled, dialArmed, dial.target != .none,
                  dialGate.allows(eventTime: event.receivedAt, now: now, live: live, trusted: controls.trusted) else { return }
            let steps = dialRouter.turn(delta: delta / dial.target.travel, sensitivity: dial.sensitivity, now: now)
            guard steps != 0 else { return }
            lastGesture = steps > 0 ? "Wrist turn +" : "Wrist turn −"
            lastDirection = nil
            dispatch(dial.target.action(increasing: (steps > 0) != dial.reversed), count: abs(steps))
        case .orientation(let timestamp, let values):
            guard let aim = ForearmAim(quaternion: values, axis: ForearmAim.forearmAxis(for: bandHand)) else { return }
            let delay = measureLinkDelay(band: timestamp, host: event.receivedAt)
            if developerMode { motion.receiveAim(aim, delay: delay, at: event.receivedAt) }
            // A late sample is where the arm was, not where it is. Skipping it pauses
            // the pointer, and the gap re-anchors it when fresh data returns.
            guard delay <= Self.lateInput else { return }
            recentAims.append((event.receivedAt, aim))
            recentAims.removeAll { event.receivedAt - $0.time > 0.6 }
            // The band's own clock says when it sampled: two samples share each radio batch.
            if !airPointer.receive(aim, at: event.receivedAt - delay) { cursorNeedsAnchor = true }
            if cursorPageVisible, event.receivedAt - cursorLiveAt.aim >= 0.05 {
                cursorAim = aim
                cursorLiveAt.aim = event.receivedAt
            }
            cursorLastOrientation = event.receivedAt
        case .motionStreams:
            break
        case .gyro(let timestamp, let values):
            let delay = measureLinkDelay(band: timestamp, host: event.receivedAt)
            if delay <= Self.lateInput { airPointer.receiveGyro(values, at: event.receivedAt - delay) }
            for listener in gyroListeners.values { listener(values, timestamp, event.receivedAt) }
            if cursorPageVisible {
                calmArmSpeed += (airPointer.speed - calmArmSpeed) * (1 - exp(-(1.0 / 128) / 0.25))
                if event.receivedAt - cursorLiveAt.armSpeed >= 0.05 {
                    cursorArmSpeed = calmArmSpeed
                    cursorLiveAt.armSpeed = event.receivedAt
                }
            }
            if developerMode { motion.receiveGyro(values, at: event.receivedAt) }
        }
        maxDeliveryDelay = max(maxDeliveryDelay, now - event.receivedAt)
        evaluateStreamHint(at: now)
    }

    /// Status replies prove the link is alive, not that its sensors are flowing.
    private func evaluateStreamHint(at now: Double) {
        guard busy, !sensorRecoveryPending, let lastData = lastSensorAt ?? subscribedAt,
              now - lastData >= 10 else { return }
        if streamHint == nil {
            connectionLog.notice("No sensor frames for \(now - lastData, privacy: .public)s; charging: \(String(describing: self.charging), privacy: .public)")
        }
        streamHint = lastSensorAt == nil
            ? "subscribed but no data — is the band on your wrist and off the charger?"
            : "sensor stream is quiet — is the band on your wrist and off the charger?"
    }

    private func receivedInput() {
        guard wantsConnection, !sleeping, !sensorRecoveryPending else { return }
        let now = clock()
        if let heartbeat { maxInputGap = max(maxInputGap, now - heartbeat) }
        heartbeat = now
        if !live {
            live = true
            if previousFirmware != nil { readLocalStatus() }
        }
        if phase != "Connected" { phase = "Connected" }
        if automaticStartPending && controls.trusted { toggleControls() }
    }

    /// While the air cursor runs, its pinches are clicks. When a tap gesture is bound to
    /// turning it off, that finger's pinches wait just long enough to tell the switch from a
    /// click: a double tap waits for a second pinch, a hold for the pinch to last, a single tap
    /// for the release. Then either the cursor turns off with no click, or the click goes
    /// through as it would have. The other finger is never held back.
    /// Returns true when it took the message.
    private func holdForCursorSwitch(_ message: BandGesture, now: Double) -> Bool {
        guard let bound = tapMappings.first(where: { $0.value == .toggleAirCursor })?.key,
              message.finger == bound.finger, !message.synthetic else { return false }
        let actions = [message.action, message.derivedAction]
        let press = actions.contains(where: { ["press", "buttonPress"].contains($0) }) && !actions.contains("buttonHold")
        let release = actions.contains(where: { ["release", "buttonRelease", "buttonHoldRelease"].contains($0) })
        // The band's tap, double tap and hold reports describe the same pinches: the cursor ignores them.
        guard press || release else { return false }
        switch bound.action {
        case "doubletap":
            if press {
                if let until = switchSecondTapUntil, now <= until {
                    // Its release then goes down the ordinary path, where it does nothing.
                    turnOffCursorBySwitch()
                    return true
                }
                switchPending = message
                switchReleased = false
                // Held past a tap: a drag, so it presses now.
                waitThenReplay(after: Self.switchHoldLimit) { $0.switchReleased ? nil : .press }
                return true
            }
            guard switchPending != nil else { return false }
            switchReleased = true
            switchSecondTapUntil = now + Self.switchDoubleTapWindow
            // No second pinch in time: the click it was.
            waitThenReplay(after: Self.switchDoubleTapWindow) { _ in .click }
            return true
        case "hold":
            if press {
                switchPending = message
                switchReleased = false
                waitThenReplay(after: Self.switchHoldLimit) { model in
                    guard !model.switchReleased else { return nil }
                    model.turnOffCursorBySwitch()
                    return nil
                }
                return true
            }
            guard switchPending != nil else { return false }
            switchReleased = true
            replayPending(.click, now: now)
            return true
        default:
            // A single tap: a quick pinch is the switch, and a longer one still drags.
            if press {
                switchPending = message
                switchReleased = false
                waitThenReplay(after: Self.switchHoldLimit) { $0.switchReleased ? nil : .press }
                return true
            }
            guard switchPending != nil else { return false }
            turnOffCursorBySwitch()
            return true
        }
    }

    private enum SwitchReplay { case press, click }
    private static let switchHoldLimit = 0.35
    private static let switchDoubleTapWindow = 0.3

    /// After `delay`, if the pinch is still waiting, `decide` says what it becomes, if anything.
    private func waitThenReplay(after delay: Double, _ decide: @escaping @MainActor (BandModel) -> SwitchReplay?) {
        switchWait?.cancel()
        let pending = switchPending
        switchWait = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.switchPending?.sequence == pending?.sequence,
                  self.switchPending?.timestampUs == pending?.timestampUs, let replay = decide(self) else { return }
            self.replayPending(replay, now: self.clock())
        }
    }

    /// Sends the waiting pinch on as the cursor would have taken it: a press, or a whole click.
    private func replayPending(_ replay: SwitchReplay, now: Double) {
        guard let pending = switchPending else { return }
        switchPending = nil
        switchSecondTapUntil = nil
        switchWait?.cancel()
        func fresh(_ action: String) -> BandGesture {
            BandGesture(sequence: pending.sequence, timestampUs: pending.timestampUs, finger: pending.finger, action: action,
                        derivedAction: "unknown", synthetic: false, receivedAt: now)
        }
        receiveCursorGesture(fresh("press"), now: now)
        if replay == .click { receiveCursorGesture(fresh("release"), now: now) }
    }

    private func turnOffCursorBySwitch() {
        switchPending = nil
        switchSecondTapUntil = nil
        switchWait?.cancel()
        setAirCursorEnabled(false)
        lastAction = "Air cursor off"
    }

    private func receiveCursorGesture(_ message: BandGesture, now: Double) {
        guard canUseAirCursor, !message.synthetic, ["index", "middle"].contains(message.finger),
              message.receivedAt >= cursorArmedAt, now - message.receivedAt <= 0.1 else { return }
        let actions = [message.action, message.derivedAction]
        if actions.contains(where: { ["release", "buttonRelease", "buttonHoldRelease"].contains($0) }) {
            if cursorPressedFingers.remove(message.finger) != nil {
                if airPointer.approach != .tracking { guardCursorClick(at: message.receivedAt - linkDelay) }
                if heldButton?.finger == message.finger { releaseHeldButton() }
            }
            if pinchedFinger == message.finger { pinchedFinger = nil }
            return
        }
        // One complete click at pinch onset. Ignore its hold, tap and double-tap
        // reports, which describe the same contact and would otherwise click again.
        guard actions.contains(where: { ["press", "buttonPress"].contains($0) }),
              !actions.contains("buttonHold"), cursorPressedFingers.insert(message.finger).inserted else { return }
        guard controls.trusted else { pause(); return }
        // Held still or settling onto a target: absorb the drift that follows the pinch.
        // Tracking something that moves: hold nothing back.
        if airPointer.approach != .tracking { guardCursorClick(at: message.receivedAt - linkDelay) }
        pinchedFinger = message.finger
        let button: CGMouseButton = message.finger == "index" ? .left : .right
        // One button at a time, like a trackpad.
        if heldButton != nil { releaseHeldButton() }
        // The press lands where the pointer is, so the pointer never jumps. Pressing where
        // it was a moment before, or posting the movement still waiting all at once, both
        // moved the pointer by 5 to 25 points at the press, and people saw it snap.
        let point = controls.cursorLocation
        var clicks = 1
        if let lastPress, let point, lastPress.button == button, now - lastPress.time <= Self.doubleClickTime,
           hypot(point.x - lastPress.point.x, point.y - lastPress.point.y) <= Self.doubleClickDistance {
            clicks = min(3, lastPress.clicks + 1)
        }
        do {
            try controls.mouseButton(button, down: true, clicks: clicks, at: point)
            heldButton = (button, message.finger, clicks)
            learned(button == .right ? .rightClick : clicks > 1 ? .doubleClick : .click)
            if let point { lastPress = (now, point, button, clicks) }
            lastAction = button == .left ? (clicks > 1 ? "Double click" : "Left click") : "Right click"
            recognizedGesture = .tap(message.finger == "index" ? .indexTap : .middleTap)
            gestureCount += 1
            totalGestureCount += 1
        } catch {
            self.error = error.localizedDescription
            pause()
        }
    }

    /// Absorbs the drift after a pinch or a release: movement still waiting is dropped
    /// with it, as it would carry the pointer on past the click.
    private func guardCursorClick(at time: Double) {
        airPointer.guardClick(at: time)
        cursorPacer.clear()
    }

    /// Lets go of a button a pinch holds. Never leaves one stuck down: this runs when
    /// the pinch ends, when the cursor turns off, and when the link falls behind.
    private func releaseHeldButton() {
        guard let held = heldButton else { return }
        heldButton = nil
        do { try controls.mouseButton(held.button, down: false, clicks: held.clicks, at: nil) }
        catch { self.error = error.localizedDescription }
    }

    /// Measures one motion sample's delay, and tracks whether the link is congested:
    /// late for a second running, and clear again after two seconds on time.
    private func measureLinkDelay(band timestamp: UInt64, host: Double) -> Double {
        let delay = motionDelay.measure(band: Double(timestamp) / 1e6, host: host)
        linkDelay = delay
        linkDelayAt = host
        if delay > Self.lateInput {
            linkOnTimeSince = nil
            let since = linkLateSince ?? host
            linkLateSince = since
            if host - since >= 1 {
                if !linkCongested {
                    linkCongested = true
                    releaseHeldButton()
                    connectionLog.notice("Band data is arriving \(delay, privacy: .public)s late; the radio link is congested")
                }
                // Turning the motion streams off and on may clear the band's backlog. It has
                // not yet been seen to help, so it is cheap: once every 20 s while data is late.
                if host - lastMotionRestart >= 20 {
                    lastMotionRestart = host
                    connection.restartMotionStreams()
                }
            }
        } else {
            linkLateSince = nil
            let since = linkOnTimeSince ?? host
            linkOnTimeSince = since
            if linkCongested, host - since >= 2 {
                linkCongested = false
                connectionLog.notice("Band data is on time again")
            }
        }
        return delay
    }

    /// True when the latest motion showed a late link. Without recent motion the delay is unknown, so not late.
    private func linkIsLate(at now: Double) -> Bool {
        now - linkDelayAt <= 0.5 && linkDelay > Self.lateInput
    }

    // MARK: - motion streams

    /// Orientation is half of the link's load, and only the air cursor, its
    /// calibration, and the readings page use it. The gyro stays on for the dial.
    var wantedMotionStreams: MotionStreams {
        MotionStreams(gyro: true, orientation: airCursorEnabled || pointerCalibration != nil || readingsVisible
                          || cursorPageVisible || MotionLog.shared.isOn)
    }

    private func updateMotionStreams() {
        connection.setMotionStreams(wantedMotionStreams)
    }

    func setReadingsVisible(_ visible: Bool) {
        readingsVisible = visible
    }

    /// Puts speed, flick boost, and steadiness back to their defaults. Calibration's slant stays.
    func resetCursorLevers() {
        cursorSpeed = PointerReach.standardSpeed
        cursorFlickBoost = PointerAcceleration.fastFactor
        cursorSteadiness = Self.standardSteadiness
    }

    func setCursorPageVisible(_ visible: Bool) {
        cursorPageVisible = visible
        if visible { cursorSkills = [] } else { cursorAim = nil }
    }

    private func learned(_ skill: CursorSkill) {
        if cursorPageVisible, !cursorSkills.contains(skill) { cursorSkills.insert(skill) }
    }

    // MARK: - pointer calibration

    private var pointerReachKey: String { "pointerReach.\(selectedAddress).\(bandHand.rawValue)" }

    private func loadPointerReach() {
        let saved = defaults.data(forKey: pointerReachKey).flatMap { try? JSONDecoder().decode(PointerReach.self, from: $0) }
        pointerReach = saved.flatMap { $0.isValid ? $0 : nil } ?? .standard(for: bandHand)
        pointerCalibrated = saved?.isValid == true
    }

    /// Shows the three targets. Pinches aim at them instead of clicking until it ends.
    func beginPointerCalibration() {
        guard canUseAirCursor else { return }
        setAirCursorEnabled(false)
        pointerCalibrationProblem = nil
        calibrationPinchDown = pinchedFinger != nil
        cancelDial()
        pointerCalibration = PointerCalibration()
        lastAction = "Calibrating the air cursor · Escape to stop"
    }

    func cancelPointerCalibration() {
        guard pointerCalibration != nil else { return }
        pointerCalibration = nil
        lastAction = "Calibration cancelled"
    }

    /// Forgets this band's calibration: the standard slant, and the standard speed it set.
    func resetPointerReach() {
        defaults.removeObject(forKey: pointerReachKey)
        loadPointerReach()
        cursorSpeed = PointerReach.standardSpeed
    }

    private func receiveCalibrationGesture(_ message: BandGesture, now: Double) {
        guard !message.synthetic, message.finger == "index" else { return }
        let actions = [message.action, message.derivedAction]
        if actions.contains(where: { ["release", "buttonRelease", "buttonHoldRelease"].contains($0) }) {
            calibrationPinchDown = false
            return
        }
        guard actions.contains(where: { ["press", "buttonPress"].contains($0) }), !calibrationPinchDown else { return }
        calibrationPinchDown = true
        // The aim a moment before the pinch: the pinch itself nudges the forearm.
        let window = recentAims.filter { (0.1...0.3).contains(message.receivedAt - $0.time) }
        guard !window.isEmpty, now - (recentAims.last?.time ?? -.infinity) <= 0.3 else {
            pointerCalibrationProblem = "no fresh motion from the band. keep it close, then pinch again."
            return
        }
        // Average the compass angle around the first sample, so the seam at ±180° can't split it.
        let first = window[0].aim.azimuth
        let azimuth = first + window.map { remainder($0.aim.azimuth - first, 360) }.reduce(0, +) / Double(window.count)
        let elevation = window.map(\.aim.elevation).reduce(0, +) / Double(window.count)
        guard var calibration = pointerCalibration else { return }
        let reach = calibration.record(ForearmAim(azimuth: azimuth, elevation: elevation))
        pointerCalibrationProblem = calibration.problem
        if let reach {
            pointerCalibration = nil
            pointerReach = reach
            // The reach was measured across this display: it sets the speed too.
            cursorSpeed = min(PointerReach.speeds.upperBound, max(PointerReach.speeds.lowerBound,
                                                                    Double(controls.displaySize.width) / reach.degreesAcrossWidth))
            pointerCalibrated = true
            if let data = try? JSONEncoder().encode(reach) { defaults.set(data, forKey: pointerReachKey) }
            lastAction = String(format: "Air cursor calibrated: %.0f° across, %.0f° up and down", reach.degreesAcrossWidth, reach.degreesAcrossHeight)
            connectionLog.notice("Pointer calibrated: \(reach.degreesAcrossWidth, privacy: .public)° across, \(reach.degreesAcrossHeight, privacy: .public)° up and down, up tilt \(reach.upTilt, privacy: .public), across tilt \(reach.acrossTilt, privacy: .public)")
        } else {
            pointerCalibration = calibration
        }
    }

    private func steadyCursor(until time: Double) {
        // Hold the pointer still through a pinch, and drop what the pinch's twitch moved.
        cursorMotionResumesAt = max(cursorMotionResumesAt, time)
        cursorNeedsAnchor = true
    }

    /// Sensor frames are flowing, so the no-data hint no longer applies.
    private func markDataArrived(at time: Double) {
        guard wantsConnection, !sleeping, !sensorRecoveryPending, abs(clock() - time) < 0.6,
              time >= (lastSensorAt ?? time) else { return }
        if lastSensorAt.map({ time - $0 > 1 }) ?? true {
            sensorHealthySince = time
        }
        lastSensorAt = time
        // A brief burst after reconnecting is not a recovered stream. Require
        // sustained data before allowing another automatic sensor recovery.
        if let sensorHealthySince, time - sensorHealthySince >= 30 { sensorRecoveryUsed = false }
        subscribedAt = nil
        // Published: assigning it, even the same nil, redraws every view that reads the model,
        // and this runs for every sensor batch.
        if streamHint != nil { streamHint = nil }
    }

    /// One buffered jsonl line per frame. Sensor payload and timestamps only.
    private func recordRawFrame(_ payload: Data, at time: Double) {
        guard rawRecordingURL != nil else { return }
        var hex = String()
        hex.reserveCapacity(payload.count * 2)
        for byte in payload {
            hex += Self.hexNibbles[Int(byte >> 4)]
            hex += Self.hexNibbles[Int(byte & 15)]
        }
        let line: [String: Any] = ["t": rawTimestamp.string(from: Date()), "uptime": time,
                                   "channel": 5, "kind": "0x0200020a", "bytes": payload.count, "payload": hex]
        if let data = try? JSONSerialization.data(withJSONObject: line), let text = String(data: data, encoding: .utf8) {
            pendingRawLines.append(text)
        }
    }

    /// Start capturing raw frames to a user-chosen file. Replaces any running capture.
    func startRawRecording(to url: URL) {
        stopRawRecording()
        do { recorder = try RawEMGRecorder(url: url) }
        catch {
            self.error = "could not write to \(url.lastPathComponent): \(error.localizedDescription)"
            return
        }
        recordingID = UUID()
        rawRecordingURL = url
        rawRecordedFrames = 0
        connectionLog.notice("Raw emg capture started")
    }

    func stopRawRecording() {
        flushRawRecording(closing: true)
        recorder = nil
        rawRecordingURL = nil
    }

    private func flushRawRecording(closing: Bool = false) {
        guard let recorder, closing || !pendingRawLines.isEmpty else { return }
        let lines = pendingRawLines
        pendingRawLines.removeAll(keepingCapacity: true)
        let previous = recordingTask
        let id = recordingID
        recordingTask = Task { [weak self] in
            await previous?.value
            do {
                try await recorder.append(lines)
                if let self, self.recordingID == id { self.rawRecordedFrames += lines.count }
            } catch {
                if let self, self.recordingID == id {
                    self.error = "EMG recording failed: \(error.localizedDescription)"
                    self.stopRawRecording()
                }
            }
            if closing {
                do { try await recorder.close() }
                catch {
                    if let self, self.recordingID == id { self.error = "Couldn't finish the EMG recording: \(error.localizedDescription)" }
                }
            }
        }
    }

    private func scheduleReconnect() {
        retry?.cancel()
        retries += 1
        let delay = min(2 * retries, 10)
        phase = "Reconnecting in \(delay)s…"
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.wantsConnection, !self.sleeping, !self.quitting else { return }
            self.run(.connect(self.selectedAddress))
        }
    }

    /// Perform one ownership HTTP exchange off the main thread and hand the
    /// reply back to the band session.
    private func performCeremony(_ request: CeremonyHTTPRequest) {
        guard let session = enrollSession else {
            connectionLog.error("Enrollment lost its account session; stopping")
            connection.stop()
            return
        }
        let client = pairClient(session)
        Task {
            do {
                let completion: CeremonyCompletion
                switch request {
                case .pairRequest(let data):
                    let pending = try await client.pairRequest(data)
                    completion = .pairRequest(signature: pending.signature, receipt: pending.receipt)
                case .pair(let data):
                    let final = try await client.pair(data)
                    completion = .pair(signature: final.signature, receipt: final.receipt,
                                       devicePublicKey: final.devicePublicKey)
                }
                try connection.resumeCeremony(completion)
            } catch {
                guard enrollmentStage.isRunning else { return }
                if error is MetaSessionInvalidError {
                    // The account session is gone: drop the saved copy and
                    // prompt for one fresh sign-in.
                    sessionStore.deleteSession()
                    hasSavedMetaSession = false
                    pendingRelogin = true
                }
                enrollmentStage = .failed(error.localizedDescription)
                connection.stop()
            }
        }
    }

    private func dispatch(_ action: MacAction, count: Int = 1) {
        // Kinesis's own switches, only in developer mode.
        if action.isKinesisSwitch {
            guard developerMode else { return }
            switch action {
            case .toggleAirCursor:
                setAirCursorEnabled(!airCursorEnabled)
                lastAction = airCursorEnabled ? "Air cursor on" : "Air cursor off"
            case .toggleHandwriting:
                onToggleHandwriting?()
            default: break
            }
            return
        }
        do {
            for _ in 0..<count { try controls.post(action) }
            let label = action.title + (count > 1 ? " ×\(count)" : "")
            lastAction = "Sent: \(label)"
        } catch {
            self.error = error.localizedDescription
            pause()
        }
    }

    private func tick() {
        let allowed = controls.trusted
        if accessibilityAllowed != allowed { accessibilityAllowed = allowed }
        if !accessibilityAllowed && controlsEnabled { pause() }
        flushRawRecording()
        let now = clock()
        let elapsed = now - rateAt
        if elapsed >= 1 {
            rawEMGRate = Double(rawEMGFrames - rateFrames) / elapsed
            rawEMGSampleRate = Double(readings.sampleFrames - rateSamples) / elapsed
            rawEMGByteRate = Double(rawEMGBytes - rateBytes) / elapsed
            rateAt = now
            rateFrames = rawEMGFrames
            rateSamples = readings.sampleFrames
            rateBytes = rawEMGBytes
        }
        evaluateStreamHint(at: now)
        guard wantsConnection, busy, !sleeping else { return }
        // One watchdog, and at most one stop per recovery. The link is dead when
        // nothing at all arrives. Sensors are stalled when status replies still
        // arrive but motion does not; that recovery is budgeted, because an
        // off-wrist band legitimately goes quiet and must not reconnect forever.
        if !sensorRecoveryPending {
            let linkSilence = now - (heartbeat ?? started)
            let linkDead = linkSilence > (recoveryProgress?.busy == true ? 40 : (heartbeat == nil ? 50 : 8))
            var sensorsStalled = false
            if case .connect = activeOperation, recoveryProgress?.busy != true, !sensorRecoveryUsed, charging != true, let lastSensorAt {
                sensorsStalled = now - lastSensorAt > 10
            }
            if linkDead || sensorsStalled {
                if !linkDead { sensorRecoveryUsed = true }
                sensorRecoveryPending = true
                if live {
                    live = false
                    suspendActions()
                }
                phase = "Reconnecting…"
                connectionLog.notice("\(linkDead ? "No band input" : "No sensor frames", privacy: .public) for \(linkDead ? linkSilence : now - (self.lastSensorAt ?? now), privacy: .public)s; reconnecting once")
                connection.stop()
            }
        }
        if clock() - metricsAt >= 10 {
            connectionLog.info("Input gap max \(self.maxInputGap, privacy: .public)s; delivery delay max \(self.maxDeliveryDelay, privacy: .public)s")
            metricsAt = clock()
            maxInputGap = 0
            maxDeliveryDelay = 0
        }
    }

    func shutdown() async {
        quitting = true
        stopRawRecording()
        await recordingTask?.value
        disconnect()
        let deadline = ContinuousClock.now + .seconds(modelCaptureStatus.active ? 60 : 8)
        while busy && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(100)) }
    }
}
