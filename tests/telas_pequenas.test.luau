--!strict
--!nolint FunctionUnused
-- O celular e a janela estreita: o que muda de lugar, e o tamanho das capas.

local EM_PE = { 360, 740 }
local DEITADO = { 800, 360 }
local DESKTOP = { 1280, 800 }

local function nova(medida: { number }): TestComponent
    local tela = component("views/app.gv")
    tela:set_viewport(medida[1], medida[2])
    tela:call("init")
    return tela
end

local function tem(tela: TestComponent, classe: string): boolean
    return tela:find({ class = classe }) ~= nil
end

--- As barras do Android e o teclado empurram a tela inteira.
function test_barras__a_raiz_acompanha_o_recuo()
    local tela = nova(EM_PE)
    local raiz = tela:find_all({ class = "janela", kind = "container" })[1]
    assert_eq(raiz.style.padding, "0 0 0 0")
    tela:set("recuo", "24 0 48 0")
    raiz = tela:find_all({ class = "janela", kind = "container" })[1]
    assert_eq(raiz.style.padding, "24 0 48 0")
end

--- No celular, as seis abas viram um menu e os painéis descem para o pé.
function test_barra__cada_tela_tem_a_sua()
    each({
        { EM_PE, false, true },
        { DEITADO, true, false },
        { DESKTOP, true, false },
    }, function(medida: { number }, abas: boolean, menu: boolean)
        local tela = nova(medida)
        assert_eq(tem(tela, "aba"), abas)
        assert_eq(tem(tela, "nav_aba"), menu)
        assert_eq(#tela:find_all({ class = "paineis" }), 1)
    end)
end

function test_barra__o_menu_troca_de_aba()
    local tela = nova(EM_PE)
    tela:call("abrir_painel", "seedbox")
    tela:set("menu_aba", true)
    tela:eval('escolher("aba", "favoritos")')
    assert_eq(tela:get("aba"), "favoritos")
    assert_eq(tela:get("painel"), "")
    assert_eq(tela:get("menu_aba"), "false")
end

--- A busca aberta ganha uma linha: um campo só, sem a lupa ao lado.
function test_barra__a_busca_ocupa_uma_linha()
    for _, medida in { EM_PE, DEITADO } do
        local tela = nova(medida)
        assert_eq(#tela:find_all({ class = "busca" }), 1)
        assert_false(tem(tela, "busca_nav"))
        tela:call("abrir_busca")
        assert_eq(#tela:find_all({ class = "busca" }), 1)
        assert_eq(#tela:find_all({ class = "busca_nav" }), 1)
    end
end

local PAINEIS = { "ajustes", "seedbox", "colecao", "atalhos", "sobre" }

function test_telas__abrem_inteiras_em_qualquer_medida()
    for _, medida in { EM_PE, DEITADO } do
        local tela = nova(medida)
        for _, painel in PAINEIS do
            tela:set("painel", painel)
            assert_complete(tela)
        end
        tela:set("painel", "")
        for _, aba in { "favoritos", "biblioteca", "filmes" } do
            tela:call("ir_aba", aba)
            assert_complete(tela)
        end
    end
end

--- Em pé ou com pouca altura, a ficha é uma coluna só, e a barra sai.
function test_ficha__compacta_so_onde_as_colunas_nao_cabem()
    each({
        { EM_PE, true },
        { DEITADO, true },
        { { 768, 1024 }, true },
        { DESKTOP, false },
    }, function(medida: { number }, compacta: boolean)
        for _, serie in { false, true } do
            local tela = nova(medida)
            tela:set("ficha", {
                title = "Zorro",
                meta = json.array({ "1940" }),
                imdb = "",
                meias = 0,
                nota = "",
                overview = "Uma sinopse.",
                poster = "",
                cartaz = "",
                fundo = "",
                trailer = "",
                serie = serie,
                favorito = false,
                assistido = false,
            })
            tela:set("show_ficha", true)
            assert_has_text(tela, "Zorro")
            assert_has_text(tela, "Uma sinopse.")
            assert_eq(tem(tela, "compacta"), compacta)
            assert_eq(tem(tela, "nav"), not compacta)
            assert_complete(tela)
        end
    end)
end

--- `media` é o do motor; aqui, o de uma janela com esta largura.
local function com_largura(tela: TestComponent, largura: number): ()
    tela:eval([[
        media = {
            width = ]] .. largura .. [[,
            is = function(faixa)
                return faixa == "celular" and media.width < 740
            end,
        }
    ]])
end

--- As capas e os vãos somam a largura da tela, menos o que sobra da divisão.
function test_capas__enchem_a_linha_no_celular()
    each({
        { 360, 3 },
        { 412, 3 },
        { 480, 4 },
        { 600, 5 },
    }, function(largura: number, colunas: number)
        local tela = nova(EM_PE)
        com_largura(tela, largura)
        tela:eval('require("handlers/catalogo").dimensionar()')
        local capa = tonumber(tela:get("capa_l")) or 0
        local sobra = largura - 20 - capa * colunas - 8 * (colunas - 1)
        assert_true(sobra >= 0 and sobra < colunas)
    end)
end

--- Girar o aparelho refaz as medidas; no desktop vale a preferência.
function test_capas__acompanham_a_largura()
    local tela = nova(EM_PE)
    com_largura(tela, 360)
    tela:eval('require("handlers/catalogo").acompanhar()')
    assert_eq(tela:get("capa_l"), "108")
    com_largura(tela, 1280)
    tela:eval('require("handlers/catalogo").acompanhar()')
    assert_eq(tela:get("capa_l"), "134")
    assert_eq(tela:get("capa_a"), "197")
end
