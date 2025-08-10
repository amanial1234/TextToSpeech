//
//  ViewModel.swift
//  Speech-to-Text App
//
//  Created by Alireza on 9/24/21.
//

import UIKit
import Speech
import AVFoundation

class ViewModel: NSObject {
    
    // MARK: - UI Elements
    weak var textView: UITextView?
    weak var recordButton: BrandButton?
    weak var playButton: BrandButton?
    weak var errorLabel: UILabel?
    
    // MARK: - Speech Recognition
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))!
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    
    // MARK: - Audio Recording and Playback
    private var audioRecorder: AVAudioRecorder?
    private var audioPlayer: AVAudioPlayer?
    private let audioSession = AVAudioSession.sharedInstance()
    
    // MARK: - State Management
    private var isRecording = false {
        didSet {
            updateUI()
        }
    }
    
    private var isPlaying = false {
        didSet {
            updateUI()
        }
    }
    
    // MARK: - Word Highlighting
    private var wordTimestamps: [WordTimestamp] = []
    private var playbackTimer: Timer?
    private var currentPlaybackTime: TimeInterval = 0
    
    var documentsDirectory: URL {
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    
    var audioFileURL: URL {
        return documentsDirectory.appendingPathComponent("recording.m4a")
    }
    
    override init() {
        super.init()
        speechRecognizer.delegate = self
    }
    
    // MARK: - UI Updates
    private func updateUI() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            
            // Update record button
            self.recordButton?.setTitle(self.isRecording ? "Stop Recording" : "Record", for: [])
            self.recordButton?.originalBackgroundColor = self.isRecording ? BrandColor.highlightColor.color : BrandColor.primaryColor.color
            
            // Update play button
            self.playButton?.setTitle(self.isPlaying ? "Stop" : "Play", for: [])
            self.playButton?.originalBackgroundColor = self.isPlaying ? BrandColor.highlightColor.color : BrandColor.lightPrimaryColor.color
        }
    }
    
    func updateTranscribedText(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.textView?.text = text
            self?.textView?.textColor = BrandColor.textColor.color
        }
    }
    
    func updateErrorMessage(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.errorLabel?.text = message
        }
    }
    
    // MARK: - Public Methods
    func startStopRecord() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }
    
    func playSound() {
        if isPlaying {
            stopPlayback()
        } else {
            startPlayback()
        }
    }
    
    func requestAuthorization() {
        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            DispatchQueue.main.async {
                switch authStatus {
                case .authorized:
                    self?.recordButton?.isEnabled = true
                    self?.updateErrorMessage("")
                case .denied:
                    self?.recordButton?.isEnabled = false
                    self?.updateErrorMessage("User denied access to speech recognition")
                case .restricted:
                    self?.recordButton?.isEnabled = false
                    self?.updateErrorMessage("Speech recognition restricted on this device")
                case .notDetermined:
                    self?.recordButton?.isEnabled = false
                    self?.updateErrorMessage("Speech recognition not yet authorized")
                default:
                    self?.updateErrorMessage("Unknown error!")
                    self?.recordButton?.isEnabled = false
                }
            }
        }
    }
    
    // MARK: - Recording Methods
    private func startRecording() {
        do {
            // Configure audio session for recording
            try audioSession.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .defaultToSpeaker])
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
            
            // Start audio recording for playback
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44100.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            
            audioRecorder = try AVAudioRecorder(url: audioFileURL, settings: settings)
            audioRecorder?.delegate = self
            audioRecorder?.record()
            
            // Start speech recognition
            startSpeechRecognition()
            
            isRecording = true
            updateTranscribedText("I'm listening...")
            wordTimestamps = []
            
        } catch {
            updateErrorMessage("Failed to start recording: \(error.localizedDescription)")
        }
    }
    
    private func stopRecording() {
        // Stop speech recognition
        stopSpeechRecognition()
        
        // Stop audio recording
        audioRecorder?.stop()
        
        isRecording = false
        
        if textView?.text == "I'm listening..." {
            updateTranscribedText("")
        }
    }
    
    // MARK: - Speech Recognition
    private func startSpeechRecognition() {
        do {
            cancelPreviousTask()
            
            let inputNode = audioEngine.inputNode
            
            // Create and configure the speech recognition request
            recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
            guard let recognitionRequest = recognitionRequest else {
                updateErrorMessage("Unable to create speech recognition request")
                return
            }
            recognitionRequest.shouldReportPartialResults = true
            
            // Keep speech recognition data on device
            if #available(iOS 13, *) {
                recognitionRequest.requiresOnDeviceRecognition = false
            }
            
            createRecognitionTask(recognitionRequest, inputNode)
            configureMicrophone(inputNode)
            
            audioEngine.prepare()
            try audioEngine.start()
            
        } catch {
            updateErrorMessage("Failed to start speech recognition: \(error.localizedDescription)")
        }
    }
    
    private func stopSpeechRecognition() {
        audioEngine.stop()
        recognitionRequest?.endAudio()
    }
    
    private func createRecognitionTask(_ recognitionRequest: SFSpeechAudioBufferRecognitionRequest, _ inputNode: AVAudioInputNode) {
        recognitionTask = speechRecognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            var isFinal = false
            
            if let result = result {
                self?.processSpeechRecognitionResult(result, &isFinal)
            }
            
            if error != nil || isFinal {
                self?.stopSpeechRecognition()
            }
        }
    }
    
    private func processSpeechRecognitionResult(_ result: SFSpeechRecognitionResult, _ isFinal: inout Bool) {
        let transcription = result.bestTranscription
        let transcribedText = transcription.formattedString
        
        // Extract word timestamps for highlighting
        var timestamps: [WordTimestamp] = []
        for segment in transcription.segments {
            let word = segment.substring
            let startTime = segment.timestamp
            let duration = segment.duration
            timestamps.append(WordTimestamp(word: word, startTime: startTime, endTime: startTime + duration))
        }
        
        DispatchQueue.main.async { [weak self] in
            self?.updateTranscribedText(transcribedText)
            self?.wordTimestamps = timestamps
        }
        
        isFinal = result.isFinal
    }
    
    private func configureMicrophone(_ inputNode: AVAudioInputNode) {
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }
    }
    
    private func cancelPreviousTask() {
        recognitionTask?.cancel()
        recognitionTask = nil
    }
    
    // MARK: - Playback Methods
    private func startPlayback() {
        guard FileManager.default.fileExists(atPath: audioFileURL.path) else {
            updateErrorMessage("No recording available to play")
            return
        }
        
        do {
            audioPlayer = try AVAudioPlayer(contentsOf: audioFileURL)
            audioPlayer?.delegate = self
            audioPlayer?.play()
            
            isPlaying = true
            currentPlaybackTime = 0
            startPlaybackTimer()
            
        } catch {
            updateErrorMessage("Failed to play recording: \(error.localizedDescription)")
        }
    }
    
    private func stopPlayback() {
        audioPlayer?.stop()
        isPlaying = false
        stopPlaybackTimer()
        clearHighlighting()
    }
    
    private func startPlaybackTimer() {
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, let player = self.audioPlayer else { return }
            
            self.currentPlaybackTime = player.currentTime
            self.highlightWordsAtTime(self.currentPlaybackTime)
        }
    }
    
    private func stopPlaybackTimer() {
        playbackTimer?.invalidate()
        playbackTimer = nil
    }
    
    private func highlightWordsAtTime(_ time: TimeInterval) {
        let currentWords = wordTimestamps.filter { timestamp in
            time >= timestamp.startTime && time <= timestamp.endTime
        }
        
        if let currentWord = currentWords.first {
            highlightWord(currentWord.word)
        } else {
            clearHighlighting()
        }
    }
    
    private func highlightWord(_ word: String) {
        guard let text = textView?.text, !text.isEmpty else { return }
        
        let attributedString = NSMutableAttributedString(string: text)
        let range = (text as NSString).range(of: word, options: .caseInsensitive)
        
        if range.location != NSNotFound {
            attributedString.addAttribute(.backgroundColor, value: BrandColor.highlightColor.color, range: range)
            textView?.attributedText = attributedString
        }
    }
    
    private func clearHighlighting() {
        guard let text = textView?.text, !text.isEmpty else { return }
        textView?.attributedText = NSAttributedString(string: text)
    }
}

// MARK: - SFSpeechRecognizerDelegate
extension ViewModel: SFSpeechRecognizerDelegate {
    public func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.recordButton?.isEnabled = available
            if !available {
                self?.updateErrorMessage("Recognition Not Available")
            }
        }
    }
}

// MARK: - AVAudioRecorderDelegate
extension ViewModel: AVAudioRecorderDelegate {
    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        if !flag {
            updateErrorMessage("Recording failed")
        }
    }
}

// MARK: - AVAudioPlayerDelegate
extension ViewModel: AVAudioPlayerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.isPlaying = false
            self?.stopPlaybackTimer()
            self?.clearHighlighting()
        }
    }
}

// MARK: - WordTimestamp Model
struct WordTimestamp {
    let word: String
    let startTime: TimeInterval
    let endTime: TimeInterval
}
