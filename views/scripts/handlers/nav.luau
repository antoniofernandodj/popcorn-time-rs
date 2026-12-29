--!strict
--!nolint FunctionUnused
-- Abas, painéis e os comandos do controle remoto.

local Ajustes = require("../models/ajustes")
local CatalogoUI = require("catalogo")
local FichaUI = require("ficha")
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
    ctx.abas = json.array(saida)
end

function M.semear(): ()
    local a = Ajustes.ler()
    M.montar_abas()
    ctx.painel = ""
    -- A tela inicial pode ter sido escondida depois de escolhida.
    ctx.aba = if table.find(ABAS, a.tela_inicial)
            and a[`aba_{a.tela_inicial}`]
        then a.tela_inicial
        else "filmes"
end

function ir_aba(aba: string): ()
    ctx.painel = ""
    FichaUI.fechar()
    CatalogoUI.trocar_aba(aba)
end

M.filtros = { aba = ir_aba }

function abrir_painel(nome: string): ()
    ctx.painel = if ctx.painel == nome then "" else nome
end

function fechar_painel(): ()
    ctx.painel = ""
end

--- Fecha o que estiver por cima, um de cada vez. `false` se não havia nada.
function voltar(): boolean
    if ctx.painel == "atalhos" or ctx.painel == "sobre" then
        ctx.painel = "ajustes"
    elseif ctx.painel ~= "" then
        ctx.painel = ""
    elseif ctx.show_ficha then
        FichaUI.fechar()
    else
        return CatalogoUI.fechar_busca()
    end
    return true
end

local REMOTO: { [string]: () -> ...any } = {
    movieslist = function(): ()
        ir_aba("filmes")
    end,
    showslist = function(): ()
        ir_aba("series")
    end,
    animelist = function(): ()
        ir_aba("anime")
    end,
    showfavourites = function(): ()
        ir_aba("favoritos")
    end,
    showwatched = function(): ()
        ir_aba("assistidos")
    end,
    showsettings = function(): ()
        ctx.painel = "ajustes"
    end,
    back = voltar,
    togglefavourite = function(): ()
        if ctx.show_ficha then
            FichaUI.favorito()
        end
    end,
    togglewatched = function(): ()
        if ctx.show_ficha then
            FichaUI.assistido()
        end
    end,
}

M.voltar = voltar

function M.atender_remoto(): ()
    for _, evento in json.decode(remoto.events()) do
        if REMOTO[evento] then
            REMOTO[evento]()
        end
    end
end

return M
