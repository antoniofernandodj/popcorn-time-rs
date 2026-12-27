--!strict
-- O catálogo das API Servers do Popcorn Time: URLs, a leitura da lista e a
-- ficha com os torrents de cada qualidade/episódio.

local Ficha = require("ficha")
local Item = require("item")

local ROTAS: { [string]: string } = {
    filmes = "movies",
    series = "shows",
    anime = "animes",
}

local ORDENS: { [string]: string } = {
    populares = "trending",
    recentes = "last added",
    ano = "year",
    nome = "title",
    nota = "rating",
}

local POR_PAGINA = 50

local Popcorn = { por_pagina = POR_PAGINA }

local function texto(valor: any): string
    if type(valor) == "table" then
        return texto(valor[1])
    end
    return if valor == nil then "" else tostring(valor)
end

local function nota(valor: any): number
    if type(valor) == "table" then
        local n = tonumber(valor.percentage)
        return if n then n / 10 else 0
    end
    return tonumber(valor) or 0
end

local function imagem(d: any, ...: string): string
    local atual = d
    for _, campo in { ... } do
        if type(atual) ~= "table" then
            return ""
        end
        atual = atual[campo]
    end
    return texto(atual)
end

function Popcorn.id(d: any, aba: string): string
    if aba == "anime" then
        local mal = texto(d.mal_id)
        if mal ~= "" then
            return mal
        end
    end
    local imdb = texto(d.imdb_id)
    if imdb ~= "" then
        return imdb
    end
    return texto(d._id)
end

--- A página da grade, com busca, gênero e ordem nos parâmetros do servidor.
function Popcorn.caminho_pagina(
    aba: string,
    pagina: number,
    busca: string,
    genero: string,
    ordem: string
): string
    local rota = ROTAS[aba] or "movies"
    local params: { string } = {}
    if busca ~= "" then
        table.insert(params, `keywords={Item.codificar(busca)}`)
    end
    if genero ~= "" then
        table.insert(params, `genre={Item.codificar(genero)}`)
    end
    local sort = ORDENS[ordem]
    if sort then
        table.insert(params, `sort={Item.codificar(sort)}`)
        table.insert(params, "order=-1")
    end
    local consulta = if #params > 0 then `?{table.concat(params, "&")}` else ""
    return `/{rota}/{pagina}{consulta}`
end

function Popcorn.caminho_stat(aba: string): string
    return `/{ROTAS[aba] or "movies"}/stat`
end

function Popcorn.caminho_ficha(aba: string, id: string): string
    local rota = if aba == "filmes"
        then "movie"
        elseif aba == "series" then "show"
        else "anime"
    return `/{rota}/{Item.codificar(id)}`
end

--- A lista de uma página; o total não vem na resposta, então é zero.
function Popcorn.ler_pagina(
    corpo: string,
    aba: string
): ({ Item.Item }?, number)
    local ok, dados = pcall(json.decode, corpo)
    if not ok or type(dados) ~= "table" then
        return nil, 0
    end
    local itens: { Item.Item } = {}
    for _, d in dados do
        if type(d) == "table" then
            local id = Popcorn.id(d, aba)
            if Item.id_valido(id) then
                local capa = imagem(d, "images", "poster")
                if capa == "" then
                    capa = imagem(d, "images", "banner")
                end
                if capa == "" then
                    capa = imagem(d, "images", "fanart")
                end
                local titulo = texto(d.title)
                local item = Item.novo({
                    uid = `api:{aba}:{id}`,
                    id = id,
                    fonte = "api",
                    categoria = aba,
                    tipo = if aba == "filmes" then "movie" else "series",
                    title = if titulo ~= "" then titulo else id,
                    year = texto(d.year),
                    rating = nota(d.rating),
                    capa_url = capa,
                    temporadas = tonumber(texto(d.num_seasons)) or 0,
                })
                table.insert(itens, item)
            end
        end
    end
    return itens, 0
end

--- `/movies/stat` e `/shows/stat`: `{ generio: { title, count } }`.
function Popcorn.ler_generos(corpo: string): { any }
    local saida: { any } = {}
    local ok, dados = pcall(json.decode, corpo)
    if ok and type(dados) == "table" then
        for genero, info in dados do
            if genero ~= "all" then
                local titulo = if type(info) == "table"
                    then texto(info.title)
                    else texto(info)
                table.insert(
                    saida,
                    { label = i18n.tr(titulo), value = tostring(genero) }
                )
            end
        end
    end
    table.sort(saida, function(a: any, b: any): boolean
        return tostring(a.label) < tostring(b.label)
    end)
    table.insert(saida, 1, { label = i18n.tr("Todos"), value = "" })
    return json.array(saida)
end

--- Os `.torrents` vêm por idioma e qualidade nos filmes, e só por qualidade
--- nos episódios. Os dois formatos são achatados aqui.
local function versoes_de(torrents: any): { Ficha.Versao }
    local achados: { any } = {}
    local function visitar(no: any, idioma: string, qualidade: string): ()
        if type(no) ~= "table" then
            return
        end
        if type(no.url) == "string" then
            table.insert(achados, {
                url = string.gsub(no.url, "&amp;", "&"),
                idioma = idioma,
                qualidade = if qualidade ~= ""
                    then qualidade
                    else texto(no.quality),
                arquivo = texto(no.file),
                size = tonumber(no.size) or 0,
            })
            return
        end
        for chave, filho in no do
            local nome = tostring(chave)
            if nome == "0" then
                -- "A melhor", repetida de uma das outras: a qualidade dela está
                -- no campo.
                visitar(filho, idioma, "")
            elseif string.match(nome, "^%d+p$") then
                visitar(filho, idioma, nome)
            elseif idioma == "" then
                visitar(filho, nome, qualidade)
            else
                visitar(filho, idioma, nome)
            end
        end
    end
    visitar(torrents, "", "")
    table.sort(achados, function(a: any, b: any): boolean
        local qa, qb =
            tonumber(string.match(a.qualidade, "^(%d+)p") or ""),
            tonumber(string.match(b.qualidade, "^(%d+)p") or "")
        return (qa or 0) > (qb or 0)
    end)
    local saida: { Ficha.Versao } = {}
    local vistas: { [string]: boolean } = {}
    for i, a in achados do
        if vistas[a.url] then
            continue
        end
        vistas[a.url] = true
        local qualidade = if a.qualidade ~= "" then a.qualidade else "video"
        table.insert(saida, {
            id = `{qualidade}:{i}`,
            label = if a.idioma ~= ""
                then `{qualidade} · {a.idioma}`
                else qualidade,
            fonte = a.url,
            download = a.url,
            arquivo = qualidade,
            bytes = a.size,
            torrent = a.arquivo,
            legendas = {},
            audios = {},
        })
    end
    return saida
end

local function data_de(valor: any): string
    local n = tonumber(valor)
    if n then
        return os.date("!%Y-%m-%d", n)
    end
    return texto(valor)
end

local function alvos_de_episodios(episodios: any, id: string): { Ficha.Alvo }
    local saida: { Ficha.Alvo } = {}
    if type(episodios) ~= "table" then
        return saida
    end
    for _, e in episodios do
        if type(e) == "table" then
            local temporada, numero = texto(e.season), texto(e.episode)
            local versoes = versoes_de(e.torrents)
            if #versoes > 0 and temporada ~= "" and numero ~= "" then
                table.insert(saida, {
                    id = `{temporada}x{numero}`,
                    key = `api:{id}:{temporada}:{numero}`,
                    numero = numero,
                    temporada = temporada,
                    data = data_de(e.first_aired),
                    title = if texto(e.title) ~= ""
                        then texto(e.title)
                        else `Episódio {numero}`,
                    overview = texto(e.overview),
                    posicao = 0,
                    duracao = 0,
                    assistido = false,
                    versoes = versoes,
                })
            end
        end
    end
    table.sort(saida, function(a: Ficha.Alvo, b: Ficha.Alvo): boolean
        local ta, tb = tonumber(a.temporada) or 0, tonumber(b.temporada) or 0
        if ta ~= tb then
            return ta < tb
        end
        return (tonumber(a.numero) or 0) < (tonumber(b.numero) or 0)
    end)
    return saida
end

--- A ficha de `/movie/{imdb}`, `/show/{imdb}` ou `/anime/{mal}`.
function Popcorn.ler_ficha(corpo: string, aba: string): Ficha.Ficha?
    local ok, dados = pcall(json.decode, corpo)
    if not ok or type(dados) ~= "table" then
        return nil
    end
    local id = Popcorn.id(dados, aba)
    if not Item.id_valido(id) then
        return nil
    end
    local titulo = texto(dados.title)
    if titulo == "" then
        titulo = id
    end
    local capa = imagem(dados, "images", "poster")
    if capa == "" then
        capa = imagem(dados, "images", "banner")
    end
    local fundo = imagem(dados, "images", "fanart")
    local runtime = tonumber(texto(dados.runtime)) or 0
    local generos = if type(dados.genres) == "table"
        then table.concat(dados.genres, ", ")
        else texto(dados.genres)
    local alvos: { Ficha.Alvo } = {}
    if aba == "filmes" then
        local versoes = versoes_de(dados.torrents)
        if #versoes > 0 then
            table.insert(alvos, {
                id = "movie",
                key = `api:{id}:movie`,
                numero = "",
                temporada = "",
                data = "",
                title = titulo,
                overview = "",
                posicao = 0,
                duracao = runtime * 60,
                assistido = false,
                versoes = versoes,
            })
        end
    else
        alvos = alvos_de_episodios(dados.episodes, id)
    end
    return {
        uid = `api:{aba}:{id}`,
        id = id,
        fonte = "api",
        tipo = if aba == "filmes" then "movie" else "series",
        title = titulo,
        original = "",
        year = texto(dados.year),
        duracao = if runtime > 0 then `{runtime} min` else "",
        generos = generos,
        classificacao = texto(dados.certification),
        situacao = texto(dados.status),
        rating = nota(dados.rating),
        overview = texto(dados.synopsis),
        imdb = if aba == "anime" then "" else id,
        trailer = texto(dados.trailer),
        capa_url = capa,
        cartaz_url = capa,
        fundo_url = fundo,
        favorito = false,
        assistido = false,
        alvos = alvos,
    }
end

--- As temporadas que existem na ficha, para o seletor da tela.
function Popcorn.temporadas(alvos: { Ficha.Alvo }): { any }
    local vistas: { string } = {}
    local saida: { any } = {}
    for _, a in alvos do
        if a.temporada ~= "" and not table.find(vistas, a.temporada) then
            table.insert(vistas, a.temporada)
            table.insert(saida, {
                id = a.temporada,
                label = string.format(i18n.tr("Temporada %s"), a.temporada),
            })
        end
    end
    table.sort(saida, function(a: any, b: any): boolean
        return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
    end)
    return json.array(saida)
end

return Popcorn
