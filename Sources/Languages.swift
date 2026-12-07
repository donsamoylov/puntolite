// Языки PuntoLite — берутся из установленных клавиатур, отдельной настройки нет.
// Поставили вторую раскладку — появился второй язык, третью — третий и т.д.
//  • перевод: на все языки клавиатур, кроме языка самого текста (язык системы — первым);
//    в меню «Языки перевода» можно добавить базовые языки или убрать лишние;
//  • исправление раскладки: пара «английский + кириллическая раскладка»
//    (язык системы, если он кириллический, иначе первая установленная кириллица).

import Foundation
import Carbon
import NaturalLanguage

struct Lang: Hashable {
    let code: String            // как у раскладок macOS: "en", "ru", "uk", "de", "zh-Hans"…

    var isCyrillic: Bool { Languages.cyrillic.contains(base) }
    var base: String { String(code.prefix { $0 != "-" && $0 != "_" }) }
    /// Для модели: «English», «Ukrainian».
    var englishName: String { Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code }
    /// Для интерфейса, на языке интерфейса: «Английский» / «English».
    var displayName: String {
        let ui = Locale(identifier: L("ru", "en"))
        let n = ui.localizedString(forLanguageCode: code) ?? code
        return n.prefix(1).uppercased() + n.dropFirst()
    }
}

enum Languages {
    static let en = Lang(code: "en")
    static let ru = Lang(code: "ru")
    static let cyrillic: Set<String> = ["ru", "uk", "be", "bg", "sr", "mk", "kk", "ky", "tg", "mn"]
    /// Предохранитель: больше переводов за раз не просим — ответ модели не резиновый.
    static let maxTargets = 8

    /// Языки установленных клавиатур, в порядке списка источников ввода, без повторов.
    static func installed() -> [Lang] {
        let filter = [kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String] as CFDictionary
        var out: [Lang] = []
        if let raw = TISCreateInputSourceList(filter, false) {
            for src in raw.takeRetainedValue() as NSArray as! [TISInputSource] {
                guard let lp = TISGetInputSourceProperty(src, kTISPropertyInputSourceLanguages),
                      let first = (Unmanaged<CFArray>.fromOpaque(lp).takeUnretainedValue() as? [String])?.first else { continue }
                let l = Lang(code: first)
                if !out.contains(where: { $0.base == l.base }) { out.append(l) }
            }
        }
        if !out.contains(where: { $0.base == "en" }) { out.insert(en, at: 0) }
        return out
    }

    /// Язык системы (первый из предпочитаемых).
    static var system: Lang {
        Lang(code: String((Locale.preferredLanguages.first ?? "en").prefix { $0 != "-" && $0 != "_" }))
    }

    /// Пара раскладок для исправления: [0] — латиница, [1] — кириллица (порядок важен).
    static var pair: [Lang] {
        let cyr = installed().filter { $0.isCyrillic }
        let sys = system
        return [en, cyr.first { $0.base == sys.base } ?? cyr.first ?? ru]
    }

    /// Базовые языки, которые можно добавить к переводу в меню, даже без раскладки.
    static let common: [Lang] = ["en", "ru", "uk", "de", "fr", "es", "it", "pt", "pl", "tr", "zh-Hans", "ja", "ko", "ar"].map { Lang(code: $0) }

    /// Языки перевода: языки клавиатур + добавленные в меню − убранные в меню.
    static var added: [String] {
        get { UserDefaults.standard.stringArray(forKey: "translateAdded") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "translateAdded") }
    }
    static var removed: [String] {
        get { UserDefaults.standard.stringArray(forKey: "translateRemoved") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "translateRemoved") }
    }
    static func translationLanguages() -> [Lang] {
        var out = installed().filter { !removed.contains($0.base) }
        for c in added where !out.contains(where: { $0.base == Lang(code: c).base }) { out.append(Lang(code: c)) }
        return out
    }
    /// Включить / выключить язык перевода (из меню).
    static func setTranslation(_ l: Lang, on: Bool) {
        let fromKeyboard = installed().contains { $0.base == l.base }
        removed = removed.filter { $0 != l.base } + (on || !fromKeyboard ? [] : [l.base])
        added = added.filter { Lang(code: $0).base != l.base } + (on && !fromKeyboard ? [l.code] : [])
    }

    /// Язык текста: распознаватель macOS, выбирая только среди языков клавиатур.
    static func detect(_ text: String, among langs: [Lang]? = nil) -> Lang {
        let langs = langs ?? installed()
        let r = NLLanguageRecognizer()
        r.languageConstraints = langs.map { NLLanguage(rawValue: $0.code) } + langs.map { NLLanguage(rawValue: $0.base) }
        r.processString(text)
        if let d = r.dominantLanguage, let l = langs.first(where: { $0.code == d.rawValue || $0.base == d.rawValue }) {
            return l
        }
        // запасной вариант — по буквам
        var cyr = 0, lat = 0
        for sc in text.unicodeScalars { if isCyr(sc) { cyr += 1 } else if isLat(sc) { lat += 1 } }
        return cyr > lat ? pair[1] : en
    }

    /// На какие языки переводить: все языки клавиатур, кроме языка текста; язык системы — первым.
    static func translationTargets(for text: String) -> [Lang] {
        let all = translationLanguages()
        let langs = all.contains(where: { $0.base == "en" }) ? all : all + [en]   // для распознавания
        let src = detect(text, among: langs)
        let sys = system
        let ordered = langs.filter { $0.base == sys.base } + langs.filter { $0.base != sys.base }
        return Array(ordered.filter { $0.base != src.base && all.contains($0) }.prefix(maxTargets))
    }
}
