// format.rs: deja la transcripción lista para insertar donde está el cursor.
// Las seis reglas están en docs/SPEC.md, «Formato del texto (`globo_format`)».

/// Nombre hablado de un signo de puntuación.
struct Name {
    words: &'static [&'static str],
    mark: &'static str,
    /// «punto» y «period» solos: solo al final o ante una palabra en mayúscula.
    cap_only: bool,
}

/// Nombres en español, de más largo a más corto.
const ES: &[Name] = &[
    Name {
        words: &["punto", "y", "aparte"],
        mark: ".\n",
        cap_only: false,
    },
    Name {
        words: &["punto", "y", "seguido"],
        mark: ".",
        cap_only: false,
    },
    Name {
        words: &["punto", "y", "coma"],
        mark: ";",
        cap_only: false,
    },
    Name {
        words: &["punto", "final"],
        mark: ".",
        cap_only: false,
    },
    Name {
        words: &["signo", "de", "interrogación"],
        mark: "?",
        cap_only: false,
    },
    Name {
        words: &["signo", "de", "exclamación"],
        mark: "!",
        cap_only: false,
    },
    Name {
        words: &["abrir", "interrogación"],
        mark: "¿",
        cap_only: false,
    },
    Name {
        words: &["cerrar", "interrogación"],
        mark: "?",
        cap_only: false,
    },
    Name {
        words: &["abrir", "exclamación"],
        mark: "¡",
        cap_only: false,
    },
    Name {
        words: &["cerrar", "exclamación"],
        mark: "!",
        cap_only: false,
    },
    Name {
        words: &["abrir", "comillas"],
        mark: "«",
        cap_only: false,
    },
    Name {
        words: &["cerrar", "comillas"],
        mark: "»",
        cap_only: false,
    },
    Name {
        words: &["abrir", "paréntesis"],
        mark: "(",
        cap_only: false,
    },
    Name {
        words: &["cerrar", "paréntesis"],
        mark: ")",
        cap_only: false,
    },
    Name {
        words: &["puntos", "suspensivos"],
        mark: "…",
        cap_only: false,
    },
    Name {
        words: &["dos", "puntos"],
        mark: ":",
        cap_only: false,
    },
    Name {
        words: &["nueva", "línea"],
        mark: "\n",
        cap_only: false,
    },
    Name {
        words: &["nuevo", "párrafo"],
        mark: "\n\n",
        cap_only: false,
    },
    Name {
        words: &["guion", "bajo"],
        mark: "_",
        cap_only: false,
    },
    Name {
        words: &["guión", "bajo"],
        mark: "_",
        cap_only: false,
    },
    Name {
        words: &["coma"],
        mark: ",",
        cap_only: false,
    },
    Name {
        words: &["punto"],
        mark: ".",
        cap_only: true,
    },
    Name {
        words: &["guion"],
        mark: "-",
        cap_only: false,
    },
    Name {
        words: &["guión"],
        mark: "-",
        cap_only: false,
    },
];

/// Nombres en inglés, de más largo a más corto.
const EN: &[Name] = &[
    Name {
        words: &["exclamation", "point"],
        mark: "!",
        cap_only: false,
    },
    Name {
        words: &["exclamation", "mark"],
        mark: "!",
        cap_only: false,
    },
    Name {
        words: &["question", "mark"],
        mark: "?",
        cap_only: false,
    },
    Name {
        words: &["open", "quote"],
        mark: "“",
        cap_only: false,
    },
    Name {
        words: &["close", "quote"],
        mark: "”",
        cap_only: false,
    },
    Name {
        words: &["open", "paren"],
        mark: "(",
        cap_only: false,
    },
    Name {
        words: &["close", "paren"],
        mark: ")",
        cap_only: false,
    },
    Name {
        words: &["full", "stop"],
        mark: ".",
        cap_only: false,
    },
    Name {
        words: &["new", "line"],
        mark: "\n",
        cap_only: false,
    },
    Name {
        words: &["new", "paragraph"],
        mark: "\n\n",
        cap_only: false,
    },
    Name {
        words: &["comma"],
        mark: ",",
        cap_only: false,
    },
    Name {
        words: &["period"],
        mark: ".",
        cap_only: true,
    },
    Name {
        words: &["colon"],
        mark: ":",
        cap_only: false,
    },
    Name {
        words: &["semicolon"],
        mark: ";",
        cap_only: false,
    },
    Name {
        words: &["ellipsis"],
        mark: "…",
        cap_only: false,
    },
    Name {
        words: &["dash"],
        mark: "—",
        cap_only: false,
    },
    Name {
        words: &["hyphen"],
        mark: "-",
        cap_only: false,
    },
    Name {
        words: &["underscore"],
        mark: "_",
        cap_only: false,
    },
];

/// Artículos, posesivos y demostrativos: delante de un nombre, es prosa.
const STOP_BEFORE: &[&str] = &[
    // español
    "el", "la", "lo", "los", "las", "un", "una", "unos", "unas", "del", "al", "mi", "mis", "tu",
    "tus", "su", "sus", "nuestro", "nuestra", "nuestros", "nuestras", "este", "esta", "estos",
    "estas", "ese", "esa", "esos", "esas", "aquel", "aquella", "aquellos", "aquellas",
    // inglés
    "the", "a", "an", "my", "your", "his", "her", "its", "our", "their", "this", "that", "these",
    "those",
];

/// Números escritos con letras: entre dos de ellos, «coma» y «punto» son decimales.
const NUMBER_WORDS: &[&str] = &[
    // español
    "cero",
    "uno",
    "dos",
    "tres",
    "cuatro",
    "cinco",
    "seis",
    "siete",
    "ocho",
    "nueve",
    "diez",
    "once",
    "doce",
    "trece",
    "catorce",
    "quince",
    "dieciséis",
    "dieciseis",
    "diecisiete",
    "dieciocho",
    "diecinueve",
    "veinte",
    "treinta",
    "cuarenta",
    "cincuenta",
    "sesenta",
    "setenta",
    "ochenta",
    "noventa",
    "cien",
    "ciento",
    "mil",
    // inglés
    "zero",
    "one",
    "two",
    "three",
    "four",
    "five",
    "six",
    "seven",
    "eight",
    "nine",
    "ten",
    "eleven",
    "twelve",
    "thirteen",
    "fourteen",
    "fifteen",
    "sixteen",
    "seventeen",
    "eighteen",
    "nineteen",
    "twenty",
    "thirty",
    "forty",
    "fifty",
    "sixty",
    "seventy",
    "eighty",
    "ninety",
    "hundred",
    "thousand",
];

/// Deja la transcripción lista para insertar entre `context_before` y `context_after`.
pub fn format(
    transcript: &str,
    language: &str,
    context_before: &str,
    context_after: &str,
    spoken_punctuation: bool,
) -> String {
    let mut text = clean_whitespace(transcript);

    // Regla 2: puntuación hablada y repaso de espacios y mayúsculas que deja.
    if spoken_punctuation && let Some(names) = names_for(language) {
        text = tidy(&convert_spoken(&text, names));
    }

    // Regla 3: mayúscula inicial solo al principio de una frase.
    if at_sentence_start(context_before) {
        text = capitalize_first(&text);
    }

    // Regla 4: espacio delante.
    if needs_leading_space(context_before, &text) {
        text.insert(0, ' ');
    }

    // Regla 5: espacio detrás.
    if needs_trailing_space(&text, context_after) {
        text.push(' ');
    }

    // Regla 6: si no queda nada que insertar, nada.
    if !text.chars().any(char::is_alphanumeric) {
        return String::new();
    }
    text
}

/// Términos propios, ya formateado el texto: Apple escribe «quod» o «citius» donde va
/// «Quod» o «CiTIUS». `vocabulary` trae una línea por término, «de=cómo se escribe» o solo
/// «Palabra», que únicamente arregla las mayúsculas. El término puede tener varias palabras
/// («t3 code=T3 Code», «dev machine=dev-machine»). Se mira sin distinguir mayúsculas y solo
/// palabras enteras, gana el término más largo y una línea vacía o sin nada a la derecha no
/// hace nada.
pub fn replace_terms(text: &str, vocabulary: &str) -> String {
    let terms = parse_terms(vocabulary);
    if terms.is_empty() || text.is_empty() {
        return text.to_string();
    }
    let chunks = chunks(text);
    let words: Vec<usize> = chunks
        .iter()
        .enumerate()
        .filter(|(_, chunk)| matches!(chunk, Chunk::Word(_)))
        .map(|(index, _)| index)
        .collect();
    let mut out = String::with_capacity(text.len());
    let mut chunk_index = 0;
    let mut word_index = 0;

    while chunk_index < chunks.len() {
        if word_index < words.len() && words[word_index] == chunk_index {
            let hit = terms
                .iter()
                .find(|term| matches_term(&chunks, &words, word_index, term));
            if let Some(term) = hit {
                out.push_str(&term.to);
                // Se salta las palabras del término y lo que las separaba.
                chunk_index = words[word_index + term.words.len() - 1] + 1;
                word_index += term.words.len();
                continue;
            }
            word_index += 1;
        }
        match &chunks[chunk_index] {
            Chunk::Word(part) | Chunk::Gap(part) => out.push_str(part),
        }
        chunk_index += 1;
    }
    out
}

/// Un término propio: las palabras que se buscan y cómo se escribe.
struct Term {
    /// Palabras del término, ya en minúsculas.
    words: Vec<String>,
    /// Lo que había entre cada palabra y la siguiente en la lista; una menos que `words`.
    gaps: Vec<String>,
    /// Cómo se escribe.
    to: String,
}

/// Términos de la lista, el más largo primero, y el primero que llega manda.
fn parse_terms(vocabulary: &str) -> Vec<Term> {
    let mut terms: Vec<Term> = Vec::new();
    for line in vocabulary.lines() {
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let (from, to) = match line.split_once('=') {
            Some((from, to)) => (from.trim(), to.trim()),
            None => (line, line),
        };
        if from.is_empty() || to.is_empty() {
            continue;
        }
        let term = split_term(from, to);
        if term.words.is_empty() {
            continue;
        }
        // Dos líneas para el mismo término no se pisan: la primera manda.
        let repeated = terms
            .iter()
            .any(|known| known.words == term.words && known.gaps == term.gaps);
        if !repeated {
            terms.push(term);
        }
    }
    // Lo más largo primero: «t3 code» gana a «t3». El orden de la lista manda entre iguales.
    terms.sort_by_key(|term| std::cmp::Reverse(term.words.len()));
    terms
}

/// Parte «de=cómo se escribe» en palabras y en lo que las separaba.
fn split_term(from: &str, to: &str) -> Term {
    let mut words: Vec<String> = Vec::new();
    let mut gaps: Vec<String> = Vec::new();
    let mut word = String::new();
    let mut gap = String::new();
    for character in from.chars() {
        if character.is_alphanumeric() {
            if !gap.is_empty() && !words.is_empty() {
                gaps.push(std::mem::take(&mut gap));
            }
            gap.clear();
            word.extend(character.to_lowercase());
        } else {
            if !word.is_empty() {
                words.push(std::mem::take(&mut word));
            }
            gap.push(character);
        }
    }
    if !word.is_empty() {
        words.push(word);
    }
    // La cola de signos de una línea rota no cuenta como hueco.
    gaps.truncate(words.len().saturating_sub(1));
    Term {
        words,
        gaps,
        to: to.to_string(),
    }
}

/// El texto en palabras y en lo que las separa, para casar términos de varias palabras.
enum Chunk<'a> {
    Word(&'a str),
    Gap(&'a str),
}

fn chunks(text: &str) -> Vec<Chunk<'_>> {
    let mut out = Vec::new();
    let mut start = 0;
    let mut word: Option<bool> = None;
    for (index, character) in text.char_indices() {
        let is_word = character.is_alphanumeric();
        match word {
            None => {
                word = Some(is_word);
                start = index;
            }
            Some(previous) if previous != is_word => {
                out.push(chunk(previous, &text[start..index]));
                word = Some(is_word);
                start = index;
            }
            Some(_) => {}
        }
    }
    if let Some(previous) = word {
        out.push(chunk(previous, &text[start..]));
    }
    out
}

fn chunk(word: bool, part: &str) -> Chunk<'_> {
    if word {
        Chunk::Word(part)
    } else {
        Chunk::Gap(part)
    }
}

/// ¿El término empieza en la palabra `start`, entero y palabra a palabra?
fn matches_term(chunks: &[Chunk], words: &[usize], start: usize, term: &Term) -> bool {
    let count = term.words.len();
    if count == 0 || start + count > words.len() {
        return false;
    }
    for (offset, wanted) in term.words.iter().enumerate() {
        let Chunk::Word(word) = &chunks[words[start + offset]] else {
            return false;
        };
        if word.to_lowercase() != *wanted {
            return false;
        }
        if offset > 0 {
            let Chunk::Gap(seen) = &chunks[words[start + offset - 1] + 1] else {
                return false;
            };
            if !gap_matches(&term.gaps[offset - 1], seen) {
                return false;
            }
        }
    }
    true
}

/// ¿Lo que separa dos palabras cuadra? Un hueco en blanco en la lista casa con cualquier
/// racha de espacios; un signo, solo consigo mismo.
fn gap_matches(wanted: &str, seen: &str) -> bool {
    if wanted.trim().is_empty() {
        !seen.is_empty() && seen.chars().all(char::is_whitespace)
    } else {
        seen == wanted
    }
}

/// Tabla de nombres del idioma y si hay que abrir las preguntas y exclamaciones.
#[derive(Clone, Copy)]
struct Names {
    table: &'static [Name],
    spanish: bool,
}

/// Tabla de nombres del idioma; `None` si no es español ni inglés.
fn names_for(language: &str) -> Option<Names> {
    let tag = language.trim().to_lowercase();
    if tag.starts_with("es") {
        Some(Names {
            table: ES,
            spanish: true,
        })
    } else if tag.starts_with("en") {
        Some(Names {
            table: EN,
            spanish: false,
        })
    } else {
        None
    }
}

/// ¿Es una cifra? Dígitos o un número escrito con letras.
fn is_number(word: &str) -> bool {
    if !word.is_empty() && word.chars().all(|c| c.is_ascii_digit()) {
        return true;
    }
    NUMBER_WORDS.contains(&word.to_lowercase().as_str())
}

/// Nombres que, entre dos cifras, son el separador decimal y no puntuación.
fn is_decimal_name(words: &[&str]) -> bool {
    matches!(words, ["coma"] | ["punto"] | ["comma"] | ["period"])
}

/// Regla 1: sin espacios de sobra y sin espacios pegados a un salto de línea.
fn clean_whitespace(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut pending_space = false;
    for character in text.chars() {
        if character == '\n' {
            out.push('\n');
            pending_space = false;
        } else if character.is_whitespace() {
            pending_space = !out.is_empty();
        } else {
            if pending_space && !out.ends_with('\n') {
                out.push(' ');
            }
            pending_space = false;
            out.push(character);
        }
    }
    out
}

/// Trozo de texto: los nombres y las salvaguardas se miran palabra a palabra.
enum Piece {
    Word(String),
    Punct(String),
    Space,
    Newline,
}

fn pieces(text: &str) -> Vec<Piece> {
    let mut out = Vec::new();
    let mut word = String::new();
    let mut punct = String::new();
    for character in text.chars() {
        if character == '\n' {
            flush(&mut out, &mut word, &mut punct);
            out.push(Piece::Newline);
        } else if character.is_whitespace() {
            flush(&mut out, &mut word, &mut punct);
            out.push(Piece::Space);
        } else if character.is_alphanumeric() {
            flush_punct(&mut out, &mut punct);
            word.push(character);
        } else {
            flush_word(&mut out, &mut word);
            punct.push(character);
        }
    }
    flush(&mut out, &mut word, &mut punct);
    out
}

fn flush(out: &mut Vec<Piece>, word: &mut String, punct: &mut String) {
    flush_word(out, word);
    flush_punct(out, punct);
}

fn flush_word(out: &mut Vec<Piece>, word: &mut String) {
    if !word.is_empty() {
        out.push(Piece::Word(std::mem::take(word)));
    }
}

fn flush_punct(out: &mut Vec<Piece>, punct: &mut String) {
    if !punct.is_empty() {
        out.push(Piece::Punct(std::mem::take(punct)));
    }
}

/// Qué hacer con la palabra que toca.
enum Hit {
    /// Nombre reconocido: número de palabras y signo que lo sustituye.
    Mark(usize, &'static str),
    /// La salvaguarda la deja como prosa, y las palabras que cubre también.
    Prose(usize),
    Miss,
}

/// Sustituye los nombres hablados por su signo.
fn convert_spoken(text: &str, names: Names) -> String {
    let pieces = pieces(text);
    let words: Vec<usize> = pieces
        .iter()
        .enumerate()
        .filter(|(_, piece)| matches!(piece, Piece::Word(_)))
        .map(|(index, _)| index)
        .collect();
    let mut prose = vec![false; words.len()];
    let mut out = String::with_capacity(text.len());
    let mut piece_index = 0;
    let mut word_index = 0;

    while piece_index < pieces.len() {
        if word_index < words.len() && words[word_index] == piece_index {
            if !prose[word_index] {
                match match_name(&pieces, &words, word_index, names.table) {
                    Hit::Mark(count, mark) => {
                        let mut end = words[word_index + count - 1];
                        // Absorbe la coma o el punto que el reconocedor pegó al nombre.
                        if let Some(Piece::Punct(punct)) = pieces.get(end + 1)
                            && punct.chars().all(is_replaceable)
                        {
                            end += 1;
                        }
                        if names.spanish {
                            match mark {
                                // La apertura se decide antes de cerrar la frase.
                                "?" => open_sentence(&mut out, '¿'),
                                "!" => open_sentence(&mut out, '¡'),
                                _ => {}
                            }
                        }
                        push_mark(&mut out, mark);
                        piece_index = end + 1;
                        word_index += count;
                        continue;
                    }
                    Hit::Prose(count) => {
                        let until = (word_index + count).min(prose.len());
                        for flag in &mut prose[word_index..until] {
                            *flag = true;
                        }
                    }
                    Hit::Miss => {}
                }
            }
            word_index += 1;
        }
        match &pieces[piece_index] {
            Piece::Word(text) | Piece::Punct(text) => out.push_str(text),
            Piece::Space => out.push(' '),
            Piece::Newline => out.push('\n'),
        }
        piece_index += 1;
    }
    out
}

/// Busca el nombre más largo que empiece en `start`, ya con las salvaguardas.
fn match_name(pieces: &[Piece], words: &[usize], start: usize, names: &[Name]) -> Hit {
    for name in names {
        let count = name.words.len();
        if start + count > words.len() || !matches_phrase(pieces, words, start, name.words) {
            continue;
        }
        let before = start
            .checked_sub(1)
            .and_then(|index| word_at(pieces, words[index]));
        if before.is_some_and(is_stop_word) {
            return Hit::Prose(count);
        }
        let after = words
            .get(start + count)
            .and_then(|&index| word_at(pieces, index));
        if after.is_some_and(is_de_or_of) {
            return Hit::Prose(count);
        }
        // «tres coma cinco» es un número: ahí «coma» y «punto» no son puntuación.
        if is_decimal_name(name.words)
            && before.is_some_and(is_number)
            && after.is_some_and(is_number)
        {
            return Hit::Prose(count);
        }
        if name.cap_only {
            match after {
                None => return Hit::Mark(count, name.mark),
                Some(word) if starts_uppercase(word) => return Hit::Mark(count, name.mark),
                Some(_) => return Hit::Prose(count),
            }
        }
        return Hit::Mark(count, name.mark);
    }
    Hit::Miss
}

/// ¿Las palabras de `phrase` están en `start`, separadas por un espacio cada una?
fn matches_phrase(pieces: &[Piece], words: &[usize], start: usize, phrase: &[&str]) -> bool {
    for (offset, wanted) in phrase.iter().enumerate() {
        let Some(Piece::Word(text)) = pieces.get(words[start + offset]) else {
            return false;
        };
        if text.to_lowercase() != *wanted {
            return false;
        }
        if offset + 1 < phrase.len() {
            let next = words[start + offset + 1];
            let separated = words[start + offset] + 2 == next
                && matches!(pieces.get(next - 1), Some(Piece::Space));
            if !separated {
                return false;
            }
        }
    }
    true
}

fn word_at(pieces: &[Piece], index: usize) -> Option<&str> {
    match pieces.get(index) {
        Some(Piece::Word(text)) => Some(text),
        _ => None,
    }
}

fn is_stop_word(word: &str) -> bool {
    let lower = word.to_lowercase();
    STOP_BEFORE.contains(&lower.as_str())
}

fn is_de_or_of(word: &str) -> bool {
    let lower = word.to_lowercase();
    lower == "de" || lower == "of"
}

fn starts_uppercase(word: &str) -> bool {
    word.chars().next().is_some_and(char::is_uppercase)
}

/// Coloca una marca: sin espacio delante si es de cierre, sin repetir la que ya está y
/// sustituyendo la `, . ; :` que el reconocedor hubiera dejado justo antes.
fn push_mark(out: &mut String, mark: &str) {
    let mut chars = mark.chars();
    let Some(first) = chars.next() else {
        return;
    };
    let rest = chars.as_str();
    if !is_closing(first) {
        out.push_str(mark);
        return;
    }
    let trimmed = out.trim_end_matches(' ').len();
    out.truncate(trimmed);
    let previous = out.chars().next_back();
    if previous == Some(first) {
        // Ya estaba: no se repite («hola coma coma» → «hola,»).
        out.push_str(rest);
        return;
    }
    if previous.is_some_and(is_replaceable) {
        // «Hola. Coma.» y «Vale, punto.»: la marca sustituye la que puso el
        // reconocedor, para no dejar dos seguidas.
        out.pop();
    }
    out.push_str(mark);
}

/// Signos del reconocedor que ceden su sitio a una marca hablada.
fn is_replaceable(character: char) -> bool {
    matches!(character, ',' | '.' | ';' | ':')
}

/// Abre la frase que cierra una marca hablada: «Qué tal?» → «¿Qué tal?», una sola vez.
fn open_sentence(out: &mut String, opening: char) {
    let start = sentence_start(out);
    let sentence = out[start..].trim_start();
    if sentence.contains(opening) || !sentence.chars().any(char::is_alphabetic) {
        return;
    }
    // Antes de la primera letra, pero por dentro de lo que ya la abre: «(» → «(¿».
    let at = out[start..]
        .char_indices()
        .find(|&(_, character)| !character.is_whitespace() && !is_opening(character))
        .map_or(start, |(offset, _)| start + offset);
    out.insert(at, opening);
}

/// Dónde empieza la frase que se está cerrando: tras el último `. ? ! …` o salto.
fn sentence_start(text: &str) -> usize {
    let mut start = 0;
    for (index, character) in text.char_indices() {
        if matches!(character, '.' | '?' | '!' | '…' | '\n') {
            start = index + character.len_utf8();
        }
    }
    start
}

/// Repaso de espacios y mayúsculas alrededor de la puntuación.
fn tidy(text: &str) -> String {
    let text = without_extra_spaces(text);
    let chars: Vec<char> = text.chars().collect();
    let mut out = String::with_capacity(text.len());
    let mut capital = false;

    for (index, &character) in chars.iter().enumerate() {
        if capital && character.is_alphabetic() {
            out.extend(character.to_uppercase());
            capital = false;
            continue;
        }
        if capital && !character.is_whitespace() && !is_closing(character) && !is_quote(character) {
            capital = false;
        }
        out.push(character);
        // El punto de un dominio, una URL, un correo o una versión no separa frases.
        let glued = inside_a_link(&chars, index);
        match character {
            '\n' => capital = true,
            '.' | '?' | '!' | '…' => {
                if !is_decimal(&chars, index) && !glued {
                    capital = true;
                    if needs_space_after(&chars, index) {
                        out.push(' ');
                    }
                }
            }
            ',' | ';' | ':'
                if !is_decimal(&chars, index) && !glued && needs_space_after(&chars, index) =>
            {
                out.push(' ');
            }
            _ => {}
        }
    }
    out
}

/// Extensiones que delatan un dominio. Se dejan fuera las que también son palabras
/// corrientes («no», «se», «so», «my», «me», «it», «is», «in», «us», «to», «id»), para no
/// dejar una frase sin su punto; «es» y «de» se quedan por ser las de casa.
const TLDS: &[&str] = &[
    "com", "org", "net", "edu", "gov", "mil", "int", "info", "biz", "name", "pro", "app", "dev",
    "tech", "blog", "page", "site", "store", "shop", "online", "website", "space", "cloud",
    "media", "news", "live", "email", "link", "design", "studio", "art", "bio", "io", "co", "gg",
    "sh", "fm", "md", "tv", "cc", "xyz", "es", "de", "mx", "ar", "cl", "pe", "uy", "ve", "bo",
    "py", "ec", "br", "pt", "fr", "uk", "ie", "nl", "be", "ch", "at", "fi", "dk", "pl", "cz", "gr",
    "ru", "ua", "tr", "il", "za", "ng", "ke", "ca", "au", "nz", "jp", "cn", "kr", "tw", "hk", "sg",
    "th", "vn", "ph",
];

/// ¿El signo de `index` va dentro de un dominio, una URL o un correo? Ahí no se separa ni
/// se pone mayúscula: `ppardocotos.com`, `github.com/PabloPC05`, `info@gara.bio`,
/// `https://pablo.dev`, `v4.1`.
fn inside_a_link(chars: &[char], index: usize) -> bool {
    let previous = index.checked_sub(1).and_then(|before| chars.get(before));
    let next = chars.get(index + 1);
    if !previous.is_some_and(|&c| is_link_char(c)) || !next.is_some_and(|&c| is_link_char(c)) {
        return false;
    }
    is_a_link(link_around(chars, index))
}

/// Lo que puede ir pegado dentro de un dominio, una URL o un correo.
fn is_link_char(character: char) -> bool {
    character.is_alphanumeric()
        || matches!(
            character,
            '.' | '-' | '_' | '@' | '%' | '+' | '~' | '/' | ':'
        )
}

/// El pegote que rodea a `index`, sin espacios: `https://github.com/PabloPC05`.
fn link_around(chars: &[char], index: usize) -> &[char] {
    let mut start = index;
    while start > 0 && is_link_char(chars[start - 1]) {
        start -= 1;
    }
    let mut end = index + 1;
    while end < chars.len() && is_link_char(chars[end]) {
        end += 1;
    }
    &chars[start..end]
}

/// ¿El pegote es un correo, una URL o un dominio? Sin pegote, es prosa.
fn is_a_link(link: &[char]) -> bool {
    link.contains(&'@')
        || link.contains(&'/')
        || link
            .iter()
            .rposition(|&character| character == '.')
            .is_some_and(|last| is_tld(&link[last + 1..]))
}

/// ¿La última etiqueta del pegote es una extensión conocida?
fn is_tld(label: &[char]) -> bool {
    if label.len() < 2 || label.len() > 24 || !label.iter().all(char::is_ascii_alphabetic) {
        return false;
    }
    let label: String = label.iter().flat_map(|c| c.to_lowercase()).collect();
    TLDS.contains(&label.as_str())
}

/// Quita los espacios antes de un cierre, después de una apertura y junto a un salto.
fn without_extra_spaces(text: &str) -> String {
    let chars: Vec<char> = text.chars().collect();
    let mut out = String::with_capacity(text.len());
    for (index, &character) in chars.iter().enumerate() {
        if character != ' ' {
            out.push(character);
            continue;
        }
        let next = chars[index + 1..].iter().find(|&&c| c != ' ').copied();
        let previous = out.chars().next_back();
        let drop = match next {
            None => true,
            Some(next) => is_closing(next) || is_joiner(next) || next == '\n',
        } || previous
            .is_some_and(|p| p == ' ' || is_opening(p) || is_joiner(p) || p == '\n');
        if !drop {
            out.push(' ');
        }
    }
    out
}

/// El `_` de «guion bajo» pega las palabras de los dos lados: «pablo_pc», sin espacios.
fn is_joiner(character: char) -> bool {
    character == '_'
}

fn is_opening(character: char) -> bool {
    matches!(character, '(' | '[' | '¿' | '¡' | '«' | '“')
}

fn is_closing(character: char) -> bool {
    matches!(
        character,
        ',' | '.' | ';' | ':' | '?' | '!' | '…' | ')' | ']' | '»' | '”'
    )
}

fn is_quote(character: char) -> bool {
    matches!(character, '"' | '\'' | '”' | '»')
}

/// Un `.` o una `,` entre dígitos es un decimal, no un signo de puntuación.
fn is_decimal(chars: &[char], index: usize) -> bool {
    let previous = index.checked_sub(1).and_then(|i| chars.get(i));
    let next = chars.get(index + 1);
    previous.is_some_and(|c| c.is_ascii_digit()) && next.is_some_and(|c| c.is_ascii_digit())
}

fn needs_space_after(chars: &[char], index: usize) -> bool {
    match chars.get(index + 1) {
        None => false,
        Some(&next) => {
            !next.is_whitespace()
                && !is_closing(next)
                && !is_quote(next)
                && !matches!(next, '.' | ',' | ';' | ':' | '?' | '!' | '…')
        }
    }
}

/// Regla 3: principio de frase, ignorando los espacios del final del contexto.
fn at_sentence_start(context_before: &str) -> bool {
    let trimmed = context_before.trim_end_matches([' ', '\t']);
    match trimmed.chars().next_back() {
        None => true,
        Some(character) => matches!(character, '.' | '?' | '!' | '…' | '\n'),
    }
}

/// Mayúscula en la primera letra, saltando aperturas, espacios y signos.
fn capitalize_first(text: &str) -> String {
    match text.char_indices().find(|(_, c)| c.is_alphabetic()) {
        Some((index, character)) if character.is_lowercase() => {
            let mut out = String::with_capacity(text.len() + 2);
            out.push_str(&text[..index]);
            out.extend(character.to_uppercase());
            out.push_str(&text[index + character.len_utf8()..]);
            out
        }
        _ => text.to_string(),
    }
}

/// Regla 4: espacio delante si el cursor ya tiene texto pegado a la izquierda.
fn needs_leading_space(context_before: &str, text: &str) -> bool {
    let Some(previous) = context_before.chars().next_back() else {
        return false;
    };
    let glued = previous.is_whitespace()
        || matches!(previous, '(' | '¿' | '¡' | '«' | '[' | '"' | '\'' | '/');
    if glued {
        return false;
    }
    !matches!(
        text.chars().next(),
        Some(',' | '.' | ';' | ':' | '?' | '!' | '…')
    )
}

/// Regla 5: espacio detrás si el cursor sigue con una letra o un número.
fn needs_trailing_space(text: &str, context_after: &str) -> bool {
    if text.is_empty() || text.ends_with(char::is_whitespace) {
        return false;
    }
    matches!(context_after.chars().next(), Some(c) if c.is_alphanumeric())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Contexto que deja el texto en mitad de una frase: sin mayúscula y sin espacio delante.
    const MID: &str = "Y digo ";

    /// Los términos propios por defecto (docs/SPEC.md, «Términos propios»).
    const VOCABULARY: &str = "Quod\nCatala\nBadulaque\nCiTIUS\nOSIX\nGlobo";

    fn es(input: &str) -> String {
        format(input, "es-ES", MID, "", true)
    }

    fn en(input: &str) -> String {
        format(input, "en-US", MID, "", true)
    }

    fn with_context(input: &str, before: &str, after: &str) -> String {
        format(input, "es-ES", before, after, true)
    }

    #[test]
    fn spanish_spoken_punctuation() {
        let cases = [
            ("hola coma adiós", "hola, adiós"),
            ("hola punto y coma adiós", "hola; adiós"),
            ("hola dos puntos adiós", "hola: adiós"),
            ("hola punto y seguido adiós", "hola. Adiós"),
            ("hola punto final adiós", "hola. Adiós"),
            ("hola punto y aparte adiós", "hola.\nAdiós"),
            ("hola nueva línea adiós", "hola\nAdiós"),
            ("hola nuevo párrafo adiós", "hola\n\nAdiós"),
            ("hola puntos suspensivos adiós", "hola… Adiós"),
            ("abrir interrogación hola cerrar interrogación", "¿hola?"),
            ("abrir exclamación hola cerrar exclamación", "¡hola!"),
            ("hola signo de interrogación adiós", "¿hola? Adiós"),
            ("hola signo de exclamación adiós", "¡hola! Adiós"),
            ("hola abrir comillas adiós cerrar comillas", "hola «adiós»"),
            ("abrir paréntesis hola cerrar paréntesis", "(hola)"),
            ("hola guion adiós", "hola - adiós"),
            ("hola guión adiós", "hola - adiós"),
            ("hola guion bajo adiós", "hola_adiós"),
            ("hola guión bajo adiós", "hola_adiós"),
        ];
        for (input, expected) in cases {
            assert_eq!(es(input), expected, "entrada {input:?}");
        }
    }

    #[test]
    fn english_spoken_punctuation() {
        let cases = [
            ("hello comma world", "hello, world"),
            ("hello period world", "hello period world"),
            ("hello period World", "hello. World"),
            ("hello period", "hello."),
            ("hello full stop world", "hello. World"),
            ("hello question mark world", "hello? World"),
            ("hello exclamation mark world", "hello! World"),
            ("hello exclamation point world", "hello! World"),
            ("hello colon world", "hello: world"),
            ("hello semicolon world", "hello; world"),
            ("hello ellipsis world", "hello… World"),
            ("hello open quote world close quote", "hello “world”"),
            ("hello open paren world close paren", "hello (world)"),
            ("hello dash world", "hello — world"),
            ("hello hyphen world", "hello - world"),
            ("hello underscore world", "hello_world"),
            ("hello new line world", "hello\nWorld"),
            ("hello new paragraph world", "hello\n\nWorld"),
        ];
        for (input, expected) in cases {
            assert_eq!(en(input), expected, "entrada {input:?}");
        }
    }

    #[test]
    fn spoken_underscore_joins_the_words_around_it() {
        let spanish = [
            ("Mi correo es pablo guion bajo pc", "Mi correo es pablo_pc"),
            ("Mi correo es pablo guión bajo pc", "Mi correo es pablo_pc"),
            (
                "el usuario guion bajo name está libre",
                "el usuario_name está libre",
            ),
            ("pablo guion bajo pc guion bajo com", "pablo_pc_com"),
            ("hola guion bajo", "hola_"),
            ("guion bajo hola", "_hola"),
            ("pablo guion bajo pc y guion bajo com", "pablo_pc y_com"),
        ];
        for (input, expected) in spanish {
            assert_eq!(es(input), expected, "español, entrada {input:?}");
        }
        let english = [
            ("My email is pablo underscore pc", "My email is pablo_pc"),
            ("pablo underscore pc underscore com", "pablo_pc_com"),
            ("hello underscore", "hello_"),
            ("underscore hello", "_hello"),
        ];
        for (input, expected) in english {
            assert_eq!(en(input), expected, "inglés, entrada {input:?}");
        }
    }

    #[test]
    fn english_spacing_capitals_and_cursor() {
        assert_eq!(en("hello , world"), "hello, world");
        assert_eq!(en("hello.bye"), "hello. Bye");
        assert_eq!(en("hello?bye"), "hello? Bye");
        assert_eq!(en("hello:bye"), "hello: bye");
        assert_eq!(en("hello\nbye"), "hello\nBye");
        assert_eq!(en("( hello )"), "(hello)");
        assert_eq!(format("hello", "en-US", "Goodbye. ", "", true), "Hello");
        assert_eq!(format("hello", "en-US", "Goodbye.", "", true), " Hello");
        assert_eq!(format("hello", "en-US", "Goodbye ", "", true), "hello");
        assert_eq!(format("hello", "en-US", "", "there", true), "Hello ");
        assert_eq!(format("hello", "en-US", "", ".", true), "Hello");
        assert_eq!(
            format("  hello   there  ", "en-US", "", "", true),
            "Hello there"
        );
    }

    #[test]
    fn names_are_case_insensitive() {
        assert_eq!(es("hola COMA adiós"), "hola, adiós");
        assert_eq!(es("hola Punto Y Coma adiós"), "hola; adiós");
        assert_eq!(en("hello Comma world"), "hello, world");
    }

    #[test]
    fn names_at_the_start_and_in_the_middle() {
        assert_eq!(es("coma hola"), ", hola");
        assert_eq!(es("punto y coma hola"), "; hola");
        assert_eq!(
            es("primero coma segundo coma tercero"),
            "primero, segundo, tercero"
        );
        assert_eq!(
            es("abrir paréntesis hola coma adiós cerrar paréntesis"),
            "(hola, adiós)"
        );
        assert_eq!(
            es("hola dos puntos adiós dos puntos fin"),
            "hola: adiós: fin"
        );
    }

    #[test]
    fn glued_punctuation_is_absorbed() {
        let cases = [
            ("hola, coma, adiós", "hola, adiós"),
            ("hola coma, adiós", "hola, adiós"),
            ("hola, coma adiós", "hola, adiós"),
            ("hola coma coma adiós", "hola, adiós"),
            ("hola. punto y seguido adiós", "hola. Adiós"),
            ("Hola, coma, adiós", "Hola, adiós"),
            (
                "Compra pan, leche punto Y huevos",
                "Compra pan, leche. Y huevos",
            ),
            ("Hola. Coma; adiós", "Hola, adiós"),
            ("hello, comma, world", "hello, world"),
        ];
        for (input, expected) in cases {
            let result = if input.starts_with("hello") {
                en(input)
            } else {
                es(input)
            };
            assert_eq!(result, expected, "entrada {input:?}");
            assert!(!result.contains(",,"), "nunca dobles comas en {input:?}");
        }
    }

    #[test]
    fn a_mark_before_the_name_is_replaced() {
        // El reconocedor ya había puesto su punto: la marca hablada ocupa su sitio.
        let cases = [
            ("Hola. Coma. Adiós.", "Hola, Adiós."),
            ("Hola. Coma, adiós.", "Hola, adiós."),
            ("Vale, punto.", "Vale."),
            ("Primero: punto y coma segundo.", "Primero; segundo."),
        ];
        for (input, expected) in cases {
            assert_eq!(es(input), expected, "entrada {input:?}");
        }
        assert_eq!(en("Hello. Comma. Bye."), "Hello, Bye.");
        assert_eq!(en("Hello. Comma, bye."), "Hello, bye.");
        assert_eq!(en("Fine, period."), "Fine.");
    }

    #[test]
    fn numbers_keep_their_decimal_separator() {
        assert_eq!(es("He dicho tres coma cinco"), "He dicho tres coma cinco");
        assert_eq!(es("el 3 coma 5"), "el 3 coma 5");
        assert_eq!(es("tres punto cinco"), "tres punto cinco");
        assert_eq!(en("three comma five"), "three comma five");
        assert_eq!(en("two point five"), "two point five");
        assert_eq!(en("three period five"), "three period five");
        // Con palabras que no son cifras, se convierte como siempre.
        assert_eq!(es("hola coma adiós"), "hola, adiós");
        assert_eq!(en("hello comma world"), "hello, world");
    }

    #[test]
    fn questions_and_exclamations_open_their_sentence() {
        assert_eq!(es("Qué tal signo de interrogación"), "¿Qué tal?");
        assert_eq!(es("Qué alegría signo de exclamación"), "¡Qué alegría!");
        assert_eq!(
            es("Hola. Qué tal signo de interrogación"),
            "Hola. ¿Qué tal?"
        );
        // Con la apertura que ya puso el hablante, no se repite.
        assert_eq!(
            es("Abrir interrogación qué tal signo de interrogación"),
            "¿qué tal?"
        );
        assert_eq!(
            es("Abrir exclamación qué alegría signo de exclamación"),
            "¡qué alegría!"
        );
        // Lo que trae el reconocedor no se toca.
        assert_eq!(es("Qué tal ?"), "Qué tal?");
        assert_eq!(
            format("Qué tal signo de interrogación", "es-ES", MID, "", false),
            "Qué tal signo de interrogación"
        );
    }

    #[test]
    fn articles_and_possessives_block_the_name() {
        let cases = [
            "el punto y coma",
            "un punto",
            "mi coma",
            "tu punto",
            "esta coma",
            "los dos puntos",
            "nuestro guion",
            "the period",
            "a comma",
            "my comma",
            "this point",
            "those commas",
            "the full stop",
            "your colon",
        ];
        for input in cases {
            assert_eq!(es(input), input, "español, entrada {input:?}");
            assert_eq!(en(input), input, "inglés, entrada {input:?}");
        }
    }

    #[test]
    fn de_and_of_block_the_name() {
        assert_eq!(
            es("es punto de vista y nada más"),
            "es punto de vista y nada más"
        );
        assert_eq!(en("a period of time"), "a period of time");
        assert_eq!(en("period of time"), "period of time");
        assert_eq!(es("coma de lista"), "coma de lista");
    }

    #[test]
    fn bare_point_only_converts_at_the_end_or_before_a_capital() {
        assert_eq!(es("ya está punto"), "ya está.");
        assert_eq!(es("hola punto Adiós"), "hola. Adiós");
        assert_eq!(es("hola punto seguido"), "hola punto seguido");
        assert_eq!(en("hello period"), "hello.");
        assert_eq!(en("hello period World"), "hello. World");
        assert_eq!(en("hello period world"), "hello period world");
    }

    #[test]
    fn prose_after_a_blocked_phrase_stays() {
        // Si «punto y coma» es prosa por el artículo, su «coma» tampoco se convierte.
        assert_eq!(es("dame el punto y coma"), "dame el punto y coma");
        assert_eq!(es("dame EL punto y coma"), "dame EL punto y coma");
    }

    #[test]
    fn no_space_before_marks_nor_after_openings() {
        assert_eq!(es("hola , adiós"), "hola, adiós");
        assert_eq!(es("hola . adiós"), "hola. Adiós");
        assert_eq!(es("hola ? adiós"), "hola? Adiós");
        assert_eq!(es("hola ) adiós"), "hola) adiós");
        assert_eq!(es("( hola"), "(hola");
        assert_eq!(es("¿ qué tal?"), "¿qué tal?");
        assert_eq!(es("¡ hola!"), "¡hola!");
        assert_eq!(es("« hola »"), "«hola»");
    }

    #[test]
    fn space_after_marks() {
        assert_eq!(es("hola.adiós"), "hola. Adiós");
        assert_eq!(es("hola?adiós"), "hola? Adiós");
        assert_eq!(es("hola:adiós"), "hola: adiós");
        assert_eq!(es("hola;adiós"), "hola; adiós");
        assert_eq!(es("hola…adiós"), "hola… Adiós");
        assert_eq!(es("hola,adiós"), "hola, adiós");
    }

    #[test]
    fn decimals_and_digits_are_left_alone() {
        assert_eq!(es("el 3,5 por ciento"), "el 3,5 por ciento");
        assert_eq!(es("el 3.5 por ciento"), "el 3.5 por ciento");
    }

    #[test]
    fn links_versions_and_emails_keep_their_dots() {
        let cases = [
            ("escríbeme a ppardocotos.com", "escríbeme a ppardocotos.com"),
            ("mira github.com/PabloPC05", "mira github.com/PabloPC05"),
            ("mándalo a info@gara.bio", "mándalo a info@gara.bio"),
            (
                "la web www.pablo.dev sigue ahí",
                "la web www.pablo.dev sigue ahí",
            ),
            (
                "entra en https://globo.es/alta",
                "entra en https://globo.es/alta",
            ),
            (
                "correo: pablo.pc05@gmail.com",
                "correo: pablo.pc05@gmail.com",
            ),
            (
                "mira github.com/PabloPC05/globo ahí",
                "mira github.com/PabloPC05/globo ahí",
            ),
            ("el README.md del repo", "el README.md del repo"),
            ("lo vi en GLOBO.ES ayer", "lo vi en GLOBO.ES ayer"),
            ("tengo la v4.1", "tengo la v4.1"),
            ("actualiza a la 17.4.1 ya", "actualiza a la 17.4.1 ya"),
        ];
        for (input, expected) in cases {
            assert_eq!(es(input), expected, "entrada {input:?}");
        }
    }

    #[test]
    fn a_dot_between_words_still_breaks_the_sentence() {
        assert_eq!(es("eso.no"), "eso. No");
        assert_eq!(es("vale.quizá"), "vale. Quizá");
        assert_eq!(es("hola.adiós"), "hola. Adiós");
        // También con la puntuación hablada de por medio.
        assert_eq!(es("hola punto y seguido adiós"), "hola. Adiós");
        assert_eq!(es("mi web punto com"), "mi web punto com");
    }

    #[test]
    fn capitals_after_marks_and_newlines() {
        assert_eq!(es("hola. adiós"), "hola. Adiós");
        assert_eq!(es("hola\nadiós"), "hola\nAdiós");
        assert_eq!(es("hola\n\nadiós"), "hola\n\nAdiós");
        assert_eq!(es("hola. (adiós)"), "hola. (adiós)");
        assert_eq!(es("hola.» adiós"), "hola.» Adiós");
        assert_eq!(es("hola iPhone"), "hola iPhone");
    }

    #[test]
    fn whitespace_is_cleaned() {
        assert_eq!(es("  hola   mundo  "), "hola mundo");
        assert_eq!(es("hola\t\tmundo"), "hola mundo");
        assert_eq!(es("hola \n adiós"), "hola\nAdiós");
        assert_eq!(es("hola\n\n  adiós"), "hola\n\nAdiós");
    }

    #[test]
    fn accents_and_emoji_survive() {
        assert_eq!(es("mañana ñandú café 🙂"), "mañana ñandú café 🙂");
        assert_eq!(es("café coma adiós"), "café, adiós");
        assert_eq!(es("hola 🙂 coma adiós"), "hola 🙂, adiós");
    }

    #[test]
    fn initial_capital_only_at_a_sentence_start() {
        assert_eq!(with_context("hola", "", ""), "Hola");
        assert_eq!(with_context("hola", "Ya está. ", ""), "Hola");
        assert_eq!(with_context("hola", "Ya está.", ""), " Hola");
        assert_eq!(with_context("hola", "Ya está… ", ""), "Hola");
        assert_eq!(with_context("hola", "Ya está\n", ""), "Hola");
        assert_eq!(with_context("hola", "Ya está? ", ""), "Hola");
        assert_eq!(with_context("hola", "Ya está! ", ""), "Hola");
        // En mitad de frase no se pone minúscula ni mayúscula.
        assert_eq!(with_context("hola", "Ya está ", ""), "hola");
        assert_eq!(with_context("iPhone", "Ya está ", ""), "iPhone");
        assert_eq!(with_context("hola", "dijo: (", ""), "hola");
        assert_eq!(with_context("¿qué tal?", "", ""), "¿Qué tal?");
        assert_eq!(with_context("¿qué tal?", "dijo ", ""), "¿qué tal?");
    }

    #[test]
    fn leading_space_follows_the_cursor() {
        assert_eq!(with_context("hola", "Ya está", ""), " hola");
        assert_eq!(with_context("hola", "", ""), "Hola");
        assert_eq!(with_context("hola", "Ya está ", ""), "hola");
        assert_eq!(with_context("hola", "Ya está\n", ""), "Hola");
        assert_eq!(with_context("hola", "Ya está (", ""), "hola");
        assert_eq!(with_context("hola", "Ya está ¿", ""), "hola");
        assert_eq!(with_context("hola", "Ya está ¡", ""), "hola");
        assert_eq!(with_context("hola", "Ya está «", ""), "hola");
        assert_eq!(with_context("hola", "Ya está \"", ""), "hola");
        assert_eq!(with_context("hola", "Ya está '", ""), "hola");
        assert_eq!(with_context("hola", "a/", ""), "hola");
        // Si lo que se inserta empieza por signo, no se separa. Sin repaso de
        // puntuación, para mirar solo el espacio.
        assert_eq!(with_context(", hola", "Ya está", ""), ", hola");
        assert_eq!(format(". fin", "es-ES", "Ya está", "", false), ". fin");
        assert_eq!(
            format("… etcétera", "es-ES", "Ya está", "", false),
            "… etcétera"
        );
    }

    #[test]
    fn trailing_space_follows_the_cursor() {
        assert_eq!(with_context("hola", "", "mundo"), "Hola ");
        assert_eq!(with_context("hola", "", "ñ"), "Hola ");
        assert_eq!(with_context("hola", "", "7"), "Hola ");
        assert_eq!(with_context("hola", "", "."), "Hola");
        assert_eq!(with_context("hola", "", ""), "Hola");
        assert_eq!(with_context("hola", "", "🙂"), "Hola");
        assert_eq!(with_context("hola", "", " "), "Hola");
        // Ya termina en salto de línea: no hace falta otro espacio.
        assert_eq!(with_context("hola nueva línea", MID, "mundo"), "hola\n");
    }

    #[test]
    fn nothing_to_insert_gives_empty_text() {
        assert_eq!(with_context("", "Ya está", "mundo"), "");
        assert_eq!(with_context("   ", "", ""), "");
        assert_eq!(with_context("...", "", ""), "");
        assert_eq!(with_context("¿?", "", ""), "");
        assert_eq!(with_context("🙂", "", ""), "");
        assert_eq!(es("puntos suspensivos"), "");
        assert_eq!(es("coma"), "");
    }

    #[test]
    fn spoken_punctuation_off_leaves_the_text_alone() {
        assert_eq!(
            format("hola coma adiós", "es-ES", MID, "", false),
            "hola coma adiós"
        );
        assert_eq!(
            format("hola , adiós", "es-ES", MID, "", false),
            "hola , adiós"
        );
        assert_eq!(format("hola coma", "es-ES", MID, "", false), "hola coma");
    }

    #[test]
    fn own_terms_get_their_spelling() {
        let cases = [
            ("hablamos de quod ayer", "hablamos de Quod ayer"),
            ("el catala de badulaque", "el Catala de Badulaque"),
            ("en osix y en globo", "en OSIX y en Globo"),
            ("QUOD en mayúsculas", "Quod en mayúsculas"),
            ("¿quod?", "¿Quod?"),
            ("(osix)", "(OSIX)"),
            ("osix_beta y quod-2", "OSIX_beta y Quod-2"),
        ];
        for (input, expected) in cases {
            assert_eq!(
                replace_terms(input, VOCABULARY),
                expected,
                "entrada {input:?}"
            );
        }
    }

    #[test]
    fn own_terms_need_the_whole_word() {
        assert_eq!(
            replace_terms("quodx y osixbeta", VOCABULARY),
            "quodx y osixbeta"
        );
        // La lista es literal: sin la tilde no es el mismo término.
        assert_eq!(replace_terms("el cítius", "citius=CiTIUS"), "el cítius");
    }

    #[test]
    fn own_terms_can_say_how_apple_hears_them() {
        let vocabulary = "cuod=Quod\ncatalá=Catala\nsitis=CiTIUS";
        assert_eq!(
            replace_terms("cuod y catalá y sitis", vocabulary),
            "Quod y Catala y CiTIUS"
        );
        assert_eq!(replace_terms("CUOD", vocabulary), "Quod");
    }

    #[test]
    fn own_terms_trim_spaces_and_keep_the_first_line() {
        assert_eq!(replace_terms("quod", " quod = Quod \n"), "Quod");
        assert_eq!(replace_terms("quod", "quod=Uno\nquod=Dos"), "Uno");
    }

    #[test]
    fn broken_vocabulary_does_nothing() {
        for vocabulary in ["", "\n\n   \n", "=Quod", "quod=", "=", "   =   "] {
            assert_eq!(
                replace_terms("hola quod", vocabulary),
                "hola quod",
                "vocabulario {vocabulary:?}"
            );
        }
        assert_eq!(replace_terms("", VOCABULARY), "");
    }

    #[test]
    fn own_terms_can_have_several_words() {
        let vocabulary = "t3 code=T3 Code\nclaude code=Claude Code\ndev machine=dev-machine";
        let cases = [
            ("abre t3 code ahora", "abre T3 Code ahora"),
            ("en T3 Code va bien", "en T3 Code va bien"),
            ("con CLAUDE CODE me apaño", "con Claude Code me apaño"),
            ("mi dev machine está lenta", "mi dev-machine está lenta"),
            ("DEV MACHINE arriba", "dev-machine arriba"),
            ("t3  code", "T3 Code"),
            ("¿t3 code?", "¿T3 Code?"),
        ];
        for (input, expected) in cases {
            assert_eq!(
                replace_terms(input, vocabulary),
                expected,
                "entrada {input:?}"
            );
        }
    }

    #[test]
    fn the_longest_term_wins() {
        assert_eq!(
            replace_terms("t3 code y t3", "t3=T3\nt3 code=T3 Code"),
            "T3 Code y T3"
        );
        // El orden de la lista no cambia quién gana.
        assert_eq!(
            replace_terms("t3 code y t3", "t3 code=T3 Code\nt3=T3"),
            "T3 Code y T3"
        );
        assert_eq!(
            replace_terms("abre t3 code", "code=Code\nt3 code=T3 Code"),
            "abre T3 Code"
        );
    }

    #[test]
    fn multi_word_terms_need_every_word_whole() {
        let vocabulary = "t3 code=T3 Code\nosix beta=OSIX Beta";
        let untouched = [
            "t3code",
            "t3 y code",
            "t3 codes",
            "sit3 code",
            "t3, code",
            "t3. code",
            "osixbeta",
            "quodlibet y osixbeta",
        ];
        for input in untouched {
            assert_eq!(replace_terms(input, vocabulary), input, "entrada {input:?}");
        }
    }

    #[test]
    fn multi_word_terms_tolerate_broken_lines() {
        assert_eq!(replace_terms("t3 code", "t3  code = T3 Code \n"), "T3 Code");
        // Solo la palabra escrita bien: sin `=` manda cómo se escribió en la lista.
        assert_eq!(replace_terms("T3 CODE", "t3 code"), "t3 code");
        assert_eq!(replace_terms("t3 code", "t3 code="), "t3 code");
        assert_eq!(replace_terms("t3 code", "=T3 Code"), "t3 code");
        assert_eq!(replace_terms("t3 code", "t3 code=Uno\nt3 code=Dos"), "Uno");
        assert_eq!(replace_terms("", "t3 code=T3 Code"), "");
    }

    #[test]
    fn own_terms_keep_accents_and_emoji() {
        assert_eq!(
            replace_terms("la mañana del ñandú 🙂", "ñandú=Ñandú"),
            "la mañana del Ñandú 🙂"
        );
        assert_eq!(
            replace_terms("mañana y ñandú", "ñandú\nmañana"),
            "mañana y ñandú"
        );
    }

    #[test]
    fn other_languages_get_no_conversion() {
        assert_eq!(
            format("hola coma adiós", "fr-FR", MID, "", true),
            "hola coma adiós"
        );
        assert_eq!(
            format("hola coma adiós", "", MID, "", true),
            "hola coma adiós"
        );
        // El idioma manda: en inglés «coma» no es nada.
        assert_eq!(
            format("hola coma adiós", "en-GB", MID, "", true),
            "hola coma adiós"
        );
        assert_eq!(
            format("hello comma world", "es-ES", MID, "", true),
            "hello comma world"
        );
        // La etiqueta se mira sin distinguir mayúsculas.
        assert_eq!(
            format("hola coma adiós", "ES-es", MID, "", true),
            "hola, adiós"
        );
    }
}
