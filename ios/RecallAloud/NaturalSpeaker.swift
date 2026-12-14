import Foundation
import AVFoundation
import SherpaOnnx

/// One loaded sherpa-onnx text-to-speech model (Kokoro or a Piper voice).
final class SherpaModel {
    let key: String
    let sampleRate: Int
    private let tts: OpaquePointer

    static func key(for voice: NaturalVoice) -> String {
        voice.engine == .kokoro ? "kokoro-\(voice.british ? "gb" : "us")" : voice.pack.id
    }

    init?(voice: NaturalVoice, folder: URL) {
        var owned: [UnsafeMutablePointer<CChar>] = []
        defer { owned.forEach { free($0) } }
        func c(_ s: String) -> UnsafePointer<CChar> {
            let p = strdup(s)!
            owned.append(p)
            return UnsafePointer(p)
        }
        func file(_ name: String) -> UnsafePointer<CChar> { c(folder.appendingPathComponent(name).path) }

        var cfg = SherpaOnnxOfflineTtsConfig()   // zeroed: every unset field means "not used"
        switch voice.engine {
        case .kokoro:
            cfg.model.kokoro.model = file("model.int8.onnx")
            cfg.model.kokoro.voices = file("voices.bin")
            cfg.model.kokoro.tokens = file("tokens.txt")
            cfg.model.kokoro.data_dir = file("espeak-ng-data")
            // The lexicon gives Kokoro's own pronunciations; words not in it fall back to espeak-ng.
            cfg.model.kokoro.lexicon = file(voice.british ? "lexicon-gb-en.txt" : "lexicon-us-en.txt")
            cfg.model.kokoro.lang = c(voice.british ? "en" : "en-us")
            cfg.model.kokoro.length_scale = 1
        case .piper:
            let onnx = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?
                .first { $0.hasSuffix(".onnx") } ?? "model.onnx"
            cfg.model.vits.model = file(onnx)
            cfg.model.vits.tokens = file("tokens.txt")
            cfg.model.vits.data_dir = file("espeak-ng-data")
            cfg.model.vits.noise_scale = 0.667
            cfg.model.vits.noise_scale_w = 0.8
            cfg.model.vits.length_scale = 1
        }
        cfg.model.num_threads = 2
        cfg.model.provider = c("cpu")
        cfg.max_num_sentences = 1      // hand back audio one sentence at a time, so playback starts early
        cfg.silence_scale = 0.2

        guard let tts = SherpaOnnxCreateOfflineTts(&cfg) else { return nil }
        self.tts = tts
        self.key = Self.key(for: voice)
        self.sampleRate = Int(SherpaOnnxOfflineTtsSampleRate(tts))
    }

    deinit { SherpaOnnxDestroyOfflineTts(tts) }

    private final class Sink {
        let fn: ([Float]) -> Bool
        var delivered = false
        init(_ fn: @escaping ([Float]) -> Bool) { self.fn = fn }
    }

    /// Makes speech for `text`, handing each sentence's samples to `chunk` as soon as it is ready.
    /// Return false from `chunk` to stop early. Returns false if the model failed.
    @discardableResult
    func generate(_ text: String, speaker: Int32, speed: Float, chunk: @escaping ([Float]) -> Bool) -> Bool {
        let sink = Sink(chunk)
        var gen = SherpaOnnxGenerationConfig()
        gen.sid = speaker
        gen.speed = speed
        gen.silence_scale = 0.2
        let arg = Unmanaged.passUnretained(sink).toOpaque()
        let audio = withExtendedLifetime(sink) {
            text.withCString { t in
                SherpaOnnxOfflineTtsGenerateWithConfig(tts, t, &gen, { samples, n, _, arg in
                    guard let samples, let arg, n > 0 else { return 1 }
                    let sink = Unmanaged<Sink>.fromOpaque(arg).takeUnretainedValue()
                    sink.delivered = true
                    return sink.fn(Array(UnsafeBufferPointer(start: samples, count: Int(n)))) ? 1 : 0
                }, arg)
            }
        }
        guard let audio else { return false }
        defer { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }
        // Some model paths only return the whole clip at the end.
        if !sink.delivered, audio.pointee.n > 0, let s = audio.pointee.samples {
            _ = chunk(Array(UnsafeBufferPointer(start: s, count: Int(audio.pointee.n))))
        }
        return true
    }
}

/// Speaks with Kokoro / Piper: makes audio on a background queue and streams it,
/// sentence by sentence, into an AVAudioPlayerNode. Lines the page says it will need
/// soon are made ahead of time and kept in a small cache.
final class NaturalSpeaker {
    private let store = VoicePackStore.shared
    private let work = DispatchQueue(label: "recallaloud.natural-voices", qos: .userInitiated)
    private let lock = NSLock()

    // work queue only
    private var model: SherpaModel?

    // guarded by lock
    private var cache: [String: (samples: [Float], rate: Int)] = [:]
    private var cacheOrder: [String] = []
    private var prefetchQueue: [(text: String, voice: NaturalVoice, speed: Float)] = []
    private var speakToken = 0
    private var speaksWaiting = 0

    // main thread only
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var playerRate: Double = 0
    private var pendingBuffers = 0
    private var generating = false
    private var currentDone: ((Bool) -> Void)?

    init() {
        engine.attach(player)
    }

    // MARK: Speaking (main thread)

    /// Speaks `text`. `done(true)` when it finished or was stopped,
    /// `done(false)` if the voice could not be used (the caller falls back to Apple's voice).
    func speak(_ text: String, voice: NaturalVoice, speed: Float, done: @escaping (Bool) -> Void) {
        stop()
        guard store.isInstalled(voice.pack) else { done(false); return }
        let token = bumpToken()
        currentDone = done
        let key = cacheKey(text, voice, speed)

        lock.lock(); let cached = cache[key]; lock.unlock()
        if let cached {
            generating = false
            schedule(cached.samples, rate: cached.rate, token: token)
            return
        }

        generating = true
        lock.lock(); speaksWaiting += 1; lock.unlock()
        work.async { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.speaksWaiting -= 1; self.lock.unlock()
            defer { self.work.async { [weak self] in self?.drainPrefetch() } }   // resume making lines ahead
            guard self.isCurrent(token) else { return }
            if let hit = self.cached(key) {   // a prefetch may have just made it
                DispatchQueue.main.async { self.generating = false; self.schedule(hit.samples, rate: hit.rate, token: token) }
                return
            }
            guard let model = self.loadModel(for: voice) else {
                DispatchQueue.main.async { if self.isCurrent(token) { self.finish(token, ok: false) } }
                return
            }
            var all: [Float] = []
            let ok = model.generate(text, speaker: voice.speaker, speed: speed) { samples in
                guard self.isCurrent(token) else { return false }
                all += samples
                DispatchQueue.main.async { self.schedule(samples, rate: model.sampleRate, token: token) }
                return true
            }
            if ok && self.isCurrent(token) { self.remember(key, all, model.sampleRate) }
            DispatchQueue.main.async {
                guard self.isCurrent(token) else { return }
                self.generating = false
                if !ok && self.pendingBuffers == 0 { self.finish(token, ok: false) }
                else if self.pendingBuffers == 0 { self.finish(token, ok: true) }
            }
        }
    }

    /// Stops speech right away; the current line counts as finished.
    func stop() {
        _ = bumpToken()
        if player.isPlaying || pendingBuffers > 0 { player.stop() }
        pendingBuffers = 0
        generating = false
        let d = currentDone
        currentDone = nil
        d?(true)
    }

    /// Makes these lines ahead of time so they play without a wait.
    func prefetch(_ texts: [String], voice: NaturalVoice, speed: Float) {
        guard store.isInstalled(voice.pack) else { return }
        lock.lock()
        for t in texts where !t.isEmpty && cache[cacheKey(t, voice, speed)] == nil {
            if !prefetchQueue.contains(where: { $0.text == t && $0.voice.id == voice.id && $0.speed == speed }) {
                prefetchQueue.append((t, voice, speed))
            }
        }
        if prefetchQueue.count > 12 { prefetchQueue.removeFirst(prefetchQueue.count - 12) }
        lock.unlock()
        work.async { [weak self] in self?.drainPrefetch() }
    }

    /// Loads the model for `voice` in the background (so the first line plays sooner).
    func warmUp(_ voice: NaturalVoice, then: @escaping (Bool) -> Void) {
        work.async { [weak self] in
            let ok = self?.loadModel(for: voice) != nil
            DispatchQueue.main.async { then(ok) }
        }
    }

    func clearCache() {
        lock.lock(); cache.removeAll(); cacheOrder.removeAll(); prefetchQueue.removeAll(); lock.unlock()
        work.async { [weak self] in self?.model = nil }
    }

    // MARK: Playback (main thread)

    private func schedule(_ samples: [Float], rate: Int, token: Int) {
        guard isCurrent(token), !samples.isEmpty,
              let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else {
            if isCurrent(token) && !generating && pendingBuffers == 0 { finish(token, ok: true) }
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        guard startEngine(rate: Double(rate), format: format) else { finish(token, ok: false); return }
        pendingBuffers += 1
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isCurrent(token) else { return }
                self.pendingBuffers -= 1
                if self.pendingBuffers == 0 && !self.generating { self.finish(token, ok: true) }
            }
        }
        if !player.isPlaying { player.play() }
    }

    private func startEngine(rate: Double, format: AVAudioFormat) -> Bool {
        if playerRate != rate {
            player.stop()
            engine.disconnectNodeOutput(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            playerRate = rate
        }
        if !engine.isRunning {
            engine.prepare()
            do { try engine.start() } catch { return false }
        }
        return true
    }

    private func finish(_ token: Int, ok: Bool) {
        guard isCurrent(token) else { return }
        _ = bumpToken()
        let d = currentDone
        currentDone = nil
        d?(ok)
    }

    // MARK: Background work

    private func loadModel(for voice: NaturalVoice) -> SherpaModel? {
        let key = SherpaModel.key(for: voice)
        if let model, model.key == key { return model }
        model = nil   // free the old one first: these models are large
        model = SherpaModel(voice: voice, folder: store.folder(voice.pack))
        return model
    }

    private func drainPrefetch() {
        lock.lock()
        if speaksWaiting > 0 || prefetchQueue.isEmpty { lock.unlock(); return }
        let job = prefetchQueue.removeFirst()
        lock.unlock()
        let key = cacheKey(job.text, job.voice, job.speed)
        if cached(key) != nil { work.async { [weak self] in self?.drainPrefetch() }; return }
        guard let model = loadModel(for: job.voice) else { return }
        var all: [Float] = []
        var interrupted = false
        let ok = model.generate(job.text, speaker: job.voice.speaker, speed: job.speed) { samples in
            self.lock.lock(); let waiting = self.speaksWaiting > 0; self.lock.unlock()
            if waiting { interrupted = true; return false }   // something needs speaking now: get out of its way
            all += samples
            return true
        }
        if interrupted {
            lock.lock(); prefetchQueue.insert(job, at: 0); lock.unlock()
        } else if ok {
            remember(key, all, model.sampleRate)
        }
        work.async { [weak self] in self?.drainPrefetch() }
    }

    // MARK: Helpers

    private func cacheKey(_ text: String, _ voice: NaturalVoice, _ speed: Float) -> String {
        "\(voice.id)|\(speed)|\(text)"
    }

    private func cached(_ key: String) -> (samples: [Float], rate: Int)? {
        lock.lock(); defer { lock.unlock() }
        return cache[key]
    }

    private func remember(_ key: String, _ samples: [Float], _ rate: Int) {
        guard !samples.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        if cache[key] == nil { cacheOrder.append(key) }
        cache[key] = (samples, rate)
        while cacheOrder.count > 40 { cache.removeValue(forKey: cacheOrder.removeFirst()) }
    }

    private func bumpToken() -> Int {
        lock.lock(); defer { lock.unlock() }
        speakToken += 1
        return speakToken
    }

    private func isCurrent(_ token: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return speakToken == token
    }
}
