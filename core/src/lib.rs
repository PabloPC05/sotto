//! Núcleo de Globo: corte por silencio y medidor de audio, formato del texto y máquina
//! de estados del teclado. La interfaz C que consume la app está en `include/globo.h`
//! y en [`ffi`]; las reglas, en docs/SPEC.md.

pub mod audio;
pub mod ffi;
pub mod format;
pub mod machine;
