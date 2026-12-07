// globo.h: contrato C entre el núcleo en Rust (core/) y la app de iOS (ios/).
// Lo implementa core/src/lib.rs. Si cambia una firma, cambia aquí y en Rust en el mismo commit.
// Todas las cadenas son UTF-8 terminadas en NUL. Ninguna función es segura entre hilos
// para el mismo objeto: la app llama siempre desde el hilo principal.

#ifndef GLOBO_H
#define GLOBO_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---------------------------------------------------------------------------
// Audio: medidor de nivel y corte automático por silencio.
// La app mete PCM16 mono (normalmente a 16 kHz) según llega del micrófono.

typedef struct GloboAudio GloboAudio;

typedef struct GloboAudioConfig {
    uint32_t sample_rate;          // Hz de las muestras que se van a meter (16000 normalmente)
    uint32_t silence_stop_ms;      // corta tras este silencio, solo si ya hubo voz; 0 = nunca
    uint32_t max_duration_ms;      // corte duro; 0 = sin límite
    uint32_t no_speech_timeout_ms; // corta si no hay voz en todo este tiempo; 0 = nunca
} GloboAudioConfig;

typedef enum GloboAudioVerdict {
    GLOBO_AUDIO_CONTINUE = 0,
    GLOBO_AUDIO_STOP_SILENCE = 1,   // hubo voz y luego silence_stop_ms de silencio
    GLOBO_AUDIO_STOP_MAX = 2,       // se alcanzó max_duration_ms
    GLOBO_AUDIO_STOP_NO_SPEECH = 3, // no_speech_timeout_ms sin oír voz
} GloboAudioVerdict;

GloboAudio *globo_audio_new(GloboAudioConfig config);
void globo_audio_free(GloboAudio *audio);                 // acepta NULL
// Devuelve un GloboAudioVerdict. Una vez devuelto un corte, lo sigue devolviendo.
uint32_t globo_audio_push(GloboAudio *audio, const int16_t *samples, size_t count);
float globo_audio_level(const GloboAudio *audio);         // 0..1, suavizado, para el medidor
bool globo_audio_heard_speech(const GloboAudio *audio);
uint64_t globo_audio_elapsed_ms(const GloboAudio *audio); // según las muestras metidas

// ---------------------------------------------------------------------------
// Texto: deja la transcripción lista para insertar donde está el cursor.

typedef struct GloboFormatOptions {
    const char *language;       // BCP 47: "es-ES", "en-US"... NULL = "es-ES"
    const char *context_before; // documentContextBeforeInput; NULL = campo vacío
    const char *context_after;  // documentContextAfterInput; NULL = nada detrás
    bool spoken_punctuation;    // "coma" -> ",", "nueva línea" -> "\n"...
} GloboFormatOptions;

// Nunca devuelve NULL: "" si no hay nada que insertar. Se libera con globo_string_free.
char *globo_format(const char *transcript, GloboFormatOptions options);
void globo_string_free(char *s);                          // acepta NULL

// ---------------------------------------------------------------------------
// Máquina de estados del teclado. La app le pasa eventos y ejecuta las acciones que
// devuelve, en este orden: INSERT_TEXT (lo que quede en la línea provisional, que en
// viewWillDisappear aún se puede escribir), DISCARD o STOP_CAPTURE, START_CAPTURE,
// HAPTIC.

typedef struct GloboMachine GloboMachine;

typedef enum GloboState {
    GLOBO_STATE_IDLE = 0,      // en reposo, sin dictado; se ve el botón de empezar
    GLOBO_STATE_STARTING = 1,  // micro pedido, aún sin audio
    GLOBO_STATE_RECORDING = 2, // llega audio; lo final se escribe según se entiende
    GLOBO_STATE_FINISHING = 3, // micro cerrado, terminando la transcripción
    GLOBO_STATE_PAUSED = 4,    // pausado a mitad de un dictado; se ve el botón de seguir
    GLOBO_STATE_ERROR = 5,     // la app enseña el motivo y el botón de seguir
} GloboState;

typedef enum GloboEvent {
    GLOBO_EVENT_APPEAR = 0,            // viewWillAppear del teclado
    GLOBO_EVENT_CAPTURE_STARTED = 1,   // primer búfer de audio real
    GLOBO_EVENT_CAPTURE_FAILED = 2,    // sin permiso, sin Acceso completo, fallo de WebKit...
    GLOBO_EVENT_TAP_PAUSE = 3,         // botón ⏸
    GLOBO_EVENT_TAP_RESUME = 4,        // botón de seguir dictando (micro, «Dictar»)
    GLOBO_EVENT_AUTO_STOP = 5,         // globo_audio_push devolvió un corte: se pausa
    GLOBO_EVENT_TRANSCRIPT_READY = 6,  // fin de la transcripción, con algo entendido
    GLOBO_EVENT_TRANSCRIPT_EMPTY = 7,  // fin de la transcripción, sin nada que escribir
    GLOBO_EVENT_TRANSCRIPT_FAILED = 8, // error del reconocedor
    GLOBO_EVENT_DISAPPEAR = 9,         // viewWillDisappear (globo pulsado, teclado oculto)
} GloboEvent;

#define GLOBO_ACTION_NONE            0u
#define GLOBO_ACTION_START_CAPTURE   (1u << 0) // abrir micro y empezar a transcribir
#define GLOBO_ACTION_STOP_CAPTURE    (1u << 1) // cerrar micro, terminar e ir escribiendo
#define GLOBO_ACTION_DISCARD         (1u << 2) // cerrar micro y tirar audio y texto
#define GLOBO_ACTION_INSERT_TEXT     (1u << 3) // escribir lo que quede en la línea provisional
#define GLOBO_ACTION_HAPTIC          (1u << 4) // toque háptico: ya escucha

// auto_start: APPEAR empieza a grabar. El texto se escribe según lo da el reconocedor y el
// teclado nunca se va solo al anterior: se sale con 🌐.
GloboMachine *globo_machine_new(bool auto_start);
void globo_machine_free(GloboMachine *machine);           // acepta NULL
// Devuelve una máscara de GLOBO_ACTION_*. Un evento que no toca en el estado actual
// devuelve GLOBO_ACTION_NONE y no cambia el estado.
uint32_t globo_machine_handle(GloboMachine *machine, uint32_t event);
uint32_t globo_machine_state(const GloboMachine *machine); // un GloboState

#ifdef __cplusplus
}
#endif

#endif // GLOBO_H
