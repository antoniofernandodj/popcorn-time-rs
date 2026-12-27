--!strict
-- Os vídeos locais, com o progresso que o histórico guarda de cada um.

local Historico = require("historico")

export type Item = {
    id: string,
    title: string,
    path: string,
    size: string,
    watched: boolean,
    status: string,
}

local Biblioteca = {}

function Biblioteca.montar(
    arquivos: { any },
    historico: { Historico.Entrada }
): { Item }
    local saida: { Item } = {}
    for _, arquivo in arquivos do
        local entrada = Historico.achar(historico, arquivo.path)
        local pct = Historico.porcento(entrada)
        local assistido = Historico.assistido(entrada)
        table.insert(saida, {
            id = arquivo.id,
            title = arquivo.title,
            path = arquivo.path,
            size = arquivo.size,
            watched = assistido,
            status = if assistido
                then "assistido"
                elseif pct > 0 then `{pct}% assistido`
                else "não assistido",
        })
    end
    return json.array(saida)
end

function Biblioteca.listar(
    pastas: { string },
    historico: { Historico.Entrada }
): { Item }
    return Biblioteca.montar(json.decode(biblioteca.scan(pastas)), historico)
end

return Biblioteca
