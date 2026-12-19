import Foundation

/// La memoria que el sistema deja a este proceso. Un teclado vive en unos 60-90 MB: pedir
/// WebKit y el reconocedor sin margen es la forma más fácil de que iOS mate la extensión
/// por Jetsam justo al empezar a dictar.
enum MemoryGuard {
    /// Para arrancar una captura desde cero: el analizador, el audio y la página por cargar.
    static let startHeadroom = 32 * 1_048_576
    /// Con el web view ya cargado y su proceso de WebKit pagado: solo falta el analizador.
    static let runningHeadroom = 24 * 1_048_576

    /// Lo que le queda a este proceso, en bytes; 0 si el sistema no lo dice.
    static var available: Int { Int(os_proc_available_memory()) }

    /// ¿Cabe arrancar? Sin dato (0) se deja pasar: mejor intentarlo que negar el dictado.
    static func canStart(webViewLoaded: Bool) -> Bool {
        hasHeadroom(available, webViewLoaded: webViewLoaded)
    }

    /// La regla, aparte de `canStart`, para poder mirarla sin tocar el sistema.
    static func hasHeadroom(_ available: Int, webViewLoaded: Bool) -> Bool {
        let needed = webViewLoaded ? runningHeadroom : startHeadroom
        return available == 0 || available >= needed
    }
}
