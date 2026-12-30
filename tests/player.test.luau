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
