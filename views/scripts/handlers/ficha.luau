--!strict
--!nolint FunctionUnused
-- A ficha de um filme ou série: carregar, escolher o que tocar, baixar e
-- marcar.

local Ajustes = require("../models/ajustes")
local ApiServers = require("../models/api_servers")
local Capas = require("capas")
local CatalogoUI = require("catalogo")
local Ficha = require("../models/ficha")
local Historico = require("../models/historico")
local Item = require("../models/item")
local Legendas = require("../models/legendas")
local Marcas = require("marcas")
local Popcorn = require("../models/popcorn")
local Reproducao = require("reproducao")
local Tela = require("../models/tela")
local Validacao = require("validacao")

local M = {}

-- A ficha aberta. Outra abertura troca `aberta`, e a resposta da anterior cai.
local aberta = 0
-- O pedido em voo: quem fecha a ficha não espera mais por ele.
local pedido: AbortController? = nil
local item: Item.Item? = nil
local ficha: Ficha.Ficha? = nil
local alvos: { Ficha.Alvo } = {}
local todos_alvos: { Ficha.Alvo } = {}
local alvo: Ficha.Alvo? = nil
local versao: Ficha.Versao? = nil
-- As achadas no OpenSubtitles para o alvo atual.
local achadas: { Ficha.Faixa } = {}

-- Chamado quando um download começa.
M.ao_baixar = function(): () end

local function assistido(a: Ficha.Alvo): boolean
    return Marcas.tem_episodio(a.key)
        or Historico.assistido(Historico.achar(Reproducao.historico(), a.key))
end

--- Segundos já vistos do alvo.
local function posicao(a: Ficha.Alvo): number
    return Historico.inicio(Historico.achar(Reproducao.historico(), a.key))
end

-- O menu mostra o nome inteiro; o botão, o que cabe ao lado das marcas.
local function com_curto(faixas: { Ficha.Faixa }): { Tela.OpcaoDeFaixa }
    local saida: { Tela.OpcaoDeFaixa } = {}
    for _, f in faixas do
        table.insert(saida, {
            label = f.label,
            value = f.value,
            curto = Item.cortar(f.label, 125),
        })
    end
    return json.array(saida)
end

local function publicar_faixas(): ()
    local a = Ajustes.ler()
    local legendas: { Ficha.Faixa } =
        { { label = i18n.tr("Nenhuma"), value = "", idioma = "" } }
    local audios: { Ficha.Faixa } = {}
    if versao then
        for _, faixa in versao.legendas do
            table.insert(legendas, faixa)
        end
        audios = versao.audios
    end
    for _, faixa in achadas do
        table.insert(legendas, faixa)
    end
    ctx.legendas = com_curto(legendas)
    ctx.legenda = Ficha.preferida(legendas, a.legenda_idioma) or ""
    ctx.audios = com_curto(audios)
    ctx.audio = Ficha.preferida(audios, a.audio_idioma)
        or (if audios[1] then audios[1].value else "")
end

local function publicar_versoes(): ()
    local saida: { Tela.VersaoDaTela } = {}
    if alvo then
        for _, v in alvo.versoes do
            table.insert(saida, {
                id = v.id,
                label = v.label,
                dica = Item.tamanho(v.bytes),
                ativa = v == versao,
            })
        end
    end
    ctx.versoes = json.array(saida)
end

local function publicar_alvos(): ()
    local saida: { Tela.Episodio } = {}
    for i, a in alvos do
        table.insert(saida, {
            id = a.id,
            numero = a.numero,
            title = a.title,
            assistido = assistido(a),
            ativo = a == alvo,
            par = i % 2 == 1,
        })
    end
    ctx.episodios = json.array(saida)
    local a = alvo
    if not a then
        local nenhum: Tela.AlvoDaTela = {
            tem = false,
            title = "",
            info = "",
            overview = "",
            retomar = "",
            onde = "",
            data = "",
        }
        ctx.alvo = json.object(nenhum)
        return
    end
    local visto = posicao(a)
    local na_tela: Tela.AlvoDaTela = {
        tem = #a.versoes > 0,
        title = a.title,
        info = Item.juntar({
            if a.duracao > 0 then `{math.floor(a.duracao / 60)} min` else "",
            if versao then Item.tamanho(versao.bytes) else "",
            if assistido(a) then i18n.tr("assistido") else "",
        }),
        overview = a.overview,
        onde = if a.temporada ~= ""
            then string.format(
                i18n.tr("Temporada %s, Episódio %s"),
                a.temporada,
                a.numero
            )
            else "",
        data = if a.data ~= ""
            then `{i18n.tr("Foi ao ar em:")} {i18n.date(a.data)}`
            else "",
        retomar = if visto >= 10
            then string.format(
                i18n.tr("Continua em %s"),
                Historico.tempo(visto)
            )
            else "",
    }
    ctx.alvo = json.object(na_tela)
end

local function escolher_alvo(novo: Ficha.Alvo?): ()
    alvo = novo
    achadas = {}
    versao = if novo then novo.versoes[1] else nil
    publicar_alvos()
    publicar_versoes()
    publicar_faixas()
end

--- Abre no episódio que a configuração pede.
local function escolher_inicial(): ()
    for _, a in alvos do
        a.assistido = assistido(a)
    end
    escolher_alvo(Ficha.inicial(alvos, Ajustes.ler().serie_abre))
end

local SITUACOES: { [string]: string } =
    { Continuing = "Em exibição", Ended = "Encerrada" }

-- `a • b • c`: os pontos são itens também, para a linha poder quebrar.
local function meta(f: Ficha.Ficha): { string }
    local saida: { string } = {}
    local situacao = SITUACOES[f.situacao]
    for _, parte in
        {
            f.year,
            f.duracao,
            if situacao then i18n.tr(situacao) else "",
            f.generos,
            f.classificacao,
        }
    do
        if parte ~= "" then
            table.insert(saida, parte)
            table.insert(saida, "•")
        end
    end
    if f.imdb == "" and f.rating <= 0 then
        table.remove(saida)
    end
    return json.array(saida) :: any
end

local function publicar_ficha(): ()
    local f = ficha
    local i = item
    if not f or not i then
        return
    end
    local modo = Ajustes.ler().titulos
    local na_tela: Tela.FichaDaTela = {
        title = Item.titulo(f, modo),
        meta = meta(f),
        meias = Item.meias(f.rating),
        nota = if f.rating > 0 then string.format("%.1f/10", f.rating) else "",
        overview = f.overview,
        poster = Capas.caminho(f.capa_url),
        cartaz = if Capas.caminho(f.cartaz_url) ~= ""
            then Capas.caminho(f.cartaz_url)
            else Capas.caminho(f.capa_url),
        fundo = Capas.caminho(f.fundo_url),
        imdb = if f.imdb ~= ""
            then `https://www.imdb.com/title/{f.imdb}/`
            else "",
        trailer = f.trailer,
        serie = f.tipo == "series",
        favorito = i.favorito or Marcas.tem(i.uid, "favorito"),
        assistido = i.assistido or Marcas.tem(i.uid, "assistido"),
    }
    ctx.ficha = json.object(na_tela)
end

function M.semear(): ()
    ctx.show_ficha = false
    ctx.ficha_carregando = false
    ctx.ficha_erro = ""
    local vazia: Tela.FichaDaTela = {
        title = "",
        meta = json.array({} :: { string }),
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
    }
    ctx.ficha = json.object(vazia)
    ctx.temporadas = json.array({} :: { Ficha.Temporada })
    ctx.temporada = ""
    ctx.legendas_buscando = false
    ctx.players = json.array({
        { label = "VLC", value = "vlc" },
        { label = "mpv", value = "mpv" },
    })
    ctx.player_usar = ""
    escolher_alvo(nil)
end

local function erro_de_rede(res: FetchResult): string
    return if res.ok
        then i18n.tr("Este item não está mais disponível.")
        else `{i18n.tr("Não consegui carregar:")} {res.error}`
end

--- A ficha já traz todas as temporadas: trocar é só filtrar.
local function mostrar_temporada(id: string): ()
    ctx.temporada = id
    alvos = {}
    for _, a in todos_alvos do
        if a.temporada == id then
            table.insert(alvos, a)
        end
    end
    escolher_inicial()
end

local function cancelar(): ()
    if pedido then
        pedido:abort()
        pedido = nil
    end
end

--- A ficha do servidor, com os textos no idioma da tela.
local function pedir_ficha(qual: Item.Item): (Ficha.Ficha?, FetchResult)
    local aba = qual.categoria
    if aba == "" then
        aba = if qual.tipo == "series" then "series" else "filmes"
    end
    cancelar()
    local sinal = abort_controller()
    pedido = sinal
    local caminho = Popcorn.caminho_ficha(aba, qual.id, i18n.locale())
    local res = ApiServers.pedir(aba, caminho, sinal)
    return if res.ok then Popcorn.ler_ficha(res.body, aba) else nil, res
end

-- A lista de onde a ficha abriu pode ter o título noutro idioma: a grade de
-- antes da troca, ou um favorito antigo.
local function renomear(qual: Item.Item, nova: Ficha.Ficha): ()
    if qual.title == nova.title and qual.original == nova.original then
        return
    end
    qual.title, qual.original = nova.title, nova.original
    Marcas.renomear(qual)
    CatalogoUI.publicar()
end

local function carregar(minha: number, qual: Item.Item): ()
    local nova, res = pedir_ficha(qual)
    -- Fechou ou abriu outra enquanto a resposta vinha.
    if minha ~= aberta then
        return
    end
    if not nova then
        ctx.ficha_carregando = false
        ctx.ficha_erro = erro_de_rede(res)
        return
    end
    -- O Archive só dá a nota na busca.
    if nova.rating <= 0 then
        nova.rating = qual.rating
    end
    renomear(qual, nova)
    ficha = nova
    local function ao_chegar(_caminho: string): ()
        if minha == aberta then
            publicar_ficha()
        end
    end
    Capas.pedir(nova.capa_url, nova.uid, "capa", ao_chegar)
    if nova.tipo == "movie" then
        Capas.pedir(nova.cartaz_url, `{nova.uid}_cartaz`, "cartaz", ao_chegar)
    end
    Capas.pedir(
        nova.fundo_url,
        nova.uid,
        if nova.tipo == "series" then "fundo_aberto" else "fundo",
        ao_chegar
    )
    publicar_ficha()

    todos_alvos = nova.alvos
    if nova.tipo == "series" then
        ctx.temporadas = Popcorn.temporadas(todos_alvos)
        mostrar_temporada(
            if ctx.temporadas[1] then ctx.temporadas[1].id else ""
        )
    else
        alvos = nova.alvos
        escolher_inicial()
    end
    if #alvos == 0 or #alvos[1].versoes == 0 then
        ctx.ficha_erro =
            i18n.tr("Este item não tem vídeo que dê para reproduzir.")
    end
    if minha == aberta then
        ctx.ficha_carregando = false
    end
end

function M.abrir(qual: Item.Item): ()
    cancelar()
    aberta += 1
    local minha = aberta
    item = qual
    alvos = {}
    todos_alvos = {}
    ficha = {
        uid = qual.uid,
        id = qual.id,
        fonte = qual.fonte,
        tipo = qual.tipo,
        title = qual.title,
        original = qual.original,
        year = qual.year,
        duracao = "",
        generos = "",
        classificacao = "",
        situacao = "",
        rating = qual.rating,
        overview = "",
        imdb = "",
        trailer = "",
        capa_url = qual.capa_url,
        cartaz_url = "",
        fundo_url = "",
        favorito = qual.favorito,
        assistido = qual.assistido,
        alvos = {},
    }
    ctx.temporadas = json.array({} :: { Ficha.Temporada })
    ctx.temporada = ""
    ctx.ficha_erro = ""
    ctx.ficha_carregando = true
    ctx.player_usar = Ajustes.ler().player
    escolher_alvo(nil)
    publicar_ficha()
    ctx.show_ficha = true
    after(0, function(): ()
        carregar(minha, qual)
    end)
end

function abrir(uid: string): ()
    local key = string.match(uid, "^hist:(.+)$")
    if key then
        local entrada = Historico.achar(Reproducao.historico(), key)
        if entrada and entrada.item then
            M.abrir(Item.novo(entrada.item :: any))
        else
            Reproducao.continuar(key)
        end
        return
    end
    local achado = CatalogoUI.achar(uid)
    if achado then
        M.abrir(achado)
    end
end

function fechar_ficha(): ()
    cancelar()
    aberta += 1
    ctx.show_ficha = false
end

--- A preferência de título mudou com a ficha aberta.
function M.republicar(): ()
    if ctx.show_ficha then
        publicar_ficha()
    end
end

--- O idioma mudou com a ficha aberta. Só os textos são trocados: o episódio e a
--- versão escolhidos ficam.
function M.traduzir(): ()
    local qual = item
    if not ctx.show_ficha or not qual then
        return
    end
    if ctx.ficha_carregando then
        M.abrir(qual)
        return
    end
    publicar_ficha()
    local minha, idioma = aberta, i18n.locale()
    after(0, function(): ()
        local nova = pedir_ficha(qual)
        local f = ficha
        if not nova or not f or minha ~= aberta or idioma ~= i18n.locale() then
            return
        end
        renomear(qual, nova)
        f.title, f.original = nova.title, nova.original
        f.generos = nova.generos
        f.overview = nova.overview
        for _, a in f.alvos do
            for _, novo in nova.alvos do
                if novo.id == a.id then
                    a.overview = novo.overview
                end
            end
        end
        publicar_ficha()
        publicar_alvos()
    end)
end

function set_temporada(id: string): ()
    if ctx.temporada ~= id then
        mostrar_temporada(id)
    end
end

function set_episodio(id: string): ()
    for _, a in alvos do
        if a.id == id then
            escolher_alvo(a)
        end
    end
end

function set_versao(id: string): ()
    if alvo then
        for _, v in alvo.versoes do
            if v.id == id then
                versao = v
            end
        end
        publicar_alvos()
        publicar_versoes()
        publicar_faixas()
    end
end

local function guardar(chave: string): (string) -> ()
    return function(valor: string): ()
        ctx[chave] = valor
    end
end

M.filtros = {
    legenda = guardar("legenda"),
    audio = guardar("audio"),
    player_usar = guardar("player_usar"),
}

--- A ficha cobre a grade: um clique no vazio dela não pode chegar lá.
function segurar_clique(): () end

function abrir_site(url: string): ()
    local res = biblioteca.open_url(url)
    if not res.ok then
        toast({ message = tostring(res.error), kind = "error" })
    end
end

local function tocar(
    qual: Item.Item,
    serie: string,
    lista: { Ficha.Alvo },
    a: Ficha.Alvo,
    v: Ficha.Versao,
    legenda: string,
    audio: string,
    programa: string
): ()
    local ordem = if a.numero ~= "" then `{a.numero}. ` else ""
    local titulo = if qual.tipo == "series" and a.title ~= serie
        then `{serie} — {ordem}{a.title}`
        else serie
    Reproducao.tocar({
        key = a.key,
        title = titulo,
        fonte = v.fonte,
        legenda = legenda,
        audio = audio,
        player = programa,
        item = qual,
        torrent = if v.torrent
            then {
                arquivo = v.torrent,
                temporada = a.temporada,
                numero = a.numero,
            }
            else nil,
        proximo = function(): ()
            local seguinte = Ficha.seguinte(lista, a.id)
            local nova = if seguinte then seguinte.versoes[1] else nil
            if seguinte and nova then
                local cfg = Ajustes.ler()
                tocar(
                    qual,
                    serie,
                    lista,
                    seguinte,
                    nova,
                    Ficha.preferida(nova.legendas, cfg.legenda_idioma) or "",
                    Ficha.preferida(nova.audios, cfg.audio_idioma) or "",
                    programa
                )
            end
        end,
    })
end

function assistir(): ()
    local f, i, a, v = ficha, item, alvo, versao
    if f and i and a and v then
        tocar(
            i,
            Item.titulo(f, Ajustes.ler().titulos),
            alvos,
            a,
            v,
            ctx.legenda,
            ctx.audio,
            ctx.player_usar
        )
    end
end

-- Um título pode ter qualquer caractere; um nome de arquivo, não.
local function nome_seguro(nome: string): string
    local limpo = string.gsub(nome, '[/\\:%*%?"<>|%c]', " ")
    limpo = string.gsub(limpo, "^[%s%.]+", "")
    return if limpo == "" then "video" else string.sub(limpo, 1, 120)
end

--- O alvo (filme ou episódio) de uma versão: é o que se espera do torrent.
local function alvo_da_versao(f: Ficha.Ficha, v: Ficha.Versao): Ficha.Alvo?
    for _, a in f.alvos do
        if table.find(a.versoes, v) then
            return a
        end
    end
    return nil
end

function M.baixar(f: Ficha.Ficha, v: Ficha.Versao): ()
    local url = v.download
    if v.torrent then
        Validacao.registrar(url)
    end
    local res = if v.torrent
        then torrents.add(url)
        else downloads.add(
            url,
            Ajustes.ler().downloads,
            nome_seguro(f.title),
            nome_seguro(v.arquivo)
        )
    if not res.ok then
        toast({ message = tostring(res.error), kind = "error" })
        return
    end
    if v.torrent then
        -- O magnet pode ser de outra coisa, ou um pacote sem vídeo: confere
        -- quando os metadados chegarem.
        local a = alvo_da_versao(f, v)
        Validacao.agendar(url, {
            arquivo = v.torrent,
            temporada = if a then a.temporada else "",
            numero = if a then a.numero else "",
        })
    end
    toast({
        message = i18n.tr("Baixando: acompanhe no Seedbox"),
        kind = "success",
    })
    M.ao_baixar()
end

function baixar(): ()
    if ficha and versao then
        M.baixar(ficha, versao)
    end
end

function ficha_favorito(): ()
    if item then
        Marcas.definir(item, "favorito", not ctx.ficha.favorito)
    end
end

function ficha_assistido(): ()
    if item then
        Marcas.definir(item, "assistido", not ctx.ficha.assistido)
    end
end

--- O olho de um episódio. A posição guardada sai junto: marcado ou desmarcado,
--- ele recomeça do início.
function episodio_assistido(id: string): ()
    for _, a in alvos do
        if a.id == id then
            Marcas.definir_episodio(a.key, not assistido(a))
            Reproducao.esquecer(a.key)
            publicar_alvos()
            return
        end
    end
end

function M.ao_marcar(uid: string, campo: string, valor: boolean): ()
    if item and item.uid == uid then
        (item :: any)[campo] = valor
        publicar_ficha()
    end
end

--- O player fechou: a posição e o "assistido" do alvo podem ter mudado.
function M.ao_reproduzir(_key: string): ()
    if ctx.show_ficha then
        publicar_alvos()
    end
end

function buscar_legendas(): ()
    local f, a = ficha, alvo
    local cfg = Ajustes.ler()
    if not f or not a then
        return
    end
    if cfg.os_chave == "" then
        toast({
            message = i18n.tr(
                "Informe a chave do OpenSubtitles em Configurações."
            ),
            kind = "warning",
        })
        return
    end
    ctx.legendas_buscando = true
    -- O IMDb da série não identifica o episódio.
    local serie = f.tipo == "series"
    -- Pelo título original o OpenSubtitles acha mais.
    local original = Item.titulo(f, "original")
    local titulo = if serie then `{original} {a.title}` else original
    local url = Legendas.url_busca(
        if serie then "" else f.imdb,
        titulo,
        cfg.legenda_idioma
    )
    local res = fetch(url, {
        headers = Legendas.cabecalhos(cfg.os_chave),
        timeout = 20000,
        max_redirects = 3,
    })
    ctx.legendas_buscando = false
    if a ~= alvo then
        return
    end
    achadas = if res.ok then Legendas.ler_busca(res.body) else {}
    if #achadas == 0 then
        toast({
            message = if res.ok
                then i18n.tr("Nenhuma legenda encontrada.")
                else `OpenSubtitles: {res.error} {Legendas.campo(
                    res.body,
                    "message"
                )}`,
            kind = "warning",
        })
        return
    end
    publicar_faixas()
    ctx.legenda = achadas[1].value
end

M.favorito = ficha_favorito
M.assistido = ficha_assistido
M.fechar = fechar_ficha

return M
