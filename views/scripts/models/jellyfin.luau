--!strict
-- O Jellyfin como fonte. Módulo puro: monta caminhos e corpos e interpreta as
-- respostas; quem chama a rede é `handlers/conta`.

local Ficha = require("ficha")
local Item = require("item")

local POR_PAGINA = 60
-- O Jellyfin conta o tempo em intervalos de 100 ns.
local TICKS = 10000000

local ORDENS: { [string]: string } = {
    populares = "sortBy=PlayCount,CommunityRating&sortOrder=Descending",
    recentes = "sortBy=DateCreated&sortOrder=Descending",
    ano = "sortBy=PremiereDate,ProductionYear&sortOrder=Descending",
    nome = "sortBy=SortName&sortOrder=Ascending",
    nota = "sortBy=CommunityRating&sortOrder=Descending",
}

local Jellyfin = { por_pagina = POR_PAGINA }

--- Aceita `casa:8096`, com ou sem esquema e barra final.
function Jellyfin.normalizar(endereco: string): string
    local limpo = string.gsub(string.gsub(endereco, "^%s+", ""), "%s+$", "")
    limpo = string.gsub(limpo, "/+$", "")
    -- O endereço copiado do navegador vem com a página.
    limpo = string.gsub(limpo, "/web/?.*$", "")
    if limpo == "" then
        return ""
    end
    return if string.match(limpo, "^https?://") then limpo else `http://{limpo}`
end

--- O `Authorization`. As aspas de um valor quebrariam o cabeçalho.
function Jellyfin.cabecalho(dispositivo: string, token: string?): string
    local base = 'MediaBrowser Client="Popcorn Time Rs", Device="Desktop", '
        .. `DeviceId="{dispositivo}", Version="0.1.0"`
    return if token and token ~= ""
        then `{base}, Token="{string.gsub(token, '"', "")}"`
        else base
end

function Jellyfin.busca(
    usuario: string,
    busca: string,
    aba: string,
    genero: string,
    ordem: string,
    pagina: number
): string
    local tipos = if aba == "filmes"
        then "Movie"
        elseif aba == "series" then "Series"
        else "Movie,Series"
    local partes = {
        `/Items?userId={Item.codificar(usuario)}`,
        "recursive=true",
        `includeItemTypes={tipos}`,
        "fields=OriginalTitle,ChildCount",
        `limit={POR_PAGINA}`,
        `startIndex={(pagina - 1) * POR_PAGINA}`,
        ORDENS[ordem] or ORDENS.populares,
    }
    if aba == "anime" then
        table.insert(partes, "genres=Anime%7CAnimation%7CAnima%C3%A7%C3%A3o")
    elseif genero ~= "" then
        table.insert(partes, `genres={Item.codificar(genero)}`)
    end
    if busca ~= "" then
        table.insert(partes, `searchTerm={Item.codificar(busca)}`)
    end
    return table.concat(partes, "&")
end

function Jellyfin.caminho_generos(usuario: string, aba: string): string
    local tipo = if aba == "series" then "Series" else "Movie"
    return `/Genres?userId={Item.codificar(usuario)}&includeItemTypes={tipo}`
        .. "&recursive=true&sortBy=SortName"
end

function Jellyfin.caminho_ficha(usuario: string, id: string): string
    return `/Items/{Item.codificar(id)}?userId={Item.codificar(usuario)}`
end

function Jellyfin.caminho_temporadas(usuario: string, id: string): string
    return `/Shows/{Item.codificar(id)}/Seasons`
        .. `?userId={Item.codificar(usuario)}`
end

function Jellyfin.caminho_episodios(
    usuario: string,
    serie: string,
    temporada: string
): string
    return `/Shows/{Item.codificar(serie)}/Episodes`
        .. `?userId={Item.codificar(usuario)}`
        .. `&seasonId={Item.codificar(temporada)}`
        .. "&fields=Overview,MediaSources,MediaStreams"
end

--- O próximo episódio que o servidor sugere para a série.
function Jellyfin.caminho_proximo(usuario: string, serie: string): string
    return `/Shows/NextUp?userId={Item.codificar(usuario)}`
        .. `&seriesId={Item.codificar(serie)}&limit=1`
end

--- Tudo o que o servidor tem marcado: `IsFavorite` ou `IsPlayed`.
function Jellyfin.caminho_marcados(usuario: string, filtro: string): string
    return `/Items?userId={Item.codificar(usuario)}&recursive=true`
        .. `&includeItemTypes=Movie,Series&filters={filtro}`
        .. "&fields=OriginalTitle,ChildCount&sortBy=SortName&limit=1000"
end

function Jellyfin.caminho_marca(
    usuario: string,
    campo: string,
    id: string
): string
    local rota = if campo == "favorito"
        then "UserFavoriteItems"
        else "UserPlayedItems"
    return `/{rota}/{Item.codificar(id)}?userId={Item.codificar(usuario)}`
end

local function decodificar(corpo: string): any
    local ok, dados = pcall(json.decode, corpo)
    return if ok and type(dados) == "table" then dados else nil
end

local function texto(valor: any): string
    return if type(valor) == "string"
        then valor
        elseif type(valor) == "number" then tostring(valor)
        else ""
end

local function lista(valor: any): { any }
    return if type(valor) == "table" then valor else {}
end

--- `{ token, id, nome }` do login, ou nil.
function Jellyfin.ler_login(
    corpo: string
): { token: string, id: string, nome: string }?
    local dados = decodificar(corpo)
    local usuario = if dados then dados.User else nil
    if
        type(usuario) ~= "table"
        or texto(dados.AccessToken) == ""
        or texto(usuario.Id) == ""
    then
        return nil
    end
    return {
        token = dados.AccessToken,
        id = usuario.Id,
        nome = texto(usuario.Name),
    }
end

function Jellyfin.ler_generos(corpo: string): { any }
    local saida: { any } = { { label = i18n.tr("Todos"), value = "" } }
    for _, genero in lista((decodificar(corpo) or {}).Items) do
        local nome = texto(genero.Name)
        if nome ~= "" then
            table.insert(saida, { label = nome, value = nome })
        end
    end
    return json.array(saida)
end

local function url_capa(
    base: string,
    dados: any,
    largura: number,
    altura: number
): string
    local marca = if type(dados.ImageTags) == "table"
        then texto(dados.ImageTags.Primary)
        else ""
    if marca == "" then
        return ""
    end
    return `{base}/Items/{dados.Id}/Images/Primary`
        .. `?fillWidth={largura}&fillHeight={altura}&quality=90&format=Jpg`
        .. `&tag={Item.codificar(marca)}`
end

local function url_fundo(base: string, dados: any): string
    local id, marca = dados.Id, texto(lista(dados.BackdropImageTags)[1])
    if marca == "" then
        id, marca =
            dados.ParentBackdropItemId,
            texto(lista(dados.ParentBackdropImageTags)[1])
    end
    if marca == "" or texto(id) == "" then
        return ""
    end
    return `{base}/Items/{id}/Images/Backdrop/0`
        .. `?maxWidth=640&quality=80&format=Jpg&tag={Item.codificar(marca)}`
end

local function do_usuario(dados: any): any
    return if type(dados.UserData) == "table" then dados.UserData else {}
end

--- `{ itens, total }`, ou nil se a resposta não é a esperada.
function Jellyfin.ler_busca(
    corpo: string,
    base: string
): ({ Item.Item }?, number)
    local dados = decodificar(corpo)
    if not dados or type(dados.Items) ~= "table" then
        return nil, 0
    end
    local itens: { Item.Item } = {}
    for _, d in dados.Items do
        local id = texto(d.Id)
        if Item.id_valido(id) then
            local u = do_usuario(d)
            local item = Item.novo({
                uid = `jf:{id}`,
                id = id,
                fonte = "jf",
                tipo = if d.Type == "Series" then "series" else "movie",
                title = texto(d.Name),
                original = texto(d.OriginalTitle),
                year = texto(d.ProductionYear),
                rating = tonumber(d.CommunityRating) or 0,
                capa_url = url_capa(base, d, 300, 441),
                favorito = u.IsFavorite == true,
                assistido = u.Played == true,
                temporadas = if d.Type == "Series"
                    then tonumber(d.ChildCount) or 0
                    else 0,
            })
            table.insert(itens, item)
        end
    end
    return itens, tonumber(dados.TotalRecordCount) or #itens
end

local NOMES: { [string]: string } =
    { mov = "mp4", matroska = "mkv", mpegts = "ts" }

-- `mov,mp4,m4a,…` é o nome do demuxer, não a extensão.
local function extensao(container: string): string
    local primeira = string.match(container, "^[%w]+") or "mp4"
    return NOMES[primeira] or primeira
end

-- `Título da faixa - English - AAC - Stereo - Default` →
-- `English - AAC - Stereo`.
local function nome_da_faixa(s: any): string
    local nome, titulo = texto(s.DisplayTitle), texto(s.Title)
    if nome == "" then
        return texto(s.Language)
    end
    if titulo ~= "" and string.sub(nome, 1, #titulo + 3) == `{titulo} - ` then
        nome = string.sub(nome, #titulo + 4)
    end
    return (string.gsub(nome, " %- Default$", ""))
end

--- As versões de um filme ou episódio, da maior resolução para a menor.
function Jellyfin.ler_versoes(dados: any): { Ficha.Versao }
    local saida: { Ficha.Versao & { altura: number } } = {}
    for _, m in lista(dados.MediaSources) do
        local id = texto(m.Id)
        local altura, embutidas = 0, 0
        local legendas: { Ficha.Faixa }, audios: { Ficha.Faixa } = {}, {}
        for _, s in lista(m.MediaStreams) do
            local nome = nome_da_faixa(s)
            local idioma = string.lower(texto(s.Language))
            if s.Type == "Video" and altura == 0 then
                altura = tonumber(s.Height) or 0
            elseif s.Type == "Audio" then
                table.insert(
                    audios,
                    { label = nome, value = tostring(#audios), idioma = idioma }
                )
            elseif s.Type == "Subtitle" and s.IsExternal == true then
                if s.IsTextSubtitleStream == true then
                    table.insert(legendas, {
                        label = nome,
                        value = `jellyfin:Videos/{dados.Id}/{id}`
                            .. `/Subtitles/{s.Index}/0/Stream.srt`,
                        idioma = idioma,
                    })
                end
            elseif s.Type == "Subtitle" then
                table.insert(legendas, {
                    label = nome,
                    value = `faixa:{embutidas}`,
                    idioma = idioma,
                })
                embutidas += 1
            end
        end
        local caminho =
            `Videos/{dados.Id}/stream?static=true&mediaSourceId={Item.codificar(
                id
            )}`
        local bytes = tonumber(m.Size) or 0
        table.insert(saida, {
            id = id,
            label = if altura > 0 then `{altura}p` else texto(m.Name),
            fonte = `jellyfin:{caminho}`,
            download = caminho,
            arquivo = `{texto(m.Name)}.{extensao(texto(m.Container))}`,
            bytes = bytes,
            legendas = legendas,
            audios = audios,
            altura = altura,
        })
    end
    table.sort(saida, function(a: any, b: any): boolean
        return a.altura > b.altura
    end)
    return saida :: any
end

function Jellyfin.ler_alvo(dados: any): Ficha.Alvo
    local u = do_usuario(dados)
    return {
        id = texto(dados.Id),
        key = `jf:{texto(dados.Id)}`,
        numero = texto(dados.IndexNumber),
        title = texto(dados.Name),
        temporada = texto(dados.ParentIndexNumber),
        data = string.sub(texto(dados.PremiereDate), 1, 10),
        overview = texto(dados.Overview),
        posicao = (tonumber(u.PlaybackPositionTicks) or 0) / TICKS,
        duracao = (tonumber(dados.RunTimeTicks) or 0) / TICKS,
        assistido = u.Played == true,
        versoes = Jellyfin.ler_versoes(dados),
    }
end

--- A ficha; numa série, `alvos` vem vazio e as temporadas são outra chamada.
function Jellyfin.ler_ficha(corpo: string, base: string): Ficha.Ficha?
    local d = decodificar(corpo)
    if not d or texto(d.Id) == "" then
        return nil
    end
    local serie = d.Type == "Series"
    local u = do_usuario(d)
    local minutos = math.floor((tonumber(d.RunTimeTicks) or 0) / TICKS / 60)
    local ids = if type(d.ProviderIds) == "table" then d.ProviderIds else {}
    local trailer = lista(d.RemoteTrailers)[1]
    return {
        uid = `jf:{d.Id}`,
        id = d.Id,
        fonte = "jf",
        tipo = if serie then "series" else "movie",
        title = texto(d.Name),
        original = texto(d.OriginalTitle),
        year = texto(d.ProductionYear),
        duracao = if minutos > 0 then `{minutos} min` else "",
        generos = table.concat(
            lista(d.Genres),
            " / ",
            1,
            math.min(3, #lista(d.Genres))
        ),
        classificacao = texto(d.OfficialRating),
        situacao = texto(d.Status),
        rating = tonumber(d.CommunityRating) or 0,
        overview = texto(d.Overview),
        -- Só o formato do IMDb: o valor vira um endereço que abre no navegador.
        imdb = string.match(texto(ids.Imdb), "^tt%d+$") or "",
        trailer = if type(trailer) == "table"
            then string.match(texto(trailer.Url), "^https?://.+$") or ""
            else "",
        capa_url = url_capa(base, d, 300, 441),
        cartaz_url = url_capa(base, d, 450, 662),
        fundo_url = url_fundo(base, d),
        favorito = u.IsFavorite == true,
        assistido = u.Played == true,
        alvos = if serie then {} else { Jellyfin.ler_alvo(d) },
    }
end

function Jellyfin.ler_temporadas(corpo: string): { Ficha.Temporada }
    local saida: { Ficha.Temporada } = {}
    for _, d in lista((decodificar(corpo) or {}).Items) do
        table.insert(saida, { id = texto(d.Id), label = texto(d.Name) })
    end
    return saida
end

--- `temporada, episodio` do próximo, ou dois textos vazios.
function Jellyfin.ler_proximo(corpo: string): (string, string)
    local d = lista((decodificar(corpo) or {}).Items)[1]
    if type(d) ~= "table" then
        return "", ""
    end
    return texto(d.SeasonId), texto(d.Id)
end

function Jellyfin.ler_episodios(corpo: string): { Ficha.Alvo }
    local saida: { Ficha.Alvo } = {}
    for _, d in lista((decodificar(corpo) or {}).Items) do
        table.insert(saida, Jellyfin.ler_alvo(d))
    end
    return saida
end

--- O corpo dos avisos de reprodução (`/Sessions/Playing…`).
function Jellyfin.progresso(
    item: string,
    versao: string,
    segundos: number,
    pausado: boolean
): string
    return json.encode({
        ItemId = item,
        MediaSourceId = versao,
        PositionTicks = math.floor(segundos * TICKS),
        IsPaused = pausado,
        CanSeek = true,
        PlayMethod = "DirectPlay",
    })
end

return Jellyfin
