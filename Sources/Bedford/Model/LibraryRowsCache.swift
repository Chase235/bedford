import Review
import Synchronization

extension Library {
    private static let held = Mutex<[[WatchGame]: Task<[LibraryRow], Never>]>([:])

    /// The rows of a library, read once however many callers ask. Replaying 86 games takes a thread for a while, and
    /// callers that each waited on it would hold the whole pool.
    static func sharedRows(_ library: WatchLibrary) async -> [LibraryRow] {
        let task = held.withLock { cache in
            if let known = cache[library.games] { return known }
            let made = Task.detached { rows(library) }
            cache[library.games] = made
            return made
        }
        return await task.value
    }
}
