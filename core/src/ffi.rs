// ffi.rs: las funciones `extern "C"` de core/include/globo.h.
// Son finas a propósito: validan punteros y delegan en audio, format y machine.
// Ninguna puede entrar en pánico hacia C: los punteros nulos se toleran y el texto
// que no es UTF-8 válido se trata como vacío.

use std::ffi::{CStr, CString, c_char};

use crate::audio::{self, Config, GloboAudio};
use crate::format;
use crate::machine::{self, GloboMachine};

/// `GloboAudioConfig` de globo.h.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct GloboAudioConfig {
    pub sample_rate: u32,
    pub silence_stop_ms: u32,
    pub max_duration_ms: u32,
    pub no_speech_timeout_ms: u32,
}

/// `GloboFormatOptions` de globo.h.
#[repr(C)]
pub struct GloboFormatOptions {
    pub language: *const c_char,
    pub context_before: *const c_char,
    pub context_after: *const c_char,
    pub spoken_punctuation: bool,
    pub vocabulary: *const c_char,
}

/// Texto de un `const char *`: NULL o UTF-8 inválido se leen como "".
///
/// # Safety
/// `pointer` debe ser NULL o apuntar a una cadena terminada en NUL.
unsafe fn text<'a>(pointer: *const c_char) -> &'a str {
    if pointer.is_null() {
        return "";
    }
    // UTF-8 inválido se queda en "".
    unsafe { CStr::from_ptr(pointer) }
        .to_str()
        .unwrap_or_default()
}

// ---------------------------------------------------------------------------
// Audio.

/// # Safety
/// El resultado se libera con `globo_audio_free`.
#[unsafe(no_mangle)]
pub extern "C" fn globo_audio_new(config: GloboAudioConfig) -> *mut GloboAudio {
    let config = Config {
        sample_rate: config.sample_rate,
        silence_stop_ms: config.silence_stop_ms,
        max_duration_ms: config.max_duration_ms,
        no_speech_timeout_ms: config.no_speech_timeout_ms,
    };
    Box::into_raw(Box::new(GloboAudio::new(config)))
}

/// # Safety
/// `audio` debe ser un puntero devuelto por `globo_audio_new` o NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_audio_free(audio: *mut GloboAudio) {
    if !audio.is_null() {
        drop(unsafe { Box::from_raw(audio) });
    }
}

/// # Safety
/// `audio` debe salir de `globo_audio_new`; `samples` debe apuntar a `count` muestras
/// o ser NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_audio_push(
    audio: *mut GloboAudio,
    samples: *const i16,
    count: usize,
) -> u32 {
    let Some(audio) = (unsafe { audio.as_mut() }) else {
        return audio::CONTINUE;
    };
    let samples = if samples.is_null() {
        &[][..]
    } else {
        unsafe { std::slice::from_raw_parts(samples, count) }
    };
    audio.push(samples)
}

/// # Safety
/// `audio` debe ser un puntero devuelto por `globo_audio_new` o NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_audio_level(audio: *const GloboAudio) -> f32 {
    match unsafe { audio.as_ref() } {
        Some(audio) => audio.level(),
        None => 0.0,
    }
}

/// # Safety
/// `audio` debe ser un puntero devuelto por `globo_audio_new` o NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_audio_heard_speech(audio: *const GloboAudio) -> bool {
    match unsafe { audio.as_ref() } {
        Some(audio) => audio.heard_speech(),
        None => false,
    }
}

/// # Safety
/// `audio` debe ser un puntero devuelto por `globo_audio_new` o NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_audio_elapsed_ms(audio: *const GloboAudio) -> u64 {
    match unsafe { audio.as_ref() } {
        Some(audio) => audio.elapsed_ms(),
        None => 0,
    }
}

// ---------------------------------------------------------------------------
// Texto.

/// # Safety
/// Las cadenas de `options` deben ser NULL o terminar en NUL. El resultado se libera
/// con `globo_string_free`; nunca es NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_format(
    transcript: *const c_char,
    options: GloboFormatOptions,
) -> *mut c_char {
    let transcript = unsafe { text(transcript) };
    let language = if options.language.is_null() {
        "es-ES"
    } else {
        unsafe { text(options.language) }
    };
    let before = unsafe { text(options.context_before) };
    let after = unsafe { text(options.context_after) };
    let vocabulary = unsafe { text(options.vocabulary) };
    let formatted = format::format(
        transcript,
        language,
        before,
        after,
        options.spoken_punctuation,
    );
    let formatted = format::replace_terms(&formatted, vocabulary);
    CString::new(formatted).unwrap_or_default().into_raw()
}

/// # Safety
/// `s` debe ser un puntero devuelto por `globo_format` o NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_string_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

// ---------------------------------------------------------------------------
// Máquina de estados.

/// # Safety
/// El resultado se libera con `globo_machine_free`.
#[unsafe(no_mangle)]
pub extern "C" fn globo_machine_new(
    auto_start: bool,
    return_after_insert: bool,
) -> *mut GloboMachine {
    Box::into_raw(Box::new(GloboMachine::new(auto_start, return_after_insert)))
}

/// # Safety
/// `machine` debe ser un puntero devuelto por `globo_machine_new` o NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_machine_free(machine: *mut GloboMachine) {
    if !machine.is_null() {
        drop(unsafe { Box::from_raw(machine) });
    }
}

/// # Safety
/// `machine` debe ser un puntero devuelto por `globo_machine_new` o NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_machine_handle(machine: *mut GloboMachine, event: u32) -> u32 {
    match unsafe { machine.as_mut() } {
        Some(machine) => machine.handle(event),
        None => machine::ACTION_NONE,
    }
}

/// # Safety
/// `machine` debe ser un puntero devuelto por `globo_machine_new` o NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_machine_state(machine: *const GloboMachine) -> u32 {
    match unsafe { machine.as_ref() } {
        Some(machine) => machine.state(),
        None => machine::STATE_IDLE,
    }
}
