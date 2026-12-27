--!strict
--!nolint FunctionUnused
-- Testa os Models puros e a navegação sem abrir janela.

local Catalogo = require("models/catalogo")

--- O catálogo semeado tem quatro títulos e publica os quatro destaques.
function test_catalogo__semeia_quatro_titulos()
    assert_eq(#Catalogo.listar(), 4)
    assert_eq(#Catalogo.continuar(), 4)
end

--- A busca simples encontra pelo título sem depender do filtro do markup.
function test_catalogo__filtra_por_busca()
    assert_eq(#Catalogo.filtrar("aurora", "all", "todos"), 1)
    assert_eq(#Catalogo.filtrar("inexistente", "all", "todos"), 0)
end

--- Categoria e gênero se combinam com a busca.
function test_catalogo__filtra_por_categoria_e_genero()
    assert_eq(#Catalogo.filtrar("", "series", "todos"), 2)
    assert_eq(#Catalogo.filtrar("", "movie", "documentário"), 1)
    assert_eq(#Catalogo.filtrar("", "movie", "suspense"), 0)
end

--- Um id conhecido devolve o item clonado; id inválido devolve nil.
function test_catalogo__encontra_por_id()
    local item = Catalogo.por_id("estacao")
    assert_not_nil(item)
    assert_eq(item.title, "Estação 7")
    assert_nil(Catalogo.por_id("nao-existe"))
end

--- A navegação continua controlada pelo ctx do app.
function test_navegacao__vai_e_volta_de_sobre()
    local tela = component("views/app.gv")
    tela:call("init")
    assert_eq(tela:get("view"), "home")
    tela:call("ir_catalogo")
    assert_eq(tela:get("view"), "catalogo")
    tela:call("ir_sobre")
    assert_eq(tela:get("view"), "sobre")
    tela:call("ir_home")
    assert_eq(tela:get("view"), "home")
end

--- O app publica os quatro destaques no flow da Home.
function test_render__home_tem_quatro_cartoes()
    local tela = component("views/app.gv")
    tela:call("init")
    assert_eq(#tela:value("continuar"), 4)
    local flow = tela:find({ class = "catalog_flow" })
    if flow == nil then
        fail("flow da Home não encontrado")
        return
    end
    assert_eq(#flow.children, 4)
end
