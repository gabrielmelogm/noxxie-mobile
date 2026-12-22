import Foundation

/// Páginas legais do site, no idioma do app.
public enum LegalPages {
    public static func terms(_ locale: Locale) -> URL { page("terms", locale) }
    public static func privacy(_ locale: Locale) -> URL { page("privacy", locale) }

    private static func page(_ name: String, _ locale: Locale) -> URL {
        let language = switch locale.language.languageCode?.identifier {
        case "en": "en"
        case "es": "es"
        default: "pt-BR"
        }
        return URL(string: "https://noxxie.io/\(language)/\(name)")!
    }
}
