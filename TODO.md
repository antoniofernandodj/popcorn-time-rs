# TODO

O que está implementado, mas ainda não foi conferido no app aberto, e o que
ainda falta fazer.

## Proteção contra malware nos downloads

O plano completo está em
[docs/PLANO-PROTECAO-CONTRA-MALWARE.md](docs/PLANO-PROTECAO-CONTRA-MALWARE.md).

- [ ] Fase 1: adicionar o torrent pausado, conferir os metadados e só baixar os
      vídeos (`paused`, `update_only_files`, `unpause`).
- [ ] Fase 2: validar `SxxExx`, título, tamanho e extensões antes de baixar.
- [ ] Fase 3: detectar API comprometida (mesmo hash para títulos diferentes) e
      bloquear hashes conhecidos.
- [ ] Fase 4: avisos no Seedbox e guarda no "Abrir pasta".
- [ ] Fase 5: recomendar sandbox/VM e documentar.
- [ ] Fase 6: testes e logs.

## Backup

Configurações → Banco de Dados (`views/scripts/handlers/ajustes.luau`). O teste
automático cobre só as configurações: o que sai, o que entra e os segredos de
fora.

- [ ] Exportar: o diálogo salva o JSON, sem senhas nem chaves.
- [ ] Importar o mesmo arquivo com o app zerado: voltam configurações,
      favoritos, assistidos, histórico e coleção, sem reiniciar.
- [ ] Importar um arquivo que não é do app avisa e não muda nada.
- [ ] Cancelar o diálogo ou a confirmação não muda nada.

## Telas pequenas e Android

As faixas estão no `@breakpoints` de `views/styles/app.gss`: `celular` (até
740 px), `compacto` (até 1100, que inclui o celular) e `desktop`. Conferido em
imagem e em testes (`tests/telas_pequenas.test.luau`), nunca num aparelho.

- [ ] Estreitar a janela no desktop: barra, grade, ficha e Configurações.
- [ ] Girar o aparelho refaz o tamanho das capas em até um segundo.
- [ ] Conferir no celular o que só foi visto no emulador: as barras e o teclado
      não cobrem nada, arrastar rola sem abrir o filme, tocar abre ao soltar, e
      a tela volta inteira depois de minimizar.
- [ ] Corrigir a capa que fica destacada depois do toque: ao abrir um filme e
      voltar, ela segue com o `:hover` (borda, olho e coração). O mesmo ocorre
      com a dica dos botões da barra de baixo, como a de Configurações. Visto no
      emulador; o conserto deve ser no motor, que mantém o ponteiro onde o dedo
      soltou.
- [ ] O botão Voltar do Android fecha menu, painel, ficha e busca, um por vez,
      e depois sai para o segundo plano: conferir no celular.
- [ ] Abrir a pasta de cache num Samsung (Meus Arquivos) e, em outro aparelho,
      no CX e no Solid. No emulador só dá para ver o gerenciador do sistema.
- [ ] Mostrar também as pastas de downloads e de vídeos: hoje ficam na
      `Android/data`, que os gerenciadores não abrem.
- [ ] Assistir no celular com o app do VLC: abre, retoma, marca como assistido e
      segue tocando com outros apps abertos. Visto só no emulador.
- [ ] Baixar em segundo plano no celular, com a tela apagada por bastante tempo.
      Visto só no emulador. Alguns fabricantes matam apps mesmo com o serviço.
- [ ] Esconder no Android o que é só do desktop: moldura, sempre visível,
      bandeja, atalhos de teclado, botões de pasta e a escolha do player.
- [ ] Os dados ficam onde `src/pastas.rs` diz: dados no `filesDir`, cache na
      `Android/media`. Conferir num aparelho que os torrents abrem.
- [ ] Os filmes caem na pasta externa do app, e o Android a apaga ao
      desinstalar.

O plano para gerar o APK está em
[docs/PLANO-ANDROID.md](docs/PLANO-ANDROID.md).

- [x] Fase 0: instalar o NDK, a plataforma do SDK e o `adb`.
- [x] Fase 1: a `cdylib` (`src/lib.rs`), com `views/` embutida no Android.
- [x] Fase 2: o projeto Gradle e o manifesto, com `allowBackup=false`.
- [ ] Fase 3: inicializar o HTTPS do `reqwest` pela classe `App`.
- [ ] Fase 4: o primeiro APK aberto num aparelho.
- [ ] Fase 5: digitação (a reprodução pelo VLC está pronta).

## Atalhos de teclado

Declarados em `views/app.gv` e listados em `views/atalhos.gv`.

- [ ] `Ctrl+1` a `Ctrl+6` trocam de aba.
- [ ] `Ctrl+F` abre a busca; `Ctrl+D`, `Ctrl+T` e `Ctrl+,` abrem Seedbox,
      Coleção e Configurações.
- [ ] `Esc` fecha um nível por vez: painel, ficha, busca.
- [ ] `Ctrl+P` pausa e continua o vídeo no VLC.
- [ ] Nenhum deles atrapalha a digitação com o foco num campo de texto.

## Bandeja

"Minimizar para a bandeja" (`src/lib.rs`); vale a partir da próxima abertura.

- [ ] O ícone aparece, inclusive no KDE com Wayland.
- [ ] Fechar ou minimizar a janela mantém o app e os downloads rodando.
- [ ] "Abrir" traz a janela de volta; "Sair" encerra o app.
- [ ] Traduzir "Abrir" e "Sair": estão fixos em português no Rust.
