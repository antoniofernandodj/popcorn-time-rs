--!strict
-- OpenSubtitles.com (API REST v1). Módulo puro: a chamada é de
-- `handlers/legendas`.

local Item = require("item")

local BASE = "https://api.opensubtitles.com/api/v1"
local CODIGOS: { [string]: string } = {
    [""] = "en,pt-br,pt-pt",
    pt = "pt-br,pt-pt",
    en = "en",
    es = "es",
    fr = "fr",
    de = "de",
    it = "it",
    ja = "ja",
}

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
}

local Legendas =
    { url_login = `{BASE}/login`, url_download = `{BASE}/download` }

function Legendas.cabecalhos(
    chave: string,
    token: string?
): { [string]: string }
    local saida = {
        ["Api-Key"] = chave,
        ["User-Agent"] = "PopcornTimeRs v0.1.0",
        ["Content-Type"] = "application/json",
        ["Accept"] = "application/json",
    }
    if token and token ~= "" then
        saida["Authorization"] = `Bearer {token}`
    end
    return saida
end

-- O servidor redireciona se os parâmetros não vierem em ordem alfabética.
local function url(campos: { [string]: string }, idioma: string): string
    campos.languages = CODIGOS[idioma] or CODIGOS[""]
    campos.order_by = "download_count"
    local partes: { string } = {}
    for nome, valor in campos do
        table.insert(partes, `{nome}={Item.codificar(valor)}`)
    end
    table.sort(partes)
    return `{BASE}/subtitles?{table.concat(partes, "&")}`
end

--- Pelo IMDb quando há; o título sozinho confunde refilmagens.
function Legendas.url_busca(p: Procura, idioma: string): string
    -- `tt0032599` → `32599`.
    local imdb = string.match(p.imdb, "[1-9]%d*") or ""
    local temporada, numero = p.temporada or "", p.numero or ""
    local episodio = temporada ~= "" and numero ~= ""
    if imdb ~= "" and episodio then
        return url({
            parent_imdb_id = imdb,
            season_number = temporada,
            episode_number = numero,
        }, idioma)
    elseif imdb ~= "" then
        return url({ imdb_id = imdb }, idioma)
    end
    local campos: { [string]: string } = { query = string.lower(p.titulo) }
    if episodio then
        campos.season_number = temporada
        campos.episode_number = numero
    end
    return url(campos, idioma)
end

--- Só as feitas para o arquivo com este hash.
function Legendas.url_hash(hash: string, idioma: string): string
    return url({ moviehash = hash }, idioma)
end

function Legendas.ler_busca(corpo: string): { Achada }
    local ok, dados = pcall(json.decode, corpo)
    local saida: { Achada } = {}
    if not ok or type(dados) ~= "table" or type(dados.data) ~= "table" then
        return saida
    end
    for _, d in dados.data do
        local a = if type(d) == "table"
                and type(d.attributes) == "table"
            then d.attributes
            else {}
        local arquivo = if type(a.files) == "table" then a.files[1] else nil
        if arquivo and tonumber(arquivo.file_id) and #saida < 15 then
            local nome = string.sub(
                tostring(a.release or arquivo.file_name or ""),
                1,
                48
            )
            table.insert(saida, {
                label = `{a.language or "?"} · {nome}`,
                value = string.format(
                    "os:%d",
                    tonumber(arquivo.file_id) :: number
                ),
                idioma = tostring(a.language or ""),
                exata = a.moviehash_match == true,
            })
        end
    end
    return saida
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

--- O campo de texto de uma resposta (`token`, `link`, `message`), ou vazio.
function Legendas.campo(corpo: string, nome: string): string
    local ok, dados = pcall(json.decode, corpo)
    local valor = if ok and type(dados) == "table" then dados[nome] else nil
    return if type(valor) == "string" then valor else ""
end

return Legendas
