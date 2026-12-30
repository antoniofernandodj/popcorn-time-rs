--!strict
-- O player: abrir de onde parou, acompanhar a posição e gravar o histórico. O
-- de dentro do app e os de fora passam pelo mesmo `player`; só a abertura e o
-- fechamento da tela são diferentes.

local Ajustes = require("../models/ajustes")
local Biblioteca = require("../models/biblioteca")
local Historico = require("../models/historico")
local Item = require("../models/item")
local Legendas = require("../models/legendas")
local Marcas = require("marcas")
local Stores = require("../stores")
local Torrent = require("../models/torrent")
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
    -- Toca o episódio seguinte.
    proximo: (() -> ())?,
}

local M = {}

local historico: { Historico.Entrada } = {}
local atual: Historico.Entrada? = nil
local midia: Midia? = nil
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
    historico = Historico.ler()
    Stores.reproducao.reset()
    publicar_biblioteca()
end

local function falhar(mensagem: string?): ()
    toast({ message = tostring(mensagem), kind = "error" })
end

-- O link do OpenSubtitles expira; o arquivo fica no cache.
local function baixar_legenda(id: string): string?
    local a = Ajustes.ler()
    local caminho = `{a.cache}/legendas/{id}.srt`
    if read_file(caminho) then
        return caminho
    end
    local token = ""
    if a.os_usuario ~= "" and a.os_senha ~= "" then
        local login = fetch(Legendas.url_login, {
            method = "POST",
            headers = Legendas.cabecalhos(a.os_chave),
            body = json.encode({
                username = a.os_usuario,
                password = a.os_senha,
            }),
            timeout = 20000,
        })
        token = if login.ok then Legendas.campo(login.body, "token") else ""
    end
    local res = fetch(Legendas.url_download, {
        method = "POST",
        headers = Legendas.cabecalhos(a.os_chave, token),
        body = json.encode({ file_id = tonumber(id) }),
        timeout = 20000,
    })
    local link = if res.ok then Legendas.campo(res.body, "link") else ""
    if string.match(link, "^https://") then
        local baixada = download_file(
            link,
            caminho,
            { max_redirects = 3, max_bytes = 5000000, timeout = 20000 }
        )
        if baixada.ok then
            return caminho
        end
    end
    local motivo = Legendas.campo(res.body, "message")
    local aviso = i18n.tr("Não baixei a legenda; o vídeo abre sem ela.")
    toast({
        message = `{aviso} {motivo}`,
        kind = "warning",
    })
    return nil
end

-- O `videoplayer` só lê uma legenda do disco.
local function legenda_no_disco(url: string): string?
    if not string.match(url, "^https?://") then
        return url
    end
    local nome = string.sub((string.gsub(url, "[^%w%.]", "_")), -100)
    local caminho = `{Ajustes.ler().cache}/legendas/{nome}`
    if read_file(caminho) then
        return caminho
    end
    local baixada = download_file(
        url,
        caminho,
        { max_redirects = 3, max_bytes = 5000000, timeout = 20000 }
    )
    if baixada.ok then
        return caminho
    end
    toast({
        message = i18n.tr("Não baixei a legenda; o vídeo abre sem ela."),
        kind = "warning",
    })
    return nil
end

--- Põe na tela o vídeo que o `player.play` aceitou, ou a tira.
local function mostrar(
    nome: string,
    fonte: string,
    titulo: string,
    inicio: number,
    legenda: string?
): ()
    if nome == "" then
        if Stores.player.nome ~= "" then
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
        legenda_idioma = a.legenda_idioma,
        audio_idioma = a.audio_idioma,
    })
    if a.tela_cheia then
        fullscreen_window(true, `player-{nome}`)
    end
end

--- O vídeo de dentro abriu: liga as faixas escolhidas na ficha, que contam só
--- as que vêm no arquivo.
function M.ao_abrir(): ()
    local nome = Stores.player.nome
    local todas = video.tracks(nome)
    for tipo, posicao in faixas :: { [string]: number } do
        local n = 0
        for _, faixa in if tipo == "audio" then todas.audio else todas.subtitles do
            if not faixa.external then
                if n == posicao then
                    video.select(nome, tipo :: any, faixa.id)
                    break
                end
                n += 1
            end
        end
    end
end

--- Abre a mídia no player. Suspende se a legenda precisa ser baixada.
local function abrir(nova: Midia, fonte: string): boolean
    local a = Ajustes.ler()
    local tipo, resto = string.match(nova.legenda or "", "^(%a+):(.+)$")
    local legenda: string?, faixa: number? = nil, nil
    if tipo == "faixa" then
        faixa = tonumber(resto)
    elseif tipo == "url" then
        legenda = resto
    elseif tipo == "os" then
        legenda = baixar_legenda(resto :: string)
    end

    local comando = nova.player or a.player
    if comando == "dentro" and legenda then
        legenda = legenda_no_disco(legenda)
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
    midia = nova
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
    faixas = { audio = tonumber(nova.audio or ""), subtitles = faixa }
    mostrar(s.video or "", tostring(res.message), nova.title, inicio, legenda)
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

--- Toca a mídia. A de um torrent só abre depois dos metadados, em segundo
--- plano.
function M.tocar(nova: Midia): boolean
    desistir()
    if not nova.torrent then
        return abrir(nova, nova.fonte)
    end
    Validacao.registrar(nova.fonte)
    if json.decode(torrents.lookup(nova.fonte)).state ~= "pronto" then
        local res = torrents.add(nova.fonte)
        if not res.ok then
            falhar(res.error)
            return false
        end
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
    local m = midia
    atual, midia = nil, nil
    Stores.reproducao.set("tocando", false)
    mostrar("", "", "", 0)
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
        if acabou and m and m.proximo and Ajustes.ler().proximo_auto then
            after(0, m.proximo)
        end
    end
    publicar_biblioteca()
    M.ao_mudar(entrada.key)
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

function M.parar(): ()
    desistir()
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

--- Um download HTTP concluído: a mesma chave da Biblioteca, o caminho.
function M.assistir_arquivo(caminho: string, titulo: string): ()
    M.tocar({ key = caminho, title = titulo, fonte = caminho })
end

function M.assistir_torrent(id: string, arquivo: number, titulo: string): ()
    local res = torrents.stream_url(id, arquivo)
    if not res.ok then
        falhar(res.error)
        return
    end
    M.tocar({
        key = `torrent:{id}:{arquivo}`,
        title = titulo,
        fonte = tostring(res.message),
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
