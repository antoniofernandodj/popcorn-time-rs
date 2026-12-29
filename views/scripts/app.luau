--!strict
-- `init` e `on_back` são chamados pelo MOTOR, pelo nome — o luau-lsp não tem
-- como ver essas chamadas e os reporta como código morto.
--!nolint FunctionUnused

local Ajustes = require("models/ajustes")
local AjustesUI = require("handlers/ajustes")
local CatalogoUI = require("handlers/catalogo")
local FichaUI = require("handlers/ficha")
local Marcas = require("handlers/marcas")
local Nav = require("handlers/nav")
local Reproducao = require("handlers/reproducao")
local TorrentsUI = require("handlers/torrents")
local Validacao = require("handlers/validacao")

-- Quem mostra o quê quando algo muda em outro lugar.
Marcas.ao_mudar = function(uid: string, campo: string, valor: boolean): ()
    CatalogoUI.ao_marcar(uid, campo, valor)
    FichaUI.ao_marcar(uid, campo, valor)
end
Reproducao.ao_mudar = function(key: string): ()
    FichaUI.ao_reproduzir(key)
    if ctx.aba == "assistidos" then
        CatalogoUI.recarregar(0)
    end
end
FichaUI.ao_baixar = function(): ()
    if Ajustes.ler().abrir_seedbox then
        ctx.painel = "seedbox"
    end
    TorrentsUI.sincronizar()
end
AjustesUI.ao_mudar_abas = Nav.montar_abas
AjustesUI.ao_mudar_idioma = FichaUI.traduzir
AjustesUI.ao_mudar_titulos = FichaUI.republicar

--- A escolha num menu suspenso: um filtro da tela ou uma configuração.
function escolher(campo: string, valor: string): ()
    ctx[`menu_{campo}`] = false
    for _, tela in { Nav, CatalogoUI, FichaUI, TorrentsUI } :: { any } do
        local filtro = tela.filtros[campo]
        if filtro then
            filtro(valor)
            return
        end
    end
    AjustesUI.definir(campo, valor)
end

local function semear(): ()
    AjustesUI.aplicar_idioma()
    AjustesUI.semear()
    Marcas.semear()
    Nav.semear()
    Reproducao.semear()
    CatalogoUI.semear()
    FichaUI.semear()
    TorrentsUI.semear()
end

local function carregar(): ()
    -- Só com a janela aberta a largura é a de verdade.
    CatalogoUI.dimensionar()
    Reproducao.carregar_biblioteca()
    CatalogoUI.recarregar(0)
    AjustesUI.aplicar_remoto()
    AjustesUI.aplicar_limites()
end

AjustesUI.ao_restaurar = function(): ()
    semear()
    ctx.painel = "ajustes"
    after(0, carregar)
end

local limitado = false

local function acompanhar(): ()
    TorrentsUI.sincronizar()
    Validacao.acompanhar()
    Reproducao.acompanhar()
    Nav.atender_remoto()
    CatalogoUI.acompanhar()
    -- Os limites só pegam com o motor de pé, uns instantes depois de abrir.
    if not limitado then
        limitado = AjustesUI.aplicar_limites()
    end
end

--- O motor chama: o Voltar do Android, o Backspace e o "voltar" do mouse. Com
--- `false`, o Android leva o app ao segundo plano.
function on_back(): boolean
    return Nav.voltar()
end

function init(): ()
    semear()

    -- Rede, disco e motor só depois de a janela abrir. Os testes não disparam
    -- temporizadores, então nada disto roda neles.
    after(0, function(): ()
        local a = Ajustes.ler()
        local res = torrents.start(a.downloads, {
            port = Ajustes.inteiro(a.porta, 0, 65535, 0),
            peers = Ajustes.inteiro(a.peers, 0, 1000, 55),
            proxy = a.proxy,
        })
        if not res.ok then
            toast({ message = tostring(res.error), kind = "error" })
        end
        every(1000, acompanhar)
        carregar()
        AjustesUI.aplicar_api_servers()
    end)
end
