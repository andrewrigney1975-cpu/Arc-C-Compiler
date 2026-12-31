//! Records the compiler pipeline. The host knows table sizes and pass order,
//! but nothing about C: all decisions are made by the kernels.
use crate::{args, gpu::*, prims::*};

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

struct Input {
    files: usize, bytes: usize, names_len: usize,
    src: Buffer, names: Buffer,
    file_off: Buffer, file_len: Buffer, name_off: Buffer, name_len: Buffer,
}

impl Input {
    fn new(gpu: &Gpu, sources: &[Source]) -> Result<Self> {
        let (mut src, mut names) = (vec![], vec![]);
        let mut t: [Vec<u32>; 4] = Default::default();
        for s in sources {
            t[0].push(src.len() as u32);
            t[1].push(s.bytes.len() as u32);
            t[2].push(names.len() as u32);
            t[3].push(s.name.len() as u32);
            src.extend_from_slice(&s.bytes);
            src.extend_from_slice(b"\n\0"); // ends the last line, then resets the lexer
            names.extend_from_slice(s.name.as_bytes());
        }
        assert!(src.len() <= MAX_SOURCE, "caller must check MAX_SOURCE");
        Ok(Input {
            files: sources.len(), bytes: src.len(), names_len: names.len(),
            src: gpu.upload_bytes(&src)?, names: gpu.upload_bytes(&names)?,
            file_off: gpu.upload(&t[0])?, file_len: gpu.upload(&t[1])?,
            name_off: gpu.upload(&t[2])?, name_len: gpu.upload(&t[3])?,
        })
    }
}

/// Records sizing passes that share one table of indirect group counts.
struct Sizer { buf: Buffer, used: usize }

impl Sizer {
    fn new(gpu: &Gpu) -> Result<Self> { Ok(Sizer { buf: gpu.alloc(3 * 32)?, used: 0 }) }

    fn next(&mut self) -> usize { self.used += 1; self.used - 1 }

    /// One work-item per element of `slot`, provided the slot fits its buffers.
    fn items(&mut self, r: &mut Recorder, st: &StatusBlock, slot: u32) -> Result<usize> {
        let (i, pass) = (self.next(), r.passes());
        r.single("size_pass", args![&st.buf, pass, slot, WG, slot, &self.buf, i as u32])?;
        Ok(i)
    }
}

struct Tokens { kind: Buffer, pos: Buffer, len: Buffer }

/// Buffers and passes of the lexer.
struct Lexer { func: Buffer, region: Buffer, entry: Buffer, skip: Buffer, mark: Buffer, starts: Buffer, scan: Scan, tok: Tokens }

impl Lexer {
    fn new(gpu: &Gpu, bytes: usize, tokens: usize) -> Result<Self> {
        let chunks = bytes.div_ceil(CHUNK_BYTES);
        Ok(Lexer {
            func: gpu.alloc(2 * chunks)?, region: gpu.alloc(2 * chunks.div_ceil(CHUNK_BYTES))?,
            entry: gpu.alloc_bytes(chunks)?, skip: gpu.alloc_bytes(chunks)?,
            mark: gpu.alloc_bytes(bytes)?, starts: gpu.alloc(chunks)?, scan: Scan::new(gpu, chunks)?,
            tok: Tokens { kind: gpu.alloc_bytes(tokens)?, pos: gpu.alloc(tokens)?, len: gpu.alloc_bytes(2 * tokens)? },
        })
    }

    /// Returns the size index for one work-item per token.
    fn record(&self, r: &mut Recorder, st: &StatusBlock, z: &mut Sizer, input: &Input) -> Result<usize> {
        let (s, src) = (&st.buf, &input.src);
        r.single("lex_counts", args![s])?;
        let chunk = z.items(r, st, CHUNK)?;
        let region = z.items(r, st, REGION)?;
        let resolve = |r: &mut Recorder, entry: &Buffer, z: &Sizer| {
            r.sized("fn_reduce", &z.buf, region, args![s, &self.func, &self.region])?;
            r.single("fn_top", args![s, &self.region])?;
            r.sized("fn_down", &z.buf, region, args![s, &self.func, &self.region, entry])
        };
        r.sized("lex_func", &z.buf, chunk, args![s, src, &self.func])?;
        resolve(r, &self.entry, z)?;
        r.sized("lex_skip", &z.buf, chunk, args![s, src, &self.entry, &self.func])?;
        resolve(r, &self.skip, z)?;
        r.sized("lex_mark", &z.buf, chunk, args![s, src, &self.entry, &self.skip, &self.mark, &self.starts])?;
        self.scan.size(r, st, CHUNK, TOK)?;
        self.scan.record(r, st, CHUNK, TOK, &self.starts, &self.starts)?;
        let tok = z.items(r, st, TOK)?; // stops here if the token tables are too small
        let chunk = z.items(r, st, CHUNK)?;
        r.sized("lex_emit", &z.buf, chunk, args![s, &self.mark, &self.starts, &self.tok.kind, &self.tok.pos, &self.tok.len])?;
        Ok(tok)
    }
}

pub struct Compiler { gpu: Gpu }

impl Compiler {
    pub fn new() -> Result<Self> { Ok(Compiler { gpu: Gpu::new()? }) }

    /// Starting capacities. Too small only costs a retry; the GPU reports what it needs.
    fn guess(input: &Input) -> [u32; SLOTS] {
        let mut caps = [0; SLOTS];
        let chunks = input.bytes.div_ceil(CHUNK_BYTES);
        for (slot, n) in [
            (FILE, input.files), (SRC, input.bytes), (CHUNK, chunks), (REGION, chunks.div_ceil(CHUNK_BYTES)),
            (TOK, input.bytes / 3 + 64), (FUNC, input.bytes / 32 + 16), (INS, input.bytes / 16 + 64),
            (CODE, input.bytes / 4 + 256), (OUT, input.bytes / 4 + 4096),
            (DIAG, input.names_len + 96 * (input.files + 1)),
        ] { caps[slot as usize] = n as u32; }
        caps
    }

    fn status(&self, input: &Input, caps: &[u32; SLOTS]) -> Result<StatusBlock> {
        let st = StatusBlock::new(&self.gpu)?;
        let mut slots: Vec<_> = (0..SLOTS as u32).map(|s| (s, 0, caps[s as usize])).collect();
        slots[FILE as usize].1 = input.files as u32;
        slots[SRC as usize].1 = input.bytes as u32;
        st.reset(&self.gpu, &slots)?;
        Ok(st)
    }

    /// Runs only the lexer. For tests and `--tokens`.
    pub fn tokens(&self, sources: &[Source]) -> Result<Vec<Token>> {
        let gpu = &self.gpu;
        let input = Input::new(gpu, sources)?;
        let (_, tokens) = run_growing(&mut Self::guess(&input), |caps| {
            let st = self.status(&input, caps)?;
            let lex = Lexer::new(gpu, input.bytes, caps[TOK as usize] as usize)?;
            let (mut z, mut r) = (Sizer::new(gpu)?, gpu.recorder()?);
            lex.record(&mut r, &st, &mut z, &input)?;
            r.finish()?.run()?;
            let s = st.read(gpu)?;
            let n = if s.state == State::Ok { s.count[TOK as usize] as usize } else { 0 };
            let (kind, pos, len) = (gpu.read_bytes(&lex.tok.kind, n)?, gpu.read(&lex.tok.pos, n)?, gpu.read_bytes(&lex.tok.len, 2 * n)?);
            let toks = (0..n).map(|i| Token { kind: kind[i], pos: pos[i], len: u16::from_le_bytes([len[2 * i], len[2 * i + 1]]) });
            Ok((s, toks.collect::<Vec<_>>()))
        })?;
        Ok(tokens)
    }

    pub fn compile(&self, sources: &[Source]) -> Result<Outcome> {
        let input = Input::new(&self.gpu, sources)?;
        run_growing(&mut Self::guess(&input), |caps| self.attempt(&input, caps)).map(|(_, out)| out)
    }

    fn attempt(&self, input: &Input, caps: &[u32; SLOTS]) -> Result<(Status, Outcome)> {
        let gpu = &self.gpu;
        let cap = |slot: u32| caps[slot as usize] as usize;
        let st = self.status(input, caps)?;
        let s = &st.buf;
        let lex = Lexer::new(gpu, input.bytes, cap(TOK))?;
        let (kind, pos, len, src) = (&lex.tok.kind, &lex.tok.pos, &lex.tok.len, &input.src);
        let (file_off, file_len) = (&input.file_off, &input.file_len);
        let link = gpu.alloc(4)?;
        let (file_err, line, line_start) = (gpu.alloc(2 * input.files)?, gpu.alloc(input.files)?, gpu.alloc(input.files)?);
        let (size, is_func, fail, this) = (gpu.alloc(cap(TOK))?, gpu.alloc(cap(TOK))?, gpu.alloc_bytes(2 * cap(TOK))?, gpu.alloc(cap(TOK))?);
        let funcs = Compact::new(gpu, cap(TOK))?;
        let (func_tok, func_value) = (gpu.alloc(cap(FUNC))?, gpu.alloc(cap(FUNC))?);
        let (op, imm, target, off) = (gpu.alloc_bytes(2 * cap(INS))?, gpu.alloc(cap(INS))?, gpu.alloc(cap(INS))?, gpu.alloc(cap(INS))?);
        let offsets = Scan::new(gpu, cap(INS))?;
        let (out, diag) = (gpu.alloc_bytes(cap(OUT))?, gpu.alloc_bytes(cap(DIAG))?);

        let (mut z, mut rec) = (Sizer::new(gpu)?, gpu.recorder()?);
        let r = &mut rec;
        r.single("link_init", args![&link])?;
        let file = z.items(r, &st, FILE)?;
        r.sized("diag_init", &z.buf, file, args![s, &file_err, &line, &line_start])?;

        let tok = lex.record(r, &st, &mut z, input)?;

        r.sized("parse_match", &z.buf, tok, args![s, src, kind, pos, len, file_off, file_len, &size, &is_func, &fail, &this])?;
        r.sized("parse_check", &z.buf, tok, args![s, pos, file_off, file_len, &size, &fail, &file_err, &link])?;
        funcs.record(r, &st, TOK, FUNC, &this, &is_func, &func_tok)?;
        let func = z.items(r, &st, FUNC)?;
        r.sized("find_main", &z.buf, func, args![s, src, kind, pos, len, &func_tok, &link])?;
        r.sized("func_values", &z.buf, func, args![s, src, kind, pos, len, &func_tok, &size, &func_value])?;

        let pass = r.passes();
        r.single("gen_size", args![s, pass, &link])?;
        let ins = z.items(r, &st, INS)?;
        r.sized("gen_ins", &z.buf, ins, args![s, &link, &func_value, &op, &imm, &target, &off])?;
        offsets.size(r, &st, INS, CODE)?;
        offsets.record(r, &st, INS, CODE, &off, &off)?;
        r.single("pe_size", args![s])?;
        // Checks both output slots before anything is written to the image.
        z.items(r, &st, CODE)?;
        let clear = z.items(r, &st, OUT)?;
        let ins = z.items(r, &st, INS)?;
        r.sized("pe_clear", &z.buf, clear, args![s, &out])?;
        r.single("pe_headers", args![s, &out])?;
        r.sized("encode", &z.buf, ins, args![s, &op, &imm, &target, &off, &out])?;

        let lines = z.next();
        r.single("diag_size", args![s, &z.buf, lines as u32])?;
        r.sized("diag_lines", &z.buf, lines, args![s, src, file_off, &file_err, &line, &line_start])?;
        r.single("diag_text", args![s, &input.names, &input.name_off, &input.name_len, file_off, &file_err, &line, &line_start, &link, &diag])?;
        rec.finish()?.run()?;

        let mut status = st.read(gpu)?;
        let count = |slot: u32| status.count[slot as usize] as usize;
        let result = match status.state {
            State::Ok => Outcome::Executable(gpu.read_bytes(&out, count(OUT))?),
            State::SourceError => {
                let text = gpu.read_bytes(&diag, count(DIAG))?;
                status.state = State::Ok; // the pipeline itself worked
                Outcome::Errors(String::from_utf8_lossy(&text).into_owned())
            }
            _ => Outcome::Errors(String::new()), // run_growing retries or fails
        };
        Ok((status, result))
    }
}
