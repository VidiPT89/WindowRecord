import Foundation
import Testing

/// Every text of the app exists in both languages. Read straight from the source files.
struct LocalizationTests {
    private static let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../WindowRecord").standardizedFileURL

    private struct Catalog: Decodable {
        struct Entry: Decodable { var localizations: [String: Localization]? }
        struct Localization: Decodable { var stringUnit: Unit? }
        struct Unit: Decodable { var state: String; var value: String }
        var strings: [String: Entry]

        func text(_ key: String, _ language: String) -> String? {
            guard let unit = strings[key]?.localizations?[language]?.stringUnit, unit.state == "translated", !unit.value.isEmpty else { return nil }
            return unit.value
        }
    }

    private static func catalog(_ path: String) throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: app.appendingPathComponent(path)))
    }

    private static func usedKeys() throws -> Set<String> {
        var keys: Set<String> = []
        let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for match in text.matches(of: /\bL\("((?:[^"\\]|\\.)*)"/) { keys.insert(String(match.1)) }
            // The actions for the Shortcuts app are translated by the system.
            for match in text.matches(of: /(?:LocalizedStringResource = |IntentDescription\()"([^"]+)"/) { keys.insert(String(match.1)) }
        }
        return keys
    }

    private static func placeholders(_ text: String) -> [String] {
        text.matches(of: /%(?:\d\$)?(?:@|lld)/).map { String($0.0) }
    }

    @Test func everyTextIsTranslated() throws {
        let catalog = try Self.catalog("Localization/Localizable.xcstrings"), keys = try Self.usedKeys()
        #expect(keys.count > 300)
        for key in keys {
            #expect(catalog.text(key, "en") != nil, "No English for: \(key)")
            #expect(catalog.text(key, "pt-PT") != nil, "No Portuguese for: \(key)")
        }
        let unused = Set(catalog.strings.keys).subtracting(keys)
        #expect(unused.isEmpty, "No longer used: \(unused)")
    }

    @Test func placeholdersMatch() throws {
        for path in ["Localization/Localizable.xcstrings", "Resources/InfoPlist.xcstrings"] {
            let catalog = try Self.catalog(path)
            for key in catalog.strings.keys {
                let english = try #require(catalog.text(key, "en")), portuguese = try #require(catalog.text(key, "pt-PT"))
                #expect(Self.placeholders(english) == Self.placeholders(portuguese), "\(key)")
            }
        }
    }

    @Test func portugueseIsEuropean() throws {
        let catalog = try Self.catalog("Localization/Localizable.xcstrings")
        let foreign = /(?i)\b(tela|arquivo|arquivos|salvar|configurações|mouse|compartilhar|diretório|baixe|deletar|gravando|você|usuário|excluir)\b/
        for key in catalog.strings.keys {
            let text = catalog.text(key, "pt-PT") ?? ""
            #expect(text.firstMatch(of: foreign) == nil, "\(text)")
        }
    }
}
