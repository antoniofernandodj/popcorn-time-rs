--!strict
-- O player: abrir de onde parou, acompanhar a posição e gravar o histórico. O
-- de dentro do app e os de fora passam pelo mesmo `player`; só a abertura e o
-- fechamento da tela são diferentes.

local Ajustes = require("../models/ajustes")
local Biblioteca = require("../models/biblioteca")
local Historico = require("../models/historico")
local Item = require("../models/item")
local Legendas = require("../models/legendas")
local LegendasUI = require("legendas")
local Marcas = require("marcas")
local Stores = require("../stores")
local Torrent = require("../models/torrent")
local Transmissao = require("transmissao")
local Validacao = require("validacao")

export type Midia = {
    key: string,
    title: string,
    fonte: string,
    legenda: string?,
    audio: string?,
    player: string?,
    item: Item.Item?,
    -- `fonte` é um torrent, e este é o vídeo dele que interessa.
    torrent: Torrent.Procura?,
    -- Para achar outras legendas; sem isto, vale o título.
    procura: Legendas.Procura?,
    -- O episódio seguinte.
    proximo: (() -> Midia?)?,
}

local M = {}

local historico: { Historico.Entrada } = {}
local atual: Historico.Entrada? = nil
local sessao = 0
local gravado_em = 0
-- Onde estava no tique anterior: um salto é gravado na hora.
local vista = 0
local pausado = false
-- As faixas embutidas a ligar quando o vídeo de dentro abrir.
local faixas: { audio: number?, subtitles: number? } = {}
local arquivos: { any } = {}

-- O histórico mudou: a grade "Em andamento" e a ficha podem estar mostrando.
M.ao_mudar = function(_key: string): () end

function M.historico(): { Historico.Entrada }
    return historico
end

local function publicar_biblioteca(): ()
    Stores.biblioteca.set("videos", Biblioteca.montar(arquivos, historico))
end

function M.carregar_biblioteca(): ()
    local a = Ajustes.ler()
    arquivos = json.decode(biblioteca.scan({ a.videos, a.downloads }))
    publicar_biblioteca()
end

function M.semear(): ()
    LegendasUI.semear()
    historico = Historico.ler()
    Stores.reproducao.reset()
    publicar_biblioteca()
end

-- Nos últimos segundos aparece o "A seguir". Num vídeo curto, nunca.
local AVISO, CURTO = 60, 180

local seguinte: Midia? = nil
-- Foi a pessoa que fechou: não emenda no próximo.
local parado = false
-- O que a pessoa pediu: não emendar no próximo, ou já ir para ele.
local dispensado, adiante = false, false
-- O torrent do próximo já foi pedido.
local adiantado = false
-- Como a tela deste vídeo passa ao próximo.
local tela = { mini = false, cheia = false }

local function falhar(mensagem: string?): ()
    tela = { mini = false, cheia = false }
    toast({ message = tostring(mensagem), kind = "error" })
end

local function esquecer_seguinte(): ()
    seguinte = nil
    dispensado, adiante, adiantado, parado = false, false, false, false
end

--- Põe na tela o vídeo que o `player.play` aceitou, ou a tira.
local function mostrar(
    nome: string,
    fonte: string,
    titulo: string,
    inicio: number,
    legenda: string?,
    atraso: number
): ()
    if nome == "" then
        if Stores.player.nome ~= "" then
            LegendasUI.fechar()
            Transmissao.fechar()
            Stores.player.reset()
            fullscreen_window(false)
        end
        return
    end
    local a = Ajustes.ler()
    Stores.player.set({
        nome = nome,
        fonte = fonte,
        titulo = titulo,
        inicio = inicio,
        volume = tonumber(storage.get("volume")) or 1,
        rede = string.match(fonte, "^https?://") ~= nil
            and not string.match(fonte, "^http://127%.0%.0%.1[:/]"),
        legenda = legenda or "",
        atraso = atraso,
        mini = tela.mini,
    })
    if tela.cheia or a.tela_cheia and not tela.mini then
        fullscreen_window(true, `player-{nome}`)
    end
    tela = { mini = false, cheia = false }
end

--- O vídeo de dentro abriu: liga as faixas escolhidas na ficha, e as legendas
--- que a pessoa trouxe da outra vez.
function M.ao_abrir(): ()
    local nome = Stores.player.nome
    if faixas.audio then
        LegendasUI.ligar(nome, "audio", faixas.audio)
    end
    if faixas.subtitles then
        LegendasUI.ligar(nome, "subtitles", faixas.subtitles)
    end
    LegendasUI.ao_abrir(nome)
end

function M.ao_mudar_faixas(): ()
    LegendasUI.ao_mudar_faixas(Stores.player.nome, Stores.player.fonte)
end

--- Abre a mídia no player. Suspende se a legenda precisa ser baixada.
local function abrir(nova: Midia, fonte: string): boolean
    local a = Ajustes.ler()
    local tipo, resto = string.match(nova.legenda or "", "^(%a+):(.+)$")
    local comando = nova.player or a.player
    local legenda: string?, faixa: number? = nil, nil
    local atraso, guardada = 0, false
    if comando == "dentro" then
        atraso, guardada = LegendasUI.preparar(
            nova.key,
            nova.legenda or "",
            nova.procura or { imdb = "", titulo = nova.title }
        )
    end
    if tipo == "faixa" then
        faixa = tonumber(resto)
    elseif tipo and resto and not guardada then
        -- Os de fora leem uma URL sozinhos.
        legenda = if tipo == "url" and comando ~= "dentro"
            then resto
            else LegendasUI.no_disco(tipo, resto)
    end

    local anterior = Historico.achar(historico, nova.key)
    local inicio = Historico.inicio(anterior)
    local res = player.play(fonte, {
        key = nova.key,
        title = nova.title,
        subtitle = legenda,
        subtitle_track = faixa,
        audio_track = tonumber(nova.audio or ""),
        start = inicio,
        command = comando,
        fullscreen = a.tela_cheia,
        passthrough = a.passthrough,
    })
    if not res.ok then
        falhar(res.error)
        return false
    end
    esquecer_seguinte()
    seguinte = if nova.proximo then nova.proximo() else nil
    Transmissao.abrir(tostring(res.message))
    atual = {
        key = nova.key,
        title = nova.title,
        fonte = nova.fonte,
        legenda = nova.legenda or "",
        item = nova.item,
        position = inicio,
        duration = if anterior then anterior.duration else 0,
    }
    local s = json.decode(player.status())
    sessao = s.session
    gravado_em = os.time()
    vista, pausado = inicio, false
    faixas = {
        audio = tonumber(nova.audio or ""),
        subtitles = if guardada then nil else faixa,
    }
    mostrar(
        s.video or "",
        tostring(res.message),
        nova.title,
        inicio,
        legenda,
        atraso
    )
    Stores.reproducao.set({
        tocando = true,
        titulo = nova.title,
        tempo = i18n.tr("abrindo…"),
        pausado = false,
        progresso = 0,
    })
    return true
end

-- A mídia de um torrent que ainda busca os metadados.
local esperada: Midia? = nil
local relogio: Timer? = nil

local function desistir(): ()
    esperada = nil
    if relogio then
        relogio:cancel()
        relogio = nil
    end
    if not atual then
        Stores.reproducao.set("tocando", false)
    end
end

--- Um tique da espera: toca assim que o torrent disser que vídeos tem.
function M.acompanhar_torrent(): ()
    local nova = esperada
    if not nova or not nova.torrent then
        return
    end
    local s = json.decode(torrents.lookup(nova.fonte))
    if s.state == "buscando" or s.state == "verificando" then
        -- Com outra mídia tocando, a barra continua sendo a dela.
        if not atual then
            Stores.reproducao.set({
                tocando = true,
                controles = false,
                titulo = nova.title,
                tempo = i18n.tr(
                    if s.state == "buscando"
                        then "buscando metadados"
                        else "verificando arquivos"
                ),
                progresso = 0,
            })
        end
        return
    end
    desistir()
    if s.state == "erro" then
        falhar(s.error)
    elseif s.state == "pronto" then
        local indice = Torrent.escolher(s.videos, nova.torrent)
        if not indice then
            -- O torrent não é o vídeo pedido: não fica baixando nem semeando.
            Validacao.descartar(nova.fonte, s.id)
            falhar(Validacao.motivo(s.videos))
            return
        end
        Validacao.aceitar(nova.fonte)
        local res = torrents.stream_url(s.id, indice)
        if res.ok then
            abrir(nova, tostring(res.message))
        else
            falhar(res.error)
        end
    end
end

-- Pede o torrent, se ele ainda não está na sessão.
local function pedir(nova: Midia): CommandResult
    Validacao.registrar(nova.fonte)
    if json.decode(torrents.lookup(nova.fonte)).state == "pronto" then
        return { ok = true }
    end
    return torrents.add(nova.fonte)
end

--- Toca a mídia. A de um torrent só abre depois dos metadados, em segundo
--- plano.
function M.tocar(nova: Midia): boolean
    desistir()
    if not nova.torrent then
        return abrir(nova, nova.fonte)
    end
    local res = pedir(nova)
    if not res.ok then
        falhar(res.error)
        return false
    end
    esperada = nova
    relogio = every(500, M.acompanhar_torrent)
    M.acompanhar_torrent()
    return true
end

local function registrar(entrada: Historico.Entrada): ()
    historico = Historico.registrar(historico, entrada)
    Historico.gravar(historico)
    gravado_em = os.time()
end

local function terminar(entrada: Historico.Entrada, erro: string): ()
    local proxima = seguinte
    local emendar = adiante
        or Ajustes.ler().proximo_auto and not dispensado and not parado
    if adiante and entrada.duration > 0 then
        -- Quem passa ao próximo no fim deste já o viu.
        entrada.position = entrada.duration
    end
    atual = nil
    esquecer_seguinte()
    Stores.reproducao.set("tocando", false)
    mostrar("", "", "", 0, nil, 0)
    if erro ~= "" then
        falhar(erro)
    elseif entrada.duration > 0 then
        registrar(entrada)
        local acabou = Historico.assistido(entrada)
        local item = entrada.item
        if
            acabou
            and item
            and item.tipo == "movie"
            and not Marcas.tem(item.uid, "assistido")
        then
            Marcas.definir(item, "assistido", true)
        end
        if acabou and proxima and emendar then
            after(0, function(): ()
                M.tocar(proxima)
            end)
        else
            tela = { mini = false, cheia = false }
        end
    end
    publicar_biblioteca()
    M.ao_mudar(entrada.key)
end

-- O último minuto: o cartão com o próximo. Voltar o vídeo o tira.
local function anunciar(posicao: number, duracao: number): ()
    if Stores.player.nome == "" then
        return
    end
    local falta = math.ceil(duracao - posicao)
    local mostra = seguinte ~= nil
        and not dispensado
        and duracao >= CURTO
        and falta <= AVISO
    Stores.player.set({
        a_seguir = if mostra and seguinte then seguinte.title else "",
        falta = if mostra then falta else 0,
    })
end

-- Da metade em diante, com este já inteiro no disco, o próximo começa a baixar.
-- Antes disso os dois disputariam a mesma banda.
local function adiantar(posicao: number, duracao: number): ()
    local nova = seguinte
    if
        nova
        and nova.torrent
        and not adiantado
        and posicao / duracao >= 0.5
        and Transmissao.completo()
        and Ajustes.ler().proximo_auto
    then
        adiantado = true
        if pedir(nova).ok then
            Validacao.agendar(nova.fonte, nova.torrent, true)
        end
    end
end

--- Um tique do acompanhamento.
function M.acompanhar(): ()
    local entrada = atual
    if not entrada then
        return
    end
    local s = json.decode(player.status())
    if s.session ~= sessao then
        return
    end
    if Stores.player.nome ~= "" then
        LegendasUI.anotar(Stores.player.nome)
    end
    Stores.reproducao.set("controles", s.controls)
    if s.paused ~= Stores.reproducao.pausado then
        Stores.reproducao.set("pausado", s.paused)
    end
    if s.duration > 0 then
        entrada.position = s.position
        entrada.duration = s.duration
        Stores.reproducao.set({
            tempo = `{Historico.tempo(s.position)} / {Historico.tempo(
                s.duration
            )}`,
            progresso = Historico.porcento(entrada),
        })
        anunciar(s.position, s.duration)
        adiantar(s.position, s.duration)
    end
    if s.active then
        Transmissao.acompanhar(s.duration)
    end
    -- Pausar ou pular é quando se costuma parar: não espera os dez segundos.
    local mudou = s.paused and not pausado or math.abs(s.position - vista) > 5
    vista, pausado = s.position, s.paused
    if not s.active then
        -- O próximo filme abre no volume deste.
        if (s.volume or 0) > 0 then
            storage.set("volume", s.volume)
        end
        terminar(entrada, s.error)
    elseif entrada.duration > 0 and (mudou or os.time() - gravado_em >= 10) then
        registrar(entrada)
    end
end

--- O vídeo de dentro acabou, sem esperar o tique. `cheia`: em tela cheia.
function M.acabou(cheia: boolean): ()
    tela = { mini = Stores.player.mini, cheia = cheia }
    M.acompanhar()
end

--- "Assistir já": o próximo, na mesma tela.
function M.tocar_seguinte(cheia: boolean): ()
    if seguinte then
        adiante = true
        tela = { mini = Stores.player.mini, cheia = cheia }
        player.stop()
        M.acompanhar()
    end
end

--- "Agora não": este vai até o fim, e o app para nele.
function M.dispensar(): ()
    dispensado = true
    Stores.player.set("a_seguir", "")
end

--- O quadro pequeno no canto, com o app à vista, ou de volta.
function M.alternar_mini(): ()
    local mini = not Stores.player.mini
    if mini then
        fullscreen_window(false)
    end
    Stores.player.set("mini", mini)
end

function M.parar(): ()
    desistir()
    parado = true
    player.stop()
    -- A tela do vídeo de dentro sai já, e não no próximo tique.
    if Stores.player.nome ~= "" then
        M.acompanhar()
    end
end

function M.pausar(): ()
    local res = player.toggle_pause()
    if not res.ok then
        falhar(res.error)
    end
end

function M.avancar(segundos: any): ()
    player.seek(tonumber(segundos) or 0)
end

function M.reproduzir_biblioteca(id: string): ()
    for _, arquivo in arquivos do
        if arquivo.id == id then
            M.tocar({
                key = arquivo.path,
                title = arquivo.title,
                fonte = arquivo.path,
            })
            return
        end
    end
end

--- Um download HTTP concluído: a mesma chave da Biblioteca, o caminho. Sem
--- `programa`, vale o player das configurações.
function M.assistir_arquivo(
    caminho: string,
    titulo: string,
    programa: string?
): ()
    M.tocar({
        key = caminho,
        title = titulo,
        fonte = caminho,
        player = programa,
    })
end

function M.assistir_torrent(
    id: string,
    arquivo: number,
    titulo: string,
    programa: string?
): ()
    local res = torrents.stream_url(id, arquivo)
    if not res.ok then
        falhar(res.error)
        return
    end
    M.tocar({
        key = `torrent:{id}:{arquivo}`,
        title = titulo,
        fonte = tostring(res.message),
        player = programa,
    })
end

--- Retoma algo que não tem ficha: um torrent ou um arquivo local.
function M.continuar(key: string): ()
    local entrada = Historico.achar(historico, key)
    if not entrada then
        return
    end
    -- A porta do stream muda a cada execução: a URL gravada não vale mais.
    local id, arquivo = string.match(key, "^torrent:(%x+):(%d+)$")
    if id and arquivo then
        M.assistir_torrent(id, tonumber(arquivo) or 0, entrada.title)
    else
        M.tocar({
            key = key,
            title = entrada.title,
            fonte = entrada.fonte,
            legenda = entrada.legenda,
        })
    end
end

function M.esquecer(key: string): ()
    historico = Historico.remover(historico, key)
    Historico.gravar(historico)
    publicar_biblioteca()
    M.ao_mudar(key)
end

function M.limpar(): ()
    historico = {}
    Historico.gravar(historico)
    publicar_biblioteca()
    M.ao_mudar("")
end

function M.recarregar_biblioteca(): ()
    M.carregar_biblioteca()
    toast({
        message = string.format(i18n.tr("%d vídeos na biblioteca"), #arquivos),
        kind = "success",
    })
end

return M
