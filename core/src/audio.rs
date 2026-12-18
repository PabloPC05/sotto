// audio.rs: medidor de nivel y corte automático por silencio.
// Las reglas están en docs/SPEC.md, «Audio (`GloboAudio`)».

/// Duración de cada bloque de análisis, en milisegundos.
const BLOCK_MS: u32 = 20;
/// Margen sobre el ruido de fondo para dar un bloque por voz.
const VOICE_MARGIN_DB: f32 = 12.0;
/// Ningún bloque por debajo de esto es voz, aunque el ruido estimado sea mínimo.
const MIN_THRESHOLD_DB: f32 = -50.0;
/// Tope del suelo de ruido que se siembra el primer bloque. Quien empieza a hablar nada
/// más abrir el teclado mide voz en ese bloque, y tomarla por sala dejaría el umbral
/// 12 dB por encima de su propia voz, así que no se oiría hasta el primer silencio. Con
/// el tope, el umbral arranca en -23 dBFS y la voz cae por encima; un ruido de sala real
/// no llega ahí, y si llegara, el mínimo baja solo en cuanto el ruido flojea un bloque.
const MAX_INITIAL_NOISE_DB: f32 = -35.0;
/// Suelo del dBFS: el silencio digital no tiene logaritmo.
const FLOOR_DB: f32 = -100.0;
/// Bloques seguidos de voz que hacen falta para dar algo por oído.
const VOICED_BLOCKS: u32 = 3;
/// Cuánto sube por bloque la estimación de ruido (5 dB/s).
const NOISE_RISE_DB: f32 = 0.1;
/// Caída del medidor: 15 bloques, unos 300 ms.
const RELEASE_STEP: f32 = 1.0 / 15.0;
/// Fondo de escala de un PCM16.
const FULL_SCALE: f64 = 32768.0;

/// `GLOBO_AUDIO_*` de globo.h: 0 mientras no hay corte.
pub const CONTINUE: u32 = 0;
pub const STOP_SILENCE: u32 = 1;
pub const STOP_MAX: u32 = 2;
pub const STOP_NO_SPEECH: u32 = 3;

/// Copia de `GloboAudioConfig`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Config {
    pub sample_rate: u32,
    pub silence_stop_ms: u32,
    pub max_duration_ms: u32,
    pub no_speech_timeout_ms: u32,
}

/// Medidor y detector de voz de una locución.
pub struct GloboAudio {
    sample_rate: u32,
    block_len: usize,
    silence_stop_ms: u32,
    max_duration_ms: u32,
    no_speech_timeout_ms: u32,

    samples: u64,
    partial_sum: u64,
    partial_count: usize,

    noise_db: f32,
    /// El primer bloque hace de ruido de fondo: una sala en reposo se mide, no se supone.
    floor_ready: bool,
    voiced_run: u32,
    silence_ms: u32,
    heard_speech: bool,
    level: f32,
    verdict: u32,
}

impl GloboAudio {
    pub fn new(config: Config) -> Self {
        let sample_rate = config.sample_rate.max(1);
        Self {
            sample_rate,
            block_len: ((sample_rate / (1000 / BLOCK_MS)) as usize).max(1),
            silence_stop_ms: config.silence_stop_ms,
            max_duration_ms: config.max_duration_ms,
            no_speech_timeout_ms: config.no_speech_timeout_ms,
            samples: 0,
            partial_sum: 0,
            partial_count: 0,
            noise_db: FLOOR_DB,
            floor_ready: false,
            voiced_run: 0,
            silence_ms: 0,
            heard_speech: false,
            level: 0.0,
            verdict: CONTINUE,
        }
    }

    /// Mete PCM16 mono y devuelve el veredicto; el parcial se guarda para la siguiente.
    pub fn push(&mut self, samples: &[i16]) -> u32 {
        for &sample in samples {
            let value = i64::from(sample);
            self.partial_sum += (value * value) as u64;
            self.partial_count += 1;
            self.samples += 1;
            if self.partial_count == self.block_len {
                self.finish_block();
            }
        }
        self.verdict
    }

    pub fn level(&self) -> f32 {
        self.level
    }

    pub fn heard_speech(&self) -> bool {
        self.heard_speech
    }

    pub fn elapsed_ms(&self) -> u64 {
        self.samples * 1000 / u64::from(self.sample_rate)
    }

    /// Cierra un bloque de 20 ms: dBFS, umbral adaptativo, medidor y veredicto.
    fn finish_block(&mut self) {
        let count = self.partial_count as f64;
        let mean = self.partial_sum as f64 / count;
        self.partial_sum = 0;
        self.partial_count = 0;

        let rms = mean.sqrt();
        let db = if rms > 0.0 {
            (20.0 * (rms / FULL_SCALE).log10()) as f32
        } else {
            FLOOR_DB
        }
        .max(FLOOR_DB);

        // El mínimo sigue al ruido de fondo en todos los bloques: baja de golpe a lo más
        // silencioso y sube despacio. El primero hace de sala en reposo, para que un ruido
        // constante no se tome por voz desde el principio, pero acotado: si lo primero que
        // se mide es la voz, el suelo no puede quedar por encima de ella.
        self.noise_db = if !self.floor_ready {
            self.floor_ready = true;
            db.min(MAX_INITIAL_NOISE_DB)
        } else if db < self.noise_db {
            db
        } else {
            (self.noise_db + NOISE_RISE_DB).min(db)
        };

        let threshold = (self.noise_db + VOICE_MARGIN_DB).max(MIN_THRESHOLD_DB);
        if db > threshold {
            self.voiced_run += 1;
            self.silence_ms = 0;
            if self.voiced_run >= VOICED_BLOCKS {
                self.heard_speech = true;
            }
        } else {
            self.voiced_run = 0;
            self.silence_ms += BLOCK_MS;
        }

        let target = ((db + 60.0) / 50.0).clamp(0.0, 1.0);
        self.level = if target > self.level {
            target
        } else {
            (self.level - RELEASE_STEP).max(target)
        };

        self.update_verdict();
    }

    /// El primer corte decide y se mantiene.
    fn update_verdict(&mut self) {
        if self.verdict != CONTINUE {
            return;
        }
        let elapsed = self.elapsed_ms();
        if self.max_duration_ms > 0 && elapsed >= u64::from(self.max_duration_ms) {
            self.verdict = STOP_MAX;
        } else if self.no_speech_timeout_ms > 0
            && !self.heard_speech
            && elapsed >= u64::from(self.no_speech_timeout_ms)
        {
            self.verdict = STOP_NO_SPEECH;
        } else if self.silence_stop_ms > 0
            && self.heard_speech
            && self.silence_ms >= self.silence_stop_ms
        {
            self.verdict = STOP_SILENCE;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: u32 = 16_000;

    fn config(silence_stop_ms: u32, max_duration_ms: u32, no_speech_timeout_ms: u32) -> Config {
        Config {
            sample_rate: RATE,
            silence_stop_ms,
            max_duration_ms,
            no_speech_timeout_ms,
        }
    }

    fn samples(ms: u32) -> usize {
        (RATE as usize * ms as usize) / 1000
    }

    /// Tono de 220 Hz, que en RMS se parece a una voz.
    fn tone(ms: u32, amplitude: f32) -> Vec<i16> {
        (0..samples(ms))
            .map(|i| {
                let t = i as f64 / f64::from(RATE);
                (f64::from(amplitude) * (std::f64::consts::TAU * 220.0 * t).sin()) as i16
            })
            .collect()
    }

    /// Ruido blanco determinista de amplitud uniforme en `[-amplitude, amplitude]`.
    fn noise(ms: u32, amplitude: i16, seed: u64) -> Vec<i16> {
        let mut state = seed;
        (0..samples(ms))
            .map(|_| {
                state = state
                    .wrapping_mul(6_364_136_223_846_793_005)
                    .wrapping_add(1_442_695_040_888_963_407);
                let spread = i32::from(amplitude) * 2 + 1;
                (((state >> 33) as i32 % spread) - i32::from(amplitude)) as i16
            })
            .collect()
    }

    fn silence(ms: u32) -> Vec<i16> {
        vec![0; samples(ms)]
    }

    /// Voz sintética sobre el ruido de la sala, con un hueco de ruido cada 250 ms
    /// (el entre palabras, que deja ver el suelo).
    fn speech(ms: u32, amplitude: f64, room_noise: i16, seed: u64) -> Vec<i16> {
        let mut out = noise(ms, room_noise, seed);
        for (index, sample) in out.iter_mut().enumerate() {
            if index % samples(250) >= samples(213) {
                continue;
            }
            let t = index as f64 / f64::from(RATE);
            let tone = amplitude * (std::f64::consts::TAU * 220.0 * t).sin();
            *sample = (*sample as f64 + tone) as i16;
        }
        out
    }

    /// Ruido cuya amplitud sube en línea recta, para probar el suelo de ruido.
    fn rising_noise(ms: u32, from: f32, to: f32) -> Vec<i16> {
        let total = samples(ms);
        let mut state = 12345_u64;
        (0..total)
            .map(|i| {
                state = state
                    .wrapping_mul(6_364_136_223_846_793_005)
                    .wrapping_add(1_442_695_040_888_963_407);
                let progress = i as f32 / total as f32;
                let amplitude = from + (to - from) * progress;
                let unit = ((state >> 40) & 0x3ff) as f32 / 1023.5 - 1.0;
                (amplitude * unit) as i16
            })
            .collect()
    }

    fn approx(a: f32, b: f32) -> bool {
        (a - b).abs() < 0.02
    }

    #[test]
    fn new_instance_is_idle() {
        let audio = GloboAudio::new(config(0, 0, 0));
        assert_eq!(audio.level(), 0.0);
        assert!(!audio.heard_speech());
        assert_eq!(audio.elapsed_ms(), 0);
        assert_eq!(audio.verdict, CONTINUE);
    }

    #[test]
    fn silence_is_never_speech() {
        let mut audio = GloboAudio::new(config(200, 0, 0));
        assert_eq!(audio.push(&silence(2000)), CONTINUE);
        assert!(!audio.heard_speech());
        assert_eq!(audio.level(), 0.0);
        assert_eq!(audio.elapsed_ms(), 2000);
    }

    #[test]
    fn low_white_noise_is_not_speech() {
        let mut audio = GloboAudio::new(config(200, 0, 0));
        assert_eq!(audio.push(&noise(2000, 100, 7)), CONTINUE);
        assert!(!audio.heard_speech());
    }

    #[test]
    fn loud_tone_is_speech() {
        let mut audio = GloboAudio::new(config(0, 0, 0));
        // Un bloque de sala en reposo: el primero siempre se toma como ruido de fondo.
        assert_eq!(audio.push(&silence(20)), CONTINUE);
        assert_eq!(audio.push(&tone(1000, 8000.0)), CONTINUE);
        assert!(audio.heard_speech());
        assert!(audio.level() > 0.5, "nivel {}", audio.level());
    }

    #[test]
    fn partial_blocks_are_carried() {
        let mut audio = GloboAudio::new(config(0, 0, 0));
        audio.push(&silence(20));
        let loud = tone(60, 8000.0);
        // 319 muestras no llegan a un bloque de 20 ms a 16 kHz.
        assert_eq!(audio.push(&loud[..319]), CONTINUE);
        assert!(!audio.heard_speech());
        assert_eq!(audio.level(), 0.0);
        // La muestra 320 cierra el bloque.
        audio.push(&loud[319..320]);
        assert!(audio.level() > 0.5, "nivel {}", audio.level());
        assert!(!audio.heard_speech(), "un bloque solo no basta");
        audio.push(&loud[320..960]);
        assert!(audio.heard_speech(), "tres bloques ya son voz");
    }

    #[test]
    fn speech_then_silence_stops() {
        let mut audio = GloboAudio::new(config(300, 0, 0));
        audio.push(&silence(20));
        assert_eq!(audio.push(&tone(500, 8000.0)), CONTINUE);
        assert!(audio.heard_speech());
        assert_eq!(audio.push(&silence(280)), CONTINUE);
        assert_eq!(audio.push(&silence(20)), STOP_SILENCE);
        // El veredicto se mantiene aunque vuelva la voz.
        assert_eq!(audio.push(&tone(200, 8000.0)), STOP_SILENCE);
        assert_eq!(audio.push(&silence(500)), STOP_SILENCE);
    }

    #[test]
    fn silence_stop_needs_previous_speech() {
        let mut audio = GloboAudio::new(config(300, 0, 0));
        assert_eq!(audio.push(&silence(2000)), CONTINUE);
        assert!(!audio.heard_speech());
    }

    #[test]
    fn silence_stop_is_exact() {
        let mut audio = GloboAudio::new(config(20, 0, 0));
        audio.push(&silence(20));
        audio.push(&tone(100, 8000.0));
        // Un único bloque de silencio ya son los 20 ms pedidos.
        assert_eq!(audio.push(&silence(20)), STOP_SILENCE);
    }

    #[test]
    fn silence_stop_zero_never_stops() {
        let mut audio = GloboAudio::new(config(0, 0, 0));
        audio.push(&tone(200, 8000.0));
        assert_eq!(audio.push(&silence(5000)), CONTINUE);
    }

    #[test]
    fn max_duration_stops() {
        let mut audio = GloboAudio::new(config(0, 1000, 0));
        assert_eq!(audio.push(&tone(980, 8000.0)), CONTINUE);
        assert_eq!(audio.push(&tone(40, 8000.0)), STOP_MAX);
    }

    #[test]
    fn max_duration_zero_never_stops() {
        let mut audio = GloboAudio::new(config(0, 0, 0));
        assert_eq!(audio.push(&tone(3000, 8000.0)), CONTINUE);
    }

    #[test]
    fn no_speech_timeout_stops() {
        let mut audio = GloboAudio::new(config(0, 0, 400));
        assert_eq!(audio.push(&noise(390, 100, 3)), CONTINUE);
        assert_eq!(audio.push(&noise(20, 100, 3)), STOP_NO_SPEECH);
        assert!(!audio.heard_speech());
    }

    #[test]
    fn no_speech_timeout_is_cancelled_by_speech() {
        let mut audio = GloboAudio::new(config(0, 0, 400));
        audio.push(&silence(20));
        assert_eq!(audio.push(&tone(200, 8000.0)), CONTINUE);
        assert!(audio.heard_speech());
        assert_eq!(audio.push(&silence(2000)), CONTINUE);
    }

    #[test]
    fn no_speech_timeout_zero_never_stops() {
        let mut audio = GloboAudio::new(config(0, 0, 0));
        assert_eq!(audio.push(&silence(3000)), CONTINUE);
    }

    #[test]
    fn rising_background_noise_does_not_fake_speech() {
        let mut audio = GloboAudio::new(config(0, 0, 0));
        assert_eq!(audio.push(&noise(500, 30, 11)), CONTINUE);
        // Sube unos 5 dB/s: el mínimo del ruido puede seguirla.
        assert_eq!(audio.push(&rising_noise(4000, 30.0, 300.0)), CONTINUE);
        assert!(!audio.heard_speech());
    }

    #[test]
    fn speech_is_detected_over_a_raised_noise_floor() {
        let mut audio = GloboAudio::new(config(0, 0, 0));
        audio.push(&noise(1000, 100, 5));
        audio.push(&tone(200, 8000.0));
        assert!(audio.heard_speech());
    }

    #[test]
    fn steady_room_noise_is_never_speech() {
        // Ruido de sala a unos -45 dBFS: por encima del mínimo absoluto, así que solo el
        // suelo que se mide en el primer bloque puede dejarlo fuera de la voz.
        let mut audio = GloboAudio::new(config(0, 0, 8000));
        assert_eq!(audio.push(&noise(7980, 300, 31)), CONTINUE);
        assert!(!audio.heard_speech());
        assert_eq!(audio.push(&noise(20, 300, 32)), STOP_NO_SPEECH);
        assert!(!audio.heard_speech());
    }

    #[test]
    fn a_steady_noise_floor_still_stops_after_the_silence() {
        // Ruido de sala alto, voz y otra vez ruido: tiene que cortar por silencio aunque
        // el ruido nunca baje del mínimo absoluto.
        let mut audio = GloboAudio::new(config(1500, 0, 8000));
        let signal: Vec<i16> = noise(500, 300, 21)
            .into_iter()
            .chain(speech(2000, 6000.0, 300, 22))
            .chain(noise(3000, 300, 23))
            .collect();
        let mut stop = None;
        for chunk in signal.chunks(320) {
            let verdict = audio.push(chunk);
            if verdict != CONTINUE && stop.is_none() {
                stop = Some((verdict, audio.elapsed_ms()));
            }
        }
        assert!(audio.heard_speech(), "la voz se oye a través del ruido");
        let (verdict, at) = stop.expect("tiene que cortar: 1,5 s de ruido tras la voz");
        assert_eq!(verdict, STOP_SILENCE);
        assert!((3_900..=4_100).contains(&at), "cortó a {at} ms");
    }

    #[test]
    fn speech_from_the_very_first_block_is_heard_after_three_blocks() {
        // Se empieza a hablar nada más abrir el teclado: no hay bloque de sala, la señal
        // es fuerte desde t=0 y el suelo no puede sembrarse con la propia voz.
        let mut audio = GloboAudio::new(config(0, 0, 0));
        let voice = tone(60, 8000.0);
        assert_eq!(audio.push(&voice[..640]), CONTINUE);
        assert!(!audio.heard_speech(), "dos bloques no bastan");
        assert_eq!(audio.push(&voice[640..]), CONTINUE);
        assert!(audio.heard_speech(), "tres bloques ya son voz");
        assert_eq!(audio.elapsed_ms(), 60);
    }

    #[test]
    fn steady_background_noise_from_the_first_block_is_not_speech() {
        // Ruido constante desde el primer bloque, flojo y moderado: el tope del suelo no
        // lo convierte en voz y el corte por «no se oyó nada» sigue llegando a su hora.
        for amplitude in [100_i16, 300, 800] {
            let mut audio = GloboAudio::new(config(0, 0, 400));
            assert_eq!(
                audio.push(&noise(390, amplitude, 51)),
                CONTINUE,
                "amplitud {amplitude}"
            );
            assert!(!audio.heard_speech(), "amplitud {amplitude}");
            assert_eq!(
                audio.push(&noise(20, amplitude, 52)),
                STOP_NO_SPEECH,
                "amplitud {amplitude}"
            );
            assert!(!audio.heard_speech(), "amplitud {amplitude}");
        }
    }

    #[test]
    fn speech_over_constant_noise_from_the_first_block_is_heard() {
        // La misma sala constante, ahora con voz encima: el suelo medido deja pasar la voz.
        for amplitude in [100_i16, 300, 800] {
            let mut audio = GloboAudio::new(config(0, 0, 0));
            assert_eq!(audio.push(&noise(500, amplitude, 61)), CONTINUE);
            assert_eq!(audio.push(&tone(200, 8000.0)), CONTINUE);
            assert!(audio.heard_speech(), "amplitud {amplitude}");
        }
    }

    #[test]
    fn speech_in_the_very_first_block_is_heard_at_once() {
        // La primera palabra cae en el primer bloque, con el ruido de sala debajo; el tope
        // del suelo la deja oír sin esperar al hueco entre palabras.
        let mut audio = GloboAudio::new(config(0, 0, 0));
        let mut heard_at = None;
        for chunk in speech(2000, 6000.0, 300, 41).chunks(320) {
            audio.push(chunk);
            if audio.heard_speech() && heard_at.is_none() {
                heard_at = Some(audio.elapsed_ms());
            }
        }
        assert!(
            matches!(heard_at, Some(ms) if (20..=100).contains(&ms)),
            "el primer bloque ya no se queda con la voz: {heard_at:?} ms"
        );
    }

    #[test]
    fn chunk_size_does_not_change_the_result() {
        let signal: Vec<i16> = tone(300, 8000.0).into_iter().chain(silence(300)).collect();
        let mut reference = GloboAudio::new(config(0, 0, 0));
        reference.push(&signal);

        for size in [1_usize, 7, 320, 1024, 4096] {
            let mut audio = GloboAudio::new(config(0, 0, 0));
            for chunk in signal.chunks(size) {
                assert_eq!(audio.push(chunk), CONTINUE, "trozo de {size}");
            }
            assert_eq!(
                audio.heard_speech(),
                reference.heard_speech(),
                "trozo de {size}"
            );
            assert_eq!(
                audio.elapsed_ms(),
                reference.elapsed_ms(),
                "trozo de {size}"
            );
            assert!(approx(audio.level(), reference.level()), "trozo de {size}");
        }
    }

    #[test]
    fn elapsed_comes_from_the_samples() {
        let mut audio = GloboAudio::new(config(0, 0, 0));
        audio.push(&vec![0_i16; 12_345]);
        assert_eq!(audio.elapsed_ms(), 12_345 * 1000 / 16_000);
    }

    #[test]
    fn level_attacks_fast_and_releases_slowly() {
        let mut audio = GloboAudio::new(config(0, 0, 0));
        audio.push(&tone(100, 32_000.0));
        assert!(approx(audio.level(), 1.0), "nivel {}", audio.level());
        audio.push(&silence(100));
        assert!(approx(audio.level(), 0.6667), "nivel {}", audio.level());
        audio.push(&silence(200));
        assert!(audio.level() < 0.001, "nivel {}", audio.level());
    }

    #[test]
    fn another_sample_rate_uses_its_own_block() {
        let config = Config {
            sample_rate: 8_000,
            silence_stop_ms: 200,
            max_duration_ms: 0,
            no_speech_timeout_ms: 0,
        };
        let mut audio = GloboAudio::new(config);
        assert_eq!(audio.push(&vec![0_i16; 160]), CONTINUE);
        let tone: Vec<i16> = (0..3200)
            .map(|i| {
                let t = f64::from(i) / 8000.0;
                (8000.0 * (std::f64::consts::TAU * 220.0 * t).sin()) as i16
            })
            .collect();
        assert_eq!(audio.push(&tone), CONTINUE);
        assert!(audio.heard_speech());
        assert_eq!(audio.elapsed_ms(), 420);
        assert_eq!(audio.push(&vec![0_i16; 1600]), STOP_SILENCE);
    }

    #[test]
    fn zero_sample_rate_does_not_divide_by_zero() {
        let config = Config {
            sample_rate: 0,
            silence_stop_ms: 0,
            max_duration_ms: 0,
            no_speech_timeout_ms: 0,
        };
        let mut audio = GloboAudio::new(config);
        assert_eq!(audio.push(&[1, 2, 3]), CONTINUE);
        assert_eq!(audio.elapsed_ms(), 3000);
    }
}
