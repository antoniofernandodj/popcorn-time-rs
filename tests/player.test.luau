--!strict
--!nolint FunctionUnused
-- O player de dentro do app: a abertura, o histórico e a tela que o cobre.

local Apoio = require("apoio")

local ler, comando = Apoio.ler, Apoio.comando
local EM_PE = { 360, 740 }

--- O app com o `player` e o `video` trocados por anotações. `ctx.s` é o que o
--- `player.status()` diz.
local function nova(medida: { number }?): TestComponent
    local tela = Apoio.nova({ medida = medida })
    tela:eval([[
        ctx.pedidos = ""
        local function anotar(texto)
            ctx.pedidos = `{ctx.pedidos}{texto};`
            return { ok = true }
        end
        ctx.s = json.object({
            session = 7,
            active = true,
            paused = false,
            controls = true,
            video = "filme-7",
            volume = 0.4,
            position = 0,
            duration = 0,
            error = "",
        })
        player = {
            play = function(fonte, opts)
                anotar(`play {opts.command} {opts.start}`)
                return { ok = true, message = fonte }
            end,
            status = function()
                return json.encode(ctx.s)
            end,
            stop = function()
                anotar("stop")
                local s = ctx.s
                s.active = false
                ctx.s = s
            end,
        }
        video = {
            tracks = function()
                local function faixa(id, external)
                    return { id = id, external = external }
                end
                return {
                    audio = { faixa(1, false), faixa(2, false) },
                    subtitles = { faixa(9, true), faixa(3, false) },
                }
            end,
            select = function(nome, tipo, id)
                anotar(`{tipo} {id}`)
            end,
            state = function()
                return { subtitle_delay = 0 }
            end,
            available = function()
                return false, "instale a libmpv2"
            end,
        }
        fullscreen_window = function(on, id)
            anotar(`cheia {on} {id or ""}`)
        end
    ]])
    return tela
end

local function abrir(tela: TestComponent, fonte: string, extra: string?): ()
    tela:eval(string.format(
        [[require("handlers/reproducao").tocar({
            key = "k",
            title = "Filme",
            fonte = "%s",
            player = "dentro",
            %s
        })]],
        fonte,
        extra or ""
    ))
end

--- Um tique com o vídeo nesta posição, de 100 s.
local function tique(tela: TestComponent, posicao: number, resto: string?): ()
    tela:eval(string.format(
        [[
            local s = ctx.s
            s.position, s.duration = %d, 100
            %s
            ctx.s = s
            require("handlers/reproducao").acompanhar()
        ]],
        posicao,
        resto or ""
    ))
end

--- A posição gravada no disco, ou -1.
local function gravada(tela: TestComponent): number
    tela:eval([[
        local h = storage.get("historico") or {}
        ctx.gravada = if h[1] then h[1].position else -1
    ]])
    return tela:value("gravada") :: number
end

local STREAM = "http://127.0.0.1:4000/v"

function test_abrir__cobre_o_app_sem_desmontar_o_catalogo()
    local tela = nova()
    assert_eq(ler(tela, "player", "nome"), "")
    assert_false(tela:has("player_tela"))
    abrir(tela, STREAM)
    assert_eq(ler(tela, "player", "nome"), "filme-7")
    assert_eq(ler(tela, "player", "fonte"), STREAM)
    assert_true(tela:has("player_tela"))
    assert_complete(tela)
    local app = tela:find("coberto")
    assert_true(app ~= nil and app.hidden)
end

function test_abrir__so_a_internet_pede_a_rede()
    each({
        { STREAM, false },
        { "/filmes/a.mkv", false },
        { "https://exemplo.org/a.mp4", true },
        { "http://127.0.0.1.exemplo.org/a.mp4", true },
    }, function(fonte: string, rede: boolean)
        local tela = nova()
        abrir(tela, fonte)
        assert_eq(ler(tela, "player", "rede"), rede)
    end)
end

function test_abrir__em_tela_cheia_se_a_configuracao_pede()
    local tela = nova()
    Apoio.alternar(tela, "tela_cheia")
    abrir(tela, STREAM)
    assert_match(tela:get("pedidos"), "cheia true player%-filme%-7;")
end

--- As faixas da ficha contam só as do arquivo: a legenda ao lado não entra.
function test_abrir__liga_as_faixas_da_ficha()
    local tela = nova()
    abrir(tela, STREAM, 'audio = "1", legenda = "faixa:0"')
    tela:set("pedidos", "")
    comando(tela, "Player", "abriu")
    local pedidos = tela:get("pedidos") or ""
    assert_has(pedidos, "audio 2;")
    assert_has(pedidos, "subtitles 3;")
end

--- O `videoplayer` lê a legenda do disco: a da internet é baixada antes, e sem
--- ela o vídeo abre assim mesmo.
function test_abrir__baixa_a_legenda_da_internet()
    each({
        { "true", "https://leg.org/a%20b.srt", "/legendas/https___leg.org_" },
        { "false", "https://leg.org/a.srt", "" },
        { "false", "/filmes/a.srt", "/filmes/a.srt" },
    }, function(ok: string, legenda: string, esperado: string)
        local tela = nova()
        tela:eval(string.format(
            [[
                read_file = function() return nil end
                download_file = function() return { ok = %s } end
            ]],
            ok
        ))
        abrir(tela, STREAM, `legenda = "url:{legenda}"`)
        local obtido = ler(tela, "player", "legenda") :: string
        if esperado == "" then
            assert_eq(obtido, "")
        else
            assert_has(obtido, esperado)
        end
        assert_eq(ler(tela, "player", "nome"), "filme-7")
    end)
end

--- O Esc, o X, o "voltar" do mouse e o do Android: grava e sai.
function test_fechar__grava_onde_parou()
    each({
        { 'require("handlers/nav").voltar()' },
        { "on_back()" },
        { 'require("handlers/reproducao").parar()' },
    }, function(como: string)
        local tela = nova()
        abrir(tela, STREAM)
        tique(tela, 50)
        tique(tela, 51)
        tela:eval(como)
        assert_eq(ler(tela, "player", "nome"), "")
        assert_eq(ler(tela, "reproducao", "tocando"), false)
        assert_false(tela:has("player_tela"))
        assert_eq(gravada(tela), 51)
        assert_match(tela:get("pedidos"), "stop;cheia false ;$")
    end)
end

--- Fechado antes de abrir, o ponto de onde retomar continua o de antes.
function test_fechar__antes_de_abrir_nao_apaga_a_retomada()
    local tela = nova()
    abrir(tela, STREAM)
    tique(tela, 60)
    comando(tela, "Player", "fechar")
    tela:eval("local s = ctx.s; s.active, s.duration = true, 0; ctx.s = s")
    abrir(tela, STREAM)
    assert_match(tela:get("pedidos"), "play dentro 60;$")
    comando(tela, "Player", "fechar")
    assert_eq(gravada(tela), 60)
end

function test_historico__grava_na_pausa_e_no_salto()
    local tela = nova()
    abrir(tela, STREAM)
    tique(tela, 1)
    assert_eq(gravada(tela), -1)
    tique(tela, 2, "s.paused = true")
    assert_eq(gravada(tela), 2)
    tique(tela, 3, "s.paused = false")
    assert_eq(gravada(tela), 2)
    tique(tela, 40)
    assert_eq(gravada(tela), 40)
end

function test_fim__marca_o_filme_e_fecha()
    local tela = nova()
    abrir(
        tela,
        STREAM,
        [[
        item = require("models/item").novo({
            uid = "api:movie:tt9",
            id = "tt9",
            fonte = "api",
            categoria = "filmes",
            tipo = "movie",
            title = "Filme",
        }),
    ]]
    )
    tique(tela, 98)
    tique(tela, 100, "s.active = false")
    assert_eq(ler(tela, "player", "nome"), "")
    assert_eq(
        Apoio.dentro(
            tela,
            'require("handlers/marcas").tem("api:movie:tt9", "assistido")'
        ),
        "true"
    )
end

function test_volume__o_proximo_abre_no_do_anterior()
    local tela = nova()
    abrir(tela, STREAM)
    assert_eq(ler(tela, "player", "volume"), 1)
    tique(tela, 5)
    comando(tela, "Player", "fechar")
    tela:eval("local s = ctx.s; s.active = true; ctx.s = s")
    abrir(tela, STREAM)
    assert_eq(ler(tela, "player", "volume"), 0.4)
end

--- Sem a libmpv, a opção aparece, diz o que falta e não se escolhe.
function test_opcao__sem_a_libmpv_diz_o_que_falta()
    local tela = nova()
    -- Os menus são refeitos com o `video` de mentira.
    tela:eval('require("handlers/ajustes").semear()')
    local opcoes = ler(tela, "opcoes", "op_player")
    assert_eq(opcoes[1].value, "dentro")
    assert_eq(opcoes[1].falta, "instale a libmpv2")
    assert_eq(opcoes[2].value, "vlc")
    assert_eq(opcoes[2].falta, nil)
    assert_eq(ler(tela, "ajustes", "player"), "vlc")
end

-- Os índices dos filhos, da raiz até o catálogo.
local function caminho(tela: TestComponent): string
    local function descer(no: RenderNode): string?
        if string.find(` {no.class or ""} `, " grade ", 1, true) then
            return ""
        end
        for i, filho in no.children do
            local resto = descer(filho)
            if resto then
                return `{i}.{resto}`
            end
        end
        return nil
    end
    local raiz = tela:find({ class = "janela", kind = "container" })
    return if raiz then descer(raiz) or "" else ""
end

--- A ficha e os painéis cobrem o catálogo, e ele fica no mesmo lugar da
--- árvore: é o que guarda a rolagem. No celular a barra some com a ficha, e
--- levava o catálogo junto.
function test_catalogo__fica_vivo_debaixo_da_ficha_e_dos_paineis()
    for _, medida in { EM_PE, { 800, 360 }, { 1280, 800 } } do
        local tela = nova(medida)
        local antes = caminho(tela)
        assert_true(antes ~= "")
        Apoio.gravar(tela, "ficha", "aberta", true)
        assert_eq(caminho(tela), antes)
        Apoio.gravar(tela, "ficha", "aberta", false)
        Apoio.gravar(tela, "navegacao", "painel", "ajustes")
        assert_eq(caminho(tela), antes)
    end
end

-- ── Legendas ─────────────────────────────────────────────────────────────

--- O app com um vídeo que tem uma legenda dentro (id 3) e aceita outras. As de
--- fora ganham id a partir de 10; `faixas_do_video` são todas.
local function com_legendas(): TestComponent
    local tela = nova()
    tela:eval([[
        ctx.atraso = 0
        ctx.hash = { state = "erro", hash = "" }
        faixas_do_video = { { id = 3, external = false, selected = true } }
        local function anotar(texto)
            ctx.pedidos = `{ctx.pedidos}{texto};`
        end
        video.tracks = function()
            return { audio = {}, subtitles = faixas_do_video }
        end
        video.select = function(nome, tipo, id)
            for _, f in faixas_do_video do
                f.selected = f.id == id
            end
            anotar(`{tipo} {id}`)
        end
        video.add_subtitle = function(nome, caminho, opts)
            local id = 9 + #faixas_do_video
            table.insert(faixas_do_video, {
                id = id,
                external = true,
                file = caminho,
                title = opts.title,
                lang = opts.lang,
                selected = false,
            })
            if opts.select then
                video.select(nome, "subtitles", id)
            end
            anotar(`entra {caminho}`)
        end
        video.state = function()
            return { subtitle_delay = ctx.atraso }
        end
        legendas = {
            hash = function() return json.encode(ctx.hash) end,
            stop = function() end,
            forget = function() end,
            keep = function(caminho, chave)
                local nome = string.match(caminho, "[^/]+$")
                anotar(`guarda {caminho} {chave}`)
                return { ok = true, message = `/dados/{chave}/{nome}` }
            end,
        }
    ]])
    return tela
end

--- Fecha o vídeo e o abre de novo, como se fosse outro dia.
local function reabrir(tela: TestComponent, extra: string?): ()
    comando(tela, "Player", "fechar")
    tela:eval([[
        faixas_do_video = { { id = 3, external = false, selected = true } }
        ctx.pedidos = ""
        ctx.atraso = 0
        local s = ctx.s
        s.active = true
        ctx.s = s
        require("handlers/legendas").semear()
    ]])
    abrir(tela, "/filmes/a.mkv", extra)
    comando(tela, "Player", "abriu")
end

--- A pessoa solta um `.srt` na janela: ele é copiado e volta na próxima vez.
function test_legenda__a_solta_na_janela_fica_guardada()
    local tela = com_legendas()
    abrir(tela, "/filmes/a.mkv")
    comando(tela, "Player", "abriu")
    comando(tela, "Player", "mudou_faixa")
    -- Nada mudou: nada a guardar.
    assert_eq(Apoio.dentro(tela, 'storage.get("legendas")'), "nil")
    tela:eval([[
        video.add_subtitle("filme-7", "/baixados/x.srt", { select = true })
    ]])
    comando(tela, "Player", "mudou_faixa")
    assert_has(tela:get("pedidos") or "", "guarda /baixados/x.srt k;")
    reabrir(tela)
    assert_has(tela:get("pedidos") or "", "entra /dados/k/x.srt;")
    assert_has(tela:get("pedidos") or "", "subtitles 10;")
end

--- Desligar também é escolha; mas trocar a da ficha volta a valer por ela.
function test_legenda__a_ultima_escolha_volta()
    local tela = com_legendas()
    abrir(tela, "/filmes/a.mkv")
    comando(tela, "Player", "abriu")
    tela:eval('video.select("filme-7", "subtitles", nil)')
    comando(tela, "Player", "mudou_faixa")
    reabrir(tela)
    assert_has(tela:get("pedidos") or "", "subtitles nil;")
    reabrir(tela, 'legenda = "faixa:0"')
    assert_has(tela:get("pedidos") or "", "subtitles 3;")
end

--- A da ficha não entra duas vezes quando a pessoa já trouxe a dela.
function test_legenda__a_guardada_vence_a_da_ficha()
    local tela = com_legendas()
    local da_ficha = 'legenda = "url:/filmes/leg/a.srt"'
    abrir(tela, "/filmes/a.mkv", da_ficha)
    assert_eq(ler(tela, "player", "legenda"), "/filmes/leg/a.srt")
    comando(tela, "Player", "abriu")
    tela:eval([[
        video.add_subtitle("filme-7", "/baixados/x.srt", { select = true })
    ]])
    comando(tela, "Player", "mudou_faixa")
    reabrir(tela, da_ficha)
    assert_eq(ler(tela, "player", "legenda"), "")
end

function test_legenda__o_atraso_e_do_video()
    local tela = com_legendas()
    abrir(tela, "/filmes/a.mkv")
    comando(tela, "Player", "abriu")
    tela:set("atraso", -1.5)
    tique(tela, 20)
    reabrir(tela)
    assert_eq(ler(tela, "player", "atraso"), -1.5)
end

--- A busca do menu: a do título aparece já, e a exata entra na frente quando o
--- arquivo termina de ser lido. Escolher uma baixa e liga.
function test_legenda__busca_no_menu_do_player()
    local tela = com_legendas()
    tela:eval([[
        fetch = function(url)
            anotado = (anotado or "") .. url .. ";"
            local exata = string.find(url, "moviehash") ~= nil
            local id = if exata then 2 else 1
            return {
                ok = true,
                body = `\{"data":[\{"attributes":\{"language":"en",`
                    .. `"release":"R{id}","files":[\{"file_id":{id}}]}}]}`,
            }
        end
        read_file = function(caminho)
            return if string.find(caminho, "/legendas/") then "x" else nil
        end
    ]])
    abrir(tela, "/filmes/a.mkv")
    comando(tela, "Player", "abriu")
    comando(tela, "BuscaLegendas", "buscar")
    assert_has(ler(tela, "legendas", "motivo") :: string, "chave")

    tela:eval([[
        require("models/ajustes").gravar("os_chave", "abc")
        ctx.hash = { state = "lendo", hash = "" }
    ]])
    comando(tela, "BuscaLegendas", "buscar")
    assert_true(ler(tela, "legendas", "lendo"))
    assert_false(ler(tela, "legendas", "procurando"))
    assert_eq(ler(tela, "legendas", "achadas[1].value"), "os:1")

    tela:eval('ctx.hash = { state = "pronto", hash = "00ff" }')
    comando(tela, "BuscaLegendas", "buscar")
    assert_false(ler(tela, "legendas", "lendo"))
    assert_eq(ler(tela, "legendas", "achadas[1].value"), "os:2")
    assert_true(ler(tela, "legendas", "achadas[1].exata"))
    assert_eq(ler(tela, "legendas", "achadas[2].value"), "os:1")

    comando(tela, "BuscaLegendas", "usar", "os:2")
    assert_match(tela:get("pedidos"), "entra [^;]*/legendas/2%.srt;")
    assert_eq(ler(tela, "legendas", "baixando"), "")
end
