--!strict
-- Favoritos e assistidos: os títulos inteiros, para a grade abrir sem rede.
-- As funções recebem e devolvem a lista; só `ler` e `gravar` tocam o disco.

local Item = require("item")

local Listas = {}

function Listas.ler(nome: string): { Item.Item }
    local salvo = storage.get(nome)
    local saida: { Item.Item } = {}
    if type(salvo) == "table" then
        for _, campos in salvo do
            if type(campos) == "table" and type(campos.uid) == "string" then
                local item = Item.novo(campos)
                table.insert(saida, item)
            end
        end
    end
    return saida
end

function Listas.gravar(nome: string, itens: { Item.Item }): ()
    storage.set(nome, json.array(itens))
end

function Listas.tem(itens: { Item.Item }, uid: string): boolean
    for _, item in itens do
        if item.uid == uid then
            return true
        end
    end
    return false
end

--- Com o item no topo, ou sem ele.
function Listas.marcar(
    itens: { Item.Item },
    item: Item.Item,
    dentro: boolean
): { Item.Item }
    local saida: { Item.Item } = {}
    if dentro then
        table.insert(saida, item)
    end
    for _, outro in itens do
        if outro.uid ~= item.uid then
            table.insert(saida, outro)
        end
    end
    return saida
end

--- Os que casam com o tipo (vazio é qualquer) e com todas as palavras da busca.
function Listas.filtrar(
    itens: { Item.Item },
    tipo: string,
    busca: string
): { Item.Item }
    local saida: { Item.Item } = {}
    for _, item in itens do
        local casa = tipo == "" or item.tipo == tipo
        local alvo = string.lower(`{item.title} {item.original} {item.year}`)
        for palavra in string.gmatch(string.lower(busca), "%S+") do
            casa = casa and string.find(alvo, palavra, 1, true) ~= nil
        end
        if casa then
            table.insert(saida, item)
        end
    end
    return saida
end

--- Uma cópia na ordem pedida; `adicionados` é a ordem em que estão.
function Listas.ordenar(itens: { Item.Item }, ordem: string): { Item.Item }
    local saida = table.clone(itens)
    if ordem == "nome" then
        table.sort(saida, function(a: Item.Item, b: Item.Item): boolean
            return string.lower(a.title) < string.lower(b.title)
        end)
    elseif ordem == "ano" then
        table.sort(saida, function(a: Item.Item, b: Item.Item): boolean
            return a.year > b.year
        end)
    elseif ordem == "nota" then
        table.sort(saida, function(a: Item.Item, b: Item.Item): boolean
            return a.rating > b.rating
        end)
    end
    return saida
end

return Listas
