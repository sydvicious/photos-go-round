import Foundation

/// Somewhere to put work that blocks.
///
/// **Swift's cooperative pool has about as many threads as the machine has
/// cores, and a thread parked in a synchronous system call is one the runtime
/// cannot use for anything else.** Enough of them and nothing runs at all —
/// which is not a deadlock and does not look like one: no lock is held, no
/// cycle exists, the process simply stops.
///
/// This project has hit that twice.
///
/// **2026-08-25**, from `FileAccess`: a walk of a network folder writing into
/// batched transactions synchronously from an async task, where four concurrent
/// walks were enough to stop the agent answering picture requests. Fixed there
/// by giving the sink an async form.
///
/// **2026-08-26**: `FileManager.copyItem` against an iCloud Drive file that was
/// not downloaded. The read hands off to `bird` and does not return — not
/// slowly, at all — and once a fetch could be abandoned on a deadline while its
/// copy kept running, eleven of them took every thread in the pool.
///
/// A blocked thread here costs a thread here. Dispatch grows this queue as work
/// arrives and the runtime goes on running, so abandoning a fetch becomes a
/// real thing to do rather than a promise the abandoned work refuses to keep.
///
/// **It is not a place to put work that merely takes a while.** Anything that
/// suspends properly — a network request, a database write behind an async
/// transaction — belongs on the cooperative pool where it can yield. This is
/// for calls that will not yield because they cannot.
public enum BlockingWork {

    /// Concurrent, and deliberately unbounded by us: Dispatch's own thread
    /// ceiling is the backstop. A width of our own choosing would be a second
    /// cap to keep in step with `FetchDeadline`'s, and the two would disagree.
    private static let queue = DispatchQueue(
        label: "com.sydpolk.photosgoround.blocking",
        qos: .utility,
        attributes: .concurrent
    )

    /// Runs `body` on a thread that is allowed to block, and suspends the
    /// caller until it answers.
    ///
    /// The caller's cooperative thread is released across the call, which is
    /// the whole point: whatever `body` does to its own thread, the rest of the
    /// agent keeps running.
    public static func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try body() })
            }
        }
    }

    /// Runs `body`, which is async, with every stretch of it that runs —
    /// and of the async functions it calls — on a thread that is allowed to
    /// block, and suspends the caller until it answers.
    ///
    /// For work that blocks and also waits properly: a widget's fetch, which
    /// reads PhotoKit or walks a folder and may then wait on the on-device
    /// model. **Off the caller's actor**: an async function of this project's
    /// runs where it is called from, which for the app's preview is the main
    /// actor. While `body` is suspended it holds no thread at all.
    @concurrent
    public static func run<T: Sendable>(
        _ body: @escaping @Sendable @concurrent () async throws -> T
    ) async throws -> T {
        try await withTaskExecutorPreference(executor) { try await body() }
    }

    /// Runs each job it is given on `queue`.
    private final class Executor: TaskExecutor, Sendable {
        func enqueue(_ job: consuming ExecutorJob) {
            let job = UnownedJob(job)
            let executor = asUnownedTaskExecutor()
            BlockingWork.queue.async { job.runSynchronously(on: executor) }
        }
    }

    private static let executor = Executor()

    /// Runs `body` on a thread that is allowed to block, and does **not** wait
    /// for it.
    ///
    /// For blocking work that answers through a callback rather than by
    /// returning — the shape `PHAssetResourceManager.requestData` has, where
    /// finding the resource blocks but starting the stream does not, and the
    /// bytes arrive later on a queue of PhotoKit's own. `run` cannot express
    /// that: its continuation resumes when the closure returns, which here is
    /// long before the answer.
    ///
    /// **The caller keeps the obligation to finish.** Nothing here reports that
    /// `body` threw, returned, or never came back, so whatever the caller is
    /// suspended on must be resolvable from inside `body` and from its deadline.
    public static func detached(_ body: @escaping @Sendable () -> Void) {
        queue.async(execute: body)
    }
}
