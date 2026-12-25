@preconcurrency import AVFoundation
import Foundation
#if compiler(>=6.2)
import Speech
#endif

/// Turns speech into text on this Mac. The sound is never sent anywhere.
public enum Transcriber {
    public enum Step: Equatable, Sendable {
        /// macOS is fetching the language from Apple, once for each language.
        case language(Double)
        /// 0...1
        case listening(Double)
    }

    /// The speech recognition used here came with macOS 26. Before that, captions are written by hand.
    public static var isAvailable: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return SpeechTranscriber.isAvailable }
        #endif
        return false
    }

    /// Whether the language is already on this Mac.
    public static func isInstalled(_ language: String) async -> Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *), let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) {
            return await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
        }
        #endif
        return false
    }

    /// - Parameter language: such as `pt-PT`.
    public static func captions(from url: URL, language: String, duration: Double, step: @escaping @Sendable (Step) -> Void) async throws -> [Caption] {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let words = try await words(from: url, language: language, duration: duration, step: step)
            return Captions.fit(Captions.group(words, duration: duration), to: await Waveform.load(url)?.speech ?? [])
        }
        #endif
        throw RecordError.speechUnavailable
    }

    #if compiler(>=6.2)
    @available(macOS 26, *)
    private static func words(from url: URL, language: String, duration: Double, step: @escaping @Sendable (Step) -> Void) async throws -> [TimedText] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else { throw RecordError.speechUnavailable }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            step(.language(0))
            let watch = request.progress.observe(\.fractionCompleted) { progress, _ in step(.language(progress.fractionCompleted)) }
            defer { watch.invalidate() }
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()
        step(.listening(0))

        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let results = Task {
            var words: [TimedText] = []
            for try await result in transcriber.results {
                for run in result.text.runs {
                    guard let range = run.audioTimeRange else { continue }
                    words.append(TimedText(String(result.text[run.range].characters), start: range.start.seconds, end: range.end.seconds))
                }
                step(.listening(clamp(result.range.end.seconds / max(duration, 0.1), 0, 1)))
            }
            return words
        }
        return try await withTaskCancellationHandler {
            do {
                if let last = try await analyzer.analyzeSequence(from: file) {
                    try await analyzer.finalizeAndFinish(through: last)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                let words = try await results.value
                try Task.checkCancellation()
                return words
            } catch {
                results.cancel()
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
    #endif
}
