# AGENTS.md

App [glacier-ui](https://github.com/antoniofernandodj/glacier-ui): GUI
declarativa em Rust, com markup `.gv`, estilo `.gss` e comportamento em Luau. A
lib é nova e você provavelmente não a conhece: **não deduza de HTML, CSS, Vue ou
Slint**. Consulte antes de escrever.

O código da lib está em `~/Development/rust/glacier-ui`: o que cada versão
trouxe fica no `CHANGELOG.md` de lá, e há um exemplo de cada recurso em
`examples/`.

## A referência vem pela CLI

```sh
glacier docs                  # os tópicos
glacier docs button           # um widget ou função (tableview, fetch, confirm…)
glacier docs scripts          # um tópico inteiro
glacier docs buscar padding   # onde um termo aparece
```

| antes de… | leia |
|---|---|
| escrever a primeira tela | `sintaxe` e `conceitos` |
| usar uma tag que ainda não usou | `glacier docs <tag>` (e `catalogo`) |
| montar um layout | `layout` |
| escrever `.gss` ou trocar cores | `gss`, `tema` |
| decidir onde um dado mora | `conceitos` e `viewmodel` |
| ler ou gravar num servidor | `rede`, e as `queries` em `viewmodel` |
| escrever Luau | `scripts`, `viewmodel`, e `glacier docs <função>` |
| usar componentes prontos (`@nome/…`, `glacier add`) | `bibliotecas` |
| testar | `testes` |
| investigar algo que não aparece | `armadilhas` |

## O ciclo, a cada mudança

```sh
glacier fmt                  # reindenta
make telas                   # .gv/.gss: classe órfã, ação sem comando, tipos
make tipos                   # regenera o ctx.d.luau: o tipo de cada `vm`
make luau                    # type-check dos scripts e dos viewmodels dos .gv
glacier test --layout        # testes Luau e a geometria: acusa nó com área zero
glacier test --aot           # os mesmos, com as telas compiladas do release
glacier preview views/x.gv   # um PNG da tela (`glacier docs previa`)
```

Só diga que uma tela está pronta depois de `make telas`, dos testes, e de abrir
o app (`make run`).

## O modelo: MVVM, sem `ctx`

**O `ctx` global não se usa**, nem para ler nem para gravar. Cada dado tem dono:

| o dado é… | mora em |
|---|---|
| de um pedaço da tela (um menu aberto) | `state` do `viewmodel` dele |
| lido por mais de uma parte do app | um `app_store`, em `scripts/stores.luau` |
| calculado de outros | `computed` do ViewModel |
| uma leitura do servidor que só depende de chaves | `queries` do ViewModel |
| o que os handlers sabem e a tela não mostra | `local` do módulo do handler |
| regra ou acesso a dados, sem tela | um módulo em `scripts/models/` |

- **View** (`.gv`): lê `@campo` e chama comandos. **ViewModel** (o
  `viewmodel {}` do próprio `.gv`): diz que stores lê e entrega cada comando ao
  handler.
  **Handler** (`scripts/handlers/`): faz o trabalho e grava nos stores.
  **Model**: não conhece store nem tela.
- Um store se lê direto (`Stores.filtros.genero`) e só se grava por
  `.set("genero", g)`, `.set({ … })` ou `.reset()`. No ViewModel,
  `store = Stores.filtros` dá `@genero` à tela, e `::value = @genero` grava
  nele.
- Uma lista de store se troca inteira. O `vm.lista` é o texto JSON dela: no
  Luau, leia `Stores.x.lista`.
- Um handler é um módulo que devolve `M`: nenhuma função global. As do
  `app.luau` são só as que o MOTOR chama pelo nome (`init`, `on_back`).
- `component(scope = parent)` é uma peça sem estado, que chama os comandos de
  quem a usa (`Icone`, `Capa`, `Marcas`). Um menu suspenso tem ViewModel próprio
  e passa a escolha a `handlers/escolhas.luau`.
- `views/` é lido em tempo de execução. `.gv` e `.gss` recarregam sozinhos;
  `.luau` pede reinício.

## Como se escreve

- Tags e atributos do motor em `minusculas`/`snake_case`; componente seu em
  `CamelCase`, com `link(rel = import, …)` no arquivo que o usa.
- `text("Olá, {nome}")`, e não `text(content = …)`.
- Estilo no `.gss`, com classe de nome de papel. Inline só valor vindo de dado,
  medida própria do widget (`size` de um `colorwheel`) e estrutura/ação.
- `::value = @x` liga nos dois sentidos; `:attr = expr` é expressão de uma via.
- Ação é sempre chamada: `on_click = salvar()`.
- Telas tipadas: a lista de um store é anotada em `stores.luau` com um tipo de
  `models/tela.luau`, e a prop o importa (`type Cartao from
  "scripts/models/tela.luau"`). No comando, anote o `vm` com o tipo que o
  `make tipos` gera: `function(vm: ComponentsFiltrosVm)`.
- Um componente que muda conforme o espaço que tem, e não conforme a janela, usa
  `container: true` no pai e `@container (max-width: …)` no `.gss`.
- Condição é expressão: `if @n > 0 && !@ocupado`, `@lista is empty`.
- Indentação de dois espaços.

## Armadilhas que falham em silêncio

- `fill` dentro de um ancestral `shrink` declarado colapsa; `height = fill`
  dentro de `scrollable` some.
- `padding` com três números vira zero; `align_x = left` não existe (`start`,
  `center`, `end`).
- Uma classe de biblioteca (`@ui-kit/…`) não existe no app: ajuste-a pelos
  `--tokens` do `:root`.
- Atributo de estilo inline vence a classe: a mudança no `.gss` parece não fazer
  nada.
- Uma chave que ninguém escreve renderiza vazio. JSON inválido num widget de
  coleção também.
- Texto só é falso quando vazio: `vm.x = "false"` **liga** o `if`. Grave o
  booleano.
- `table.insert` numa lista de store ou de `state` muda a tabela, e a tela não
  fica sabendo.
- O `progressbar` lê o NOME de uma chave: `:value = @item.x`, num `each`, fica
  em zero. Use o `components/barra.gv`.
- Componente com nome de tag do motor nunca é alcançado.
- `background` numa caixa que enche a janela custa caro e não muda nada: a cor
  vem do `theme.json`.

## Convenções deste projeto

- Templates são `.gv`; folhas, `.gss`. Scripts são Luau `--!strict`, em
  `views/scripts/`.
- Os tipos do que o motor injeta estão em `views/scripts/glacier.d.luau`. Não
  acrescente nomes a `globals` no `.luaurc`: eles viram `any` e perdem o
  type-check.
- O `ctx.d.luau` é gerado e formatado em 80 colunas pelo `make tipos`: rode
  depois de mexer num `state`, num store ou numa prop. Ele não tem a reserva
  `[string]: any`, então um `ctx.x` num script é erro do `make luau`.
- O `computed` não devolve tabela: o motor a vê como outra a cada passada, e o
  ViewModel não estabiliza. Leia o servidor numa `queries`
  (`components/filtros.gv`).
- No release as telas são compiladas (`build.rs`): `glacier test --aot` roda os
  testes sobre elas.
- `.glacier/libs/` é cópia de terceiros: não edite; `glacier add` a troca
  inteira. Commite a pasta e o `glacier.lock`.
- Comando ou handler novo pede teste novo em `tests/`. O que os testes das telas
  têm em comum está em `tests/apoio.luau`: `nova()`,
  `ler(tela, "grade", "mais")`, `comando(tela, "Ficha", "assistir")`.

<!-- Regras do seu app vão daqui para baixo. -->
