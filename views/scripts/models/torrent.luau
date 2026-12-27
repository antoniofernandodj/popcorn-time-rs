--!strict
-- Qual vídeo de um torrent é o que se quer ver.

export type Video = { index: number, name: string, bytes: number }

export type Procura = {
    -- O nome que a fonte deu ao arquivo, ou vazio.
    arquivo: string,
    -- Vazios num filme.
    temporada: string,
    numero: string,
}

local Torrent = {}

local function base(nome: string): string
    return string.lower(string.match(nome, "([^/\\]+)$") or nome)
end

type Faixa = { temporada: number, de: number, ate: number }

local VARIOS = "s(%d+)[%s%._%-]*(e%d[e%d%-]*)"

--- Os episódios que o nome diz ter: `S01E02`, `S01E02E03`, `S01E02-E04` ou
--- `1x02`, com qualquer quantidade de zeros à esquerda.
local function episodios(nome: string): { Faixa }
    local achados: { Faixa } = {}
    for t, lista in string.gmatch(base(nome), VARIOS) do
        local de, ate = math.huge, -1
        for n in string.gmatch(lista or "", "e(%d+)") do
            local numero = tonumber(n) or 0
            de, ate = math.min(de, numero), math.max(ate, numero)
        end
        table.insert(
            achados,
            { temporada = tonumber(t) or 0, de = de, ate = ate }
        )
    end
    for t, n in string.gmatch(base(nome), "%f[%d](%d+)x(%d+)") do
        local temporada, numero = tonumber(t) or 0, tonumber(n) or 0
        -- `1920x1080` é a resolução.
        if temporada < 100 then
            table.insert(
                achados,
                { temporada = temporada, de = numero, ate = numero }
            )
        end
    end
    return achados
end

local function eh_o_episodio(
    nome: string,
    temporada: string,
    numero: string
): boolean
    local t, n = tonumber(temporada), tonumber(numero)
    if not t or not n then
        return false
    end
    for _, f in episodios(nome) do
        if f.temporada == t and f.de <= n and n <= f.ate then
            return true
        end
    end
    return false
end

--- O índice do vídeo, ou nil se nenhum serve. Num pacote com a temporada
--- inteira, o do episódio; num filme, o maior entre os que sobram (amostras
--- são menores). Num episódio, vídeo que não é ele não serve: o maior pode ser
--- de outro episódio, ou até de outra série. A exceção é o vídeo único cujo
--- nome não diz episódio nenhum (`Serie - 05.mkv`): não há com o que confundir.
function Torrent.escolher(videos: { Video }, procura: Procura): number?
    local alvo = base(procura.arquivo)
    local episodio = procura.temporada ~= "" and procura.numero ~= ""
    local unico = #videos == 1 and #episodios(videos[1].name) == 0
    local melhor: Video? = nil
    local melhor_nota = -1
    for _, v in videos do
        local nota = if alvo ~= "" and base(v.name) == alvo
            then 2
            elseif
                eh_o_episodio(v.name, procura.temporada, procura.numero)
            then 1
            else 0
        if episodio and nota == 0 and not unico then
            continue
        end
        if
            nota > melhor_nota
            or (nota == melhor_nota and melhor and v.bytes > melhor.bytes)
        then
            melhor, melhor_nota = v, nota
        end
    end
    return if melhor then melhor.index else nil
end

return Torrent
