# vendor

## wgpu-hal 27.0.4

Cópia do crate publicado, sem os exemplos, com **uma** mudança de comportamento, em `src/gles/egl.rs`: quando o driver
recusa o contexto OpenGL "robusto" com `EGL_BAD_MATCH`, tenta de novo sem ele. O original só faz isso
para `EGL_BAD_ATTRIBUTE`.

Sem ela, numa Intel HD 2500/4000 (driver `crocus`), nenhuma GPU é encontrada e o iced desenha tudo na
CPU, sem avisar. Ver `docs/ROLAGEM.md`.

Fora isso, só dois ajustes para calar avisos do compilador, sem efeito no que o crate faz: o `'_` em
`get_without_egl_lock` (`src/gles/egl.rs`) e o `#![allow(…)]` no topo do `build.rs`. O cargo esconde
os avisos dos crates do registry, mas não os de um crate local.

**Quando tirar:** quando o iced passar para um `wgpu` que trate o caso. Apague a pasta e o
`[patch.crates-io]` do `Cargo.toml`, e confira que o app ainda abre a placa:

```sh
ls -l /proc/$(pgrep -n popcorn-time-rs)/fd | grep renderD
```

Se o iced subir de versão antes disso, o cargo avisa que o patch não foi usado.
