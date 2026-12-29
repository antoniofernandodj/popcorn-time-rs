--!strict
--!nolint FunctionUnused
-- Handlers e telas, sem janela e sem rede.

local function nova(): TestComponent
    local tela = component("views/app.gv")
    tela:call("init")
    return tela
end

--- Uma tela que já abre com estes títulos salvos em `lista`. O `storage` da
--- tela é o da VM dela, então quem grava é o `eval`.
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
    each({
        { "filmes" },
        { "series" },
        { "anime" },
        { "favoritos" },
        { "assistidos" },
        { "biblioteca" },
    }, function(aba: string)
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

--- O que o `on_back` diz ao motor: `true` se fechou algo.
local function voltou(tela: TestComponent): boolean
    tela:eval("ctx.voltou = on_back()")
    return tela:get("voltou") == "true"
end

--- O Voltar do Android fecha um nível por vez. Sem nada a fechar, diz isso ao
--- motor, que leva o app ao segundo plano.
function test_voltar__do_android_fecha_e_depois_sai()
    local tela = nova()
    assert_eq(voltou(tela), false)
    tela:call("abrir_busca")
    tela:call("abrir_painel", "sobre")
    assert_eq(voltou(tela), true)
    assert_eq(tela:get("painel"), "ajustes")
    assert_eq(voltou(tela), true)
    assert_eq(tela:get("painel"), "")
    assert_eq(voltou(tela), true)
    assert_eq(tela:get("busca_aberta"), "false")
    assert_eq(voltou(tela), false)
end

--- Com a busca sempre aberta (Configurações), o Voltar só limpa o texto: se
--- ela contasse como algo a fechar, ele nunca sairia do app.
function test_voltar__a_busca_sempre_aberta_nao_prende()
    local tela = nova()
    tela:call("alternar", "busca_aberta")
    tela:eval('ctx.busca_aberta = true; ctx.query = "zorro"')
    assert_eq(voltou(tela), true)
    assert_eq(tela:get("query"), "")
    assert_eq(voltou(tela), false)
end

--- Os argumentos das ações vão entre aspas: sem elas o botão recebe nil, e o de
--- Configurações deixou de funcionar assim.
function test_marcacao__argumentos_entre_aspas()
    local acoes = {
        "abrir_painel",
        "ir_aba",
        "abrir_pasta",
        "escolher_pasta",
        "digitar",
        "alternar",
        "escolher",
    }
    for _, arquivo in
        {
            "app",
            "ajustes",
            "catalogo",
            "colecao",
            "seedbox",
            "biblioteca",
            "ficha",
            "atalhos",
            "sobre",
        }
    do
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
    tela:eval([[
        storage.set("ajustes", { api_filmes = "https://a.link,https://b.link" })
    ]])
    tela:eval([[
        ctx.lido = require("models/api_servers").atualizar(
            "filmes",
            function(url)
                return {
                    ok = string.find(url, "a.link", 1, true) ~= nil,
                    status = 200,
                    body = "",
                    error = "",
                }
            end
        )
    ]])
    assert_eq(tela:get("lido"), "1")
    assert_eq(
        dentro(tela, 'storage.get("ajustes").api_filmes'),
        "https://a.link,https://b.link"
    )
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
        {
            uid = "ia:a",
            id = "a",
            fonte = "ia",
            title = "Zorro",
            tipo = "movie",
        },
        {
            uid = "api:series:b",
            id = "b",
            fonte = "api",
            title = "Pioneiros",
            tipo = "series",
        },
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
    local tela = com_salvos("favoritos", {
        {
            uid = "ia:a",
            id = "a",
            fonte = "ia",
            title = "Zorro",
            year = "1940",
        },
    })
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
    local tela = com_salvos("assistidos", {
        {
            uid = "ia:a",
            id = "a",
            fonte = "ia",
            title = "Zorro",
            assistido = true,
        },
    })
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
    tela:set(
        "torrents",
        json.array({
            {
                id = "h",
                name = "Filme",
                pending = false,
                state = "baixando",
                error = "",
                progress = 12.5,
                barra = "b1",
                paused = false,
                finished = false,
                path = "",
                detail = "1 MB de 8 MB",
                videos = json.array({
                    {
                        index = 0,
                        name = "f.mp4",
                        size = "8 MB",
                        progress = 12.5,
                    },
                }),
            },
        })
    )
    tela:set("b1", 12.5)
    assert_has_text(tela, "Filme")
    assert_has_text(tela, "baixando")
    assert_has_button(tela, "Assistir")
    assert_complete(tela)
end

--- O índice do vídeo sai da lista do Seedbox e chega como número ao motor.
function test_seedbox__assiste_o_video_do_pacote()
    local tela = nova()
    tela:eval([[
        torrents = {
            stream_url = function(id, indice)
                ctx.pedido = `{id} {indice} {type(indice)}`
                return { ok = false, error = "sem motor" }
            end,
        }
    ]])
    tela:call("abrir_painel", "seedbox")
    tela:set(
        "torrents",
        json.array({
            {
                id = "h",
                name = "Pacote",
                pending = false,
                state = "baixando",
                error = "",
                progress = 0,
                barra = "b1",
                paused = false,
                finished = false,
                path = "",
                detail = "",
                videos = json.array({
                    { index = 3, name = "f.mp4", size = "8 MB", progress = 0 },
                }),
            },
        })
    )
    local botao = tela:find({ kind = "button", text = "Assistir" })
    assert(botao)
    -- `Seedbox@…::assistir_torrent([…])`: a ação sem o componente de onde saiu.
    local acao = string.match(botao.attrs.on_click, "::(.+)$")
    assert(acao)
    tela:call(acao)
    assert_eq(tela:get("pedido"), "h 3 number")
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

--- Uma série de duas temporadas aberta na ficha, com a rede, o motor de torrent
--- e o player simulados. O que cada um recebeu fica em `ctx.pedidos`.
local function com_serie(): TestComponent
    local tela = nova()
    tela:eval([[
        ctx.pedidos = ""
        ctx.estado = "ausente"
        ctx.na_sessao = json.array({})
        local function anotar(o_que)
            ctx.pedidos ..= o_que .. ";"
            return { ok = true, message = "http://local/v" }
        end
        after = function(_, f)
            f()
        end
        every = function()
            return {
                cancel = function()
                    ctx.pedidos ..= "parou;"
                end,
            }
        end
        torrents = {
            add = function(fonte)
                if ctx.estado == "ausente" then
                    ctx.estado = "buscando"
                end
                return anotar("add " .. string.sub(fonte, -1))
            end,
            lookup = function()
                local videos = ctx.videos
                if videos == nil then
                    videos = json.array({
                        { index = 3, name = "S01E01.mkv", bytes = 5 },
                        { index = 4, name = "S01E02.mkv", bytes = 9 },
                    })
                end
                return json.encode({
                    state = ctx.estado,
                    id = "abc",
                    error = "sem peers",
                    videos = videos,
                })
            end,
            stream_url = function(id, i)
                return anotar(`stream {id} {i}`)
            end,
            remove = function(id, apagar)
                return anotar(`remove {id} {tostring(apagar)}`)
            end,
            list = function()
                return json.encode({
                    items = ctx.na_sessao,
                    ready = true,
                    error = "",
                    down = 0,
                    up = 0,
                })
            end,
        }
        downloads = {
            add = function()
                return anotar("http")
            end,
        }
        player = {
            play = function(fonte)
                return anotar(`play {fonte}`)
            end,
            status = function()
                return '{"session":1}'
            end,
            stop = function() end,
        }
        local function episodio(t, n)
            return {
                season = t,
                episode = n,
                title = `T{t} E{n}`,
                torrents = {
                    ["720p"] = {
                        url = "magnet:?xt=urn:btih:"
                            .. string.rep(tostring(t), 39)
                            .. n,
                    },
                },
            }
        end
        fetch = function()
            return {
                ok = true,
                status = 200,
                error = "",
                body = json.encode({
                    imdb_id = "tt1",
                    title = "Série",
                    episodes = json.array({
                        episodio(1, 1),
                        episodio(1, 2),
                        episodio(2, 1),
                    }),
                }),
            }
        end
        require("handlers/ficha").abrir(require("models/item").novo({
            uid = "api:series:tt1",
            id = "tt1",
            fonte = "api",
            categoria = "series",
            tipo = "series",
            title = "Série",
        }))
    ]])
    return tela
end

--- O link do catálogo é um magnet: passa pelo motor de torrent, e só o stream
--- chega ao player. Ele já foi direto, e nada abria.
function test_ficha__assistir_espera_o_torrent()
    local tela = com_serie()
    tela:call("assistir")
    assert_eq(tela:get("pedidos"), "add 1;")
    assert_eq(tela:get("tocando"), "true")
    assert_eq(tela:get("tocando_tempo"), "buscando metadados")
    tela:set("estado", "pronto")
    tela:eval('require("handlers/reproducao").acompanhar_torrent()')
    assert_eq(
        tela:get("pedidos"),
        "add 1;parou;stream abc 3;play http://local/v;"
    )
    assert_eq(#tela:toasts(), 0)
end

function test_ficha__torrent_que_falha_avisa_e_parar_desiste()
    local tela = com_serie()
    tela:call("assistir")
    tela:set("estado", "erro")
    tela:eval('require("handlers/reproducao").acompanhar_torrent()')
    assert_eq(tela:get("tocando"), "false")
    assert_eq(tela:toasts()[1].message, "sem peers")

    tela = com_serie()
    tela:call("assistir")
    tela:call("parar_player")
    assert_eq(tela:get("tocando"), "false")
    tela:set("estado", "pronto")
    tela:eval('require("handlers/reproducao").acompanhar_torrent()')
    assert_eq(tela:get("pedidos"), "add 1;parou;")
end

--- O magnet da API pode ser de outra coisa, ou um zip sem vídeo: o app tira o
--- torrent da sessão em vez de tocar e semear o arquivo errado.
function test_ficha__torrent_sem_video_e_removido()
    local tela = com_serie()
    tela:call("assistir")
    tela:set("estado", "pronto")
    tela:eval("ctx.videos = json.array({})")
    tela:eval('require("handlers/reproducao").acompanhar_torrent()')
    assert_eq(tela:get("pedidos"), "add 1;parou;remove abc true;")
    assert_eq(
        tela:toasts()[1].message,
        "Este item não tem vídeo que dê para reproduzir."
    )
    assert_eq(tela:get("tocando"), "false")
end

function test_ficha__baixar_vai_para_o_motor_de_torrent()
    local tela = com_serie()
    tela:call("baixar")
    assert_eq(tela:get("pedidos"), "add 1;")
    assert_eq(tela:toasts()[1].kind, "success")
end

function test_ficha__baixar_confere_o_torrent_e_remove_o_errado()
    local tela = com_serie()
    tela:call("baixar")
    assert_eq(tela:get("pedidos"), "add 1;")
    tela:set("estado", "pronto")
    tela:eval("ctx.videos = json.array({})")
    tela:eval('require("handlers/validacao").acompanhar()')
    assert_eq(tela:get("pedidos"), "add 1;remove abc true;")
    assert_eq(tela:toasts()[1].kind, "success")
    assert_eq(
        tela:toasts()[2].message,
        "Este item não tem vídeo que dê para reproduzir."
    )
end

function test_ficha__baixar_deixa_o_torrent_certo()
    local tela = com_serie()
    tela:call("baixar")
    tela:set("estado", "pronto")
    tela:eval('require("handlers/validacao").acompanhar()')
    assert_eq(tela:get("pedidos"), "add 1;")
    assert_eq(#tela:toasts(), 1)
end

local SEM_O_EPISODIO =
    'ctx.videos = json.array({ { index = 3, name = "S05E09.mkv", bytes = 5 } })'

--- Tem vídeos, mas não o episódio: sai da sessão nos dois caminhos.
function test_ficha__torrent_de_outro_episodio_e_removido()
    each({
        {
            "assistir",
            "reproducao",
            "acompanhar_torrent",
            "add 1;parou;remove abc true;",
        },
        { "baixar", "validacao", "acompanhar", "add 1;remove abc true;" },
    }, function(acao, modulo, tique, pedidos)
        local tela = com_serie()
        tela:call(acao)
        tela:set("estado", "pronto")
        tela:eval(SEM_O_EPISODIO)
        tela:eval(`require("handlers/{modulo}").{tique}()`)
        assert_eq(tela:get("pedidos"), pedidos)
        local avisos = tela:toasts()
        assert_eq(
            avisos[#avisos].message,
            "Este torrent não tem o episódio pedido."
        )
    end)
end

--- O que já estava na sessão é do usuário: o app avisa, e não apaga nada.
function test_ficha__torrent_que_ja_estava_nao_e_removido()
    each({
        { "assistir", "reproducao", "acompanhar_torrent" },
        { "baixar", "validacao", "acompanhar" },
    }, function(acao, modulo, tique)
        -- Pronto, em conferência ao abrir o app, ou pedido à mão no Seedbox; e
        -- o `.torrent` que o `lookup` não reconhece, mas está na lista.
        for _, estado in { "pronto", "verificando", "buscando", "ausente" } do
            local tela = com_serie()
            tela:set("estado", estado)
            tela:eval(SEM_O_EPISODIO)
            if estado == "ausente" then
                tela:eval([[
                    local antigo = { id = "abc", videos = json.array({}) }
                    ctx.na_sessao = json.array({ antigo })
                ]])
            end
            tela:call(acao)
            tela:set("estado", "pronto")
            tela:eval(`require("handlers/{modulo}").{tique}()`)
            assert_eq(
                string.find(tela:get("pedidos") or "", "remove", 1, true),
                nil
            )
            local avisos = tela:toasts()
            assert_eq(
                avisos[#avisos].message,
                "Este torrent não tem o episódio pedido."
            )
        end
    end)
end

--- Clicar de novo enquanto os metadados não chegam não muda de quem é o
--- torrent.
function test_ficha__assistir_duas_vezes_ainda_remove_o_errado()
    local tela = com_serie()
    tela:call("assistir")
    tela:call("assistir")
    tela:set("estado", "pronto")
    tela:eval(SEM_O_EPISODIO)
    tela:eval('require("handlers/reproducao").acompanhar_torrent()')
    assert_match(tela:get("pedidos"), "remove abc true;$")
end

--- Dois episódios do mesmo pacote: basta um estar nele para o pacote ficar.
function test_ficha__pacote_com_um_dos_pedidos_fica()
    local tela = com_serie()
    tela:eval([[
        local V = require("handlers/validacao")
        V.registrar("m")
        torrents.add("m")
        V.agendar("m", { arquivo = "", temporada = "1", numero = "9" })
        V.agendar("m", { arquivo = "", temporada = "1", numero = "2" })
        ctx.estado = "pronto"
        V.descartar("m", "abc")
        V.acompanhar()
    ]])
    assert_eq(tela:get("pedidos"), "add m;")
    assert_eq(#tela:toasts(), 1)
    assert_eq(
        tela:toasts()[1].message,
        "Este torrent não tem o episódio pedido."
    )
end

--- Quais episódios da temporada estão com o olho aceso: `1x1=false …`.
local function olhos(tela: TestComponent): string
    tela:eval([[
        local saida = {}
        for _, e in ctx.episodios do
            table.insert(saida, `{e.id}={e.assistido}`)
        end
        ctx.olhos = table.concat(saida, " ")
    ]])
    return tela:get("olhos") or ""
end

local REABRIR = [[
    require("handlers/marcas").semear()
    require("handlers/ficha").abrir(require("models/item").novo({
        uid = "api:series:tt1",
        id = "tt1",
        fonte = "api",
        categoria = "series",
        tipo = "series",
        title = "Série",
    }))
]]

--- A marca do olho fica no disco, e a série reabre no próximo não visto.
function test_ficha__olho_do_episodio_marca_e_desmarca()
    local tela = com_serie()
    assert_eq(olhos(tela), "1x1=false 1x2=false")
    tela:call("episodio_assistido", "1x1")
    assert_eq(olhos(tela), "1x1=true 1x2=false")
    tela:eval(REABRIR)
    assert_eq(olhos(tela), "1x1=true 1x2=false")
    assert_has(dentro(tela, "ctx.alvo.title") or "", "E2")
    tela:call("episodio_assistido", "1x1")
    tela:eval(REABRIR)
    assert_eq(olhos(tela), "1x1=false 1x2=false")
end

--- Um episódio visto até o fim também desmarca: sai do histórico.
function test_ficha__olho_desmarca_o_que_o_player_marcou()
    local tela = com_serie()
    tela:eval([[
        storage.set("historico", json.array({
            {
                key = "api:tt1:1:1",
                title = "Série",
                position = 99,
                duration = 100,
            },
        }))
        require("handlers/reproducao").semear()
    ]])
    tela:eval(REABRIR)
    assert_eq(olhos(tela), "1x1=true 1x2=false")
    tela:call("episodio_assistido", "1x1")
    assert_eq(olhos(tela), "1x1=false 1x2=false")
    assert_eq(dentro(tela, '#storage.get("historico")'), "0")
end

--- "Limpar os assistidos" leva os episódios junto.
function test_ajustes__limpar_assistidos_leva_os_episodios()
    local tela = com_serie()
    tela:call("episodio_assistido", "1x1")
    tela:call("limpar_assistidos")
    tela:answer(true)
    tela:eval(REABRIR)
    assert_eq(olhos(tela), "1x1=false 1x2=false")
end

function test_ficha__troca_de_temporada()
    local tela = com_serie()
    assert_has_text(tela, "T1 E2")
    tela:call("set_temporada", "2")
    assert_eq(tela:get("temporada"), "2")
    assert_has_text(tela, "T2 E1")
    assert_no_text(tela, "T1 E2")
end

--- Trocar o idioma com a ficha aberta refaz a sinopse, e só ela: o episódio
--- escolhido continua.
function test_ficha__a_sinopse_segue_o_idioma()
    local tela = com_serie()
    tela:eval([[
        ctx.urls = ""
        fetch = function(url)
            ctx.urls = url
            local ingles = string.find(url, "locale=en&", 1, true) ~= nil
            local function episodio(n)
                return {
                    season = 1,
                    episode = n,
                    title = `E{n}`,
                    overview = "Episode",
                    torrents = {
                        ["720p"] = {
                            url = "magnet:?xt=urn:btih:"
                                .. string.rep("a", 39)
                                .. n,
                        },
                    },
                }
            end
            return {
                ok = true,
                status = 200,
                error = "",
                body = json.encode({
                    imdb_id = "tt1",
                    title = "Série",
                    synopsis = "Original",
                    locale = {
                        synopsis = if ingles then "A story" else "Uma história",
                    },
                    episodes = json.array({ episodio(1), episodio(2) }),
                }),
            }
        end
        require("handlers/ficha").abrir(require("models/item").novo({
            uid = "api:series:tt1",
            id = "tt1",
            fonte = "api",
            categoria = "series",
            tipo = "series",
            title = "Série",
        }))
    ]])
    assert_has(tela:get("urls"), "locale=pt-br&contentLocale=en")
    assert_has_text(tela, "Uma história")
    tela:call("set_episodio", "1x2")
    assert_eq(dentro(tela, "ctx.alvo.title"), "E2")

    tela:eval('escolher("idioma", "en")')
    assert_has(tela:get("urls"), "locale=en&contentLocale=en")
    assert_has_text(tela, "A story")
    assert_no_text(tela, "Uma história")
    assert_eq(dentro(tela, "ctx.alvo.title"), "E2")
end

--- A grade pede os títulos no idioma da tela, e outra vez quando ele muda. A
--- preferência de título vale na grade e na ficha.
function test_catalogo__titulo_no_idioma()
    local tela = nova()
    tela:eval([[
        after = function(_, f)
            f()
        end
        fetch = function(url)
            local filme = {
                imdb_id = "tt1",
                title = "Send Help",
                locale = {
                    title = if string.find(url, "locale=pt-br&", 1, true)
                        then "Socorro!"
                        else "",
                },
            }
            return {
                ok = true,
                status = 200,
                error = "",
                body = json.encode(
                    if string.find(url, "/movies/", 1, true)
                        then json.array({ filme })
                        else filme
                ),
            }
        end
        require("handlers/catalogo").recarregar(0)
    ]])
    assert_has_text(tela, "Socorro!")
    tela:eval('escolher("titulos", "original")')
    assert_has_text(tela, "Send Help")
    assert_no_text(tela, "Socorro!")
    tela:call("abrir", "api:filmes:tt1")
    assert_eq(dentro(tela, "ctx.ficha.title"), "Send Help")
    tela:eval('escolher("titulos", "ambos")')
    assert_eq(dentro(tela, "ctx.ficha.title"), "Socorro! (Send Help)")
    tela:eval('escolher("idioma", "en")')
    assert_eq(dentro(tela, "ctx.ficha.title"), "Send Help")
    assert_no_text(tela, "Socorro!")
end

--- Um favorito guardado antes da tradução a recebe quando a ficha abre.
function test_favoritos__o_titulo_se_atualiza()
    local tela = com_salvos("favoritos", {
        {
            uid = "api:filmes:tt1",
            id = "tt1",
            fonte = "api",
            categoria = "filmes",
            title = "Send Help",
        },
    })
    tela:eval([[
        after = function(_, f)
            f()
        end
        fetch = function()
            return {
                ok = true,
                status = 200,
                error = "",
                body = json.encode({
                    imdb_id = "tt1",
                    title = "Send Help",
                    locale = { title = "Socorro!" },
                }),
            }
        end
    ]])
    tela:call("ir_aba", "favoritos")
    assert_has_text(tela, "Send Help")
    tela:call("abrir", "api:filmes:tt1")
    tela:call("fechar_ficha")
    assert_has_text(tela, "Socorro!")
    assert_eq(dentro(tela, 'storage.get("favoritos")[1].title'), "Socorro!")
end

--- Em andamento, o título é o do episódio, seja qual for a preferência.
function test_andamento__mantem_o_episodio()
    local tela = com_salvos("historico", {
        {
            key = "api:tt1:1:2",
            title = "Terapia — 2. E2",
            position = 300,
            duration = 1000,
            item = {
                uid = "api:series:tt1",
                id = "tt1",
                title = "Terapia",
                original = "Shrinking",
            },
        },
    })
    tela:eval('escolher("titulos", "original")')
    tela:eval('ctx.recorte = "andamento"')
    tela:call("ir_aba", "assistidos")
    assert_has(dentro(tela, "json.encode(ctx.grade)") or "", "2. E2")
end

--- Os gêneros são uma consulta: antes da resposta, só "Todos"; ao trocar de
--- aba, os da anterior não aparecem.
function test_filtros__generos_da_aba()
    local tela = nova()
    local function rotulos(): string
        local lista = tela:vm("Filtros"):get("da_aba").data
        return if lista then lista.aba else ""
    end
    assert_eq(tela:vm("Filtros"):get("da_aba").status, "loading")
    assert_false(tela:vm("Filtros"):get("chegaram"))
    assert_has_text(tela, "Todos")
    tela:vm("Filtros"):resolve("da_aba", {
        aba = "filmes",
        lista = json.array({
            { label = "Todos", value = "" },
            { label = "Ação", value = "action" },
        }),
    })
    assert_true(tela:vm("Filtros"):get("chegaram"))
    tela:set("menu_genero", true)
    assert_has_text(tela, "Ação")

    tela:call("ir_aba", "series")
    assert_eq(rotulos(), "filmes")
    assert_false(tela:vm("Filtros"):get("chegaram"))
    assert_no_text(tela, "Ação")
    tela:vm("Filtros"):reject("da_aba", "HTTP 500")
    assert_has_text(tela, "Todos")
end
