//! No release, os textos, as expressões e as condições dos `.gv` viram código
//! Rust. No debug a tela segue interpretada, com hot-reload; `GLACIER_AOT=1`
//! compila nele também, e `GLACIER_AOT=0` faz um release interpretar.

fn main() {
    glacier_build::compile_views(&["views"]);
}
