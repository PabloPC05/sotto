import AVFAudio
import CoreMedia
import Foundation
import Speech

/// El reconocimiento de voz de Apple dentro del teclado, en el propio iPhone:
/// `SpeechAnalyzer` + `SpeechTranscriber`, con `DictationTranscriber` de reserva.
/// Adaptado de hex (MIT): ios/HEXKeyboard/AppleLiveTranscriber.swift.
@MainActor
final class Transcriber {
    enum Outcome {
        /// Se entendió algo y ya se fue avisando tramo a tramo con `onFinal`.
        case heard
        /// No se entendió nada: no hay nada escrito que reclamar.
        case empty
    }

    /// El tramo provisional de ahora, sin espacios de sobra: solo se enseña, no se escribe.
    var onLive: ((String) -> Void)?
    /// Cada tramo que Apple da por final, ya recortado: esto sí se escribe.
    var onFinal: ((String) -> Void)?
    /// El modelo no está, el idioma no vale o el analizador falla.
    var onFailure: ((String) -> Void)?
    /// Solo después de `finish()`.
    var onOutcome: ((Outcome) -> Void)?

    private let inputFormat: AVAudioFormat
    /// Palabras del campo (nombres propios, marcas) que conviene que el modelo ya conozca.
    private let contextualStrings: [String]
    private let input: AsyncStream<AnalyzerInput>
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private var analyzer: SpeechAnalyzer?
    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var setup: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    private var pending: [Data] = []
    private var heard = false
    private var fedFrames: AVAudioFramePosition = 0
    private var started = false
    private var finished = false
    private var delivered = false
    private var cancelled = false
    private var failed = false

    init?(locale: Locale, sampleRate: Double, contextualStrings: [String] = []) {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: true
        ) else {
            return nil
        }
        inputFormat = format
        self.contextualStrings = contextualStrings
        // Sin límite: la máquina no deja grabar más de 120 s y el peor caso son unos pocos MB.
        // Un tope como `.bufferingNewest(64)` tiraría audio si el analizador se atrasa.
        (input, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .unbounded)
        startSetup(locale: locale)
    }

    /// Mientras el analizador se prepara el audio se guarda (poco: unos segundos).
    func append(_ data: Data) {
        guard !cancelled, !finished, !data.isEmpty else { return }
        guard started else {
            pending.append(data)
            return
        }
        feed(data)
    }

    /// Cierra el micro: los tramos que falten llegarán a `onFinal` y el final del stream a
    /// `onOutcome`. Si el analizador aún se está preparando no se cierra nada: la puesta en
    /// marcha vacía lo guardado y termina después, porque `yield` sobre un stream ya cerrado
    /// se perdería.
    func finish() {
        guard !finished, !cancelled else { return }
        finished = true
        if started {
            finishNow()
        }
    }

    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        onLive = nil
        onFinal = nil
        onFailure = nil
        onOutcome = nil
        continuation.finish()
        setup?.cancel()
        reading?.cancel()
        pending = []
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
        analyzerFormat = nil
        converter = nil
    }

    // MARK: - Puesta en marcha

    private func startSetup(locale: Locale) {
        let input = input
        setup = Task { [weak self] in
            guard let self else { return }
            guard let module = await SpeechSupport.module(for: locale) else {
                self.fail("Apple no reconoce este idioma en este iPhone.")
                return
            }
            switch await SpeechSupport.status(of: module) {
            case .installed:
                break
            case .downloadable:
                self.fail("Abre Sotto para descargar el idioma.")
                return
            case .unsupported:
                self.fail("Apple no reconoce este idioma en este iPhone.")
                return
            }
            guard !self.cancelled else { return }
            // `bestAvailableAudioFormat` puede no dar nada (con `DictationTranscriber`, por
            // ejemplo). Se prueba entonces con Float32 al ritmo de entrada: el analizador lo
            // acepta o lo rechaza en `prepareToAnalyze(in:)`, y ahí ya hay un error que enseñar.
            let best = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module.raw])
            guard let format = best ?? AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: self.inputFormat.sampleRate,
                channels: 1,
                interleaved: false
            ) else {
                self.fail("No hay un formato de audio compatible.")
                return
            }
            // El detector solo sirve acompañado de un transcriptor: apaga la transcripción
            // cuando hay silencio y ahorra batería sin cambiar lo que se escribe.
            let detector = SpeechDetector(
                detectionOptions: .init(sensitivityLevel: .medium),
                reportResults: false
            )
            let analyzer = SpeechAnalyzer(
                modules: [detector, module.raw],
                options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .whileInUse)
            )
            do {
                try await analyzer.prepareToAnalyze(in: format)
            } catch {
                self.fail("No he podido preparar el reconocedor.")
                return
            }
            guard !self.cancelled else {
                await analyzer.cancelAndFinishNow()
                return
            }
            let converter: AVAudioConverter?
            if format == self.inputFormat {
                converter = nil
            } else {
                guard let created = AVAudioConverter(from: self.inputFormat, to: format) else {
                    await analyzer.cancelAndFinishNow()
                    self.fail("No hay un formato de audio compatible.")
                    return
                }
                converter = created
            }
            self.analyzer = analyzer
            self.analyzerFormat = format
            self.converter = converter
            self.reading = Task { [weak self] in
                await self?.consume(module)
            }
            if !self.contextualStrings.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = self.contextualStrings
                try? await analyzer.setContext(context)
            }
            do {
                try await analyzer.start(inputSequence: input)
            } catch {
                self.fail("No he podido empezar a transcribir.")
                return
            }
            guard !self.cancelled, !self.failed else { return }
            self.started = true
            let held = self.pending
            self.pending = []
            for chunk in held {
                self.feed(chunk)
            }
            if self.finished {
                self.finishNow()
            }
        }
    }

    private func consume(_ module: SpeechSupport.Module) async {
        switch module {
        case .speech(let transcriber):
            do {
                for try await result in transcriber.results {
                    receive(String(result.text.characters), isFinal: result.isFinal)
                }
            } catch {
                fail("El reconocimiento se ha cortado.")
            }
        case .dictation(let transcriber):
            do {
                for try await result in transcriber.results {
                    receive(String(result.text.characters), isFinal: result.isFinal)
                }
            } catch {
                fail("El reconocimiento se ha cortado.")
            }
        }
    }

    private func receive(_ text: String, isFinal: Bool) {
        guard !cancelled, !failed else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isFinal {
            // Se escribe ya, y la línea de arriba se queda libre para el tramo siguiente.
            onLive?("")
            guard !trimmed.isEmpty else { return }
            heard = true
            onFinal?(trimmed)
        } else {
            onLive?(trimmed)
        }
    }

    // MARK: - Audio y final

    private func feed(_ data: Data) {
        let frames = data.count / MemoryLayout<Int16>.size
        guard frames > 0, let format = analyzerFormat else { return }
        guard let source = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(frames)) else {
            return
        }
        source.frameLength = AVAudioFrameCount(frames)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress, let target = source.int16ChannelData?[0] else { return }
            memcpy(target, base, frames * MemoryLayout<Int16>.size)
        }
        let buffer: AVAudioPCMBuffer
        if let converter {
            let capacity = AVAudioFrameCount((Double(frames) * format.sampleRate / inputFormat.sampleRate).rounded(.up) + 32)
            guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            let once = OneShotInput(source)
            var error: NSError?
            converter.convert(to: converted, error: &error) { _, status in
                once.next(status)
            }
            guard error == nil, converted.frameLength > 0 else { return }
            buffer = converted
        } else {
            buffer = source
        }
        let start = CMTime(value: fedFrames, timescale: CMTimeScale(format.sampleRate))
        fedFrames += AVAudioFramePosition(buffer.frameLength)
        continuation.yield(AnalyzerInput(buffer: buffer, bufferStartTime: start))
    }

    /// Con remuestreo (48 kHz -> 16 kHz) el conversor guarda los últimos milisegundos dentro:
    /// se le pide el resto o la última sílaba se queda sin transcribir.
    private func flushConverter() {
        guard let converter, let format = analyzerFormat else { return }
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024) else { return }
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            status.pointee = .endOfStream
            return nil
        }
        guard error == nil, converted.frameLength > 0 else { return }
        let start = CMTime(value: fedFrames, timescale: CMTimeScale(format.sampleRate))
        fedFrames += AVAudioFramePosition(converted.frameLength)
        continuation.yield(AnalyzerInput(buffer: converted, bufferStartTime: start))
    }

    /// Cierra el stream (nada más entra) y pide al analizador que termine con lo que tiene.
    private func finishNow() {
        flushConverter()
        continuation.finish()
        guard let analyzer else {
            deliver()
            return
        }
        Task { [weak self] in
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            if let reading = self?.reading {
                await reading.value
            }
            self?.deliver()
        }
    }

    private func deliver() {
        guard !cancelled, !failed, !delivered else { return }
        delivered = true
        // Nada que devolver: lo que se entendió se escribió en `onFinal` según llegaba.
        onOutcome?(heard ? .heard : .empty)
    }

    private func fail(_ message: String) {
        guard !cancelled, !failed else { return }
        failed = true
        setup?.cancel()
        reading?.cancel()
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        let report = onFailure
        onFailure = nil
        report?(message)
    }
}

/// Le pasa a `AVAudioConverter` un búfer y luego dice que no hay más por ahora.
/// Igual que en hex (ios/HEXKeyboard/AppleLiveTranscriber.swift).
private final class OneShotInput: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard let buffer else {
            status.pointee = .noDataNow
            return nil
        }
        self.buffer = nil
        status.pointee = .haveData
        return buffer
    }
}
