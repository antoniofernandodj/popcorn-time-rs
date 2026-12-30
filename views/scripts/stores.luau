--!strict
-- O estado do app: o que mais de uma tela lê, ou que um handler publica para
-- elas. O que é de uma instância só (um menu aberto) fica no `state` do
-- ViewModel dela.
--
-- Ler:    Stores.navegacao.painel
-- Gravar: Stores.navegacao.set("painel", "ajustes")
--
-- Um campo que não está aqui é erro, ao ler e ao gravar.

local Ajustes = require("models/ajustes")
local Archive = require("models/archive")
local Biblioteca = require("models/biblioteca")
local Colecao = require("models/colecao")
local Ficha = require("models/ficha")
local Legendas = require("models/legendas")
local Tela = require("models/tela")

local Stores = {}

Stores.navegacao = app_store("navegacao", {
    aba = "filmes",
    abas = json.array({}) :: { Tela.Aba },
    -- O painel aberto por cima da aba, ou vazio.
    painel = "",
    festa = false,
    -- A moldura é a do sistema: a do app não aparece.
    moldura = false,
})

Stores.filtros = app_store("filtros", {
    busca_aberta = false,
    query = "",
    genero = "",
    ordem = "populares",
    tipo = "",
    recorte = "assistidos",
    ordem_local = "adicionados",
})

Stores.grade = app_store("grade", {
    cartoes = json.array({}) :: { Tela.Cartao },
    esqueletos = json.array({}) :: { { id: string } },
    carregando = false,
    erro = "",
    -- Se há outra página a pedir.
    mais = false,
    total = 0,
    contagem = "",
    capa_l = 134,
    capa_a = 197,
    capa_cartao = 237,
})

Stores.ficha = app_store("ficha", {
    aberta = false,
    carregando = false,
    erro = "",
    ficha = json.object({
        title = "",
        meta = json.array({}) :: { string },
        meias = 0,
        nota = "",
        overview = "",
        poster = "",
        cartaz = "",
        fundo = "",
        imdb = "",
        trailer = "",
        serie = false,
        favorito = false,
        assistido = false,
    }) :: Tela.FichaDaTela,
    alvo = json.object({
        tem = false,
        title = "",
        info = "",
        overview = "",
        retomar = "",
        onde = "",
        data = "",
    }) :: Tela.AlvoDaTela,
    temporadas = json.array({}) :: { Ficha.Temporada },
    temporada = "",
    episodios = json.array({}) :: { Tela.Episodio },
    versoes = json.array({}) :: { Tela.VersaoDaTela },
    legendas = json.array({}) :: { Tela.OpcaoDeFaixa },
    legenda = "",
    audios = json.array({}) :: { Tela.OpcaoDeFaixa },
    audio = "",
    player_usar = "",
})

Stores.reproducao = app_store("reproducao", {
    tocando = false,
    titulo = "",
    tempo = "",
    pausado = false,
    -- Se o player aceita pausar e avançar.
    controles = false,
    progresso = 0,
})

-- O filme dentro do app: o que o `views/player.gv` abre.
Stores.player = app_store("player", {
    -- O nome da sessão. Vazio, a tela dele não existe.
    nome = "",
    fonte = "",
    titulo = "",
    inicio = 0,
    volume = 1,
    -- O endereço é da internet, e não um arquivo ou o servidor do torrent.
    rede = false,
    legenda = "",
    -- Da legenda, em segundos.
    atraso = 0,
    -- Num quadro pequeno, com o app à vista.
    mini = false,
    -- O título do episódio seguinte, no último minuto deste.
    a_seguir = "",
    -- Quantos segundos faltam.
    falta = 0,
})

-- O torrent do que está tocando.
Stores.transmissao = app_store("transmissao", {
    -- `baixando`, `pausado`, `pronto` ou `erro`. Vazio, não é um torrent.
    torrent = "",
    baixando = "",
    enviando = "",
    peers = 0,
    feito = "",
    porcento = 0,
    -- Em segundos: `{ { de, ate } }`.
    trechos = json.array({}) :: { { number } },
})

-- A busca de legendas no menu do player.
Stores.legendas = app_store("legendas", {
    achadas = json.array({}) :: { Legendas.Achada },
    procurando = false,
    -- Falta ler o arquivo para saber quais são as desta versão.
    lendo = false,
    -- O `value` da que está sendo baixada.
    baixando = "",
    motivo = "",
})

Stores.seedbox = app_store("seedbox", {
    torrents = json.array({}) :: { Tela.TorrentDaTela },
    status = "",
})

Stores.colecao = app_store("colecao", {
    -- O que está escrito no campo: um magnet, um caminho ou uma busca.
    fonte = "",
    tipo = "filmes",
    achados = json.array({}) :: { Archive.Achado },
    buscando = false,
    aviso = "",
    guardados = json.array({}) :: { Colecao.Guardado },
})

Stores.biblioteca = app_store("biblioteca", {
    videos = json.array({}) :: { Biblioteca.Item },
})

-- Um campo por configuração. Quem grava no disco é `handlers/ajustes`.
Stores.ajustes = app_store("ajustes", Ajustes.padroes)

Stores.sistema = app_store("sistema", {
    banco = "",
    -- O endereço do controle remoto, ou por que ele não subiu.
    estado_remoto = "",
    trafego = "",
    taxa = "",
})

local function vazia(): { Tela.Opcao }
    return json.array({}) :: { Tela.Opcao }
end

-- As opções dos menus, no idioma da tela: são regravadas quando ele muda.
Stores.opcoes = app_store("opcoes", {
    op_tema = vazia(),
    op_tela = vazia(),
    op_assistidos = vazia(),
    op_filtros = vazia(),
    op_transparencia = vazia(),
    op_player = vazia(),
    op_colecao = vazia(),
    op_serie = vazia(),
    op_capa = vazia(),
    op_idioma = vazia(),
    op_faixa = vazia(),
    op_titulos = vazia(),
    op_unidade = vazia(),
    op_apagar = vazia(),
    -- As da barra de filtros. `sem_generos` vale até os da aba chegarem.
    sem_generos = vazia(),
    ordens = vazia(),
    ordens_locais = vazia(),
    tipos = vazia(),
    recortes = vazia(),
})

--- Para um ViewModel que lê mais de um store:
--- `store = Stores.of(Stores.navegacao, Stores.filtros)`.
function Stores.of(...: unknown): { unknown }
    return { ... }
end

return table.freeze(Stores)
