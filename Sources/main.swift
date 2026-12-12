// PuntoLite — мгновенная смена языка на Mac + исправление раскладки RU/EN.
//
// Fn (🌐) — мгновенная смена языка (любые языки). Работает и без приложения:
// кнопка перенастраивается один раз (FnSetup.swift), дальше язык меняет macOS.
// Option (одиночное нажатие ⌥) — только при наличии русской раскладки,
// отключается в меню:
//   есть выделение → конвертировать выделенное;
//   нет выделения  → проверить текст до курсора (до 3000 символов)
//                    и исправить слова, набранные не в той раскладке.
//   Если ошибок не найдено — конвертируется последнее слово
//   (повторное нажатие возвращает как было).
// Option + Space — конвертировать только последнее слово до пробела/спецсимвола.
// ⌃⌥ (нажать и отпустить) — AI Check / Rephrase выделенного текста локальной моделью Qwen
//           (TextAssist.swift, общая модель — LocalLLM.swift).
// Интерфейс — на русском или английском по языку системы.

import Cocoa
import Carbon
import ApplicationServices
import ServiceManagement

let maxLookback = 3000          // сколько символов до курсора анализировать
let pasteThreshold = 30         // длиннее — вставка через буфер обмена, короче — печать

/// Интерфейс на языке системы: русский или английский.
let isRussianUI = Locale.preferredLanguages.first?.hasPrefix("ru") ?? false
func L(_ ru: String, _ en: String) -> String { isRussianUI ? ru : en }

// MARK: - Раскладка

final class KbLayout {
    let source: TISInputSource
    let id: String
    let lang: String                       // "en", "ru", "uk", "de"…
    // table[mods][keycode]; mods: bit0 = shift, bit1 = caps lock
    var table = [[String]](repeating: [String](repeating: "", count: 128), count: 4)
    // символ → (keycode, mods)
    var reverse = [Character: (UInt16, Int)]()

    init?(source: TISInputSource, lang: String) {
        self.source = source
        self.lang = lang
        guard let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        id = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
        guard let dataPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(dataPtr).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layoutPtr = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)

        for mods in 0..<4 {
            var carbonMods: UInt32 = 0
            if mods & 1 != 0 { carbonMods |= UInt32(shiftKey) }
            if mods & 2 != 0 { carbonMods |= UInt32(alphaLock) }
            let modState = (carbonMods >> 8) & 0xFF
            for kc in 0..<128 {
                var dead: UInt32 = 0
                var len = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let st = UCKeyTranslate(layoutPtr, UInt16(kc), UInt16(kUCKeyActionDown), modState,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                        &dead, 4, &len, &chars)
                guard st == noErr, len > 0 else { continue }
                let s = String(utf16CodeUnits: chars, count: len)
                if let sc = s.unicodeScalars.first,
                   !CharacterSet.controlCharacters.contains(sc),
                   !(0xF700...0xF8FF).contains(sc.value) {
                    table[mods][kc] = s
                }
            }
        }
        for mods in [0, 1] {
            for kc in 0..<128 {
                let s = table[mods][kc]
                if s.count == 1, let c = s.first, reverse[c] == nil {
                    reverse[c] = (UInt16(kc), mods)
                }
            }
        }
    }
}

/// Все включённые раскладки — по одной на язык, в порядке списка источников ввода.
func findLayouts() -> [KbLayout] {
    let filter = [kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String] as CFDictionary
    guard let raw = TISCreateInputSourceList(filter, false) else { return [] }
    var out: [KbLayout] = []
    for src in raw.takeRetainedValue() as NSArray as! [TISInputSource] {
        guard let lp = TISGetInputSourceProperty(src, kTISPropertyInputSourceLanguages),
              let first = (Unmanaged<CFArray>.fromOpaque(lp).takeUnretainedValue() as? [String])?.first else { continue }
        let base = Lang(code: first).base
        guard !out.contains(where: { $0.lang == base }), let k = KbLayout(source: src, lang: base) else { continue }
        out.append(k)
    }
    return out
}

// MARK: - Проверка слов (встроенные словари macOS)

final class Speller {
    private var codes = [String: String]()

    init() {
        let avail = NSSpellChecker.shared.availableLanguages
        for l in Languages.installed().map({ $0.base }) {
            codes[l] = avail.first(where: { $0 == l }) ?? avail.first(where: { $0.hasPrefix(l) }) ?? l
        }
    }

    func isWord(_ w: String, _ lang: String) -> Bool {
        guard !w.isEmpty else { return false }
        let wantCyr = Lang(code: lang).isCyrillic
        for sc in w.unicodeScalars where CharacterSet.letters.contains(sc) {
            if isCyr(sc) != wantCyr { return false }
        }
        let r = NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: codes[lang],
                                                    wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        return r.location == NSNotFound
    }
}

func isCyr(_ sc: Unicode.Scalar) -> Bool { (0x0400...0x04FF).contains(sc.value) }
func isLat(_ sc: Unicode.Scalar) -> Bool { (0x41...0x5A).contains(sc.value) || (0x61...0x7A).contains(sc.value) }

// MARK: - Типы

struct Stroke {
    let code: UInt16
    let mods: Int
    var layout: Int          // 0 = en, 1 = ru
}

enum Entry {
    case key(Stroke)
    case space
}

enum WordStatus { case right, wrong, unsure }

struct TextFix {
    let start: Int              // индекс Character, с которого заменяем
    let newText: String         // новый текст от start до конца
    let flipped: [Range<Int>]   // сконвертированные слова (индексы Character)
    let dsts: [Int]             // в какую раскладку ушло каждое из них
    let finalLayout: Int?       // раскладка, которую включить после исправления
}

// MARK: - Приложение

let magic: Int64 = 0x50554E54   // метка наших синтетических событий

let tapCallback: CGEventTapCallBack = { _, type, event, refcon in
    let app = Unmanaged<App>.fromOpaque(refcon!).takeUnretainedValue()
    return app.handle(type: type, event: event)
}

final class App: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var tap: CFMachPort?
    var layouts: [KbLayout] = []
    var speller = Speller()
    let eventSource = CGEventSource(stateID: .privateState)

    var buffer: [Entry] = []
    var fnDown = false
    var fnUsed = false
    var fnTime = Date()
    var pendingFix = false
    var swallowSpaceUp = false
    var swallowUp = Set<UInt16>()                        // keyUp, которые проглатываем
    var comboDown = false                                // зажаты ⌃⌥ (AI Check / Rephrase)
    var comboUsed = false
    var comboTime = Date()
    var f18Down = false                                  // Fn, переназначенный в F18
    var optDown = false                                  // одиночное нажатие Option
    var optUsed = false
    var optTime = Date()
    var paused = false
    var pauseItem: NSMenuItem!
    var loginItem: NSMenuItem!

    var fixItem: NSMenuItem?
    var accessItem: NSMenuItem?
    var accessTimer: Timer?
    var isReturningUser = false                          // приложение уже запускалось раньше
    var curSourceID: String?                             // текущий язык ввода
    var prevSourceID: String?                            // предыдущий — куда вернуться по Fn
    var hasRussian: Bool { layouts.count >= 2 }          // есть что исправлять: две раскладки и больше
    /// Исправление раскладки — базовая функция, всегда включена (если раскладок две и больше).
    let fixEnabled = true
    var layoutFixActive: Bool { hasRussian && fixEnabled && !paused }
    var assistActive: Bool { assistEnabled && !paused }
    var needsTap: Bool { layoutFixActive || assistActive }
    var assistEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "assistEnabled") as? Bool ?? false }   // необязательная функция: по умолчанию выключена
        set { UserDefaults.standard.set(newValue, forKey: "assistEnabled") }
    }
    let assist = TextAssist()
    var assistItem: NSMenuItem?
    var transItem: NSMenuItem?

    /// «Языки перевода»: по умолчанию — языки клавиатур; можно добавить базовые и убрать лишние.
    func updateTransMenu() {
        guard let item = transItem, let sub = item.submenu else { return }
        let on = Languages.translationLanguages()
        let kb = Languages.installed()
        sub.removeAllItems()
        let head = NSMenuItem(title: L("С клавиатур", "From keyboards"), action: nil, keyEquivalent: "")
        head.isEnabled = false
        sub.addItem(head)
        let addItem: (Lang) -> Void = { l in
            let i = NSMenuItem(title: l.displayName, action: #selector(self.toggleTransLang(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = l.code
            i.state = on.contains { $0.base == l.base } ? .on : .off
            sub.addItem(i)
        }
        kb.forEach(addItem)
        sub.addItem(.separator())
        let head2 = NSMenuItem(title: L("Ещё языки", "More languages"), action: nil, keyEquivalent: "")
        head2.isEnabled = false
        sub.addItem(head2)
        Languages.common.filter { c in !kb.contains { $0.base == c.base } }.forEach(addItem)
        setTitle(item, L("Языки перевода", "Translation languages"),
                 on.map { $0.displayName }.joined(separator: ", "))
        item.isHidden = !assistEnabled
    }

    @objc func toggleTransLang(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? String else { return }
        Languages.setTranslation(Lang(code: c), on: sender.state != .on)
        updateTransMenu()
    }
    var accessSeparator: NSMenuItem?

    let fixedTitle = L("Кнопка смены языка перенастроена", "Language switch key fixed")

    @objc func repairFn() {
        FnSetup.repair()
        notify(fixedTitle, L("Проблема исправлена: Fn (🌐) снова переключает язык сразу.",
                             "Problem solved: Fn (🌐) switches the input language instantly again."))
    }

    func notify(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    /// Мгновенная смена языка по Fn — обычный переключатель: включил / выключил,
    /// приложение продолжает работать. Выключено — Fn ведёт себя как в стандартной macOS.
    var fnFixEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "fnFixEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "fnFixEnabled") }
    }
    var fnItem: NSMenuItem?
    var repairItem: NSMenuItem?

    @objc func toggleFn() {
        fnFixEnabled.toggle()
        if fnFixEnabled {
            FnSetup.repair()
            UserDefaults.standard.set(true, forKey: "fnSetupDone")
        } else {
            FnSetup.uninstall()
        }
        refreshMenu()
    }

    @objc func checkUpdates() { Updater.shared.check(userInitiated: true) }

    /// Запуск прямо из DMG — предлагаем скопировать в «Программы».
    func moveToApplicationsIfNeeded() -> Bool {
        let here = Bundle.main.bundleURL
        guard here.path.hasPrefix("/Volumes/") else { return false }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = L("Переместить PuntoLite в «Программы»?", "Move PuntoLite to Applications?")
        a.informativeText = L("Из образа диска приложение не сможет обновляться и запускаться при входе.",
                              "Running from the disk image, the app can't update itself or start at login.")
        a.addButton(withTitle: L("Переместить", "Move"))
        a.addButton(withTitle: L("Не сейчас", "Not now"))
        guard a.runModal() == .alertFirstButtonReturn else { return false }
        let dest = URL(fileURLWithPath: "/Applications/PuntoLite.app")
        let fm = FileManager.default
        try? fm.removeItem(at: dest)
        guard FnSetup.run("/usr/bin/ditto", [here.path, dest.path]) == 0 else { return false }
        FnSetup.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", dest.path])
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"\(dest.path)\""]
        try? p.run()
        NSApp.terminate(nil)
        return true
    }

    @objc func openAXSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(u)
        }
    }

    @objc func togglePause() {
        paused.toggle()
        pauseItem.state = paused ? .on : .off
        buffer.removeAll()
        applyTapState()
    }

    @objc func toggleAssist() {
        if assistEnabled {
            let llm = LocalLLM.shared
            if llm.modelPath != nil || llm.downloading {          // выключить = удалить модель
                NSApp.activate(ignoringOtherApps: true)
                let a = NSAlert()
                a.messageText = L("Выключить AI Check / Rephrase?", "Turn off AI Check / Rephrase?")
                a.informativeText = (llm.downloading ? L("Скачивание будет отменено. ", "The download will be canceled. ") : "")
                    + String(format: L("Модель (%@) будет удалена с диска. Включите снова — скачается заново.",
                                       "The model (%@) will be deleted from disk. Turn it back on to download it again."), modelSizeText())
                a.addButton(withTitle: L("Выключить и удалить", "Turn Off and Delete"))
                a.addButton(withTitle: L("Отмена", "Cancel"))
                guard a.runModal() == .alertFirstButtonReturn else { return }
            }
            assistEnabled = false
            assist.popup.close()
            llm.removeAll()
        } else {
            assistEnabled = true
            if !LocalLLM.shared.isInstalled { askModelDownload() }
        }
        refreshMenu()
        applyTapState()
    }

    /// Размер модели: настоящий, если файл есть, иначе ожидаемый.
    func modelSizeText() -> String {
        var gb = LocalLLM.model.sizeGB
        if let path = LocalLLM.shared.modelPath,
           let bytes = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber {
            gb = bytes.doubleValue / 1_000_000_000
        }
        return String(format: L("%.1f ГБ", "%.1f GB"), gb)
    }

    /// Скачать модель: из окна при первом запуске или кнопкой во всплывашке ⌃⌥.
    func startModelDownload() {
        assistEnabled = true
        LocalLLM.shared.install(LocalLLM.model) { err in
            self.refreshMenu()
            guard let err = err else { return }
            if (err as NSError).code == NSURLErrorCancelled { return }
            self.notify(L("Не удалось скачать модель", "Couldn't download the model"), err.localizedDescription)
        }
        refreshMenu()
        applyTapState()
    }

    /// «Скачать модель (5,7 ГБ)?» — «Не сейчас» выключает проверку текста.
    func askModelDownload() {
        let llm = LocalLLM.shared
        guard !llm.downloading, !llm.isInstalled else { return }
        if llm.modelPath != nil {          // модель есть, не хватает только сервера — докачиваем молча
            llm.installServerIfNeeded { _ in DispatchQueue.main.async { self.refreshMenu() } }
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = String(format: L("Скачать модель для AI Check / Rephrase (%.1f ГБ)?", "Download the AI Check / Rephrase model (%.1f GB)?"),
                               LocalLLM.model.sizeGB)
        a.informativeText = L("Выделите текст и нажмите ⌃⌥ — PuntoLite исправит ошибки и предложит перефраз, на русском и английском. Модель работает на этом Mac, текст никуда не отправляется.",
                              "Select text and press ⌃⌥ — PuntoLite fixes mistakes and suggests rewrites, in Russian and English. The model runs on this Mac; your text never leaves it.")
        a.addButton(withTitle: L("Скачать", "Download"))
        a.addButton(withTitle: L("Не сейчас", "Not now"))
        if a.runModal() == .alertFirstButtonReturn {
            startModelDownload()
        } else {
            assistEnabled = false
            refreshMenu()
            applyTapState()
        }
    }

    // MARK: Меню

    /// Пункт меню в две строки: название и серая подсказка под ним.
    func setTitle(_ item: NSMenuItem?, _ title: String, _ sub: String?) {
        guard let item = item else { return }
        var main: [NSAttributedString.Key: Any] = [.font: NSFont.menuFont(ofSize: 0)]
        if !item.isEnabled { main[.foregroundColor] = NSColor.disabledControlTextColor }   // у attributedTitle серость сама не включается
        let s = NSMutableAttributedString(string: title, attributes: main)
        if let sub = sub {
            s.append(NSAttributedString(string: "\n" + sub, attributes: [
                .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor]))
        }
        item.attributedTitle = s
    }

    func refreshMenu() {
        let llm = LocalLLM.shared
        fnItem?.state = fnFixEnabled ? .on : .off
        assistItem?.state = assistEnabled ? .on : .off
        updateTransMenu()
        let assistSub: String
        if llm.downloading {
            assistSub = L("Скачивается модель… ", "Downloading the model… ") + "\(Int(llm.progress * 100))%"
        } else if assistEnabled && !llm.isInstalled {
            assistSub = L("Модель не скачана", "Model not downloaded")
        } else {
            assistSub = L("⌃⌥ — выделенный текст", "⌃⌥ on selected text")
        }
        setTitle(assistItem, L("AI Check · перефраз · перевод", "AI Check · Rephrase · Translate"),
                 llm.downloading ? assistSub : assistSub + L(" · модель ", " · model ") + modelSizeText())
        updateTitle()
    }

    func applicationWillTerminate(_ notification: Notification) {
        LocalLLM.shared.stopOwnServer()
    }


    /// Перехват клавиатуры: исправление раскладки (если включено) и страховка Fn.
    /// Доступ запрашиваем только ради исправления раскладки; если он уже выдан —
    /// перехват работает и для страховки Fn.
    func applyTapState() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
        else if needsTap { requestAccessAndStart() }
        else if AXIsProcessTrusted() { startTap() }
        updateTitle()
    }

    /// Доступ к «Универсальному доступу» нужен только для исправления раскладки.
    /// После обновления (новая подпись) macOS считает приложение другим: старая
    /// запись остаётся, но не работает. Тогда сбрасываем её и просим включить заново.
    func requestAccessAndStart(userInitiated: Bool = false) {
        if AXIsProcessTrusted() { startTap(); return }
        let ud = UserDefaults.standard
        let version = Updater.shared.current
        let afterUpdate = isReturningUser && ud.string(forKey: "accessResetVersion") != version
        if afterUpdate || userInitiated {
            ud.set(version, forKey: "accessResetVersion")
            FnSetup.run("/usr/bin/tccutil", ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "local.puntolite"])
            explainAccess(afterUpdate: afterUpdate && !userInitiated)
        }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if accessTimer == nil {
            accessTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
                guard let self = self else { t.invalidate(); return }
                if AXIsProcessTrusted() {
                    t.invalidate(); self.accessTimer = nil
                    if self.tap == nil { self.startTap() }
                }
            }
        }
        updateTitle()
    }

    func explainAccess(afterUpdate: Bool) {
        let why = afterUpdate
            ? L("PuntoLite обновился, и macOS просит подтвердить доступ ещё раз. ",
                "PuntoLite was updated, and macOS asks you to confirm access again. ")
            : ""
        notify(L("Включите PuntoLite в «Универсальном доступе»", "Turn on PuntoLite in Accessibility"),
               why + L("В открывшемся окне включите переключатель у PuntoLite.\n\nЭто нужно для исправления раскладки (⌥) и AI Check / Rephrase (⌃⌥). Смена языка по Fn работает и без этого.",
                       "In the window that opens, turn on the switch next to PuntoLite.\n\nThis is needed for the layout fix (⌥) and AI Check / Rephrase (⌃⌥). Instant language switching with Fn works without it."))
        openAXSettings()
    }

    @objc func fixAccess() { requestAccessAndStart(userInitiated: true) }

    @objc func toggleStats(_ sender: NSMenuItem) {
        Telemetry.shared.enabled.toggle()
        sender.state = Telemetry.shared.enabled ? .on : .off
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            notify(L("Не удалось изменить автозапуск", "Couldn't change Open at Login"),
                   L("Переместите приложение в папку «Программы» и попробуйте снова.",
                     "Move the app to the Applications folder and try again.") + "\n\(error.localizedDescription)")
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if moveToApplicationsIfNeeded() { return }
        isReturningUser = UserDefaults.standard.bool(forKey: "fnSetupDone")
        layouts = findLayouts()                                        // все раскладки — исправление ходит по ним по кругу

        if fnFixEnabled && FnSetup.ensure() {
            let extra = hasRussian
                ? L("\nOption (⌥) — исправить текст, набранный не в той раскладке.", "")
                : ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.notify(self.fixedTitle,
                            L("Проблема исправлена: Fn (🌐) теперь переключает язык сразу, без задержки.",
                              "Problem solved: Fn (🌐) now switches the input language instantly, with no delay.") + extra)
            }
        }
        Updater.shared.start()
        Telemetry.shared.flags = { [weak self] in
            guard let self else { return [] }
            return ["ai-\(self.assistEnabled ? "on" : "off")", "fn-\(self.fnFixEnabled ? "on" : "off")"]
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { Telemetry.shared.start() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let url = Bundle.main.url(forResource: "MenuIcon", withExtension: "pdf"),
           let img = NSImage(contentsOf: url) {
            img.size = NSSize(width: 20, height: 20)
            img.isTemplate = true                       // подстраивается под светлую/тёмную тему
            statusItem.button?.image = img
            statusItem.button?.imagePosition = .imageLeading
            statusItem.button?.title = ""
        }

        let menu = NSMenu()
        let acc = NSMenuItem(title: "", action: #selector(fixAccess), keyEquivalent: "")
        acc.target = self
        acc.isHidden = true
        menu.addItem(acc)
        accessItem = acc
        let accSep = NSMenuItem.separator()
        accSep.isHidden = true
        menu.addItem(accSep)
        accessSeparator = accSep

        if hasRussian {                       // исправление раскладки всегда включено — только подсказка
            let opt = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            opt.isEnabled = false             // всегда включено: серым, изменить нельзя
            opt.state = .on
            menu.addItem(opt)
            setTitle(opt, L("Option (⌥) — исправить раскладку", "Option (⌥) — fix wrong layout"),
                     L("⌥ Пробел — только последнее слово", "⌥ Space — last word only"))
            menu.addItem(.separator())
        }
        let fnI = NSMenuItem(title: "", action: #selector(toggleFn), keyEquivalent: "")
        fnI.target = self
        menu.addItem(fnI)
        fnItem = fnI
        setTitle(fnI, L("Мгновенная смена языка", "Instant language switch"), L("Fn (🌐) — без задержки", "Fn (🌐) — no delay"))
        let ai = NSMenuItem(title: "", action: #selector(toggleAssist), keyEquivalent: "")
        ai.target = self
        menu.addItem(ai)
        assistItem = ai
        let tl = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        tl.submenu = NSMenu()
        tl.submenu?.delegate = self
        menu.addItem(tl)
        transItem = tl
        updateTransMenu()

        menu.addItem(.separator())
        pauseItem = NSMenuItem(title: L("Пауза", "Pause"), action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        loginItem = NSMenuItem(title: L("Запускать при входе", "Open at Login"), action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.target = self
        // автозапуск включаем сами при первом запуске
        let ud = UserDefaults.standard
        if !ud.bool(forKey: "didSetupLogin") {
            ud.set(true, forKey: "didSetupLogin")
            try? SMAppService.mainApp.register()
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(loginItem)
        let stats = NSMenuItem(title: L("Анонимная статистика", "Anonymous usage stats"), action: #selector(toggleStats(_:)), keyEquivalent: "")
        stats.target = self
        stats.state = Telemetry.shared.enabled ? .on : .off
        stats.toolTip = L("Раз в день: версия, macOS, языки и включённые функции. Без текста и без идентификаторов.",
                          "Once a day: version, macOS, languages and which features are on. No text, no identifiers.")
        menu.addItem(stats)

        menu.addItem(.separator())
        let upd = NSMenuItem(title: "", action: #selector(checkUpdates), keyEquivalent: "")
        upd.target = self
        setTitle(upd, L("Проверить обновления…", "Check for Updates…"), L("Версия ", "Version ") + Updater.shared.current)
        menu.addItem(upd)
        menu.addItem(NSMenuItem(title: L("Выход", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        curSourceID = currentSourceID()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(sourceChanged),
            name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(layoutsChanged),
            name: NSNotification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
            object: nil, suspensionBehavior: .deliverImmediately)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(resetBuffer),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        assist.app = self
        if Bundle.main.bundlePath.hasPrefix("/Applications/") {
            LocalLLM.shared.installUninstallWatcher(appPath: Bundle.main.bundlePath)
        }
        LocalLLM.shared.cleanupModels()
        LocalLLM.shared.cleanupPartials(keepForResume: assistEnabled)
        LocalLLM.shared.onChange = { [weak self] in self?.refreshMenu() }
        refreshMenu()
        applyTapState()
        // Модель качаем только если галочку поставил сам пользователь; при первом запуске
        // и после обновления ничего не скачиваем и не спрашиваем.
        if assistEnabled && !LocalLLM.shared.isInstalled && !LocalLLM.shared.downloading {
            startModelDownload()                                              // включено, но модели нет — докачиваем
        }
    }

    func startTap() {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        var mask: CGEventMask = 0
        for t in types { mask |= CGEventMask(1) << CGEventMask(t.rawValue) }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: mask,
                                        callback: tapCallback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            updateTitle()
            return
        }
        tap = t
        UserDefaults.standard.set(Updater.shared.current, forKey: "accessResetVersion")
        let rl = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), rl, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        updateTitle()
    }

    // MARK: События клавиатуры

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return pass
        }
        let fixActive = layoutFixActive
        if event.getIntegerValueField(.eventSourceUserData) == magic { return pass }
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))

        switch type {
        case .flagsChanged:
            // ⌃⌥ — нажали и отпустили без других клавиш: AI Check / Rephrase
            if assistActive {
                let f = event.flags
                let both = f.contains(.maskAlternate) && f.contains(.maskControl)
                if both && !comboDown {
                    comboDown = true
                    comboUsed = !f.intersection([.maskCommand, .maskShift, .maskSecondaryFn]).isEmpty
                    comboTime = Date()
                } else if comboDown {
                    if !f.intersection([.maskCommand, .maskShift, .maskSecondaryFn]).isEmpty { comboUsed = true }
                    if !f.contains(.maskAlternate) && !f.contains(.maskControl) {
                        comboDown = false
                        if !comboUsed && Date().timeIntervalSince(comboTime) < 1.0 {
                            DispatchQueue.main.async { self.assist.run() }
                        }
                    }
                }
            }
            if (code == 58 || code == 61) && fixActive {       // Option (левый / правый)
                let others: CGEventFlags = [.maskCommand, .maskControl, .maskShift, .maskSecondaryFn]
                let down = event.flags.contains(.maskAlternate)
                if down && !optDown {
                    optDown = true
                    optUsed = !event.flags.intersection(others).isEmpty
                    optTime = Date()
                } else if !down && optDown {
                    optDown = false
                    if !optUsed && Date().timeIntervalSince(optTime) < 0.5 {
                        runFix { self.fnSpace() }
                    }
                }
                return pass
            }
            if optDown { optUsed = true }                      // Option в сочетании с другим модификатором
            if (code == 63 || code == 179) && fnFixEnabled {   // Fn / Globe
                let down = event.flags.contains(.maskSecondaryFn)
                if down && !fnDown {
                    fnDown = true; fnUsed = false; pendingFix = false; fnTime = Date()
                } else if !down && fnDown {
                    fnDown = false
                    if pendingFix {
                        pendingFix = false
                        DispatchQueue.main.async { self.fnSpace() }
                    } else if !fnUsed && Date().timeIntervalSince(fnTime) < 0.6 {
                        DispatchQueue.main.async { if self.hasRussian { self.select((self.currentIndex() + 1) % self.layouts.count) } }
                    }
                }
            }
            return pass

        case .keyDown:
            if assist.isShown && assist.handleKey(code: code, flags: event.flags) { return nil }
            if comboDown { comboUsed = true }                  // ⌃⌥+клавиша — обычное сочетание
            if optDown { optUsed = true }                      // ⌥+клавиша — обычный ввод, не наш тап
            if optDown && code == 49 && fixActive &&           // Option + Space — только последнее слово
               event.flags.intersection([.maskCommand, .maskControl, .maskShift, .maskSecondaryFn]).isEmpty {
                swallowSpaceUp = true
                runFix { self.lastWordFix() }
                return nil
            }
            if code == 79 {                                 // F18 (= Fn через hidutil)
                // пропускаем дальше: язык переключает сама macOS по сочетанию F18
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    f18Down = true
                    f18Watchdog()                           // если программа «съела» сочетание — переключим сами
                }
                return pass
            }
            if f18Down || fnDown {                          // сочетания с Fn — не трогаем
                fnUsed = true
                buffer.removeAll()
                return pass
            }
            if fixActive { record(event, code: code) }
            return pass

        case .keyUp:
            if code == 79 { f18Down = false; return pass }
            if code == 49 && swallowSpaceUp { swallowSpaceUp = false; return nil }
            if swallowUp.remove(code) != nil { return nil }
            return pass

        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if optDown { optUsed = true }                      // ⌥+клик
            if comboDown { comboUsed = true }
            buffer.removeAll()
            cycle = nil
            return pass

        default:
            return pass
        }
    }

    func record(_ e: CGEvent, code: UInt16) {
        cycle = nil
        let f = e.flags
        if f.contains(.maskCommand) || f.contains(.maskControl) || f.contains(.maskAlternate) {
            buffer.removeAll(); return
        }
        if code == 51 { if !buffer.isEmpty { buffer.removeLast() }; return }   // Backspace
        if code == 49 { buffer.append(.space); trim(); return }                  // Space
        let li = currentIndex()
        let mods = (f.contains(.maskShift) ? 1 : 0) | (f.contains(.maskAlphaShift) ? 2 : 0)
        guard li >= 0, code < 128, !layouts[li].table[mods][Int(code)].isEmpty else {
            buffer.removeAll(); return
        }
        buffer.append(.key(Stroke(code: code, mods: mods, layout: li)))
        trim()
    }

    func trim() { if buffer.count > 400 { buffer.removeFirst(100) } }

    @objc func resetBuffer() { buffer.removeAll() }

    // MARK: Раскладки

    func currentIndex() -> Int {
        let cur = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let p = TISGetInputSourceProperty(cur, kTISPropertyInputSourceID) else { return -1 }
        let id = Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
        for (i, l) in layouts.enumerated() where l.id == id { return i }
        return -1
    }

    // MARK: Страховка Fn: программы, которые глотают сочетание смены языка

    func sourceID(_ src: TISInputSource) -> String? {
        guard let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }

    func currentSourceID() -> String? { sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue()) }

    /// Раскладки добавили или убрали в Системных настройках — перечитываем список.
    @objc func layoutsChanged() {
        layouts = findLayouts()
        speller = Speller()
        updateTransMenu()
    }

    @objc func sourceChanged() {
        if let id = currentSourceID(), id != curSourceID {
            prevSourceID = curSourceID
            curSourceID = id
        }
        updateTitle()
    }

    func selectableSources() -> [TISInputSource] {
        let filter: [String: Any] = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
                                     kTISPropertyInputSourceIsSelectCapable as String: true]
        guard let raw = TISCreateInputSourceList(filter as CFDictionary, false) else { return [] }
        return raw.takeRetainedValue() as NSArray as! [TISInputSource]
    }

    /// Fn (F18) обычно переключает сама macOS. Некоторые окна (например, диалоги
    /// Photoshop) перехватывают сочетание — тогда язык не меняется. Если за 0,3 с
    /// смены не было, переключаем на предыдущий язык сами.
    func f18Watchdog() {
        let before = currentSourceID()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard self.currentSourceID() == before else { return }
            let sources = self.selectableSources()
            let target = sources.first(where: { self.sourceID($0) == self.prevSourceID && self.prevSourceID != before })
                ?? sources.first(where: { self.sourceID($0) != before })
            if let t = target { TISSelectInputSource(t) }
        }
    }

    func select(_ i: Int) {
        TISSelectInputSource(layouts[i].source)
        updateTitle()
    }

    @objc func updateTitle() {
        let noAccess = needsTap && tap == nil
        statusItem?.button?.title = noAccess ? " !" : ""                 // «!» — нет доступа
        var keys: [String] = []
        if layoutFixActive { keys.append("⌥") }
        if assistActive { keys.append("⌃⌥") }
        accessItem?.title = L("⚠️ Дайте доступ, чтобы работали ", "⚠️ Grant access so these work: ")
            + keys.joined(separator: L(" и ", " and ")) + "…"
        accessItem?.isHidden = !noAccess
        accessSeparator?.isHidden = !noAccess
        statusItem?.button?.appearsDisabled = paused                     // на паузе иконка бледная
    }

    // MARK: Конвертация

    /// В какой раскладке набрана строка: в какой больше её букв; при равенстве — текущая, затем первая.
    func sourceLayout(_ s: String) -> Int? {
        let letters = s.filter { $0.isLetter }
        guard !letters.isEmpty, !layouts.isEmpty else { return nil }
        let cur = currentIndex()
        var best = -1, bestScore = -1
        for (i, l) in layouts.enumerated() {
            let sc = letters.reduce(0) { $0 + (l.reverse[$1] != nil ? 1 : 0) }
            if sc > bestScore || (sc == bestScore && i == cur) { best = i; bestScore = sc }
        }
        return best
    }

    func convert(_ s: String, from src: Int, to dst: Int) -> String {
        guard src != dst else { return s }
        var out = ""
        for c in s {
            if let m = layouts[src].reverse[c] {
                let t = layouts[dst].table[m.1][Int(m.0)]
                out += t.isEmpty ? String(c) : t
            } else {
                out.append(c)
            }
        }
        return out
    }

    /// Остальные раскладки по кругу, начиная со следующей за src.
    func others(after src: Int) -> [Int] {
        (1..<max(layouts.count, 1)).map { (src + $0) % layouts.count }
    }

    /// Куда конвертировать: первая по кругу раскладка, где получились настоящие слова; иначе — следующая.
    func convertAuto(_ s: String) -> (text: String, src: Int, dst: Int) {
        let cur = currentIndex()
        let src = sourceLayout(s) ?? (cur >= 0 ? cur : 0)
        // похожие раскладки (русская/украинская, английская/немецкая) часто дают тот же текст — их пропускаем
        let cands = others(after: src).filter { convert(s, from: src, to: $0) != s }
        guard let first = cands.first else { return (s, src, src) }
        let words: (String) -> [String] = { $0.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty } }
        var best = first, bestScore = -1
        for d in cands {
            let ws = words(convert(s, from: src, to: d))
            let ok = ws.filter { self.speller.isWord($0, self.layouts[d].lang) }.count
            if !ws.isEmpty && ok == ws.count { best = d; break }
            if ok > bestScore { best = d; bestScore = ok }
        }
        return (convert(s, from: src, to: best), src, best)
    }

    func status(_ token: String) -> WordStatus {
        // ссылки, почты, числа, код — не трогаем
        if token.rangeOfCharacter(from: .decimalDigits) != nil { return .right }
        for bad in ["@", "/", "\\", "_", "#", "://"] where token.contains(bad) { return .right }

        let conv = convertAuto(token)
        let letters = CharacterSet.letters
        let tCore = token.trimmingCharacters(in: letters.inverted)
        let aCore = conv.text.trimmingCharacters(in: letters.inverted)
        if tCore.isEmpty && aCore.isEmpty { return .right }

        let tOK = speller.isWord(tCore, layouts[conv.src].lang)
        let aOK = speller.isWord(aCore, layouts[conv.dst].lang)
        let short = max(tCore.count, aCore.count) <= 2
        switch (tOK, aOK) {
        case (true, false): return .right
        case (false, true): return short ? .unsure : .wrong
        case (true, true):  return short ? .unsure : .right
        default:            return .unsure          // нет в словарях: решаем по соседям
        }
    }

    /// Находит слова не в той раскладке. forceLast — если ничего не найдено,
    /// конвертировать последнее слово.
    func analyze(_ text: String, forceLast: Bool) -> TextFix? {
        let chars = Array(text)
        var tokens: [Range<Int>] = []
        var i = 0
        while i < chars.count {
            if chars[i].isWhitespace { i += 1; continue }
            var j = i
            while j < chars.count, !chars[j].isWhitespace { j += 1 }
            tokens.append(i..<j)
            i = j
        }
        guard !tokens.isEmpty else { return nil }

        let firm = tokens.map { status(String(chars[$0])) }
        var st = firm
        for k in st.indices where firm[k] == .unsure {
            var left: WordStatus? = nil
            var right: WordStatus? = nil
            var a = k - 1
            while a >= 0 { if firm[a] != .unsure { left = firm[a]; break }; a -= 1 }
            var b = k + 1
            while b < firm.count { if firm[b] != .unsure { right = firm[b]; break }; b += 1 }
            let wrong: Bool
            switch (left, right) {
            case (.some(let x), .some(let y)): wrong = x == .wrong && y == .wrong
            case (.some(let x), nil):          wrong = x == .wrong
            case (nil, .some(let y)):          wrong = y == .wrong
            default:                           wrong = false
            }
            st[k] = wrong ? .wrong : .right
        }

        var wrongIdx = st.indices.filter { st[$0] == .wrong }
        if wrongIdx.isEmpty {
            guard forceLast else { return nil }
            wrongIdx = [tokens.count - 1]
        }
        let wrongSet = Set(wrongIdx)
        let start = tokens[wrongIdx[0]].lowerBound

        var out = ""
        var pos = start
        var dsts: [Int: Int] = [:]
        for (k, r) in tokens.enumerated() where r.upperBound > start {
            out += String(chars[pos..<r.lowerBound])
            let tok = String(chars[r])
            if wrongSet.contains(k) {
                let c = convertAuto(tok)
                out += c.text
                dsts[k] = c.dst
            } else {
                out += tok
            }
            pos = r.upperBound
        }
        out += String(chars[pos..<chars.count])

        let last = tokens.count - 1
        let lastTok = String(chars[tokens[last]])
        return TextFix(start: start, newText: out,
                       flipped: wrongIdx.map { tokens[$0] },
                       dsts: wrongIdx.map { dsts[$0] ?? 0 },
                       finalLayout: dsts[last] ?? sourceLayout(lastTok))
    }

    // MARK: Исправление раскладки (Option)

    func fnSpace() {
        if let el = editableFocused() {
            if cycleAgain(el) { return }
            if let sel = axString(el, kAXSelectedTextAttribute), !sel.isEmpty {
                let conv = convertAuto(sel)
                let loc = axRange(el)?.location ?? 0
                replaceSelection(el, with: conv.text)
                startCycle(loc: loc, orig: sel, inserted: conv.text, flipped: [0..<sel.count], dsts: [conv.dst])
                buffer.removeAll()
                select(conv.dst)
                return
            }
            if fixViaAX(el) { return }
        }
        fixViaBuffer()
    }

    var fixBusy = false
    var lastFixAt = Date.distantPast

    /// Повторное ⌥ сразу после исправления: те же слова — в следующую раскладку по кругу,
    /// после последней — обратно как было. Любое нажатие клавиши или клик сбрасывают круг.
    struct Cycle {
        let loc: Int                // где начинается заменённый кусок (UTF-16)
        var current: String         // что сейчас вставлено
        let orig: [Character]       // как было набрано
        let flipped: [Range<Int>]   // какие слова меняем (индексы в orig)
        let srcs: [Int]             // в какой раскладке каждое было набрано
        var curs: [Int]             // в какой раскладке каждое сейчас
    }
    var cycle: Cycle?

    func startCycle(loc: Int, orig: String, inserted: String, flipped: [Range<Int>], dsts: [Int]) {
        let o = Array(orig)
        let srcs = flipped.map { r in sourceLayout(String(o[r])) ?? 0 }
        cycle = Cycle(loc: loc, current: inserted, orig: o, flipped: flipped, srcs: srcs, curs: dsts)
    }

    func cycleAgain(_ el: AXUIElement) -> Bool {
        guard var c = cycle, layouts.count >= 2, let value = axString(el, kAXValueAttribute), let sel = axRange(el) else { return false }
        let ns = value as NSString
        let len = (c.current as NSString).length
        guard sel.location == c.loc + len, c.loc + len <= ns.length,
              ns.substring(with: NSRange(location: c.loc, length: len)) == c.current else { cycle = nil; return false }
        // следующая раскладка, в которой текст действительно другой
        var out = c.current
        for _ in 0..<layouts.count {
            c.curs = c.curs.map { ($0 + 1) % layouts.count }
            out = ""
            var pos = 0
            for (k, r) in c.flipped.enumerated() {
                out += String(c.orig[pos..<r.lowerBound])
                out += convert(String(c.orig[r]), from: c.srcs[k], to: c.curs[k])
                pos = r.upperBound
            }
            out += String(c.orig[pos...])
            if out != c.current { break }
        }
        guard out != c.current else { return true }
        guard setRange(el, CFRange(location: c.loc, length: len)) else { return false }
        usleep(20_000)
        replaceSelection(el, with: out)
        buffer.removeAll()
        c.current = out
        cycle = c
        if let l = c.curs.last { select(l) }
        return true
    }

    /// Одно исправление за раз: повторные нажатия, пока идёт замена, игнорируются.
    func runFix(_ work: @escaping () -> Void) {
        guard !fixBusy, Date().timeIntervalSince(lastFixAt) > 0.35 else { return }
        fixBusy = true
        DispatchQueue.main.async {
            work()
            self.lastFixAt = Date()
            self.fixBusy = false
        }
    }

    /// Option + Space: конвертировать только последнее слово перед курсором —
    /// до первого пробела или спецсимвола. Если есть выделение — его.
    func lastWordFix() {
        let isLetter: (String) -> Bool = { !$0.isEmpty && $0.unicodeScalars.allSatisfy { CharacterSet.letters.contains($0) } }
        if let el = editableFocused(), cycleAgain(el) { return }
        if let el = editableFocused(), let value = axString(el, kAXValueAttribute), let sel = axRange(el) {
            let ns = value as NSString
            let cursor = sel.location
            if cursor != kCFNotFound, cursor >= 0, cursor + max(sel.length, 0) <= ns.length {
                if sel.length > 0 {
                    let orig = ns.substring(with: NSRange(location: cursor, length: sel.length))
                    let conv = convertAuto(orig)
                    replaceSelection(el, with: conv.text)
                    startCycle(loc: cursor, orig: orig, inserted: conv.text, flipped: [0..<orig.count], dsts: [conv.dst])
                    buffer.removeAll()
                    select(conv.dst)
                    return
                }
                var start = cursor
                while start > 0 {
                    let r = ns.rangeOfComposedCharacterSequence(at: start - 1)
                    guard isLetter(ns.substring(with: r)) else { break }
                    start = r.location
                }
                guard start < cursor else { return }
                let orig = ns.substring(with: NSRange(location: start, length: cursor - start))
                let conv = convertAuto(orig)
                if setRange(el, CFRange(location: start, length: cursor - start)) {
                    usleep(20_000)
                    replaceSelection(el, with: conv.text)
                    startCycle(loc: start, orig: orig, inserted: conv.text, flipped: [0..<orig.count], dsts: [conv.dst])
                    buffer.removeAll()
                    select(conv.dst)
                    return
                }
            }
        }
        // Запасной путь (терминал, Electron): по запомненным нажатиям.
        var n = 0
        for e in buffer.reversed() {
            guard case .key(let k) = e, isLetter(layouts[k.layout].table[k.mods][Int(k.code)]) else { break }
            n += 1
        }
        guard n > 0 else { return }
        var out = ""
        var word = ""
        for idx in (buffer.count - n)..<buffer.count {
            if case .key(let k) = buffer[idx] { word += layouts[k.layout].table[k.mods][Int(k.code)] }
        }
        let dst = convertAuto(word).dst
        for idx in (buffer.count - n)..<buffer.count {
            if case .key(var k) = buffer[idx] {
                let flipped = dst
                let t = layouts[flipped].table[k.mods][Int(k.code)]
                out += t.isEmpty ? layouts[k.layout].table[k.mods][Int(k.code)] : t
                k.layout = flipped
                buffer[idx] = .key(k)
            }
        }
        backspaces(n)
        insert(out)
        select(dst)
    }

    /// Основной путь: читаем текст до курсора через Accessibility.
    func fixViaAX(_ el: AXUIElement) -> Bool {
        guard let value = axString(el, kAXValueAttribute), let sel = axRange(el) else { return false }
        let ns = value as NSString
        let cursor = sel.location
        guard cursor != kCFNotFound, cursor >= 0, cursor <= ns.length else { return false }

        var from = max(0, cursor - maxLookback)
        if from > 0 {
            from = ns.rangeOfComposedCharacterSequence(at: from).location
            // начинаем с целого слова
            let ws = ns.rangeOfCharacter(from: .whitespacesAndNewlines, options: [],
                                         range: NSRange(location: from, length: cursor - from))
            if ws.location != NSNotFound { from = ws.location + 1 }
        }
        let text = ns.substring(with: NSRange(location: from, length: cursor - from))
        guard let fix = analyze(text, forceLast: true) else { return true }

        let prefix = String(Array(text)[0..<fix.start]).utf16.count
        let loc = from + prefix
        guard setRange(el, CFRange(location: loc, length: cursor - loc)) else { return false }
        usleep(20_000)
        replaceSelection(el, with: fix.newText)
        buffer.removeAll()
        startCycle(loc: loc, orig: String(Array(text)[fix.start...]), inserted: fix.newText,
                   flipped: fix.flipped.map { ($0.lowerBound - fix.start)..<($0.upperBound - fix.start) }, dsts: fix.dsts)
        if let l = fix.finalLayout { select(l) }
        return true
    }

    /// Запасной путь (терминал, Electron): по запомненным нажатиям.
    func fixViaBuffer() {
        guard !buffer.isEmpty else { return }
        let rendered = buffer.map { e -> String in
            switch e {
            case .space: return " "
            case .key(let k): return layouts[k.layout].table[k.mods][Int(k.code)]
            }
        }
        guard rendered.allSatisfy({ $0.count == 1 }) else { buffer.removeAll(); return }
        guard let fix = analyze(rendered.joined(), forceLast: true) else { return }

        backspaces(buffer.count - fix.start)
        insert(fix.newText)
        for (r, d) in zip(fix.flipped, fix.dsts) {
            for idx in r {
                if case .key(var k) = buffer[idx] {
                    k.layout = d
                    buffer[idx] = .key(k)
                }
            }
        }
        if let l = fix.finalLayout { select(l) }
    }

    // MARK: Accessibility

    func editableFocused() -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.25)
        var f: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &f) == .success,
              let fv = f else { return nil }
        let el = fv as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.25)
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(el, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue else { return nil }
        return el
    }

    /// Сфокусированный элемент (для чтения выделения; менять его не обязательно можно).
    func focusedElement() -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.25)
        var f: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &f) == .success,
              let fv = f else { return nil }
        let el = fv as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.25)
        return el
    }

    func axString(_ el: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v as? String
    }

    func axRange(_ el: AXUIElement) -> CFRange? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &v) == .success,
              let vv = v else { return nil }
        var r = CFRange()
        guard AXValueGetValue(vv as! AXValue, .cfRange, &r) else { return nil }
        return r
    }

    func setRange(_ el: AXUIElement, _ range: CFRange) -> Bool {
        var r = range
        guard let v = AXValueCreate(.cfRange, &r) else { return false }
        return AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, v) == .success
    }

    /// Заменяет выделенное: сначала через AX, если поле не поменялось — вставкой.
    /// Многие программы (браузеры, Electron) применяют замену не сразу, поэтому
    /// раньше текст иногда вставлялся повторно. Теперь вставляем запасным путём
    /// только если старое выделение всё ещё на месте — вставка его заменит, а не добавит.
    func replaceSelection(_ el: AXUIElement, with s: String) {
        let old = axString(el, kAXSelectedTextAttribute) ?? ""
        if old == s { return }
        let ok = AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute as CFString, s as CFString) == .success
        if old.isEmpty {
            if !ok { insert(s) }
            return
        }
        for _ in 0..<8 {
            usleep(40_000)
            guard let cur = axString(el, kAXSelectedTextAttribute), cur == old else { return }   // замена применилась
        }
        insert(s)                                   // выделение не тронуто — заменяем его вставкой
    }

    // MARK: Синтетический ввод

    func post(_ e: CGEvent, flags: CGEventFlags = []) {
        e.flags = flags
        e.setIntegerValueField(.eventSourceUserData, value: magic)
        e.post(tap: .cghidEventTap)
    }

    func pressKey(_ code: CGKeyCode, flags: CGEventFlags = []) {
        if let d = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: true) { post(d, flags: flags) }
        if let u = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: false) { post(u, flags: flags) }
    }

    func backspaces(_ n: Int) {
        guard n > 0 else { return }
        for _ in 0..<n { pressKey(51); usleep(1500) }
    }

    func insert(_ s: String) {
        if s.count > pasteThreshold { paste(s) } else { typeText(s) }
    }

    func typeText(_ s: String) {
        for ch in s {
            var units = Array(String(ch).utf16)
            for down in [true, false] {
                if let e = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: down) {
                    e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
                    post(e)
                }
            }
            usleep(1500)
        }
    }

    /// Вставка через буфер обмена с восстановлением его содержимого.
    func paste(_ s: String, keepOnClipboard: Bool = false) {
        let pb = NSPasteboard.general
        let saved = savePasteboard()
        pb.clearContents()
        pb.setString(s, forType: .string)
        pressKey(9, flags: .maskCommand)                       // ⌘V
        if keepOnClipboard { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.restorePasteboard(saved) }
    }

    func savePasteboard() -> [NSPasteboardItem] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for t in item.types {
                if let d = item.data(forType: t) { copy.setData(d, forType: t) }
            }
            return copy
        }
    }

    func restorePasteboard(_ saved: [NSPasteboardItem]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if !saved.isEmpty { pb.writeObjects(saved) }
    }
}

// MARK: - main

let application = NSApplication.shared
let delegate = App()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()

extension App: NSMenuDelegate {
    /// Список языков обновляем при каждом открытии: раскладки могли добавить или убрать.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === transItem?.submenu { updateTransMenu() }
    }
}
