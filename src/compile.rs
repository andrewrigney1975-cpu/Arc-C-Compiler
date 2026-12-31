//! Records the compiler pipeline. The host knows table sizes and pass order,
//! but nothing about C: all decisions are made by the kernels.
use crate::{gpu::*, pipe::Pipe, prims::Sort};

/// Slots and tables generated from `kernels/tables.txt`.
#[allow(dead_code)]
mod tables {
    include!(concat!(env!("OUT_DIR"), "/tables.rs"));
}
use tables::*;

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
            (BRK, tokens), (FUNC, bytes / 32 + 16), (DS, tokens / 2), (DCL, tokens / 2), (EXPR, tokens / 2), (REC, tokens / 4 + 16),
            (IMP, 1024), (STRS, u32::MAX as usize), (TEMPS, u32::MAX as usize), (DATA, u32::MAX as usize), (BSS, u32::MAX as usize),
            (CODE, u32::MAX as usize), (OUT, bytes * 4 + 8192), (DIAG, self.names.len() + 128 * (files + 1)),
            (TMP, u32::MAX as usize), (LINK, 16),
        ] { caps[slot as usize] = n as u32; }
        Self::derive(&mut caps);
        caps
    }

    /// Capacities that follow from others.
    fn derive(caps: &mut [u32; SLOTS]) {
        let at = |s: u32| caps[s as usize] as usize;
        let tree = |n: usize| n / 15 + 16;
        let (hist, t1, t2) = (Sort::hist_len(at(BRK).max(at(DCL))), tree(at(TOK)), tree(at(DCL)));
        for (slot, n) in [(HIST, hist), (TREE, t1), (TREE2, t2)] { caps[slot as usize] = n as u32; }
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
            p.allocate(TABLES)?;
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
        let mut caps = *caps;
        Input::derive(&mut caps);
        let mut pipe = input.pipe(&self.gpu, &caps)?;
        let p = &mut pipe;
        p.allocate(TABLES)?;
        p.one("link_init", "link")?;
        p.run(FILE, "diag_init", "st file_err line line_start raw_pos")?;
        lex(p)?;
        syntax(p)?;
        for phase in 0..2 { declarations(p, phase)?; }
        resolve_types(p)?;
        expressions(p)?;
        generate(p)?;
        p.run_custom("diag_size", "diag_lines", "st raw raw_first raw_off file_err line line_start raw_pos")?;
        p.one("diag_text", "ctx")?;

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

/// Rounds allowed for sizes that depend on other sizes. Must match kernels/sizes.cl.
const ROUNDS: u32 = 24;

fn expressions(p: &mut Pipe) -> Result<()> {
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
    p.pass(TOK, "rec_flag", 0)?;
    p.compact(TOK, REC, "t2", "t1", "rec_tok")?;
    p.pass(DCL, "rec_clear", 0)?;
    p.pass(REC, "rec_init", 0)?;
    for round in 1..=ROUNDS { p.pass(REC, "resolve", round)?; }
    checkpoint(p, false)?;
    p.pass(EXPR, "ex_types", 0)?;
    p.pass(TOK, "init_place", 0)?;
    p.pass(EXPR, "ex_context", 0)?;
    p.pass(EXPR, "init_check", 0)?;
    checkpoint(p, false)
}

fn generate(p: &mut Pipe) -> Result<()> {
    p.one("import_clear", "ctx 0")?;
    p.pass(TOK, "import_uses", 0)?;
    p.one("import_layout", "ctx 0")?;
    p.pass(TOK, "string_sizes", 0)?;
    p.scan(TOK, STRS, "t0", "str_off")?;
    p.pass(DCL, "data_sizes", 0)?;
    p.scan(DCL, DATA, "t_data", "dcl_data")?;
    p.scan(DCL, BSS, "t_bss", "dcl_bss")?;
    p.pass(TOK, "quiet_clear", 0)?;
    p.pass(TOK, "quiet_ranges", 0)?;
    p.pass(DCL, "quiet_static", 0)?;
    p.scan(TOK, TMP, "t0", "nocode")?;
    p.pass(TOK, "quiet", 0)?;
    p.pass(DCL, "local_size", 0)?;
    p.scan(DCL, TMP, "dcl_size", "dcl_loc")?;
    p.pass(TOK, "temps", 0)?;
    p.scan(TOK, TEMPS, "t0", "tmp_off")?;
    p.pass(FUNC, "frames", 0)?;
    p.pass(DCL, "local_offsets", 0)?;
    p.pass(FUNC, "param_offsets", 0)?;
    p.pass(TOK, "slot_delta", 0)?;
    p.scan(TOK, TMP, "t1", "sd")?;
    p.pass(TOK, "frame_needs", 0)?;
    checkpoint(p, true)?;
    p.pass(TOK, "gen_code", 0)?;
    p.scan(TOK, CODE, "t0", "off")?;
    p.one("image_layout", "ctx 0")?;
    p.pass(OUT, "image_clear", 0)?;
    p.recheck();
    p.one("image_headers", "ctx 0")?;
    p.pass(DCL, "data_places", 0)?;
    p.pass(TOK, "gen_code", 1)?;
    p.pass(TOK, "write_strings", 0)?;
    p.pass(EXPR, "write_data", 0)
}
