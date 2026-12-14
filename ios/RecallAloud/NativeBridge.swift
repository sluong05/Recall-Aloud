import Foundation
import WebKit
import AVFoundation
import Speech
import MediaPlayer
import UIKit

/// Native side of the web app's `window.webkit.messageHandlers.ra` bridge.
/// Page -> native: speak, stopSpeak, voices, prepareVoice, prefetch, removeVoices, listen, stopListen, nowPlaying, drive.
/// Native -> page: window.__raNative.done(id) / voices(list) / voiceStatus(text) / voiceReady(id) /
/// partial(text) / final(text) / ended() / denied() / remote(action).
final class NativeBridge: NSObject, WKScriptMessageHandler, AVSpeechSynthesizerDelegate {
    weak var webView: WKWebView?

    private let synth = AVSpeechSynthesizer()
    private var utteranceIDs: [ObjectIdentifier: Int] = [:]

    /// Kokoro and Piper voices (sherpa-onnx, on-device). Apple's voice is the fallback.
    private let natural = NaturalSpeaker()
    private let packs = VoicePackStore.shared
    private var preparing: String?   // natural voice the user just picked, to preview once it's ready

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var listening = false
    private var lastText = ""

    private var silentPlayer: AVAudioPlayer?
    private var nowPlayingTitle = "Recall Aloud"
    private var deckName = ""

    override init() {
        super.init()
        synth.delegate = self
        configureAudioSession()
        setUpRemoteCommands()
        packs.onProgress = { [weak self] pack, f in
            guard let self else { return }
            if let f {
                self.status("Downloading \(pack.title) voice (one time): \(Int(f * 100))% of \(pack.downloadMB) MB…")
            } else {
                self.status("Setting up \(pack.title) voice…")
            }
        }
        packs.onFinished = { [weak self] pack, error in self?.packFinished(pack, error) }
    }

    // MARK: Messages from the page

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "speak":
            speak(body["text"] as? String ?? "", id: body["id"] as? Int ?? 0, rate: body["rate"] as? Double ?? 1,
                  voice: body["voice"] as? String ?? "")
        case "voices":
            sendVoices()
        case "stopSpeak":
            synth.stopSpeaking(at: .immediate)
            natural.stop()
        case "prepareVoice":
            prepareVoice(body["voice"] as? String ?? "")
        case "prefetch":
            if let v = NaturalVoices.voice(body["voice"] as? String ?? "") {
                natural.prefetch(body["texts"] as? [String] ?? [], voice: v, speed: Float(body["rate"] as? Double ?? 1))
            }
        case "removeVoices":
            natural.stop()
            natural.clearCache()
            packs.removeAll()
            status("Downloaded voices removed.")
            sendVoices()
        case "listen":
            startListening()
        case "stopListen":
            stopListening()
        case "nowPlaying":
            nowPlayingTitle = body["title"] as? String ?? nowPlayingTitle
            deckName = body["deck"] as? String ?? deckName
            updateNowPlaying()
        case "drive":
            setDriving(body["on"] as? Bool ?? false)
        default:
            break
        }
    }

    // MARK: Text to speech

    private func speak(_ text: String, id: Int, rate: Double, voice: String) {
        activateSession()
        if let nv = NaturalVoices.voice(voice) {
            synth.stopSpeaking(at: .immediate)
            natural.speak(text, voice: nv, speed: Float(rate)) { [weak self] ok in
                guard let self else { return }
                if ok { self.js("window.__raNative.done(\(id))"); return }
                // Not downloaded yet (or failed to load): fetch it, and use Apple's voice meanwhile.
                if !self.packs.isInstalled(nv.pack) {
                    self.packs.download(nv.pack)
                    self.status("\(nv.pack.title) voice is downloading. Using the iPhone voice until it's ready.")
                } else {
                    self.status("\(nv.name) couldn't start, so the iPhone voice is reading for now.")
                }
                self.speakApple(text, id: id, rate: rate, voice: "")
            }
            return
        }
        natural.stop()
        speakApple(text, id: id, rate: rate, voice: voice)
    }

    private func speakApple(_ text: String, id: Int, rate: Double, voice: String) {
        let u = AVSpeechUtterance(string: text)
        u.voice = (voice.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: voice)) ?? AVSpeechSynthesisVoice(language: "en-US")
        let base = Double(AVSpeechUtteranceDefaultSpeechRate)
        u.rate = Float(min(max(base * rate, Double(AVSpeechUtteranceMinimumSpeechRate)), Double(AVSpeechUtteranceMaximumSpeechRate)))
        utteranceIDs[ObjectIdentifier(u)] = id
        synth.speak(u)
    }

    /// Natural voices come first, each with its group and whether it's downloaded yet.
    private func sendVoices() {
        let naturalList: [[String: Any]] = NaturalVoices.all.map { v in
            let ready = packs.isInstalled(v.pack)
            return ["id": v.id, "name": "\(v.name) · \(v.detail)" + (ready ? "" : " (\(v.pack.downloadMB) MB download)"),
                    "group": v.engine == .kokoro ? "Kokoro: natural, free, on this phone" : "Piper: natural, free, on this phone",
                    "ready": ready]
        }
        let apple: [[String: Any]] = Self.bestAppleVoices(4)
            .map { v in
                ["id": v.identifier, "name": "\(v.name) (\(v.language))",
                 "q": v.quality == .default ? "default" : "enhanced", "group": "Apple voices"]
            }
        let list = naturalList + apple
        let mb = packs.installedMB()
        js("window.__raNative.voiceStorage&&window.__raNative.voiceStorage(\(mb))")
        guard let data = try? JSONSerialization.data(withJSONObject: list),
              let json = String(data: data, encoding: .utf8) else { return }
        js("window.__raNative.voices(\(json))")
    }

    /// Only a few Apple voices are offered, since Kokoro and Piper sound more human:
    /// the best-quality English ones (Premium, then Enhanced), US first, one per voice name,
    /// with novelty voices (Bad News, Bubbles…) and Personal Voice left out.
    /// Apple's default voice is still used whenever a Kokoro or Piper voice isn't ready.
    private static func bestAppleVoices(_ count: Int) -> [AVSpeechSynthesisVoice] {
        let english = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix("en")
                && !$0.voiceTraits.contains(.isNoveltyVoice)
                && !$0.voiceTraits.contains(.isPersonalVoice)
                // Old robotic families iOS doesn't flag as novelty: Fred, Kathy, Ralph… and Eddy, Flo, Grandma…
                && !$0.identifier.hasPrefix("com.apple.speech.synthesis.voice.")
                && !$0.identifier.hasPrefix("com.apple.eloquence.")
        }
        let ranked = english.sorted {
            let a = ($0.quality.rawValue, $0.language == "en-US" ? 1 : 0)
            let b = ($1.quality.rawValue, $1.language == "en-US" ? 1 : 0)
            return a != b ? a > b : $0.name < $1.name
        }
        var seen = Set<String>()
        return Array(ranked.filter { seen.insert($0.name).inserted }.prefix(count))
    }

    /// The user picked a natural voice: download it if needed, load it, then let the page play a preview.
    private func prepareVoice(_ id: String) {
        guard let v = NaturalVoices.voice(id) else { preparing = nil; return }
        preparing = id
        if packs.isInstalled(v.pack) {
            natural.warmUp(v) { [weak self] ok in self?.voiceLoaded(v, ok) }
        } else {
            packs.download(v.pack)
        }
    }

    private func packFinished(_ pack: VoicePack, _ error: Error?) {
        if let error {
            status("Couldn't download the \(pack.title) voice (\(error.localizedDescription)). Using the iPhone voice.")
            return
        }
        sendVoices()
        if let id = preparing, let v = NaturalVoices.voice(id), v.pack.id == pack.id {
            natural.warmUp(v) { [weak self] ok in self?.voiceLoaded(v, ok) }
        } else {
            status("\(pack.title) voice is ready. It runs on this phone, free and offline.")
        }
    }

    private func voiceLoaded(_ v: NaturalVoice, _ ok: Bool) {
        guard preparing == v.id else { return }
        preparing = nil
        if ok {
            status("\(v.pack.title) voice is ready. It runs on this phone, free and offline.")
            js("window.__raNative.voiceReady(\(quote(v.id)))")
        } else {
            status("\(v.name) couldn't load on this phone. Using the iPhone voice.")
        }
    }

    private func status(_ text: String) {
        js("window.__raNative.voiceStatus&&window.__raNative.voiceStatus(\(quote(text)))")
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { finished(u) }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { finished(u) }

    private func finished(_ u: AVSpeechUtterance) {
        guard let id = utteranceIDs.removeValue(forKey: ObjectIdentifier(u)) else { return }
        js("window.__raNative.done(\(id))")
    }

    // MARK: Speech to text

    private func startListening() {
        if listening { stopListening() }
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else { self.js("window.__raNative.denied()"); return }
            AVAudioApplication.requestRecordPermission { granted in
                DispatchQueue.main.async {
                    guard granted else { self.js("window.__raNative.denied()"); return }
                    self.beginRecognition()
                }
            }
        }
    }

    private func beginRecognition() {
        guard let recognizer, recognizer.isAvailable else { js("window.__raNative.ended()"); return }
        synth.stopSpeaking(at: .immediate)
        natural.stop()
        activateSession()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.contextualStrings = ["skip", "repeat", "I don't know", "new card"]
        request = req
        lastText = ""

        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak req] buffer, _ in
            req?.append(buffer)
        }
        do {
            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            input.removeTap(onBus: 0)
            js("window.__raNative.ended()")
            return
        }
        listening = true

        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            DispatchQueue.main.async {
                if let result {
                    let text = result.bestTranscription.formattedString
                    self.lastText = text
                    if result.isFinal {
                        self.js("window.__raNative.final(\(self.quote(text)))")
                        self.finishRecognition()
                    } else {
                        self.js("window.__raNative.partial(\(self.quote(text)))")
                    }
                } else if error != nil {
                    if !self.lastText.isEmpty { self.js("window.__raNative.final(\(self.quote(self.lastText)))") }
                    self.finishRecognition()
                }
            }
        }
    }

    private func stopListening() {
        guard listening else { js("window.__raNative.ended()"); return }
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        // If no final result arrives quickly, finish with what we heard.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.listening else { return }
            if !self.lastText.isEmpty { self.js("window.__raNative.final(\(self.quote(self.lastText)))") }
            self.task?.cancel()
            self.finishRecognition()
        }
    }

    private func finishRecognition() {
        guard listening else { return }
        listening = false
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        request = nil
        task = nil
        js("window.__raNative.ended()")
    }

    // MARK: Audio session, driving mode, headphone and car buttons

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default,
                                 options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP, .duckOthers])
    }

    private func activateSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// Driving mode keeps a silent loop playing so iOS keeps the app alive with the screen
    /// locked and routes earbud / steering-wheel buttons to it.
    private func setDriving(_ on: Bool) {
        UIApplication.shared.isIdleTimerDisabled = on
        if on {
            activateSession()
            if silentPlayer == nil, let player = try? AVAudioPlayer(data: Self.silentWAV()) {
                player.numberOfLoops = -1
                player.volume = 0
                silentPlayer = player
            }
            silentPlayer?.play()
            updateNowPlaying()
        } else {
            silentPlayer?.stop()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        let send: (String) -> MPRemoteCommandHandlerStatus = { [weak self] action in
            self?.js("window.__raNative.remote('\(action)')")
            return .success
        }
        center.playCommand.addTarget { _ in send("play") }
        center.pauseCommand.addTarget { _ in send("play") }
        center.togglePlayPauseCommand.addTarget { _ in send("play") }
        center.nextTrackCommand.addTarget { _ in send("next") }
        center.previousTrackCommand.addTarget { _ in send("prev") }
    }

    private func updateNowPlaying() {
        guard silentPlayer?.isPlaying == true else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: nowPlayingTitle,
            MPMediaItemPropertyArtist: "Recall Aloud",
            MPMediaItemPropertyAlbumTitle: deckName,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0
        ]
    }

    private static func silentWAV(seconds: Int = 2, sampleRate: Int = 8000) -> Data {
        let samples = seconds * sampleRate
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + samples * 2))
        d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(samples * 2))
        d.append(Data(count: samples * 2))
        return d
    }

    // MARK: Helpers

    private func quote(_ s: String) -> String {
        guard let data = try? JSONEncoder().encode(s), let str = String(data: data, encoding: .utf8) else { return "\"\"" }
        return str
    }

    private func js(_ code: String) {
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript(code, completionHandler: nil)
        }
    }
}
