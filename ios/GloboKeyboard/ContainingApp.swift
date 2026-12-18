import UIKit

/// Abre la app contenedora desde el teclado (docs/SPEC.md, «Abrir Globo»).
///
/// Una extensión de teclado no tiene abridor de URLs: `extensionContext.open` no hace nada.
/// La aplicación del final de la cadena de `UIResponder` sí sabe abrir la URL, pero
/// `UIApplication.open(_:options:completionHandler:)` está marcada como no disponible en
/// extensiones al compilar, así que se llama por el runtime. Adaptado de hex (MIT):
/// ios/HEXKeyboard/ContainingAppOpener.swift.
@MainActor
enum ContainingApp {
    /// El esquema está en el Info.plist de la app (`CFBundleURLSchemes`: `globo`).
    static let url = URL(string: "globo://")!

    private typealias OpenFunction = @convention(c) (
        AnyObject, Selector, NSURL, NSDictionary, AnyObject?
    ) -> Void

    /// Abre Globo. Solo tiene sentido con Acceso completo; sin él no se llega aquí.
    @discardableResult
    static func open(from responder: UIResponder) -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        guard let application = application(from: responder),
              application.responds(to: selector) else {
            return false
        }
        let open = unsafeBitCast(application.method(for: selector), to: OpenFunction.self)
        open(application, selector, url as NSURL, NSDictionary(), nil)
        return true
    }

    /// La `UIApplication` del final de la cadena de `responder`, o la del proceso si no está.
    private static func application(from responder: UIResponder) -> UIResponder? {
        var current: UIResponder? = responder
        while let candidate = current {
            if candidate.isKind(of: UIApplication.self) {
                return candidate
            }
            current = candidate.next
        }
        return (UIApplication.self as AnyObject).value(forKey: "sharedApplication") as? UIResponder
    }
}
