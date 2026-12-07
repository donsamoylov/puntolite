// Языки PuntoLite — один список на всё: исправление раскладки, проверка и перевод.
//
// Главная настройка — «Мой язык» (меню PuntoLite). От неё зависит всё остальное:
//  • перевод всегда идёт на мой язык (а текст, который уже на нём, — на английский);
//  • исправление раскладки работает в паре «английский + мой язык»
//    (если мой язык английский — в паре с установленной кириллической раскладкой).
// Новый язык добавляется в `all` (и его раскладка должна быть в системе).

import Foundation
import Carbon

struct Lang: Equatable {
    let code: String            // "ru", "en" — как у раскладок macOS и проверки орфографии
    let englishName: String     // для модели: «Translate into Russian»
    let nameRU: String          // «на русский»
    let nameEN: String          // «to Russian»
    let isCyrillic: Bool
    let nativeName: String      // «English», «Русский» — подпись перевода и пункт меню

    var target: String { L(nameRU, nameEN) }
}

enum Languages {
    static let en = Lang(code: "en", englishName: "English", nameRU: "на английский", nameEN: "to English", isCyrillic: false, nativeName: "English")
    static let ru = Lang(code: "ru", englishName: "Russian", nameRU: "на русский", nameEN: "to Russian", isCyrillic: true, nativeName: "Русский")
    static let uk = Lang(code: "uk", englishName: "Ukrainian", nameRU: "на украинский", nameEN: "to Ukrainian", isCyrillic: true, nativeName: "Українська")

    static let all: [Lang] = [en, ru, uk]

    static func byCode(_ code: String) -> Lang? { all.first { code.hasPrefix($0.code) } }

    /// Языки, раскладки которых есть в системе (английский — всегда).
    static func installed() -> [Lang] {
        let filter = [kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String] as CFDictionary
        var codes = Set<String>()
        if let raw = TISCreateInputSourceList(filter, false) {
            for src in raw.takeRetainedValue() as NSArray as! [TISInputSource] {
                guard let lp = TISGetInputSourceProperty(src, kTISPropertyInputSourceLanguages),
                      let first = (Unmanaged<CFArray>.fromOpaque(lp).takeUnretainedValue() as? [String])?.first else { continue }
                codes.insert(first)
            }
        }
        return all.filter { l in l == en || codes.contains { $0.hasPrefix(l.code) } }
    }

    /// Мой язык: выбранный в меню, иначе язык системы (если он есть в списке), иначе английский.
    static var mine: Lang {
        get {
            if let c = UserDefaults.standard.string(forKey: "myLanguage"), let l = byCode(c) { return l }
            for p in Locale.preferredLanguages { if let l = byCode(p) { return l } }
            return en
        }
        set { UserDefaults.standard.set(newValue.code, forKey: "myLanguage") }
    }

    /// Пара раскладок для исправления: [0] — латиница, [1] — кириллица (порядок важен).
    static var pair: [Lang] {
        if mine.isCyrillic { return [en, mine] }
        return [en, installed().first { $0.isCyrillic } ?? ru]
    }

    /// Язык текста по буквам. Кириллицу различаем по особым буквам (і ї є ґ — украинский, ы э ъ ё — русский).
    static func detect(_ text: String) -> Lang {
        var cyr = 0, lat = 0, ukr = 0, rus = 0
        for sc in text.unicodeScalars {
            if isCyr(sc) {
                cyr += 1
                if "іїєґІЇЄҐ".unicodeScalars.contains(sc) { ukr += 1 }
                if "ыэъёЫЭЪЁ".unicodeScalars.contains(sc) { rus += 1 }
            } else if isLat(sc) { lat += 1 }
        }
        guard cyr > lat else { return en }
        if ukr > rus { return uk }
        if rus > ukr { return ru }
        return mine.isCyrillic ? mine : ru
    }

    /// На какой язык переводить: всегда на мой; если текст уже на нём — на английский
    /// (а если мой язык английский — на кириллицу из пары).
    static func translationTarget(for text: String) -> Lang {
        let me = mine
        guard detect(text) == me else { return me }
        return me == en ? pair[1] : en
    }
}
