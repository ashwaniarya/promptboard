import Foundation

public struct SeatRegistry: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var seat: Run.Seat
        public var repoRoot: String
        public var lastUsedAt: Date

        public init(seat: Run.Seat, repoRoot: String, lastUsedAt: Date) {
            self.seat = seat
            self.repoRoot = repoRoot
            self.lastUsedAt = lastUsedAt
        }
    }

    public var seats: [Entry]

    public init(seats: [Entry] = []) {
        self.seats = seats
    }

    public mutating func claim(
        repoRoot: String, liveRunCount: [Run.Seat: Int], now: Date
    ) -> (seat: Run.Seat, share: Int) {
        if let known = seats.firstIndex(where: { $0.repoRoot == repoRoot }) {
            seats[known].lastUsedAt = now
            return (seats[known].seat, share(of: known))
        }
        let taken = Set(seats.map(\.seat))
        let seat = Run.Seat.allCases.first { !taken.contains($0) }
            ?? Run.Seat.allCases.min { (liveRunCount[$0] ?? 0) < (liveRunCount[$1] ?? 0) }!
        seats.append(Entry(seat: seat, repoRoot: repoRoot, lastUsedAt: now))
        return (seat, share(of: seats.count - 1))
    }

    private func share(of index: Int) -> Int {
        seats[...index].filter { $0.seat == seats[index].seat }.count
    }
}
