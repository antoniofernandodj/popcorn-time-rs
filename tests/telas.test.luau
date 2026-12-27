--!strict
--!nolint FunctionUnused
-- Handlers e telas, sem janela e sem rede.

local function nova(): TestComponent
    local tela = component("views/app.gv")
    tela:call("init")
    return tela
end

--- Uma tela que já abre com estes títulos salvos em `lista`. O `storage` da tela
--- é o da VM dela, então quem grava é o `eval`.
local function com_salvos(lista: string, itens: { any }): TestComponent
    local tela = component("views/app.gv")
    tela:set("semente", json.array(itens))
    tela:eval(`storage.set("{lista}", ctx.semente)`)
    tela:call("init")
    return tela
end

--- O que uma expressão vale dentro da tela, como texto.
local function dentro(tela: TestComponent, expressao: string): string?
    tela:eval(`ctx.lido = tostring({expressao})`)
    return tela:get("lido")
end

function test_abas__cada_uma_abre_inteira()
    local tela = nova()
    each({ { "filmes" }, { "series" }, { "anime" }, { "favoritos" }, { "assistidos" }, { "biblioteca" } },
        function(aba: string)
            tela:call("ir_aba", aba)
            assert_eq(tela:get("aba"), aba)
            assert_complete(tela)
        end)
end

function test_paineis__cada_um_abre_inteiro()
    local tela = nova()
    each({
        { "ajustes", "Interface do Usuário" },
        { "seedbox", "A lista de downloads está vazia…" },
        { "colecao", "archive.org" },
        { "atalhos", "Atalhos de teclado" },
        { "sobre", "Popcorn Time Rs" },
    }, function(painel: string, texto: string)
        tela:call("abrir_painel", painel)
        assert_eq(tela:get("painel"), painel)
        assert_has_text(tela, texto)
        assert_complete(tela)
        tela:call("fechar_painel")
    end)
end

--- O mesmo botão abre e fecha; Esc volta um nível por vez.
function test_paineis__alternam_e_esc_volta()
    local tela = nova()
    tela:call("abrir_painel", "seedbox")
    tela:call("abrir_painel", "seedbox")
    assert_eq(tela:get("painel"), "")
    tela:call("abrir_painel", "atalhos")
    tela:call("voltar")
    assert_eq(tela:get("painel"), "ajustes")
    tela:call("voltar")
    assert_eq(tela:get("painel"), "")
end

--- Os argumentos das ações vão entre aspas: sem elas o botão recebe nil, e o de
--- Configurações deixou de funcionar assim.
function test_marcacao__argumentos_entre_aspas()
    local acoes = { "abrir_painel", "ir_aba", "abrir_pasta", "escolher_pasta", "digitar", "alternar", "escolher" }
    for _, arquivo in {
        "app", "ajustes", "catalogo", "colecao", "seedbox", "biblioteca", "ficha", "atalhos", "sobre",
    } do
        local fonte = read_file(`views/{arquivo}.gv`)
        assert(fonte, arquivo)
        for _, acao in acoes do
            for argumento in string.gmatch(fonte, `[^%w_]{acao}%(([^),]*)`) do
                if not string.match(argumento, '^["@]') then
                    fail(`{arquivo}.gv: {acao}({argumento})`)
                end
            end
        end
    end
end

function test_ajustes__caixa_e_menu_gravam()
    local tela = nova()
    assert_eq(tela:get("cfg_mostrar_nota"), "true")
    tela:call("alternar", "mostrar_nota")
    assert_eq(tela:get("cfg_mostrar_nota"), "false")
    tela:eval('escolher("tema", "claro")')
    assert_eq(tela:get("cfg_tema"), "claro")
    assert_eq(tela:get("menu_tema"), "false")
    assert_eq(dentro(tela, 'storage.get("ajustes").mostrar_nota'), "false")
    assert_eq(dentro(tela, 'storage.get("ajustes").tema'), "claro")
end

--- Os três campos de API Server e a atualização automática são configurações.
function test_ajustes__api_servers()
    local tela = nova()
    tela:call("abrir_painel", "ajustes")
    assert_has_text(tela, "API Server(s)")
    assert_has_text(tela, "Movies API Server(s)")
    assert_has_text(tela, "Series API Server(s)")
    assert_has_text(tela, "Anime API Server(s)")
    assert_eq(tela:get("cfg_api_auto_atualizar"), "false")
    tela:call("alternar", "api_auto_atualizar")
    assert_eq(tela:get("cfg_api_auto_atualizar"), "true")
    assert_eq(dentro(tela, 'storage.get("ajustes").api_auto_atualizar'), "true")
    assert_has(tela:get("cfg_api_filmes"), "fusme.link")
end

--- A atualização automática põe primeiro o servidor que respondeu.
function test_ajustes__api_servers_atualizacao()
    local tela = nova()
    tela:eval('storage.set("ajustes", { api_filmes = "https://a.link,https://b.link" })')
    tela:eval([[
        ctx.lido = require("models/api_servers").atualizar("filmes", function(url)
            return {
                ok = string.find(url, "a.link", 1, true) ~= nil,
                status = 200,
                body = "",
                error = "",
            }
        end)
    ]])
    assert_eq(tela:get("lido"), "1")
    assert_eq(dentro(tela, 'storage.get("ajustes").api_filmes'), "https://a.link,https://b.link")
end

--- Desmarcar uma aba em Configurações a tira da barra na próxima abertura e já.
function test_ajustes__esconde_a_aba()
    local tela = nova()
    assert_has_text(tela, "Anime")
    tela:call("alternar", "aba_anime")
    tela:eval('require("handlers/nav").montar_abas()')
    assert_no_text(tela, "Anime")
end

function test_ajustes__idioma_troca_a_tela()
    local tela = nova()
    tela:eval('escolher("idioma", "en")')
    tela:call("init")
    assert_has_text(tela, "Movies")
    assert_no_text(tela, "Filmes")
end

--- Com `tela_inicial` numa aba escondida, abre em Filmes.
function test_ajustes__tela_inicial()
    local tela = nova()
    tela:eval('escolher("tela_inicial", "favoritos")')
    tela:call("init")
    assert_eq(tela:get("aba"), "favoritos")
    tela:call("alternar", "aba_favoritos")
    tela:call("init")
    assert_eq(tela:get("aba"), "filmes")
end

--- "Redefinir" pede confirmação; recusar não muda nada.
function test_ajustes__restaurar_confirma()
    local tela = nova()
    tela:call("alternar", "mostrar_nota")
    tela:call("restaurar_ajustes")
    tela:answer(false)
    assert_eq(tela:get("cfg_mostrar_nota"), "false")
    tela:call("restaurar_ajustes")
    tela:answer(true)
    assert_eq(tela:get("cfg_mostrar_nota"), "true")
end

function test_favoritos__filtra_por_tipo()
    local tela = com_salvos("favoritos", {
        { uid = "ia:a", id = "a", fonte = "ia", title = "Zorro", tipo = "movie" },
        { uid = "jf:b", id = "b", fonte = "jf", title = "Pioneiros", tipo = "series" },
    })
    tela:call("ir_aba", "favoritos")
    tela:eval('require("handlers/catalogo").mostrar_local()')
    assert_has_text(tela, "Zorro")
    assert_has_text(tela, "Pioneiros")
    tela:set("tipo", "series")
    tela:eval('require("handlers/catalogo").mostrar_local()')
    assert_no_text(tela, "Zorro")
    assert_has_text(tela, "Pioneiros")
end

--- A ficha abre na hora com o que a grade já sabe, e o miolo segura o clique.
function test_ficha__abre_e_fecha()
    local tela = com_salvos("favoritos", { { uid = "ia:a", id = "a", fonte = "ia", title = "Zorro", year = "1940" } })
    tela:call("ir_aba", "favoritos")
    tela:eval('require("handlers/catalogo").mostrar_local()')
    tela:call("abrir", "ia:a")
    assert_eq(tela:get("show_ficha"), "true")
    assert_eq(tela:get("ficha_carregando"), "true")
    assert_has_text(tela, "1940")
    tela:call("segurar_clique")
    assert_eq(tela:get("show_ficha"), "true")
    tela:call("voltar")
    assert_eq(tela:get("show_ficha"), "false")
end

function test_ficha__favorito_entra_e_sai_da_lista()
    local tela = com_salvos("assistidos", { { uid = "ia:a", id = "a", fonte = "ia", title = "Zorro", assistido = true } })
    tela:call("ir_aba", "assistidos")
    tela:eval('require("handlers/catalogo").mostrar_local()')
    tela:call("alternar_favorito", "ia:a")
    assert_eq(dentro(tela, 'storage.get("favoritos")[1].uid'), "ia:a")
    tela:call("alternar_favorito", "ia:a")
    assert_eq(dentro(tela, '#storage.get("favoritos")'), "0")
end

function test_seedbox__torrent_em_andamento()
    local tela = nova()
    tela:call("abrir_painel", "seedbox")
    tela:set("torrents", json.array({
        {
            id = "h", name = "Filme", pending = false, state = "baixando", error = "", progress = 12.5, barra = "b1",
            paused = false, finished = false, path = "", detail = "1 MB de 8 MB",
            videos = json.array({ { index = 0, name = "f.mp4", size = "8 MB", progress = 12.5 } }),
        },
    }))
    tela:set("b1", 12.5)
    assert_has_text(tela, "Filme")
    assert_has_text(tela, "baixando")
    assert_has_button(tela, "Assistir")
    assert_complete(tela)
end

function test_colecao__guarda_e_remove()
    local tela = nova()
    tela:call("abrir_painel", "colecao")
    tela:set("torrent_source", "magnet:?xt=urn:btih:abc&dn=Um+Filme")
    tela:call("guardar_torrent")
    assert_has_text(tela, "Um Filme")
    tela:call("remover_guardado", "magnet:?xt=urn:btih:abc&dn=Um+Filme")
    assert_no_text(tela, "Um Filme")
    tela:set("torrent_source", "chaplin")
    tela:call("guardar_torrent")
    assert_eq(tela:toasts()[1].kind, "error")
end
