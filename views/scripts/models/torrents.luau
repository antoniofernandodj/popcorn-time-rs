--!strict

export type Item = {
    id: string,
    name: string,
    source: string,
    state: string,
    progress: number,
    speed: string,
    peers: number,
}

local Torrents = {}

function Torrents.listar(): { Item }
    local raw = storage.get("torrents")
    local saved: { Item } = if raw ~= nil then raw else {}
    return json.array(saved)
end

function Torrents.salvar(items: { Item }): ()
    storage.set("torrents", items)
end

function Torrents.adicionar(name: string, source: string): { Item }
    local items = Torrents.listar()
    table.insert(items, {
        id = tostring(os.time()),
        name = if name == "" then "torrent recém-adicionado" else name,
        source = source,
        state = "iniciando",
        progress = 0,
        speed = "—",
        peers = 0,
    })
    Torrents.salvar(items)
    return items
end

function Torrents.remover(id: string): { Item }
    local items = Torrents.listar()
    local saida = {}
    for _, item in items do
        if item.id ~= id then
            table.insert(saida, item)
        end
    end
    Torrents.salvar(saida)
    return saida
end

return Torrents
