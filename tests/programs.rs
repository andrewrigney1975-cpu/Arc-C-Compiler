//! Compiles every program in tests/c (C99), tests/c11 and tests/c23 with arccc and with Clang, then compares
//! exit code and output. A directory is
//! compiled as one multi-file program. Set ARCCC_CLANG to choose the Clang.
use arccc::compile::*;
use std::{fs, path::{Path, PathBuf}, process::Command};

fn clang() -> PathBuf {
    std::env::var_os("ARCCC_CLANG").map(PathBuf::from)
        .unwrap_or_else(|| r"C:\Program Files (x86)\Intel\oneAPI\compiler\latest\bin\compiler\clang.exe".into())
}

fn run(exe: &Path) -> (Option<i32>, String) {
    let out = Command::new(exe).output().unwrap();
    (out.status.code(), String::from_utf8_lossy(&out.stdout).replace("\r\n", "\n"))
}

#[test]
fn programs_behave_as_with_clang() {
    let c = Compiler::new().unwrap();
    let tmp = PathBuf::from(env!("CARGO_TARGET_TMPDIR"));
    let mut failures = vec![];
    let mut entries: Vec<_> = ["tests/c", "tests/c11", "tests/c23"].iter().flat_map(|d| fs::read_dir(d).unwrap()).map(|e| e.unwrap().path()).collect();
    entries.sort();
    assert!(!entries.is_empty());
    for path in entries {
        let std = if path.starts_with("tests/c23") { ("-std=c23", Std::C23) } else if path.starts_with("tests/c11") { ("-std=c11", Std::C11) } else { ("-std=c99", Std::C99) };
        let name = path.file_stem().unwrap().to_str().unwrap().to_owned();
        let mut files = if path.is_dir() {
            fs::read_dir(&path).unwrap().map(|e| e.unwrap().path()).filter(|p| p.extension().is_some_and(|e| e == "c")).collect()
        } else { vec![path] };
        files.sort();
        let (theirs, ours) = (tmp.join(format!("{name}-clang.exe")), tmp.join(format!("{name}-arccc.exe")));
        let r = Command::new(clang()).env("TMP", &tmp).env("TEMP", &tmp).args([std.0, "-O0", "-w", "-D_CRT_SECURE_NO_WARNINGS", "-o"]).arg(&theirs).arg("-L").arg(clang().join(r"..\..\..\lib")).args(&files).arg("-llegacy_stdio_definitions").output().unwrap();
        assert!(r.status.success(), "Clang rejects {name}:\n{}", String::from_utf8_lossy(&r.stderr));
        let sources: Vec<_> = files.iter().map(|p| Source { name: p.display().to_string(), bytes: fs::read(p).unwrap() }).collect();
        match c.compile_with(&sources, &Options { std: std.1, ..Default::default() }).unwrap() {
            Outcome::Errors(e) => failures.push(format!("{name}: {e}")),
            Outcome::Executable(image) => {
                fs::write(&ours, image).unwrap();
                let (got, want) = (run(&ours), run(&theirs));
                if got != want { failures.push(format!("{name}: got {got:?}\n  want {want:?}")); }
            }
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}
