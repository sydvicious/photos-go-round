import Dispatch
import Testing

@testable import PhotosGoRoundAgentAPI

/// Async work whose synchronous parts block — a fetch from Photos, a folder
/// walked — run where blocking is allowed, however it is called. A fetch is
/// async now that it may wait on the on-device model.
@Suite("Async work that blocks")
struct BlockingWorkTests {
    /// The label of the queue the caller is on.
    static func queueHere() -> String { String(cString: __dispatch_queue_get_label(nil)) }

    /// An async function of the project's kind, which runs wherever it is
    /// called from.
    static func queueInAFunction() async -> String {
        await Task.yield()
        return queueHere()
    }

    @MainActor
    @Test("Called from the main actor, an async body runs on the blocking queue, and what it calls does too")
    func offTheMainActor() async throws {
        let (body, called) = try await BlockingWork.run {
            await Task.yield()
            return (Self.queueHere(), await Self.queueInAFunction())
        }
        #expect(body == "com.sydpolk.photosgoround.blocking")
        #expect(called == "com.sydpolk.photosgoround.blocking")
    }

    @Test("What an async body throws is thrown to the caller")
    func throwsThrough() async {
        struct Failed: Error {}
        await #expect(throws: Failed.self) {
            try await BlockingWork.run { () async throws -> Int in
                await Task.yield()
                throw Failed()
            }
        }
    }
}
