//! Records the compiler pipeline. The host knows table sizes and pass order,
//! but nothing about C: all decisions are made by the kernels.
use crate::{gpu::*, pipe::{Done, Pipe}, prims::Sort};
use std::{collections::HashMap, io::{Read, Seek, SeekFrom}, path::{Path, PathBuf}};

/// Slots and tables generated from `kernels/tables.txt`.
#[allow(dead_code)]
mod tables {
    include!(concat!(env!("OUT_DIR"), "/tables.rs"));
}
use tables::*;
include!(concat!(env!("OUT_DIR"), "/headers.rs"));

const CHUNK_BYTES: usize = 256;

/// Largest input; positions are 32-bit and the design targets 64 MiB.
pub const MAX_SOURCE: usize = 64 << 20;

#[derive(Clone)]
pub struct Source { pub name: String, pub bytes: Vec<u8> }

#[derive(Debug, PartialEq)]
pub enum Outcome {
    Executable(Vec<u8>),
    /// Diagnostic text produced on the GPU.
    Errors(String),
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Token { pub kind: u8, pub pos: u32, pub len: u16 }

/// The version of C to compile.
#[derive(Clone, Copy, Default, PartialEq)]
pub enum Std { #[default] C99, C11, C17, C23 }

impl Std {
    /// As in `-std=c23`.
    pub fn named(name: &str) -> Option<Std> {
        Some(match name { "c99" => Std::C99, "c11" => Std::C11, "c17" | "c18" => Std::C17, "c23" | "c2x" => Std::C23, _ => return None })
    }
    fn version(self) -> &'static str { match self { Std::C99 => "199901L", Std::C11 => "201112L", Std::C17 => "201710L", Std::C23 => "202311L" } }
    /// STD_... in kernels/program.h.
    fn code(self) -> u32 { match self { Std::C99 => 0, Std::C11 | Std::C17 => 1, Std::C23 => 2 } }
}

/// Where headers come from, and macros defined on the command line.
#[derive(Clone, Default)]
pub struct Options {
    pub include_dirs: Vec<PathBuf>,
    /// NAME or NAME=VALUE.
    pub defines: Vec<String>,
    pub std: Std,
    /// Leaves out arccc's own C library headers, which are otherwise searched last.
    pub no_builtin_headers: bool,
}

/// A header the GPU could not find in the tables: (file that includes it, `"` or `<`, name).
type Request = (u32, u32, Vec<u8>);

/// Every file of a compilation. The first two are the built-in macros and the
/// command line. Then come the sources, then headers as the GPU asks for them.
struct Files { list: Vec<Source>, units: usize, includes: Vec<Vec<(u32, Vec<u8>, Option<u32>)>>, by_name: HashMap<String, u32>, std: Std }

const FIXED_FILES: usize = 2;

impl Files {
    fn new(sources: &[Source], options: &Options) -> Self {
        let mut line = local_date();
        for d in &options.defines {
            let (name, value) = d.split_once('=').unwrap_or((d, "1"));
            line += &format!("#define {name} {value}\n");
        }
        let mut list = vec![
            Source { name: "<built-in>".into(), bytes: format!("#define __STDC_VERSION__ {}\n{}", options.std.version(), include_str!("../kernels/predef.h")).into_bytes() },
            Source { name: "<command line>".into(), bytes: line.into_bytes() },
        ];
        list.extend_from_slice(sources);
        Files { includes: vec![vec![]; list.len()], units: sources.len(), by_name: HashMap::new(), std: options.std, list }
    }

    fn add(&mut self, key: String, name: String, bytes: Vec<u8>) {
        self.by_name.insert(key, self.list.len() as u32);
        self.list.push(Source { name, bytes });
        self.includes.push(vec![]);
    }

    /// Looks up requested headers. A missing one is remembered, so that the GPU
    /// can report it if it is really needed.
    fn answer(&mut self, requests: Vec<Request>, options: &Options) -> Result<()> {
        for (from, kind, name) in requests {
            let row = &self.includes[from as usize];
            if row.iter().any(|r| r.0 == kind && r.1 == name) { continue; }
            let text = String::from_utf8_lossy(&name).into_owned();
            if kind == u32::from(b'E') || kind == u32::from(b'H') {
                let to = self.embed(from, &text, kind == u32::from(b'H'), options)?;
                self.includes[from as usize].push((kind, name, to));
                continue;
            }
            let beside = Path::new(&self.list[from as usize].name).parent().map(|d| d.join(&text));
            let places = beside.filter(|_| kind == u32::from(b'"')).into_iter().chain(options.include_dirs.iter().map(|d| d.join(&text)));
            let mut found = None;
            for p in places {
                let shown = p.to_string_lossy().into_owned();
                let key = std::path::absolute(&p).unwrap_or(p.clone()).to_string_lossy().to_lowercase();
                if let Some(&f) = self.by_name.get(&key) { found = Some(f); break; }
                if !p.is_file() { continue; }
                let bytes = std::fs::read(&p).map_err(|e| Error::Input(format!("{shown}: {e}")))?;
                found = Some(self.list.len() as u32);
                self.add(key, shown, bytes);
                break;
            }
            if let (None, false, Some((h, bytes))) = (found, options.no_builtin_headers, HEADERS.iter().find(|h| h.0.as_bytes() == name)) {
                let key = format!("<arccc>/{h}");
                found = Some(self.by_name.get(&key).copied().unwrap_or(self.list.len() as u32));
                if !self.by_name.contains_key(&key) { self.add(key.clone(), key, bytes.to_vec()); }
            }
            self.includes[from as usize].push((kind, name, found));
        }
        let total: usize = self.list.iter().map(|f| f.bytes.len() + 2).sum();
        if total > MAX_SOURCE { return Err(Error::Input(format!("sources and headers have {total} bytes; the limit is {MAX_SOURCE}"))); }
        Ok(())
    }
}

impl Files {
    /// Answers `#embed text` with a file that holds the bytes as numbers, or `__has_embed(text)` with its value.
    /// A mistake in the text becomes an `#error` in that file.
    fn embed(&mut self, from: u32, text: &str, ask: bool, options: &Options) -> Result<Option<u32>> {
        let mut found = None;
        let bytes = match Embed::parse(text) {
            Ok(e) => {
                let beside = Path::new(&self.list[from as usize].name).parent().map(|d| d.join(&e.name));
                let places = beside.filter(|_| e.quoted).into_iter().chain(options.include_dirs.iter().map(|d| d.join(&e.name)));
                let Some(path) = places.into_iter().find(|p| p.is_file()) else { return Ok(if ask { Some(0) } else { None }) };
                let fail = |x: std::io::Error| Error::Input(format!("{}: {x}", path.display()));
                let mut file = std::fs::File::open(&path).map_err(fail)?;
                file.seek(SeekFrom::Start(e.offset)).map_err(fail)?;
                let mut data = vec![];
                file.take(if ask { e.limit.min(1) } else { e.limit.min(MAX_SOURCE as u64) }).read_to_end(&mut data).map_err(fail)?;
                found = Some(path);
                if ask { return Ok(Some(if data.is_empty() { 2 } else { 1 })); }
                e.numbers(&data)
            }
            Err(_) if ask => return Ok(Some(0)),
            Err(why) => format!("#error {why} in #embed").into_bytes(),
        };
        let shown = found.map_or_else(|| format!("<embed in {}>", self.list[from as usize].name), |p| p.to_string_lossy().into_owned());
        let key = format!("<embed> {shown} {text}");
        if !self.by_name.contains_key(&key) { self.add(key.clone(), shown, bytes); }
        Ok(Some(self.by_name[&key]))
    }
}

/// What follows `#embed`, with its macros expanded.
#[derive(Default)]
struct Embed { name: String, quoted: bool, limit: u64, offset: u64, prefix: String, suffix: String, if_empty: String }

impl Embed {
    fn parse(text: &str) -> std::result::Result<Self, String> {
        let mut e = Embed { limit: u64::MAX, quoted: text.starts_with('"'), ..Default::default() };
        let close = if e.quoted { '"' } else { '>' };
        let end = text.get(1..).and_then(|t| t.find(close)).ok_or("expected a file name")?;
        e.name = text[1..end + 1].into();
        let (mut rest, mut seen) = (skip_space(&text[end + 2..]), vec![]);
        while !rest.is_empty() {
            let n = rest.find(|c: char| !c.is_ascii_alphanumeric() && c != '_' && c != ':').unwrap_or(rest.len());
            let name = rest[..n].split("::").map(|w| w.strip_prefix("__").and_then(|w| w.strip_suffix("__")).unwrap_or(w)).collect::<Vec<_>>().join("::");
            rest = skip_space(&rest[n..]);
            if n == 0 || !rest.starts_with('(') { return Err(format!("unknown parameter {}", if n == 0 { rest } else { &name })); }
            let len = group(rest).ok_or("expected ')'")?;
            let value = rest[1..len - 1].to_string();
            rest = skip_space(&rest[len..]);
            if seen.contains(&name) { return Err(format!("repeated parameter {name}")); }
            let number = || constant(&value).and_then(|v| u64::try_from(v).ok()).ok_or(format!("invalid value of {name}"));
            match name.as_str() {
                "limit" => e.limit = number()?,
                "clang::offset" | "gnu::offset" => e.offset = number()?,
                "prefix" => e.prefix = value,
                "suffix" => e.suffix = value,
                "if_empty" => e.if_empty = value,
                _ => return Err(format!("unknown parameter {name}")),
            }
            seen.push(name);
        }
        Ok(e)
    }

    fn numbers(&self, data: &[u8]) -> Vec<u8> {
        if data.is_empty() { return self.if_empty.clone().into_bytes(); }
        let mut out = Vec::with_capacity(data.len() * 4 + self.prefix.len() + self.suffix.len() + 2);
        out.extend_from_slice(self.prefix.as_bytes());
        for (i, line) in data.chunks(32).enumerate() {
            if i > 0 { out.push(b','); }
            out.push(b'\n');
            for (k, b) in line.iter().enumerate() {
                if k > 0 { out.push(b','); }
                out.extend_from_slice(b.to_string().as_bytes());
            }
        }
        out.push(b'\n');
        out.extend_from_slice(self.suffix.as_bytes());
        out
    }
}

/// Skips white space and comments.
fn skip_space(text: &str) -> &str {
    let t = text.trim_start();
    match t.strip_prefix("/*").and_then(|r| r.find("*/").map(|n| &r[n + 2..])) { Some(r) => skip_space(r), None => t }
}

/// Length of the text from a '(' to its ')'.
fn group(text: &str) -> Option<usize> {
    let (mut depth, mut at, bytes) = (0, 0, text.as_bytes());
    while at < bytes.len() {
        match bytes[at] {
            b'(' | b'[' | b'{' => depth += 1,
            b')' | b']' | b'}' => { depth -= 1; if depth == 0 { return Some(at + 1); } }
            q @ (b'"' | b'\'') => { at += 1; while at < bytes.len() && bytes[at] != q { at += 1 + usize::from(bytes[at] == b'\\'); } }
            b'/' if bytes.get(at + 1) == Some(&b'*') => at += 1 + text[at + 2..].find("*/")? + 2,
            _ => {}
        }
        at += 1;
    }
    None
}

/// The value of an integer constant expression whose macros are expanded.
fn constant(text: &str) -> Option<i64> {
    fn operand(t: &mut &str) -> Option<i64> {
        *t = skip_space(t);
        let first = t.chars().next()?;
        if "+-~!".contains(first) {
            *t = &t[1..];
            let v = operand(t)?;
            return match first { '-' => v.checked_neg(), '~' => Some(!v), '!' => Some(i64::from(v == 0)), _ => Some(v) };
        }
        if first == '(' {
            *t = &t[1..];
            let v = binary(t, 0)?;
            *t = skip_space(t).strip_prefix(')')?;
            return Some(v);
        }
        let n = t.find(|c: char| !c.is_ascii_alphanumeric() && c != '\'' && c != '_').unwrap_or(t.len());
        let word = t[..n].replace('\'', "").to_lowercase();
        if !first.is_ascii_digit() { if n == 0 { return None; } *t = &t[n..]; return Some(i64::from(word == "true")); }
        *t = &t[n..];
        let digits = word.trim_end_matches(['u', 'l']);
        let (base, digits) = if let Some(d) = digits.strip_prefix("0x") { (16, d) } else if let Some(d) = digits.strip_prefix("0b") { (2, d) }
            else if digits.len() > 1 && digits.starts_with('0') { (8, &digits[1..]) } else { (10, digits) };
        i64::from_str_radix(digits, base).ok()
    }
    fn binary(t: &mut &str, level: usize) -> Option<i64> {
        const LEVELS: [&[&str]; 10] = [&["||"], &["&&"], &["|"], &["^"], &["&"], &["==", "!="], &["<=", ">=", "<", ">"], &["<<", ">>"], &["+", "-"], &["*", "/", "%"]];
        if level == LEVELS.len() { return operand(t); }
        let mut a = binary(t, level + 1)?;
        loop {
            *t = skip_space(t);
            let longer = |op: &str| LEVELS.iter().flat_map(|l| l.iter()).any(|o| o.len() > op.len() && t.starts_with(o));
            let Some(op) = LEVELS[level].iter().find(|op| t.starts_with(**op) && !longer(op)) else { break };
            *t = &t[op.len()..];
            let b = binary(t, level + 1)?;
            a = match *op {
                "||" => i64::from(a != 0 || b != 0), "&&" => i64::from(a != 0 && b != 0), "|" => a | b, "^" => a ^ b, "&" => a & b,
                "==" => i64::from(a == b), "!=" => i64::from(a != b), "<=" => i64::from(a <= b), ">=" => i64::from(a >= b), "<" => i64::from(a < b), ">" => i64::from(a > b),
                "<<" => a.checked_shl(u32::try_from(b).ok()?)?, ">>" => a.checked_shr(u32::try_from(b).ok()?)?,
                "+" => a.checked_add(b)?, "-" => a.checked_sub(b)?, "*" => a.checked_mul(b)?, "/" => a.checked_div(b)?, _ => a.checked_rem(b)?,
            };
        }
        if level == 0 {
            if let Some(r) = t.strip_prefix('?') {
                *t = r;
                let yes = binary(t, 0)?;
                *t = skip_space(t).strip_prefix(':')?;
                let no = binary(t, 0)?;
                return Some(if a != 0 { yes } else { no });
            }
        }
        Some(a)
    }
    if text.len() > 1000 || text.matches('(').count() > 50 { return None; } // it would need too much stack
    let mut t = text;
    let v = binary(&mut t, 0)?;
    skip_space(t).is_empty().then_some(v)
}

#[repr(C)]
#[derive(Default)]
struct SystemTime { year: u16, month: u16, weekday: u16, day: u16, hour: u16, minute: u16, second: u16, ms: u16 }
#[link(name = "kernel32")]
unsafe extern "system" { fn GetLocalTime(t: *mut SystemTime); }

/// Definitions of __DATE__ and __TIME__.
fn local_date() -> String {
    let mut t = SystemTime::default();
    unsafe { GetLocalTime(&mut t) };
    let month = &"JanFebMarAprMayJunJulAugSepOctNovDec"[3 * (t.month as usize - 1)..][..3];
    format!("#define __DATE__ \"{month} {:2} {}\"\n#define __TIME__ \"{:02}:{:02}:{:02}\"\n", t.day, t.year, t.hour, t.minute, t.second)
}

/// Files joined into one buffer, plus tables describing them.
#[derive(Default)]
struct Input { raw: Vec<u8>, names: Vec<u8>, raw_off: Vec<u32>, name_off: Vec<u32>, name_len: Vec<u32>,
    units: Vec<u32>, inc_first: Vec<u32>, inc_count: Vec<u32>, inc: [Vec<u32>; 4], std: Std }

impl Input {
    fn new(files: &Files) -> Self {
        let mut t = Input { units: (0..files.units as u32).map(|u| u + FIXED_FILES as u32).collect(), std: files.std, ..Default::default() };
        for (s, includes) in files.list.iter().zip(&files.includes) {
            t.raw_off.push(t.raw.len() as u32);
            t.name_off.push(t.names.len() as u32);
            t.name_len.push(s.name.len() as u32);
            t.raw.extend_from_slice(&s.bytes);
            t.raw.extend_from_slice(b"\n\0"); // ends the last line, then resets the lexer
            t.names.extend_from_slice(s.name.as_bytes());
            t.inc_first.push(t.inc[0].len() as u32);
            t.inc_count.push(includes.len() as u32);
            for (kind, name, to) in includes {
                for (column, v) in t.inc.iter_mut().zip([*kind, t.names.len() as u32, name.len() as u32, to.unwrap_or(u32::MAX)]) { column.push(v); }
                t.names.extend_from_slice(name);
            }
        }
        for column in &mut t.inc { if column.is_empty() { column.push(0); } }
        assert!(t.raw.len() <= MAX_SOURCE, "caller must check MAX_SOURCE");
        t
    }

    /// Raises capacities to a guess. Too small only costs a retry; the GPU reports what it needs.
    fn guess(&self, caps: &mut [u32; SLOTS]) {
        let (files, bytes, units) = (self.raw_off.len(), self.raw.len(), self.units.len());
        let room = if dump_request().is_some() { 32 } else { 1 }; // a dump is replayed where tables cannot grow
        let chunks = bytes.div_ceil(CHUNK_BYTES);
        let tokens = bytes * 3 / 8 + 64; // ordinary code has a token for every 2.7 to 3 bytes
        for (slot, n) in [
            (FILE, files), (RAW, bytes), (SRC, bytes + bytes / 8 + 4096), (RCHUNK, chunks), (CHUNK, chunks + chunks / 8 + 16),
            (REGION, chunks.div_ceil(CHUNK_BYTES) + 1), (LEX, tokens + tokens / 8 + 256), (TOK, tokens),
            (TU, units), (DIR, bytes / 48 + files + 64), (EVT, bytes / 64 + 64 * (units + 1)), (RNG, bytes / 48 + 64 * (units + 1)), (ASM, tokens),
            (SEG, tokens / 8 + 64), (POOL, tokens * 8 + 65536), (INC, self.inc[0].len()), (REQ, 256), (WSTK, 512 * units), (ROUND, (2 + bytes / 200_000).min(MAX_ROUNDS as usize / 2)), (XROUND, 2),
            (BRK, tokens), (FUNC, bytes / 32 + 16), (DS, tokens / 2), (DCL, tokens / 2), (EXPR, tokens / 2), (REC, tokens / 4 + 16), (LATE, tokens / 64 + 64), (ELEM, tokens / 16 + 64), (DUP, tokens / 64 + 64), (REF, tokens / 16 + 64), (SITE, tokens / 16 + 64),
            (INST, bytes / 32 + tokens / 16 + 4096 + 16), (IVAR, tokens.max(tokens / 2 + 32768)), (ITEM, tokens + tokens / 2 + 32768), (CAND, tokens / 2 + 4096), (JROW, tokens / 2 + 4096),
            (IMP, 1024), (STRS, u32::MAX as usize), (TEMPS, u32::MAX as usize), (DATA, u32::MAX as usize), (BSS, u32::MAX as usize),
            (CODE, u32::MAX as usize), (OUT, bytes * 4 + 8192), (DIAG, self.names.len() + 256 * (units + 1)),
            (TMP, u32::MAX as usize), (LINK, 16),
        ] { caps[slot as usize] = caps[slot as usize].max(n.saturating_mul(room).min(u32::MAX as usize) as u32); }
    }

    /// Capacities that follow from others.
    fn derive(caps: &mut [u32; SLOTS]) {
        let at = |s: u32| caps[s as usize] as usize;
        let tree = |n: usize| n / 15 + 16;
        let (hist, t1, t2, t3) = (Sort::hist_len(at(BRK).max(at(DCL)).max(at(DUP))), tree(at(TOK)), tree(at(DCL)), tree(at(DIR)));
        // The kernels size both hash tables from these capacities.
        let hash = |n: usize| (2 * n.max(32)).next_power_of_two();
        let (names, macros) = (hash(at(LEX)), hash(at(EVT)));
        for (slot, n) in [(HIST, hist), (TREE, t1), (TREE2, t2), (TREE3, t3), (NAME, names), (MAC, macros)] { caps[slot as usize] = n as u32; }
    }

    fn pipe(&self, gpu: &Gpu, caps: &[u32; SLOTS]) -> Result<Pipe> {
        let mut caps = *caps;
        Self::derive(&mut caps);
        let mut p = Pipe::new(gpu, &caps, &[(FILE, self.raw_off.len()), (RAW, self.raw.len()), (TU, self.units.len()), (INC, self.inc[0].len())])?;
        p.add("raw", gpu.upload_bytes(&self.raw)?);
        p.add("names", gpu.upload_bytes(&self.names)?);
        for (name, words) in [("raw_off", &self.raw_off), ("name_off", &self.name_off), ("name_len", &self.name_len), ("tu_file", &self.units),
            ("inc_first", &self.inc_first), ("inc_count", &self.inc_count), ("inc_kind", &self.inc[0]), ("inc_name", &self.inc[1]), ("inc_len", &self.inc[2]), ("inc_to", &self.inc[3])] {
            p.add(name, gpu.upload(words)?);
        }
        p.allocate(TABLES, &DEAD, &[ITEM, IVAR, CAND, INST, JROW])?;
        p.one("link_init", &format!("link {}", self.std.code()))?;
        Ok(p)
    }
}

/// Raw bytes to tokens (docs/DESIGN.md, section 5).
fn lex(p: &mut Pipe) -> Result<()> {
    p.one("splice_counts", "st")?;
    p.run(RCHUNK, "splice_count", "st raw raw_first")?;
    p.run(RCHUNK, "raw_lines", "st raw raw_nl")?;
    p.scan(RCHUNK, TMP, "raw_nl", "raw_nl")?;
    p.scan(RCHUNK, SRC, "raw_first", "raw_first")?;
    p.run(RCHUNK, "splice_copy", "st raw raw_first src")?;
    p.run(FILE, "splice_files", "st raw raw_first raw_off file_off")?;

    p.one("lex_counts", "st")?;
    p.run(CHUNK, "lex_func", "st src func link")?;
    resolve(p, "entry")?;
    p.run(CHUNK, "lex_skip", "st src entry func link")?;
    resolve(p, "skip")?;
    p.run(CHUNK, "lex_mark", "st src entry skip mark starts link")?;
    p.scan(CHUNK, LEX, "starts", "starts")?;
    p.run(LEX, "fits", "st")?; // stops here if the token tables are too small
    p.recheck();
    p.run(CHUNK, "lex_emit", "st mark starts lkind lpos llen")?;

    p.one("name_size", "st")?;
    p.run(NAME, "name_clear", "st name_tok")?;
    p.recheck();
    names(p)?;
    p.run(LEX, "name_keywords", "st lval name_kind lkind")
}

/// Gives each new name in LEX its ID, and finds the keywords.
fn names(p: &mut Pipe) -> Result<()> {
    p.run(LEX, "name_intern", "st src lkind lpos llen name_tok lval link")?;
    p.run(NAME, "name_classify", "st src lpos llen name_tok name_kind link")
}

/// Checks tables whose rows were handed out one by one.
fn pools(p: &mut Pipe, slots: &[u32]) -> Result<()> {
    p.one("pools", "ctx 0")?;
    p.recheck();
    for &s in slots { p.run(s, "fits", "st")?; }
    p.recheck();
    Ok(())
}

/// Tokens of all files to the tokens of each translation unit (section 6).
fn preprocess(p: &mut Pipe, scan_ahead: bool) -> Result<()> {
    p.one("lex_done", "ctx 0")?;
    p.pass(LEX, "lex_flags", 0)?;
    p.compact(LEX, DIR, "l1", "l0", "dir_tok")?;
    p.pass(DIR, "dir_parse", 0)?;
    if scan_ahead {
        p.pass(DIR, "inc_scan", 0)?;
        pools(p, &[REQ])?;
        p.one("need_files", "ctx 0")?;
        checkpoint(p, false)?;
    }
    p.scan(DIR, TMP, "d0", "dir_key")?;
    p.pass(DIR, "dir_keys", 0)?;
    tree(p, DIR, 3)?;
    p.pass(DIR, "dir_links", 0)?;

    p.pass(TU, "unit_init", 0)?;
    p.one("mac_size", "st")?;
    p.recheck();
    p.pass(MAC, "mac_clear", 0)?;
    let rounds = p.cap(ROUND) as u32;
    for r in 0..rounds { p.pass(TU, "walk", r | rounds << 16)?; }
    pools(p, &[SRC, LEX, EVT, RNG, REQ, POOL, ROUND])?;
    p.one("need_files", "ctx 0")?;
    checkpoint(p, false)?;

    p.scan(TU, TMP, "tu_rgs", "tu_rg")?;
    p.pass(RNG, "rng_place", 0)?;
    p.scan(RNG, ASM, "so_len", "so_at")?;
    p.pass(TU, "unit_text", 0)?;
    p.pass(ASM, "asm_fill", 0)?;
    p.compact(ASM, SEG, "a1", "a0", "seg_asm")?;
    let rounds = p.cap(XROUND) as u32;
    for r in 0..rounds { p.pass(SEG, "expand", r | rounds << 16)?; }
    pools(p, &[SRC, LEX, POOL, XROUND])?;
    p.pass(ASM, "cover_clear", 0)?;
    p.pass(SEG, "cover_mark", 0)?;
    p.scan(ASM, TMP, "a0", "a1")?;
    p.pass(ASM, "cover_count", 0)?;
    p.pass(TU, "diag_place", 1)?;
    checkpoint(p, false)?;
    p.scan(ASM, TOK, "a3", "a3")?;
    p.run(TOK, "fits", "st")?;
    p.recheck();
    p.pass(ASM, "text_emit", 0)?;
    p.pass(TU, "unit_tokens", 0)?;
    names(p)?;
    p.pass(TOK, "text_fill", 0)
}

/// Turns the chunk functions in `func` into the state at the start of each chunk.
fn resolve(p: &mut Pipe, entry: &str) -> Result<()> {
    p.run(REGION, "fn_reduce", "st func region")?;
    p.one("fn_top", "st region")?;
    p.run(REGION, "fn_down", &format!("st func region {entry}"))
}

pub struct Compiler { gpu: Gpu }

impl Compiler {
    pub fn new() -> Result<Self> { Ok(Compiler { gpu: Gpu::new()? }) }

    /// Prints GPU time per kernel to stderr after each run.
    pub fn set_profiling(&self, on: bool) { self.gpu.set_profiling(on); }

    /// Runs only the lexer. For tests and `--tokens`. Positions refer to the
    /// source after line splicing. End-of-file tokens are left out.
    pub fn tokens(&self, sources: &[Source], std: Std) -> Result<Vec<Token>> {
        let files = Files { list: sources.to_vec(), units: 0, includes: vec![vec![]; sources.len()], by_name: HashMap::new(), std };
        let input = Input::new(&files);
        let mut caps = [0; SLOTS];
        input.guess(&mut caps);
        let (_, tokens) = run_growing(&mut caps, |caps| {
            let mut p = input.pipe(&self.gpu, caps)?;
            lex(&mut p)?;
            let (s, d) = p.finish()?;
            let n = if s.state == State::Ok { s.count[LEX as usize] as usize } else { 0 };
            let (kind, pos, len) = (d.bytes("lkind", n)?, d.words("lpos", n)?, d.bytes("llen", 2 * n)?);
            let toks = (0..n).filter(|&i| kind[i] != 6).map(|i| Token { kind: kind[i], pos: pos[i], len: u16::from_le_bytes([len[2 * i], len[2 * i + 1]]) });
            Ok((s, toks.collect::<Vec<_>>()))
        })?;
        Ok(tokens)
    }

    pub fn compile(&self, sources: &[Source]) -> Result<Outcome> { self.compile_with(sources, &Options::default()) }

    pub fn compile_with(&self, sources: &[Source], options: &Options) -> Result<Outcome> {
        self.build(sources, options, |p| compile_passes(p, options.std), |d, s| d.bytes("out", s.count[OUT as usize] as usize))
            .map(|r| match r { Ok(image) => Outcome::Executable(image), Err(text) => Outcome::Errors(text) })
    }

    /// Runs only the preprocessor. Each line of the result has the tokens of one source line.
    pub fn preprocess(&self, sources: &[Source], options: &Options) -> Result<std::result::Result<Vec<u8>, String>> {
        self.build(sources, options, |_| Ok(()), |d, s| {
            let (n, src) = (s.count[TOK as usize] as usize, d.bytes("src", s.count[SRC as usize] as usize)?);
            let (pos, len, flags) = (d.words("pos", n)?, d.bytes("len", 2 * n)?, d.bytes("tflag", n)?);
            let mut out = vec![];
            for i in 0..n {
                let (at, len) = (pos[i] as usize, u16::from_le_bytes([len[2 * i], len[2 * i + 1]]) as usize);
                if src[at] == 0 { continue; } // end of a file
                if !out.is_empty() { out.push(if flags[i] & 1 != 0 { b'\n' } else { b' ' }); }
                out.extend_from_slice(&src[at..at + len]);
            }
            out.push(b'\n');
            Ok(out)
        })
    }

    /// Preprocesses, records the passes of `more`, and fetches a result. Starts
    /// again whenever the GPU asks for more memory or for headers.
    fn build<T>(&self, sources: &[Source], options: &Options, more: impl Fn(&mut Pipe) -> Result<()>,
        fetch: impl Fn(&Done, &Status) -> Result<T>) -> Result<std::result::Result<T, String>> {
        let mut files = Files::new(sources, options);
        let mut caps = [0; SLOTS];
        let mut seen = FIXED_FILES; // files that earlier attempts have read
        loop {
            // While new files may ask for headers, stop after the preprocessor: recording and skipping the other passes takes longer.
            let only_headers = files.list[seen..].iter().any(|f| mentions_files(&f.bytes));
            seen = files.list.len();
            let input = Input::new(&files);
            input.guess(&mut caps);
            let mut requests = vec![];
            let headers: usize = files.list[FIXED_FILES + files.units..].iter().map(|f| f.bytes.len()).sum();
            let scan_ahead = headers < SCAN_AHEAD;
            let (_, result) = run_growing(&mut caps, |caps| {
                if caps[ROUND as usize].max(caps[XROUND as usize]) > MAX_ROUNDS {
                    return Err(Error::Input("a macro expansion or directive sequence is too long".into()));
                }
                let mut p = input.pipe(&self.gpu, caps)?;
                lex(&mut p)?;
                preprocess(&mut p, scan_ahead)?;
                if !only_headers { more(&mut p)?; }
                p.run_custom("diag_size", "diag_place", "ctx 2")?;
                p.one("diag_text", "ctx")?;
                let (mut status, d) = p.finish()?;
                let result = match status.state {
                    State::Ok if only_headers => None,
                    State::Ok => Some(Ok(fetch(&d, &status)?)),
                    State::SourceError => {
                        let text = d.bytes("diag", status.count[DIAG as usize] as usize)?;
                        status.state = State::Ok; // the pipeline itself worked
                        Some(Err(String::from_utf8_lossy(&text).into_owned()))
                    }
                    State::NeedFiles => { requests = read_requests(&d, &status)?; None }
                    _ => None, // run_growing retries or fails
                };
                Ok((status, result))
            })?;
            if let Some(r) = result { return Ok(r); }
            files.answer(requests, options)?;
        }
    }
}

/// May this file ask for others? A directive hidden from this only costs an attempt.
fn mentions_files(text: &[u8]) -> bool { [&b"include"[..], b"embed"].iter().any(|w| text.windows(w.len()).any(|x| x == *w)) }

/// Headers are loaded before they are known to be needed up to this many bytes.
const SCAN_AHEAD: usize = 16 << 20;

/// Rounds after which the preprocessor gives up.
const MAX_ROUNDS: u32 = 256;

fn read_requests(d: &Done, s: &Status) -> Result<Vec<Request>> {
    let n = s.count[REQ as usize] as usize;
    let (from, kind, pos, len) = (d.words("req_from", n)?, d.words("req_kind", n)?, d.words("req_pos", n)?, d.words("req_len", n)?);
    let src = d.bytes("src", s.count[SRC as usize] as usize)?;
    let mut list: Vec<Request> = (0..n).map(|i| (from[i], kind[i], src[pos[i] as usize..][..len[i] as usize].to_vec())).collect();
    list.sort(); // the GPU's order varies between runs
    Ok(list)
}

fn compile_passes(p: &mut Pipe, std: Std) -> Result<()> {
    if std == Std::C23 { attributes(p)?; }
    syntax(p)?;
    for phase in 0..2 { declarations(p, phase)?; }
    resolve_types(p)?;
    expressions(p, std == Std::C23)?;
    generate(p)
}

/// Stops the pipeline here if any pass so far reported a source error.
fn checkpoint(p: &mut Pipe, last: bool) -> Result<()> {
    p.one("checkpoint", if last { "ctx 1" } else { "ctx 0" })?;
    p.recheck();
    Ok(())
}

/// Builds the tree used by nearest-smaller-value searches.
fn tree(p: &mut Pipe, slot: u32, source: u32) -> Result<()> {
    for level in 1..=6 { p.run_scaled(slot, 4 * level, "tree_build", &format!("ctx {}", level | source << 4))?; }
    Ok(())
}

/// Takes C23 attributes out of the program.
fn attributes(p: &mut Pipe) -> Result<()> {
    p.pass(TOK, "attr_clear", 0)?;
    p.pass(TOK, "attr_mark", 0)?;
    p.scan(TOK, TMP, "t1", "t2")?;
    p.pass(TU, "attr_units", 0)?;
    p.pass(TOK, "attr_move", 0)?;
    p.one("attr_count", "ctx 0")?;
    p.recheck();
    p.pass(TOK, "attr_back", 0)?;
    p.pass(TOK, "text_fill", 0)
}

/// Brackets and statement structure.
fn syntax(p: &mut Pipe) -> Result<()> {
    p.pass(TOK, "br_flag", 0)?;
    p.scan(TOK, TMP, "t0", "depth")?;
    p.compact(TOK, BRK, "t2", "t1", "br_tok")?;
    p.pass(TOK, "br_depth", 0)?;
    p.pass(BRK, "br_key", 0)?;
    p.sort(BRK, HIST, TMP, "br_key", "br_tok", 16)?;
    p.pass(BRK, "br_pair", 0)?;
    checkpoint(p, false)?;
    tree(p, TOK, 0)?;
    p.pass(TOK, "find_enclosing", 0)?;
    p.pass(TOK, "brace_kinds", 0)?;
    p.scan(TOK, TMP, "t1", "fn")?;
    p.compact(TOK, FUNC, "t2", "t1", "func_tok")?;
    checkpoint(p, false)?;
    p.pass(FUNC, "statements", 0)?;
    checkpoint(p, false)?;
    p.pass(TOK, "gotos", 0)?;
    checkpoint(p, false)
}

/// Finds declarations and builds the symbol table. Phase 1 uses the typedefs found by phase 0.
fn declarations(p: &mut Pipe, phase: u32) -> Result<()> {
    p.pass(TOK, "paren_kinds", phase)?;
    p.pass(TOK, "ds_flag", phase)?;
    p.compact(TOK, DS, "t2", "t1", "ds_tok")?;
    p.pass(DS, "ds_walk", phase)?;
    p.compact(TOK, DCL, "t2", "t3", "dcl_tok")?;
    checkpoint(p, false)?;
    p.pass(DCL, "dcl_link", 0)?;
    p.pass(DCL, "dcl_index", 0)?;
    p.pass(DCL, "dcl_walk", 0)?;
    checkpoint(p, false)?;
    p.pass(DCL, "sy_fill", 0)?;
    p.sort(DCL, HIST, TMP, "sy_key", "sy_dcl", 32)?;
    p.pass(NAME, "sy_clear", 0)?;
    p.pass(DCL, "sy_index", 0)?;
    tree(p, DCL, 2)?;
    p.pass(DCL, "sy_links", 0)
}

fn resolve_types(p: &mut Pipe) -> Result<()> {
    p.pass(DCL, "sy_check", 0)?;
    p.pass(TOK, "use_names", 0)?;
    checkpoint(p, false)?;
    p.pass(TOK, "tag_links", 0)?;
    p.pass(TOK, "canon_records", 0)?;
    p.pass(DCL, "canon_dcls", 0)?;
    p.pass(NAME, "link_clear", 0)?;
    p.pass(DCL, "link_defs", 0)?;
    p.pass(DCL, "link_uses", 0)?;
    checkpoint(p, false)
}

/// Tables that no kernel in gen.cl, image.cl or diag.cl reads, apart from `diag_place` for macros. Code generation takes their memory: 64 MiB of source needs nearly all that the GPU has,
/// and with more in use Windows moves some of it to the computer's own memory, which makes passes many times slower.
const DEAD: [&str; 21] = ["pool", "name_tok", "ext_def", "ext_tent", "num_val", "l0", "l1", "l2", "lval", "as_tok", "a0", "a1", "a2", "a3", "val", "depth", "tern", "qual", "elem", "br_tok", "br_key"];

/// Rounds allowed for sizes that depend on other sizes. Must match kernels/sizes.cl.
/// C23 has more, as each `auto` may need the one before it.
const ROUNDS: u32 = 24;
const ROUNDS_C23: u32 = 64;

/// Passes of `init_place` after the first. Must match kernels/types.cl.
const LIST_PASSES: u32 = 8;
/// Elements are numbered by doubling a distance this often. The result must end up in el_link0, so it is even.
const JUMPS: u32 = 26;

/// Numbers the elements of big initialiser lists.
fn elements(p: &mut Pipe) -> Result<()> {
    p.pass(TOK, "list_clear", 0)?;
    p.pass(TOK, "list_mark", 0)?;
    p.scan(TOK, TMP, "t0", "elem")?;
    p.pass(TOK, "el_flag", 0)?;
    p.compact(TOK, ELEM, "t2", "t1", "el_tok")?;
    p.pass(ELEM, "el_init", 0)?;
    for jump in 0..JUMPS { p.pass(ELEM, "el_jump", jump)?; }
    p.pass(ELEM, "el_runs", 0)?;
    p.pass(ELEM, "el_heads", 0)
}

fn expressions(p: &mut Pipe, c23: bool) -> Result<()> {
    p.pass(TOK, "ex_roles", 0)?;
    p.scan(TOK, TMP, "t0", "tern")?;
    p.pass(TOK, "ex_keys", 0)?;
    p.pass(TOK, "ex_closers", 0)?;
    p.pass(TOK, "numbers", 0)?;
    checkpoint(p, false)?;
    tree(p, TOK, 1)?;
    p.pass(TOK, "ex_tree", 0)?;
    p.compact(TOK, EXPR, "t2", "t1", "ex_tok")?;
    p.pass(DCL, "init_vars", 0)?;
    elements(p)?;
    p.pass(TOK, "rec_flag", 0)?;
    p.compact(TOK, REC, "t2", "t1", "rec_tok")?;
    p.pass(DCL, "rec_clear", 0)?;
    p.pass(REC, "rec_init", 0)?;
    if c23 {
        p.pass(DCL, "late_flag", 0)?;
        p.compact(DCL, LATE, "t_bss", "t_data", "late_dcl")?;
        p.pass(LATE, "late_init", 0)?;
    }
    for round in 1..=if c23 { ROUNDS_C23 } else { ROUNDS } {
        p.pass(REC, "resolve", round)?;
        if c23 { p.pass(LATE, "late_types", round)?; }
    }
    checkpoint(p, false)?;
    p.pass(EXPR, "ex_types", 0)?;
    p.pass(DCL, "alignments", 0)?;
    for pass in 0..=LIST_PASSES { p.pass(TOK, "init_place", pass)?; }
    p.pass(EXPR, "ex_context", 0)?;
    p.pass(EXPR, "init_check", 0)?;
    checkpoint(p, false)
}

/// Rounds that look for what main reaches. Must match kernels/gen.cl.
const LIVE_ROUNDS: u32 = 64;

/// How deep inlined calls can be inside each other. Must match kernels/gen.cl.
const INLINE_ROUNDS: u32 = 6;
/// Variables that still wait for others after this many rounds get no register.
const COLOUR_ROUNDS: u32 = 32;

/// Decides which calls are inlined, lists the code of every function with those in place, and gives variables registers.
fn inline(p: &mut Pipe) -> Result<()> {
    p.pass(FUNC, "inline_clear", 0)?;
    p.pass(TOK, "site_flag", 0)?;
    p.compact(TOK, SITE, "t2", "t1", "si_tok")?;
    for _ in 0..INLINE_ROUNDS {
        p.pass(SITE, "site_round", 0)?;
        p.pass(FUNC, "func_round", 0)?;
    }
    p.pass(TOK, "site_clear", 0)?;
    p.pass(SITE, "site_mark", 0)?;
    p.scan(TOK, TMP, "t0", "seq")?;
    p.scan(TOK, TMP, "t1", "seq_inst")?;
    p.scan(TOK, TMP, "t2", "seq_var")?;
    p.pass(REF, "ref_need", 0)?;
    p.pass(FUNC, "roots", 0)?;
    p.scan(FUNC, INST, "add_insts", "fn_inst")?;
    p.scan(FUNC, ITEM, "add_items", "fn_item")?;
    p.scan(FUNC, IVAR, "add_vars", "fn_var")?;
    p.pass(INST, "instances", 0)?;
    p.pass(ITEM, "items", 0)?;
    p.pass(INST, "results", 0)?;
    p.pass(IVAR, "var_spots", 0)?;
    p.pass(IVAR, "var_weights", 0)?;
    p.pass(ITEM, "row_uses", 0)?;
    p.pass(IVAR, "mem_flags", 0)?;
    p.pass(IVAR, "cand_flag", 0)?;
    p.compact(IVAR, CAND, "iv_self", "iv_flag", "cd_row")?;
    p.pass(IVAR, "copy_clear", 0)?;
    p.pass(ITEM, "copy_marks", 0)?;
    p.pass(CAND, "cand_lives", 0)?;
    p.pass(CAND, "cand_copies", 0)?;
    p.pass(CAND, "cand_range", 0)?;
    for round in 1..=COLOUR_ROUNDS { p.pass(CAND, "cand_round", round)?; }
    p.pass(CAND, "cand_done", 0)?;
    p.pass(INST, "result_homes", 0)?;
    p.pass(ITEM, "node_homes", 0)
}

/// Times that jumps are made shorter. Each may bring more of them within reach.
const JUMP_ROUNDS: u32 = 2;

fn generate(p: &mut Pipe) -> Result<()> {
    p.pass(DCL, "live_clear", 0)?;
    p.pass(TOK, "ref_flag", 0)?;
    p.compact(TOK, REF, "t2", "t1", "ref_tok")?;
    p.pass(REF, "ref_ends", 0)?;
    for round in 1..=LIVE_ROUNDS { p.pass(REF, "live", round)?; }
    p.one("import_clear", "ctx 0")?;
    p.pass(TOK, "import_uses", 0)?;
    p.one("import_layout", "ctx 0")?;
    p.pass(DCL, "data_sizes", 0)?;
    p.scan(DCL, DATA, "t_data", "dcl_data")?;
    p.scan(DCL, BSS, "t_bss", "dcl_bss")?;
    p.pass(TOK, "quiet_clear", 0)?;
    p.pass(TOK, "quiet_ranges", 0)?;
    p.pass(DCL, "quiet_static", 0)?;
    p.scan(TOK, TMP, "t0", "nocode")?;
    p.pass(TOK, "quiet", 0)?;
    p.pass(TOK, "loop_clear", 0)?;
    p.pass(TOK, "loop_marks", 0)?;
    p.scan(TOK, TMP, "t0", "nest")?;
    p.pass(DCL, "var_clear", 0)?;
    p.pass(TOK, "var_uses", 0)?;
    p.pass(DCL, "var_class", 0)?;
    p.pass(TOK, "places", 0)?;
    p.pass(TOK, "call_facts", 0)?;
    p.pass(TOK, "temps", 0)?;
    p.scan(TOK, TEMPS, "t0", "tmp_off")?;
    p.pass(TOK, "piece_types", 0)?;
    p.pass(DCL, "var_piece_count", 0)?;
    p.scan(DCL, TMP, "t_bss", "dcl_pc")?;
    p.one("piece_total", "ctx 0")?;
    p.pass(TOK, "slot_delta", 0)?;
    p.scan(TOK, TMP, "t1", "sd")?;
    p.pass(TOK, "effects", 0)?;
    p.scan(TOK, TMP, "t0", "eff")?;
    p.pass(TOK, "fold_nodes", 0)?;
    p.pass(TOK, "temp_piece_count", 0)?;
    p.scan(TOK, TMP, "t0", "tok_pc")?;
    p.pass(TOK, "string_sizes", 0)?;
    p.scan(TOK, STRS, "t0", "str_off")?;
    p.pass(DCL, "local_size", 0)?;
    p.scan(DCL, TMP, "dcl_size", "dcl_loc")?;
    p.pass(FUNC, "frames", 0)?;
    p.pass(TOK, "named_results", 0)?;
    p.pass(FUNC, "param_offsets", 0)?;
    p.pass(TOK, "frame_needs", 0)?;
    checkpoint(p, true)?;
    inline(p)?;
    p.pass(ITEM, "loop_moves", 0)?;
    p.scan(ITEM, TMP, "it_tmp", "it_at")?;
    p.pass(ITEM, "item_places", 0)?;
    p.pass(ITEM, "gen_code", 0)?;
    p.scan(ITEM, CODE, "it_len", "off")?;
    p.compact(ITEM, JROW, "it_tmp", "it_flag", "jr_row")?;
    for _ in 0..JUMP_ROUNDS {
        p.pass(JROW, "gen_code", 2)?;
        p.pass(JROW, "gen_code", 3)?;
        p.scan(ITEM, CODE, "it_len", "off")?;
    }
    p.one("image_layout", "ctx 0")?;
    p.pass(OUT, "image_clear", 0)?;
    p.recheck();
    p.one("image_headers", "ctx 0")?;
    p.pass(DCL, "data_places", 0)?;
    p.pass(ITEM, "gen_code", 1)?;
    p.pass(TOK, "write_strings", 0)?;
    p.pass(DCL, "dup_clear", 0)?;
    p.pass(TOK, "dup_objects", 0)?;
    p.pass(EXPR, "dup_flag", 0)?;
    p.compact(EXPR, DUP, "ex_row", "ex_dup", "dup_ex")?;
    p.pass(DUP, "dup_key", 0)?;
    p.sort(DUP, HIST, TMP, "dup_key", "dup_ex", 32)?;
    p.pass(DUP, "dup_drop", 0)?;
    p.pass(EXPR, "write_data", 0)
}
