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
        ("int main(){return 42}", "1:21: error: expected ';' before '}'"),
        ("int main(){\n  return x;\n}", "2:10: error: 'x' is not declared"),
        ("int main(){return 08;}", "1:19: error: invalid numeric constant '08'"),
        ("int main(){return 99999999999999999999;}", "1:19: error: integer constant '99999999999999999999' is too large"),
        ("int main(){return 1;", "1:21: error: expected '}' before 'end of file'"),
        ("int main(){return (1;}", "1:22: error: expected ')' before '}'"),
        ("int main(){return 1;}}", "1:22: error: unexpected '}'"),
        ("int x;\n#if 1\nint main(){return 1;}\n", "2:1: error: 'if' has no matching #endif"),
        ("#endif\nint main(){return 1;}", "1:1: error: 'endif' has no matching #if"),
        ("#if 0\n#else\n#else\n#endif\n", "3:2: error: 'else' comes after #else"),
        ("#ifndef X\n#error \\\nstop  now\n#endif", "2:1: error: #error stop  now"),
        ("#if 0\n#junk\n#endif\n#junk", "4:2: error: unknown directive 'junk'"),
        ("#if 4 / (2 - 2)\n#endif", "1:1: error: division by zero at ')'"),
        ("#include <no/file.h>\n", "1:1: error: cannot find the file 'no/file.h'"),
        ("#define f(a) #b\n", "1:14: error: invalid macro definition at '#'"),
        ("#define 3\n", "1:9: error: expected a macro name at '3'"),
        ("#define f(a, b) a\nint x = 1 + f(2);", "2:13: error: too few arguments for macro 'f'"),
        ("#define f(a) a\n#define g(x) f(x, x)\nint x = g(2);", "3:9: error: too many arguments for macro 'f'"),
        ("#define f(a) a\nint x = f(2;\n", "2:9: error: the arguments of macro 'f' have no closing ')'"),
        ("#define s(a) #a\n#define f(a) a\nchar x[] = s(f(1, 2)); int main(){return y;}", "3:42: error: 'y' is not declared"),
        ("#define ADD(a, b) a ## b\nint x = ADD(+, 1);", "2:9: error: '##' in macro 'ADD' does not form a valid token"),
        ("#define BAD (1 + q)\nint main(){\n return BAD;}", "3:9: error: 'q' is not declared"),
        ("#pragma pack(3)\nint main(){return 1;}", "1:1: error: invalid #pragma pack at '3'"),
        ("#pragma pack\nint main(){return 1;}", "1:9: error: invalid #pragma pack at 'pack'"),
        ("#pragma pack(pop, 2, a)\nint main(){return 1;}", "1:1: error: invalid #pragma pack at 'a'"),
        ("#define P(x) _Pragma(#x)\nP(once) int x;\nP(pack(1)) int main(){return 1;}", "3:1: error: #pragma pack inside '_Pragma' is not supported yet"),
        ("int return(){return 1;}", "1:5: error: expected a name before 'return'"),
        ("int main(){return 1;} @\nint x;", "1:23: error: unexpected '@'"),
        ("int \\\nma\\\r\nin(){\\\n\\\n\n return\\\n x;}", "7:2: error: 'x' is not declared"),
        ("int f(){return 1;}\nint main(){return 1;}\nint f(){return 2;}", "3:5: error: redefinition of 'f'"),
        ("int main(){int a; int a;}", "1:23: error: redefinition of 'a'"),
        ("int main(){break;}", "1:12: error: 'break' is not inside a loop or switch"),
        ("int main(){int a = ;}", "1:20: error: expected an expression before ';'"),
        ("int main(){int a = 1 + ;}", "1:24: error: expected an expression before ';'"),
        ("int main(){int a; a = 1 2;}", "1:25: error: expected ';' before '2'"),
        ("int main(){5 = 3;}", "1:14: error: '=' needs something it can assign to"),
        ("int main(){int a; return a ? 1;}", "1:31: error: expected ':' before ';'"),
        ("int f(int a){return a;} int main(){return f();}", "1:45: error: too few arguments at ')'"),
        ("int f(int a){return a;} int main(){return f(1,2);}", "1:47: error: too many arguments at '2'"),
        ("int main(){if (1) {return 1;} else else;}", "1:36: error: unexpected 'else'"),
        ("int main(){do ; whil (1);}", "1:17: error: expected 'while' before 'whil'"),
        ("int main(){int a[0]; return 1;}", "1:19: error: invalid size before ']'"),
        ("int n; int main(){int a[n]; return 1;}", "1:26: error: invalid size before ']'"),
        ("int n; int m = n; int main(){return 1;}", "1:16: error: 'n' starts a value that is not constant"),
        ("int a[2] = {1,2,3}; int main(){return 1;}", "1:17: error: too many values in the initialiser at '3'"),
        ("int main(){int a[]; return 1;}", "1:16: error: the type of 'a' is incomplete"),
        ("int main(){int a; return *a;}", "1:26: error: invalid operands for '*'"),
        ("int main(){int a[3]; a = 0;}", "1:24: error: '=' needs something it can assign to"),
        ("int main(){int *p = 5;}", "1:19: error: cannot convert to the type needed before '='"),
        ("struct s {int a;}; int main(){struct s x; return x.b;}", "1:52: error: no member named 'b'"),
        ("struct s; int main(){struct s *p; return p->b;}", "1:43: error: the type of '->' is incomplete"),
        ("struct s {int a;}; struct s {int b;}; int main(){return 0;}", "1:27: error: redefinition of 's'"),
        ("struct s {int a;} x; struct t {int a;} y; int main(){x = y;}", "1:56: error: cannot convert to the type needed before '='"),
        ("struct s {unsigned a : 33;}; int main(){return 0;}", "1:20: error: invalid size before 'a'"),
        ("struct s {int a : 3;} x; int *p = &x.a; int main(){return 0;}", "1:35: error: '&' needs something it can assign to"),
        ("int main(){goto a; return 1;}", "1:17: error: label 'a' is not defined"),
        ("int main(){a: ; a: return 1;}", "1:17: error: redefinition of 'a'"),
        ("int main(){int n = 1; switch (n) {case n: return 1;}}", "1:40: error: 'n' starts a value that is not constant"),
        ("int main(){return 1.5e;}", "1:19: error: invalid numeric constant '1.5e'"),
        ("int main(){return 1.5 % 2;}", "1:23: error: invalid operands for '%'"),
        ("int main(){case 1: return 1;}", "1:12: error: 'case' is not inside a loop or switch"),
        ("int g(void); int main(){return g();}", "1:32: error: undefined symbol 'g'"),
    ] {
        assert_eq!(c.compile(&[src("t.c", text)]).unwrap(), Outcome::Errors(format!("t.c:{want}\n")), "{text}");
    }
    for text in ["int a(){return 1;}", ""] {
        assert_eq!(c.compile(&[src("t.c", text)]).unwrap(), Outcome::Errors("error: undefined symbol 'main'\n".into()));
    }
}

#[test]
fn variadic_functions_find_their_arguments() {
    // <stdarg.h> needs the preprocessor, so this spells out what its macros do.
    let text = r#"
        int vsprintf(char *, const char *, char *); int sprintf(char *, const char *, ...); int strcmp(const char *, const char *);
        static double sum(int n, ...) { char *ap = (char *)&n + 8; double s = 0;
            while (n--) { s += *(double *)ap; ap += 8; s += *(int *)ap; ap += 8; } return s; }
        static void format(char *to, const char *f, ...) { vsprintf(to, f, (char *)&f + 8); }
        int main(void) {
            char text[64];
            if (sum(3, 1.5, 2, 2.5, 3, 0.25f, 4) != 13.25) return 1;
            format(text, "%d %.2f %s %lld", 7, 0.5, "x", 1ll << 40);
            return strcmp(text, "7 0.50 x 1099511627776") ? 2 : 42;
        }"#;
    assert_eq!(run("variadic", &exe(&Compiler::new().unwrap(), &[src("v.c", text)])), 42);
}

#[test]
fn files_are_compiled_together_but_kept_apart() {
    let c = Compiler::new().unwrap();
    // The first file ends inside a comment and the second inside a function.
    let files = [src("a.c", "int f(){return 1;} /*"), src("b.c", "int main(){return 6;}"), src("empty.c", "")];
    assert_eq!(run("multi", &exe(&c, &files)), 6);
    let bad = [src("a.c", "int f(){return 1;"), src("b.c", "}\n"), src("ok.c", "int main(){return 1;}"), src("c.c", "\n\n  int c(void);")];
    let want = "a.c:1:18: error: expected '}' before 'end of file'\nb.c:1:1: error: unexpected '}'\n";
    assert_eq!(c.compile(&bad).unwrap(), Outcome::Errors(want.into()));
}

#[test]
fn tokens_survive_every_chunk_alignment() {
    // Slides awkward text across the 256-byte chunk and 64 KB region edges.
    let c = Compiler::new().unwrap();
    let text = "a>>=b...1.5e+3 .5 L\"q\\\"/*\" /*\"*/ x+++++y %:%: '\\'' ..5 //z\n->";
    let base = c.tokens(&[src("t.c", text)], Std::C99).unwrap();
    let texts: Vec<_> = base.iter().map(|t| &text[t.pos as usize..][..t.len as usize]).collect();
    let want = ["a", ">>=", "b", "...", "1.5e+3", ".5", "L\"q\\\"/*\"", "x", "++", "++", "+", "y", "%:%:", "'\\''", ".", ".5", "->"];
    assert_eq!(texts, want);
    for edge in [256, 65536] {
        for shift in 0..=text.len() {
            let pad = edge - shift;
            let got = c.tokens(&[src("t.c", &(" ".repeat(pad) + text))], Std::C99).unwrap();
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
    let text: String = (0..300_000).map(|i| format!("int f{i}(){{return 1;}}\n")).collect::<String>() + "int g(){return +;}";
    assert_eq!(c.compile(&[src("big.c", &text)]).unwrap(), Outcome::Errors("big.c:300001:17: error: expected an expression before ';'\n".into()));
}

#[test]
fn newer_c_needs_the_option() {
    let c = Compiler::new().unwrap();
    let error = |std, text: &str| match c.compile_with(&[src("t.c", text)], &Options { std, ..Default::default() }).unwrap() {
        Outcome::Errors(e) => e.trim_end().to_owned(),
        Outcome::Executable(_) => String::new(),
    };
    for (text, old, new) in [
        ("int main(void){return 0b11;}", "t.c:1:23: error: invalid numeric constant '0b11'", ""),
        ("int main(void){return 1'000;}", "t.c:1:30: error: expected '}' before 'end of file'", ""),
        ("#if 1\n#elifdef X\n#endif\nint main(void){return 0;}", "t.c:2:2: error: unknown directive 'elifdef'", ""),
        ("#warning\nint main(void){return 0;}", "t.c:1:2: error: unknown directive 'warning'", ""),
        ("#ifdef __has_include\n#error\n#endif\nint main(void){return 0;}", "", "t.c:2:1: error: #error"),
        ("#define f(...) __VA_OPT__(1)\nint main(void){return f(1);}", "t.c:2:23: error: '__VA_OPT__' is not declared", ""),
        ("int main(void){return 1''0;}", "t.c:1:24: error: expected ';' before ''''", "t.c:1:24: error: expected ';' before ''''"),
        ("int main(void){return 0x1'u;}", "t.c:1:30: error: expected '}' before 'end of file'", "t.c:1:23: error: invalid numeric constant '0x1'u'"),
        ("int main(void){return 0b12;}", "t.c:1:23: error: invalid numeric constant '0b12'", "t.c:1:23: error: invalid numeric constant '0b12'"),
        ("#define f(...) __VA_OPT__(1\n", "error: undefined symbol 'main'", "t.c:1:27: error: invalid macro definition at '1'"),
        ("#define f(...) __VA_OPT__(__VA_OPT__(1))\n", "error: undefined symbol 'main'", "t.c:1:27: error: invalid macro definition at '__VA_OPT__'"),
        ("#if 1\n#else\n#elifdef X\n#endif", "error: undefined symbol 'main'", "t.c:3:2: error: 'elifdef' comes after #else"),
    ] {
        println!("{text}\n  C99: {}\n  C23: {}", error(Std::C99, text), error(Std::C23, text));
        assert_eq!((error(Std::C99, text), error(Std::C23, text)), (old.into(), new.into()), "{text}");
    }
    assert_eq!(error(Std::C11, "int main(void){return sizeof u'a' == 2 ? 0b1 : 0;}"), "t.c:1:42: error: invalid numeric constant '0b1'");
}

#[test]
fn misplaced_tokens_are_errors() {
    // Each of these once sent a kernel to a wrong row or into an endless loop.
    let c = Compiler::new().unwrap();
    for (text, want) in [
        ("int main(void) { int n = 0 for (;;) {} return n; }", "1:28: error: expected ';' before 'for'"),
        ("int a[] = {1, 2; 3}; int main(void) { return 0; }", "1:16: error: unexpected ';'"),
        ("typedef int f(void) { return 1; } int main(void) { return 0; }", "1:21: error: unexpected '{'"),
        ("struct s { int x; } v; int main(void) { return (&v)->; }", "1:54: error: expected a name before ';'"),
        ("int f(int); int main(void) { int a = 1, f(2); return a; }", "1:43: error: expected a type before '2'"),
        ("void f(*); int main(void) { return 0; }", "1:8: error: expected a type before '*'"),
        ("int f(int, ); int main(void) { return 0; }", "1:10: error: unexpected ','"),
        ("static_assert(1 == 2, \"no good\"); int main(void) { return 0; }", "1:23: error: static assertion failed: \"no good\""),
        ("static_assert(0); int main(void) { return 0; }", "1:1: error: static assertion failed"),
        ("alignas(3) int x; int main(void) { return x; }", "1:9: error: invalid alignment for '3'"),
        ("alignas(2) int x; int main(void) { return x; }", "1:16: error: invalid alignment for 'x'"),
        ("int f() { return 1; } int main(void) { return f(2); }", "1:49: error: too many arguments at '2'"),
        ("int main(void) { return _Generic(1.0, int: 1); }", "1:34: error: no association in _Generic matches the type of '1.0'"),
        ("int main(void) { return _Generic(1, int: 1, signed: 2); }", "1:34: error: two associations in _Generic match the type of '1'"),
        ("int main(void) { return _Generic(1, int: ); }", "1:42: error: expected an expression before ')'"),
        ("struct s { int a, b; } t[17] = {{1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {1, 2}, {3, 4}}; int main(void) { return 0; }", "1:169: error: too many values in the initialiser at '{'"),
        ("int t[] = {[-1] = 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2}; int main(void) { return 0; }", "1:12: error: too many values in the initialiser at '['"),
        ("_BitInt(1) a; int main(void) { return 0; }", "1:9: error: a _BitInt has 1 to 64 bits, or at least 2 if it is signed; at '1'"),
        ("unsigned _BitInt(65) a; int main(void) { return 0; }", "1:18: error: a _BitInt has 1 to 64 bits, or at least 2 if it is signed; at '65'"),
        ("unsigned signed _BitInt(8) a; int main(void) { return 0; }", "1:17: error: expected a type before '_BitInt'"),
        ("struct s { _BitInt(5) a : 6; }; int main(void) { return 0; }", "1:23: error: invalid size before 'a'"),
        ("int main(void) { return 1wB; }", "1:25: error: invalid numeric constant '1wB'"),
        ("int a[] = {\n#embed \"no/such.bin\" limit(1)\n}; int main(void) { return 0; }", "2:1: error: cannot find the file '\"no/such.bin\" limit(1)'"),
        ("int main(void) { auto x = {1}; return 0; }", "1:27: error: invalid initialiser at '{'"),
        ("int main(void) { auto a = 1, b = 2; return 0; }", "1:28: error: unexpected ','"),
        ("void f(void); int main(void) { auto x = f(); return 0; }", "1:41: error: invalid operands for 'f'"),
        ("struct s { int b : 3; } v; int main(void) { typeof(v.b) x; return 0; }", "1:52: error: invalid operands for 'v'"),
        ("int main(void) { int x = nullptr; return x; }", "1:24: error: cannot convert to the type needed before '='"),
        ("constexpr unsigned char a = 256; int main(void) { return 0; }", "1:25: error: the type of 'a' cannot hold its value exactly"),
        ("constexpr int a; int main(void) { return 0; }", "1:16: error: invalid initialiser at ';'"),
        ("constexpr int a = 1; int main(void) { a = 2; return 0; }", "1:41: error: '=' would change something that is const"),
        ("enum e : unsigned char { A = 255, B }; int main(void) { return 0; }", "1:35: error: the type of 'B' cannot hold its value exactly"),
        ("typedef double d; enum e : d { A }; int main(void) { return 0; }", "1:30: error: expected a type before '{'"),
        ("struct t { char c; alignas(8) alignas(2 * 2) int v : 3; }; int main(void) { return 0; }", "1:50: error: invalid alignment for 'v'"),
    ] {
        let got = c.compile_with(&[src("t.c", text)], &Options { std: Std::C23, ..Default::default() }).unwrap();
        assert_eq!(got, Outcome::Errors(format!("t.c:{want}\n")), "{text}");
    }
}

/// Table memory is used again by later compilations, so no pass may count on what is in it at first.
#[test]
fn earlier_compilations_leave_no_trace() {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let mut jobs = vec![];
    for (dir, std) in [("c", Std::C99), ("c11", Std::C11), ("c23", Std::C23)] {
        for e in fs::read_dir(root.join("tests").join(dir)).unwrap() {
            let path = e.unwrap().path();
            if path.extension().is_some_and(|x| x == "c") { jobs.push((path, std)); }
        }
    }
    jobs.sort_by(|a, b| a.0.cmp(&b.0));
    let compile = |c: &Compiler, (path, std): &(PathBuf, Std)| {
        let options = Options { std: *std, ..Default::default() };
        match c.compile_with(&[Source { name: path.to_str().unwrap().into(), bytes: fs::read(path).unwrap() }], &options).unwrap() {
            Outcome::Executable(b) => b,
            Outcome::Errors(e) => panic!("unexpected errors:\n{e}"),
        }
    };
    let used = Compiler::new().unwrap();
    for j in &jobs { compile(&used, j); }
    for j in jobs.iter().rev() { assert!(compile(&used, j) == compile(&Compiler::new().unwrap(), j), "{} differs", j.0.display()); }
}
