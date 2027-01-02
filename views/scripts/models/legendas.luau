--!strict
-- OpenSubtitles.org (a busca REST, a mesma base do Popcorn Time). Não pede
-- chave nem conta. Módulo puro: a chamada é de `handlers/legendas`.

local Item = require("item")

local BASE = "https://rest.opensubtitles.org/search"
-- O servidor aceita um idioma por pedido.
local CODIGOS: { [string]: { string } } = {
    [""] = { "eng", "pob", "por" },
    pt = { "pob", "por" },
    en = { "eng" },
    es = { "spa" },
    fr = { "fre" },
    de = { "ger" },
    it = { "ita" },
    ja = { "jpn" },
}
-- O ISO 639 deles chama o português do Brasil de `pb`.
local PORTUGUES: { [string]: string } = { pob = "pt-BR", por = "pt-PT" }
local LIMITE = 15

--- O que se sabe do vídeo. Num episódio, `imdb` é o da série.
export type Procura = {
    imdb: string,
    titulo: string,
    temporada: string?,
    numero: string?,
}

export type Achada = {
    label: string,
    -- `os:<arquivo>`.
    value: string,
    idioma: string,
    -- Feita para esta versão do vídeo: o hash bate.
    exata: boolean,
    -- De onde se baixa.
    link: string,
    baixada: number,
}

local Legendas = { cabecalhos = { ["User-Agent"] = "PopcornTimeRs v0.1.0" } }

-- Um endereço por idioma. O servidor redireciona se os campos não vierem em
-- ordem alfabética.
local function urls(campos: { [string]: string }, idioma: string): { string }
    local saida: { string } = {}
    for _, codigo in CODIGOS[idioma] or CODIGOS[""] do
        local partes = { `sublanguageid-{codigo}` }
        for nome, valor in campos do
            table.insert(partes, `{nome}-{Item.codificar(valor)}`)
        end
        table.sort(partes)
        table.insert(saida, `{BASE}/{table.concat(partes, "/")}`)
    end
    return saida
end

--- Pelo IMDb quando há; o título sozinho confunde refilmagens.
function Legendas.urls_busca(p: Procura, idioma: string): { string }
    local campos: { [string]: string } = {}
    local imdb = tonumber(string.match(p.imdb, "%d+")) or 0
    if imdb > 0 then
        campos.imdbid = string.format("%07d", imdb)
    else
        -- Uma barra, mesmo codificada, corta o título.
        campos.query = string.lower((string.gsub(p.titulo, "/", " ")))
    end
    local temporada, numero = p.temporada or "", p.numero or ""
    if temporada ~= "" and numero ~= "" then
        campos.season = temporada
        campos.episode = numero
    end
    return urls(campos, idioma)
end

--- Só as feitas para o arquivo com este hash.
function Legendas.urls_hash(hash: string, idioma: string): { string }
    return urls({ moviehash = hash }, idioma)
end

--- Só `.srt` e num arquivo só: a de dois CDs cobre metade do vídeo.
function Legendas.ler_busca(corpo: string): { Achada }
    local ok, dados = pcall(json.decode, corpo)
    local saida: { Achada } = {}
    if not ok or type(dados) ~= "table" then
        return saida
    end
    for _, d in dados do
        local a = if type(d) == "table" then d else {}
        local id = string.match(tostring(a.IDSubtitleFile), "^%d+$")
        local link = tostring(a.SubDownloadLink)
        if
            id
            and a.SubFormat == "srt"
            and tostring(a.SubSumCD) == "1"
            and string.match(link, "^https://dl%.opensubtitles%.org/")
        then
            local idioma = PORTUGUES[tostring(a.SubLanguageID)]
                or tostring(a.ISO639 or "")
            local versao = tostring(a.MovieReleaseName or "")
            if string.match(versao, "^%s*$") then
                versao = tostring(a.SubFileName or "")
            end
            versao = string.match(versao, "^%s*(.-)%s*$") or ""
            table.insert(saida, {
                label = `{idioma} · {string.sub(versao, 1, 48)}`,
                value = `os:{id}`,
                idioma = idioma,
                exata = a.MatchedBy == "moviehash",
                -- Com o `.gz`, viria comprimida.
                link = (string.gsub(link, "%.gz$", "")),
                baixada = tonumber(a.SubDownloadsCnt) or 0,
            })
        end
    end
    return saida
end

--- As dos vários idiomas numa lista só, as mais baixadas na frente.
function Legendas.ordenar(achadas: { Achada }): { Achada }
    table.sort(achadas, function(a: Achada, b: Achada): boolean
        if a.baixada == b.baixada then
            return a.value < b.value
        end
        return a.baixada > b.baixada
    end)
    return table.move(achadas, 1, math.min(#achadas, LIMITE), 1, {})
end

--- As exatas na frente, e nenhuma repetida.
function Legendas.juntar(exatas: { Achada }, outras: { Achada }): { Achada }
    local saida: { Achada } = {}
    local vistas: { [string]: boolean } = {}
    for _, lista in { exatas, outras } do
        for _, achada in lista do
            if not vistas[achada.value] then
                vistas[achada.value] = true
                table.insert(saida, achada)
            end
        end
    end
    return saida
end

--- O servidor responde 200 também quando recusa, com o motivo no lugar da
--- legenda.
function Legendas.valida(texto: string?): boolean
    return texto ~= nil and string.find(texto, "-->", 1, true) ~= nil
end

return Legendas
