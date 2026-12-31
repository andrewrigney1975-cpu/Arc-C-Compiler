// Build-time generator for the lexer tables (docs/DESIGN.md, section 5).
// Included by build.rs. Must stay in step with the state list in kernels/lex.cl.

const N: u8 = 0; const SLASH: u8 = 1; const LINE: u8 = 2; const BLOCK: u8 = 3; const BSTAR: u8 = 4;
const STR: u8 = 5; const STRE: u8 = 6; const CHR: u8 = 7; const CHRE: u8 = 8;
const ID: u8 = 9; const NUM: u8 = 10; const NUME: u8 = 11; const DOT: u8 = 12; const DOT2: u8 = 13;
const STATES: u8 = 14;

fn word(c: u8) -> bool { c.is_ascii_alphanumeric() || c == b'_' || c == b'$' || c >= 128 }

fn step(s: u8, c: u8) -> u8 {
    if c == 0 { return N; } // separates files, so an open comment cannot leak
    match (s, c) {
        (LINE, b'\n') => return N,
        (LINE, _) => return LINE,
        (BLOCK | BSTAR, b'*') => return BSTAR,
        (BSTAR, b'/') => return N,
        (BLOCK | BSTAR, _) => return BLOCK,
        (STR, b'\\') => return STRE,
        (STR, b'"' | b'\n') => return N,
        (STR | STRE, _) => return STR,
        (CHR, b'\\') => return CHRE,
        (CHR, b'\'' | b'\n') => return N,
        (CHR | CHRE, _) => return CHR,
        (SLASH, b'/') => return LINE,
        (SLASH, b'*') => return BLOCK,
        (NUM | NUME, b'e' | b'E' | b'p' | b'P') => return NUME,
        (NUM | NUME, b'.') => return NUM,
        (NUM | NUME, _) if word(c) => return NUM,
        (NUME, b'+' | b'-') => return NUM,
        (ID, _) if word(c) => return ID,
        (DOT, b'.') => return DOT2,
        (DOT2, b'.') => return N,
        _ => {}
    }
    match c {
        b'/' => SLASH,
        b'"' => STR,
        b'\'' => CHR,
        b'.' => DOT,
        b'0'..=b'9' => NUM,
        _ if word(c) => ID,
        _ => N,
    }
}

/// Emits `lex_class[256]` and `lex_next[class]`. Bytes with identical
/// behaviour share a class; `lex_next` packs one next-state nibble per state.
fn lex_tables() -> String {
    let mut next: Vec<u64> = vec![];
    let mut class = vec![];
    for c in 0..=255u8 {
        let f = (0..STATES).fold(0u64, |f, s| f | (step(s, c) as u64) << (4 * s));
        let i = next.iter().position(|&g| g == f).unwrap_or_else(|| { next.push(f); next.len() - 1 });
        class.push(i.to_string());
    }
    let next: Vec<_> = next.iter().map(|f| format!("0x{f:x}UL")).collect();
    format!("constant uchar lex_class[256] = {{{}}};\nconstant ulong lex_next[{}] = {{{}}};\n", class.join(","), next.len(), next.join(","))
}
