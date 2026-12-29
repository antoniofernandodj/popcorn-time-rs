--!strict
-- A escolha num menu suspenso: um filtro de uma tela ou uma configuração.

local AjustesUI = require("ajustes")
local CatalogoUI = require("catalogo")
local FichaUI = require("ficha")
local Nav = require("nav")
local TorrentsUI = require("torrents")

local M = {}

--- `campo` é o do `components/escolha.gv` (e parentes) que se usou.
function M.escolher(campo: string, valor: string): ()
    for _, tela in { Nav, CatalogoUI, FichaUI, TorrentsUI } :: { any } do
        local filtro = tela.filtros[campo]
        if filtro then
            filtro(valor)
            return
        end
    end
    AjustesUI.definir(campo, valor)
end

return M
