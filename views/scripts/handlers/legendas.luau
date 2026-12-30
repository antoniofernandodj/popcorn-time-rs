--!strict
-- As legendas: procurar e baixar do OpenSubtitles, para a ficha e para o player,
-- e lembrar, em cada vídeo tocado dentro do app, as que a pessoa trouxe.

local Ajustes = require("../models/ajustes")
local Guardadas = require("../models/guardadas")
local Legendas = require("../models/legendas")
local Stores = require("../stores")

local M = {}

local BAIXAR = { max_redirects = 3, max_bytes = 5000000, timeout = 20000 }

local function avisar(motivo: string?): ()
    local aviso = i18n.tr("Não baixei a legenda; o vídeo abre sem ela.")
    toast({ message = `{aviso} {motivo or ""}`, kind = "warning" })
end

-- ── OpenSubtitles ────────────────────────────────────────────────────────

-- O link expira; o arquivo fica no cache.
function M.baixar(id: string): (string?, string)
    local a = Ajustes.ler()
    local caminho = `{a.cache}/legendas/{id}.srt`
    if read_file(caminho) then
        return caminho, ""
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
        if download_file(link, caminho, BAIXAR).ok then
            return caminho, ""
        end
    end
    return nil, Legendas.campo(res.body, "message")
end

--- A legenda da ficha (`os:…` ou `url:…`) para um player que a lê do disco.
--- Sem ela, avisa e o vídeo abre assim mesmo.
function M.no_disco(tipo: string, resto: string): string?
    if tipo == "os" then
        local caminho, motivo = M.baixar(resto)
        if not caminho then
            avisar(motivo)
        end
        return caminho
    elseif not string.match(resto, "^https?://") then
        return resto
    end
    local nome = string.sub((string.gsub(resto, "[^%w%.]", "_")), -100)
    local caminho = `{Ajustes.ler().cache}/legendas/{nome}`
    if read_file(caminho) or download_file(resto, caminho, BAIXAR).ok then
        return caminho
    end
    avisar()
    return nil
end

local function pedir(url: string): ({ Legendas.Achada }, string)
    local res = fetch(url, {
        headers = Legendas.cabecalhos(Ajustes.ler().os_chave),
        timeout = 20000,
        max_redirects = 3,
    })
    if res.ok then
        return Legendas.ler_busca(res.body), ""
    end
    local motivo = Legendas.campo(res.body, "message")
    return {}, `OpenSubtitles: {res.error} {motivo}`
end

--- O que achou e, sem nada, o que dizer.
function M.procurar(p: Legendas.Procura): ({ Legendas.Achada }, string)
    local a = Ajustes.ler()
    if a.os_chave == "" then
        return {},
            i18n.tr("Informe a chave do OpenSubtitles em Configurações.")
    end
    local achadas, erro = pedir(Legendas.url_busca(p, a.legenda_idioma))
    if #achadas == 0 and erro == "" then
        erro = i18n.tr("Nenhuma legenda encontrada.")
    end
    return achadas, erro
end

-- ── No player de dentro ──────────────────────────────────────────────────

local todas: { Guardadas.Guardada } = {}
local desta: Guardadas.Guardada = Guardadas.nova("", "")
local procura: Legendas.Procura = { imdb = "", titulo = "" }
local relogio: Timer? = nil
-- O vídeo já abriu, e o que muda daqui em diante é escolha da pessoa.
local aberto = false
-- Onde ficou a cópia de cada arquivo que entrou neste vídeo.
local copiadas: { [string]: string } = {}
-- A que o player ligou sozinho, e quantas havia.
local inicial, quantas = "", 0

function M.semear(): ()
    todas = Guardadas.ler()
end

local function gravar(): ()
    local ficam, saem = Guardadas.registrar(todas, desta)
    todas = ficam
    Guardadas.gravar(todas)
    for _, g in saem do
        legendas.forget(g.key)
    end
end

--- "Redefinir tudo": apaga também os arquivos.
function M.esquecer_tudo(): ()
    for _, g in todas do
        legendas.forget(g.key)
    end
    todas = {}
    Guardadas.gravar(todas)
end

--- Um vídeo vai abrir. Devolve o atraso guardado, e se a legenda dele também
--- está: aí a da ficha não precisa entrar.
function M.preparar(
    key: string,
    pedida: string,
    p: Legendas.Procura
): (number, boolean)
    aberto, procura, copiadas = false, p, {}
    local antes = Guardadas.achar(todas, key)
    desta = if antes then table.clone(antes) else Guardadas.nova(key, pedida)
    if desta.pedida ~= pedida then
        desta.ligada, desta.pedida, desta.atraso = "", pedida, 0
    end
    Stores.legendas.reset()
    return desta.atraso, desta.ligada ~= ""
end

-- `faixa:0` é a primeira das que vêm no vídeo.
local function das_embutidas(
    faixas: { VideoTrack },
    posicao: number
): VideoTrack?
    for _, faixa in faixas do
        if not faixa.external then
            if posicao == 0 then
                return faixa
            end
            posicao -= 1
        end
    end
    return nil
end

--- Liga uma faixa que vem no arquivo, pela posição.
function M.ligar(nome: string, tipo: "audio" | "subtitles", posicao: number): ()
    local faixas = video.tracks(nome)
    local lista = if tipo == "audio" then faixas.audio else faixas.subtitles
    local faixa = das_embutidas(lista, posicao)
    if faixa then
        video.select(nome, tipo, faixa.id)
    end
end

local function ligada(faixas: { VideoTrack }): string
    local n = 0
    for _, faixa in faixas do
        if faixa.selected then
            return if faixa.external
                then `arquivo:{faixa.file}`
                else `faixa:{n}`
        elseif not faixa.external then
            n += 1
        end
    end
    return "nenhuma"
end

--- O vídeo abriu: devolve as legendas que a pessoa trouxe da outra vez.
function M.ao_abrir(nome: string): ()
    local faixas = video.tracks(nome).subtitles
    inicial, quantas = ligada(faixas), #faixas
    local tipo, resto = string.match(desta.ligada, "^(%a+):?(.*)$")
    for _, a in desta.arquivos do
        video.add_subtitle(nome, a.caminho, {
            title = if a.titulo ~= "" then a.titulo else nil,
            lang = if a.idioma ~= "" then a.idioma else nil,
            select = tipo == "arquivo" and resto == a.caminho,
        })
    end
    if tipo == "faixa" then
        M.ligar(nome, "subtitles", tonumber(resto) or 0)
    elseif tipo == "nenhuma" then
        video.select(nome, "subtitles", nil)
    elseif tipo == "arquivo" then
        -- A que está ao lado do vídeo já entrou sozinha.
        for _, faixa in faixas do
            if faixa.file == resto then
                video.select(nome, "subtitles", faixa.id)
            end
        end
    end
    aberto = true
end

local function pasta_de(caminho: string): string
    return string.match(caminho, "^(.*)[/\\]") or ""
end

--- Entrou uma legenda, ou outra foi ligada. A que veio de fora (solta na
--- janela, aberta por um botão ou baixada) é copiada para a pasta do vídeo.
function M.ao_mudar_faixas(nome: string, fonte: string): ()
    if not aberto then
        return
    end
    local faixas = video.tracks(nome).subtitles
    local agora = ligada(faixas)
    if desta.ligada == "" and agora == inicial and #faixas == quantas then
        return
    end
    local arquivos: { Guardadas.Arquivo } = {}
    local postas: { [string]: boolean } = {}
    for _, faixa in faixas do
        local caminho = faixa.file or ""
        if
            faixa.external
            and caminho ~= ""
            and pasta_de(caminho) ~= pasta_de(fonte)
        then
            if not copiadas[caminho] then
                local res = legendas.keep(caminho, desta.key)
                copiadas[caminho] = if res.ok
                    then tostring(res.message)
                    else caminho
            end
            local copia = copiadas[caminho]
            -- Um `.zip` são várias faixas do mesmo arquivo.
            if not postas[copia] then
                postas[copia] = true
                table.insert(arquivos, {
                    caminho = copia,
                    titulo = faixa.title or "",
                    idioma = faixa.lang or "",
                })
            end
        end
    end
    local caminho = string.match(agora, "^arquivo:(.*)$")
    if caminho and copiadas[caminho] then
        agora = `arquivo:{copiadas[caminho]}`
    end
    desta.arquivos, desta.ligada = arquivos, agora
    gravar()
end

--- Um tique: o atraso é acertado com o filme andando, e não avisa.
function M.anotar(nome: string): ()
    local atraso = tonumber(video.state(nome).subtitle_delay) or 0
    if aberto and atraso ~= desta.atraso then
        desta.atraso = atraso
        gravar()
    end
end

function M.fechar(): ()
    aberto = false
    if relogio then
        relogio:cancel()
        relogio = nil
    end
    legendas.stop()
    Stores.legendas.reset()
end

-- As feitas para este arquivo, se o hash já se sabe; e se ainda se lê.
local function exatas(): ({ Legendas.Achada }, boolean)
    local h = json.decode(legendas.hash(Stores.player.fonte))
    if h.state ~= "pronto" then
        return {}, h.state == "lendo"
    end
    local achadas =
        pedir(Legendas.url_hash(h.hash, Ajustes.ler().legenda_idioma))
    for _, achada in achadas do
        achada.exata = true
    end
    return achadas, false
end

--- O "Procurar no OpenSubtitles" do menu do player. Num torrent, as pontas do
--- arquivo podem demorar: mostra já as do título, e as exatas quando vierem.
function M.buscar(): ()
    local nome = Stores.player.nome
    if Stores.legendas.procurando or nome == "" then
        return
    end
    Stores.legendas.set({
        procurando = true,
        motivo = "",
        achadas = json.array({}) :: { Legendas.Achada },
    })
    local pelo_titulo, erro = M.procurar(procura)
    if Stores.player.nome ~= nome then
        return
    end
    if Ajustes.ler().os_chave == "" then
        Stores.legendas.set({ procurando = false, motivo = erro })
        return
    end
    local function publicar(): boolean
        local do_arquivo, lendo = exatas()
        if Stores.player.nome == nome then
            local achadas = Legendas.juntar(do_arquivo, pelo_titulo)
            Stores.legendas.set({
                procurando = false,
                achadas = json.array(achadas),
                motivo = if #achadas == 0 and not lendo then erro else "",
                lendo = lendo,
            })
        end
        return lendo
    end
    if not publicar() or Stores.player.nome ~= nome then
        return
    end
    if relogio then
        relogio:cancel()
    end
    relogio = every(1000, function(): ()
        local h = json.decode(legendas.hash(Stores.player.fonte))
        if h.state ~= "lendo" and relogio then
            relogio:cancel()
            relogio = nil
            publicar()
        end
    end)
end

--- Baixa uma das achadas e a liga no vídeo.
function M.usar(value: string): ()
    local nome = Stores.player.nome
    local id = string.match(value, "^os:(%d+)$")
    if not id or Stores.legendas.baixando ~= "" then
        return
    end
    Stores.legendas.set({ baixando = value, motivo = "" })
    local caminho, motivo = M.baixar(id)
    if Stores.player.nome ~= nome then
        return
    end
    Stores.legendas.set("baixando", "")
    if not caminho then
        Stores.legendas.set(
            "motivo",
            `{i18n.tr("Não baixei a legenda.")} {motivo}`
        )
        return
    end
    for _, achada: Legendas.Achada in Stores.legendas.achadas do
        if achada.value == value then
            video.add_subtitle(nome, caminho, {
                -- O menu do player já diz o idioma ao lado.
                title = (string.gsub(achada.label, "^.- · ", "")),
                lang = achada.idioma,
                select = true,
            })
        end
    end
end

return M
