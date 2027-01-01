//! Compiles every kernels/*.cl file with Intel's `ocloc`. Both the native binary
//! and the SPIR-V are embedded; the host falls back to SPIR-V if the driver
//! rejects the native one.
use std::{env, fs, path::{Path, PathBuf}, process::Command};

include!("lexgen.rs");

fn find_ocloc() -> PathBuf {
    if let Some(p) = env::var_os("ARCCC_OCLOC") {
        return p.into();
    }
    let root = env::var_os("ONEAPI_ROOT")
        .map(PathBuf::from)
        .unwrap_or_else(|| r"C:\Program Files (x86)\Intel\oneAPI".into());
    let p = root.join(r"ocloc\latest\bin\ocloc.exe");
    if p.exists() { p } else { "ocloc".into() }
}

fn by_ext(dir: &Path, ext: &str) -> PathBuf {
    fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().path())
        .find(|p| p.extension().is_some_and(|e| e == ext))
        .unwrap_or_else(|| panic!("ocloc produced no .{ext} file in {}", dir.display()))
}

/// Fails the build if a kernel contains a function call; see kernels/common.h.
fn reject_calls(ocloc: &Path, bin: &Path, dir: &Path) {
    let _ = fs::remove_dir_all(dir);
    let r = Command::new(ocloc).args(["disasm", "-device", "dg2-g10", "-file"]).arg(bin).arg("-dump").arg(dir).env("TMP", dir.parent().unwrap()).env("TEMP", dir.parent().unwrap()).output().unwrap();
    assert!(r.status.success(), "cannot disassemble {}", bin.display());
    let mut kernels = 0;
    for p in fs::read_dir(dir).unwrap().map(|e| e.unwrap().path()).filter(|p| p.extension().is_some_and(|e| e == "asm")) {
        kernels += 1;
        // An instruction is `(W&f0.0) call (16|M0) ...`; the leading part is optional.
        let calls = fs::read_to_string(&p).unwrap().lines().filter(|l| l.split_whitespace().take(3).any(|w| w == "call" || w == "calla")).count();
        assert!(calls == 0, "{}: {calls} function calls, which can hang the GPU", p.display());
    }
    assert!(kernels > 0, "no kernels found in {}", bin.display());
}

/// Generates the C struct of table pointers and the matching Rust list.
fn pipeline_tables(text: &str) -> (String, String) {
    let (mut c, mut fields, mut rust, mut rows) = (String::new(), String::new(), String::new(), String::new());
    for line in text.lines().filter(|l| !l.starts_with('#')) {
        let mut w = line.split_whitespace();
        let (Some(slot), Some(ty)) = (w.next(), w.next()) else { continue };
        if slot == "slots" {
            for (i, s) in std::iter::once(ty).chain(w).enumerate() {
                c += &format!("#define S_{s} {i}\n");
                rust += &format!("pub const {s}: u32 = {i};\n");
            }
            continue;
        }
        let width = match ty { "uchar" => 1, "ushort" => 2, "uint" => 4, "ulong" => 8, _ => panic!("type {ty}") };
        for name in w {
            fields += &format!("    global {ty} *{name};\n");
            rows += &format!("    ({name:?}, {slot}, {width}),\n");
        }
    }
    c += &format!("typedef struct {{\n    global uint *st;\n{fields}}} Ctx;\n");
    rust += &format!("/// Name, slot, and bytes per row, in `Ctx` order after `st`.\npub const TABLES: &[(&str, u32, usize)] = &[\n{rows}];\n");
    (c, rust)
}

/// Generates the sorted table of importable functions from kernels/imports.txt.
fn import_tables(text: &str) -> String {
    let (mut dlls, mut names) = (vec![], vec![]);
    for w in text.lines().filter(|l| !l.starts_with('#')).flat_map(str::split_whitespace) {
        if w.ends_with(".dll") { dlls.push(w) } else { names.push((w, dlls.len() - 1)) }
    }
    names.sort();
    let table = |items: &[&str]| {
        let (mut at, mut offsets) = (0, String::from("0"));
        for s in items { at += s.len(); offsets += &format!(", {at}"); }
        (items.concat(), offsets, at)
    };
    let index = |n: &str| names.iter().position(|x| x.0 == n).unwrap();
    let (chars, at, _) = table(&names.iter().map(|x| x.0).collect::<Vec<_>>());
    let (dll_chars, dll_at, dll_len) = table(&dlls);
    let owner: Vec<_> = names.iter().map(|x| x.1.to_string()).collect();
    format!("#define IMPORT_COUNT {}\n#define DLL_COUNT {}\n#define DLL_NAMES_SIZE {}\n#define IMPORT_EXIT {}\n#define IMPORT_GETMAINARGS {}\n#define IMPORT_SQRT {}\n\
        constant char import_names[] = \"{chars}\";\nconstant ushort import_at[] = {{{at}}};\nconstant uchar import_dll[] = {{{}}};\n\
        constant char dll_names[] = \"{dll_chars}\";\nconstant ushort dll_at[] = {{{dll_at}}};\n",
        names.len(), dlls.len(), dll_len + dlls.len(), index("exit"), index("__getmainargs"), index("sqrt"), owner.join(","))
}

fn main() {
    println!("cargo:rerun-if-changed=kernels");
    println!("cargo:rerun-if-changed=lexgen.rs");
    println!("cargo:rerun-if-changed=include");
    println!("cargo:rerun-if-env-changed=ARCCC_OCLOC");
    println!("cargo:rerun-if-env-changed=ONEAPI_ROOT");
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let ocloc = find_ocloc();
    // Build from a copy next to the generated header, so includes need no quoting.
    let work = out.join("kernels");
    let _ = fs::remove_dir_all(&work);
    fs::create_dir_all(&work).unwrap();
    for e in fs::read_dir("kernels").unwrap() {
        let p = e.unwrap().path();
        fs::copy(&p, work.join(p.file_name().unwrap())).unwrap();
    }
    fs::write(work.join("lex_tables.h"), lex_tables()).unwrap();
    fs::write(work.join("imports.h"), import_tables(&fs::read_to_string("kernels/imports.txt").unwrap())).unwrap();
    let (header, rust) = pipeline_tables(&fs::read_to_string("kernels/tables.txt").unwrap());
    fs::write(work.join("tables.h"), header).unwrap();
    fs::write(out.join("tables.rs"), rust).unwrap();
    let mut files: Vec<_> = fs::read_dir("kernels")
        .unwrap()
        .map(|e| e.unwrap().path())
        .filter(|p| p.extension().is_some_and(|e| e == "cl"))
        .collect();
    files.sort();
    let mut headers: Vec<_> = fs::read_dir("include").unwrap().map(|e| fs::canonicalize(e.unwrap().path()).unwrap()).collect();
    headers.sort();
    let rows: String = headers.iter().map(|p| format!("({:?}, include_bytes!({:?})),\n", p.file_name().unwrap().to_str().unwrap(), p)).collect();
    fs::write(out.join("headers.rs"), format!("/// The C library headers in `include`.\npub static HEADERS: &[(&str, &[u8])] = &[\n{rows}];\n")).unwrap();
    let mut table = String::from("pub static MODULES: &[(&str, &[u8], &[u8])] = &[\n");
    for f in files {
        let name = f.file_stem().unwrap().to_str().unwrap().to_owned();
        let dir = out.join(&name);
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let r = Command::new(&ocloc)
            .args(["compile", "-device", "dg2-g10", "-options", "-cl-std=CL3.0 -I . -Werror", "-file"])
            .arg(f.file_name().unwrap())
            .current_dir(&work)
            .arg("-out_dir")
            .arg(&dir)
            .env("TMP", &out)
            .env("TEMP", &out)
            .output()
            .unwrap_or_else(|e| panic!("cannot run {}: {e}. Set ARCCC_OCLOC.", ocloc.display()));
        if !r.status.success() {
            panic!("{} failed:\n{}{}", f.display(), String::from_utf8_lossy(&r.stdout), String::from_utf8_lossy(&r.stderr));
        }
        reject_calls(&ocloc, &by_ext(&dir, "bin"), &out.join("asm"));
        table += &format!(
            "({name:?}, include_bytes!({:?}), include_bytes!({:?})),\n",
            by_ext(&dir, "bin"), by_ext(&dir, "spv")
        );
    }
    table += "];\n";
    fs::write(out.join("modules.rs"), table).unwrap();
}
