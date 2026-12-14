import Foundation

/// Free, open-source neural voices that run on the phone through sherpa-onnx:
/// Kokoro-82M (Apache-2.0) and Piper (MIT; each voice has its own open licence).
/// Models are not bundled in the app. Each pack downloads once, the first time
/// someone picks one of its voices, from the sherpa-onnx releases on GitHub.
enum NaturalEngine: String { case kokoro, piper }

struct VoicePack {
    let id: String          // archive name on the sherpa-onnx "tts-models" release
    let engine: NaturalEngine
    let title: String
    let downloadMB: Int

    var url: URL { URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/\(id).tar.bz2")! }
}

struct NaturalVoice {
    let id: String          // "kokoro:af_heart" | "piper:en_US-lessac-medium"
    let name: String
    let detail: String
    let pack: VoicePack
    let speaker: Int32      // speaker id inside a multi-voice model
    let british: Bool

    var engine: NaturalEngine { pack.engine }
}

enum NaturalVoices {
    static let kokoroPack = VoicePack(id: "kokoro-int8-multi-lang-v1_0", engine: .kokoro, title: "Kokoro", downloadMB: 126)

    /// Speaker ids come from the model's own id2speaker table (Kokoro v1.0).
    private static let kokoro: [(String, Int32, String, String)] = [
        ("af_heart", 3, "Heart", "US, female"), ("af_bella", 2, "Bella", "US, female"),
        ("af_nicole", 6, "Nicole", "US, female, soft"), ("af_aoede", 1, "Aoede", "US, female"),
        ("af_kore", 5, "Kore", "US, female"), ("af_sarah", 9, "Sarah", "US, female"),
        ("am_michael", 16, "Michael", "US, male"), ("am_fenrir", 14, "Fenrir", "US, male"),
        ("am_puck", 18, "Puck", "US, male"), ("bf_emma", 21, "Emma", "UK, female"),
        ("bf_isabella", 22, "Isabella", "UK, female"), ("bm_george", 26, "George", "UK, male"),
        ("bm_fable", 25, "Fable", "UK, male"),
    ]

    private static let piper: [(String, String, String)] = [
        ("en_US-lessac-medium", "Lessac", "US, female"),
        ("en_US-kristin-medium", "Kristin", "US, female"),
        ("en_US-ryan-medium", "Ryan", "US, male"),
        ("en_GB-alba-medium", "Alba", "UK, female"),
        ("en_GB-northern_english_male-medium", "Northern English", "UK, male"),
    ]

    static let all: [NaturalVoice] =
        kokoro.map { key, sid, name, detail in
            NaturalVoice(id: "kokoro:\(key)", name: name, detail: detail, pack: kokoroPack,
                         speaker: sid, british: key.hasPrefix("b"))
        } +
        piper.map { key, name, detail in
            NaturalVoice(id: "piper:\(key)", name: name, detail: detail,
                         pack: VoicePack(id: "vits-piper-\(key)", engine: .piper, title: "Piper \(name)", downloadMB: 64),
                         speaker: 0, british: key.hasPrefix("en_GB"))
        }

    static func voice(_ id: String) -> NaturalVoice? { all.first { $0.id == id } }
}

/// Where packs live on the phone, and the one-time download + unpack.
final class VoicePackStore: NSObject, URLSessionDownloadDelegate {
    static let shared = VoicePackStore()

    /// Called on the main queue: (pack, fraction 0...1 or nil when unpacking).
    var onProgress: ((VoicePack, Double?) -> Void)?
    /// Called on the main queue when a pack finishes or fails.
    var onFinished: ((VoicePack, Error?) -> Void)?

    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    private var active: [Int: VoicePack] = [:]   // task id -> pack
    private var lastReport: [String: Double] = [:]
    private let lock = NSLock()

    let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("NaturalVoices", isDirectory: true)
    }()

    func folder(_ pack: VoicePack) -> URL { root.appendingPathComponent(pack.id, isDirectory: true) }

    func isInstalled(_ pack: VoicePack) -> Bool {
        FileManager.default.fileExists(atPath: folder(pack).appendingPathComponent(".ready").path)
    }

    func isDownloading(_ pack: VoicePack) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return active.values.contains { $0.id == pack.id }
    }

    /// Megabytes the downloaded voices take on the phone.
    func installedMB() -> Int {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var bytes = 0
        for case let url as URL in e {
            bytes += (try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
        }
        return bytes / 1_048_576
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: root)
    }

    func download(_ pack: VoicePack) {
        if isInstalled(pack) || isDownloading(pack) { return }
        let task = session.downloadTask(with: pack.url)
        lock.lock(); active[task.taskIdentifier] = pack; lock.unlock()
        task.resume()
        DispatchQueue.main.async { self.onProgress?(pack, 0) }
    }

    private func pack(for task: URLSessionTask) -> VoicePack? {
        lock.lock(); defer { lock.unlock() }
        return active[task.taskIdentifier]
    }

    private func finish(_ task: URLSessionTask, _ error: Error?) {
        lock.lock(); let pack = active.removeValue(forKey: task.taskIdentifier); lock.unlock()
        guard let pack else { return }
        DispatchQueue.main.async { self.onFinished?(pack, error) }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten done: Int64, totalBytesExpectedToWrite total: Int64) {
        guard let pack = pack(for: downloadTask) else { return }
        let expected = total > 0 ? Double(total) : Double(pack.downloadMB) * 1_048_576
        let f = min(1, Double(done) / expected)
        if f - (lastReport[pack.id] ?? -1) < 0.01 { return }
        lastReport[pack.id] = f
        DispatchQueue.main.async { self.onProgress?(pack, f) }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let pack = pack(for: downloadTask) else { return }
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            finish(downloadTask, NSError(domain: "RecallAloud", code: http.statusCode,
                                         userInfo: [NSLocalizedDescriptionKey: "download failed (HTTP \(http.statusCode))"]))
            return
        }
        // The temp file is deleted when this method returns, so unpack right here (we're on a background queue).
        DispatchQueue.main.async { self.onProgress?(pack, nil) }
        do {
            try install(pack, from: location)
            finish(downloadTask, nil)
        } catch {
            finish(downloadTask, error)
        }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(task, error) }
    }

    private func install(_ pack: VoicePack, from archive: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var rootValues = URLResourceValues()
        rootValues.isExcludedFromBackup = true   // re-downloadable, keep it out of iCloud backups
        var r = root
        try? r.setResourceValues(rootValues)

        let staging = root.appendingPathComponent(".staging-\(pack.id)", isDirectory: true)
        try? fm.removeItem(at: staging)
        defer { try? fm.removeItem(at: staging) }
        try VoicePackArchive.extract(tarBz2: archive, to: staging)

        // Archives hold one top-level folder named after the pack.
        var unpacked = staging.appendingPathComponent(pack.id, isDirectory: true)
        if !fm.fileExists(atPath: unpacked.path) { unpacked = staging }

        if pack.engine == .kokoro {
            // English only: drop the Chinese front end (about 17 MB).
            for junk in ["dict", "lexicon-zh.txt", "date-zh.fst", "number-zh.fst", "phone-zh.fst"] {
                try? fm.removeItem(at: unpacked.appendingPathComponent(junk))
            }
        }
        let dest = folder(pack)
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: unpacked, to: dest)
        fm.createFile(atPath: dest.appendingPathComponent(".ready").path, contents: Data())
    }
}
