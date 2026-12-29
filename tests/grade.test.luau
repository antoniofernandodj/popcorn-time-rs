--!strict
--!nolint FunctionUnused
-- A grade de capas só monta o que aparece, e para isso declara o tamanho do
-- cartão.

local Apoio = require("apoio")

local nova, ler, gravar = Apoio.nova, Apoio.ler, Apoio.gravar
local comando = Apoio.comando

local function com_favoritos(quantos: number): TestComponent
    local itens = {}
    for i = 1, quantos do
        table.insert(
            itens,
            { uid = `t{i}`, kind = "movie", title = `Filme {i}`, year = "1990" }
        )
    end
    local tela = nova({ salvos = { favoritos = json.array(itens) } })
    comando(tela, "Janela", "ir_aba", "favoritos")
    return tela
end

--- Sem uma das medidas o motor volta a montar a grade inteira, sem erro nenhum.
function test_grade__o_cartao_tem_tamanho_em_todas_as_escalas()
    each(
        { { "50", 98 }, { "100", 197 }, { "200", 394 } },
        function(escala: string, imagem: number)
            local tela = com_favoritos(3)
            Apoio.escolher(tela, "capa_tamanho", escala)
            tela:call("init")
            assert_eq(ler(tela, "grade", "capa_a"), imagem)
            local altura, cartao =
                ler(tela, "grade", "capa_a"), ler(tela, "grade", "capa_cartao")
            assert(altura and cartao and ler(tela, "grade", "capa_l"), escala)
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
    local tela = nova()
    local cartoes = {}
    for i = 1, quantos do
        table.insert(cartoes, {
            uid = `t{i}`,
            title = `Filme {i}`,
            year = "1990",
            temporadas = "",
            poster = "",
            nota = "",
            andamento = false,
            progresso = 0,
            favorito = false,
            assistido = false,
            escuro = false,
            dica_favorito = "",
            dica_assistido = "",
        })
    end
    gravar(tela, "grade", "cartoes", json.array(cartoes))
    gravar(tela, "grade", "mais", true)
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
    comando(tela, "Janela", "ir_aba", "series")
    assert_eq(ler(tela, "grade", "carregando"), true)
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

    comando(tela, "Catalogo", "carregar_mais")
    assert_eq(esqueletos(tela), 50)
    assert_has_text(tela, "Filme 50")
    rolagem = rolagem_da(tela)
    assert_eq(rolagem.attrs.has_more, "false")
    assert_complete(tela)
end

--- Com erro ou sem mais páginas, a rolagem não pede nada sozinha.
function test_carregar__para_no_erro_e_no_fim()
    each(
        { { "erro", "sem rede" }, { "mais", false } },
        function(campo: string, valor: any)
            local tela = da_rede(50)
            gravar(tela, "grade", campo, valor)
            local rolagem = rolagem_da(tela)
            assert_eq(rolagem.attrs.has_more, "false")
            assert_has_text(tela, "Filme 50")
        end
    )
end

--- As listas guardadas aqui já vêm inteiras.
function test_carregar__lista_local_nao_pagina()
    local tela = com_favoritos(60)
    comando(tela, "Catalogo", "carregar_mais")
    assert_eq(ler(tela, "grade", "carregando"), false)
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
