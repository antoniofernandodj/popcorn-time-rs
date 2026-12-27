--!strict
-- Favoritos e assistidos: guardados aqui e, nos títulos do Jellyfin, também lá.

local Conta = require("conta")
local Item = require("../models/item")
local Jellyfin = require("../models/jellyfin")
local Listas = require("../models/listas")

local listas: { [string]: { Item.Item } } = { favorito = {}, assistido = {} }
local NOMES: { [string]: string } =
    { favorito = "favoritos", assistido = "assistidos" }

local M = {}

-- `campo` é `favorito` ou `assistido`.
M.ao_mudar = function(_uid: string, _campo: string, _valor: boolean): () end

function M.semear(): ()
    for campo, nome in NOMES do
        listas[campo] = Listas.ler(nome)
    end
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
    if item.fonte == "jf" and Conta.conectado() then
        after(0, function(): ()
            local caminho =
                Jellyfin.caminho_marca(Conta.usuario(), campo, item.id)
            local res = Conta.pedir(
                caminho,
                { method = if valor then "POST" else "DELETE", body = "" }
            )
            if not res.ok then
                toast({
                    message = i18n.tr(
                        "A marca ficou só neste app: o Jellyfin não a aceitou."
                    ),
                    kind = "warning",
                })
            end
        end)
    end
end

function M.limpar(campo: string): ()
    listas[campo] = {}
    Listas.gravar(NOMES[campo], {})
    M.ao_mudar("", campo, false)
end

--- Traz as marcas do servidor; as do Internet Archive ficam como estão.
--- Suspende.
function M.sincronizar(): boolean
    if not Conta.conectado() then
        return false
    end
    local FILTROS: { [string]: string } =
        { favorito = "IsFavorite", assistido = "IsPlayed" }
    for campo, filtro in FILTROS do
        local res =
            Conta.pedir(Jellyfin.caminho_marcados(Conta.usuario(), filtro))
        local vindos = if res.ok
            then (Jellyfin.ler_busca(res.body, Conta.base()))
            else nil
        if not vindos then
            return false
        end
        for _, item in listas[campo] do
            if item.fonte ~= "jf" then
                table.insert(vindos, item)
            end
        end
        listas[campo] = vindos
        Listas.gravar(NOMES[campo], vindos)
        M.ao_mudar("", campo, true)
    end
    return true
end

return M
