// machine.rs: máquina de estados del teclado.
// La tabla de transiciones está en docs/SPEC.md, «Máquina de estados (`GloboMachine`)».

/// Estados, con el valor de `GloboState` en globo.h.
pub const STATE_IDLE: u32 = 0;
pub const STATE_STARTING: u32 = 1;
pub const STATE_RECORDING: u32 = 2;
pub const STATE_FINISHING: u32 = 3;
pub const STATE_ERROR: u32 = 4;

/// Acciones, con el valor de `GLOBO_ACTION_*` en globo.h.
pub const ACTION_NONE: u32 = 0;
pub const ACTION_START_CAPTURE: u32 = 1 << 0;
pub const ACTION_STOP_CAPTURE: u32 = 1 << 1;
pub const ACTION_DISCARD: u32 = 1 << 2;
pub const ACTION_INSERT_TEXT: u32 = 1 << 3;
pub const ACTION_SWITCH_KEYBOARD: u32 = 1 << 4;
pub const ACTION_HAPTIC: u32 = 1 << 5;

/// Eventos, con el valor de `GloboEvent` en globo.h.
pub const EVENT_APPEAR: u32 = 0;
pub const EVENT_CAPTURE_STARTED: u32 = 1;
pub const EVENT_CAPTURE_FAILED: u32 = 2;
pub const EVENT_TAP_DONE: u32 = 3;
pub const EVENT_TAP_CANCEL: u32 = 4;
pub const EVENT_TAP_DICTATE: u32 = 5;
pub const EVENT_AUTO_STOP: u32 = 6;
pub const EVENT_TRANSCRIPT_READY: u32 = 7;
pub const EVENT_TRANSCRIPT_EMPTY: u32 = 8;
pub const EVENT_TRANSCRIPT_FAILED: u32 = 9;
pub const EVENT_DISAPPEAR: u32 = 10;

/// Máquina de estados del teclado.
pub struct GloboMachine {
    state: u32,
    auto_start: bool,
    return_after_insert: bool,
}

impl GloboMachine {
    pub fn new(auto_start: bool, return_after_insert: bool) -> Self {
        Self {
            state: STATE_IDLE,
            auto_start,
            return_after_insert,
        }
    }

    pub fn state(&self) -> u32 {
        self.state
    }

    /// Aplica el evento y devuelve la máscara de acciones; lo que no toca, no cambia nada.
    pub fn handle(&mut self, event: u32) -> u32 {
        let switch = if self.return_after_insert {
            ACTION_SWITCH_KEYBOARD
        } else {
            ACTION_NONE
        };
        match (self.state, event) {
            (STATE_IDLE | STATE_ERROR, EVENT_APPEAR) => {
                if self.auto_start {
                    self.state = STATE_STARTING;
                    ACTION_START_CAPTURE
                } else {
                    ACTION_NONE
                }
            }
            (STATE_IDLE | STATE_ERROR, EVENT_TAP_DICTATE) => {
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
            (STATE_STARTING, EVENT_TAP_DONE) => {
                // Todavía no había audio: se tira lo grabado.
                self.state = STATE_IDLE;
                ACTION_DISCARD
            }
            (STATE_RECORDING, EVENT_TAP_DONE | EVENT_AUTO_STOP) => {
                self.state = STATE_FINISHING;
                ACTION_STOP_CAPTURE
            }
            (STATE_STARTING | STATE_RECORDING | STATE_FINISHING, EVENT_TAP_CANCEL) => {
                self.state = STATE_IDLE;
                ACTION_DISCARD | switch
            }
            (STATE_IDLE | STATE_ERROR, EVENT_TAP_CANCEL) => {
                // Cancelar en reposo (o tras un error) deja el teclado en reposo.
                self.state = STATE_IDLE;
                switch
            }
            (STATE_FINISHING, EVENT_TRANSCRIPT_READY) => {
                self.state = STATE_IDLE;
                ACTION_INSERT_TEXT | switch
            }
            (STATE_FINISHING, EVENT_TRANSCRIPT_EMPTY) => {
                self.state = STATE_IDLE;
                ACTION_NONE
            }
            (STATE_FINISHING, EVENT_TRANSCRIPT_FAILED) => {
                self.state = STATE_ERROR;
                ACTION_NONE
            }
            (STATE_STARTING | STATE_RECORDING | STATE_FINISHING, EVENT_DISAPPEAR) => {
                self.state = STATE_IDLE;
                ACTION_DISCARD
            }
            // Incluye DISAPPEAR en reposo o error, que no hace nada.
            _ => ACTION_NONE,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const STATES: [u32; 5] = [
        STATE_IDLE,
        STATE_STARTING,
        STATE_RECORDING,
        STATE_FINISHING,
        STATE_ERROR,
    ];
    const EVENTS: [u32; 11] = [
        EVENT_APPEAR,
        EVENT_CAPTURE_STARTED,
        EVENT_CAPTURE_FAILED,
        EVENT_TAP_DONE,
        EVENT_TAP_CANCEL,
        EVENT_TAP_DICTATE,
        EVENT_AUTO_STOP,
        EVENT_TRANSCRIPT_READY,
        EVENT_TRANSCRIPT_EMPTY,
        EVENT_TRANSCRIPT_FAILED,
        EVENT_DISAPPEAR,
    ];

    /// La tabla de la especificación, escrita aparte para poder compararla.
    fn expected(state: u32, event: u32, auto_start: bool, return_after_insert: bool) -> (u32, u32) {
        let switch = if return_after_insert {
            ACTION_SWITCH_KEYBOARD
        } else {
            ACTION_NONE
        };
        match (state, event) {
            (STATE_IDLE | STATE_ERROR, EVENT_APPEAR) if auto_start => {
                (STATE_STARTING, ACTION_START_CAPTURE)
            }
            (STATE_IDLE | STATE_ERROR, EVENT_APPEAR) => (state, ACTION_NONE),
            (STATE_IDLE | STATE_ERROR, EVENT_TAP_DICTATE) => (STATE_STARTING, ACTION_START_CAPTURE),
            (STATE_STARTING, EVENT_CAPTURE_STARTED) => (STATE_RECORDING, ACTION_HAPTIC),
            (STATE_STARTING | STATE_RECORDING, EVENT_CAPTURE_FAILED) => {
                (STATE_ERROR, ACTION_DISCARD)
            }
            (STATE_STARTING, EVENT_TAP_DONE) => (STATE_IDLE, ACTION_DISCARD),
            (STATE_RECORDING, EVENT_TAP_DONE | EVENT_AUTO_STOP) => {
                (STATE_FINISHING, ACTION_STOP_CAPTURE)
            }
            (STATE_STARTING | STATE_RECORDING | STATE_FINISHING, EVENT_TAP_CANCEL) => {
                (STATE_IDLE, ACTION_DISCARD | switch)
            }
            (STATE_IDLE | STATE_ERROR, EVENT_TAP_CANCEL) => (STATE_IDLE, switch),
            (STATE_FINISHING, EVENT_TRANSCRIPT_READY) => (STATE_IDLE, ACTION_INSERT_TEXT | switch),
            (STATE_FINISHING, EVENT_TRANSCRIPT_EMPTY) => (STATE_IDLE, ACTION_NONE),
            (STATE_FINISHING, EVENT_TRANSCRIPT_FAILED) => (STATE_ERROR, ACTION_NONE),
            (STATE_STARTING | STATE_RECORDING | STATE_FINISHING, EVENT_DISAPPEAR) => {
                (STATE_IDLE, ACTION_DISCARD)
            }
            (STATE_IDLE | STATE_ERROR, EVENT_DISAPPEAR) => (state, ACTION_NONE),
            _ => (state, ACTION_NONE),
        }
    }

    fn machine(state: u32, auto_start: bool, return_after_insert: bool) -> GloboMachine {
        let mut machine = GloboMachine::new(auto_start, return_after_insert);
        machine.state = state;
        machine
    }

    #[test]
    fn the_whole_table_holds_for_every_state_and_event() {
        for state in STATES {
            for event in EVENTS {
                for auto_start in [true, false] {
                    for return_after_insert in [true, false] {
                        let mut subject = machine(state, auto_start, return_after_insert);
                        let actions = subject.handle(event);
                        let (want_state, want_actions) =
                            expected(state, event, auto_start, return_after_insert);
                        assert_eq!(
                            (subject.state(), actions),
                            (want_state, want_actions),
                            "estado {state}, evento {event}, auto_start {auto_start}, \
                             return_after_insert {return_after_insert}"
                        );
                    }
                }
            }
        }
    }

    #[test]
    fn unknown_events_change_nothing() {
        for state in STATES {
            for event in [11_u32, 12, 99, u32::MAX] {
                let mut subject = machine(state, true, true);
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
                STATE_ERROR
            ],
            [0, 1, 2, 3, 4]
        );
        assert_eq!(
            [
                ACTION_NONE,
                ACTION_START_CAPTURE,
                ACTION_STOP_CAPTURE,
                ACTION_DISCARD,
                ACTION_INSERT_TEXT,
                ACTION_SWITCH_KEYBOARD,
                ACTION_HAPTIC,
            ],
            [0, 1, 2, 4, 8, 16, 32]
        );
        assert_eq!(
            [
                EVENT_APPEAR,
                EVENT_CAPTURE_STARTED,
                EVENT_CAPTURE_FAILED,
                EVENT_TAP_DONE,
                EVENT_TAP_CANCEL,
                EVENT_TAP_DICTATE,
                EVENT_AUTO_STOP,
                EVENT_TRANSCRIPT_READY,
                EVENT_TRANSCRIPT_EMPTY,
                EVENT_TRANSCRIPT_FAILED,
                EVENT_DISAPPEAR,
            ],
            [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
        );
    }

    #[test]
    fn dictation_from_start_to_insert() {
        let mut subject = GloboMachine::new(true, true);
        assert_eq!(subject.handle(EVENT_APPEAR), ACTION_START_CAPTURE);
        assert_eq!(subject.state(), STATE_STARTING);
        assert_eq!(subject.handle(EVENT_CAPTURE_STARTED), ACTION_HAPTIC);
        assert_eq!(subject.state(), STATE_RECORDING);
        assert_eq!(subject.handle(EVENT_AUTO_STOP), ACTION_STOP_CAPTURE);
        assert_eq!(subject.state(), STATE_FINISHING);
        assert_eq!(
            subject.handle(EVENT_TRANSCRIPT_READY),
            ACTION_INSERT_TEXT | ACTION_SWITCH_KEYBOARD
        );
        assert_eq!(subject.state(), STATE_IDLE);
    }

    #[test]
    fn returning_to_the_previous_keyboard_is_optional() {
        let mut subject = GloboMachine::new(true, false);
        subject.handle(EVENT_APPEAR);
        subject.handle(EVENT_CAPTURE_STARTED);
        subject.handle(EVENT_TAP_CANCEL);
        assert_eq!(subject.state(), STATE_IDLE);
        subject.handle(EVENT_TAP_DICTATE);
        subject.handle(EVENT_CAPTURE_STARTED);
        subject.handle(EVENT_TAP_DONE);
        assert_eq!(subject.handle(EVENT_TRANSCRIPT_READY), ACTION_INSERT_TEXT);
    }

    #[test]
    fn cancel_in_idle_only_switches() {
        let mut subject = GloboMachine::new(true, true);
        assert_eq!(subject.handle(EVENT_TAP_CANCEL), ACTION_SWITCH_KEYBOARD);
        assert_eq!(subject.state(), STATE_IDLE);

        let mut without = GloboMachine::new(true, false);
        assert_eq!(without.handle(EVENT_TAP_CANCEL), ACTION_NONE);
    }

    #[test]
    fn cancel_leaves_the_error_state() {
        let mut subject = machine(STATE_ERROR, true, true);
        assert_eq!(subject.handle(EVENT_TAP_CANCEL), ACTION_SWITCH_KEYBOARD);
        assert_eq!(subject.state(), STATE_IDLE);

        let mut without = machine(STATE_ERROR, true, false);
        assert_eq!(without.handle(EVENT_TAP_CANCEL), ACTION_NONE);
        assert_eq!(without.state(), STATE_IDLE);
    }

    #[test]
    fn failure_leads_to_error_and_a_new_dictation() {
        let mut subject = GloboMachine::new(true, true);
        subject.handle(EVENT_APPEAR);
        assert_eq!(subject.handle(EVENT_CAPTURE_FAILED), ACTION_DISCARD);
        assert_eq!(subject.state(), STATE_ERROR);
        assert_eq!(subject.handle(EVENT_TAP_DICTATE), ACTION_START_CAPTURE);
        assert_eq!(subject.state(), STATE_STARTING);
    }

    #[test]
    fn disappear_discards_while_recording() {
        let mut subject = GloboMachine::new(true, true);
        subject.handle(EVENT_APPEAR);
        subject.handle(EVENT_CAPTURE_STARTED);
        assert_eq!(subject.handle(EVENT_DISAPPEAR), ACTION_DISCARD);
        assert_eq!(subject.state(), STATE_IDLE);
        // Ya en reposo, desaparecer no hace nada.
        assert_eq!(subject.handle(EVENT_DISAPPEAR), ACTION_NONE);
        assert_eq!(subject.state(), STATE_IDLE);
    }
}
