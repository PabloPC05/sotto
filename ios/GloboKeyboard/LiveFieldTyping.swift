import UIKit

/// «Escribir mientras hablas»: lo que se va entendiendo se escribe en el campo a la vez que en
/// la línea del teclado, y al terminar se retira para que entre el texto definitivo, así que el
/// resultado es el mismo que con el ajuste apagado.
///
/// Adaptado de `LiveFieldTyping` de hex (MIT): `ios/HEXShared/LiveFieldTyping.swift`.
///
/// Guarda lo que había antes y después del cursor al empezar (`baseBefore`, `baseAfter`) y
/// exactamente lo que escribió (`typed`). Mientras `documentContextBeforeInput` siga terminando
/// en `typed`, cada línea nueva se aplica con el diff mínimo —se borra solo la cola que
/// cambió—; si el texto deja de estar ahí (el usuario escribe, mueve el cursor, selecciona algo
/// o el campo se vacía), se detiene para este dictado y no toca nada más: el dictado entra donde
/// está el cursor, como sin el ajuste.
@MainActor
final class LiveFieldTyping {
    /// Campos en los que nunca se escribe: lo que va dentro no se debe ver.
    static let privateContent: Set<UITextContentType> = [
        .password, .newPassword, .oneTimeCode, .creditCardNumber
    ]

    /// Lo que mira el formato del núcleo es el final y el principio del contexto: no hace falta
    /// guardar un dictado entero.
    private static let contextLength = 200

    private let proxy: UITextDocumentProxy
    private let preferences: GloboPreferences
    /// Lo que había antes del cursor al empezar: donde entra el dictado.
    let baseBefore: String?
    let baseAfter: String?
    /// Exactamente lo escrito en el campo, con el espacio que puso delante si tocaba.
    private var typed = ""
    /// Ya no puede tocar el campo: su texto dejó de estar donde lo puso.
    private var stopped = false

    /// Nil donde no se escribe: campos seguros, de contraseña, de código de un solo uso o de
    /// tarjeta, con texto seleccionado, o un campo con texto del que la app no dice qué hay
    /// antes del cursor —sin eso no habría forma de comprobar que lo escrito sigue siendo suyo.
    init?(_ proxy: UITextDocumentProxy, preferences: GloboPreferences) {
        self.proxy = proxy
        self.preferences = preferences
        baseBefore = proxy.documentContextBeforeInput.map { String($0.suffix(Self.contextLength)) }
        baseAfter = proxy.documentContextAfterInput.map { String($0.prefix(Self.contextLength)) }
        guard Self.types(in: proxy) else { return nil }
    }

    /// ¿Se puede escribir en este campo tal y como está ahora?
    static func types(in proxy: UITextDocumentProxy) -> Bool {
        // El opcional no es un adorno: `UITextInputTraits` deja que el campo no conteste, y
        // encadenando los rasgos quedan opcionales venga como venga el SDK.
        let field: UITextDocumentProxy? = proxy
        return mayType(
            secure: field?.isSecureTextEntry,
            content: field?.textContentType,
            selected: proxy.selectedText
        ) && (proxy.documentContextBeforeInput != nil || !proxy.hasText)
    }

    /// La parte que solo mira los rasgos del campo, sin tocar su texto: hex la usa también para
    /// decidir si puede escribir al volver a un dictado que empezó en otro teclado.
    static func mayType(secure: Bool?, content: UITextContentType?, selected: String?) -> Bool {
        secure != true
            && !(content.map(privateContent.contains) ?? false)
            && (selected ?? "").isEmpty
    }

    /// Lo entendido hasta ahora, en lugar de lo que había escrito, borrando solo la cola que
    /// cambió.
    func show(_ transcript: String) {
        guard !stopped else { return }
        let next = formatted(transcript)
        let old = Array(typed)
        let new = Array(next)
        var same = 0
        while same < min(old.count, new.count), old[same] == new[same] { same += 1 }
        guard same < old.count || same < new.count else { return }
        guard fieldEndsWithTyped() else {
            stopped = true
            return
        }
        // Un `deleteBackward` por `Character`: así lo cuenta UIKit, y un emoji se va entero.
        for _ in old[same...] {
            proxy.deleteBackward()
        }
        if same < new.count {
            proxy.insertText(String(new[same...]))
        }
        typed = next
    }

    /// Retira lo escrito en el campo, si sigue intacto, y se detiene. Devuelve `true` cuando el
    /// campo quedó como estaba antes del dictado: nada escrito, o todo retirado.
    @discardableResult
    func takeBack() -> Bool {
        defer { stopped = true }
        guard !typed.isEmpty else { return true }
        guard !stopped, fieldEndsWithTyped() else { return false }
        for _ in typed {
            proxy.deleteBackward()
        }
        typed = ""
        return true
    }

    /// El texto que va en el campo ahora: el mismo que meterá el dictado al terminar, formateado
    /// contra lo que había antes y después del cursor al empezar.
    private func formatted(_ transcript: String) -> String {
        GloboFormat.insertable(
            transcript,
            language: preferences.language,
            before: baseBefore ?? "",
            after: baseAfter ?? "",
            spokenPunctuation: preferences.spokenPunctuation,
            vocabulary: preferences.vocabulary
        )
    }

    /// ¿Sigue el campo terminando en lo escrito? Con el cursor en otro sitio, con una selección
    /// o con una edición a mano, no, y entonces no se toca más.
    private func fieldEndsWithTyped() -> Bool {
        guard (proxy.selectedText ?? "").isEmpty else { return false }
        guard let before = proxy.documentContextBeforeInput else { return typed.isEmpty }
        guard !typed.isEmpty else { return true }
        if before.hasSuffix(typed) { return true }
        // En un dictado largo la app puede dar menos texto que el escrito: basta con que lo que
        // da sea la cola de `typed` y se vea igual.
        return !before.isEmpty && typed.hasSuffix(before)
    }
}
