# O projeto Android

Status: fases 0 a 2 prontas. A 3 está escrita e compila, mas nunca rodou num
aparelho. As outras são plano.
Data: 27/12/2026.

O objetivo é gerar um APK que abre num aparelho, mostra o catálogo e baixa um
torrent. A reprodução e a digitação vêm depois.

## O que já se sabe

- As telas cabem num celular, e `src/pastas.rs` já decide onde os dados ficam.
- Numa cópia descartável, com as mudanças da fase 1, o app inteiro passou no
  `cargo check` para `aarch64-linux-android`.
- O Luau linka com o NDK, e o Gradle gera o APK. Abrir a tela num aparelho
  **nunca foi testado**.

## Por que Gradle, e não `cargo-apk`

O preset Android do glacier usa o `cargo-apk`. Aqui não serve:

- está [descontinuado](https://docs.rs/crate/cargo-apk/latest);
- não tem campo para `allowBackup` no manifesto (visto no `ndk-build` 0.10);
- não empacota Kotlin, de que o HTTPS precisa (fase 3).

O `cargo-ndk` compila o `.so`, e o Gradle monta o APK.

## Fase 0: ferramentas

O `make apk-deps` instala o NDK, a plataforma do SDK, os build-tools, o `adb` e
o `cargo-ndk`, nas versões de `android/gradle.properties`. Precisa do Java 17 e
do `sdkmanager` em `~/android-sdk` (ou em `ANDROID_HOME`).

São cerca de 3 GB, e a primeira compilação leva uns 20 minutos.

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
glacier-ui = { version = "0.199.0", features = ["tray"] }

[target.'cfg(target_os = "android")'.dependencies]
glacier-ui = { version = "0.199.0", features = ["android"] }

# Junto do `wgpu-hal` que já está lá.
[patch.crates-io.iced_winit]
git = "https://github.com/antoniofernandodj/iced_winit"
tag = "0.14.1-android4"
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

O `configChanges` leva tudo o que recriaria a tela: girar, mudar a fonte, o
idioma ou o tema do sistema. A lista está em `android/app/build.gradle.kts`.

- `MainActivity` herda de `NativeActivity`. Se a tela for destruída mesmo assim,
  o `onDestroy` encerra o processo: o `NativeActivity` esperaria para sempre o
  fim do `android_main`, que o winit não encerra.
- `allowBackup="false"`: o backup do Google [inclui o `filesDir` e a pasta
  externa][backup], ou seja, as senhas das configurações e os filmes.

**Pronto quando:** o Gradle gera um APK de debug.

## Fase 3: HTTPS

O `reqwest` valida os certificados pelo Android, por meio do
`rustls-platform-verifier`, que **entra em pânico se não for inicializado**.
Isso atinge as capas, os downloads e os trackers.

A classe `App`, em Kotlin, carrega a biblioteca e chama a inicialização antes
de qualquer rede. O `rustls-platform-verifier` traz a parte Kotlin dele num
repositório Maven próprio, descrito no README do crate.

Está em `src/https.rs` e em `App.kt`. O grupo Maven é `org.rustls`: o README do
crate diz `rustls`, que não existe no repositório.

O `fetch` do Luau não depende disto: o glacier leva os certificados embutidos.

**Pronto quando:** uma capa e um download HTTPS funcionam no aparelho. As capas
já aparecem no emulador (Android 14).

## Fase 4: o primeiro APK num aparelho

O `make apk` já existe, e o `make apk-emulador` gera o x86_64. Faltam o
`make apk-instalar` e o `make apk-log`.

**Pronto quando, num aparelho:**

- o app abre e o catálogo aparece, com as capas;
- um torrent baixa para a pasta externa do app;
- os favoritos continuam lá depois de fechar e abrir.

É a fase de maior risco: é a primeira vez que a tela é desenhada num Android.

## Fase 5: depois do primeiro APK

1. **Reprodução.** Pronta: a `MainActivity` abre o VLC por [intent][vlc], com o
   endereço do servidor local (`src/stream.rs`), a pedido de
   `src/player_android.rs`. O `ServicoDeFundo` roda enquanto isso: sem ele, o
   Android congela o app em uns 15 s depois de outro app abrir, e o vídeo para.
   O que o VLC impõe:
   - A posição só vem quando ele fecha. No fim do vídeo ela vem zerada, e o app
     deduz o fim por ter entregue o último byte.
   - Voltar ao Popcorn pelo ícone fecha o VLC sem contar a posição: vale a
     anterior. Pelos apps recentes, o VLC continua aberto.
   - Legenda externa só de um arquivo que ele possa ler. O app a copia para
     `Android/media`, e o VLC precisa da permissão de acesso aos arquivos.
   - Não dá para escolher a faixa de áudio nem a de legenda pelo app.
2. **Download em segundo plano.** Pronto: `src/fundo.rs` olha os downloads a
   cada 2 s e mantém o `ServicoDeFundo` enquanto algum baixa, com o progresso na
   notificação. Só compartilhar não o mantém. Fechar o app pelos recentes
   encerra tudo; os torrents seguem ao abrir de novo.
3. **Digitação.** Num Samsung, só os campos de senha recebiam texto, segundo as
   notas do preset Android do glacier. A solução provável é trocar o
   `NativeActivity` pelo `GameActivity`, no glacier. Afeta a busca e os ajustes.
4. **Botão Voltar.** Pronto, com o glacier-ui 0.199: o `on_back` de
   `views/scripts/app.luau` fecha o que estiver aberto e, sem nada aberto, o
   app vai para o segundo plano.

O que é só de tela (esconder opções de desktop, toque, rotação) está no
[TODO](../TODO.md).

## Como trabalhar

Uma branch, com um commit por fase, da 1 à 4. A fase 1 não precisa instalar
nada, e pode ir para a `main` sozinha se o desktop seguir igual.

[backup]: https://developer.android.com/identity/data/autobackup
[paginas]: https://developer.android.com/guide/practices/page-sizes
[vlc]: https://wiki.videolan.org/Android_Player_Intents
