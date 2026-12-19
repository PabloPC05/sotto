import AVFAudio
import CoreMedia
import Foundation
import Speech

/// La línea de arriba del teclado: lo que Apple ya dio por final y el tramo provisional.
struct LiveLine {
    static let empty = LiveLine(finals: "", volatile: "")

    /// Tramos finales unidos; lleva el espacio de separación al final si viene el provisional.
    let finals: String
    /// El tramo provisional de ahora, sin espacios de sobra.
    let volatile: String

    var isEmpty: Bool { finals.isEmpty && volatile.isEmpty }
}

/// El reconocimiento de voz de Apple dentro del teclado, en el propio iPhone:
/// `SpeechAnalyzer` + `SpeechTranscriber`, con `DictationTranscriber` de reserva.
/// Adaptado de hex (MIT): ios/HEXKeyboard/AppleLiveTranscriber.swift.
@MainActor
final class Transcriber {
    enum Outcome {
        case text(String)
        case empty
    }

    /// Un fallo del dictado y si se arregla en la app Sotto (descargar el idioma, el micro).
    struct Failure {
        let message: String
        var fixableInApp = false
    }

    /// Lo que va entendiendo: finales y provisional, para la línea de arriba.
    var onLive: ((LiveLine) -> Void)?
    /// El modelo no está, el idioma no vale o el analizador falla.
    var onFailure: ((Failure) -> Void)?
    /// Solo después de `finish()`.
    var onOutcome: ((Outcome) -> Void)?

    private var inputFormat: AVAudioFormat
    /// Los términos propios, como contexto del analizador: tiende a escribirlos así.
    private let terms: [String]
    private let input: AsyncStream<AnalyzerInput>
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private var analyzer: SpeechAnalyzer?
    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    /// El búfer de entrada que se reutiliza mientras haya conversor; cambia con `inputFormat`.
    private var sourceBuffer: AVAudioPCMBuffer?
    private var setup: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var pending: [Data] = []
    private var finals: [String] = []
    private var fedFrames: AVAudioFramePosition = 0
    private var started = false
    private var finished = false
    private var delivered = false
    private var cancelled = false
    private var failed = false

    /// Lo que se espera al analizador para cerrar antes de entregar lo que hubiera: el teclado
    /// no puede quedarse en «Transcribiendo…».
    private static let finishTimeout: Duration = .seconds(5)

    init?(locale: Locale, sampleRate: Double, terms: [String] = []) {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: true
        ) else {
            return nil
        }
        inputFormat = format
        self.terms = terms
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

    /// Cambia el ritmo del audio que entra sin tocar el `SpeechAnalyzer`, que tarda en
    /// prepararse: solo se rehace el conversor contra el formato que pide el analizador.
    /// Si aún no hay formato del analizador, el nuevo ritmo se usará al arrancar.
    func updateSampleRate(_ rate: Double) {
        guard !cancelled, !finished, rate > 0, rate != inputFormat.sampleRate else { return }
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: rate,
            channels: 1,
            interleaved: true
        ) else {
            return
        }
        inputFormat = format
        // El búfer guardado es del formato viejo.
        sourceBuffer = nil
        if !started {
            // Lo guardado está al ritmo viejo: con el formato nuevo se leería mal.
            pending = []
        }
        guard let analyzerFormat else { return }
        guard prepareConverter(to: analyzerFormat) else {
            fail("No he podido preparar el conversor de audio.")
            return
        }
    }

    /// Cierra el micro: los resultados finales llegarán a `onOutcome`. Si el analizador aún
    /// se está preparando no se cierra nada: la puesta en marcha vacía lo guardado y termina
    /// después, porque `yield` sobre un stream ya cerrado se perdería.
    func finish() {
        guard !finished, !cancelled else { return }
        finished = true
        // El tope se arma ya, no solo al cerrar el analizador: si la puesta en marcha se
        // queda colgada (`prepareToAnalyze`, el inventario de Apple) tampoco puede quedarse
        // el teclado en «Transcribiendo…».
        armDeadline()
        if started {
            finishNow()
        }
    }

    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        onLive = nil
        onFailure = nil
        onOutcome = nil
        continuation.finish()
        setup?.cancel()
        reading?.cancel()
        deadline?.cancel()
        pending = []
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
        analyzerFormat = nil
        converter = nil
        sourceBuffer = nil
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
                self.fail("Abre Sotto para descargar el idioma.", fixableInApp: true)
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
            let analyzer = SpeechAnalyzer(
                modules: [module.raw],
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
            // Si el audio ya va al ritmo del analizador no hay conversor; si no, tiene que
            // salir: sin él el audio no se podría leer y el analizador se quedaría mudo.
            guard self.prepareConverter(to: format) else {
                await analyzer.cancelAndFinishNow()
                self.fail("No he podido preparar el conversor de audio.")
                return
            }
            self.analyzer = analyzer
            self.analyzerFormat = format
            self.reading = Task { [weak self] in
                await self?.consume(module)
            }
            // Los términos propios, como contexto del reconocedor: así los escribe bien
            // más veces antes de la sustitución del núcleo.
            if !self.terms.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = self.terms
                try? await analyzer.setContext(context)
            }
            do {
                try await analyzer.start(inputSequence: input)
            } catch {
                self.fail("No he podido empezar a transcribir.")
                return
            }
            // Puede haberse fallado mientras arrancaba: `fail` ya cerró el analizador.
            guard !self.failed else { return }
            // Se ha cerrado mientras arrancaba: no se vacía lo guardado ni se entrega nada.
            guard !self.cancelled else {
                await analyzer.cancelAndFinishNow()
                return
            }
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
        guard !cancelled, !failed, !delivered else { return }
        if isFinal {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                finals.append(trimmed)
            }
            emitLive(volatile: "")
        } else {
            emitLive(volatile: text)
        }
    }

    /// La línea de arriba: lo final y, detrás, lo provisional de ahora. El usuario ve así
    /// lo que ya se ha entendido, que no se esfuma al cerrarse cada tramo.
    private func emitLive(volatile: String) {
        let head = Self.joined(finals)
        let tail = volatile.trimmingCharacters(in: .whitespacesAndNewlines)
        let space = !head.isEmpty && !tail.isEmpty && Self.joins(head, tail)
        onLive?(LiveLine(finals: space ? head + " " : head, volatile: tail))
    }

    // MARK: - Audio y final

    /// Prepara el conversor hacia el formato del analizador. Si el audio ya va a ese ritmo
    /// sobra; devuelve `false` cuando los formatos difieren y `AVAudioConverter` no lo monta.
    private func prepareConverter(to format: AVAudioFormat) -> Bool {
        guard format != inputFormat else {
            converter = nil
            return true
        }
        guard let converter = AVAudioConverter(from: inputFormat, to: format) else {
            return false
        }
        self.converter = converter
        return true
    }

    private func feed(_ data: Data) {
        let frames = data.count / MemoryLayout<Int16>.size
        guard frames > 0, let format = analyzerFormat else { return }
        let needed = AVAudioFrameCount(frames)
        // Con conversor el búfer se gasta en el acto y nadie lo retiene: se reutiliza el de
        // antes en vez de pedir 4 KB en cada bloque. Sin conversor viaja dentro de
        // `AnalyzerInput`, que sí lo retiene: ahí hace falta uno nuevo cada vez.
        let source: AVAudioPCMBuffer
        if converter != nil, let cached = sourceBuffer, cached.frameCapacity >= needed {
            source = cached
        } else {
            guard let made = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: needed) else {
                return
            }
            if converter != nil {
                sourceBuffer = made
            }
            source = made
        }
        source.frameLength = needed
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
    /// se le pide el resto o la última sílaba se queda sin transcribir. Hex lo hace igual:
    /// ios/HEXKeyboard/AppleLiveTranscriber.swift (MIT).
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
    /// Pasado `finishTimeout` se entrega lo ya entendido y se corta el resto, para que el
    /// teclado no se quede colgado en «Transcribiendo…» si el analizador no cierra.
    private func finishNow() {
        // El tope pudo vencer mientras se preparaba: ya está entregado y no hay nada que cerrar.
        guard !delivered, !cancelled, !failed else { return }
        flushConverter()
        continuation.finish()
        guard let analyzer else {
            deliver()
            return
        }
        armDeadline()
        let reading = self.reading
        Task { [weak self] in
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            if let reading {
                await reading.value
            }
            self?.deliver()
        }
    }

    /// Arma el tope de cierre una sola vez: vale tanto si vence mientras el analizador se
    /// prepara como si vence mientras cierra.
    private func armDeadline() {
        guard deadline == nil else { return }
        deadline = Task { [weak self] in
            try? await Task.sleep(for: Self.finishTimeout)
            guard !Task.isCancelled else { return }
            guard let self, !self.delivered, !self.cancelled, !self.failed else { return }
            // Se suelta antes de entregar para que `deliver` no cancele esta misma tarea.
            self.deadline = nil
            let analyzer = self.analyzer
            // Primero lo entendido: cerrar el analizador despierta la lectura con un error
            // y, ya entregado, no debe llegar al teclado.
            self.deliver()
            self.setup?.cancel()
            self.reading?.cancel()
            if let analyzer {
                await analyzer.cancelAndFinishNow()
            }
        }
    }

    private func deliver() {
        guard !cancelled, !failed, !delivered else { return }
        delivered = true
        deadline?.cancel()
        deadline = nil
        let text = Self.joined(finals)
        onOutcome?(text.isEmpty ? .empty : .text(text))
    }

    /// Une los tramos finales con un espacio cuando los dos lados son letras o números:
    /// Apple corta la transcripción por pausas y no siempre deja el espacio.
    private static func joined(_ segments: [String]) -> String {
        var text = ""
        for segment in segments {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if joins(text, trimmed) {
                text += " "
            }
            text += trimmed
        }
        return text
    }

    /// ¿Los dos trozos se separan con un espacio? Solo si acaban y empiezan en letra o número
    /// (un «_» dictado, por ejemplo, va pegado).
    private static func joins(_ left: String, _ right: String) -> Bool {
        guard let last = left.last, let first = right.first else { return false }
        return (last.isLetter || last.isNumber) && (first.isLetter || first.isNumber)
    }

    private func fail(_ message: String, fixableInApp: Bool = false) {
        // Ya entregado, un fallo de cierre no es del usuario: se calla.
        guard !cancelled, !failed, !delivered else { return }
        failed = true
        setup?.cancel()
        reading?.cancel()
        deadline?.cancel()
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        let report = onFailure
        onFailure = nil
        report?(Failure(message: message, fixableInApp: fixableInApp))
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
