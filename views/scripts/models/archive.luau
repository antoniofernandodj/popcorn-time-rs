--!strict
-- O Internet Archive como fonte: filmes, desenhos e TV clássica marcados como
-- domínio público. Módulo puro: monta URLs e interpreta respostas.

local Ficha = require("ficha")
local Item = require("item")

local BASE = "https://archive.org"
local POR_PAGINA = 60

local COLECOES: { [string]: string } = {
    filmes = "feature_films",
    series = "classic_tv",
    anime = "animationandcartoons",
}

local GENEROS: { [string]: string } = {
    comedia = "comedy",
    drama = "drama",
    faroeste = "western",
    ficcao = '"sci-fi" OR "science fiction"',
    noir = '"film noir" OR noir',
    terror = "horror",
}

local ORDENS: { [string]: string } = {
    populares = "downloads desc",
    recentes = "publicdate desc",
    ano = "year desc",
    nome = "titleSorter asc",
    nota = "avg_rating desc",
}

local Archive = { por_pagina = POR_PAGINA }

function Archive.generos(): { any }
    return json.array({
        { label = i18n.tr("Todos"), value = "" },
        { label = i18n.tr("Comédia"), value = "comedia" },
        { label = i18n.tr("Drama"), value = "drama" },
        { label = i18n.tr("Faroeste"), value = "faroeste" },
        { label = i18n.tr("Ficção científica"), value = "ficcao" },
        { label = i18n.tr("Noir"), value = "noir" },
        { label = i18n.tr("Terror"), value = "terror" },
    } :: { any })
end

-- As palavras da busca, sem a sintaxe do Lucene: um `:` ou `(` digitado viraria
-- operador, e `OR` solto derrubaria a consulta.
local function palavras(texto: string): { string }
    local limpo = string.gsub(
        string.lower(texto),
        '[%+%-&|!%(%){}%[%]%^"~%*%?:\\/<>=]',
        " "
    )
    local saida: { string } = {}
    for palavra in string.gmatch(limpo, "%S+") do
        table.insert(saida, palavra)
    end
    return saida
end

--- A consulta Lucene dos filtros da tela.
function Archive.consulta(busca: string, aba: string, genero: string): string
    local partes = {
        "mediatype:movies",
        `collection:({COLECOES[aba] or COLECOES.filmes})`,
        "licenseurl:(*publicdomain*)",
    }
    local assunto = GENEROS[genero]
    if assunto then
        table.insert(partes, `subject:({assunto})`)
    end
    for _, palavra in palavras(busca) do
        if string.match(palavra, "^%d%d%d%d$") then
            table.insert(partes, `(title:({palavra}) OR year:{palavra})`)
        else
            table.insert(partes, `(title:({palavra}) OR creator:({palavra}))`)
        end
    end
    return table.concat(partes, " AND ")
end

function Archive.url_busca(
    busca: string,
    aba: string,
    genero: string,
    ordem: string,
    pagina: number
): string
    local campos = ""
    for _, campo in { "identifier", "title", "year", "avg_rating" } do
        campos ..= `&fl%5B%5D={campo}`
    end
    local q = Item.codificar(Archive.consulta(busca, aba, genero))
    local por = Item.codificar(ORDENS[ordem] or ORDENS.populares)
    return `{BASE}/advancedsearch.php?output=json&rows={POR_PAGINA}`
        .. `&page={pagina}&sort%5B%5D={por}{campos}&q={q}`
end

--- Todo item do Archive tem um `.torrent` publicado pelo próprio Archive.
function Archive.url_torrents(busca: string, aba: string): string
    local campos = ""
    local pedidos = { "identifier", "title", "year", "item_size", "downloads" }
    for _, campo in pedidos do
        campos ..= `&fl%5B%5D={campo}`
    end
    local q = Item.codificar(Archive.consulta(busca, aba, ""))
    return `{BASE}/advancedsearch.php?output=json&rows=50&page=1`
        .. `&sort%5B%5D=downloads%20desc{campos}&q={q}`
end

function Archive.url_detalhe(id: string): string
    return `{BASE}/metadata/{Item.codificar(id)}`
end

function Archive.url_capa(id: string): string
    return `{BASE}/services/img/{Item.codificar(id)}`
end

-- Um campo do Archive ora é texto, ora é lista de textos.
local function texto(valor: any): string
    if type(valor) == "table" then
        return texto(valor[1])
    end
    return if valor == nil then "" else tostring(valor)
end

local function ano(valor: any): string
    return string.match(texto(valor), "%d%d%d%d") or ""
end

-- O Archive avalia de 0 a 5.
local function nota(valor: any): number
    return (tonumber(texto(valor)) or 0) * 2
end

--- `{ itens, total }`, ou nil se a resposta não é a esperada.
function Archive.ler_busca(corpo: string, aba: string): ({ Item.Item }?, number)
    local ok, dados = pcall(json.decode, corpo)
    local resposta = if ok and type(dados) == "table"
        then dados.response
        else nil
    if type(resposta) ~= "table" or type(resposta.docs) ~= "table" then
        return nil, 0
    end
    local itens: { Item.Item } = {}
    for _, doc in resposta.docs do
        local id = texto(doc.identifier)
        if Item.id_valido(id) then
            local item = Item.novo({
                uid = `ia:{id}`,
                id = id,
                fonte = "ia",
                tipo = if aba == "series" then "series" else "movie",
                title = if texto(doc.title) ~= "" then texto(doc.title) else id,
                year = ano(doc.year),
                rating = nota(doc.avg_rating),
                capa_url = Archive.url_capa(id),
            })
            table.insert(itens, item)
        end
    end
    return itens, tonumber(resposta.numFound) or #itens
end

export type Achado = { id: string, title: string, info: string }

--- O item de um `.torrent` publicado pelo Archive, ou nil se a fonte é outra.
function Archive.id_do_torrent(fonte: string): string?
    local id, nome = string.match(
        fonte,
        "^https?://archive%.org/download/([^/]+)/(.+)_archive%.torrent$"
    )
    return if id and id == nome and Item.id_valido(id) then id else nil
end

--- Os torrents da busca, ou nil se a resposta não é a esperada.
function Archive.ler_torrents(corpo: string): { Achado }?
    local ok, dados = pcall(json.decode, corpo)
    local resposta = if ok and type(dados) == "table"
        then dados.response
        else nil
    if type(resposta) ~= "table" or type(resposta.docs) ~= "table" then
        return nil
    end
    local saida: { Achado } = {}
    for _, doc in resposta.docs do
        local id = texto(doc.identifier)
        if Item.id_valido(id) then
            table.insert(saida, {
                id = `{BASE}/download/{id}/{id}_archive.torrent`,
                title = if texto(doc.title) ~= "" then texto(doc.title) else id,
                info = Item.juntar({
                    ano(doc.year),
                    Item.tamanho(tonumber(texto(doc.item_size)) or 0),
                    string.format(
                        i18n.tr("%s downloads"),
                        i18n.num(tonumber(texto(doc.downloads)) or 0, 0)
                    ),
                }),
            })
        end
    end
    return saida
end

local ENTIDADES: { [string]: string } = {
    amp = "&",
    lt = "<",
    gt = ">",
    quot = '"',
    apos = "'",
    nbsp = " ",
    ["#39"] = "'",
}

--- A descrição vem em HTML; a tela mostra texto corrido.
function Archive.sem_html(html: string): string
    local s = string.gsub(html, "<[^>]*>", " ")
    s = string.gsub(s, "&(#?%w+);", function(nome: string): string
        return ENTIDADES[nome] or " "
    end)
    s = string.gsub(s, "%s+", " ")
    return (string.gsub(string.gsub(s, "^ ", ""), " $", ""))
end

local PREFERENCIA: { [string]: number } = {
    mp4 = 5,
    m4v = 5,
    mkv = 4,
    webm = 3,
    ogv = 2,
    avi = 2,
    mpg = 1,
    mpeg = 1,
}

--- Cada vídeo do item vira um alvo, com as codificações como versões, da melhor
--- para a pior.
function Archive.alvos(
    id: string,
    titulo: string,
    arquivos: { any }
): { Ficha.Alvo }
    type Candidato =
        { nome: string, altura: number, bytes: number, nota: number }
    local grupos: { [string]: { Candidato } } = {}
    local legendas: { [string]: string } = {}
    local ordem: { string } = {}

    for _, arquivo in arquivos do
        local nome = texto(arquivo.name)
        local base, ext = string.match(nome, "^(.+)%.(%w+)$")
        if base and ext then
            local extensao = string.lower(ext)
            local chave = string.gsub(base, "_512kb$", "")
            chave = string.gsub(chave, "%.ia$", "")
            if extensao == "srt" then
                legendas[(string.gsub(chave, "%.asr$", ""))] = nome
            elseif PREFERENCIA[extensao] then
                local altura = tonumber(texto(arquivo.height)) or 0
                if not grupos[chave] then
                    grupos[chave] = {}
                    table.insert(ordem, chave)
                end
                table.insert(grupos[chave], {
                    nome = nome,
                    altura = altura,
                    bytes = tonumber(texto(arquivo.size)) or 0,
                    nota = PREFERENCIA[extensao] * 10000 + altura,
                })
            end
        end
    end
    table.sort(ordem)

    local function url(nome: string): string
        local partes = {}
        for _, parte in string.split(nome, "/") do
            local segura = Item.codificar(parte)
            table.insert(partes, segura)
        end
        local caminho = table.concat(partes, "/")
        return `{BASE}/download/{Item.codificar(id)}/{caminho}`
    end

    local saida: { Ficha.Alvo } = {}
    for i, chave in ordem do
        local candidatos = grupos[chave]
        table.sort(candidatos, function(a: Candidato, b: Candidato): boolean
            return a.nota > b.nota
        end)
        local faixas: { Ficha.Faixa } = {}
        if legendas[chave] then
            -- As legendas do Archive são do áudio original, quase sempre
            -- inglês.
            table.insert(faixas, {
                label = i18n.tr("Legenda do item"),
                value = `url:{url(legendas[chave])}`,
                idioma = "eng",
            })
        end
        local versoes: { Ficha.Versao } = {}
        for _, c in candidatos do
            local ext = string.upper(string.match(c.nome, "%.(%w+)$") or "")
            table.insert(versoes, {
                id = c.nome,
                label = Item.juntar(
                    { if c.altura > 0 then `{c.altura}p` else "", ext },
                    " "
                ),
                fonte = url(c.nome),
                download = url(c.nome),
                arquivo = (string.gsub(c.nome, "/", " - ")),
                bytes = c.bytes,
                legendas = faixas,
                audios = {},
            })
        end
        table.insert(saida, {
            id = chave,
            key = versoes[1].fonte,
            numero = tostring(i),
            temporada = "",
            data = "",
            title = if #ordem == 1
                then titulo
                else (string.gsub(chave, "_", " ")),
            overview = "",
            posicao = 0,
            duracao = 0,
            assistido = false,
            versoes = versoes,
        })
    end
    return saida
end

--- A ficha do item, ou nil se o Archive não o tem.
function Archive.ler_ficha(id: string, corpo: string): Ficha.Ficha?
    local ok, dados = pcall(json.decode, corpo)
    if not ok or type(dados) ~= "table" or type(dados.metadata) ~= "table" then
        return nil
    end
    local m = dados.metadata
    local titulo = if texto(m.title) ~= "" then texto(m.title) else id
    local arquivos: { any } = if type(dados.files) == "table"
        then dados.files
        else {}
    local alvos = Archive.alvos(id, titulo, arquivos)
    local avaliacao = if type(dados.reviews) == "table"
            and type(dados.reviews.info) == "table"
        then dados.reviews.info.avg_rating
        else nil
    return {
        uid = `ia:{id}`,
        id = id,
        fonte = "ia",
        tipo = if #alvos > 1 then "series" else "movie",
        title = titulo,
        original = "",
        year = if ano(m.year) ~= "" then ano(m.year) else ano(m.date),
        duracao = texto(m.runtime),
        generos = texto(m.creator),
        classificacao = "",
        situacao = "",
        rating = nota(avaliacao),
        overview = Archive.sem_html(texto(m.description)),
        imdb = "",
        trailer = "",
        capa_url = Archive.url_capa(id),
        -- O Archive só tem uma imagem; o `#` separa os três usos no cache.
        cartaz_url = `{Archive.url_capa(id)}#cartaz`,
        fundo_url = `{Archive.url_capa(id)}#fundo`,
        favorito = false,
        assistido = false,
        alvos = alvos,
    }
end

return Archive
