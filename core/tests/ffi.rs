// tests/ffi.rs: el contrato de core/include/globo.h, llamado como lo haría C:
// punteros crudos, NULL por todas partes y cadenas que hay que liberar a mano.

use std::ffi::{CStr, CString, c_char};
use std::ptr;

use globo_core::ffi::{
    GloboAudioConfig, GloboFormatOptions, globo_audio_elapsed_ms, globo_audio_free,
    globo_audio_heard_speech, globo_audio_level, globo_audio_new, globo_audio_push, globo_format,
    globo_machine_free, globo_machine_handle, globo_machine_new, globo_machine_state,
    globo_string_free,
};

const RATE: u32 = 16_000;

fn c_string(text: &str) -> CString {
    CString::new(text).expect("sin NUL")
}

fn format_options(
    language: *const c_char,
    context_before: *const c_char,
    context_after: *const c_char,
    spoken_punctuation: bool,
) -> GloboFormatOptions {
    GloboFormatOptions {
        language,
        context_before,
        context_after,
        spoken_punctuation,
        vocabulary: ptr::null(),
    }
}

fn audio_config(silence_stop_ms: u32) -> GloboAudioConfig {
    GloboAudioConfig {
        sample_rate: RATE,
        silence_stop_ms,
        max_duration_ms: 0,
        no_speech_timeout_ms: 0,
    }
}

fn tone(ms: u32, amplitude: f32) -> Vec<i16> {
    (0..RATE as usize * ms as usize / 1000)
        .map(|i| {
            let t = i as f64 / f64::from(RATE);
            (f64::from(amplitude) * (std::f64::consts::TAU * 220.0 * t).sin()) as i16
        })
        .collect()
}

fn silence(ms: u32) -> Vec<i16> {
    vec![0; RATE as usize * ms as usize / 1000]
}

/// Llama a `globo_format` como C y libera el resultado.
fn formatted(transcript: *const c_char, options: GloboFormatOptions) -> String {
    let pointer = unsafe { globo_format(transcript, options) };
    assert!(!pointer.is_null(), "globo_format no devuelve NULL nunca");
    let text = unsafe { CStr::from_ptr(pointer) }
        .to_str()
        .expect("UTF-8 válido")
        .to_string();
    unsafe { globo_string_free(pointer) };
    text
}

#[test]
fn audio_measures_and_stops() {
    let audio = globo_audio_new(audio_config(200));
    assert!(!audio.is_null());
    assert_eq!(unsafe { globo_audio_level(audio) }, 0.0);

    // Un bloque de sala en reposo: el primero siempre hace de ruido de fondo.
    let room = silence(20);
    assert_eq!(
        unsafe { globo_audio_push(audio, room.as_ptr(), room.len()) },
        0
    );

    let voice = tone(400, 8000.0);
    assert_eq!(
        unsafe { globo_audio_push(audio, voice.as_ptr(), voice.len()) },
        0
    );
    assert!(unsafe { globo_audio_heard_speech(audio) });
    assert!(unsafe { globo_audio_level(audio) } > 0.5);
    assert_eq!(unsafe { globo_audio_elapsed_ms(audio) }, 420);

    let quiet = silence(200);
    assert_eq!(
        unsafe { globo_audio_push(audio, quiet.as_ptr(), quiet.len()) },
        1,
        "GLOBO_AUDIO_STOP_SILENCE"
    );
    // El corte se mantiene.
    assert_eq!(
        unsafe { globo_audio_push(audio, voice.as_ptr(), voice.len()) },
        1
    );
    unsafe { globo_audio_free(audio) };
}

#[test]
fn audio_tolerates_null() {
    assert_eq!(
        unsafe { globo_audio_push(ptr::null_mut(), ptr::null(), 0) },
        0
    );
    unsafe { globo_audio_free(ptr::null_mut()) };
    assert_eq!(unsafe { globo_audio_level(ptr::null()) }, 0.0);
    assert!(!unsafe { globo_audio_heard_speech(ptr::null()) });
    assert_eq!(unsafe { globo_audio_elapsed_ms(ptr::null()) }, 0);

    // Objeto válido con el puntero de muestras nulo: no pasa nada.
    let audio = globo_audio_new(audio_config(0));
    assert_eq!(unsafe { globo_audio_push(audio, ptr::null(), 10) }, 0);
    assert_eq!(unsafe { globo_audio_elapsed_ms(audio) }, 0);
    assert_eq!(unsafe { globo_audio_level(audio) }, 0.0);
    assert!(!unsafe { globo_audio_heard_speech(audio) });
    unsafe { globo_audio_free(audio) };
}

#[test]
fn audio_without_limits_never_stops() {
    let audio = globo_audio_new(audio_config(0));
    let voice: Vec<i16> = tone(300, 8000.0).into_iter().chain(silence(1000)).collect();
    assert_eq!(
        unsafe { globo_audio_push(audio, voice.as_ptr(), voice.len()) },
        0
    );
    unsafe { globo_audio_free(audio) };
}

#[test]
fn format_inserts_spoken_punctuation() {
    let transcript = c_string("hola coma adiós");
    let language = c_string("es-ES");
    let before = c_string("Y digo ");
    let options = format_options(language.as_ptr(), before.as_ptr(), ptr::null(), true);
    assert_eq!(formatted(transcript.as_ptr(), options), "hola, adiós");
}

#[test]
fn format_with_null_language_defaults_to_spanish() {
    let transcript = c_string("hola coma adiós");
    let options = format_options(ptr::null(), ptr::null(), ptr::null(), true);
    assert_eq!(formatted(transcript.as_ptr(), options), "Hola, adiós");
}

#[test]
fn format_with_null_transcript_is_empty() {
    let language = c_string("es-ES");
    let before = c_string("Ya está. ");
    let options = format_options(language.as_ptr(), before.as_ptr(), ptr::null(), true);
    assert_eq!(formatted(ptr::null(), options), "");

    let everything_null = format_options(ptr::null(), ptr::null(), ptr::null(), true);
    assert_eq!(formatted(ptr::null(), everything_null), "");
}

#[test]
fn format_with_invalid_utf8_is_empty() {
    let invalid = c"\xff\xfe";
    let options = format_options(ptr::null(), ptr::null(), ptr::null(), true);
    assert_eq!(formatted(invalid.as_ptr(), options), "");

    // Un idioma ilegible tampoco convierte nada.
    let transcript = c_string("hola coma adiós");
    let options = format_options(invalid.as_ptr(), ptr::null(), ptr::null(), true);
    assert_eq!(formatted(transcript.as_ptr(), options), "Hola coma adiós");
}

#[test]
fn format_uses_the_cursor_context() {
    let transcript = c_string("hola");
    let language = c_string("es-ES");
    let before = c_string("Ya está.");
    let after = c_string("mundo");
    let options = format_options(language.as_ptr(), before.as_ptr(), after.as_ptr(), true);
    assert_eq!(formatted(transcript.as_ptr(), options), " Hola ");

    let before = c_string("Ya está ");
    let options = format_options(language.as_ptr(), before.as_ptr(), ptr::null(), true);
    assert_eq!(formatted(transcript.as_ptr(), options), "hola");
}

#[test]
fn format_without_spoken_punctuation_leaves_the_text() {
    let transcript = c_string("hola coma adiós");
    let language = c_string("es-ES");
    let options = format_options(language.as_ptr(), ptr::null(), ptr::null(), false);
    assert_eq!(formatted(transcript.as_ptr(), options), "Hola coma adiós");
}

#[test]
fn format_only_symbols_is_empty_but_never_null() {
    let transcript = c_string("...");
    let options = format_options(ptr::null(), ptr::null(), ptr::null(), true);
    assert_eq!(formatted(transcript.as_ptr(), options), "");
}

#[test]
fn format_keeps_utf8_through_c() {
    let transcript = c_string("mañana 🙂 ñandú");
    let options = format_options(ptr::null(), ptr::null(), ptr::null(), true);
    assert_eq!(formatted(transcript.as_ptr(), options), "Mañana 🙂 ñandú");

    let transcript = c_string("mañana coma ñandú");
    let options = format_options(ptr::null(), ptr::null(), ptr::null(), true);
    assert_eq!(formatted(transcript.as_ptr(), options), "Mañana, ñandú");
}

/// `GloboFormatOptions` con vocabulario propio (o NULL, para el resto de pruebas).
fn format_options_with_vocabulary(vocabulary: *const c_char) -> GloboFormatOptions {
    GloboFormatOptions {
        language: ptr::null(),
        context_before: ptr::null(),
        context_after: ptr::null(),
        spoken_punctuation: true,
        vocabulary,
    }
}

#[test]
fn format_replaces_own_terms_after_formatting() {
    let transcript = c_string("mañana voy con quod y osix");
    let vocabulary = c_string("Quod\nOSIX");
    let options = format_options_with_vocabulary(vocabulary.as_ptr());
    assert_eq!(
        formatted(transcript.as_ptr(), options),
        "Mañana voy con Quod y OSIX"
    );

    // Tras la puntuación hablada: la coma del reconocedor no estorba.
    let transcript = c_string("hola coma cuod");
    let vocabulary = c_string("cuod=Quod");
    let options = format_options_with_vocabulary(vocabulary.as_ptr());
    assert_eq!(formatted(transcript.as_ptr(), options), "Hola, Quod");
}

#[test]
fn format_tolerates_a_null_or_broken_vocabulary() {
    let transcript = c_string("voy con quod");
    let options = format_options_with_vocabulary(ptr::null());
    assert_eq!(formatted(transcript.as_ptr(), options), "Voy con quod");

    let empty = c_string("");
    let options = format_options_with_vocabulary(empty.as_ptr());
    assert_eq!(formatted(transcript.as_ptr(), options), "Voy con quod");

    let invalid = c"\xff\xfe";
    let options = format_options_with_vocabulary(invalid.as_ptr());
    assert_eq!(formatted(transcript.as_ptr(), options), "Voy con quod");
}

#[test]
fn string_free_tolerates_null() {
    unsafe { globo_string_free(ptr::null_mut()) };
}
#[test]
fn machine_walks_a_whole_dictation() {
    let machine = globo_machine_new(true, true);
    assert!(!machine.is_null());
    assert_eq!(unsafe { globo_machine_state(machine) }, 0);
    // APPEAR con auto_start: START_CAPTURE.
    assert_eq!(unsafe { globo_machine_handle(machine, 0) }, 1);
    assert_eq!(unsafe { globo_machine_state(machine) }, 1);
    // CAPTURE_STARTED: HAPTIC.
    assert_eq!(unsafe { globo_machine_handle(machine, 1) }, 32);
    assert_eq!(unsafe { globo_machine_state(machine) }, 2);
    // TAP_DONE: STOP_CAPTURE.
    assert_eq!(unsafe { globo_machine_handle(machine, 3) }, 2);
    assert_eq!(unsafe { globo_machine_state(machine) }, 3);
    // TRANSCRIPT_READY: INSERT_TEXT | SWITCH_KEYBOARD.
    assert_eq!(unsafe { globo_machine_handle(machine, 7) }, 8 | 16);
    assert_eq!(unsafe { globo_machine_state(machine) }, 0);
    unsafe { globo_machine_free(machine) };
}

#[test]
fn machine_tolerates_null_and_unknown_events() {
    assert_eq!(unsafe { globo_machine_handle(ptr::null_mut(), 0) }, 0);
    assert_eq!(unsafe { globo_machine_state(ptr::null()) }, 0);
    unsafe { globo_machine_free(ptr::null_mut()) };

    let machine = globo_machine_new(false, false);
    assert_eq!(unsafe { globo_machine_handle(machine, 99) }, 0);
    assert_eq!(unsafe { globo_machine_state(machine) }, 0);
    // Sin auto_start, aparecer no graba.
    assert_eq!(unsafe { globo_machine_handle(machine, 0) }, 0);
    assert_eq!(unsafe { globo_machine_state(machine) }, 0);
    // Dictar sí.
    assert_eq!(unsafe { globo_machine_handle(machine, 5) }, 1);
    unsafe { globo_machine_free(machine) };
}
