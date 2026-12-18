import Combine
import Foundation

/// Only the first feed page and the followed-forum list survive a cold launch.
/// These are disposable previews. Network reads still determine the current
/// membership, pagination cursor and empty/error states.
actor LaunchContentCache {
    static let directory = URL.cachesDirectory.appending(path: "LaunchContent")

    private struct Entry<Value: Codable>: Codable {
        let owner: String
        let date: Date
        let value: Value
    }

    private let directory: URL?
    private var owner: String?

    init(directory: URL? = LaunchContentCache.directory) {
        self.directory = directory
    }

    func restore(for account: Account?, now: Date? = nil) -> (home: [ThreadSummary]?, forums: [Forum]?) {
        // Sample the clock here, after any queued writes have committed.
        let now = now ?? Date()
        let scope = Self.scope(for: account)
        if owner != nil, owner != scope { clear() }
        owner = scope
        if account == nil, let directory {
            try? FileManager.default.removeItem(at: directory.appending(path: "forums"))
        }
        return (
            read("home", maxAge: 24 * 60 * 60, now: now),
            account == nil ? nil : read("forums", maxAge: 7 * 24 * 60 * 60, now: now)
        )
    }

    func saveHome(_ threads: [ThreadSummary], for account: Account?) {
        write(Array(threads.prefix(30)), name: "home", account: account)
    }

    func saveForums(_ forums: [Forum], for account: Account) {
        write(forums, name: "forums", account: account)
    }

    func clear() {
        owner = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private static func scope(for account: Account?) -> String {
        guard let account else { return "guest" }
        // Match AccountSessionIdentity across processes without persisting
        // credentials or putting a UID in a file name.
        return SecurePersistenceDigest.sha256(Data("\(account.id)\n\(account.minimalCookieHeader)".utf8))
    }

    private func read<Value: Codable>(_ name: String, maxAge: TimeInterval, now: Date) -> Value? {
        guard let file = directory?.appending(path: name) else { return nil }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              data.count <= Self.byteLimit,
              let entry = try? JSONDecoder().decode(Entry<Value>.self, from: data),
              entry.owner == owner, (0...maxAge).contains(now.timeIntervalSince(entry.date)) else {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return entry.value
    }

    private static let byteLimit = 1_048_576

    private func write<Value: Codable>(_ value: Value, name: String, account: Account?) {
        guard let directory, let owner, owner == Self.scope(for: account) else { return }
        let entry = Entry(owner: owner, date: Date(), value: value)
        let file = directory.appending(path: name)
        guard let data = try? JSONEncoder().encode(entry), data.count <= Self.byteLimit else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtection])
    }
}

/// The hub and the profile list share a single load. Their view lifetimes
/// (switching tabs or pushing a destination) don't own the network task.
@MainActor
final class FollowedForumsStore: ObservableObject {
    @Published private(set) var forums: [Forum]?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading = false

    private let load: (Account) async throws -> [Forum]
    private let relationships: SocialRelationshipState
    private let cache: LaunchContentCache
    private var account: Account?
    private var task: Task<Void, Never>?
    private var changes: AnyCancellable?

    init(
        relationships: SocialRelationshipState,
        cache: LaunchContentCache,
        load: @escaping (Account) async throws -> [Forum]
    ) {
        self.load = load
        self.relationships = relationships
        self.cache = cache
        changes = relationships.forumFollowDidChange.sink { [weak self] change in
            guard let self, let account = self.account, account.id == change.accountID,
                  let forums = self.forums else { return }
            let updated = relationships.reconciledFollowedForums(accountID: account.id, loaded: forums)
            self.forums = updated
            Task { [weak self] in
                guard let self, self.account?.sessionIdentity == account.sessionIdentity,
                      let latest = self.forums else { return }
                await cache.saveForums(latest, for: account)
            }
        }
    }

    func start(account: Account?, cached: [Forum]?) {
        task?.cancel()
        task = nil
        self.account = account
        forums = cached
        isLoading = false
        errorMessage = nil
        if let account { beginLoad(account) }
    }

    func refresh(account: Account) async {
        guard account.sessionIdentity == self.account?.sessionIdentity else { return }
        if task == nil { beginLoad(account) }
        await task?.value
    }

    private func beginLoad(_ account: Account) {
        isLoading = true
        errorMessage = nil
        task = Task {
            do {
                let loaded = try await load(account)
                try Task.checkCancellation()
                let current = relationships.reconciledFollowedForums(accountID: account.id, loaded: loaded)
                relationships.seedFollowedForums(accountID: account.id, forums: current)
                forums = current
                await cache.saveForums(current, for: account)
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = ReaderErrorMessage.message(for: error)
            }
            guard !Task.isCancelled else { return }
            isLoading = false
            task = nil
        }
    }
}
