import ArgumentParser
import Speech
import Translation

@main
struct SRTGenerator: AsyncParsableCommand {
    @Option(name: [.customShort("l"), .customLong("locale")], help: .init(valueName: "locale-identifier"))
    var localeIdentifier: String = Locale.current.identifier
    
    @Option(name: [.short, .customLong("translate")], help: .init(valueName: "language-identifier"))
    var translationTargetLanguageIdentifier: String?
    
    @Option(name: [.customShort("o"), .customLong("output")], help: .init(valueName: "path"))
    var outputFilePath: String?
    
    @Argument(help: .init(valueName: "path"))
    var inputFilePath: String
    
    func run() async throws {
        let locale = Locale(identifier: localeIdentifier)
        
        let translationSession = translationTargetLanguageIdentifier.map { identifier in
            TranslationSession(installedSource: locale.language, target: .init(identifier: identifier))
        }
        
        let speechTranscriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: [.audioTimeRange]
        )
        
        let analyzer = SpeechAnalyzer(modules: [speechTranscriber])
        
        let outputFiles: [FileHandle]
        
        if let outputFilePath {
            if !FileManager.default.fileExists(atPath: outputFilePath) {
                FileManager.default.createFile(atPath: outputFilePath, contents: nil)
            }
            
            let outputFile = try FileHandle(forWritingTo: .init(filePath: outputFilePath))
            try outputFile.seekToEnd()
            outputFiles = [outputFile, .standardError]
        } else {
            outputFiles = [.standardOutput]
        }

        let task = Task {
            var index = 1
             
            for try await result in speechTranscriber.results {
                var text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                
                guard !text.isEmpty else {
                    continue
                }
                
                if let translationSession {
                    text = try await translationSession.translate(text).targetText
                }
                
                let data = Data(SubRipTitle(index: index, range: result.range, text: text).description.utf8)
                
                for file in outputFiles {
                    try file.write(contentsOf: data)
                }
                
                index += 1
            }
        }
        
        let inputFile = try AVAudioFile(forReading: .init(filePath: inputFilePath))
        
        if let timeCode = try await analyzer.analyzeSequence(from: inputFile) {
            try await analyzer.finalizeAndFinish(through: timeCode)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        
        try await task.value
    }
}

struct SubRipTitle: CustomStringConvertible {
    var index: Int
    var range: CMTimeRange
    var text: String
    
    var description: String {
        """
        \(index)
        \(range.start.subRipTimestamp) --> \(range.end.subRipTimestamp)
        \(text)
        
        
        """
    }
}

extension CMTime {
    var subRipTimestamp: String {
        Duration
            .milliseconds(convertScale(1000, method: .default).value)
            .formatted(
                .time(pattern: .hourMinuteSecond(
                    padHourToLength: 2,
                    fractionalSecondsLength: 3
                ))
            )
            .replacingOccurrences(of: ".", with: ",")
    }
}
