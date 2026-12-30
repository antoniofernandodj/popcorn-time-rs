--!strict
-- O que a pessoa acertou nas legendas de cada vídeo: os arquivos que ela trouxe,
-- a que ficou ligada e o atraso. As funções recebem e devolvem a lista; só `ler`
-- e `gravar` tocam o disco.

export type Arquivo = {
    caminho: string,
    titulo: string,
    idioma: string,
}

export type Guardada = {
    -- A mesma do histórico.
    key: string,
    arquivos: { Arquivo },
    -- `arquivo:<caminho>`, `faixa:<n>` (das que vêm no vídeo) ou `nenhuma`.
    ligada: string,
    atraso: number,
    -- A da ficha quando isto foi gravado: se a de lá mudou, é ela que vale.
    pedida: string,
}

local LIMITE = 200

local Guardadas = {}

function Guardadas.nova(key: string, pedida: string): Guardada
    return {
        key = key,
        arquivos = {},
        ligada = "",
        atraso = 0,
        pedida = pedida,
    }
end

function Guardadas.ler(): { Guardada }
    local salvo = storage.get("legendas")
    local saida: { Guardada } = {}
    if type(salvo) ~= "table" then
        return saida
    end
    for _, g in salvo do
        if type(g) == "table" and type(g.key) == "string" then
            local arquivos: { Arquivo } = {}
            for _, a in if type(g.arquivos) == "table" then g.arquivos else {} do
                if type(a) == "table" and type(a.caminho) == "string" then
                    table.insert(arquivos, {
                        caminho = a.caminho,
                        titulo = tostring(a.titulo or ""),
                        idioma = tostring(a.idioma or ""),
                    })
                end
            end
            table.insert(saida, {
                key = g.key,
                arquivos = arquivos,
                ligada = tostring(g.ligada or ""),
                atraso = tonumber(g.atraso) or 0,
                pedida = tostring(g.pedida or ""),
            })
        end
    end
    return saida
end

function Guardadas.gravar(lista: { Guardada }): ()
    storage.set("legendas", json.array(lista))
end

function Guardadas.achar(lista: { Guardada }, key: string): Guardada?
    for _, g in lista do
        if g.key == key then
            return g
        end
    end
    return nil
end

--- A lista com esta no topo, e as que saíram por passar do limite.
function Guardadas.registrar(
    lista: { Guardada },
    nova: Guardada
): ({ Guardada }, { Guardada })
    local ficam, saem = { nova }, {}
    for _, g in lista do
        if g.key ~= nova.key then
            table.insert(if #ficam < LIMITE then ficam else saem, g)
        end
    end
    return ficam, saem
end

return Guardadas
