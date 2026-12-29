--!strict
-- Favoritos e assistidos: guardados neste app.

local Item = require("../models/item")
local Listas = require("../models/listas")

local listas: { [string]: { Item.Item } } = { favorito = {}, assistido = {} }
local NOMES: { [string]: string } =
    { favorito = "favoritos", assistido = "assistidos" }
-- As chaves (`api:<id>:<temporada>:<número>`) dos episódios marcados no olho.
-- Fora do histórico, que só guarda os últimos cem.
local episodios: { [string]: boolean } = {}

local M = {}

-- `campo` é `favorito` ou `assistido`.
M.ao_mudar = function(_uid: string, _campo: string, _valor: boolean): () end

function M.semear(): ()
    for campo, nome in NOMES do
        listas[campo] = Listas.ler(nome)
    end
    episodios = {}
    local salvos = storage.get("episodios")
    if type(salvos) == "table" then
        for _, key in salvos do
            if type(key) == "string" then
                episodios[key] = true
            end
        end
    end
end

--- As chaves dos episódios marcados, em ordem.
function M.episodios(): { string }
    local saida: { string } = {}
    for key in episodios do
        table.insert(saida, key)
    end
    table.sort(saida)
    return saida
end

function M.tem_episodio(key: string): boolean
    return episodios[key] == true
end

function M.definir_episodio(key: string, valor: boolean): ()
    episodios[key] = if valor then true else nil
    storage.set("episodios", json.array(M.episodios()))
end

function M.lista(campo: string): { Item.Item }
    return listas[campo]
end

function M.tem(uid: string, campo: string): boolean
    return Listas.tem(listas[campo], uid)
end

function M.definir(item: Item.Item, campo: string, valor: boolean): ()
    local copia = Item.novo(item :: any)
    -- O caminho da capa é do cache, que pode ser limpo.
    copia.poster = ""
    listas[campo] = Listas.marcar(listas[campo], copia, valor)
    Listas.gravar(NOMES[campo], listas[campo])
    M.ao_mudar(item.uid, campo, valor)
end

--- O título veio em outro idioma: quem está nas listas passa a tê-lo.
function M.renomear(item: Item.Item): ()
    for campo, nome in NOMES do
        for _, salvo in listas[campo] do
            if salvo.uid == item.uid then
                salvo.title, salvo.original = item.title, item.original
                Listas.gravar(nome, listas[campo])
            end
        end
    end
end

function M.limpar(campo: string): ()
    listas[campo] = {}
    Listas.gravar(NOMES[campo], {})
    if campo == "assistido" then
        episodios = {}
        storage.remove("episodios")
    end
    M.ao_mudar("", campo, false)
end

return M
