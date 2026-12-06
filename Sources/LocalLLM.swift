// LocalLLM — одна локальная языковая модель на весь Mac.
//
// Всё лежит в общей папке ~/Library/Application Support/LocalLLM:
//   config.json   — какой сервер, какая модель, какой порт (читают все приложения);
//   llama.cpp/    — llama-server (скачивается с GitHub ggml-org/llama.cpp);
//   models/       — модели .gguf (по умолчанию Qwen3.5 с Hugging Face);
//   server.pid    — pid запущенного сервера.
// Сервер один, OpenAI-совместимый, на 127.0.0.1:<port>. Любое приложение:
// проверяет GET /health; если не отвечает — запускает сервер по config.json и
// ходит в POST /v1/chat/completions. Подробности — в README.md в той же папке.

import Cocoa

struct LLMModelOption {
    let title: String
    let file: String
    let url: String
    let sizeGB: Double
}

final class LocalLLM: NSObject, URLSessionDownloadDelegate {
    static let shared = LocalLLM()

    /// Модель одна: в папке models всегда лежит только она.
    static let model = LLMModelOption(title: "Qwen3.5 9B", file: "Qwen3.5-9B-Q4_K_M.gguf",
                                      url: "https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/main/Qwen3.5-9B-Q4_K_M.gguf",
                                      sizeGB: 5.7)
    var bundledModelPath: String { modelsDir.appendingPathComponent(Self.model.file).path }

    let root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LocalLLM", isDirectory: true)
    var configURL: URL { root.appendingPathComponent("config.json") }
    var pidURL: URL { root.appendingPathComponent("server.pid") }
    var defaultServer: URL { root.appendingPathComponent("llama.cpp/llama-server") }
    var modelsDir: URL { root.appendingPathComponent("models", isDirectory: true) }

    // MARK: Конфигурация (общая для всех приложений)

    struct Config: Codable {
        var port: Int = 8723
        var model: String? = nil       // путь к .gguf
        var server: String? = nil      // путь к llama-server
        var contextSize: Int = 8192
    }

    var config: Config {
        get {
            guard let d = try? Data(contentsOf: configURL),
                  let c = try? JSONDecoder().decode(Config.self, from: d) else { return Config() }
            return c
        }
        set {
            ensureRoot()
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try? enc.encode(newValue).write(to: configURL, options: .atomic)
        }
    }

    var baseURL: URL { URL(string: "http://127.0.0.1:\(config.port)")! }

    func ensureRoot() {
        let fm = FileManager.default
        try? fm.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        let readme = root.appendingPathComponent("README.md")
        if !fm.fileExists(atPath: readme.path) { try? Self.readme.write(to: readme, atomically: true, encoding: .utf8) }
    }

    /// Путь к модели: наша Qwen3.5 9B в models/, иначе модель, указанная вручную.
    var modelPath: String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: bundledModelPath) { return bundledModelPath }
        if let p = config.model, fm.fileExists(atPath: p), !p.hasPrefix(modelsDir.path) { return p }
        return nil
    }

    /// Убрать из models/ всё, кроме нашей модели, и прописать её в config.json.
    func cleanupModels() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: bundledModelPath) else { return }
        for f in (try? fm.contentsOfDirectory(at: modelsDir, includingPropertiesForKeys: nil)) ?? []
        where f.lastPathComponent != Self.model.file {
            try? fm.removeItem(at: f)
        }
        if config.model != bundledModelPath { setModel(bundledModelPath) }
    }

    var modelName: String? {
        modelPath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
    }

    var serverPath: String? {
        let fm = FileManager.default
        let candidates: [String?] = [config.server, defaultServer.path, "/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"]
        return candidates.compactMap { $0 }.first { fm.isExecutableFile(atPath: $0) }
    }

    var isInstalled: Bool { modelPath != nil && serverPath != nil }

    /// Самая крупная .gguf в папке (без mmproj — это зрение, нам не нужно).
    static func findGGUF(in dir: URL) -> String? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return nil }
        let ggufs = items.filter { $0.pathExtension.lowercased() == "gguf" && !$0.lastPathComponent.lowercased().contains("mmproj") }
        let sized = ggufs.map { ($0, (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return sized.max { $0.1 < $1.1 }?.0.path
    }

    /// Пользователь указал файл .gguf или папку с ним.
    func useModel(at url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return false }
        let path = isDir.boolValue ? Self.findGGUF(in: url) : (url.pathExtension.lowercased() == "gguf" ? url.path : nil)
        guard let p = path else { return false }
        var c = config
        c.model = p
        config = c
        stopOwnServer()                      // следующий запрос поднимет сервер с новой моделью
        return true
    }

    // MARK: Скачивание

    var downloading = false
    var progress: Double = 0
    var onChange: (() -> Void)?
    private var downloadDone: ((Error?) -> Void)?
    private var downloadDest: URL?
    private var session: URLSession?

    func install(_ option: LLMModelOption, done: @escaping (Error?) -> Void) {
        guard !downloading else { return }
        ensureRoot()
        downloading = true
        progress = 0
        onChange?()
        let finish: (Error?) -> Void = { err in
            DispatchQueue.main.async {
                self.downloading = false
                self.onChange?()
                done(err)
            }
        }
        installServerIfNeeded { err in
            if let err = err { finish(err); return }
            let dest = self.modelsDir.appendingPathComponent(option.file)
            if FileManager.default.fileExists(atPath: dest.path) {
                self.setModel(dest.path)
                finish(nil)
                return
            }
            self.download(URL(string: option.url)!, to: dest) { err in
                if err == nil { self.setModel(dest.path); self.cleanupModels() }
                finish(err)
            }
        }
    }

    private func setModel(_ path: String) {
        var c = config
        c.model = path
        config = c
    }

    /// Свежая сборка llama.cpp для macOS с GitHub.
    func installServerIfNeeded(done: @escaping (Error?) -> Void) {
        if serverPath != nil { done(nil); return }
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=10")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 30
        #if arch(arm64)
        let suffix = "bin-macos-arm64.tar.gz"
        #else
        let suffix = "bin-macos-x64.tar.gz"
        #endif
        URLSession.shared.dataTask(with: req) { data, _, error in
            guard error == nil, let data = data,
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                done(error ?? LLMError.message(L("Не удалось получить список сборок llama.cpp", "Couldn't list llama.cpp releases"))); return
            }
            var assetURL: URL?
            outer: for rel in list {
                for a in rel["assets"] as? [[String: Any]] ?? [] {
                    if let n = a["name"] as? String, n.hasSuffix(suffix),
                       let s = a["browser_download_url"] as? String { assetURL = URL(string: s); break outer }
                }
            }
            guard let src = assetURL else {
                done(LLMError.message(L("Не нашёл сборку llama.cpp для macOS", "No llama.cpp build for macOS found"))); return
            }
            let tgz = self.root.appendingPathComponent("llama.cpp.tar.gz")
            self.download(src, to: tgz, countsProgress: false) { err in
                if let err = err { done(err); return }
                let tmp = self.root.appendingPathComponent("llama.cpp.new", isDirectory: true)
                let fm = FileManager.default
                try? fm.removeItem(at: tmp)
                try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
                let ok = FnSetup.run("/usr/bin/tar", ["-xzf", tgz.path, "-C", tmp.path, "--strip-components", "1"]) == 0
                try? fm.removeItem(at: tgz)
                let dst = self.root.appendingPathComponent("llama.cpp", isDirectory: true)
                guard ok, fm.isExecutableFile(atPath: tmp.appendingPathComponent("llama-server").path) else {
                    try? fm.removeItem(at: tmp)
                    done(LLMError.message(L("Не удалось распаковать llama.cpp", "Couldn't unpack llama.cpp"))); return
                }
                try? fm.removeItem(at: dst)
                do { try fm.moveItem(at: tmp, to: dst) } catch { done(error); return }
                FnSetup.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", dst.path])
                var c = self.config
                c.server = self.defaultServer.path
                self.config = c
                done(nil)
            }
        }.resume()
    }

    private var countsProgress = true

    private func download(_ src: URL, to dest: URL, countsProgress: Bool = true, done: @escaping (Error?) -> Void) {
        downloadDest = dest
        downloadDone = done
        self.countsProgress = countsProgress
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 6 * 3600
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        session = s
        s.downloadTask(with: src).resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData _: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard countsProgress, totalBytesExpectedToWrite > 0 else { return }
        let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async {
            if Int(p * 100) != Int(self.progress * 100) { self.progress = p; self.onChange?() }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let dest = downloadDest else { return }
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            let done = downloadDone; downloadDone = nil
            done?(LLMError.message("HTTP \(http.statusCode)"))
            return
        }
        let fm = FileManager.default
        try? fm.removeItem(at: dest)
        do { try fm.moveItem(at: location, to: dest) } catch {
            let done = downloadDone; downloadDone = nil
            done?(error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        let done = downloadDone; downloadDone = nil
        done?(error)
    }

    func cancelDownload() {
        session?.invalidateAndCancel()
        session = nil
    }

    /// Удалить всё: модель, сервер, настройки (выключили проверку текста).
    func removeAll() {
        cancelDownload()
        stopOwnServer()
        FnSetup.run("/usr/bin/pkill", ["-f", root.appendingPathComponent("llama.cpp/llama-server").path])
        try? FileManager.default.removeItem(at: root)
    }

    /// Фоновый наблюдатель: если PuntoLite удалили из «Программ» (и он не вернулся
    /// за минуту — это не обновление), удаляет модель и сам себя.
    static let cleanupLabel = "local.puntolite.cleanup"

    func installUninstallWatcher(appPath: String) {
        let fm = FileManager.default
        let agent = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(Self.cleanupLabel).plist")
        let q: (String) -> String = { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = """
        [ -e \(q(appPath)) ] && exit 0
        sleep 60
        [ -e \(q(appPath)) ] && exit 0
        /usr/bin/pkill -f \(q(root.appendingPathComponent("llama.cpp/llama-server").path))
        /bin/rm -rf \(q(root.path))
        /bin/rm -f \(q(agent.path))
        /bin/launchctl remove \(Self.cleanupLabel)
        """
        let plist: [String: Any] = [
            "Label": Self.cleanupLabel,
            "ProgramArguments": ["/bin/sh", "-c", script],
            "WatchPaths": [appPath],
            "RunAtLoad": true,
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else { return }
        if (try? Data(contentsOf: agent)) == data { return }       // уже установлен
        try? fm.createDirectory(at: agent.deletingLastPathComponent(), withIntermediateDirectories: true)
        FnSetup.run("/bin/launchctl", ["unload", agent.path])
        try? data.write(to: agent)
        FnSetup.run("/bin/launchctl", ["load", agent.path])
    }

    // MARK: Сервер

    private var ownServer: Process?
    var ownServerRunning: Bool { ownServer?.isRunning == true }
    private var idleTimer: Timer?
    let idleTimeout: TimeInterval = 15 * 60      // через 15 минут без запросов освобождаем память

    func isAlive(_ done: @escaping (Bool) -> Void) {
        var req = URLRequest(url: baseURL.appendingPathComponent("health"))
        req.timeoutInterval = 1.5
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            done((resp as? HTTPURLResponse)?.statusCode == 200)
        }.resume()
    }

    /// Убедиться, что сервер отвечает: если нет — запустить и дождаться загрузки модели.
    func ensureServer(_ done: @escaping (Error?) -> Void) {
        isAlive { alive in
            if alive { done(nil); return }
            DispatchQueue.main.async {
                guard let server = self.serverPath, let model = self.modelPath else {
                    done(LLMError.notInstalled); return
                }
                if self.ownServer?.isRunning != true {
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: server)
                    p.arguments = ["-m", model, "--host", "127.0.0.1", "--port", "\(self.config.port)",
                                   "-c", "\(self.config.contextSize)", "-ngl", "99", "--jinja",
                                   "--parallel", "2", "--no-webui"]
                    p.currentDirectoryURL = URL(fileURLWithPath: server).deletingLastPathComponent()
                    let log = self.root.appendingPathComponent("server.log")
                    FileManager.default.createFile(atPath: log.path, contents: nil)
                    if let h = try? FileHandle(forWritingTo: log) { p.standardOutput = h; p.standardError = h }
                    do { try p.run() } catch { done(error); return }
                    self.ownServer = p
                    try? "\(p.processIdentifier)".write(to: self.pidURL, atomically: true, encoding: .utf8)
                }
                self.waitReady(deadline: Date().addingTimeInterval(120), done: done)
            }
        }
    }

    private func waitReady(deadline: Date, done: @escaping (Error?) -> Void) {
        isAlive { alive in
            if alive { done(nil); return }
            if self.ownServer?.isRunning == false || Date() > deadline {
                done(LLMError.message(L("Сервер модели не запустился. Журнал: ", "Model server didn't start. Log: ")
                                      + self.root.appendingPathComponent("server.log").path))
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { self.waitReady(deadline: deadline, done: done) }
        }
    }

    func touch() {
        DispatchQueue.main.async {
            self.idleTimer?.invalidate()
            self.idleTimer = Timer.scheduledTimer(withTimeInterval: self.idleTimeout, repeats: false) { [weak self] _ in
                self?.stopOwnServer()
            }
        }
    }

    /// Останавливаем только сервер, который запустили сами.
    func stopOwnServer() {
        if let p = ownServer, p.isRunning { p.terminate() }
        if ownServer != nil { try? FileManager.default.removeItem(at: pidURL) }
        ownServer = nil
    }

    // MARK: Запрос к модели

    /// Чат-запрос с ответом строго по JSON-схеме.
    func chat(system: String, user: String, schema: [String: Any], temperature: Double,
              done: @escaping (Result<[String: Any], Error>) -> Void) {
        ensureServer { err in
            if let err = err { done(.failure(err)); return }
            self.touch()
            var req = URLRequest(url: self.baseURL.appendingPathComponent("v1/chat/completions"))
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.timeoutInterval = 120
            let body: [String: Any] = [
                "model": self.modelName ?? "local",
                "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
                "temperature": temperature,
                "top_p": 0.9,
                "max_tokens": 4096,
                "chat_template_kwargs": ["enable_thinking": false],
                "response_format": ["type": "json_schema",
                                    "json_schema": ["name": "answer", "strict": true, "schema": schema]],
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            URLSession.shared.dataTask(with: req) { data, resp, error in
                if let error = error { done(.failure(error)); return }
                guard let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    done(.failure(LLMError.message(L("Пустой ответ модели", "Empty model response")))); return
                }
                if let e = json["error"] as? [String: Any] {
                    done(.failure(LLMError.message(e["message"] as? String ?? "error"))); return
                }
                guard let choices = json["choices"] as? [[String: Any]],
                      let msg = choices.first?["message"] as? [String: Any],
                      var content = msg["content"] as? String else {
                    done(.failure(LLMError.message(L("Непонятный ответ модели", "Unexpected model response")))); return
                }
                if let r = content.range(of: "</think>") { content = String(content[r.upperBound...]) }
                content = content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let d = content.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                    done(.failure(LLMError.message(L("Модель ответила не по формату", "Model reply wasn't valid JSON")))); return
                }
                done(.success(obj))
            }.resume()
        }
    }

    static let readme = """
    # LocalLLM — общая локальная модель

    Одна модель на весь Mac: приложения не держат свои копии, а ходят в один сервер.

    - `config.json` — `port`, `model` (путь к .gguf), `server` (путь к llama-server), `contextSize`.
    - `llama.cpp/` — сервер llama.cpp (https://github.com/ggml-org/llama.cpp).
    - `models/` — модели .gguf.
    - `server.pid` — pid сервера, если его запустило одно из приложений; `server.log` — журнал.

    ## Как подключить своё приложение

    1. Прочитать `config.json`.
    2. `GET http://127.0.0.1:<port>/health` — если 200, сервер уже работает.
    3. Иначе запустить:
       `<server> -m <model> --host 127.0.0.1 --port <port> -c <contextSize> -ngl 99 --jinja --parallel 2 --no-webui`
       и ждать, пока `/health` не вернёт 200.
    4. Запросы — OpenAI-совместимые: `POST /v1/chat/completions`.
       Для Qwen3.5 без «размышлений» передайте `"chat_template_kwargs": {"enable_thinking": false}`.

    Создано PuntoLite.
    """
}

enum LLMError: LocalizedError {
    case notInstalled
    case message(String)
    var errorDescription: String? {
        switch self {
        case .notInstalled: return L("Модель не установлена", "Model isn't installed")
        case .message(let m): return m
        }
    }
}
