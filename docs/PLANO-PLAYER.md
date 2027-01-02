# O player dentro do app

Status: plano. Data: 30/12/2026.

Hoje o app abre o VLC ou o mpv numa janela à parte. O objetivo é tocar dentro
da janela do app, com o que o cliente antigo do Popcorn Time tinha e o que falta
nele.

O player é do glacier-ui, para servir a outros apps: o plano dele, com o motor,
os formatos, os controles e as medidas, está em `docs/PLANO_PLAYER_VIDEO.md` de
lá. Aqui fica só o que é do Popcorn.

## O que é de cada um

| glacier-ui (`videoplayer`)              | este app                                 |
|-----------------------------------------|------------------------------------------|
| tocar, avançar, volume, velocidade      | o endereço do vídeo: torrent ou arquivo  |
| faixas de áudio e legenda, estilo       | buscar no OpenSubtitles                  |
| tela cheia, atalhos, avisos             | histórico, assistido, retomar            |
| o estado: posição, duração, erro        | próximo episódio                         |
| espera por dados                        | peers, velocidade e quanto já baixou     |

## De onde vem o vídeo

O servidor em `127.0.0.1` do `src/stream.rs` continua: ele já entrega um torrent
pela metade, com `Range`, e prioriza as peças pedidas. O player abre a mesma URL
que o VLC abre hoje.

O glacier-ui também vai aceitar uma leitura direta, sem HTTP (a `Fonte`). A
troca só vale a pena se o HTTP der problema: o VLC externo e o Android
continuam precisando do servidor.

Dois pontos a conferir:

- o player abre o arquivo, lê o índice no fim e volta ao começo. São peças
  distantes: o tempo até o primeiro quadro tem de ser medido num torrent novo;
- uma leitura à espera de peças pode demorar mais que o prazo de rede do
  player. O prazo precisa ser largo, e um avanço tem de cancelar a espera.

Tocar direto de um site, fora do `127.0.0.1`, pede `network = true` no
`videoplayer`.

## Fase A: o player novo ao lado dos outros

Depende das fases F0 a F4 do glacier-ui.

- [x] A opção "Dentro do app" em Configurações e no menu do "Assistir Agora", ao
      lado de VLC e mpv. O padrão continua o VLC.
- [x] Uma tela `views/player.gv`, por cima da janela. O app fica embaixo sem ser
      desenhado (`visibility: hidden`), e volta com a rolagem onde estava.
- [x] `Reproducao.tocar` passa a escolher entre o player de dentro e o de fora.
      O resto do `handlers/reproducao.luau` (histórico, assistido, torrent à
      espera dos metadados) serve aos dois.
- [x] O histórico segue gravado a cada 10 s, e também ao pausar, ao avançar e ao
      fechar.
- [x] O controle remoto (`src/remoto.rs`) comanda o player que estiver ativo.
- [x] Sem a libmpv instalada, a opção aparece desligada e diz o que instalar.
- [x] Um avanço larga a leitura que espera uma peça: resolvido no glacier-ui, para
      qualquer endereço HTTP.
- [ ] Medir o tempo até o primeiro quadro num torrent novo, e conferir um filme e
      um episódio por torrent na máquina.

Uma decisão mudou: quem escolhe entre o de dentro e o de fora é o `src/player.rs`,
e não o script. O `player.status()`, o histórico e o controle remoto não precisam
saber qual dos dois toca, e um comando do celular não espera o script.

**Pronto quando** um episódio por torrent, um filme por torrent e um arquivo da
Biblioteca tocam, retomam, marcam como assistido e entram no histórico, igual ao
que o VLC faz.

## Fase B: as legendas

- [x] A legenda escolhida na ficha já entra ligada.
- [x] Trocar de legenda sem sair do vídeo, com a busca do OpenSubtitles dentro
      do menu do player.
- [x] Procurar também pelo **hash do arquivo**: acha a legenda sincronizada com
      aquela versão, e não só com o título. O hash lê os primeiros e os últimos
      64 KB, então num torrent espera essas peças chegarem.
- [x] Soltar um `.srt` na janela. O arquivo fica guardado para aquele título.
- [x] Tamanho, cor, fonte e posição em Configurações, e no painel do player.
- [x] O atraso acertado fica guardado por vídeo: é da legenda, e não da pessoa.
- [ ] Conferir na máquina: a busca e o download no OpenSubtitles.org, e o hash
      num torrent novo.

O arquivo trazido fica em `dados/legendas/`, uma pasta por vídeo, e a escolha no
`storage` (`models/guardadas.luau`). Desligar a legenda também é escolha, e volta
desligada; trocar a da ficha desfaz tudo isso, menos os arquivos. A busca mostra
já as do título, e as "desta versão" entram na frente quando o hash fica pronto.

No Wayland o sistema não entrega o arquivo solto: o caminho lá é o "Abrir
arquivo…" do mesmo menu.

## Fase C: o que o cliente antigo tinha em volta

- [x] "A seguir", com contagem, no último minuto do episódio: assistir já ou
      não. A contagem só aparece com "tocar o próximo" ligado; sem isso o cartão
      é só o atalho. Fechar o vídeo não emenda no próximo.
- [x] Começar a baixar o episódio seguinte antes de este acabar. O de agora vem
      primeiro: o próximo só entra quando este já está inteiro no disco, da
      metade em diante, e com "tocar o próximo" ligado.
- [x] O painel do torrent: velocidade, peers e quanto baixou.
- [x] O trecho já baixado na barra de posição, pelas peças do `librqbit`.
- [x] Minimizar o player e continuar navegando. É um quadro no canto da própria
      janela, e não uma janela à parte: no Wayland um app não consegue manter a
      dele por cima das outras.
- [x] A lista de atalhos do player em `views/atalhos.gv`. O `Esc` ganha um nível:
      sai da tela cheia, fecha o player, e só depois o resto.

Fica de fora o trailer do YouTube: exige o `yt-dlp`, que quebra a cada mudança
do site. O app já abre endereços no navegador.

## Fase D: virar o padrão

- [x] O `.deb` depende do `libmpv2` (ou `libmpv1`, no Ubuntu 22.04). O VLC é
      só recomendado.
- [x] O pacote do Windows leva a `libmpv-2.dll` e os textos das licenças.
- [x] README, LEIA-ME e a tela Sobre: basta um dos três players.
- [ ] **Espera a proteção contra malware** (ver Segurança). "Dentro do app" vira o padrão só para quem nunca escolheu um player.

VLC e mpv continuam como opção: servem de saída quando um arquivo falha, e há
quem prefira.

## Android

Continua com o app do VLC até o glacier-ui ter o player lá, que é a última etapa
do plano de lá.

## Segurança

Hoje um vídeo malicioso ataca o VLC, num processo separado. Dentro do app, ele
ataca **o app**, que tem as senhas das configurações e acesso aos arquivos. Isto
muda a conta do [plano contra malware](PLANO-PROTECAO-CONTRA-MALWARE.md):

- [ ] a conferência do que se baixa (as fases 1 e 2 de lá) vem **antes** de o
      player novo virar o padrão;
- [x] a libmpv do pacote do Windows é atualizada a cada release: o
      `packaging/windows/libmpv.sh` baixa a mais nova;
- [x] o player só recebe endereços que passam pelo `midia::validar`.

## A prova na sua máquina

A F0 do plano do glacier-ui mora aqui, em `examples/prova_video`: só este
projeto tem o `vendor/wgpu-hal`, e sem ele a HD 2500 desenha na CPU.

```sh
cargo run --release --example prova_video -- filme-1080p.mkv
cargo run --release --example prova_video -- filme-1080p.mkv --ver
```

O primeiro mede em seis situações, em cerca de um minuto e meio, e escreve a
tabela. O segundo só toca em tela cheia, para conferir o som.

## O que foi decidido

Em 30/12/2026:

1. **A libmpv do pacote do Windows é uma versão LGPL**, que não impõe licença ao
   app. No Linux ela vem da distribuição. A licença do próprio app segue em
   aberto: o repositório não tem arquivo de licença.
2. **VLC e mpv continuam como opção**, e o player novo só vira o padrão na Fase
   D, depois de umas semanas com as opções lado a lado.
