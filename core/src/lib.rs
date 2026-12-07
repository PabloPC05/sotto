// ESQUELETO: cumple core/include/globo.h para que la app compile, pero no hace nada útil.
// El agente del núcleo lo sustituye por la implementación de docs/SPEC.md.

use std::ffi::{c_char, CStr, CString};

#[repr(C)]
#[derive(Clone, Copy)]
pub struct GloboAudioConfig {
    pub sample_rate: u32,
    pub silence_stop_ms: u32,
    pub max_duration_ms: u32,
    pub no_speech_timeout_ms: u32,
}

pub struct GloboAudio {
    samples: u64,
    rate: u32,
}

#[unsafe(no_mangle)]
pub extern "C" fn globo_audio_new(config: GloboAudioConfig) -> *mut GloboAudio {
    Box::into_raw(Box::new(GloboAudio { samples: 0, rate: config.sample_rate.max(1) }))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_audio_free(audio: *mut GloboAudio) {
    if !audio.is_null() {
        drop(unsafe { Box::from_raw(audio) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_audio_push(audio: *mut GloboAudio, _samples: *const i16, count: usize) -> u32 {
    if let Some(a) = unsafe { audio.as_mut() } {
        a.samples += count as u64;
    }
    0
}

#[unsafe(no_mangle)]
pub extern "C" fn globo_audio_level(_audio: *const GloboAudio) -> f32 {
    0.0
}

#[unsafe(no_mangle)]
pub extern "C" fn globo_audio_heard_speech(_audio: *const GloboAudio) -> bool {
    false
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_audio_elapsed_ms(audio: *const GloboAudio) -> u64 {
    unsafe { audio.as_ref() }.map_or(0, |a| a.samples * 1000 / a.rate as u64)
}

#[repr(C)]
pub struct GloboFormatOptions {
    pub language: *const c_char,
    pub context_before: *const c_char,
    pub context_after: *const c_char,
    pub spoken_punctuation: bool,
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_format(transcript: *const c_char, _options: GloboFormatOptions) -> *mut c_char {
    let text = if transcript.is_null() {
        String::new()
    } else {
        unsafe { CStr::from_ptr(transcript) }.to_string_lossy().trim().to_string()
    };
    CString::new(text).unwrap_or_default().into_raw()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_string_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

pub struct GloboMachine {
    state: u32,
}

#[unsafe(no_mangle)]
pub extern "C" fn globo_machine_new(_auto_start: bool, _return_after_insert: bool) -> *mut GloboMachine {
    Box::into_raw(Box::new(GloboMachine { state: 0 }))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_machine_free(machine: *mut GloboMachine) {
    if !machine.is_null() {
        drop(unsafe { Box::from_raw(machine) });
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn globo_machine_handle(_machine: *mut GloboMachine, _event: u32) -> u32 {
    0
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn globo_machine_state(machine: *const GloboMachine) -> u32 {
    unsafe { machine.as_ref() }.map_or(0, |m| m.state)
}
