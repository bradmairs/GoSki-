import XCTest
@testable import GoSkiKit

final class WhatsNewTests: XCTestCase {
    func testShowsEverythingSinceTheLastBuild() {
        XCTAssertEqual(Release.unseen(since: 5, hasUsedApp: true).map(\.build), Release.all.map(\.build).filter { $0 > 5 })
        XCTAssertTrue(Release.unseen(since: Release.seen(in: 1), hasUsedApp: true).isEmpty)
        XCTAssertEqual(Release.seen(in: 99), 99)
    }

    func testFirstTime() {
        // A new rider sees nothing; an updated app shows what its last build didn't have.
        XCTAssertTrue(Release.unseen(since: nil, hasUsedApp: false).isEmpty)
        XCTAssertEqual(Release.unseen(since: nil, hasUsedApp: true).last?.items.first?.title, "Wind and weather")
    }

    func testListIsInOrder() {
        let builds = Release.all.map(\.build)
        XCTAssertEqual(builds, Array(Set(builds)).sorted(by: >))
        let titles = Release.all.flatMap(\.items).map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
    }

    /// Someone who skipped several updates sees all of them, newest first, and none they've had.
    func testSkippedUpdatesAreAllShown() {
        XCTAssertEqual(Release.unseen(since: 4, hasUsedApp: true).map(\.build).prefix(7), [11, 10, 9, 8, 7, 6, 5])
        XCTAssertEqual(Release.unseen(since: 6, hasUsedApp: true).map(\.build).suffix(2), [8, 7])
        XCTAssertEqual(Release.unseen(since: 7, hasUsedApp: true).last?.build, 8)
    }
}
