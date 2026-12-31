# TODO

O que está implementado, mas ainda não foi conferido no app aberto, e o que
ainda falta fazer.

## Proteção contra malware nos downloads

O plano completo está em
[docs/PLANO-PROTECAO-CONTRA-MALWARE.md](docs/PLANO-PROTECAO-CONTRA-MALWARE.md).

- [ ] Fase 1, entrega A: conferir antes de gravar. Adicionar pausado, como diz o
      plano, não basta: o `librqbit` já cria todos os arquivos, vazios.
  - [ ] Buscar só a lista de arquivos (`list_only`), que não grava nada.
  - [ ] O Rust espera, e o Luau escolhe o vídeo com o `Torrent.escolher`: a
        regra fica num lugar só. Sem o vídeo pedido, recusar.
  - [ ] Adicionar só com o escolhido (`only_files`), usando os metadados e os
        peers já obtidos, para não buscar o magnet duas vezes.
  - [ ] Outro episódio de um pacote que já está na sessão: somar à seleção com
        `update_only_files`, que falha durante a verificação inicial.
- [ ] Fase 1, entrega B: não deixar no disco o que não foi escolhido. Sobram
      arquivos vazios e os pedaços das peças da borda, que podem trazer inteiro
      um arquivo pequeno. Guardar esses pedaços num arquivo à parte: só
      descartá-los faria o motor reconferir tudo ao abrir. Começar por um
      protótipo da camada de gravação do `librqbit`.
- [ ] Fase 2: validar `SxxExx`, título, tamanho e extensões antes de baixar.
- [ ] Fase 3: detectar API comprometida (mesmo hash para títulos diferentes) e
      bloquear hashes conhecidos.
- [ ] Fase 4: avisos no Seedbox e guarda no "Abrir pasta".
- [ ] Fase 5: recomendar sandbox/VM e documentar.
- [ ] Fase 6: testes e logs.

## O player dentro do app

O plano está em [docs/PLANO-PLAYER.md](docs/PLANO-PLAYER.md). As fases A a C
estão prontas, e falta conferi-las com torrents de verdade.

- [x] Fase A: o player novo como opção, ao lado do VLC e do mpv.
- [x] Fase B: legendas dentro do player.
- [x] Fase C: "a seguir", painel do torrent, janela pequena.
- [ ] Fase D: a libmpv já vai nos pacotes. Virar o padrão espera as fases 1 e 2
      da proteção contra malware, acima.
- [ ] Medir e aliviar a rotina de um segundo (`acompanhar`, em
      `views/scripts/app.luau`) enquanto um vídeo toca. Com o 4K de 24 quadros
      numa Intel HD 2500, nenhum quadro se perde, mas uns 5% saem do ritmo, e a
      suspeita é ela: costuma levar perto de 25 ms na thread que desenha a
      janela.
  - [ ] Medir cada parte: torrents, validação, reprodução, controle remoto e
        catálogo.
  - [ ] Com um vídeo tocando, deixar só o necessário, como o histórico e o
        controle remoto.
  - [ ] Ver também os avisos de posição do vídeo (`VideoAviso`), que às vezes
        passam de 20 ms.
  - [ ] Comparar o "fora do ritmo" antes e depois, no mesmo filme, com
        `GLACIER_PERF=1 cargo run --release`.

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
- [x] Fase 4: o primeiro APK aberto num aparelho.
- [ ] Fase 5: digitação (a reprodução pelo VLC está pronta).

### Assistir dentro do app no Android

Hoje o "Assistir" abre o app do VLC. O player de dentro usa a libmpv, que o
Android não traz e o APK não leva, e o `Cargo.toml` só liga o recurso `video` do
glacier-ui fora do Android. É a fase F9 do `docs/PLANO_PLAYER_VIDEO.md` do
glacier-ui, onde fica a maior parte do trabalho.

- [ ] Protótipo, antes de tudo: abrir um vídeo dentro do app num celular de
      verdade, com imagem e som. O emulador não mostra o desempenho real.
  - [ ] Pôr no APK uma libmpv para `arm64-v8a`, e ver quanto ele cresce.
  - [ ] Decodificar pelo chip do celular (MediaCodec): pela CPU, um filme pesado
        engasga e gasta muita bateria.
  - [ ] Fazer o som sair pelo Android.
- [ ] Pausar quando entra uma ligação (foco de áudio).
- [ ] Manter a tela acesa, e cuidar da rotação e do segundo plano.
- [ ] Ligar o recurso `video` no Android e oferecer o player de dentro no
      "Assistir", com o VLC ainda como opção.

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
