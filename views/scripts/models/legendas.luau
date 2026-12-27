--!strict
-- OpenSubtitles.com (API REST v1). Módulo puro: a chamada é de
-- `handlers/ficha`.

local Ficha = require("ficha")
local Item = require("item")

local BASE = "https://api.opensubtitles.com/api/v1"
local CODIGOS: { [string]: string } = {
    pt = "pt-br,pt-pt",
    en = "en",
    es = "es",
    fr = "fr",
    de = "de",
    it = "it",
    ja = "ja",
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

--- Pelo IMDb quando há; o título sozinho confunde refilmagens.
function Legendas.url_busca(
    imdb: string,
    titulo: string,
    idioma: string
): string
    local alvo = if imdb ~= ""
        then `imdb_id={string.match(imdb, "%d+") or ""}`
        else `query={Item.codificar(string.lower(titulo))}`
    local linguas = CODIGOS[idioma] or "pt-br,pt-pt,en"
    return `{BASE}/subtitles?{alvo}&languages={Item.codificar(linguas)}`
        .. "&order_by=download_count"
end

function Legendas.ler_busca(corpo: string): { Ficha.Faixa }
    local ok, dados = pcall(json.decode, corpo)
    local saida: { Ficha.Faixa } = {}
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
                idioma = "",
            })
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
