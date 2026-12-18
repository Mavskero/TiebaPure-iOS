import XCTest
@testable import TiebaPure

@MainActor
final class LaunchContentTests: XCTestCase {
    private let account = FixtureTiebaAPI.account
    private let forums = [FixtureTiebaAPI.forum, FixtureTiebaAPI.forumTwo]
    private let threads = Array(FixtureTiebaAPI.threads.prefix(2))

    private func directory() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func seed(_ url: URL) async -> LaunchContentCache {
        let cache = LaunchContentCache(directory: url)
        _ = await cache.restore(for: account)
        await cache.saveHome(threads, for: account)
        await cache.saveForums(forums, for: account)
        return cache
    }

    func testColdLaunchRestoresSummariesWithoutPersistingCredentials() async throws {
        let url = directory()
        _ = await seed(url)
        var sameLogin = account
        sameLogin.tbs = "renewed"
        let preview = await LaunchContentCache(directory: url).restore(for: sameLogin)
        XCTAssertEqual(preview.home, threads)
        XCTAssertEqual(preview.forums, forums)
        for file in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for value in [account.bduss, account.stoken, account.baiduID!, account.tbs] {
                XCTAssertFalse(text.contains(value))
            }
        }
    }

    func testReplacedSessionRejectsCachedDataAndLateResponses() async {
        let url = directory()
        _ = await seed(url)
        var replacement = account
        replacement.stoken += "-new"
        let cache = LaunchContentCache(directory: url)
        let preview = await cache.restore(for: replacement)
        XCTAssertNil(preview.home)
        XCTAssertNil(preview.forums)
        await cache.saveHome([], for: replacement)
        await cache.saveForums([], for: replacement)
        await cache.saveHome(threads, for: account)
        await cache.saveForums(forums, for: account)
        let restored = await cache.restore(for: replacement)
        XCTAssertEqual(restored.home, [])
        XCTAssertEqual(restored.forums, [])
        await cache.clear()
        await cache.saveForums(forums, for: replacement)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testGuestPreviewIsSeparateAndBounded() async {
        let cache = await seed(directory())
        let guest = await cache.restore(for: nil)
        XCTAssertNil(guest.home)
        XCTAssertNil(guest.forums)
        await cache.saveHome(Array(repeating: threads[0], count: 90), for: nil)
        let restored = await cache.restore(for: nil)
        XCTAssertEqual(restored.home?.count, 30)
        let loggedIn = await cache.restore(for: account)
        XCTAssertNil(loggedIn.home)
    }

    func testExpiredOrCorruptPreviewNeverBlocksTheOtherList() async throws {
        let url = directory()
        let cache = await seed(url)
        let older = await cache.restore(for: account, now: Date().addingTimeInterval(48 * 3600))
        XCTAssertNil(older.home)
        XCTAssertEqual(older.forums, forums)
        await cache.saveHome(threads, for: account)
        try Data("bad".utf8).write(to: url.appending(path: "forums"))
        let corrupt = await cache.restore(for: account)
        XCTAssertEqual(corrupt.home, threads)
        XCTAssertNil(corrupt.forums)
    }

    func testPreloadJoinsRefreshAndReconcilesFollowChanges() async {
        let cache = await seed(directory())
        let state = SocialRelationshipState()
        var requests = 0
        let store = FollowedForumsStore(relationships: state, cache: cache) { [forums] _ in
            requests += 1
            return forums
        }
        store.start(account: account, cached: forums)
        XCTAssertTrue(store.isLoading)
        XCTAssertEqual(store.forums, forums)
        state.recordForumFollow(accountID: account.id, forum: forums[0], isFollowed: false)
        XCTAssertEqual(store.forums, [forums[1]])
        await store.refresh(account: account)
        XCTAssertEqual(requests, 1)
        XCTAssertFalse(store.isLoading)
        XCTAssertEqual(store.forums, [forums[1]])
        let preview = await cache.restore(for: account)
        XCTAssertEqual(preview.forums, [forums[1]])
        await store.refresh(account: account)
        XCTAssertEqual(requests, 2)
    }

    func testFailedPreloadKeepsPreviewAndSupportsRetryAndSignOut() async {
        let cache = await seed(directory())
        var fails = true
        let store = FollowedForumsStore(relationships: SocialRelationshipState(), cache: cache) { _ in
            if fails { throw URLError(.notConnectedToInternet) }
            return []
        }
        store.start(account: account, cached: forums)
        await store.refresh(account: account)
        XCTAssertEqual(store.forums, forums)
        XCTAssertNotNil(store.errorMessage)
        fails = false
        await store.refresh(account: account)
        XCTAssertEqual(store.forums, [])
        XCTAssertNil(store.errorMessage)
        store.start(account: nil, cached: nil)
        await store.refresh(account: account)
        XCTAssertNil(store.forums)
        XCTAssertFalse(store.isLoading)
    }
}
