--!strict
--!nolint FunctionUnused
-- A grade de capas só monta o que aparece, e para isso declara o tamanho do
-- cartão.

local function com_favoritos(quantos: number): TestComponent
    local tela = component("views/app.gv")
    local itens = {}
    for i = 1, quantos do
        table.insert(
            itens,
            { uid = `t{i}`, kind = "movie", title = `Filme {i}`, year = "1990" }
        )
    end
    tela:set("semente", json.array(itens))
    tela:eval(`storage.set("favoritos", ctx.semente)`)
    tela:call("init")
    tela:call("ir_aba", "favoritos")
    return tela
end

--- Sem uma das medidas o motor volta a montar a grade inteira, sem erro nenhum.
function test_grade__o_cartao_tem_tamanho_em_todas_as_escalas()
    each(
        { { "50", "98" }, { "100", "197" }, { "200", "394" } },
        function(escala: string, imagem: string)
            local tela = com_favoritos(3)
            tela:eval(`escolher("capa_tamanho", "{escala}")`)
            tela:call("init")
            assert_eq(tela:get("capa_a"), imagem)
            local altura, cartao =
                tonumber(tela:get("capa_a")), tonumber(tela:get("capa_cartao"))
            assert(altura and cartao and tonumber(tela:get("capa_l")), escala)
            assert_eq(cartao - altura, 40)
        end
    )
end

--- O título e o ano têm altura fixa: é a conta dos 40 acima da imagem.
function test_grade__o_texto_do_cartao_tem_altura_fixa()
    local tela = com_favoritos(3)
    each(
        { { "capa_titulo", "18" }, { "capa_linha", "14" } },
        function(classe: string, altura: string)
            local no = tela:find({ class = classe })
            assert(no, classe)
            assert_eq(tela:style(no).height, altura)
        end
    )
end

function test_grade__uma_lista_longa_abre_inteira()
    local tela = com_favoritos(400)
    assert_has_text(tela, "Filme 1")
    assert_complete(tela)
end

--- Uma aba da rede com `quantos` títulos na grade, sem rede nenhuma.
local function da_rede(quantos: number): TestComponent
    local tela = component("views/app.gv")
    tela:call("init")
    local cartoes = {}
    for i = 1, quantos do
        table.insert(cartoes, {
            uid = `t{i}`,
            title = `Filme {i}`,
            year = "1990",
            temporadas = "",
            poster = "",
            nota = "",
            barra = "",
            favorito = false,
            assistido = false,
            escuro = false,
            dica_favorito = "",
            dica_assistido = "",
        })
    end
    tela:set("grade", json.array(cartoes))
    tela:set("grade_mais", true)
    return tela
end

local function esqueletos(tela: TestComponent): number
    return #tela:find_all({ class = "esqueleto" })
end

--- A caixa da grade; os menus suspensos também rolam, daí a classe.
local function rolagem_da(tela: TestComponent): RenderNode
    local no = tela:find({ class = "grade_rolagem" })
    assert(no, "grade_rolagem")
    return no
end

--- A primeira página: uma tela de esqueletos, e nada que role.
function test_carregar__abre_com_esqueletos()
    local tela = da_rede(0)
    tela:call("ir_aba", "series")
    assert_eq(tela:get("grade_carregando"), "true")
    assert_eq(esqueletos(tela), 50)
    assert_eq(rolagem_da(tela).kind, "container")
    assert_nil(tela:find({ kind = "spinner" }))
    assert_no_text(tela, "Nada por aqui…")
    assert_complete(tela)
end

--- Perto do fim, os esqueletos entram depois das capas, e o pedido não se
--- repete.
function test_carregar__mais_ao_chegar_no_fim()
    local tela = da_rede(50)
    local rolagem = rolagem_da(tela)
    assert_has(rolagem.attrs.on_end, "carregar_mais")
    assert_eq(rolagem.attrs.has_more, "true")
    assert_eq(esqueletos(tela), 0)

    tela:call("carregar_mais")
    assert_eq(esqueletos(tela), 50)
    assert_has_text(tela, "Filme 50")
    rolagem = rolagem_da(tela)
    assert_eq(rolagem.attrs.has_more, "false")
    assert_complete(tela)
end

--- Com erro ou sem mais páginas, a rolagem não pede nada sozinha.
function test_carregar__para_no_erro_e_no_fim()
    each(
        { { "grade_erro", "sem rede" }, { "grade_mais", false } },
        function(chave: string, valor: any)
            local tela = da_rede(50)
            tela:set(chave, valor)
            local rolagem = rolagem_da(tela)
            assert_eq(rolagem.attrs.has_more, "false")
            assert_has_text(tela, "Filme 50")
        end
    )
end

--- As listas guardadas aqui já vêm inteiras.
function test_carregar__lista_local_nao_pagina()
    local tela = com_favoritos(60)
    tela:call("carregar_mais")
    assert_eq(tela:get("grade_carregando"), "false")
    assert_eq(esqueletos(tela), 0)
end

--- Cada página pode vir de outro servidor: o que já está na grade não repete.
function test_carregar__pagina_sem_repetidos()
    local tela = da_rede(0)
    tela:eval([[
        local novos = require("handlers/catalogo").ineditos(
            { { uid = "a" }, { uid = "b" } },
            { { uid = "b" }, { uid = "c" }, { uid = "c" }, { uid = "d" } }
        )
        ctx.lido = `{#novos}{novos[1].uid}{novos[2].uid}`
    ]])
    assert_eq(tela:get("lido"), "2cd")
end
