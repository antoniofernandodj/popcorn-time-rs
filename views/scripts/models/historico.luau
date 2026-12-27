--!strict
-- O que já foi assistido e onde parou. As funções recebem e devolvem a lista;
-- só `ler` e `gravar` tocam o disco.

local Item = require("item")

export type Entrada = {
    -- Identidade da mídia: o caminho, a URL, `jf:<id>` ou
    -- `torrent:<hash>:<arquivo>`.
    key: string,
    title: string,
    -- De onde tocar: caminho, URL ou `jellyfin:<caminho>`.
    fonte: string,
    legenda: string,
    -- O título a que pertence; ausente nos torrents e arquivos locais.
    item: Item.Item?,
    position: number,
    duration: number,
}

local LIMITE = 100
-- Parar nos créditos conta como assistido.
local FIM = 0.95
local MINIMO = 10

local Historico = {}

function Historico.ler(): { Entrada }
    local salvo = storage.get("historico")
    local saida: { Entrada } = {}
    if type(salvo) ~= "table" then
        return saida
    end
    for _, e in salvo do
        if type(e) == "table" and type(e.key) == "string" then
            local item = if type(e.item) == "table"
                    and type(e.item.uid) == "string"
                then Item.novo(e.item)
                else nil
            -- Gravado antes de haver mais de uma fonte: só o id do Archive.
            local antigo = e.catalog_id
            if not item and type(antigo) == "string" and antigo ~= "" then
                item = Item.novo({
                    uid = `ia:{antigo}`,
                    id = antigo,
                    fonte = "ia",
                    title = e.title,
                    capa_url = "https://archive.org/services/img/"
                        .. Item.codificar(antigo),
                })
            end
            table.insert(saida, {
                key = e.key,
                title = tostring(e.title),
                fonte = if type(e.fonte) == "string" then e.fonte else e.key,
                legenda = if type(e.legenda) == "string" then e.legenda else "",
                item = item,
                position = tonumber(e.position) or 0,
                duration = tonumber(e.duration) or 0,
            })
        end
    end
    return saida
end

function Historico.gravar(lista: { Entrada }): ()
    storage.set("historico", json.array(lista))
end

function Historico.achar(lista: { Entrada }, key: string): Entrada?
    for _, entrada in lista do
        if entrada.key == key then
            return entrada
        end
    end
    return nil
end

--- A lista com a entrada no topo, sem a versão antiga dela.
function Historico.registrar(lista: { Entrada }, nova: Entrada): { Entrada }
    local saida = { nova }
    for _, entrada in lista do
        if entrada.key ~= nova.key and #saida < LIMITE then
            table.insert(saida, entrada)
        end
    end
    return saida
end

function Historico.remover(lista: { Entrada }, key: string): { Entrada }
    local saida: { Entrada } = {}
    for _, entrada in lista do
        if entrada.key ~= key then
            table.insert(saida, entrada)
        end
    end
    return saida
end

function Historico.porcento(entrada: Entrada?): number
    if not entrada or entrada.duration <= 0 then
        return 0
    end
    return math.clamp(
        math.floor(entrada.position / entrada.duration * 100),
        0,
        100
    )
end

function Historico.assistido(entrada: Entrada?): boolean
    return entrada ~= nil
        and entrada.duration > 0
        and entrada.position / entrada.duration >= FIM
end

--- De onde retomar: do começo se mal começou ou se já terminou.
function Historico.inicio(entrada: Entrada?): number
    if
        not entrada
        or Historico.assistido(entrada)
        or entrada.position < MINIMO
    then
        return 0
    end
    return entrada.position
end

function Historico.em_andamento(lista: { Entrada }): { Entrada }
    local saida: { Entrada } = {}
    for _, entrada in lista do
        if Historico.inicio(entrada) > 0 then
            table.insert(saida, entrada)
        end
    end
    return saida
end

--- `3725` → `1:02:05`.
function Historico.tempo(segundos: number): string
    local s = math.max(0, math.floor(segundos))
    local h, m = s // 3600, s % 3600 // 60
    if h > 0 then
        return string.format("%d:%02d:%02d", h, m, s % 60)
    end
    return string.format("%d:%02d", m, s % 60)
end

return Historico
