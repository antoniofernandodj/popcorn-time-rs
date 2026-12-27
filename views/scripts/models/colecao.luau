--!strict
-- A coleção de torrents: magnets e arquivos guardados para baixar depois.

export type Guardado = { id: string, nome: string, fonte: string }

local Colecao = {}

function Colecao.ler(): { Guardado }
    local salvo = storage.get("colecao")
    return if type(salvo) == "table" then salvo else {}
end

function Colecao.gravar(itens: { Guardado }): ()
    storage.set("colecao", json.array(itens))
end

--- O nome de um magnet (`dn=`) ou de um arquivo.
function Colecao.nome(fonte: string): string
    local dn = string.match(fonte, "[?&]dn=([^&]+)")
    if dn then
        local nome = string.gsub(dn, "+", " ")
        return (
            string.gsub(nome, "%%(%x%x)", function(h: string): string
                return string.char(tonumber(h, 16) :: number)
            end)
        )
    end
    local arquivo = string.match(fonte, "([^/\\]+)%.torrent$")
    return arquivo or string.match(fonte, "btih:(%w+)") or fonte
end

function Colecao.valida(fonte: string): boolean
    return string.match(fonte, "^magnet:%?") ~= nil
        or string.match(fonte, "^https?://.+") ~= nil
        or string.match(fonte, "%.torrent$") ~= nil
end

--- Com `fonte` no topo; a repetida só sobe.
function Colecao.guardar(
    itens: { Guardado },
    fonte: string,
    nome: string?
): { Guardado }
    local saida: { Guardado } =
        { { id = fonte, nome = nome or Colecao.nome(fonte), fonte = fonte } }
    for _, g in itens do
        if g.fonte ~= fonte then
            table.insert(saida, g)
        end
    end
    return saida
end

function Colecao.remover(itens: { Guardado }, id: string): { Guardado }
    local saida: { Guardado } = {}
    for _, g in itens do
        if g.id ~= id then
            table.insert(saida, g)
        end
    end
    return saida
end

return Colecao
