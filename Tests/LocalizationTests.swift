import XCTest
@testable import MemoryBar

final class LocalizationTests: XCTestCase {
    func testAppNameResolvesFromBundle() {
        XCTAssertTrue(["MemoryBar", "Память Mac"].contains(L10n.text("app.name")))
    }

    func testEnglishAndRussianCatalogsHaveTheSameKeysAndPlaceholders() throws {
        let english = try catalog("en")
        let russian = try catalog("ru")
        XCTAssertEqual(Set(english.keys), Set(russian.keys))
        let placeholder = try NSRegularExpression(pattern: #"%(?:\d+\$)?(?:@|lld)"#)
        func placeholders(in text: String) -> [String] {
            placeholder.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
                Range(match.range, in: text).map { String(text[$0]) }
            }.sorted()
        }
        for (key, text) in english {
            XCTAssertEqual(placeholders(in: text), placeholders(in: russian[key, default: ""]), key)
        }
    }

    private func catalog(_ language: String) throws -> [String: String] {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let strings = project.appendingPathComponent("Sources/Resources/\(language).lproj/Localizable.strings")
        let contents = try PropertyListSerialization.propertyList(from: Data(contentsOf: strings), format: nil)
        return try XCTUnwrap(contents as? [String: String])
    }
}
