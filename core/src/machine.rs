// machine.rs: máquina de estados del teclado.
// La tabla de transiciones está en docs/SPEC.md, «Máquina de estados (`GloboMachine`)».

/// Estados, con el valor de `GloboState` en globo.h.
pub const STATE_IDLE: u32 = 0;
pub const STATE_STARTING: u32 = 1;
pub const STATE_RECORDING: u32 = 2;
pub const STATE_FINISHING: u32 = 3;
pub const STATE_PAUSED: u32 = 4;
pub const STATE_ERROR: u32 = 5;

/// Acciones, con el valor de `GLOBO_ACTION_*` en globo.h.
pub const ACTION_NONE: u32 = 0;
pub const ACTION_START_CAPTURE: u32 = 1 << 0;
pub const ACTION_STOP_CAPTURE: u32 = 1 << 1;
pub const ACTION_DISCARD: u32 = 1 << 2;
pub const ACTION_INSERT_TEXT: u32 = 1 << 3;
pub const ACTION_HAPTIC: u32 = 1 << 4;

/// Eventos, con el valor de `GloboEvent` en globo.h.
pub const EVENT_APPEAR: u32 = 0;
pub const EVENT_CAPTURE_STARTED: u32 = 1;
pub const EVENT_CAPTURE_FAILED: u32 = 2;
pub const EVENT_TAP_PAUSE: u32 = 3;
pub const EVENT_TAP_RESUME: u32 = 4;
pub const EVENT_AUTO_STOP: u32 = 5;
pub const EVENT_TRANSCRIPT_READY: u32 = 6;
pub const EVENT_TRANSCRIPT_EMPTY: u32 = 7;
pub const EVENT_TRANSCRIPT_FAILED: u32 = 8;
pub const EVENT_DISAPPEAR: u32 = 9;

/// Máquina de estados del teclado.
pub struct GloboMachine {
    state: u32,
    auto_start: bool,
}

impl GloboMachine {
    pub fn new(auto_start: bool) -> Self {
        Self {
            state: STATE_IDLE,
            auto_start,
        }
    }

    pub fn state(&self) -> u32 {
        self.state
    }

    /// Aplica el evento y devuelve la máscara de acciones; lo que no toca, no cambia nada.
    pub fn handle(&mut self, event: u32) -> u32 {
        match (self.state, event) {
            (STATE_IDLE | STATE_PAUSED | STATE_ERROR, EVENT_APPEAR) if self.auto_start => {
                self.state = STATE_STARTING;
                ACTION_START_CAPTURE
            }
            (STATE_IDLE | STATE_PAUSED | STATE_ERROR, EVENT_TAP_RESUME) => {
                self.state = STATE_STARTING;
                ACTION_START_CAPTURE
            }
            (STATE_STARTING, EVENT_CAPTURE_STARTED) => {
                self.state = STATE_RECORDING;
                ACTION_HAPTIC
            }
            (STATE_STARTING | STATE_RECORDING, EVENT_CAPTURE_FAILED) => {
                self.state = STATE_ERROR;
                ACTION_DISCARD
            }
            (STATE_STARTING, EVENT_TAP_PAUSE) => {
                // Todavía no había audio: se cierra el micro y se queda en pausa.
                self.state = STATE_PAUSED;
                ACTION_DISCARD
            }
            (STATE_RECORDING, EVENT_TAP_PAUSE | EVENT_AUTO_STOP) => {
                // Pausar es esto: cerrar el micro y dejar que el reconocedor termine de
                // escribir lo último. No se cambia de teclado.
                self.state = STATE_FINISHING;
                ACTION_STOP_CAPTURE
            }
            (STATE_FINISHING, EVENT_TRANSCRIPT_READY | EVENT_TRANSCRIPT_EMPTY) => {
                // El texto ya está escrito desde que cada tramo se hizo final.
                self.state = STATE_PAUSED;
                ACTION_NONE
            }
            (STATE_FINISHING, EVENT_TRANSCRIPT_FAILED) => {
                self.state = STATE_ERROR;
                ACTION_NONE
            }
            (STATE_STARTING | STATE_RECORDING | STATE_FINISHING, EVENT_DISAPPEAR) => {
                // Se escribe lo que quede en la línea provisional (aún hay proxy) y se tira
                // el resto: el teclado ya no está.
                self.state = STATE_IDLE;
                ACTION_INSERT_TEXT | ACTION_DISCARD
            }
            // Incluye aparecer sin auto_start, pausar en reposo y desaparecer ya en reposo,
            // en pausa o tras un fallo: no hace nada.
            _ => ACTION_NONE,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const STATES: [u32; 6] = [
        STATE_IDLE,
        STATE_STARTING,
        STATE_RECORDING,
        STATE_FINISHING,
        STATE_PAUSED,
        STATE_ERROR,
    ];
    const EVENTS: [u32; 10] = [
        EVENT_APPEAR,
        EVENT_CAPTURE_STARTED,
        EVENT_CAPTURE_FAILED,
        EVENT_TAP_PAUSE,
        EVENT_TAP_RESUME,
        EVENT_AUTO_STOP,
        EVENT_TRANSCRIPT_READY,
        EVENT_TRANSCRIPT_EMPTY,
        EVENT_TRANSCRIPT_FAILED,
        EVENT_DISAPPEAR,
    ];

    /// La tabla de la especificación, escrita aparte para poder compararla.
    fn expected(state: u32, event: u32, auto_start: bool) -> (u32, u32) {
        match (state, event) {
            (STATE_IDLE | STATE_PAUSED | STATE_ERROR, EVENT_APPEAR) if auto_start => {
                (STATE_STARTING, ACTION_START_CAPTURE)
            }
            (STATE_IDLE | STATE_PAUSED | STATE_ERROR, EVENT_TAP_RESUME) => {
                (STATE_STARTING, ACTION_START_CAPTURE)
            }
            (STATE_STARTING, EVENT_CAPTURE_STARTED) => (STATE_RECORDING, ACTION_HAPTIC),
            (STATE_STARTING | STATE_RECORDING, EVENT_CAPTURE_FAILED) => {
                (STATE_ERROR, ACTION_DISCARD)
            }
            (STATE_STARTING, EVENT_TAP_PAUSE) => (STATE_PAUSED, ACTION_DISCARD),
            (STATE_RECORDING, EVENT_TAP_PAUSE | EVENT_AUTO_STOP) => {
                (STATE_FINISHING, ACTION_STOP_CAPTURE)
            }
            (STATE_FINISHING, EVENT_TRANSCRIPT_READY | EVENT_TRANSCRIPT_EMPTY) => {
                (STATE_PAUSED, ACTION_NONE)
            }
            (STATE_FINISHING, EVENT_TRANSCRIPT_FAILED) => (STATE_ERROR, ACTION_NONE),
            (STATE_STARTING | STATE_RECORDING | STATE_FINISHING, EVENT_DISAPPEAR) => {
                (STATE_IDLE, ACTION_INSERT_TEXT | ACTION_DISCARD)
            }
            _ => (state, ACTION_NONE),
        }
    }

    fn machine(state: u32, auto_start: bool) -> GloboMachine {
        let mut machine = GloboMachine::new(auto_start);
        machine.state = state;
        machine
    }

    #[test]
    fn the_whole_table_holds_for_every_state_and_event() {
        for state in STATES {
            for event in EVENTS {
                for auto_start in [true, false] {
                    let mut subject = machine(state, auto_start);
                    let actions = subject.handle(event);
                    let (want_state, want_actions) = expected(state, event, auto_start);
                    assert_eq!(
                        (subject.state(), actions),
                        (want_state, want_actions),
                        "estado {state}, evento {event}, auto_start {auto_start}"
                    );
                }
            }
        }
    }

    #[test]
    fn unknown_events_change_nothing() {
        for state in STATES {
            for event in [10_u32, 11, 99, u32::MAX] {
                let mut subject = machine(state, true);
                assert_eq!(subject.handle(event), ACTION_NONE, "evento {event}");
                assert_eq!(subject.state(), state, "evento {event}");
            }
        }
    }

    #[test]
    fn values_match_globo_h() {
        assert_eq!(
            [
                STATE_IDLE,
                STATE_STARTING,
                STATE_RECORDING,
                STATE_FINISHING,
                STATE_PAUSED,
                STATE_ERROR
            ],
            [0, 1, 2, 3, 4, 5]
        );
        assert_eq!(
            [
                ACTION_NONE,
                ACTION_START_CAPTURE,
                ACTION_STOP_CAPTURE,
                ACTION_DISCARD,
                ACTION_INSERT_TEXT,
                ACTION_HAPTIC,
            ],
            [0, 1, 2, 4, 8, 16]
        );
        assert_eq!(
            [
                EVENT_APPEAR,
                EVENT_CAPTURE_STARTED,
                EVENT_CAPTURE_FAILED,
                EVENT_TAP_PAUSE,
                EVENT_TAP_RESUME,
                EVENT_AUTO_STOP,
                EVENT_TRANSCRIPT_READY,
                EVENT_TRANSCRIPT_EMPTY,
                EVENT_TRANSCRIPT_FAILED,
                EVENT_DISAPPEAR,
            ],
            [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
        );
    }

    #[test]
    fn dictation_pauses_and_resumes_in_the_same_keyboard() {
        let mut subject = GloboMachine::new(true);
        assert_eq!(subject.handle(EVENT_APPEAR), ACTION_START_CAPTURE);
        assert_eq!(subject.state(), STATE_STARTING);
        assert_eq!(subject.handle(EVENT_CAPTURE_STARTED), ACTION_HAPTIC);
        assert_eq!(subject.state(), STATE_RECORDING);
        // Pausa: ni INSERT_TEXT ni SWITCH_KEYBOARD; el texto se escribe tramo a tramo.
        assert_eq!(subject.handle(EVENT_TAP_PAUSE), ACTION_STOP_CAPTURE);
        assert_eq!(subject.state(), STATE_FINISHING);
        assert_eq!(subject.handle(EVENT_TRANSCRIPT_READY), ACTION_NONE);
        assert_eq!(subject.state(), STATE_PAUSED);
        // Seguir dictando: otra captura en el mismo teclado.
        assert_eq!(subject.handle(EVENT_TAP_RESUME), ACTION_START_CAPTURE);
        assert_eq!(subject.state(), STATE_STARTING);
        assert_eq!(subject.handle(EVENT_CAPTURE_STARTED), ACTION_HAPTIC);
        assert_eq!(subject.handle(EVENT_TAP_PAUSE), ACTION_STOP_CAPTURE);
        assert_eq!(subject.handle(EVENT_TRANSCRIPT_EMPTY), ACTION_NONE);
        assert_eq!(subject.state(), STATE_PAUSED);
    }

    #[test]
    fn silence_pauses_instead_of_leaving_the_keyboard() {
        for silence in [EVENT_AUTO_STOP, EVENT_TAP_PAUSE] {
            let mut subject = GloboMachine::new(true);
            subject.handle(EVENT_APPEAR);
            subject.handle(EVENT_CAPTURE_STARTED);
            assert_eq!(subject.handle(silence), ACTION_STOP_CAPTURE);
            assert_eq!(subject.state(), STATE_FINISHING);
            subject.handle(EVENT_TRANSCRIPT_READY);
            assert_eq!(subject.state(), STATE_PAUSED);
        }
    }

    #[test]
    fn leaving_while_recording_writes_what_is_left() {
        let mut subject = GloboMachine::new(true);
        subject.handle(EVENT_APPEAR);
        subject.handle(EVENT_CAPTURE_STARTED);
        assert_eq!(
            subject.handle(EVENT_DISAPPEAR),
            ACTION_INSERT_TEXT | ACTION_DISCARD
        );
        assert_eq!(subject.state(), STATE_IDLE);
        // Ya en reposo, desaparecer no hace nada.
        assert_eq!(subject.handle(EVENT_DISAPPEAR), ACTION_NONE);
        assert_eq!(subject.state(), STATE_IDLE);
    }

    #[test]
    fn no_auto_start_waits_for_the_button() {
        let mut subject = GloboMachine::new(false);
        assert_eq!(subject.handle(EVENT_APPEAR), ACTION_NONE);
        assert_eq!(subject.state(), STATE_IDLE);
        assert_eq!(subject.handle(EVENT_TAP_RESUME), ACTION_START_CAPTURE);
        assert_eq!(subject.state(), STATE_STARTING);
    }

    #[test]
    fn pause_before_the_first_buffer_only_closes_the_mic() {
        let mut subject = GloboMachine::new(true);
        subject.handle(EVENT_APPEAR);
        assert_eq!(subject.handle(EVENT_TAP_PAUSE), ACTION_DISCARD);
        assert_eq!(subject.state(), STATE_PAUSED);
        assert_eq!(subject.handle(EVENT_TAP_RESUME), ACTION_START_CAPTURE);
    }

    #[test]
    fn failure_leads_to_error_and_a_new_dictation() {
        let mut subject = GloboMachine::new(true);
        subject.handle(EVENT_APPEAR);
        assert_eq!(subject.handle(EVENT_CAPTURE_FAILED), ACTION_DISCARD);
        assert_eq!(subject.state(), STATE_ERROR);
        assert_eq!(subject.handle(EVENT_TAP_RESUME), ACTION_START_CAPTURE);
        assert_eq!(subject.state(), STATE_STARTING);
        // Un fallo al terminar la transcripción tampoco deja sin salida.
        subject.handle(EVENT_CAPTURE_STARTED);
        subject.handle(EVENT_TAP_PAUSE);
        assert_eq!(subject.handle(EVENT_TRANSCRIPT_FAILED), ACTION_NONE);
        assert_eq!(subject.state(), STATE_ERROR);
    }
}
