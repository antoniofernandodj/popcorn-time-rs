--!strict
--!nolint FunctionUnused
-- O celular e a janela estreita: o que muda de lugar, e o tamanho das capas.

local Apoio = require("apoio")

local ler, gravar = Apoio.ler, Apoio.gravar
local comando = Apoio.comando

local EM_PE = { 360, 740 }
local DEITADO = { 800, 360 }
local DESKTOP = { 1280, 800 }

local function nova(medida: { number }): TestComponent
    return Apoio.nova({ medida = medida })
end

local function tem(tela: TestComponent, classe: string): boolean
    return tela:find({ class = classe }) ~= nil
end

--- A tela inteira fica dentro da `safearea`: fora do Android, o recuo é zero.
function test_barras__a_raiz_reserva_os_quatro_lados()
    local tela = nova(EM_PE)
    local raiz = tela:find_all({ class = "janela", kind = "container" })[1]
    assert_eq(raiz.style.padding, "0 0 0 0")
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
    comando(tela, "Janela", "abrir_painel", "seedbox")
    local menu = tela:vm("Filtro")
    menu:set("aberto", true)
    menu:call("escolher", "favoritos")
    assert_eq(ler(tela, "navegacao", "aba"), "favoritos")
    assert_eq(ler(tela, "navegacao", "painel"), "")
    assert_false(tela:vm("Filtro"):get("aberto"))
end

--- A busca aberta ganha uma linha: um campo só, sem a lupa ao lado.
function test_barra__a_busca_ocupa_uma_linha()
    for _, medida in { EM_PE, DEITADO } do
        local tela = nova(medida)
        assert_eq(#tela:find_all({ class = "busca" }), 1)
        assert_false(tem(tela, "busca_nav"))
        comando(tela, "Janela", "abrir_busca")
        assert_eq(#tela:find_all({ class = "busca" }), 1)
        assert_eq(#tela:find_all({ class = "busca_nav" }), 1)
    end
end

local PAINEIS = { "ajustes", "seedbox", "colecao", "atalhos", "sobre" }

function test_telas__abrem_inteiras_em_qualquer_medida()
    for _, medida in { EM_PE, DEITADO } do
        local tela = nova(medida)
        for _, painel in PAINEIS do
            gravar(tela, "navegacao", "painel", painel)
            assert_complete(tela)
        end
        gravar(tela, "navegacao", "painel", "")
        for _, aba in { "favoritos", "biblioteca", "filmes" } do
            comando(tela, "Janela", "ir_aba", aba)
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
            gravar(tela, "ficha", "ficha", {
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
            gravar(tela, "ficha", "aberta", true)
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
        local capa = ler(tela, "grade", "capa_l")
        local sobra = largura - 20 - capa * colunas - 8 * (colunas - 1)
        assert_true(sobra >= 0 and sobra < colunas)
    end)
end

--- Girar o aparelho refaz as medidas; no desktop vale a preferência.
function test_capas__acompanham_a_largura()
    local tela = nova(EM_PE)
    com_largura(tela, 360)
    tela:eval('require("handlers/catalogo").acompanhar()')
    assert_eq(ler(tela, "grade", "capa_l"), 108)
    com_largura(tela, 1280)
    tela:eval('require("handlers/catalogo").acompanhar()')
    assert_eq(ler(tela, "grade", "capa_l"), 134)
    assert_eq(ler(tela, "grade", "capa_a"), 197)
end
