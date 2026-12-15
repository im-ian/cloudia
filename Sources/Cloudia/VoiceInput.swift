import AVFoundation
import Foundation
import Speech

@MainActor
final class VoiceInput {
    var onText: (String) -> Void = { _ in }
    var onDenied: () -> Void = {}

    private let buffers = BufferBox()
    private let texts = TextBox()
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var cap: Task<Void, Never>?
    private var session = 0
    private var listenID = 0
    private var tapped = false
    private var base = ""
    private var spoken = ""

    func begin(currentDraft: String) {
        guard Permissions.voiceAvailability().enabled else { return }
        finishAudio()
        session += 1
        listenID += 1
        let token = session
        let listen = listenID
        base = currentDraft
        spoken = ""
        SFSpeechRecognizer.requestAuthorization { @Sendable status in
            Task { @MainActor in
                guard self.session == token else { return }
                guard status == .authorized else {
                    self.onDenied()
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { @Sendable granted in
                    Task { @MainActor in
                        guard self.session == token else { return }
                        guard granted else {
                            self.onDenied()
                            return
                        }
                        self.start(token: token, listen: listen)
                    }
                }
            }
        }
    }

    func end() {
        session += 1
        finishAudio()
        publish()
    }

    private func start(token: Int, listen: Int) {
        guard session == token else { return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ko-KR")),
              recognizer.supportsOnDeviceRecognition else {
            onDenied()
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onDenied()
            return
        }
        buffers.request = request
        let buffers = self.buffers
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
            buffers.append(buffer)
        }
        tapped = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            tapped = false
            buffers.request = nil
            onDenied()
            return
        }
        self.engine = engine
        self.request = request
        texts.handler = { [weak self] text in
            guard let self, self.listenID == listen, !text.isEmpty else { return }
            self.spoken = text
            self.publish()
        }
        let texts = self.texts
        recognition?.cancel()
        recognition = recognizer.recognitionTask(with: request) { @Sendable result, _ in
            let text = result?.bestTranscription.formattedString ?? ""
            if !text.isEmpty {
                texts.emit(text)
            }
        }
        cap?.cancel()
        cap = Task { @MainActor in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled, self.session == token else { return }
            self.end()
        }
    }

    private func finishAudio() {
        cap?.cancel()
        cap = nil
        if tapped {
            engine?.inputNode.removeTap(onBus: 0)
            tapped = false
        }
        engine?.stop()
        engine = nil
        request?.endAudio()
        request = nil
        buffers.request = nil
        recognition?.finish()
    }

    private func publish() {
        let text = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined: String
        if text.isEmpty {
            combined = base
        } else if base.isEmpty {
            combined = text
        } else if base.hasSuffix(" ") || base.hasSuffix("\n") {
            combined = base + text
        } else {
            combined = base + " " + text
        }
        onText(String(combined.prefix(4000)))
    }
}

private final class BufferBox: @unchecked Sendable {
    var request: SFSpeechAudioBufferRecognitionRequest?
    func append(_ buffer: AVAudioPCMBuffer) {
        request?.append(buffer)
    }
}

private final class TextBox: @unchecked Sendable {
    var handler: (@MainActor (String) -> Void)?
    func emit(_ text: String) {
        let handler = handler
        Task { @MainActor in
            handler?(text)
        }
    }
}
