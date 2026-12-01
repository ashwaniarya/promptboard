import Foundation

public struct Run: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable { case running, needsYou = "needs_you", failed, stale, ended }
    public enum Outcome: String, Codable, Sendable { case complete, aborted }
    public enum Seat: String, Codable, CaseIterable, Sendable {
        case farLeft = "L", left = "l", center = "C", right = "r", farRight = "R"
    }
    public enum Register: String, Codable, Sendable { case high, low }

    public struct Step: Codable, Equatable, Sendable {
        public enum Status: String, Codable, Sendable {
            case pending, running, done, skipped, looping, needsYou = "needs_you", failed
        }
        public enum Origin: String, Codable, Sendable { case chain, user, agent }

        public var id: UUID
        public var index: Int
        public var text: String
        public var origin: Origin
        public var promptID: UUID?
        public var repeatMax: Int?
        public var passes: Int
        public var status: Status
        public var version: Int
        public var editedAfterRun: Bool
        public var textEdited: Bool
        public var agentReadVersion: Int?
        public var note: String?
        public var userNote: String?
        public var output: String?
        public var links: [String]
        public var updatedAt: Date

        public init(index: Int, text: String, origin: Origin, promptID: UUID? = nil, repeatMax: Int? = nil, now: Date) {
            id = UUID()
            self.index = index
            self.text = text
            self.origin = origin
            self.promptID = promptID
            self.repeatMax = repeatMax
            passes = 0
            status = .pending
            version = 1
            editedAfterRun = false
            textEdited = false
            links = []
            updatedAt = now
        }
    }

    public let id: UUID
    public let chainId: UUID
    public let chainTitle: String
    public let folder: String
    public let repoRoot: String
    public let seat: Seat
    public let seatShare: Int
    public let register: Register
    public let ordinal: Int
    public var status: Status
    public let startedAt: Date
    public var lastAgentCallAt: Date
    public var endedAt: Date?
    public var outcome: Outcome?
    public var endNote: String?
    public var currentStep: Int
    public var steps: [Step]
    public var saveOfferDismissed: Bool

    public init(
        id: UUID, chainId: UUID, chainTitle: String, folder: String, repoRoot: String,
        seat: Seat, seatShare: Int, register: Register, ordinal: Int,
        status: Status, startedAt: Date, lastAgentCallAt: Date,
        endedAt: Date? = nil, outcome: Outcome? = nil, endNote: String? = nil,
        currentStep: Int = 0, steps: [Step], saveOfferDismissed: Bool = false
    ) {
        self.id = id
        self.chainId = chainId
        self.chainTitle = chainTitle
        self.folder = folder
        self.repoRoot = repoRoot
        self.seat = seat
        self.seatShare = seatShare
        self.register = register
        self.ordinal = ordinal
        self.status = status
        self.startedAt = startedAt
        self.lastAgentCallAt = lastAgentCallAt
        self.endedAt = endedAt
        self.outcome = outcome
        self.endNote = endNote
        self.currentStep = currentStep
        self.steps = steps
        self.saveOfferDismissed = saveOfferDismissed
    }

    public var isLive: Bool { status != .ended }

    public var badge: Int? { seatShare > 1 ? seatShare : (ordinal >= 3 ? ordinal : nil) }

    public static func register(forOrdinal ordinal: Int) -> Register { ordinal == 1 ? .high : .low }
}

extension Run.Step {
    private enum CodingKeys: String, CodingKey {
        case id, index, text, origin, promptID, repeatMax, passes, status, version
        case editedAfterRun, textEdited, agentReadVersion, note, userNote, output, links, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        index = try container.decode(Int.self, forKey: .index)
        // Files written before step ids existed get an id derived from the index, stable across reads.
        id = try container.decodeIfPresent(UUID.self, forKey: .id)
            ?? UUID(uuidString: String(format: "00000000-0000-0000-0000-%012llx", UInt64(max(index, 0))))!
        text = try container.decode(String.self, forKey: .text)
        origin = try container.decode(Origin.self, forKey: .origin)
        promptID = try container.decodeIfPresent(UUID.self, forKey: .promptID)
        repeatMax = try container.decodeIfPresent(Int.self, forKey: .repeatMax)
        passes = try container.decode(Int.self, forKey: .passes)
        status = try container.decode(Status.self, forKey: .status)
        version = try container.decode(Int.self, forKey: .version)
        editedAfterRun = try container.decode(Bool.self, forKey: .editedAfterRun)
        textEdited = try container.decode(Bool.self, forKey: .textEdited)
        agentReadVersion = try container.decodeIfPresent(Int.self, forKey: .agentReadVersion)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        userNote = try container.decodeIfPresent(String.self, forKey: .userNote)
        output = try container.decodeIfPresent(String.self, forKey: .output)
        links = try container.decode([String].self, forKey: .links)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }
}

public enum RunReport {
    public static let noteLimit = 140
    public static let outputByteLimit = 4096

    public static func validatedNote(_ note: String?) throws -> String {
        guard let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RunError.invalidParams("mark_step requires note")
        }
        guard note.count <= noteLimit else { throw RunError.invalidParams("note too long (max 140)") }
        return note
    }

    public static func optionalArgument<Value>(
        _ key: String, in arguments: [String: Any], as type: Value.Type, expected: String
    ) throws -> Value? {
        guard let raw = arguments[key], !(raw is NSNull) else { return nil }
        guard let value = raw as? Value else { throw RunError.invalidParams("\(key) must be \(expected)") }
        return value
    }

    public static func keptOutput(_ output: String?) -> String? {
        guard let output else { return nil }
        let bytes = Array(output.utf8.suffix(outputByteLimit))
        let start = bytes.firstIndex { $0 & 0xC0 != 0x80 } ?? bytes.count
        return String(decoding: bytes[start...], as: UTF8.self)
    }
}
