--!strict
--!nolint FunctionUnused
-- A grade de capas só monta o que aparece, e para isso declara o tamanho do cartão.

local function com_favoritos(quantos: number): TestComponent
    local tela = component("views/app.gv")
    local itens = {}
    for i = 1, quantos do
        table.insert(itens, { uid = `t{i}`, kind = "movie", title = `Filme {i}`, year = "1990" })
    end
    tela:set("semente", json.array(itens))
    tela:eval(`storage.set("favoritos", ctx.semente)`)
    tela:call("init")
    tela:call("ir_aba", "favoritos")
    return tela
end

--- Sem uma das medidas o motor volta a montar a grade inteira, sem erro nenhum.
function test_grade__o_cartao_tem_tamanho_em_todas_as_escalas()
    each({ { "50", "98" }, { "100", "197" }, { "200", "394" } }, function(escala: string, imagem: string)
        local tela = com_favoritos(3)
        tela:eval(`escolher("capa_tamanho", "{escala}")`)
        tela:call("init")
        assert_eq(tela:get("capa_a"), imagem)
        local altura, cartao = tonumber(tela:get("capa_a")), tonumber(tela:get("capa_cartao"))
        assert(altura and cartao and tonumber(tela:get("capa_l")), escala)
        assert_eq(cartao - altura, 40)
    end)
end

--- O título e o ano têm altura fixa: é a conta dos 40 acima da imagem.
function test_grade__o_texto_do_cartao_tem_altura_fixa()
    local tela = com_favoritos(3)
    each({ { "capa_titulo", "18" }, { "capa_linha", "14" } }, function(classe: string, altura: string)
        local no = tela:find({ class = classe })
        assert(no, classe)
        assert_eq(tela:style(no).height, altura)
    end)
end

function test_grade__uma_lista_longa_abre_inteira()
    local tela = com_favoritos(400)
    assert_has_text(tela, "Filme 1")
    assert_complete(tela)
end
