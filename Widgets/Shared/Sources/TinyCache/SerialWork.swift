// Work done one piece at a time, on a thread that may block.
// `Plans/PGR Widgets - iOS.md`, *One fetch at a time*.
//
// **A TinyCache is not safe to call from two places at once**, and a widget's
// timeline can be asked for while the last wake is still fetching. Two
// requests to Photos at the same moment are also what never came back on
// 2026-10-10. So a widget's wakes do their work through one of these.
//
// **A queue, not a lock.** Syd, 2026-09-17: "I flatout don't want NSLocks".
// The widget's timeline held one until 2026-10-11. A serial queue hands each
// piece over in the order it came, and whoever asked waits without holding a
// thread of Swift's own: `BlockingWork` has why that matters.
//
// **A piece may wait, and the next still waits for it**: a wake waits on the
// on-device model while it fetches. So each piece is started after the one
// handed over before it has finished, waits and all, and the queue only keeps
// the order of handing over. Each runs through `BlockingWork`, on threads
// that may block.

import Foundation
import PhotosGoRoundAgentAPI

public struct SerialWork: Sendable {
    private let queue: DispatchQueue

    /// The piece handed over last, which the next waits for. Read and
    /// written only on `queue`.
    private final class Last: @unchecked Sendable {
        var piece: Task<Void, Never>?
    }

    private let last = Last()

    /// - Parameter label: The queue's name, as a debugger shows it.
    public init(label: String) {
        queue = DispatchQueue(label: label, qos: .utility)
    }

    /// Does `work` when everything handed over before it is done, and gives
    /// its answer or what it threw.
    public func run<T: Sendable>(_ work: @escaping @Sendable @concurrent () async throws -> T) async throws -> T {
        try await handOver(work).value
    }

    /// Does `work` in its turn, without anyone waiting for it.
    public func detached(_ work: @escaping @Sendable @concurrent () async -> Void) {
        _ = handOver(work)
    }

    /// `work`, started when the piece handed over before it has finished.
    private func handOver<T: Sendable>(
        _ work: @escaping @Sendable @concurrent () async throws -> T
    ) -> Task<T, any Error> {
        queue.sync {
            let before = last.piece
            let piece = Task<T, any Error> {
                await before?.value
                return try await BlockingWork.run(work)
            }
            last.piece = Task { _ = try? await piece.value }
            return piece
        }
    }
}
