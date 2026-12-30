--!strict
-- Abas, painéis e os comandos do controle remoto.

local Ajustes = require("../models/ajustes")
local CatalogoUI = require("catalogo")
local FichaUI = require("ficha")
local Reproducao = require("reproducao")
local Stores = require("../stores")
local Tela = require("../models/tela")

local M = {}

local ABAS =
    { "filmes", "series", "anime", "favoritos", "assistidos", "biblioteca" }

local NOMES: { [string]: string } = {
    filmes = "Filmes",
    series = "Séries",
    anime = "Anime",
    favoritos = "Favoritos",
    assistidos = "Assistidos",
    biblioteca = "Biblioteca",
}

function M.montar_abas(): ()
    local a = Ajustes.ler()
    local saida: { Tela.Aba } = {}
    for _, aba in ABAS do
        if a[`aba_{aba}`] then
            -- `value` é para o menu do celular.
            table.insert(
                saida,
                { id = aba, value = aba, label = i18n.tr(NOMES[aba]) }
            )
        end
    end
    Stores.navegacao.set("abas", json.array(saida))
end

function M.semear(): ()
    local a = Ajustes.ler()
    M.montar_abas()
    Stores.navegacao.set({
        painel = "",
        -- A tela inicial pode ter sido escondida depois de escolhida.
        aba = if table.find(ABAS, a.tela_inicial)
                and a[`aba_{a.tela_inicial}`]
            then a.tela_inicial
            else "filmes",
    })
end

function M.ir_aba(aba: string): ()
    Stores.navegacao.set("painel", "")
    FichaUI.fechar()
    CatalogoUI.trocar_aba(aba)
end

M.filtros = { aba = M.ir_aba }

function M.abrir_painel(nome: string): ()
    Stores.navegacao.set(
        "painel",
        if Stores.navegacao.painel == nome then "" else nome
    )
end

function M.fechar_painel(): ()
    Stores.navegacao.set("painel", "")
end

--- Fecha o que estiver por cima, um de cada vez. `false` se não havia nada.
function M.voltar(): boolean
    if Stores.player.nome ~= "" and not Stores.player.mini then
        Reproducao.parar()
    elseif
        Stores.navegacao.painel == "atalhos"
        or Stores.navegacao.painel == "sobre"
    then
        Stores.navegacao.set("painel", "ajustes")
    elseif Stores.navegacao.painel ~= "" then
        Stores.navegacao.set("painel", "")
    elseif Stores.ficha.aberta then
        FichaUI.fechar()
    else
        return CatalogoUI.fechar_busca()
    end
    return true
end

local REMOTO: { [string]: () -> ...any } = {
    movieslist = function(): ()
        M.ir_aba("filmes")
    end,
    showslist = function(): ()
        M.ir_aba("series")
    end,
    animelist = function(): ()
        M.ir_aba("anime")
    end,
    showfavourites = function(): ()
        M.ir_aba("favoritos")
    end,
    showwatched = function(): ()
        M.ir_aba("assistidos")
    end,
    showsettings = function(): ()
        Stores.navegacao.set("painel", "ajustes")
    end,
    back = function(): ()
        M.voltar()
    end,
    togglefavourite = function(): ()
        if Stores.ficha.aberta then
            FichaUI.favorito()
        end
    end,
    togglewatched = function(): ()
        if Stores.ficha.aberta then
            FichaUI.assistido()
        end
    end,
}

function M.atender_remoto(): ()
    for _, evento in json.decode(remoto.events()) do
        if REMOTO[evento] then
            REMOTO[evento]()
        end
    end
end

return M
