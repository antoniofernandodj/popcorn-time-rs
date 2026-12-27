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

--- `S01E02` ou `1x02` no nome, com qualquer quantidade de zeros à esquerda.
local function eh_o_episodio(nome: string, temporada: string, numero: string): boolean
    local t, n = tonumber(temporada), tonumber(numero)
    if not t or not n then
        return false
    end
    for _, padrao in { "s(%d+)[%s%._%-]*e(%d+)", "%f[%d](%d+)x(%d+)" } do
        for a, b in string.gmatch(base(nome), padrao) do
            if tonumber(a) == t and tonumber(b) == n then
                return true
            end
        end
    end
    return false
end

--- O índice do vídeo, ou nil se não há nenhum. Num pacote com a temporada
--- inteira, o do episódio; entre os que sobram, o maior: amostras são menores.
function Torrent.escolher(videos: { Video }, procura: Procura): number?
    local alvo = base(procura.arquivo)
    local melhor: Video? = nil
    local melhor_nota = -1
    for _, v in videos do
        local nota = if alvo ~= "" and base(v.name) == alvo then 2
            elseif eh_o_episodio(v.name, procura.temporada, procura.numero) then 1
            else 0
        if nota > melhor_nota or (nota == melhor_nota and melhor and v.bytes > melhor.bytes) then
            melhor, melhor_nota = v, nota
        end
    end
    return if melhor then melhor.index else nil
end

return Torrent
