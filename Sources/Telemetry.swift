// Анонимная статистика: раз в день — версия, macOS, язык системы, языки клавиатур
// и какие функции включены. Ни текста, ни идентификаторов: только счётчики в GoatCounter
// (без cookie, IP там не хранится). Выключается в меню — «Анонимная статистика».

import Foundation

final class Telemetry {
    static let shared = Telemetry()
    /// Счётчик GoatCounter — тот же, что на сайте.
    static let endpoint = "https://puntolite.goatcounter.com/count"

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "telemetryEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "telemetryEnabled"); if newValue { ping() } }
    }

    private var timer: Timer?
    /// Снимок состояния приложения на момент отправки (заполняет AppDelegate).
    var flags: () -> [String] = { [] }

    func start() {
        ping()
        timer = Timer.scheduledTimer(withTimeInterval: 3 * 3600, repeats: true) { [weak self] _ in self?.ping() }
    }

    /// Не чаще раза в сутки. Сборки не из /Applications (разработка) не считаем.
    func ping() {
        guard enabled, Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        let ud = UserDefaults.standard
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        let today = f.string(from: Date())
        guard ud.string(forKey: "telemetryDay") != today else { return }
        ud.set(today, forKey: "telemetryDay")

        let ver = Updater.shared.current
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let kb = Languages.installed().map(\.base).sorted().joined(separator: "+")
        var events = ["v-\(ver)", "macos-\(os.majorVersion)", "lang-\(Languages.system.base)", "kb-\(kb)"] + flags()
        if !ud.bool(forKey: "telemetryInstalled") { ud.set(true, forKey: "telemetryInstalled"); events.insert("install", at: 0) }

        send(path: "/app", title: "PuntoLite \(ver)", event: false)          // «посетитель» в день = активный пользователь
        for (i, e) in events.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i + 1) * 0.5) { self.send(path: e, title: e, event: true) }
        }
    }

    private func send(path: String, title: String, event: Bool) {
        var c = URLComponents(string: Self.endpoint)!
        c.queryItems = [URLQueryItem(name: "p", value: path), URLQueryItem(name: "t", value: title),
                        URLQueryItem(name: "e", value: event ? "true" : "false"),
                        URLQueryItem(name: "rnd", value: String(Int.random(in: 0..<1_000_000)))]
        guard let url = c.url else { return }
        var r = URLRequest(url: url, timeoutInterval: 15)
        let os = ProcessInfo.processInfo.operatingSystemVersion
        r.setValue("Mozilla/5.0 (Macintosh; Mac OS X \(os.majorVersion)_\(os.minorVersion)) PuntoLite/\(Updater.shared.current)",
                   forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r).resume()
    }
}
