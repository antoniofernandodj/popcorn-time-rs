# O projeto Android

Status: fase 1 pronta. As outras são plano.
Data: 27/12/2026.

O objetivo é gerar um APK que abre num aparelho, mostra o catálogo e baixa um
torrent. A reprodução, a digitação e o botão Voltar vêm depois.

## O que já se sabe

- As telas cabem num celular, e `src/pastas.rs` já decide onde os dados ficam.
- Numa cópia descartável, com as mudanças da fase 1, o app inteiro passou no
  `cargo check` para `aarch64-linux-android`.
- Essa checagem usou um compilador C de mentira, por falta do NDK. Linkar o
  Luau, gerar o APK e abrir a tela **nunca foram testados**.

## Por que Gradle, e não `cargo-apk`

O preset Android do glacier usa o `cargo-apk`. Aqui não serve:

- está [descontinuado](https://docs.rs/crate/cargo-apk/latest);
- não tem campo para `allowBackup` no manifesto (visto no `ndk-build` 0.10);
- não empacota Kotlin, de que o HTTPS precisa (fase 3).

O `cargo-ndk` compila o `.so`, e o Gradle monta o APK.

## Fase 0: ferramentas

Já existem na máquina o Java 17, o `cargo-ndk` e o `sdkmanager`, em
`~/android-sdk`. Faltam o NDK, a plataforma do SDK, os build-tools e o `adb`. A
pasta do NDK está lá, mas vazia: a instalação foi interrompida.

São alguns GB. Confira o espaço em disco antes.

## Fase 1: a `cdylib`

- `src/main.rs` vira `src/lib.rs`, com `pub fn run()` no lugar do `main` e, no
  fim, `glacier_ui::android_main!(run);`.
- O novo `src/main.rs` só chama `popcorn_time_rs::run()`.
- No `Cargo.toml`, a bandeja fica só fora do Android:

```toml
[lib]
name = "popcorn_time_rs"
crate-type = ["cdylib", "rlib"]

[target.'cfg(not(target_os = "android"))'.dependencies]
glacier-ui = { version = "0.197.1", features = ["tray"] }

[target.'cfg(target_os = "android")'.dependencies]
glacier-ui = { version = "0.197.1", features = ["android"] }

# Junto do `wgpu-hal` que já está lá.
[patch.crates-io.iced_winit]
git = "https://github.com/antoniofernandodj/iced_winit"
tag = "0.14.1-android2"
```

- Rodar `cargo update -p iced_winit`. Sem isso o `Cargo.lock` segura a 0.14.0,
  o cargo ignora o fork com um aviso, e a compilação falha. O comando também
  rebaixa `libloading`, `windows-core` e `proc-macro-crate` em outros crates:
  desfaça essas linhas do `Cargo.lock` e confira com `--locked`.
- No Android não há `views/` no disco. Embutir a pasta com `embed_dirs!` e os
  idiomas com `glacier_ui::i18n::load_json`: o `locales_dir` só lê do disco.
  As capas ficam no cache, com caminho absoluto, e o `embed_dirs!` não as acha:
  `src/embutidas.rs` lê esses caminhos do disco.

**Pronto quando:** os testes, o `make run` e o `.deb` seguem iguais no desktop,
e o `cargo check` passa no alvo Android.

## Fase 2: o projeto Gradle e o manifesto

Em `android/`. Uma tarefa do Gradle chama o `cargo ndk` e põe o `.so` no APK,
junto com a `libc++_shared.so`, de que o Luau (C++) precisa.

- `minSdk` 26, `targetSdk` 34 e só `arm64-v8a`.
- O 34 supõe distribuir fora da Play Store. A partir do 35 há a exigência de
  [páginas de 16 KB][paginas].

```xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <uses-permission android:name="android.permission.INTERNET" />
  <application
      android:name=".App"
      android:label="Popcorn Time Rs"
      android:icon="@mipmap/icone"
      android:allowBackup="false">
    <activity
        android:name=".MainActivity"
        android:exported="true"
        android:launchMode="singleTask"
        android:windowSoftInputMode="adjustResize"
        android:configChanges="…">
      <meta-data
          android:name="android.app.lib_name"
          android:value="popcorn_time_rs" />
      <intent-filter>
        <action android:name="android.intent.action.MAIN" />
        <category android:name="android.intent.category.LAUNCHER" />
      </intent-filter>
    </activity>
  </application>
</manifest>
```

O `configChanges` leva, separados por `|`: `orientation`, `screenSize`,
`smallestScreenSize`, `screenLayout`, `keyboardHidden`, `density` e `uiMode`.
Sem eles, girar o aparelho reinicia o app do zero.

- `MainActivity` herda de `NativeActivity`.
- `allowBackup="false"`: o backup do Google [inclui o `filesDir` e a pasta
  externa][backup], ou seja, o token do Jellyfin e os filmes.

**Pronto quando:** o Gradle gera um APK de debug.

## Fase 3: HTTPS

O `reqwest` valida os certificados pelo Android, por meio do
`rustls-platform-verifier`, que **entra em pânico se não for inicializado**.
Isso atinge as capas, os downloads e os trackers.

A classe `App`, em Kotlin, carrega a biblioteca e chama a inicialização antes
de qualquer rede. O `rustls-platform-verifier` traz a parte Kotlin dele num
repositório Maven próprio, descrito no README do crate.

O `fetch` do Luau não depende disto: o glacier leva os certificados embutidos.

**Pronto quando:** uma capa e um download HTTPS funcionam no aparelho.

## Fase 4: o primeiro APK num aparelho

Alvos no `Makefile`: `make apk`, `make apk-instalar` e `make apk-log`.

**Pronto quando, num aparelho:**

- o app abre e o catálogo aparece, com as capas;
- um torrent baixa para a pasta externa do app;
- os favoritos continuam lá depois de fechar e abrir.

É a fase de maior risco: é a primeira vez que o Luau é linkado e que a tela é
desenhada num Android.

## Fase 5: depois do primeiro APK

1. **Reprodução.** Abrir o VLC por [intent][vlc], com o endereço do servidor
   local do app (`src/stream.rs`), no lugar do processo de `src/player.rs`.
   Exige um serviço em primeiro plano: sem ele, o Android pode matar o app
   enquanto o VLC toca, e o vídeo para.
2. **Digitação.** Num Samsung, só os campos de senha recebiam texto, segundo as
   notas do preset Android do glacier. A solução provável é trocar o
   `NativeActivity` pelo `GameActivity`, no glacier. Afeta a busca e os ajustes.
3. **Botão Voltar.** O glacier precisa entregá-lo ao app, para fechar o painel
   ou a ficha antes de sair.

O que é só de tela (esconder opções de desktop, toque, rotação) está no
[TODO](../TODO.md).

## Como trabalhar

Uma branch, com um commit por fase, da 1 à 4. A fase 1 não precisa instalar
nada, e pode ir para a `main` sozinha se o desktop seguir igual.

[backup]: https://developer.android.com/identity/data/autobackup
[paginas]: https://developer.android.com/guide/practices/page-sizes
[vlc]: https://wiki.videolan.org/Android_Player_Intents
