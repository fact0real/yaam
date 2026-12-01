//
//  FT8EngineService.swift
//  YAAM
//

import Combine
import Foundation
import FT8Codec
import FT8808Engine

nonisolated enum FT8AudioPath: String, CaseIterable, Identifiable, Sendable {
    case fx4cr = "FX-4CR (USB / Bluetooth)"
    case icomUSB = "Icom USB (CI-V + Audio)"
    case icomLAN = "Direct Icom LAN"
    case coreAudio = "rigctld + Audio"
    case lab599TX500 = "Lab599 TX-500"
    case xiegu6100 = "Xiegu X6100 (USB-C)"

    var id: String { rawValue }
}

nonisolated enum FT8OperatingState: Equatable, Sendable {
    case idle
    case monitoring
    case waiting(Date)
    case transmitting
    case failed(String)

    var title: String {
        switch self {
        case .idle: return "Idle"
        case .monitoring: return "Monitoring"
        case .waiting: return "Waiting for UTC slot"
        case .transmitting: return "Transmitting"
        case .failed: return "Needs attention"
        }
    }

    var isMonitoring: Bool {
        if case .monitoring = self { return true }
        if case .waiting = self { return true }
        return false
    }
}

nonisolated struct FT8BandPreset: Identifiable, Hashable, Sendable {
    let band: String
    let frequencyHz: UInt64

    var id: UInt64 { frequencyHz }
    var label: String { "\(band)  \(formattedMHz)" }
    var formattedMHz: String { AmateurBandPlan.formattedMHz(Double(frequencyHz) / 1_000_000) }

    static let common: [FT8BandPreset] = [
        .init(band: "160m", frequencyHz: 1_840_000),
        .init(band: "80m", frequencyHz: 3_573_000),
        .init(band: "60m", frequencyHz: 5_357_000),
        .init(band: "40m", frequencyHz: 7_074_000),
        .init(band: "30m", frequencyHz: 10_136_000),
        .init(band: "20m", frequencyHz: 14_074_000),
        .init(band: "17m", frequencyHz: 18_100_000),
        .init(band: "15m", frequencyHz: 21_074_000),
        .init(band: "12m", frequencyHz: 24_915_000),
        .init(band: "10m", frequencyHz: 28_074_000),
        .init(band: "6m", frequencyHz: 50_313_000)
    ]
}

nonisolated struct FT4BandPreset: Identifiable, Hashable, Sendable {
    let band: String
    let frequencyHz: UInt64

    var id: UInt64 { frequencyHz }
    var label: String { "\(band)  \(formattedMHz)" }
    var formattedMHz: String { AmateurBandPlan.formattedMHz(Double(frequencyHz) / 1_000_000) }

    static let common: [FT4BandPreset] = [
        .init(band: "160m", frequencyHz: 1_840_000),
        .init(band: "80m", frequencyHz: 3_575_000),
        .init(band: "40m", frequencyHz: 7_047_500),
        .init(band: "30m", frequencyHz: 10_140_000),
        .init(band: "20m", frequencyHz: 14_080_000),
        .init(band: "17m", frequencyHz: 18_104_000),
        .init(band: "15m", frequencyHz: 21_140_000),
        .init(band: "12m", frequencyHz: 24_919_000),
        .init(band: "10m", frequencyHz: 28_180_000),
        .init(band: "6m", frequencyHz: 50_318_000)
    ]
}


nonisolated func resolveCountryAndFlag(for callsign: String) -> (name: String, flag: String) {
    let clean = callsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    guard !clean.isEmpty else { return ("Unknown", "🌐") }
    let flag = flagFromCallsignPrefix(clean) ?? "🌐"

    if clean.hasPrefix("RI1F") { return ("Franz Josef Land", flag) }
    if clean.hasPrefix("RI1A") || clean.hasPrefix("DP0") || clean.hasPrefix("CE9") { return ("Antarctica", flag) }
    if clean.hasPrefix("SV9") { return ("Crete", flag) }
    if clean.hasPrefix("SV5") { return ("Dodecanese", flag) }
    if clean.hasPrefix("SV") || clean.hasPrefix("SW") || clean.hasPrefix("SX") || clean.hasPrefix("SY") { return ("Greece", flag) }
    if clean.hasPrefix("E7") { return ("Bosnia-Herzegovina", flag) }
    if clean.hasPrefix("IZ") || clean.hasPrefix("IK") || clean.hasPrefix("IU") || clean.hasPrefix("I") { return ("Italy", flag) }
    if clean.hasPrefix("EA") || clean.hasPrefix("EB") || clean.hasPrefix("EC") { return ("Spain", flag) }
    if clean.hasPrefix("JA") || clean.hasPrefix("JH") || clean.hasPrefix("JR") || clean.hasPrefix("JG") || clean.hasPrefix("JE") || clean.hasPrefix("JF") || clean.hasPrefix("7") || clean.hasPrefix("8") { return ("Japan", flag) }
    if clean.hasPrefix("UA") || clean.hasPrefix("RA") || clean.hasPrefix("RW") || clean.hasPrefix("RX") || clean.hasPrefix("R") {
        return (clean.contains("9") || clean.contains("0") ? "Asiatic Russia" : "European Russia", flag)
    }
    if clean.hasPrefix("UR") || clean.hasPrefix("US") || clean.hasPrefix("UT") { return ("Ukraine", flag) }
    if clean.hasPrefix("SP") || clean.hasPrefix("SN") || clean.hasPrefix("SO") || clean.hasPrefix("SQ") { return ("Poland", flag) }
    if clean.hasPrefix("DL") || clean.hasPrefix("DJ") || clean.hasPrefix("DK") || clean.hasPrefix("DF") || clean.hasPrefix("DG") { return ("Germany", flag) }
    if clean.hasPrefix("F") || clean.hasPrefix("TM") { return ("France", flag) }
    if clean.hasPrefix("G") || clean.hasPrefix("M") || clean.hasPrefix("2") { return ("England", flag) }
    if clean.hasPrefix("HA") || clean.hasPrefix("HG") { return ("Hungary", flag) }
    if clean.hasPrefix("OE") { return ("Austria", flag) }
    if clean.hasPrefix("OK") || clean.hasPrefix("OL") { return ("Czech Republic", flag) }
    if clean.hasPrefix("OM") { return ("Slovakia", flag) }
    if clean.hasPrefix("ON") || clean.hasPrefix("OO") { return ("Belgium", flag) }
    if clean.hasPrefix("PA") || clean.hasPrefix("PB") || clean.hasPrefix("PD") || clean.hasPrefix("PE") || clean.hasPrefix("PI") { return ("Netherlands", flag) }
    if clean.hasPrefix("SM") || clean.hasPrefix("SA") || clean.hasPrefix("SK") { return ("Sweden", flag) }
    if clean.hasPrefix("OH") || clean.hasPrefix("OG") { return ("Finland", flag) }
    if clean.hasPrefix("LA") || clean.hasPrefix("LB") { return ("Norway", flag) }
    if clean.hasPrefix("OZ") { return ("Denmark", flag) }
    if clean.hasPrefix("HB9") || clean.hasPrefix("HB0") { return ("Switzerland", flag) }
    if clean.hasPrefix("YO") || clean.hasPrefix("YP") { return ("Romania", flag) }
    if clean.hasPrefix("LZ") { return ("Bulgaria", flag) }
    if clean.hasPrefix("YU") || clean.hasPrefix("YT") { return ("Serbia", flag) }
    if clean.hasPrefix("9A") { return ("Croatia", flag) }
    if clean.hasPrefix("S5") { return ("Slovenia", flag) }
    if clean.hasPrefix("Z3") { return ("North Macedonia", flag) }
    if clean.hasPrefix("TA") || clean.hasPrefix("TC") { return ("Turkey", flag) }
    if clean.hasPrefix("4X") || clean.hasPrefix("4Z") { return ("Israel", flag) }
    if clean.hasPrefix("A6") { return ("United Arab Emirates", flag) }
    if clean.hasPrefix("A4") { return ("Oman", flag) }
    if clean.hasPrefix("A7") { return ("Qatar", flag) }
    if clean.hasPrefix("A9") { return ("Bahrain", flag) }
    if clean.hasPrefix("HZ") || clean.hasPrefix("7Z") { return ("Saudi Arabia", flag) }
    if clean.hasPrefix("9K") { return ("Kuwait", flag) }
    if clean.hasPrefix("EP") || clean.hasPrefix("EQ") { return ("Iran", flag) }
    if clean.hasPrefix("BY") || clean.hasPrefix("BA") || clean.hasPrefix("BG") || clean.hasPrefix("BD") { return ("China", flag) }
    if clean.hasPrefix("HL") || clean.hasPrefix("DS") { return ("South Korea", flag) }
    if clean.hasPrefix("BV") { return ("Taiwan", flag) }
    if clean.hasPrefix("VR2") { return ("Hong Kong", flag) }
    if clean.hasPrefix("VU") { return ("India", flag) }
    if clean.hasPrefix("HS") || clean.hasPrefix("E2") { return ("Thailand", flag) }
    if clean.hasPrefix("YB") || clean.hasPrefix("YC") { return ("Indonesia", flag) }
    if clean.hasPrefix("9M") { return ("Malaysia", flag) }
    if clean.hasPrefix("9V") { return ("Singapore", flag) }
    if clean.hasPrefix("VK") { return ("Australia", flag) }
    if clean.hasPrefix("ZL") { return ("New Zealand", flag) }
    if clean.hasPrefix("K") || clean.hasPrefix("W") || clean.hasPrefix("N") || clean.hasPrefix("AA") || clean.hasPrefix("AB") || clean.hasPrefix("AC") || clean.hasPrefix("AD") || clean.hasPrefix("AE") || clean.hasPrefix("AF") || clean.hasPrefix("AG") || clean.hasPrefix("AI") || clean.hasPrefix("AJ") || clean.hasPrefix("AK") { return ("United States", flag) }
    if clean.hasPrefix("VE") || clean.hasPrefix("VA") || clean.hasPrefix("VO") || clean.hasPrefix("VY") { return ("Canada", flag) }
    if clean.hasPrefix("XE") || clean.hasPrefix("XF") { return ("Mexico", flag) }
    if clean.hasPrefix("LU") || clean.hasPrefix("LW") { return ("Argentina", flag) }
    if clean.hasPrefix("PY") || clean.hasPrefix("PP") || clean.hasPrefix("PR") || clean.hasPrefix("PU") { return ("Brazil", flag) }
    if clean.hasPrefix("CE") { return ("Chile", flag) }
    if clean.hasPrefix("CX") { return ("Uruguay", flag) }
    if clean.hasPrefix("OA") { return ("Peru", flag) }
    if clean.hasPrefix("YV") { return ("Venezuela", flag) }
    if clean.hasPrefix("ZS") || clean.hasPrefix("ZR") { return ("South Africa", flag) }
    if clean.hasPrefix("5Z") { return ("Kenya", flag) }
    if clean.hasPrefix("CN") { return ("Morocco", flag) }
    if clean.hasPrefix("UN") || clean.hasPrefix("UP") || clean.hasPrefix("UQ") { return ("Kazakhstan", flag) }
    return ("International", flag)
}

public struct FT8OpportunityAlert: Identifiable, Sendable {
    public let id = UUID()
    public let callsign: String
    public let entityName: String
    public let flag: String
    public let continent: String
    public let grid: String
    public let frequencyHz: Float
    public let snrDb: Float
    public let isNewDXCC: Bool
    public let isNewGrid: Bool
    public let timestamp: Date = Date()
}

nonisolated struct FT8DecodedRow: Identifiable, Sendable, Equatable {
    static func == (lhs: FT8DecodedRow, rhs: FT8DecodedRow) -> Bool {
        lhs.id == rhs.id
    }

    let id: UUID
    let slotStart: Date
    let text: String
    let audioFrequencyHz: Float
    let timeOffset: Float
    let syncScore: Int
    let estimatedSNR: Float
    let parsed: QSOMessages.Parsed?
    let isDirectedToMe: Bool
    let isCQ: Bool
    let callerCall: String?
    let callerGrid: String?
    var countryName: String
    var countryFlag: String
    var continent: String
    var loggedSubdivision: String?
    let distanceKm: Double?
    var isNewDXCC: Bool
    var isNewGrid: Bool
    var isNewCall: Bool
    var contestStatus: DecodedContestStatus = .none

    init(message: FT8Message, slotStart: Date, myCall: String, myGrid: String = "", timeCorrection: Float = 0) {
        self.id = UUID()
        self.slotStart = slotStart
        self.text = message.text
        self.audioFrequencyHz = message.frequencyHz
        self.timeOffset = message.timeSeconds + timeCorrection
        self.syncScore = message.score
        self.estimatedSNR = message.snrDb
        let p = QSOMessages.parse(message.text)
        self.parsed = p
        self.isDirectedToMe = p?.toCall == myCall.uppercased()
        self.isCQ = p?.isCQ == true || message.text.hasPrefix("CQ ")
        let caller = p?.deCall.flatMap { FT8MessageIdentity.callsign($0) } ?? FT8MessageIdentity.sender(in: message.text)
        self.callerCall = caller
        self.callerGrid = p?.grid
        if let caller, !caller.isEmpty {
            let info = DXCCDatabase.resolve(callsign: caller)
            self.countryName = info.entityName
            self.countryFlag = info.flagEmoji
            self.continent = info.continent
        } else {
            self.countryName = "Unresolved callsign"
            self.countryFlag = "🌐"
            self.continent = "??"
        }
        if let g = p?.grid, !g.isEmpty, !myGrid.isEmpty {
            self.distanceKm = calculateMaidenheadDistanceKm(grid1: myGrid, grid2: g)
        } else {
            self.distanceKm = nil
        }
        self.isNewDXCC = false
        self.isNewGrid = false
        self.isNewCall = false
        self.contestStatus = .none
    }

}

nonisolated struct FT8SignalPeak: Identifiable, Sendable {
    let id: UUID
    let callsign: String
    let frequencyHz: Float
    let snrDb: Float
    let isCQ: Bool
    let isDirectedToMe: Bool
    let timestamp: Date

    init(callsign: String, frequencyHz: Float, snrDb: Float, isCQ: Bool, isDirectedToMe: Bool, timestamp: Date = Date()) {
        self.id = UUID()
        self.callsign = callsign
        self.frequencyHz = frequencyHz
        self.snrDb = snrDb
        self.isCQ = isCQ
        self.isDirectedToMe = isDirectedToMe
        self.timestamp = timestamp
    }
}

nonisolated struct FT8TxLogEntry: Identifiable, Sendable {
    let id: UUID
    let timestamp: Date
    let audioFrequencyHz: Float
    let text: String
    let targetCall: String?

    init(timestamp: Date = Date(), audioFrequencyHz: Float, text: String, targetCall: String? = nil) {
        self.id = UUID()
        self.timestamp = timestamp
        self.audioFrequencyHz = audioFrequencyHz
        self.text = text
        self.targetCall = targetCall
    }
}

nonisolated enum FT8StreamItem: Identifiable, Sendable {
    case rx(FT8DecodedRow)
    case tx(FT8TxLogEntry)
    case status(id: UUID, time: Date, text: String, isMilestone: Bool)

    var id: UUID {
        switch self {
        case .rx(let r): return r.id
        case .tx(let t): return t.id
        case .status(let id, _, _, _): return id
        }
    }

    var timestamp: Date {
        switch self {
        case .rx(let r): return r.slotStart
        case .tx(let t): return t.timestamp
        case .status(_, let time, _, _): return time
        }
    }
}

nonisolated enum SmartHunterCriteria: String, CaseIterable, Identifiable, Sendable {
    case newDXCC = "New DXCC First"
    case maxDistance = "Max Distance (DX)"
    case maxSNR = "Strongest Signal (Max SNR)"
    case newGrid = "New Grid First"
    case firstInSlot = "First in Slot"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .newDXCC: return "globe.americas.fill"
        case .maxDistance: return "arrow.up.right.and.arrow.down.left.rectangle.fill"
        case .maxSNR: return "antenna.radiowaves.left.and.right"
        case .newGrid: return "square.grid.3x3.fill"
        case .firstInSlot: return "forward.fill"
        }
    }
}

/// Converts Icom's 48 kHz network PCM stream into UTC-aligned decode slots and
/// bounded waterfall frames. Every mutable member is protected by `lock`.
nonisolated final class IcomFT8AudioSource: AudioSource, @unchecked Sendable {
    private let lock = NSLock()
    private var accumulator: SlotAccumulator
    private var decimator = FT8AudioDecimator()
    private let spectrum = StreamingSpectrum(
        sampleRate: 12_000,
        fftSize: 2048,
        hop: 1024,
        fMin: 200,
        fMax: 3_000
    )
    private var slotSink: (@Sendable (AudioSlot) -> Void)?
    private var frameSink: (@Sendable (SpectrumFrame) -> Void)?

    init(slotSeconds: Double = 15.0) {
        self.accumulator = SlotAccumulator(sampleRate: 12_000, slotSeconds: slotSeconds)
    }

    func setSlotSeconds(_ slotSeconds: Double) {
        lock.lock()
        self.accumulator = SlotAccumulator(sampleRate: 12_000, slotSeconds: slotSeconds)
        lock.unlock()
    }

    func slots() -> AsyncStream<AudioSlot> {
        AsyncStream(AudioSlot.self, bufferingPolicy: .bufferingNewest(4)) { continuation in
            lock.lock()
            slotSink = { continuation.yield($0) }
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.slotSink = nil
                self.lock.unlock()
            }
        }
    }

    func frames() -> AsyncStream<SpectrumFrame> {
        AsyncStream(SpectrumFrame.self, bufferingPolicy: .bufferingNewest(2)) { continuation in
            lock.lock()
            frameSink = { continuation.yield($0) }
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.frameSink = nil
                self.lock.unlock()
            }
        }
    }

    func push(_ samples: [Float], at time: Date) {
        guard !samples.isEmpty else { return }
        lock.lock()
        let filtered = decimator.process(samples)
        let completed = accumulator.add(filtered, at: time)
        var frames: [SpectrumFrame] = []
        spectrum.push(filtered, at: time) { frames.append($0) }
        let slotEmit = slotSink
        let frameEmit = frameSink
        lock.unlock()

        if let completed { slotEmit?(completed) }
        if let frameEmit { frames.forEach(frameEmit) }
    }

    func finish() {
        lock.lock()
        slotSink = nil
        frameSink = nil
        lock.unlock()
    }
}

@MainActor
final class FT8EngineService: ObservableObject {
    @Published private(set) var state: FT8OperatingState = .idle
    @Published private(set) var status = "FT8 engine is ready"
    @Published private(set) var decodedRows: [FT8DecodedRow] = []
    @Published private(set) var waterfallRows: [[Float]] = []
    @Published private(set) var previousCycleCount = min(3, max(1, UserDefaults.standard.object(forKey: "ft8PreviousCycleCount") as? Int ?? 1))
    private(set) var latestCompletedSlotStart: Date?
    private(set) var waterfallCycleBoundaries: [Int] = []
    private(set) var waterfallRevision = 0
    @Published private(set) var secondsToNextTX = 0.0
    @Published private(set) var slotProgress: Double = 0.0
    @Published private(set) var slotRemainingSeconds: Double = 15.0
    @Published private(set) var livePowerWatts: Double = 0.0
    @Published private(set) var liveSWR: Double = 1.0
    @Published private(set) var liveALC: Double = 0.0
    @Published private(set) var liveSMeter: Double = 0.0
    @Published private(set) var transmitProgress: Float = 0
    @Published private(set) var selfTestStatus = "Not run"
    @Published private(set) var sequencePhase = "Manual"
    @Published private(set) var selectedDecodeID: UUID?
    @Published var audioPath: FT8AudioPath = .icomLAN
    @Published var dialFrequencyHz: UInt64 = 14_074_000
    @Published var txAudioFrequencyHz: Float = 1_500
    @Published var txGain: Float = min(1, max(0.02, UserDefaults.standard.object(forKey: "ft8TxAudioGain") as? Float ?? 0.80)) {
        didSet { UserDefaults.standard.set(txGain, forKey: "ft8TxAudioGain") }
    }
    @Published var stopTxOnHighSWR = UserDefaults.standard.object(forKey: "ft8StopTxOnHighSWR") as? Bool ?? false {
        didSet { UserDefaults.standard.set(stopTxOnHighSWR, forKey: "ft8StopTxOnHighSWR") }
    }
    private var swrTripGuard = FT8SWRTripGuard()
    private var transmitStartedAt: Date?
    private var workedEntitiesThisSession: Set<String> = []
    private var workedCallsThisSession: Set<String> = []
    private var workedGridsThisSession: Set<String> = []
    @Published private(set) var cycleDecodeCounts: [(slot: Date, count: Int)] = []
    @Published var expandedDecodeEnabled = UserDefaults.standard.bool(forKey: "ft8ExpandedDecode") {
        didSet { UserDefaults.standard.set(expandedDecodeEnabled, forKey: "ft8ExpandedDecode") }
    }
    @Published private(set) var suggestedTxAudioHz: Int?
    private var quietSpectrumRows: [[Float]] = []
    private var quietSpectrumDial: UInt64 = 0
    private var quietSpectrumUpdatedAt = Date.distantPast
    var loggedSubdivisionForCall: ((String) -> String?)?
    @Published var txParity: SlotParity = .even
    @Published var txText = ""
    @Published var myCall = ""
    @Published var myGrid = ""
    @Published var transmitArmed = false {
        didSet {
            if transmitArmed && !oldValue { noteOperatorActivity() }
            if !transmitArmed { cancelTransmission(reason: "Transmit disarmed") }
        }
    }
    @Published var autoSequenceEnabled = false
    @Published private(set) var inputDevices: [AudioInputDevice] = []
    @Published private(set) var outputDevices: [AudioInputDevice] = []

    // ─── Protocol & Contest Mode (FT4 & High-Rate Contesting) ───
    @Published var operatingProtocol: FT8Protocol = .ft8
    @Published var isContestMode: Bool = false
    @Published var contestEngine: DigitalContestEngine = DigitalContestEngine.shared

    var slotDuration: Double {
        operatingProtocol == .ft4 ? 7.5 : 15.0
    }

    var currentBandName: String {
        if operatingProtocol == .ft4 {
            if let b = FT4BandPreset.common.first(where: { $0.frequencyHz == dialFrequencyHz })?.band {
                return b
            }
        }
        if let b = FT8BandPreset.common.first(where: { $0.frequencyHz == dialFrequencyHz })?.band {
            return b
        }
        let mhz = Double(dialFrequencyHz) / 1_000_000.0
        switch mhz {
        case 1.8...2.0: return "160m"
        case 3.5...4.0: return "80m"
        case 5.2...5.5: return "60m"
        case 7.0...7.3: return "40m"
        case 10.1...10.15: return "30m"
        case 14.0...14.35: return "20m"
        case 18.068...18.168: return "17m"
        case 21.0...21.45: return "15m"
        case 24.89...24.99: return "12m"
        case 28.0...29.7: return "10m"
        case 50.0...54.0: return "6m"
        default: return AmateurBandPlan.band(forMHz: mhz) ?? ""
        }
    }

    // ─── Operational Properties for Dual-Pane Console & Spectrum ───
    @Published var rxAudioFrequencyHz: Float = 1_500
    private var contactTracker = DigitalContactTracker()
    @Published var dxCall = "" {
        didSet { if dxCall != oldValue { contactTracker.reset() } }
    }
    @Published var dxGrid = ""
    @Published var dxReport = "-10"
    @Published var lockTxRxFreq = false
    @Published var automaticTXIdleMinutes = 30 {
        didSet {
            let bounded = min(120, max(1, automaticTXIdleMinutes))
            if bounded != automaticTXIdleMinutes { automaticTXIdleMinutes = bounded }
            UserDefaults.standard.set(bounded, forKey: "ft8AutomaticTXIdleMinutes")
        }
    }
    private var lastOperatorActivity = ProcessInfo.processInfo.systemUptime
    private let automaticTXNotice = TransmitNotices.Source(name: "FT8/FT4 automatic TX")
    func noteOperatorActivity() { lastOperatorActivity = ProcessInfo.processInfo.systemUptime }
    @Published var isCallingCQContinually = false
    @Published var resumeCQAfterQSO = false
    @Published private(set) var qsoStreamItems: [FT8StreamItem] = []
    @Published private(set) var activeSignalPeaks: [FT8SignalPeak] = []
    @Published private(set) var latestSpectrumMagnitudes: [Float] = []

    // ─── Smart Auto-Hunter Engine ───
    @Published var autoHunterEnabled = false
    @Published var autoHunterCriteria: SmartHunterCriteria = .newDXCC
    @Published var autoHunterMinSNR: Int = -20
    @Published var autoHunterSkipWorked = true
    @Published var autoHunterContinent = "ALL"
    @Published private(set) var autoHunterStatus = "Auto-Hunter standby"

    @Published private(set) var latestOpportunityAlert: FT8OpportunityAlert?
    @Published private(set) var clockSkewAlert: String?

    // Handlers for logging and duplicate checking against local logbook
    var logQSOHandler: ((DigitalContactCompletion) -> Bool)?
    var isCountryWorkedOnBand: ((_ country: String, _ band: String) -> Bool)?
    var isCallWorkedToday: ((_ call: String, _ band: String) -> Bool)?
    var isCallWorked: ((_ call: String) -> Bool)?
    var isGridWorked: ((_ grid: String) -> Bool)?

    // Multi-Rig cluster hooks & identification
    var radioInstanceName: String = "Radio 1"
    var interlockWillTransmit: ((_ engine: FT8EngineService) -> Bool)?
    var interlockDidFinishTransmit: ((_ engine: FT8EngineService) -> Void)?

    private var liveSource: LiveRadioSource?
    private var icomSource: IcomFT8AudioSource?
    private weak var activeIcom: IcomNetworkRadio?
    private weak var activeRig: RigControlClient?
    private var activeInputDevice: String?
    private var activeOutputDevice: String?
    private var decodeTask: Task<Void, Never>?
    private var waterfallTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var transmitTask: Task<Void, Never>?
    private var txOutput: TxAudioOutput?
    private var txPlayer: WaveformPlayer?
    private var sequencer: QSOSequencer?
    private var waterfallFrameCounter = 0
    private var lastWaterfallSlotIndex: Int?
    private var waterfallSlotIndices: [Int] = []
    private var smoothedNoiseFloor: Float = 0.0
    private var smoothedRange: Float = 25.0

    init() {
        automaticTXIdleMinutes = min(120, max(1, UserDefaults.standard.object(forKey: "ft8AutomaticTXIdleMinutes") as? Int ?? 30))
        TransmitShutdown.register("FT8/FT4", isTransmitting: { [weak self] in
            guard let self else { return false }
            return self.transmitTask != nil || self.transmitArmed || self.isCallingCQContinually
        }, producer: true, owner: self, release: { [weak self] in
            guard let self else { return }
            self.transmitArmed = false
            self.isCallingCQContinually = false
            self.autoSequenceEnabled = false
            self.autoHunterEnabled = false
            self.cancelTransmission(reason: "\(TransmitShutdown.releaseReason); receive requested")
        })
        refreshAudioDevices()
        startClock()
    }

    deinit {
        decodeTask?.cancel()
        waterfallTask?.cancel()
        clockTask?.cancel()
        transmitTask?.cancel()
        liveSource?.stop()
        icomSource?.finish()
        txOutput?.stop()
    }

    func configureStation(callsign: String, grid: String) {
        let enteredCall = TransmitIdentity.enteredCallsign(callsign)
        if myCall != enteredCall {
            workedCallsThisSession.removeAll()
            workedEntitiesThisSession.removeAll()
            workedGridsThisSession.removeAll()
            latestOpportunityAlert = nil
        }
        myCall = enteredCall
        myGrid = TransmitIdentity.ft8Locator(grid) ?? String(TransmitIdentity.normalized(grid).prefix(4))
        contestEngine.configureContest(type: contestEngine.contestType, myCall: myCall, myGrid: myGrid)
        if case .failed(let message) = state, TransmitIdentity.isIdentityRefusal(message) {
            state = decodeTask == nil ? .idle : .monitoring
            status = "FT8 engine is ready"
        }
    }

    /// Uses the already connected IC-7300MK2 path and the operator's established
    /// TX parity/audio routing. Receive-side WebSDR timestamps are not used for TX.
    func prepareWebSDRReply(_ text: String, stationCallsign: String, grid: String,
                            dialHz: UInt64, radio: IcomNetworkRadio,
                            usbOutputUID: String?) -> String? {
        guard operatingProtocol == .ft8 else { return "Select FT8 in Radio & Digital first." }
        guard !isTransmitScheduled else {
            return "A transmission is already queued; finish or cancel it first."
        }
        if let issue = WebSDRReplyGuard.dialIssue(dialHz: dialHz,
                                                  ft8DialsHz: FT8BandPreset.common.map(\.frequencyHz)) {
            return issue
        }
        let lanReady = radio.state.isConnected && radio.selectedModel == .ic7300MK2
        let usbReady = IcomUSBRadioDriver.shared.isConnected &&
            IcomUSBRadioDriver.shared.model == .ic7300MK2
        if audioPath == .icomLAN && lanReady || (!usbReady && lanReady) {
            audioPath = .icomLAN
            activeIcom = radio
        } else if usbReady {
            let uid = cleanDevice(inputDevice: usbOutputUID) ?? activeOutputDevice
            refreshAudioDevices()
            guard let uid, outputDevices.contains(where: { $0.uid == uid }) else {
                return "Choose the IC-7300MK2 USB Audio output in FT8 Station before transmitting."
            }
            audioPath = .icomUSB
            activeOutputDevice = uid
        } else {
            return "Connect and select IC-7300MK2 over Icom LAN or USB CI-V in FT8 Station."
        }
        configureStation(callsign: stationCallsign, grid: grid)
        dialFrequencyHz = dialHz
        autoSequenceEnabled = false
        txText = text.uppercased()
        status = "WebSDR reply prepared. Check TX parity and arm TX before sending."
        return nil
    }

    var isTransmitScheduled: Bool { transmitTask != nil }

    func setOperatingProtocol(_ proto: FT8Protocol) {
        guard operatingProtocol != proto else { return }
        contactTracker.reset()
        operatingProtocol = proto
        let band = currentBandName
        if proto == .ft4 {
            if let preset = FT4BandPreset.common.first(where: { $0.band == band }) {
                dialFrequencyHz = preset.frequencyHz
            }
        } else {
            if let preset = FT8BandPreset.common.first(where: { $0.band == band }) {
                dialFrequencyHz = preset.frequencyHz
            }
        }
        applyDialAndMode()

        if state.isMonitoring {
            refreshAudioDevices()
            if audioPath != .icomLAN, let uid = activeInputDevice,
               !inputDevices.contains(where: { $0.uid == uid }) {
                stopMonitoring()
                fail("The selected receive input is unavailable. Select it again before monitoring.")
                return
            }
            if audioPath == .icomLAN, let r = activeIcom {
                startIcomMonitoring(radio: r)
            } else if audioPath == .coreAudio, let rig = activeRig {
                startCoreAudioMonitoring(rig: rig, inputDevice: activeInputDevice, outputDevice: activeOutputDevice)
            } else if audioPath == .icomUSB {
                startIcomUSBMonitoring(inputDevice: activeInputDevice, outputDevice: activeOutputDevice)
            } else if audioPath == .lab599TX500 {
                startTX500Monitoring(inputDevice: activeInputDevice, outputDevice: activeOutputDevice)
            } else if audioPath == .fx4cr {
                startFX4CRMonitoring(inputDevice: activeInputDevice, outputDevice: activeOutputDevice)
            } else if audioPath == .xiegu6100 {
                startXiegu6100Monitoring(inputDevice: activeInputDevice, outputDevice: activeOutputDevice)
            }
        }
        status = "Switched to \(proto == .ft4 ? "FT4 (7.5s slot)" : "FT8 (15s slot)") on \(formattedDial)"
    }

    func toggleOperatingProtocol() {
        setOperatingProtocol(operatingProtocol == .ft8 ? .ft4 : .ft8)
    }

    func toggleContestMode() {
        isContestMode.toggle()
        contestEngine.isContestActive = isContestMode
        if isContestMode {
            contestEngine.configureContest(type: contestEngine.contestType, myCall: myCall, myGrid: myGrid)
            status = "Contest Mode: ACTIVE (\(contestEngine.contestTitle))"
        } else {
            status = "Contest Mode: OFF (Standard FT8/FT4)"
        }
    }

    func refreshAudioDevices() {
        inputDevices = AudioDevices.inputDevices()
        outputDevices = AudioDevices.outputDevices()
    }

    func startIcomMonitoring(radio: IcomNetworkRadio) {
        stopMonitoring()
        guard radio.state.isConnected else {
            fail("Connect the Icom radio before starting FT8 monitoring.")
            return
        }

        audioPath = .icomLAN
        activeIcom = radio
        activeRig = nil
        let source = IcomFT8AudioSource(slotSeconds: slotDuration)
        icomSource = source
        radio.setAudioSampleHandler { [weak source] samples, date in
            source?.push(samples, at: date)
        }
        launchDecode(source: source)
        launchWaterfall(frames: source.frames())
        state = .monitoring
        status = "Listening to \(radio.radioName.isEmpty ? "Icom LAN" : radio.radioName) (48 kHz input, filtered to 12 kHz · \(operatingProtocol == .ft4 ? "FT4" : "FT8"))"
    }

    func startCoreAudioMonitoring(
        rig: RigControlClient,
        inputDevice: String?,
        outputDevice: String?
    ) {
        stopMonitoring()
        audioPath = .coreAudio
        activeRig = rig
        activeIcom = nil
        activeInputDevice = cleanDevice(inputDevice: inputDevice)
        activeOutputDevice = cleanDevice(inputDevice: outputDevice)

        let source = LiveRadioSource(
            device: cleanDevice(inputDevice: inputDevice),
            slotSeconds: slotDuration,
            fftSize: 2048,
            hop: 512,
            fMin: 200,
            fMax: 3_000
        )
        liveSource = source
        launchDecode(source: source)
        launchWaterfall(frames: source.frames())
        state = .monitoring
        status = "Listening to the selected Core Audio input (\(operatingProtocol == .ft4 ? "FT4" : "FT8"))"
    }

    func startIcomUSBMonitoring(
        inputDevice: String?,
        outputDevice: String?
    ) {
        stopMonitoring()
        audioPath = .icomUSB
        activeRig = nil
        activeIcom = nil
        activeInputDevice = cleanDevice(inputDevice: inputDevice)
        activeOutputDevice = cleanDevice(inputDevice: outputDevice)

        let source = LiveRadioSource(
            device: cleanDevice(inputDevice: inputDevice),
            slotSeconds: slotDuration,
            fftSize: 2048,
            hop: 512,
            fMin: 200,
            fMax: 3_000
        )
        liveSource = source
        launchDecode(source: source)
        launchWaterfall(frames: source.frames())
        state = .monitoring
        let modelName = IcomUSBRadioDriver.shared.model.rawValue
        status = "Listening to \(modelName) USB Audio input (\(operatingProtocol == .ft4 ? "FT4" : "FT8"))"
    }

    func startTX500Monitoring(
        inputDevice: String?,
        outputDevice: String?
    ) {
        stopMonitoring()
        audioPath = .lab599TX500
        activeRig = nil
        activeIcom = nil
        activeInputDevice = cleanDevice(inputDevice: inputDevice)
        activeOutputDevice = cleanDevice(inputDevice: outputDevice)

        let source = LiveRadioSource(
            device: cleanDevice(inputDevice: inputDevice),
            slotSeconds: slotDuration,
            fftSize: 2048,
            hop: 512,
            fMin: 200,
            fMax: 3_000
        )
        liveSource = source
        launchDecode(source: source)
        launchWaterfall(frames: source.frames())
        state = .monitoring
        status = "Listening to TX-500 USB Audio input (\(operatingProtocol == .ft4 ? "FT4" : "FT8"))"
    }

    func startFX4CRMonitoring(
        inputDevice: String?,
        outputDevice: String?
    ) {
        stopMonitoring()
        audioPath = .fx4cr
        activeRig = nil
        activeIcom = nil
        activeInputDevice = cleanDevice(inputDevice: inputDevice)
        activeOutputDevice = cleanDevice(inputDevice: outputDevice)

        let source = LiveRadioSource(
            device: cleanDevice(inputDevice: inputDevice),
            slotSeconds: slotDuration,
            fftSize: 2048,
            hop: 512,
            fMin: 200,
            fMax: 3_000
        )
        liveSource = source
        launchDecode(source: source)
        launchWaterfall(frames: source.frames())
        state = .monitoring
        let transportLabel = FX4CRDriver.shared.connectionType == .usb ? "USB-C" : "Bluetooth"
        status = "Listening to FX-4CR Audio input via \(transportLabel) (\(operatingProtocol == .ft4 ? "FT4" : "FT8"))"
    }

    func startXiegu6100Monitoring(
        inputDevice: String?,
        outputDevice: String?
    ) {
        stopMonitoring()
        audioPath = .xiegu6100
        activeRig = nil
        activeIcom = nil
        activeInputDevice = cleanDevice(inputDevice: inputDevice)
        activeOutputDevice = cleanDevice(inputDevice: outputDevice)

        let source = LiveRadioSource(
            device: cleanDevice(inputDevice: inputDevice),
            slotSeconds: slotDuration,
            fftSize: 2048,
            hop: 512,
            fMin: 200,
            fMax: 3_000
        )
        liveSource = source
        launchDecode(source: source)
        launchWaterfall(frames: source.frames())
        state = .monitoring
        status = "Listening to Xiegu X6100 USB Audio input (\(operatingProtocol == .ft4 ? "FT4" : "FT8"))"
    }

    func stopMonitoring() {
        clockSkewAlert = nil
        suggestedTxAudioHz = nil
        quietSpectrumRows.removeAll(keepingCapacity: true)
        decodeTask?.cancel()
        decodeTask = nil
        waterfallTask?.cancel()
        waterfallTask = nil
        liveSource?.stop()
        liveSource = nil
        icomSource?.finish()
        icomSource = nil
        activeIcom?.setAudioSampleHandler(nil)
        if transmitTask == nil {
            state = .idle
            status = "FT8 monitoring stopped"
        }
    }

    // MARK: - Frequency & Message Controls

    func syncTxToRx() {
        txAudioFrequencyHz = rxAudioFrequencyHz
    }

    func syncRxToTx() {
        rxAudioFrequencyHz = txAudioFrequencyHz
    }

    /// "<dx> <my call> <my grid>", or nil while the operator's callsign or locator is not usable.
    func directedGridMessage(to dx: String) -> String? {
        if let issue = TransmitIdentity.refusal(callsign: myCall, grid: myGrid) {
            fail(issue)
            return nil
        }
        return TransmitIdentity.gridMessage(to: dx, callsign: myCall, grid: myGrid)
    }

    func generateStandardMessage(index: Int) -> String {
        // No message is prepared without the operator's own callsign and locator; no default is substituted.
        guard TransmitIdentity.refusal(callsign: myCall, grid: myGrid) == nil else { return "" }
        let target = dxCall.isEmpty ? "CQ" : dxCall
        let grid = myGrid
        let rep = dxReport.isEmpty ? "-10" : dxReport

        switch index {
        case 1:
            // Tx 1: DX MY GRID
            return "\(target) \(myCall) \(grid)"
        case 2:
            // Tx 2: DX MY REPORT
            return "\(target) \(myCall) \(rep)"
        case 3:
            // Tx 3: DX MY R-REPORT
            let sign = rep.hasPrefix("-") || rep.hasPrefix("+") ? "" : "-"
            return "\(target) \(myCall) R\(sign)\(rep.replacingOccurrences(of: "R", with: ""))"
        case 4:
            // Tx 4: DX MY RR73
            return "\(target) \(myCall) RR73"
        case 5:
            // Tx 5: DX MY 73
            return "\(target) \(myCall) 73"
        case 6:
            // Tx 6: CQ MY GRID
            return "CQ \(myCall) \(grid)"
        default:
            return "CQ \(myCall) \(grid)"
        }
    }

    func setTxMessageIndex(_ index: Int) {
        noteOperatorActivity()
        txText = generateStandardMessage(index: index)
    }

    func clearDecodes() {
        decodedRows.removeAll(keepingCapacity: true)
        waterfallRows.removeAll(keepingCapacity: true)
        waterfallSlotIndices.removeAll(keepingCapacity: true)
        waterfallCycleBoundaries.removeAll(keepingCapacity: true)
        lastWaterfallSlotIndex = nil
        waterfallRevision += 1
        activeSignalPeaks.removeAll(keepingCapacity: true)
        cycleDecodeCounts.removeAll(keepingCapacity: true)
        suggestedTxAudioHz = nil
        quietSpectrumRows.removeAll(keepingCapacity: true)
        selectedDecodeID = nil
    }

    func setPreviousCycleCount(_ count: Int) {
        let allowed = min(3, max(1, count))
        guard previousCycleCount != allowed else { return }
        previousCycleCount = allowed
        UserDefaults.standard.set(allowed, forKey: "ft8PreviousCycleCount")
        if let latestCompletedSlotStart { trimDecodedRows(through: latestCompletedSlotStart) }
        if let lastWaterfallSlotIndex {
            trimWaterfallRows(through: lastWaterfallSlotIndex)
            waterfallRevision += 1
        }
    }

    private func trimDecodedRows(through slotStart: Date) {
        let latestIndex = Int((slotStart.timeIntervalSince1970 / slotDuration).rounded(.down))
        let oldestIndex = latestIndex - previousCycleCount
        decodedRows.removeAll {
            Int(($0.slotStart.timeIntervalSince1970 / slotDuration).rounded(.down)) < oldestIndex
        }
        if decodedRows.count > 600 { decodedRows.removeLast(decodedRows.count - 600) }
        if let selectedDecodeID, !decodedRows.contains(where: { $0.id == selectedDecodeID }) {
            self.selectedDecodeID = nil
        }
    }

    private func trimWaterfallRows(through slotIndex: Int) {
        let oldestIndex = slotIndex - previousCycleCount
        let expired = waterfallSlotIndices.prefix { $0 < oldestIndex }.count
        let excess = max(0, waterfallSlotIndices.count - 400)
        let removeCount = max(expired, excess)
        if removeCount > 0 {
            waterfallSlotIndices.removeFirst(removeCount)
            waterfallRows.removeFirst(removeCount)
        }
        waterfallCycleBoundaries.removeAll { $0 >= waterfallRows.count }
    }

    func clearBandActivity() {
        decodedRows.removeAll(keepingCapacity: true)
        activeSignalPeaks.removeAll(keepingCapacity: true)
        selectedDecodeID = nil
    }

    func clearRxStream() {
        qsoStreamItems.removeAll(keepingCapacity: true)
    }

    func dismissOpportunityAlert() {
        latestOpportunityAlert = nil
    }

    func answerOpportunity(_ alert: FT8OpportunityAlert) {
        latestOpportunityAlert = nil
        rxAudioFrequencyHz = alert.frequencyHz
        txAudioFrequencyHz = alert.frequencyHz
        dxCall = alert.callsign
        dxGrid = alert.grid
        let heard = normalizedReport(alert.snrDb)
        dxReport = String(format: "%+03d", heard)
        sequencer = QSOSequencer(
            answer: alert.callsign,
            dxGrid: alert.grid,
            heardSnr: heard,
            myCall: myCall,
            myGrid: myGrid
        )
        txText = sequencer?.message() ?? ""
        sequencePhase = "Answer \(alert.callsign)"
        transmitArmed = true
        status = "Locked onto \(alert.callsign) (\(alert.entityName)) at \(Int(alert.frequencyHz)) Hz; TX armed"
        scheduleTransmission()
    }

    func appendAllTextLog(line: String) {
        Task.detached(priority: .utility) {
            guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
            let dir = appSupport.appendingPathComponent("YAAM/FT8", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fileURL = dir.appendingPathComponent("ALL.TXT")
            let entry = "\(line)\n"
            if let data = entry.data(using: .utf8) {
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    if let handle = try? FileHandle(forWritingTo: fileURL) {
                        handle.seekToEndOfFile()
                        handle.write(data)
                        try? handle.close()
                    }
                } else {
                    try? data.write(to: fileURL)
                }
            }
        }
    }

    func applyDialAndMode() {
        switch audioPath {
        case .icomLAN:
            guard let activeIcom, activeIcom.state.isConnected else {
                fail("Connect the Icom radio first.")
                return
            }
            activeIcom.setFrequencyHz(dialFrequencyHz)
            activeIcom.setUSBDataMode()
            status = "Dial set to \(formattedDial) MHz in USB-D"
        case .coreAudio:
            guard let activeRig, activeRig.state.isConnected else {
                fail("Connect rigctld first.")
                return
            }
            activeRig.setFrequencyHz(dialFrequencyHz)
            activeRig.setMode("USB", passbandHz: 3_000)
            status = "Dial set to \(formattedDial) MHz through rigctld"
        case .lab599TX500:
            let tx500 = Lab599TX500Driver.shared
            guard tx500.isConnected else {
                fail("Connect the Lab599 TX-500 first.")
                return
            }
            tx500.setFrequencyHz(dialFrequencyHz)
            // Fix for Firmware Bug #1: keep transceiver in DIG mode; omit CAT mode override
            status = "Dial set to \(formattedDial) MHz on TX-500 (DIG Mode Preserved)"
        case .icomUSB:
            let icom = IcomUSBRadioDriver.shared
            guard icom.isConnected else {
                fail("Connect the Icom USB radio first.")
                return
            }
            icom.prepareForDigital(frequencyHz: dialFrequencyHz)
            status = "Dial set to \(formattedDial) MHz in USB-D on \(icom.model.rawValue) via USB"
        case .fx4cr:
            let fx = FX4CRDriver.shared
            guard fx.isConnected else {
                fail("Connect the FX-4CR first.")
                return
            }
            fx.setFrequencyHz(dialFrequencyHz)
            fx.setMode("USB")
            let transportLabel = fx.connectionType == .usb ? "USB-C" : "Bluetooth"
            status = "Dial set to \(formattedDial) MHz on FX-4CR via \(transportLabel) in USB"
        case .xiegu6100:
            let xiegu = Xiegu6100Driver.shared
            guard xiegu.isConnected else {
                fail("Connect the Xiegu X6100 first.")
                return
            }
            xiegu.prepareForDigital(frequencyHz: dialFrequencyHz)
            status = "Dial set to \(formattedDial) MHz in USB-D on Xiegu X6100 via USB-C"
        }
    }

    func beginCQ() {
        guard validateIdentity() else { return }
        dxCall = ""
        if isContestMode {
            switch contestEngine.contestType {
            case .cqWWDigi, .arrlRoundup, .generalContest:
                txText = "CQ TEST \(myCall) \(myGrid)"
            }
            sequencePhase = "Contest CQ"
            status = "Contest CQ prepared: \(txText); review and arm TX"
        } else {
            sequencer = QSOSequencer(callCQ: myCall, myGrid: myGrid)
            txText = sequencer?.message() ?? ""
            sequencePhase = "CQ"
            status = "CQ prepared; review the message and arm TX when ready"
        }
    }

    func startContinuousCQ(automatic: Bool = false) {
        guard validateIdentity() else { return }
        if !automatic { noteOperatorActivity() }
        isCallingCQContinually = true
        beginCQ()
        autoSequenceEnabled = true
        qsoStreamItems.append(.status(id: UUID(), time: Date(), text: "~ Started Continuous CQ cycle on \(txParity == .even ? "1st (:00/:30)" : "2nd (:15/:45)") slot", isMilestone: true))
        if transmitArmed && transmitTask == nil {
            scheduleTransmission()
        }
    }

    func stopContinuousCQ() {
        isCallingCQContinually = false
        if sequencer?.phase == .cq || sequencePhase.contains("CQ") {
            cancelTransmission(reason: "CQ stopped by operator")
        }
    }

    func answerCallsign(_ row: FT8DecodedRow, automatic: Bool = false) {
        guard validateIdentity() else { return }
        if !automatic { noteOperatorActivity() }
        guard let caller = row.callerCall, !caller.isEmpty else { return }

        isCallingCQContinually = false
        dxCall = caller
        dxGrid = row.callerGrid ?? ""
        dxReport = String(format: "%+03d", normalizedReport(row.estimatedSNR))

        // Set RX audio frequency to caller
        rxAudioFrequencyHz = row.audioFrequencyHz
        if !lockTxRxFreq {
            txAudioFrequencyHz = row.audioFrequencyHz
        }

        // Add to active QSO stream
        let multTag = row.contestStatus.isMultiplier ? " 🌟 [\(row.contestStatus.badgeLabel)]" : ""
        qsoStreamItems.append(.status(id: UUID(), time: Date(), text: "~ Engaging \(caller) (\(row.countryName))\(multTag)", isMilestone: true))
        qsoStreamItems.append(.rx(row))

        selectForReply(row)
        autoSequenceEnabled = true

        if transmitArmed && transmitTask == nil {
            scheduleTransmission()
        }
    }

    public func engageQueuedCaller(_ queued: ContestQueuedCaller) {
        contactTracker.reset()
        dxCall = queued.callsign
        dxGrid = queued.grid ?? ""
        dxReport = String(format: "%+03d", queued.snr)
        if queued.audioFrequencyHz > 0 {
            txAudioFrequencyHz = Float(queued.audioFrequencyHz)
        }

        let sentExch = isContestMode ? (contestEngine.contestType == .cqWWDigi ? myGrid : String(format: "%03d", contestEngine.currentSerial)) : myGrid
        let multTag = queued.contestStatus.isMultiplier ? " 🌟 [\(queued.contestStatus.badgeLabel)]" : ""

        qsoStreamItems.append(.status(
            id: UUID(),
            time: Date(),
            text: "⚡️ Queue Auto-Engage: Immediately answering queued \(queued.callsign)\(multTag) at \(queued.audioFrequencyHz) Hz!",
            isMilestone: true
        ))

        if isContestMode {
            txText = "\(queued.callsign) \(myCall) \(sentExch)"
            sequencePhase = "Contest Exchange"
        } else {
            txText = "\(queued.callsign) \(myCall) \(myGrid)"
            sequencePhase = "Grid Sent"
        }

        txParity = txParity.toggled
        autoSequenceEnabled = true
        if transmitArmed && transmitTask == nil {
            scheduleTransmission()
        }
    }

    func selectForReply(_ row: FT8DecodedRow) {
        guard validateIdentity(), let caller = row.callerCall, !caller.isEmpty else {
            fail("The selected decode is not a valid message with a callsign.")
            return
        }
        if sequencer?.isComplete == true { contactTracker.reset() }
        selectedDecodeID = row.id
        dxCall = caller
        dxGrid = row.callerGrid ?? ""
        if row.isDirectedToMe { observeContact(row) }
        let heard = normalizedReport(row.estimatedSNR)
        dxReport = String(format: "%+03d", heard)

        if isContestMode {
            // Contest exchange sequencing
            if row.isCQ {
                // We answer their CQ with our call + exchange
                txText = "\(caller) \(myCall) \(myGrid)"
                sequencePhase = "Contest Answer"
            } else if row.text.contains(" R ") || row.text.contains(" R+") || row.text.contains(" R-") {
                // They sent roger + report/grid -> We send confirmation RR73
                txText = "\(caller) \(myCall) RR73"
                sequencePhase = "Contest RR73"
            } else {
                // They answered our CQ with their exchange -> We send Roger + our exchange
                txText = "\(caller) \(myCall) R \(myGrid)"
                sequencePhase = "Contest Roger"
            }
            txParity = DigitalSlotClock.parity(at: row.slotStart, slotSeconds: slotDuration).toggled
            status = "Contest exchange queued for \(caller) (Slot \(txParity == .even ? "Even" : "Odd"))"
        } else {
            if let parsed = row.parsed {
                if parsed.isCQ || row.isCQ {
                    sequencer = QSOSequencer(
                        answer: caller,
                        dxGrid: parsed.grid,
                        heardSnr: heard,
                        myCall: myCall,
                        myGrid: myGrid
                    )
                } else if parsed.toCall == myCall {
                    sequencer = QSOSequencer(
                        resuming: parsed,
                        dxGrid: parsed.grid,
                        heardSnr: heard,
                        myCall: myCall,
                        myGrid: myGrid
                    )
                } else {
                    sequencer = QSOSequencer(
                        answer: caller,
                        dxGrid: parsed.grid,
                        heardSnr: heard,
                        myCall: myCall,
                        myGrid: myGrid
                    )
                }
            } else {
                sequencer = QSOSequencer(
                    answer: caller,
                    dxGrid: row.callerGrid,
                    heardSnr: heard,
                    myCall: myCall,
                    myGrid: myGrid
                )
            }
            txText = sequencer?.message() ?? ""
            sequencePhase = sequencer?.phase.rawValue ?? "Reply"
            txParity = DigitalSlotClock.parity(at: row.slotStart, slotSeconds: slotDuration).toggled
            status = "Reply to \(caller) prepared for the opposite sequence"
        }
    }

    private static func requireTimelySlot(_ slot: Date) throws {
        guard FT8TransmissionTiming.canStart(slot: slot, now: Date()) else { throw FT8RunError.missedSlot }
    }

    func scheduleTransmission() {
        guard !TransmitShutdown.isShuttingDown else { return }
        guard transmitTask == nil else { return }
        guard transmitArmed else {
            fail("Arm TX before scheduling a transmission.")
            return
        }
        guard validateIdentity() else { return }

        let message = txText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !message.isEmpty else {
            fail("Enter or prepare a transmission message first.")
            return
        }
        // The sender in the message must be the operator, and any locator in it must be the operator's own.
        if let issue = TransmitIdentity.ft8MessageRefusal(message, callsign: myCall, grid: myGrid) {
            fail(issue)
            return
        }

        let path = audioPath
        let audioFrequency = min(2_900, max(300, txAudioFrequencyHz))
        let parity = txParity
        let icom = activeIcom
        let rig = activeRig
        let outputDevice = activeOutputDevice
        let proto = operatingProtocol
        let slotSecs = slotDuration

        switch path {
        case .icomLAN:
            guard let icom, icom.state.isConnected else {
                fail("The Icom LAN radio is not connected.")
                return
            }
            icom.transmitArmed = true
        case .coreAudio:
            guard let rig, rig.state.isConnected else {
                fail("rigctld is not connected, so PTT is unavailable.")
                return
            }
        case .lab599TX500:
            guard Lab599TX500Driver.shared.isConnected else {
                fail("The Lab599 TX-500 is not connected.")
                return
            }
        case .icomUSB:
            guard IcomUSBRadioDriver.shared.isConnected else {
                fail("The Icom USB radio is not connected.")
                return
            }
        case .fx4cr:
            guard FX4CRDriver.shared.isConnected else {
                fail("The FX-4CR transceiver is not connected.")
                return
            }
        case .xiegu6100:
            guard Xiegu6100Driver.shared.isConnected else {
                fail("The Xiegu X6100 transceiver is not connected.")
                return
            }
        }

        transmitTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let sampleRate = 48_000
                let waveform = try await Task.detached(priority: .userInitiated) {
                    try FT8Codec.transmitAudio(
                        message,
                        baseFrequencyHz: audioFrequency,
                        protocol: proto,
                        sampleRate: sampleRate,
                        slotSeconds: slotSecs
                    )
                }.value

                applyDialAndMode()
                let slot = DigitalSlotClock.nextSlotStart(parity: parity, after: Date(), slotSeconds: slotSecs)
                state = .waiting(slot)
                status = "TX queued for \(Self.utcTime(slot)) UTC"
                let keyAt = slot.addingTimeInterval(-0.20)
                let wait = keyAt.timeIntervalSinceNow
                if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
                try Task.checkCancellation()

                try Self.requireTimelySlot(slot)

                // Consult Multi-Rig Interlock Coordinator
                if let checkInterlock = interlockWillTransmit, !checkInterlock(self) {
                    state = decodeTask == nil ? .idle : .monitoring
                    status = "TX deferred by Multi-Rig Interlock (another transmitter is active)"
                    transmitTask = nil
                    return
                }

                state = .transmitting
                transmitStartedAt = Date()
                let gain = min(1, max(0.02, txGain))
                transmitProgress = 0
                status = "Transmitting \(message)"

                // Record in active QSO stream
                let txEntry = FT8TxLogEntry(audioFrequencyHz: audioFrequency, text: message, targetCall: dxCall.isEmpty ? nil : dxCall)
                qsoStreamItems.append(.tx(txEntry))
                if qsoStreamItems.count > 150 { qsoStreamItems.removeFirst(qsoStreamItems.count - 150) }
                let dialMHzStr = String(format: "%.6f", Double(dialFrequencyHz) / 1_000_000.0)
                let protoStr = proto == .ft4 ? "FT4" : "FT8"
                appendAllTextLog(line: "\(Self.utcTime(Date())) \(dialMHzStr) Tx \(protoStr) \(Int(audioFrequency)) \(message)")

                switch path {
                case .icomLAN:
                    guard let icom else { throw IcomNetworkError.disconnected }
                    try Self.requireTimelySlot(slot)
                    icom.setPTT(true, maximumDuration: slotSecs)
                    defer {
                        icom.setPTT(false)
                        icom.transmitArmed = false
                    }
                    let progressTask = startProgressClock(duration: slotSecs)
                    defer { progressTask.cancel() }
                    try await icom.transmit(samples: waveform, gain: gain)
                    try Task.checkCancellation()
                case .coreAudio:
                    guard let rig else { throw FT8RunError.rigUnavailable }
                    let player = WaveformPlayer(samples: waveform, amplitude: gain)
                    let output = TxAudioOutput(player: player, sampleRate: 48_000, device: outputDevice)
                    txPlayer = player
                    txOutput = output
                    try Self.requireTimelySlot(slot)
                    defer {
                        output.stop()
                        rig.setPTT(false)
                        txOutput = nil
                        txPlayer = nil
                    }
                    try await rig.setPTTAndVerify(maximumDuration: slotSecs)
                    try Self.requireTimelySlot(slot)
                    try output.start()
                    while !output.isFinished {
                        try Task.checkCancellation()
                        transmitProgress = player.progress
                        try await Task.sleep(for: .milliseconds(50))
                    }
                case .lab599TX500:
                    let tx500 = Lab599TX500Driver.shared
                    guard tx500.isConnected else { throw FT8RunError.rigUnavailable }
                    let player = WaveformPlayer(samples: waveform, amplitude: gain)
                    let output = TxAudioOutput(player: player, sampleRate: 48_000, device: outputDevice)
                    txPlayer = player
                    txOutput = output
                    defer {
                        output.stop()
                        tx500.setPTT(false)
                        tx500.checkFT8Receive()
                        txOutput = nil
                        txPlayer = nil
                    }
                    try await tx500.keyFT8Verified(maximumDuration: slotSecs, before: slot)
                    let untilSlot = slot.timeIntervalSinceNow
                    if untilSlot > 0 { try await Task.sleep(for: .seconds(untilSlot)) }
                    try Task.checkCancellation()
                    // A stalled UI must skip the slot rather than play a partial, late frame.
                    try Self.requireTimelySlot(slot)
                    try Self.requireTimelySlot(slot)
                    try output.start()
                    while !output.isFinished {
                        try Task.checkCancellation()
                        transmitProgress = player.progress
                        try await Task.sleep(for: .milliseconds(50))
                    }
                case .icomUSB:
                    let icom = IcomUSBRadioDriver.shared
                    guard icom.isConnected else { throw FT8RunError.rigUnavailable }
                    let player = WaveformPlayer(samples: waveform, amplitude: gain)
                    let output = TxAudioOutput(player: player, sampleRate: 48_000, device: outputDevice)
                    txPlayer = player
                    txOutput = output
                    try Self.requireTimelySlot(slot)
                    icom.setPTT(true, maximumDuration: slotSecs)
                    defer {
                        output.stop()
                        icom.setPTT(false)
                        txOutput = nil
                        txPlayer = nil
                    }
                    try Self.requireTimelySlot(slot)
                    try output.start()
                    while !output.isFinished {
                        try Task.checkCancellation()
                        transmitProgress = player.progress
                        try await Task.sleep(for: .milliseconds(50))
                    }
                case .fx4cr:
                    let fx = FX4CRDriver.shared
                    guard fx.isConnected else { throw FT8RunError.rigUnavailable }
                    guard fx.connectRTSReleaseConfirmed else { throw FT8RunError.fx4crRTSNotReleased }
                    let player = WaveformPlayer(samples: waveform, amplitude: gain)
                    let output = TxAudioOutput(player: player, sampleRate: 48_000, device: outputDevice)
                    txPlayer = player
                    txOutput = output
                    try Self.requireTimelySlot(slot)
                    fx.setPTT(true, maximumDuration: slotSecs)
                    defer {
                        output.stop()
                        fx.setPTT(false)
                        txOutput = nil
                        txPlayer = nil
                    }
                    try Self.requireTimelySlot(slot)
                    try output.start()
                    while !output.isFinished {
                        try Task.checkCancellation()
                        transmitProgress = player.progress
                        try await Task.sleep(for: .milliseconds(50))
                    }
                case .xiegu6100:
                    let xiegu = Xiegu6100Driver.shared
                    guard xiegu.isConnected else { throw FT8RunError.rigUnavailable }
                    let player = WaveformPlayer(samples: waveform, amplitude: gain)
                    let output = TxAudioOutput(player: player, sampleRate: 48_000, device: outputDevice)
                    txPlayer = player
                    txOutput = output
                    try Self.requireTimelySlot(slot)
                    xiegu.setPTT(true, maximumDuration: slotSecs)
                    defer {
                        output.stop()
                        xiegu.setPTT(false)
                        txOutput = nil
                        txPlayer = nil
                    }
                    try Self.requireTimelySlot(slot)
                    try output.start()
                    while !output.isFinished {
                        try Task.checkCancellation()
                        transmitProgress = player.progress
                        try await Task.sleep(for: .milliseconds(50))
                    }
                }

                if let parsed = QSOMessages.parse(message), parsed.toCall == dxCall, !dxCall.isEmpty {
                    contactTracker.observe(call: dxCall, grid: dxGrid, protocolName: protoStr, band: currentBandName,
                        stationCall: myCall, stationGrid: myGrid, at: transmitStartedAt ?? slot,
                        transmitHz: DigitalContactTracker.rfFrequency(dialHz: dialFrequencyHz, audioHz: audioFrequency), sentReport: parsed.report)
                }
                transmitProgress = 1
                state = decodeTask == nil ? .idle : .monitoring
                status = "\(protoStr) transmission completed; PTT released"
                interlockDidFinishTransmit?(self)
            } catch is CancellationError {
                releasePTT()
                state = decodeTask == nil ? .idle : .monitoring
                status = "\(proto == .ft4 ? "FT4" : "FT8") transmission cancelled; PTT released"
                interlockDidFinishTransmit?(self)
            } catch {
                releasePTT()
                fail(error.localizedDescription)
                interlockDidFinishTransmit?(self)
            }
            transmitTask = nil
        }
    }

    func cancelTransmission(reason: String = "Transmission cancelled") {
        guard transmitTask != nil || state == .transmitting else { return }
        transmitTask?.cancel()
        transmitTask = nil
        txOutput?.stop()
        txOutput = nil
        txPlayer = nil
        releasePTT()
        transmitProgress = 0
        state = decodeTask == nil ? .idle : .monitoring
        status = reason
        interlockDidFinishTransmit?(self)
    }

    func rememberLoggedContact(_ callsign: String, grid: String, band: String) {
        let call = callsign.uppercased()
        workedCallsThisSession.insert(call)
        let country = (CTYDatabaseManager.shared.lookup(callsign: call)?.entity.entityName
                       ?? DXCCDatabase.resolve(callsign: call).entityName).lowercased()
        workedEntitiesThisSession.insert("\(band.lowercased())|\(country)")
        if grid.count >= 4 { workedGridsThisSession.insert(String(grid.uppercased().prefix(4))) }
        if let alert = latestOpportunityAlert,
           alert.callsign.uppercased() == call || alert.entityName.lowercased() == country {
            latestOpportunityAlert = nil
        }
        for i in decodedRows.indices where decodedRows[i].callerCall?.uppercased() == call {
            decodedRows[i].isNewDXCC = false
            decodedRows[i].isNewGrid = false
            decodedRows[i].isNewCall = false
        }
    }

    func runSelfTest() {
        selfTestStatus = "Running codec and timing checks..."
        Task { [weak self] in
            do {
                let passed = try await Task.detached(priority: .userInitiated) {
                    guard IcomNetworkRadio.protocolSelfTest() else { throw FT8RunError.civSelfTestFailed }
                    let message = "CQ K1ABC FN42"
                    let tones = try FT8Codec.encode(message, protocol: .ft8)
                    guard tones.count == 79 else { throw FT8RunError.codecSelfTestFailed }
                    let audio = try FT8Codec.transmitAudio(
                        message,
                        baseFrequencyHz: 1_500,
                        protocol: .ft8,
                        sampleRate: 12_000
                    )
                    guard audio.count == 180_000, audio.allSatisfy(\.isFinite) else {
                        throw FT8RunError.codecSelfTestFailed
                    }
                    let decoded = try FT8Codec.decode(
                        samples: audio,
                        sampleRate: 12_000,
                        protocol: .ft8,
                        maxMessages: 8
                    )
                    let next = SlotClock.nextSlotStart(parity: .even, after: Date())
                    guard next > Date(), SlotClock.parity(at: next) == .even else {
                        throw FT8RunError.clockSelfTestFailed
                    }
                    return decoded.contains { $0.text == message }
                }.value
                self?.selfTestStatus = passed
                    ? "Passed: CI-V, safe UDP, FT8 encode/decode, audio, and UTC slot clock"
                    : "FT8 loopback decode did not reproduce the test message"
            } catch {
                self?.selfTestStatus = "Failed: \(error.localizedDescription)"
            }
        }
    }

    var formattedDial: String {
        AmateurBandPlan.formattedMHz(Double(dialFrequencyHz) / 1_000_000)
    }

    var selectedDecode: FT8DecodedRow? {
        decodedRows.first { $0.id == selectedDecodeID }
    }

    private func launchDecode<Source: AudioSource>(source: Source) {
        let proto = operatingProtocol
        decodeTask = Task.detached(priority: .userInitiated) { [weak self] in
            for await slot in source.slots() {
                guard !Task.isCancelled else { break }
                let expanded = await self?.expandedDecodeEnabled ?? false
                let messages = (try? FT8StationDecoder.decode(
                    samples: slot.samples,
                    sampleRate: slot.sampleRate,
                    protocol: proto,
                    expanded: expanded
                )) ?? []
                guard !Task.isCancelled else { break }
                await self?.consume(messages: messages, start: slot.startTime ?? Date())
            }
        }
    }

    private func launchWaterfall(frames: AsyncStream<SpectrumFrame>) {
        waterfallTask = Task.detached(priority: .utility) { [weak self] in
            for await frame in frames {
                guard !Task.isCancelled else { break }
                await self?.consume(frame)
            }
        }
    }

    private func consume(messages: [FT8StationDetection], start: Date) {
        latestCompletedSlotStart = start
        cycleDecodeCounts.insert((slot: start, count: messages.count), at: 0)
        if cycleDecodeCounts.count > 24 { cycleDecodeCounts.removeLast(cycleDecodeCounts.count - 24) }
        let currentBand = currentBandName
        let dialMHzStr = String(format: "%.6f", Double(dialFrequencyHz) / 1_000_000.0)
        let slotUtc = Self.utcTime(start)
        let protoStr = operatingProtocol == .ft4 ? "FT4" : "FT8"

        var rows = messages.map { FT8DecodedRow(message: $0.message, slotStart: start, myCall: myCall, myGrid: myGrid, timeCorrection: $0.timeCorrection) }
        for i in rows.indices {
            guard let call = rows[i].callerCall else { continue }
            if let entity = CTYDatabaseManager.shared.lookup(callsign: call)?.entity {
                rows[i].countryName = entity.entityName
                rows[i].countryFlag = entity.flagEmoji
                rows[i].continent = entity.continent
            }
            rows[i].loggedSubdivision = loggedSubdivisionForCall?(call)
        }

        // Contest multiplier & dupe analysis:
        if isContestMode {
            for i in rows.indices {
                if let caller = rows[i].callerCall, !caller.isEmpty {
                    rows[i].contestStatus = contestEngine.analyzeDecodedStation(
                        callsign: caller,
                        grid: rows[i].callerGrid,
                        band: currentBand
                    )
                }
            }
        }

        // Determine if new DXCC, new Grid, or new Call
        for i in rows.indices {
            let country = rows[i].countryName
            if rows[i].callerCall != nil && rows[i].continent != "??" && !country.isEmpty && country != "Unknown" && country != "International" {
                let worked = isCountryWorkedOnBand?(country, currentBand) ?? true
                rows[i].isNewDXCC = !worked && !workedEntitiesThisSession.contains("\(currentBand.lowercased())|\(country.lowercased())")
            }
            if let grid = rows[i].callerGrid, grid.count >= 4 {
                let gridWorked = isGridWorked?(grid) ?? true
                rows[i].isNewGrid = !gridWorked && !workedGridsThisSession.contains(String(grid.uppercased().prefix(4)))
            }
            if let call = rows[i].callerCall, !call.isEmpty {
                let callWorked = isCallWorked?(call) ?? true
                rows[i].isNewCall = !callWorked && !workedCallsThisSession.contains(call.uppercased())
            }

            // Continuous ALL.TXT default logging
            let snrStr = String(format: "%+03d", Int(rows[i].estimatedSNR.rounded()))
            let dtStr = String(format: "%+.1f", rows[i].timeOffset)
            let freqStr = String(format: "%04d", Int(rows[i].audioFrequencyHz.rounded()))
            appendAllTextLog(line: "\(slotUtc) \(dialMHzStr) Rx \(protoStr) \(snrStr) \(dtStr) \(freqStr) \(rows[i].text)")

            // Check for high-value opportunity alert (New Multiplier, New DXCC or New Grid calling CQ)
            let isHighValue = rows[i].contestStatus.isMultiplier || rows[i].isNewDXCC || rows[i].isNewGrid
            if rows[i].isCQ && isHighValue && rows[i].callerCall != myCall && !workedCallsThisSession.contains(rows[i].callerCall?.uppercased() ?? "") && !(isCallWorkedToday?(rows[i].callerCall ?? "", currentBand) ?? false) {
                if let call = rows[i].callerCall {
                    latestOpportunityAlert = FT8OpportunityAlert(
                        callsign: call,
                        entityName: rows[i].contestStatus.isMultiplier ? rows[i].contestStatus.badgeLabel : rows[i].countryName,
                        flag: rows[i].countryFlag,
                        continent: rows[i].continent,
                        grid: rows[i].callerGrid ?? "",
                        frequencyHz: rows[i].audioFrequencyHz,
                        snrDb: rows[i].estimatedSNR,
                        isNewDXCC: rows[i].isNewDXCC,
                        isNewGrid: rows[i].isNewGrid
                    )
                }
            }
        }

        // No network time measurement is available here. Never diagnose the local clock from peer DT alone.
        clockSkewAlert = FT8TimingDiagnostic.warning(offsets: rows.map { Double($0.timeOffset) })

        if !rows.isEmpty {
            decodedRows.insert(contentsOf: rows, at: 0)

            // Update active signal peaks for spectrum overlay
            let newPeaks = rows.compactMap { r -> FT8SignalPeak? in
                guard let c = r.callerCall, !c.isEmpty else { return nil }
                return FT8SignalPeak(
                    callsign: c,
                    frequencyHz: r.audioFrequencyHz,
                    snrDb: r.estimatedSNR,
                    isCQ: r.isCQ,
                    isDirectedToMe: r.isDirectedToMe,
                    timestamp: r.slotStart
                )
            }
            let cutoff = Date().addingTimeInterval(-35)
            activeSignalPeaks = (activeSignalPeaks.filter { $0.timestamp > cutoff } + newPeaks)
        }

        trimDecodedRows(through: start)

        // Stream decodes near rxAudioFrequencyHz or directed to me or from dxCall into qsoStreamItems
        for row in rows {
            let isFreqMatch = abs(row.audioFrequencyHz - rxAudioFrequencyHz) <= 60
            let isPartyMatch = row.isDirectedToMe || (!dxCall.isEmpty && row.callerCall?.uppercased() == dxCall.uppercased())
            if isFreqMatch || isPartyMatch {
                qsoStreamItems.append(.rx(row))
                if qsoStreamItems.count > 150 { qsoStreamItems.removeFirst(qsoStreamItems.count - 150) }
            }
        }

        consumeSequence(rows)

        // Evaluate Auto-Hunter if enabled
        evaluateAutoHunter(with: rows)

        status = rows.isEmpty
            ? "Decoded slot \(slotUtc); no FT8 messages found"
            : "Decoded \(rows.count) FT8 message\(rows.count == 1 ? "" : "s") at \(slotUtc)"
    }

    private func consume(_ frame: SpectrumFrame) {
        waterfallFrameCounter += 1
        guard waterfallFrameCounter.isMultiple(of: 2) else { return }
        let normalized = normalizeSpectrum(frame.magnitudesDB)
        guard !normalized.isEmpty else { return }
        if quietSpectrumDial != dialFrequencyHz {
            quietSpectrumDial = dialFrequencyHz
            quietSpectrumRows.removeAll(keepingCapacity: true)
            suggestedTxAudioHz = nil
        }
        if state != .transmitting {
            if quietSpectrumRows.last?.count != normalized.count { quietSpectrumRows.removeAll(keepingCapacity: true) }
            quietSpectrumRows.append(normalized)
            if quietSpectrumRows.count > 180 { quietSpectrumRows.removeFirst(quietSpectrumRows.count - 180) }
            if Date().timeIntervalSince(quietSpectrumUpdatedAt) >= 2 {
                quietSpectrumUpdatedAt = Date()
                suggestedTxAudioHz = FT8QuietFrequencyAdvisor.suggest(
                    rows: quietSpectrumRows, minimumHz: frame.fMin, binHz: frame.binHz,
                    bandwidthHz: operatingProtocol == .ft4 ? 90 : 50,
                    occupied: activeSignalPeaks.filter { Date().timeIntervalSince($0.timestamp) < 35 }.map(\.frequencyHz)
                )
            }
        }
        let slotIndex = Int(((frame.time ?? Date()).timeIntervalSince1970 / slotDuration).rounded(.down))
        waterfallCycleBoundaries = waterfallCycleBoundaries.map { $0 + 1 }.filter { $0 < 400 }
        if let lastWaterfallSlotIndex, lastWaterfallSlotIndex != slotIndex {
            waterfallCycleBoundaries.insert(0, at: 0)
        }
        lastWaterfallSlotIndex = slotIndex
        waterfallRevision += 1
        waterfallSlotIndices.append(slotIndex)
        waterfallRows.append(normalized)
        trimWaterfallRows(through: slotIndex)
        latestSpectrumMagnitudes = normalized
    }

    private func greedyScore(_ row: FT8DecodedRow) -> Int {
        var score = 0
        if isContestMode {
            if row.contestStatus.isMultiplier {
                score += 500 // Multipliers take highest priority in contesting!
            }
            if row.contestStatus.isDupe {
                score -= 1000 // Heavily penalize dupes
            } else {
                score += row.contestStatus.points * 25
            }
        }
        if row.isNewDXCC { score += 100 }
        if row.isNewGrid { score += 50 }
        if row.isNewCall { score += 30 }
        score += Int(row.estimatedSNR) + 30
        if let km = row.distanceKm { score += min(20, Int(km / 1000)) }
        return score
    }

    private func evaluateAutoHunter(with rows: [FT8DecodedRow]) {
        guard autoHunterEnabled, !rows.isEmpty else { return }
        // Don't interrupt an ongoing exchange
        if let seq = sequencer, !seq.isComplete && seq.phase != .cq {
            return
        }

        let minSNR = Float(autoHunterMinSNR)
        let currentBand = currentBandName

        let cqs = rows.filter { row in
            guard row.isCQ, let caller = row.callerCall, !caller.isEmpty else { return false }
            if caller == myCall { return false }
            if row.estimatedSNR < minSNR { return false }
            if autoHunterSkipWorked && (isCallWorkedToday?(caller, currentBand) ?? false) {
                return false
            }
            if autoHunterContinent != "ALL" && row.continent != autoHunterContinent {
                return false
            }
            return true
        }

        guard !cqs.isEmpty else {
            autoHunterStatus = "Auto-Hunter: Monitoring... no qualifying CQs found in last slot (Min SNR: \(autoHunterMinSNR) dB)"
            return
        }

        let bestTarget: FT8DecodedRow?
        switch autoHunterCriteria {
        case .newDXCC:
            bestTarget = cqs.max(by: { greedyScore($0) < greedyScore($1) })
        case .maxDistance:
            bestTarget = cqs.max(by: { ($0.distanceKm ?? 0) < ($1.distanceKm ?? 0) })
        case .maxSNR:
            bestTarget = cqs.max(by: { $0.estimatedSNR < $1.estimatedSNR })
        case .newGrid:
            bestTarget = cqs.first(where: { $0.isNewGrid }) ?? cqs.first
        case .firstInSlot:
            bestTarget = cqs.first
        }

        guard let target = bestTarget, let targetCall = target.callerCall else { return }
        autoHunterStatus = "🎯 Auto-Hunter: Locked onto \(targetCall) (\(target.countryName), \(Int(target.distanceKm ?? 0)) km, \(Int(target.estimatedSNR)) dB) · Answering!"
        answerCallsign(target, automatic: true)
    }

    private func observeContact(_ row: FT8DecodedRow) {
        guard row.isDirectedToMe, let call = row.callerCall, call == dxCall else { return }
        contactTracker.observe(call: call, grid: row.callerGrid ?? dxGrid, protocolName: operatingProtocol == .ft4 ? "FT4" : "FT8",
            band: currentBandName, stationCall: myCall, stationGrid: myGrid, at: row.slotStart,
            receiveHz: DigitalContactTracker.rfFrequency(dialHz: dialFrequencyHz, audioHz: row.audioFrequencyHz), receivedReport: row.parsed?.report)
    }

    @discardableResult func saveCurrentContact() -> Bool {
        saveCompletedContact(dxCall, endingAt: Date())
    }
    private func saveCompletedContact(_ call: String, endingAt: Date) -> Bool {
        guard let completion = contactTracker.completion(call: call, at: endingAt), let handler = logQSOHandler else {
            status = "Exchange completed; contact timing is incomplete. Review and log it manually."
            return false
        }
        let saved = handler(completion)
        if !saved { status = "Exchange completed; contact could not be saved. Check the active station and logbook." }
        qsoStreamItems.append(.status(id: UUID(), time: endingAt,
            text: saved ? "Contact with \(call) saved to the logbook" : "Contact with \(call) was not saved; check the active station/logbook", isMilestone: true))
        return saved
    }

    private func consumeSequence(_ rows: [FT8DecodedRow]) {
        for row in rows where row.isDirectedToMe { observeContact(row) }
        // Continuous CQ handling:
        if isCallingCQContinually {
            let callers = rows.filter { $0.isDirectedToMe }
            if !callers.isEmpty {
                isCallingCQContinually = false
                let bestCaller = callers.max(by: { greedyScore($0) < greedyScore($1) }) ?? callers[0]
                let multBadge = bestCaller.contestStatus.isMultiplier ? " 🌟 [\(bestCaller.contestStatus.badgeLabel)]" : ""
                qsoStreamItems.append(.status(id: UUID(), time: Date(), text: "~ Answered by \(bestCaller.callerCall ?? "")\(multBadge) (Score \(greedyScore(bestCaller)))! Engaging...", isMilestone: true))

                // Auto-queue all competing callers in pileup!
                if isContestMode && contestEngine.autoQueueIncomingCallers {
                    let otherCallers = callers.filter { $0.callerCall != bestCaller.callerCall }
                    for other in otherCallers {
                        if let call = other.callerCall {
                            _ = contestEngine.enqueueCaller(
                                callsign: call,
                                grid: other.callerGrid,
                                countryName: other.countryName,
                                countryFlag: other.countryFlag,
                                snr: Int(other.estimatedSNR),
                                audioFrequencyHz: Int(other.audioFrequencyHz),
                                band: currentBandName,
                                activeDX: bestCaller.callerCall,
                                source: .nativeFT8
                            )
                        }
                    }
                    if !otherCallers.isEmpty {
                        qsoStreamItems.append(.status(id: UUID(), time: Date(), text: "📥 Queued \(otherCallers.count) competing callers into Smart Runner Queue", isMilestone: false))
                    }
                }

                answerCallsign(bestCaller, automatic: true)
                return
            } else if autoSequenceEnabled && transmitArmed && transmitTask == nil {
                // Repeat CQ on the next matching parity slot
                beginCQ()
                scheduleTransmission()
                return
            }
        }

        if isContestMode {
            // Check for additional callers during active QSO and queue them
            if contestEngine.autoQueueIncomingCallers {
                let callersCallingMe = rows.filter { $0.isDirectedToMe && $0.callerCall != dxCall }
                for caller in callersCallingMe {
                    if let call = caller.callerCall {
                        _ = contestEngine.enqueueCaller(
                            callsign: call,
                            grid: caller.callerGrid,
                            countryName: caller.countryName,
                            countryFlag: caller.countryFlag,
                            snr: Int(caller.estimatedSNR),
                            audioFrequencyHz: Int(caller.audioFrequencyHz),
                            band: currentBandName,
                            activeDX: dxCall,
                            source: .nativeFT8
                        )
                    }
                }
            }

            // Contest Sequence Handler
            if !dxCall.isEmpty {
                if let targetRow = rows.first(where: { $0.callerCall == dxCall && ($0.isDirectedToMe || $0.text.contains(myCall)) }) {
                    if targetRow.text.contains("RR73") || targetRow.text.contains(" 73") {
                        // Contest QSO Finished & Logged!
                        let completedDX = dxCall
                        let currentBand = currentBandName
                        let dialMHz = Double(dialFrequencyHz) / 1_000_000.0

                        let logged = contestEngine.logContestQSO(
                            callsign: completedDX,
                            band: currentBand,
                            mode: operatingProtocol == .ft4 ? "FT4" : "FT8",
                            frequencyHz: dialFrequencyHz,
                            sentReport: dxReport,
                            rcvdReport: String(format: "%+03d", normalizedReport(targetRow.estimatedSNR)),
                            sentExchange: myGrid,
                            rcvdExchange: dxGrid,
                            grid: dxGrid
                        )

                        let multBadge = logged?.isGridMultiplier == true || logged?.isDXCCMultiplier == true ? " 🌟 [MULT!]" : ""
                        qsoStreamItems.append(.status(id: UUID(), time: Date(), text: "🏆 Contest exchange with \(completedDX) completed! +\(logged?.points ?? 0) PTS\(multBadge)", isMilestone: true))
                        status = "Contest QSO with \(completedDX) logged! Claimed Score: \(contestEngine.claimedScore)"

                        let saved = saveCompletedContact(completedDX, endingAt: Date())
                        if saved { rememberLoggedContact(completedDX, grid: dxGrid, band: currentBand) }
                        appendAllTextLog(line: "\(Self.utcTime(Date())) \(dialMHz) Contest contact \(saved ? "saved" : "not saved"): \(completedDX) \(dxGrid) \(operatingProtocol == .ft4 ? "FT4" : "FT8") \(currentBand)")

                        dxCall = ""

                        // Zero-Idle Auto-Engage next caller from Smart Queue!
                        if contestEngine.autoEngageNext, let nextCaller = contestEngine.popNextCaller() {
                            engageQueuedCaller(nextCaller)
                            return
                        }

                        if resumeCQAfterQSO {
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1))
                                if self.resumeCQAfterQSO && self.transmitArmed {
                                    self.startContinuousCQ(automatic: true)
                                }
                            }
                        }
                        return
                    } else if targetRow.text.contains(" R ") || targetRow.text.contains(" R+") || targetRow.text.contains(" R-") || targetRow.callerGrid != nil {
                        // Received Roger/Exchange, reply with confirmation RR73
                        txText = "\(dxCall) \(myCall) RR73"
                        sequencePhase = "Contest RR73"
                        if autoSequenceEnabled && transmitArmed && transmitTask == nil {
                            scheduleTransmission()
                        }
                        return
                    }
                }
            }
        }

        guard var sequencer else { return }
        for row in rows {
            guard let parsed = row.parsed else { continue }
            if sequencer.receive(parsed, snr: normalizedReport(row.estimatedSNR)) {
                self.sequencer = sequencer
                sequencePhase = sequencer.phase.rawValue
                txText = sequencer.message() ?? ""

                if sequencer.isComplete {
                    autoSequenceEnabled = false
                    let completedDX = sequencer.dxCall
                    let currentBand = currentBandName
                    let dialMHz = Double(dialFrequencyHz) / 1_000_000.0

                    qsoStreamItems.append(.status(id: UUID(), time: Date(), text: "★ Exchange with \(completedDX) completed; saving contact…", isMilestone: true))
                    status = "FT8 exchange with \(completedDX) is complete; logged to YAAM Log Table"

                    // Auto-log to Log Table!
                    let saved = saveCompletedContact(completedDX, endingAt: Date())
                    if saved { rememberLoggedContact(completedDX, grid: dxGrid, band: currentBand) }
                    appendAllTextLog(line: "\(Self.utcTime(Date())) \(dialMHz) Contact \(saved ? "saved" : "not saved"): \(completedDX) \(dxGrid) \(operatingProtocol == .ft4 ? "FT4" : "FT8") \(currentBand)")

                    // Zero-Idle Auto-Engage next caller if queued
                    if contestEngine.autoEngageNext, let nextCaller = contestEngine.popNextCaller() {
                        engageQueuedCaller(nextCaller)
                        return
                    }

                    // Resume CQ if desired
                    if resumeCQAfterQSO {
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(2))
                            if self.resumeCQAfterQSO && self.transmitArmed {
                                self.startContinuousCQ(automatic: true)
                            }
                        }
                    }
                } else if autoSequenceEnabled, transmitArmed, transmitTask == nil {
                    scheduleTransmission()
                }
                return
            }
        }
    }

    private func normalizeSpectrum(_ values: [Float]) -> [Float] {
        let finite = values.filter(\.isFinite).sorted()
        guard finite.count > 10 else { return [] }
        let currentFloor = finite[finite.count / 4]
        let currentPeak = finite[(finite.count * 49) / 50]

        if smoothedNoiseFloor == 0 {
            smoothedNoiseFloor = currentFloor
            smoothedRange = max(18.0, currentPeak - currentFloor)
        } else {
            smoothedNoiseFloor = 0.94 * smoothedNoiseFloor + 0.06 * currentFloor
            let currentSpan = max(20.0, currentPeak - smoothedNoiseFloor)
            smoothedRange = 0.94 * smoothedRange + 0.06 * currentSpan
        }

        let floor = smoothedNoiseFloor
        let span = max(18.0, smoothedRange)

        return values.map { value in
            guard value.isFinite else { return 0 }
            let norm = (value - floor) / span
            let clamped = min(1.0, max(0.0, norm))
            return pow(clamped, 1.15)
        }
    }

    private func startClock() {
        clockTask?.cancel()
        clockTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.checkAutomaticTXInactivity()
                let now = Date().timeIntervalSince1970
                let elapsedInSlot = now.truncatingRemainder(dividingBy: slotDuration)
                let remaining = max(0, slotDuration - elapsedInSlot)
                slotProgress = min(1.0, max(0.0, elapsedInSlot / slotDuration))
                slotRemainingSeconds = remaining
                secondsToNextTX = DigitalSlotClock.secondsUntilNextSlot(parity: txParity, after: Date(), slotSeconds: slotDuration)

                // Sync live meters from radio
                if let icom = self.activeIcom {
                    self.livePowerWatts = icom.rfPowerWatts
                    self.liveSWR = icom.swr
                    self.liveALC = icom.alcLevel
                    self.liveSMeter = icom.sMeterUnits
                } else if self.audioPath == .lab599TX500 {
                    let tx500 = Lab599TX500Driver.shared
                    self.livePowerWatts = Double(tx500.powerWatts)
                    self.liveSMeter = tx500.sMeterValue
                } else if self.audioPath == .icomUSB {
                    let icom = IcomUSBRadioDriver.shared
                    self.livePowerWatts = icom.rfPowerWatts
                    self.liveSWR = icom.swr
                    self.liveALC = icom.alcLevel
                    self.liveSMeter = icom.sMeterValue
                } else if self.audioPath == .xiegu6100 {
                    let xiegu = Xiegu6100Driver.shared
                    self.livePowerWatts = Double(xiegu.powerWatts)
                    self.liveSWR = xiegu.swr
                    self.liveALC = xiegu.alcLevel
                    self.liveSMeter = xiegu.sMeterValue
                }

                let meterTime: Date? = switch self.audioPath {
                case .icomLAN: self.activeIcom?.swrUpdatedAt
                case .icomUSB: IcomUSBRadioDriver.shared.swrUpdatedAt
                case .xiegu6100: Xiegu6100Driver.shared.swrUpdatedAt
                default: nil
                }
                if self.swrTripGuard.shouldStop(
                    enabled: self.stopTxOnHighSWR,
                    startedAt: self.state == .transmitting ? self.transmitStartedAt : nil,
                    power: self.livePowerWatts, swr: self.liveSWR, sampledAt: meterTime, now: Date()
                ) {
                    self.isCallingCQContinually = false
                    self.autoSequenceEnabled = false
                    self.autoHunterEnabled = false
                    self.cancelTransmission(reason: "TX stopped: measured SWR above 2.5")
                    self.transmitArmed = false
                    self.qsoStreamItems.append(.status(id: UUID(), time: Date(), text: "SWR protection: TX stopped and disarmed (above 2.5).", isMilestone: true))
                }

                // UI telemetry does not drive slot scheduling. When completely idle,
                // update once per second to conserve CPU. When operating, armed, or
                // transmitting, 5 updates per second keep the countdown smooth.
                let isIdle = self.state == .idle && !self.transmitArmed && !self.isCallingCQContinually && !self.autoSequenceEnabled && !self.autoHunterEnabled
                let sleepMs = isIdle ? 1000 : 200
                try? await Task.sleep(for: .milliseconds(sleepMs))
            }
        }
    }

    private func startProgressClock(duration: TimeInterval) -> Task<Void, Never> {
        let started = Date()
        return Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.transmitProgress = min(1, Float(Date().timeIntervalSince(started) / duration))
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func releasePTT() {
        activeIcom?.setPTT(false)
        activeIcom?.transmitArmed = false
        activeRig?.setPTT(false)
        Lab599TX500Driver.shared.setPTT(false)
        IcomUSBRadioDriver.shared.setPTT(false)
        FX4CRDriver.shared.setPTT(false)
        Xiegu6100Driver.shared.setPTT(false)
    }

    private func validateIdentity() -> Bool {
        if let issue = TransmitIdentity.refusal(callsign: myCall, grid: myGrid) {
            fail(issue)
            return false
        }
        return true
    }

    private func normalizedReport(_ estimate: Float) -> Int {
        min(10, max(-30, Int(estimate.rounded())))
    }

    private func cleanDevice(inputDevice: String?) -> String? {
        guard let inputDevice else { return nil }
        let trimmed = inputDevice.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func checkAutomaticTXInactivity(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard transmitArmed || isCallingCQContinually || autoHunterEnabled || autoSequenceEnabled else { return }
        guard now - lastOperatorActivity >= Double(automaticTXIdleMinutes) * 60 else { return }
        stopAutomaticTX(reason: "Automatic TX stopped after \(automaticTXIdleMinutes) minutes without operator activity at \(TXLimits.utc()). Check the radio before arming TX again.")
    }

    private func stopAutomaticTX(reason: String) {
        isCallingCQContinually = false
        autoSequenceEnabled = false
        autoHunterEnabled = false
        cancelTransmission(reason: reason)
        transmitArmed = false
        status = reason
        TransmitNotices.shared.post(automaticTXNotice, text: reason)
    }

    private func fail(_ message: String) {
        if transmitArmed || isCallingCQContinually || autoSequenceEnabled || transmitTask != nil {
            stopAutomaticTX(reason: "\(message) Automatic TX stopped at \(TXLimits.utc()); receive is unconfirmed. Check the radio locally.")
        }
        state = .failed(message)
        status = message
    }

    nonisolated private static func utcTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}

nonisolated private enum FT8RunError: LocalizedError, Sendable {
    case rigUnavailable
    case fx4crRTSNotReleased
    case missedSlot
    case civSelfTestFailed
    case codecSelfTestFailed
    case clockSelfTestFailed

    var errorDescription: String? {
        switch self {
        case .missedSlot: return "The transmit slot was missed; no late frame was started. Queue the next slot."
        case .rigUnavailable: return "rigctld became unavailable during transmit."
        case .fx4crRTSNotReleased: return "FX-4CR RTS release was not confirmed; FT8 audio was not started. Reconnect and verify receive before retrying."
        case .civSelfTestFailed: return "CI-V frequency encoding self-test failed."
        case .codecSelfTestFailed: return "FT8 codec self-test failed."
        case .clockSelfTestFailed: return "UTC slot clock self-test failed."
        }
    }
}
