//! End-to-end tests: C source in, running program or diagnostics out.
use arccc::compile::*;
use std::{fs, path::PathBuf, process::Command};

fn src(name: &str, text: &str) -> Source { Source { name: name.into(), bytes: text.as_bytes().to_vec() } }

fn exe(c: &Compiler, sources: &[Source]) -> Vec<u8> {
    match c.compile(sources).unwrap() {
        Outcome::Executable(b) => b,
        Outcome::Errors(e) => panic!("unexpected errors:\n{e}"),
    }
}

fn run(name: &str, image: &[u8]) -> i32 {
    let dir = PathBuf::from(env!("CARGO_TARGET_TMPDIR"));
    let path = dir.join(format!("{name}-{}.exe", std::process::id()));
    fs::write(&path, image).unwrap();
    let code = Command::new(&path).status().unwrap().code().unwrap();
    let _ = fs::remove_file(&path);
    code
}

#[test]
fn programs_return_their_constant() {
    let c = Compiler::new().unwrap();
    for (i, (text, want)) in [
        ("int main(){return 42;}", 42),
        ("int main(void)\r\n{\r\n\treturn 0;\r\n}\r\n", 0),
        ("/* a */ int main ( ) { // b\n return 0x7fffffff ; }", i32::MAX),
        ("int main(){return 0xFFFFFFFF;}", -1),
        ("int main(){return 010u;}", 8),
        ("int main(){return 7ULL;}", 7),
        ("int main(){return 4294967298;}", 2), // low 32 bits, as Clang does
        ("int main()<%return 5;%>", 5),
        ("in\\\nt ma\\\r\nin(){ // c \\\n return 1;\n return 4\\\n2;}", 42),
        ("int a(){return 1;} int main(){return 2;} int b(void){return 3;}", 2),
    ].into_iter().enumerate() {
        assert_eq!(run(&format!("const{i}"), &exe(&c, &[src("t.c", text)])), want, "{text}");
    }
}

#[test]
fn errors_name_the_first_problem_in_each_file() {
    let c = Compiler::new().unwrap();
    for (text, want) in [
        ("int main(){return 42}", "t.c:1:21: error: expected ';'\n"),
        ("int main(){\n  return x;\n}", "t.c:2:10: error: expected an integer constant\n"),
        ("int main(){return 08;}", "t.c:1:19: error: expected an integer constant\n"),
        ("int main(){return 1.5;}", "t.c:1:19: error: expected an integer constant\n"),
        ("int main(){return 99999999999999999999;}", "t.c:1:19: error: integer constant is too large\n"),
        ("int main(){return 1;", "t.c:1:21: error: expected '}'\n"),
        ("int return(){return 1;}", "t.c:1:5: error: expected a function name\n"),
        ("int main(){return 1;} @\nint x", "t.c:1:23: error: expected 'int'\n"),
        ("int a(){return 1;}\nfloat b(){return 1;}\nint c({", "t.c:2:1: error: expected 'int'\n"),
        ("int \\\nma\\\r\nin(){\\\n\\\n\n return\\\n x;}", "t.c:7:2: error: expected an integer constant\n"),
        ("int f(){return 1;}\nint main(){return 1;}\nint f(){return 2;}", "t.c:3:5: error: redefinition of a function\n"),
        ("int main(){return 1;} /* open", "t.c OK"),
        ("int a(){return 1;}", "error: undefined symbol 'main'\n"),
        ("", "error: undefined symbol 'main'\n"),
        ("int main(){return 1;}int main(){return 2;}", "t.c:1:26: error: redefinition of a function\n"),
    ] {
        match c.compile(&[src("t.c", text)]).unwrap() {
            Outcome::Errors(e) => assert_eq!(e, want, "{text}"),
            Outcome::Executable(_) => assert_eq!("t.c OK", want, "{text}"),
        }
    }
}

#[test]
fn files_are_compiled_together_but_kept_apart() {
    let c = Compiler::new().unwrap();
    // The first file ends inside a comment and the second inside a function.
    let files = [src("a.c", "int f(){return 1;} /*"), src("b.c", "int main(){return 6;}"), src("empty.c", "")];
    assert_eq!(run("multi", &exe(&c, &files)), 6);
    let bad = [src("a.c", "int f(){return 1;"), src("b.c", "}\n"), src("ok.c", "int main(){return 1;}"), src("c.c", "\n\n  int 3")];
    let want = "a.c:1:18: error: expected '}'\nb.c:1:1: error: expected 'int'\nc.c:3:7: error: expected a function name\n";
    assert_eq!(c.compile(&bad).unwrap(), Outcome::Errors(want.into()));
}

#[test]
fn tokens_survive_every_chunk_alignment() {
    // Slides awkward text across the 256-byte chunk and 64 KB region edges.
    let c = Compiler::new().unwrap();
    let text = "a>>=b...1.5e+3 .5 L\"q\\\"/*\" /*\"*/ x+++++y %:%: '\\'' ..5 //z\n->";
    let base = c.tokens(&[src("t.c", text)]).unwrap();
    let texts: Vec<_> = base.iter().map(|t| &text[t.pos as usize..][..t.len as usize]).collect();
    let want = ["a", ">>=", "b", "...", "1.5e+3", ".5", "L\"q\\\"/*\"", "x", "++", "++", "+", "y", "%:%:", "'\\''", ".", ".5", "->"];
    assert_eq!(texts, want);
    for edge in [256, 65536] {
        for shift in 0..=text.len() {
            let pad = edge - shift;
            let got = c.tokens(&[src("t.c", &(" ".repeat(pad) + text))]).unwrap();
            let want: Vec<_> = base.iter().map(|t| Token { pos: t.pos + pad as u32, ..*t }).collect();
            assert_eq!(got, want, "pad {pad}");
        }
    }
}

#[test]
fn large_inputs_grow_tables_and_stay_deterministic() {
    let c = Compiler::new().unwrap();
    // Dense code exceeds the first guess for several tables.
    let mut text: String = (0..200_000).map(|i| format!("int f{i}(){{return {i};}}")).collect();
    text += "int main(){return 77;}";
    let a = exe(&c, &[src("big.c", &text)]);
    assert_eq!(run("big", &a), 77);
    assert!(a == exe(&c, &[src("big.c", &text)]), "output differs between runs");
    // An error at the very end must still get the right line and column.
    let text: String = (0..300_000).map(|i| format!("int f{i}(){{return 1;}}\n")).collect::<String>() + "int g(){return ;}";
    assert_eq!(c.compile(&[src("big.c", &text)]).unwrap(), Outcome::Errors("big.c:300001:16: error: expected an integer constant\n".into()));
}
