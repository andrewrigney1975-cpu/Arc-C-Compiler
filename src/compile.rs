//! Records the compiler pipeline. The host knows table sizes and pass order,
//! but nothing about C: all decisions are made by the kernels.
use crate::{gpu::*, pipe::Pipe};

// Must match kernels/program.h.
const FILE: u32 = 0;
const SRC: u32 = 1;
const CHUNK: u32 = 2;
const REGION: u32 = 3;
const TOK: u32 = 4;
const FUNC: u32 = 5;
const INS: u32 = 6;
const CODE: u32 = 7;
const OUT: u32 = 8;
const DIAG: u32 = 9;
const RAW: u32 = 10;
const RCHUNK: u32 = 11;
const NAME: u32 = 12;
const CHUNK_BYTES: usize = 256;

/// Largest input; positions are 32-bit and the design targets 64 MiB.
pub const MAX_SOURCE: usize = 64 << 20;

pub struct Source { pub name: String, pub bytes: Vec<u8> }

#[derive(Debug, PartialEq)]
pub enum Outcome {
    Executable(Vec<u8>),
    /// Diagnostic text produced on the GPU.
    Errors(String),
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Token { pub kind: u8, pub pos: u32, pub len: u16 }

/// Source files joined into one buffer, plus tables describing them.
struct Input { raw: Vec<u8>, names: Vec<u8>, raw_off: Vec<u32>, name_off: Vec<u32>, name_len: Vec<u32> }

impl Input {
    fn new(sources: &[Source]) -> Self {
        let mut t = Input { raw: vec![], names: vec![], raw_off: vec![], name_off: vec![], name_len: vec![] };
        for s in sources {
            t.raw_off.push(t.raw.len() as u32);
            t.name_off.push(t.names.len() as u32);
            t.name_len.push(s.name.len() as u32);
            t.raw.extend_from_slice(&s.bytes);
            t.raw.extend_from_slice(b"\n\0"); // ends the last line, then resets the lexer
            t.names.extend_from_slice(s.name.as_bytes());
        }
        assert!(t.raw.len() <= MAX_SOURCE, "caller must check MAX_SOURCE");
        t
    }

    /// Starting capacities. Too small only costs a retry; the GPU reports what it needs.
    fn guess(&self) -> [u32; SLOTS] {
        let mut caps = [0; SLOTS];
        let (files, bytes) = (self.raw_off.len(), self.raw.len());
        let chunks = bytes.div_ceil(CHUNK_BYTES);
        let tokens = bytes / 3 + 64;
        for (slot, n) in [
            (FILE, files), (RAW, bytes), (SRC, bytes), (RCHUNK, chunks), (CHUNK, chunks),
            (REGION, chunks.div_ceil(CHUNK_BYTES)), (TOK, tokens), (NAME, (2 * tokens).next_power_of_two()),
            (FUNC, bytes / 32 + 16), (INS, bytes / 16 + 64), (CODE, bytes / 4 + 256), (OUT, bytes / 4 + 4096),
            (DIAG, self.names.len() + 96 * (files + 1)),
        ] { caps[slot as usize] = n as u32; }
        caps
    }

    fn pipe(&self, gpu: &Gpu, caps: &[u32; SLOTS]) -> Result<Pipe> {
        let mut p = Pipe::new(gpu, caps, &[(FILE, self.raw_off.len()), (RAW, self.raw.len())])?;
        p.add("raw", gpu.upload_bytes(&self.raw)?);
        p.add("names", gpu.upload_bytes(&self.names)?);
        p.add("raw_off", gpu.upload(&self.raw_off)?);
        p.add("name_off", gpu.upload(&self.name_off)?);
        p.add("name_len", gpu.upload(&self.name_len)?);
        Ok(p)
    }
}

/// Raw bytes to tokens (docs/DESIGN.md, section 5).
fn lex(p: &mut Pipe) -> Result<()> {
    p.tables(RCHUNK, 4, "raw_first")?;
    p.tables(RAW, 1, "src mark")?;
    p.tables(FILE, 4, "file_off")?;
    p.tables(CHUNK, 8, "func")?;
    p.tables(CHUNK, 4, "starts")?;
    p.tables(CHUNK, 1, "entry skip")?;
    p.tables(REGION, 8, "region")?;
    p.tables(TOK, 1, "kind")?;
    p.tables(TOK, 2, "len")?;
    p.tables(TOK, 4, "pos val")?;
    p.tables(NAME, 4, "name_tok")?;
    p.tables(NAME, 1, "name_kind")?;

    p.one("splice_counts", "st")?;
    p.run(RCHUNK, "splice_count", "st raw raw_first")?;
    p.scan(RCHUNK, SRC, "raw_first", "raw_first")?;
    p.run(RCHUNK, "splice_copy", "st raw raw_first src")?;
    p.run(FILE, "splice_files", "st raw raw_first raw_off file_off")?;

    p.one("lex_counts", "st")?;
    p.run(CHUNK, "lex_func", "st src func")?;
    resolve(p, "entry")?;
    p.run(CHUNK, "lex_skip", "st src entry func")?;
    resolve(p, "skip")?;
    p.run(CHUNK, "lex_mark", "st src entry skip mark starts")?;
    p.scan(CHUNK, TOK, "starts", "starts")?;
    p.run(TOK, "lex_fit", "st")?; // stops here if the token tables are too small
    p.recheck();
    p.run(CHUNK, "lex_emit", "st mark starts kind pos len")?;

    p.one("name_size", "st")?;
    p.run(NAME, "name_clear", "st name_tok")?;
    p.recheck();
    p.run(TOK, "name_intern", "st src kind pos len name_tok val")?;
    p.run(NAME, "name_classify", "st src pos len name_tok name_kind")?;
    p.run(TOK, "name_keywords", "st val name_kind kind")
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
    pub fn tokens(&self, sources: &[Source]) -> Result<Vec<Token>> {
        let input = Input::new(sources);
        let (_, tokens) = run_growing(&mut input.guess(), |caps| {
            let mut p = input.pipe(&self.gpu, caps)?;
            lex(&mut p)?;
            let (s, d) = p.finish()?;
            let n = if s.state == State::Ok { s.count[TOK as usize] as usize } else { 0 };
            let (kind, pos, len) = (d.bytes("kind", n)?, d.words("pos", n)?, d.bytes("len", 2 * n)?);
            let toks = (0..n).filter(|&i| kind[i] != 6).map(|i| Token { kind: kind[i], pos: pos[i], len: u16::from_le_bytes([len[2 * i], len[2 * i + 1]]) });
            Ok((s, toks.collect::<Vec<_>>()))
        })?;
        Ok(tokens)
    }

    pub fn compile(&self, sources: &[Source]) -> Result<Outcome> {
        let input = Input::new(sources);
        run_growing(&mut input.guess(), |caps| self.attempt(&input, caps)).map(|(_, out)| out)
    }

    fn attempt(&self, input: &Input, caps: &[u32; SLOTS]) -> Result<(Status, Outcome)> {
        let mut pipe = input.pipe(&self.gpu, caps)?;
        let p = &mut pipe;
        p.add("link", self.gpu.alloc(4)?);
        p.tables(FILE, 8, "file_err")?;
        p.tables(FILE, 4, "line line_start raw_pos")?;
        p.tables(DIAG, 1, "diag")?;
        p.one("link_init", "link")?;
        p.run(FILE, "diag_init", "st file_err line line_start raw_pos")?;
        lex(p)?;

        p.tables(TOK, 4, "size is_func this")?;
        p.tables(TOK, 2, "fail")?;
        p.tables(FUNC, 4, "func_tok func_value")?;
        p.tables(NAME, 4, "name_def")?;
        p.run(TOK, "parse_match", "st src kind pos len size is_func fail this")?;
        p.run(TOK, "parse_check", "st kind pos file_off size fail file_err link")?;
        p.compact(TOK, FUNC, "this", "is_func", "func_tok")?;
        p.run(NAME, "name_clear", "st name_def")?;
        p.run(FUNC, "func_first", "st val func_tok name_def")?;
        p.run(FUNC, "func_values", "st src kind pos len val file_off func_tok size name_def func_value file_err link")?;

        p.tables(INS, 2, "op")?;
        p.tables(INS, 4, "imm target off")?;
        p.tables(OUT, 1, "out")?;
        p.one("gen_size", "st 0 link")?;
        p.recheck();
        p.run(INS, "gen_ins", "st link func_value op imm target off")?;
        p.scan(INS, CODE, "off", "off")?;
        p.one("pe_size", "st")?;
        p.run(OUT, "pe_clear", "st out")?;
        p.recheck();
        p.one("pe_headers", "st out")?;
        p.run(INS, "encode", "st op imm target off out")?;

        p.run_custom("diag_size", "diag_lines", "st raw raw_first raw_off file_err line line_start raw_pos")?;
        p.one("diag_text", "st names name_off name_len raw_off file_err line line_start raw_pos link diag")?;

        let (mut status, d) = pipe.finish()?;
        let count = |slot: u32| status.count[slot as usize] as usize;
        let result = match status.state {
            State::Ok => Outcome::Executable(d.bytes("out", count(OUT))?),
            State::SourceError => {
                let text = d.bytes("diag", count(DIAG))?;
                status.state = State::Ok; // the pipeline itself worked
                Outcome::Errors(String::from_utf8_lossy(&text).into_owned())
            }
            _ => Outcome::Errors(String::new()), // run_growing retries or fails
        };
        Ok((status, result))
    }
}
