import XCTest
@testable import Hush

final class UpdaterTests: XCTestCase {
    private func answer(tag: String, url: String) -> Data {
        Data(#"{"tag_name":"\#(tag)","draft":false,"prerelease":false,"assets":[{"name":"Hush.dmg","browser_download_url":"\#(url)"}]}"#.utf8)
    }

    func testReadsARelease() {
        let url = "https://github.com/merbil/hush/releases/download/v0.3.0/Hush-0.3.0.dmg"
        XCTAssertEqual(Updater.parse(answer(tag: "v0.3.0", url: url))?.version, "0.3.0")
    }

    func testRefusesDownloadsFromElsewhere() {
        for url in ["https://github.com/merbil/perch/releases/download/v0.3.0/Hush.dmg",
                    "http://github.com/merbil/hush/releases/download/v0.3.0/Hush.dmg",
                    "https://example.com/merbil/hush/releases/download/v0.3.0/Hush.dmg",
                    "https://github.com/merbil/hush/releases/download/v0.2.9/Hush.dmg"] {
            XCTAssertNil(Updater.parse(answer(tag: "v0.3.0", url: url)), url)
        }
    }

    func testVersionOrder() {
        XCTAssertTrue(Updater.isNewer("0.2.10", than: "0.2.9"))
        XCTAssertFalse(Updater.isNewer("0.2.0", than: "0.2.0"))
        XCTAssertFalse(Updater.isValidVersion("1.0-beta"))
    }
}
