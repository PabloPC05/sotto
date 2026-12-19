# Marca: Sotto

La app se llama **Sotto**. En el repo eso solo cambia lo que ve el usuario; los
identificadores siguen siendo los de Globo. Este documento dice qué está en qué lado y qué
hay que tocar a mano fuera del repo (App Store Connect y TestFlight), porque un commit no
llega ahí.

## Qué cambia con este ciclo

| Qué se ve | Dónde se cambia | Estado |
| --- | --- | --- |
| Nombre bajo el icono | `CFBundleDisplayName` de `ios/Globo/Info.plist` | Sotto |
| Nombre del teclado en Ajustes › General › Teclado › Teclados | `CFBundleDisplayName` de `ios/GloboKeyboard/Info.plist` | Sotto |
| Nombre del producto y del `.appex` (`CFBundleName` de reserva) | `PRODUCT_NAME` en `ios/project.yml` | `Sotto` y `SottoKeyboard` |
| Textos de los permisos (micrófono, reconocimiento) | `NS*UsageDescription` en los dos `Info.plist` | Sotto |
| Pantalla de la app: título, pasos, campo de prueba, avisos | `ios/Globo/SetupView.swift` | Sotto |
| Errores del teclado y pastilla «Abrir Sotto» | `ios/GloboKeyboard/*.swift` | Sotto |
| Icono | `AppIcon.appiconset/AppIcon.png`, desde `docs/icon.svg` | Barra de nivel |
| README, especificación y este documento | `README.md`, `docs/SPEC.md`, `docs/BRANDING.md` | Sotto |

## Qué sigue llamándose Globo, y por qué

Nada de esto se ve en pantalla, y cambiarlo rompe algo que ya existe:

- **Bundle ids** `com.ppardocotos.globo.beta` y `com.ppardocotos.globo.beta.keyboard`, y el
  **App Group** `group.com.ppardocotos.globo.beta`. El bundle id de una app no se puede
  cambiar después de crearla en App Store Connect, y el App Group tiene que coincidir con
  el que está registrado en el equipo: si se renombran, la app deja de compartir ajustes
  con su teclado y hay que volver a registrar todo y subir como app nueva.
- **Esquema de URL `globo://`** (`CFBundleURLTypes` y `ContainingApp.swift`). Es lo que usa
  el teclado para abrir la app; no se enseña en ningún sitio.
- **Targets y esquema de XcodeGen** (`Globo`, `GloboKeyboard`, esquema `Globo`), el
  `.xcodeproj` que genera y `GloboCore.xcframework`. La CI compila con `-scheme Globo` y
  `scripts/build-xcframework.sh` deja el framework con ese nombre.
- **Núcleo en Rust**: crate `globo_core`, cabecera `core/include/globo.h`, simbolos
  `globo_*`, tipos `GloboAudio`, `GloboMachine`. Es el contrato con Swift.
- **Tipos Swift internos** (`GloboPreferences`, `GloboPreferenceKey`, `GloboSharedState`,
  `GloboFormat`…), la clave `GloboAppGroup` de los plist y las variables
  `GLOBO_BUNDLE_ID`/`GLOBO_APP_GROUP` de `Base.xcconfig`.

El repositorio de GitHub ya se llama `PabloPC05/sotto`; eso no afecta a la compilación.

## El icono

- Fuente a mano: `docs/icon.svg` (1024×1024, fondo con degradado y nueve barras blancas
  simétricas, las mismas del medidor del teclado).
- PNG del AppIcon: `scripts/make-icon.py`, con la misma geometría y solo biblioteca estándar
  de Python. Si se cambia el icono, se cambian los dos a la vez:

  ```bash
  python3 scripts/make-icon.py
  ```

- Requisitos de Apple que el script ya cumple: 1024×1024, PNG RGB **sin canal alfa** y sin
  esquinas redondeadas (las recorta iOS). No hay que tocar `Contents.json`: es un solo
  icono universal de 1024.

## Lo que necesita App Store Connect (a mano)

Un commit cambia el binario, no la ficha. Lo que sigue en App Store Connect:

1. **Nombre en la ficha** (`App Information` › `Name`). Es global en la App Store y único:
   si «Sotto» ya está ocupado, Apple rechaza el guardado y hay que ir a una variante
   («Sotto: dictado», «Sotto voz»…). El cambio viaja con la próxima versión que se envíe a
   revisión; no se ve en TestFlight ni en la App Store solo por subir un build.
2. **Quién puede cambiarlo.** La ficha es del equipo que registró el bundle id: el equipo
   prestado con el sufijo `.beta` (la cuenta de Osix). Sin rol **Admin** o **App Manager**
   en ese equipo, el campo no se puede editar. Si no lo hay, dos salidas: pedir el cambio a
   quien administre la cuenta, o crear una ficha propia con un bundle id propio
   (`com.ppardocotos.sotto`) — eso sí es un cambio de repo (`GLOBO_BUNDLE_ID` y
   `GLOBO_APP_GROUP`), con App Group nuevo y TestFlight empezando de cero.
3. **Subtítulo, palabras clave, capturas, URL de soporte y de marketing** de la versión en
   la App Store. Las capturas y los textos que enseñen el nombre viejo hay que rehacerlos.
4. **TestFlight**: cada build nuevo ya lleva Sotto dentro (icono, nombre en Ajustes, textos);
   el nombre con el que se lista la app en la app TestFlight sale de la ficha de App Store
   Connect, no del binario. Los builds ya subidos se quedan como están. «Qué probar» se
   escribe a mano en cada build.
5. **Icono de la App Store**: se toma del build (no se sube aparte), así que el nuevo sale
   con la próxima subida.

## Lo que no hace falta tocar

- **Bundle id, App Group y perfiles**: no cambian, así que el build nuevo se instala encima
  del anterior y conserva los ajustes del App Group, los permisos y los testers.
- **Cifrado**: `ITSAppUsesNonExemptEncryption` sigue en false.
- **Firma y secretos**: `DEVELOPMENT_TEAM` sigue fuera del repo y los secretos
  `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` y `APPLE_TEAM_ID` no cambian.
- **CI**: el job `ios` sigue generando el proyecto con XcodeGen y compilando el esquema
  `Globo`; ahora el producto se llama `Sotto.app` con `SottoKeyboard.appex` dentro.

## Comprobación después de instalar un build

En un iPhone real (el simulador solo demuestra que compila):

- El nombre bajo el icono es Sotto y el icono es la barra de nivel.
- Ajustes › General › Teclado › Teclados enseña «Sotto». iOS guarda en caché la lista de
  teclados: si sigue el nombre viejo, quitar el teclado y volver a añadirlo.
- Los permisos se piden con los textos nuevos y la app abre en «Sotto».
- El teclado arranca: el nombre del módulo de la extensión cambió (`PRODUCT_NAME`), y la
  clase principal del `NSExtension` se resuelve con `$(PRODUCT_MODULE_NAME)`. Compila en la
  CI, pero el enganche solo se ve en el teléfono.
- Un fallo de micrófono enseña «Abre Sotto…» y la pastilla «Abrir Sotto» abre la app.

## Historia

El cambio a Sotto ya se hizo una vez en `feat/nombre-logo` (commit `d5c752b`, «Nombre Sotto
y logo: la barra de dictado», 2026-12-07), pero esa PR (#4) se cerró sin fusionar el
2026-12-19 y `main` se quedó con el nombre Globo. Esta rama recupera la idea, la revisa y la
deja documentada, sin tocar identificadores.
