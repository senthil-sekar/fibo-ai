import AVFoundation
import Foundation
import Speech

/// The audio thread only touches this locked request pointer, never main-actor state.
private final class DictationAudioSink: @unchecked Sendable {
  private let lock = NSLock()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  func replace(with request: SFSpeechAudioBufferRecognitionRequest?) {
    lock.lock()
    defer { lock.unlock() }
    self.request = request
  }
  func append(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    defer { lock.unlock() }
    request?.append(buffer)
  }
}

@MainActor
final class SpeechRecognitionService: ObservableObject {
  static let shared = SpeechRecognitionService()
  @Published var isRecording = false
  @Published var recognizedText = ""
  @Published var authorizationStatus: SFSpeechRecognizerAuthorizationStatus = .notDetermined
  @Published var errorMessage: String?

  private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
  private let audioEngine = AVAudioEngine()
  private let sink = DictationAudioSink()
  private var tapInstalled = false
  private var audioSessionActive = false
  private var sessionID: UUID?
  private var currentSegmentID: UUID?
  private var requests: [UUID: SFSpeechAudioBufferRecognitionRequest] = [:]
  private var tasks: [UUID: SFSpeechRecognitionTask] = [:]
  private var rotationTask: Task<Void, Never>?
  private var transcript = SpeechTranscript()

  private init() { checkAuthorization() }
  func checkAuthorization() { authorizationStatus = SFSpeechRecognizer.authorizationStatus() }
  func requestAuthorization() async -> Bool {
    checkAuthorization()
    if authorizationStatus != .authorized {
      let allowed: Bool = await withCheckedContinuation { continuation in
        SFSpeechRecognizer.requestAuthorization { status in
          Task { @MainActor in
            self.authorizationStatus = status
            continuation.resume(returning: status == .authorized)
          }
        }
      }
      guard allowed else { return false }
    }
    return await AVAudioApplication.requestRecordPermission()
  }

  func startRecording() throws {
    guard !isRecording else { return }
    guard authorizationStatus == .authorized else { throw SpeechError.notAuthorized }
    guard AVAudioApplication.shared.recordPermission == .granted else {
      throw SpeechError.microphoneNotAuthorized
    }
    guard speechRecognizer?.supportsOnDeviceRecognition == true else {
      throw SpeechError.onDeviceUnavailable
    }
    guard speechRecognizer?.isAvailable == true else { throw SpeechError.recognizerUnavailable }
    stopRecording(finalize: false)
    transcript = SpeechTranscript()
    recognizedText = ""
    errorMessage = nil
    let captureID = UUID()
    sessionID = captureID
    do {
      let audio = AVAudioSession.sharedInstance()
      try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
      try audio.setActive(true, options: .notifyOthersOnDeactivation)
      audioSessionActive = true
      let input = audioEngine.inputNode
      let format = input.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechError.noAudioInput }
      isRecording = true
      try beginSegment(captureID: captureID)
      let sink = self.sink
      input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
        sink.append(buffer)
      }
      tapInstalled = true
      audioEngine.prepare()
      try audioEngine.start()
    } catch {
      stopRecording(finalize: false)
      throw error
    }
  }

  private func beginSegment(captureID: UUID) throws {
    guard sessionID == captureID, isRecording else { return }
    guard let recognizer = speechRecognizer, recognizer.isAvailable else {
      throw SpeechError.recognizerUnavailable
    }
    let oldID = currentSegmentID
    let id = UUID()
    let request = Self.makeRecognitionRequest()
    requests[id] = request
    transcript.beginSegment(id)
    currentSegmentID = id
    tasks[id] = recognizer.recognitionTask(with: request) { [weak self] result, error in
      Task { @MainActor [weak self] in
        guard let self, self.sessionID == captureID, self.requests[id] != nil else { return }
        if let result {
          self.transcript.update(
            id, text: result.bestTranscription.formattedString,
                        firstTimestamp: result.bestTranscription.segments.first?.timestamp,
                        lastTimestamp: result.bestTranscription.segments.last.map { $0.timestamp + $0.duration })
          self.recognizedText = self.transcript.text
        }
        guard error != nil || result?.isFinal == true else { return }
        self.tasks[id] = nil
        self.requests[id] = nil
        if self.isRecording, self.currentSegmentID == id {
          if let error {
            self.stopRecording(finalize: false)
            self.errorMessage = error.localizedDescription + " Your dictated text was kept."
          } else {
            do { try self.beginSegment(captureID: captureID) } catch {
              self.stopRecording(finalize: false)
              self.errorMessage = error.localizedDescription + " Your dictated text was kept."
            }
          }
        } else if !self.isRecording && self.requests.isEmpty {
          self.sessionID = nil
        }
      }
    }
    // Switch without stopping the audio engine. A finishing segment can still
    // deliver its final words into its own slot, before the newer segment.
    sink.replace(with: request)
    if let oldID {
      requests[oldID]?.endAudio()
      tasks[oldID]?.finish()
    }
    // Bound abandoned recognizer jobs; the best text from them stays in transcript.
    for previous in transcript.segmentIDs.dropLast(2) {
      tasks.removeValue(forKey: previous)?.cancel()
      requests[previous] = nil
    }
    rotationTask?.cancel()
    rotationTask = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(40)) } catch { return }
      guard let self, self.sessionID == captureID, self.isRecording else { return }
      do { try self.beginSegment(captureID: captureID) } catch {
        self.stopRecording(finalize: false)
        self.errorMessage = error.localizedDescription + " Your dictated text was kept."
      }
    }
  }

  static func makeRecognitionRequest() -> SFSpeechAudioBufferRecognitionRequest {
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = true
    return request
  }

  func stopRecording(finalize: Bool = true) {
    rotationTask?.cancel()
    rotationTask = nil
    isRecording = false
    currentSegmentID = nil
    sink.replace(with: nil)
    audioEngine.stop()
    if tapInstalled {
      audioEngine.inputNode.removeTap(onBus: 0)
      tapInstalled = false
    }
    if finalize {
      for request in requests.values { request.endAudio() }
      for task in tasks.values { task.finish() }
      if requests.isEmpty { sessionID = nil }
    } else {
      sessionID = nil
      for task in tasks.values { task.cancel() }
      requests.removeAll()
      tasks.removeAll()
    }
    if audioSessionActive {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      audioSessionActive = false
    }
  }

  enum SpeechError: LocalizedError {
    case requestCreationFailed, notAuthorized, recognizerUnavailable, onDeviceUnavailable,
      microphoneNotAuthorized, noAudioInput
    var errorDescription: String? {
      switch self {
      case .requestCreationFailed: return "Failed to create speech recognition request."
      case .notAuthorized: return "Speech recognition is not authorized."
      case .recognizerUnavailable:
        return "Speech recognition is temporarily unavailable. Your text was kept."
      case .microphoneNotAuthorized:
        return "Microphone access is not allowed. Enable it in Settings to dictate."
      case .noAudioInput:
        return "No microphone input is available. Connect or select a microphone, then try again."
      case .onDeviceUnavailable:
        return
          "This device or language can't transcribe on-device. Fibo keeps your voice local; type your entry instead."
      }
    }
  }
}
