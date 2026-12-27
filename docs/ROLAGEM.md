# A rolagem da grade

Com muitos títulos, rolar a grade travava mesmo em release. Medido e corrigido em 27/12/2026.

## O que era

1. **O app não usava a GPU.** O driver OpenGL da Intel HD 2500 (`crocus`, Mesa 26) recusa o contexto
   "robusto" que o `wgpu-hal` 27 pede, com um erro que o `wgpu-hal` não trata. O iced então desenha
   tudo na CPU, e não avisa. Foi a causa principal.
2. **As capas eram decodificadas de novo a cada quadro.** Na CPU, o iced só guarda as imagens
   desenhadas no último quadro, e o layout abria o arquivo de todas, inclusive as de fora da tela.
   Era metade do tempo.
3. **A grade montava todos os cartões**: 9310 nós para 400 capas.

## O que mudou

| Onde | O quê |
|---|---|
| `vendor/wgpu-hal` | tenta o contexto OpenGL sem a extensão que o driver recusa (`vendor/README.md`) |
| glacier-ui 0.196 | o `flow` monta só as linhas à vista; as imagens são decodificadas em segundo plano, começando pelas que estão na tela |
| `views/catalogo.gv` | a grade declara o tamanho do cartão (`virtualize` e `item_width`) |
| `handlers/capas.luau` | a grade só é refeita quando uma capa chega, e não a cada 200 ms de espera |

## As medidas

400 capas, janela de 1280×800 a 60 Hz, em release, rolando sem parar por 4 s em cada sentido. São os
quadros entregues ao compositor, numa sessão KWin virtual que usa a placa de verdade.

| | quadros/s | pior intervalo | CPU, thread da tela | memória |
|---|---|---|---|---|
| **Antes** (CPU, glacier-ui 0.194) | 2,2 a 2,8 | 1290 ms | 100% | 390 MB |
| Só o motor novo, na CPU | 4,0 a 5,0 | 368 ms | 100% | 154 MB |
| Motor e grade novos, na CPU | 5,2 a 5,5 | 291 ms | 99% | 249 MB |
| Só a GPU, com a grade antiga | 25 a 57 | 41 ms | 32 a 58% | 205 MB |
| **Agora** (GPU, motor e grade novos) | 59 a 60 | 55 ms | 21% | 298 MB |

A segunda e a quarta linhas são de uma versão do motor anterior à decodificação em segundo plano.

O que ainda se vê: numa rolagem muito rápida os cartões passam com a capa vazia, e ela aparece logo
depois de parar. As capas decodificadas ocupam até 128 MB de memória.

## Carregar mais

A 600 px do fim, a grade pede a página seguinte (`on_end` do `scrollable`, glacier-ui 0.197). Até ela
chegar, cinquenta esqueletos do tamanho das capas ocupam o lugar, e a rolagem não pula.

O `has_more` da `views/catalogo.gv` é a trava: carregando, com erro ou no fim da lista, nada é pedido.
Sem o erro ali, um servidor fora do ar viraria um pedido atrás do outro. Uma página só de títulos
repetidos também encerra a lista (`handlers/catalogo.luau`).

## Se voltar a travar

Veja se o app abriu a placa. Sem nenhuma linha, ele está desenhando na CPU:

```sh
ls -l /proc/$(pgrep -n popcorn-time-rs)/fd | grep renderD
```

Um cartão mais alto ou mais baixo pede a conta nova em `M.dimensionar` (`handlers/catalogo.luau`):
`capa_cartao` é a imagem mais 40, que são o título (18), o ano (14) e os dois vãos. O
`tests/grade.test.luau` cobre isso.
