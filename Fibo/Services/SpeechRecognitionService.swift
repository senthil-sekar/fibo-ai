//
//  SpeechRecognitionService.swift
//  Fibo
//
//  Speech-to-text service using AVFoundation
//

import AVFoundation
import Foundation
import Speech

@MainActor
class SpeechRecognitionService: ObservableObject {
    static let shared = SpeechRecognitionService()

    @Published var isRecording = false
    @Published var recognizedText = ""
    @Published var authorizationStatus: SFSpeechRecognizerAuthorizationStatus = .notDetermined
    @Published var errorMessage: String?

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private var tapInstalled = false

    private init() {
        checkAuthorization()
    }

    // MARK: - Authorization
    func checkAuthorization() {
        authorizationStatus = SFSpeechRecognizer.authorizationStatus()
    }

    func requestAuthorization() async -> Bool {
        let speechAllowed: Bool = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                Task { @MainActor in
                    self.authorizationStatus = status
                    continuation.resume(returning: status == .authorized)
                }
            }
        }
        guard speechAllowed else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    // MARK: - Recording
    func startRecording() throws {
        guard !isRecording else { return }
        guard authorizationStatus == .authorized else { throw SpeechError.notAuthorized }
        guard speechRecognizer?.supportsOnDeviceRecognition == true else {
            throw SpeechError.onDeviceUnavailable
        }
        guard speechRecognizer?.isAvailable == true else { throw SpeechError.recognizerUnavailable }
        // Cancel any ongoing recognition task
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil

        // Configure audio session
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

        // Create recognition request
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else {
            throw SpeechError.requestCreationFailed
        }

        recognitionRequest.shouldReportPartialResults = true

        // Voice audio never leaves the device, in either AI mode — Fibo's
        // privacy guarantee covers dictation unconditionally, not just On-Device
        // mode. (BYOK only ever sends the text query, never audio.) If the
        // device/locale can't do on-device recognition (older hardware,
        // unsupported language), refuse rather than silently upload audio.
        guard speechRecognizer?.supportsOnDeviceRecognition == true else {
            throw SpeechError.onDeviceUnavailable
        }
        recognitionRequest.requiresOnDeviceRecognition = true

        // Configure audio engine
        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
            recognitionRequest.append(buffer)
        }

        tapInstalled = true
        audioEngine.prepare()
        do { try audioEngine.start() } catch {
            stopRecording()
            throw error
        }

        // Start recognition task
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) {
            [weak self] result, error in
            guard let self = self else { return }

            Task { @MainActor in
                if let result = result {
                    self.recognizedText = result.bestTranscription.formattedString
                }

                if error != nil || result?.isFinal == true {
                    self.stopRecording()

                    if let error = error {
                        self.errorMessage = error.localizedDescription
                    }
                }
            }
        }

        isRecording = true
        recognizedText = ""
        errorMessage = nil
    }

    func stopRecording() {
        audioEngine.stop()
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Error
    enum SpeechError: LocalizedError {
        case requestCreationFailed
        case notAuthorized
        case recognizerUnavailable
        case onDeviceUnavailable

        var errorDescription: String? {
            switch self {
            case .requestCreationFailed:
                return "Failed to create speech recognition request"
            case .notAuthorized:
                return "Speech recognition not authorized"
            case .recognizerUnavailable:
                return "Speech recognizer unavailable"
            case .onDeviceUnavailable:
                return
                    "This device or language can't transcribe on-device, and Fibo never sends your voice to Apple's servers. Type your entry instead."
            }
        }
    }
}
