import Foundation
import Testing

private struct Catalog: Decodable {
    struct Entry: Decodable { let localizations: [String: Localization] }
    struct Localization: Decodable { let stringUnit: Unit }
    struct Unit: Decodable { let value: String }
    let strings: [String: Entry]
}

private func placeholders(in text: String) -> [String] {
    text.matches(of: /%(\d+\$)?(@|lld)/).map { String($0.output.0) }.sorted()
}

/// Every string must exist in every language, with the same placeholders.
@Test(arguments: ["Localizable", "InfoPlist"])
func catalogIsFullyTranslated(name: String) throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: root.appending(path: "Resources/\(name).xcstrings"))
    let catalog = try JSONDecoder().decode(Catalog.self, from: data)
    #expect(!catalog.strings.isEmpty)
    for (key, entry) in catalog.strings {
        let english = entry.localizations["en"]?.stringUnit.value ?? key
        for language in ["en", "pt-BR", "es"] {
            let value = entry.localizations[language]?.stringUnit.value ?? ""
            #expect(!value.isEmpty, "\(language) is missing “\(key)”")
            #expect(
                placeholders(in: value) == placeholders(in: english),
                "\(language) has different placeholders in “\(key)”"
            )
        }
    }
}
