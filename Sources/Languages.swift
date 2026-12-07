// Языки PuntoLite — один список на всё: исправление раскладки, проверка и перевод.
// Перевод идёт между теми же языками, что и раскладки: текст на одном языке пары
// переводится на другой. Новый язык добавляется здесь (плюс его раскладка в системе).

import Foundation

struct Lang: Equatable {
    let code: String            // "ru", "en" — как у раскладок macOS и проверки орфографии
    let englishName: String     // для модели: «Translate into Russian»
    let nameRU: String          // «на русский»
    let nameEN: String          // «to Russian»
    let isCyrillic: Bool
    let nativeName: String      // «English», «Русский» — подпись перевода

    var target: String { L(nameRU, nameEN) }
}

enum Languages {
    static let en = Lang(code: "en", englishName: "English", nameRU: "на английский", nameEN: "to English", isCyrillic: false, nativeName: "English")
    static let ru = Lang(code: "ru", englishName: "Russian", nameRU: "на русский", nameEN: "to Russian", isCyrillic: true, nativeName: "Русский")

    /// Пара раскладок: [0] — латиница, [1] — кириллица (порядок важен для исправления раскладки).
    static let pair: [Lang] = [en, ru]

    /// Язык текста по буквам: больше кириллицы — русский, иначе английский.
    static func detect(_ text: String) -> Lang {
        var cyr = 0, lat = 0
        for sc in text.unicodeScalars { if isCyr(sc) { cyr += 1 } else if isLat(sc) { lat += 1 } }
        return cyr > lat ? ru : en
    }

    /// На какой язык переводить: на другой язык пары.
    static func translationTarget(for text: String) -> Lang {
        detect(text) == ru ? en : ru
    }
}
