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

-- De onde se baixa cada uma que já apareceu numa busca.
local links: { [string]: string } = {}

-- O link expira; o arquivo fica no cache.
function M.baixar(id: string): (string?, string)
    local caminho = `{Ajustes.ler().cache}/legendas/org-{id}.srt`
    if Legendas.valida(read_file(caminho)) then
        return caminho, ""
    end
    local link = links[id]
    if not link then
        return nil, ""
    end
    local res = download_file(link, caminho, BAIXAR)
    if not res.ok then
        return nil, tostring(res.error or "")
    elseif not Legendas.valida(read_file(caminho)) then
        return nil, i18n.tr("O OpenSubtitles recusou o download.")
    end
    return caminho, ""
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

-- Um pedido por idioma. O erro de um não esconde o que os outros acharam.
local function pedir(urls: { string }): ({ Legendas.Achada }, string)
    local achadas: { Legendas.Achada } = {}
    local erro = ""
    for _, url in urls do
        local res = fetch(url, {
            headers = Legendas.cabecalhos,
            timeout = 20000,
            max_redirects = 3,
        })
        if res.ok then
            for _, achada in Legendas.ler_busca(res.body) do
                links[string.sub(achada.value, 4)] = achada.link
                table.insert(achadas, achada)
            end
        else
            erro = `OpenSubtitles: {res.error or res.status}`
        end
    end
    return Legendas.ordenar(achadas), erro
end

--- O que achou e, sem nada, o que dizer.
function M.procurar(p: Legendas.Procura): ({ Legendas.Achada }, string)
    local achadas, erro =
        pedir(Legendas.urls_busca(p, Ajustes.ler().legenda_idioma))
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
        pedir(Legendas.urls_hash(h.hash, Ajustes.ler().legenda_idioma))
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
