<p align="center">
  <img src="views/assets/icone.png" alt="Ícone do Popcorn Time rs" width="128">
</p>

<h1 align="center">Popcorn Time rs</h1>

Cliente desktop de mídia em Rust. A interface usa
[glacier-ui](https://github.com/antoniofernandodj/glacier-ui): telas em `.gv`,
estilo em `.gss` e comportamento em Luau.

- **Catálogo**: Filmes, Séries e Anime, com gêneros, ordem e busca. A fonte são
  as mesmas API Servers do Popcorn Time: o app sorteia uma a cada pedido e, se
  ela falhar, tenta a próxima. A lista se troca em Configurações.
- **Assistir**: no VLC, no mpv ou dentro do próprio app, com legenda, faixa de
  áudio e retomada. Dentro do app, o menu de legendas procura no
  OpenSubtitles.org pela versão exata do vídeo, sem conta nem chave, e cada
  vídeo lembra a legenda que você trouxe e o atraso acertado.
- **Favoritos e Assistidos**: guardados neste computador.
- **Seedbox**: torrents (`librqbit`) e downloads HTTP, com pausa e retomada; dá
  para assistir enquanto baixa.
- **Coleção de torrents**: guarda magnets e `.torrent`, e procura no Internet
  Archive.
- **Biblioteca**: os vídeos da sua pasta e o que foi baixado.
- **Títulos, gêneros e sinopses no idioma das Configurações**. O que o servidor
  não traduz aparece no original.
- **Configurações**: temas, idioma, abas, legendas, conexão, pastas, backup e
  controle remoto por JSON-RPC.

## Requisitos

Para assistir, um destes. O padrão ainda é o VLC; o player se troca em
Configurações ou na própria ficha.

- **`libmpv2`**, para o vídeo tocar dentro do app. O `.deb` a instala junto, e o
  pacote do Windows já a traz:

  ```sh
  sudo apt install libmpv2
  ```

- **`vlc`** ou **`mpv`**, no `PATH`.

## Como rodar

```
cargo run
```

## O mapa

```
build.rs                        compila as telas de `views/` no release
src/
├── main.rs                     só chama o `run` da biblioteca
├── lib.rs                      sobe o runner, a bandeja e instala a ponte
├── embutidas.rs                `views/` dentro da biblioteca, para o Android
├── fundo.rs                    downloads com o app fora da tela, no Android
├── tela.rs                     a ponte com a `MainActivity` do Android
├── https.rs                    inicia os certificados HTTPS no Android
├── pastas.rs                   onde o app grava, no desktop e no Android
├── services.rs                 a ponte Rust→Luau, um global por domínio
├── midia.rs                    o pedido ao player, comum às plataformas
├── player.rs                   o que está tocando: dentro do app, VLC ou mpv
├── player_android.rs           o mesmo no Android, com o app do VLC
├── torrents.rs                 o motor BitTorrent
├── stream.rs                   HTTP em 127.0.0.1: torrent → player
├── downloads.rs                downloads HTTP retomáveis
├── imagens.rs                  capas e fundos: baixa, recorta, desfoca, guarda
├── remoto.rs                   o controle remoto (JSON-RPC com senha)
└── biblioteca.rs               varredura dos vídeos locais
views/
├── app.gv                      o aplicativo: fontes, temas, o diálogo remover
├── janela.gv                   titlebar, abas, atalhos, barra do player
├── player.gv                   o vídeo dentro do app: inteiro ou num quadro
├── catalogo.gv ficha.gv        a grade e a ficha (filme e série)
├── biblioteca.gv seedbox.gv colecao.gv ajustes.gv atalhos.gv sobre.gv
├── components/                 icone, capa, filtro, escolha, caixa, faixa…
├── assets/                     ícones (SVG) e fontes
├── locales/                    pt-BR.json e en.json
├── scripts/
│   ├── app.luau                `init`: semeia os stores e liga o acompanhamento
│   ├── stores.luau             o estado que as telas mostram, por assunto
│   ├── handlers/               o que cada comando faz; gravam nos stores
│   ├── models/                 puros: popcorn, api_servers, ficha…
│   │   └── tela.luau           os tipos do que os handlers publicam
│   └── glacier.d.luau          tipos dos globais do motor e da ponte
└── styles/                     app.gss (classes) e um .gss de cores por tema
vendor/                         wgpu-hal com uma correção: ver vendor/README.md
docs/ROLAGEM.md                 a rolagem da grade: causa, correção e medidas
```

## Testes

```
cargo test          # motor, stream, downloads e player, sem rede
glacier test        # models, handlers e telas
glacier test --aot  # o mesmo, com as telas compiladas como no release
cargo run --release --example prova_video -- filme.mkv   # docs/PLANO-PLAYER.md
PTRS_FONTE='magnet:?…' cargo test -- --ignored pela_rede --nocapture
```

## Pacotes

```
make deb            # dist/*.deb, que depende da libmpv2
make linux-dist     # .tar.gz com instalador
make windows-dist   # .zip com a libmpv; de dentro do Windows, `fazer dist`
```

O do Windows baixa a cada vez a compilação LGPL mais nova da libmpv e confere a
soma (`packaging/windows/libmpv.sh`). Ele precisa do `7z`. Com
`LIBMPV_DLL=caminho`, usa a sua, sem rede.

## Android

```
make apk            # gera dist/popcorn-time-rs-<versão>-android-arm64.apk
make apk-emulador   # o mesmo em x86_64, para o emulador
```

Instala antes o que faltar do SDK e do NDK (`make apk-deps`). Pede o Java 17. O
projeto Gradle fica em `android/`, e o que falta está em
[docs/PLANO-ANDROID.md](docs/PLANO-ANDROID.md).

Para assistir, o aparelho precisa do app do VLC, o normal da loja. Pausar,
avançar e trocar de faixa é nele, que só conta a posição ao fechar.

As pastas abrem no gerenciador de arquivos, nesta ordem:

1. o Meus Arquivos, nos aparelhos Samsung;
2. o CX Explorador de Arquivos;
3. o Solid Explorer;
4. o do próprio sistema.

Sem nenhum deles, instale o CX ou o Solid. O Android só deixa outros apps abrir
o cache, que por isso fica em `Android/media`; os downloads e os vídeos ficam em
`Android/data`, escondidos. As mesmas instruções estão na tela Sobre.

## Como as peças se ligam

- **Um registro só.** O runner abre `views/app.gv` sozinho; os outros templates
  entram por `link(rel = import)` e são carregados em cascata.
- **View, ViewModel, handler, model.** A tela (`views/*.gv`) lê o estado e chama
  comandos; o `viewmodel { … }` dela diz de que stores lê e entrega o comando a
  um handler (`scripts/handlers/`), que faz o trabalho e grava nos stores
  (`scripts/stores.luau`). Os models (`scripts/models/`) não conhecem nem um nem
  outro. O `ctx` global do motor não é usado.
- **Pontes específicas em Rust.** Cada global cobre um domínio; não há shell
  genérico exposto ao script. Nada ali espera a rede: o script pede, e um
  `every(1000, …)` lê o estado de volta.
- **O Internet Archive vai por HTTP.** Os torrents dele dependem de webseed, que
  o `librqbit` não tem, e costumam ficar sem peers. Baixar um pela Coleção busca
  o mesmo vídeo direto do site.
- **Argumento de ação vai entre aspas**: `abrir_painel("ajustes")`. Sem elas o
  Glacier procura a chave `ajustes`, que não existe, e o comando recebe `nil`.
- **Uma cor nova entra em todos os temas.** Cada `.gss` de tema declara os
  mesmos tokens; o `app.gss` só usa `var(--…)`.
- **Não chame um global de `media`.** Esse nome é do Glacier (viewport).
- **Onde fica cada estilo.** Classe usada por mais de um template vai no
  `app.gss`; classe de um template só vai no `style(scoped = true)` dele.

## Caminhos: cada um resolve de um jeito

| Onde | Relativo a |
|---|---|
| `link(rel = style)`, `link(rel = stylesheet)` | a pasta de onde o app roda |
| `link(rel = import)` | o próprio `.gv` que importa |
| `script(src = "…")` | o próprio `.gv` |
| `require("…")` no Luau | o arquivo `.luau` que chama |

## O `app`: a raiz do arquivo

`src/lib.rs` só sobe o runner: sem `.main`, ele abre `views/app.gv`, cuja raiz
é o `app(...)`. O que descreve a janela e o aplicativo mora nele:

```
app(
  id = …, remember_geometry = true,
  size = [1280, 800], min_size = [900, 560],
) {
  resources { … }          // tema, folhas .gss, componentes globais
  screen(name = app, initial = true, title = "…") { … }
}
```

- **`size` e `min_size`** são da janela principal, e ficam no `app`.
  O **`title`** é da `screen` e acompanha a navegação (recarrega a quente).
- **A moldura** é decidida em `lib.rs`, que lê "Moldura nativa" das
  configurações antes de abrir a janela; sem ela, o template desenha a titlebar.
  As ações `window.…` do `janela.gv` são do motor: não há comando para elas.
- **`id`** dá nome ao diretório de dados (`~/.local/share/<id>`,
  `%APPDATA%\<id>`), a raiz gravável do global `storage` do Luau — fora dos
  assets, read-only num app instalado.
- **`remember_geometry = true`** grava tamanho/posição ao fechar e restaura ao
  abrir. No Wayland só o tamanho volta. O pedido de fechar passa pelo runner
  sozinho, para a geometria ser salva antes de a janela sumir.
- Uma janela aberta por `open_window("tela", { size = "…" })` abre uma **tela do
  app**; o tamanho vai na chamada, não no markup da tela.

## A janela sem decoração

As alças de redimensionar são faixas finas ancoradas nas bordas, por cima da
tela. Cada uma declara o próprio `cursor` e a direção (`window.resize("nw")`,
`"n"`, …).

## Templates: `app`, `screen` e `component`

Todo `.gv` começa com uma casca que envolve o arquivo inteiro:

- **`app`** é a raiz do manifesto: o aplicativo (`id`, janela principal, `tray`,
  `resources` global) e as telas dele.
- **`screen`** é uma **tela**: sob o `app` aceita `name`, `initial`, `title` e
  `src`, e é só conteúdo — `size`, `icon` e o resto da janela são do `app`. Um
  arquivo avulso com raiz `screen` (o que o `src` aponta) é uma tela válida.
- **`component`** é um pedaço de tela (o que um `import` traz) e **não aceita
  atributo nenhum**.

Dentro da casca, `resources` guarda o que ela precisa (estilos, scripts, `link`)
e o resto é o layout.

## `props`: o contrato de um componente

Os arquivos de `components/` declaram as props que
aceitam, com default para as opcionais. Uma prop ausente e sem default vale
string vazia.

## Controle de fluxo

`if`/`else` e `for_each` são **atributos**, aplicáveis a qualquer elemento — não
é preciso uma tag invólucro para condicionar um nó só:

```gv
text("ativo", class = tag_ok, if = @i.ativo)
text("parado", class = tag_off, else)
```

`each` itera uma lista do estado (no ViewModel, `json.array(…)`); `var` nomeia a
variável de cada volta, e um objeto vira `{i.campo}`.

## Luau: a convenção de `require`

`require` resolve relativo ao **arquivo que chama**, como em Node:

- irmão no mesmo diretório → nome nu: `require("servicos")`
- pacote pai → prefixo `../`: `require("../models/servicos")`
- do script de entrada → caminho: `require("handlers/nav")`

O `app.luau` liga os handlers entre si e define o que o motor chama pelo nome:
`init()`, quando a tela entra, e `on_back()`. Para o linter elas parecem não
usadas, daí o `--!nolint FunctionUnused` no topo.

`require` é cacheado pelo **caminho resolvido**, então o handler que um
ViewModel carrega é o mesmo que o `app.luau` ligou.

## `fetch` não trava a UI

`fetch` **suspende a corrotina** da ação e retoma quando a resposta chega. A
janela continua respondendo, e o código segue linear, com cara de `await`:

```lua
vm.status = "buscando..."    -- já aparece na tela, antes da suspensão
local res = fetch("https://api.ipify.org?format=json")
```

O retorno é `{ ok, status, body, error }`.

## Estilo

Precedência do mais fraco ao mais forte: **tag < classe < id < inline**; num
`class="a b"`, `b` sobrepõe `a`.

Os seletores se combinam como no CSS: `row.servico > text.nome` (composto e
filho direto), `.lista text` (descendente), `*`. Um composto fica logo acima do
seu tier na escada (`row.x` vence `.x`), e `+`, `~` e `[attr]` são erro de
parse. `glacier docs sintaxe` tem a gramática inteira.

Os tokens em `:root` do tema ativo são a fonte única da paleta, e `var()`
atravessa stylesheets. `set_style("claro")` troca o tema com o app aberto.

Num `button`, `background` é o **fundo** e `color` é o texto, como no resto.

`@media` casa contra o tamanho da janela em px lógicos. O motor **não reflui
`row` para `column`**, então em janelas estreitas o caminho é esconder o cromo
de menor prioridade (`hidden: true`) em vez de tentar recolocá-lo.

## Hot-reload

Com o app aberto, salve qualquer `.gv`, `.gss` ou `.luau`: o motor relê e
redesenha. Só o Rust de `src/` exige recompilar.

## Tipos no editor

Os globais que o motor injeta têm tipo em `views/scripts/glacier.d.luau`, e o
`vm` de cada ViewModel em `views/scripts/ctx.d.luau` (gerado por `make
tipos`). O `.vscode/settings.json` do projeto já apresenta os dois ao
[luau-lsp](https://github.com/JohnnyMorganz/luau-lsp); na linha de comando é:

```
luau-lsp analyze \
  --definitions=@glacier=views/scripts/glacier.d.luau \
  --definitions=@ctx=views/scripts/ctx.d.luau \
  views/scripts
```

Ou, simplesmente, `make luau`, que confere também os `viewmodel { … }` escritos
nos `.gv`.

Para realce e ir-para-definição nos `.gv`/`.gss`, instale as extensões de VS
Code com `glacier install-extensions`.
