--!strict
-- O título como a grade o mostra, venha das API Servers ou do Internet Archive.

export type Item = {
    -- `api:<aba>:<id>` ou `ia:<id>`; os locais usam a chave do histórico.
    uid: string,
    id: string,
    fonte: string,
    -- `filmes`, `series` ou `anime`; a ficha usa para escolher o endpoint.
    categoria: string,
    -- `movie` ou `series`.
    tipo: string,
    title: string,
    original: string,
    year: string,
    -- De 0 a 10; zero é sem nota.
    rating: number,
    capa_url: string,
    -- O caminho local da capa, quando ela chega.
    poster: string,
    -- O que o servidor diz; o app soma o que ele mesmo guarda.
    favorito: boolean,
    assistido: boolean,
    -- Quantas, numa série; zero é "não sei".
    temporadas: number,
}

local Item = {}

function Item.novo(campos: { [string]: any }): Item
    return {
        uid = campos.uid,
        id = campos.id or "",
        fonte = campos.fonte or "",
        categoria = campos.categoria or "",
        tipo = campos.tipo or "movie",
        title = campos.title or "",
        original = campos.original or "",
        year = campos.year or "",
        rating = campos.rating or 0,
        capa_url = campos.capa_url or "",
        poster = campos.poster or "",
        favorito = campos.favorito == true,
        assistido = campos.assistido == true,
        temporadas = tonumber(campos.temporadas) or 0,
    }
end

--- De 1 a 10 meias estrelas (`8.1` → 8, quatro estrelas); zero é sem nota.
function Item.meias(nota: number): number
    return if nota <= 0 then 0 else math.clamp(math.floor(nota + 0.5), 1, 10)
end

local ESTREITAS, LARGAS = "[ ijltfrI%.,:;'!|%-%(%)]", "[mwMWOQGDHNUCA@%%]"

--- Corta com reticências o que não cabe em `largura` pixels, na fonte da grade.
--- O motor quebraria a linha, e as capas perderiam o alinhamento.
function Item.cortar(texto: string, largura: number): string
    local soma, saida = 0, ""
    for _, codigo in utf8.codes(if utf8.len(texto) then texto else "?") do
        local letra = utf8.char(codigo)
        local peso = 7.8
        if codigo > 0x2E80 then
            peso = 13.5
        elseif string.match(letra, ESTREITAS) then
            peso = 4.4
        elseif string.match(letra, LARGAS) then
            peso = 10.4
        end
        if soma + peso > largura - 8 then
            return (string.gsub(saida, "%s+$", "")) .. "…"
        end
        soma += peso
        saida ..= letra
    end
    return saida
end

--- O título conforme a preferência: `traduzido`, `original` ou `ambos`.
function Item.titulo(
    item: { title: string, original: string },
    modo: string
): string
    if
        item.original == ""
        or item.original == item.title
        or modo == "traduzido"
    then
        return item.title
    end
    return if modo == "original"
        then item.original
        else `{item.title} ({item.original})`
end

--- Junta os trechos não vazios.
function Item.juntar(partes: { string }, separador: string?): string
    local saida: { string } = {}
    for _, parte in partes do
        if parte ~= "" then
            table.insert(saida, parte)
        end
    end
    return table.concat(saida, separador or "  •  ")
end

--- Codifica para uma URL.
function Item.codificar(texto: string): string
    return (
        string.gsub(texto, "[^%w%-%._~]", function(c: string): string
            return string.format("%%%02X", string.byte(c))
        end)
    )
end

--- O id vira nome de arquivo no cache: nada de barra nem de ponto inicial.
function Item.id_valido(id: string): boolean
    return string.match(id, "^[%w][%w%._%-]*$") ~= nil
end

function Item.tamanho(bytes: number): string
    if bytes <= 0 then
        return ""
    elseif bytes >= 1024 ^ 3 then
        return string.format("%.1f GB", bytes / 1024 ^ 3)
    elseif bytes < 1024 ^ 2 then
        return string.format("%.0f KB", math.max(1, bytes / 1024))
    end
    return string.format("%.0f MB", bytes / 1024 ^ 2)
end

return Item
