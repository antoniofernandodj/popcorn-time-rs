--!strict
--!nolint FunctionUnused
-- Models puros: sem janela e sem rede.

local Ajustes = require("models/ajustes")
local ApiServers = require("models/api_servers")
local Archive = require("models/archive")
local Biblioteca = require("models/biblioteca")
local Colecao = require("models/colecao")
local Ficha = require("models/ficha")
local Historico = require("models/historico")
local Item = require("models/item")
local Jellyfin = require("models/jellyfin")
local Legendas = require("models/legendas")
local Listas = require("models/listas")
local Popcorn = require("models/popcorn")
local Torrent = require("models/torrent")

local function entrada(key: string, position: number, duration: number): any
    return {
        key = key,
        title = key,
        fonte = key,
        legenda = "",
        position = position,
        duration = duration,
    }
end

local function item(
    uid: string,
    title: string,
    year: string,
    rating: number,
    tipo: string
): any
    return Item.novo({
        uid = uid,
        id = uid,
        title = title,
        year = year,
        rating = rating,
        tipo = tipo,
    })
end

function test_item__estrelas_e_tamanho()
    assert_eq(Item.meias(0), 0)
    assert_eq(Item.meias(8.1), 8)
    assert_eq(Item.meias(0.2), 1)
    assert_eq(Item.tamanho(0), "")
    assert_eq(Item.tamanho(2048), "2 KB")
    assert_eq(Item.tamanho(575274912), "549 MB")
    assert_eq(Item.tamanho(4 * 1024 ^ 3), "4.0 GB")
end

--- Acento não pode ser cortado no meio, e o que cabe fica inteiro.
function test_item__corta_o_titulo()
    assert_eq(Item.cortar("Drácula", 134), "Drácula")
    local curto = Item.cortar("A Ação Improvável de Conceição", 80)
    assert_match(curto, "…$")
    assert_true(utf8.len(curto) ~= nil)
end

function test_item__titulo_conforme_a_preferencia()
    local filme = { title = "Tempos Modernos", original = "Modern Times" }
    assert_eq(Item.titulo(filme, "traduzido"), "Tempos Modernos")
    assert_eq(Item.titulo(filme, "original"), "Modern Times")
    assert_eq(Item.titulo(filme, "ambos"), "Tempos Modernos (Modern Times)")
end

--- O id vira nome de arquivo: nada que saia da pasta.
function test_item__id_seguro()
    assert_true(Item.id_valido("his_girl.friday-1"))
    each(
        { { "../fuga" }, { ".oculto" }, { "a/b" }, { "" } },
        function(id: string)
            assert_false(Item.id_valido(id))
        end
    )
end

--- Cada palavra da busca vira um termo: "aurora boreal" não pode virar
--- "auroraboreal".
function test_archive__busca_com_espaco()
    local q = Archive.consulta("Aurora  Boreal", "filmes", "")
    assert_has(q, "title:(aurora)")
    assert_has(q, "title:(boreal)")
end

--- Sintaxe do Lucene digitada pelo usuário não chega à consulta.
function test_archive__busca_sem_operadores()
    local limpa = Archive.consulta("", "filmes", "")
    assert_eq(Archive.consulta(' ():"*~ ', "filmes", ""), limpa)
    assert_has(Archive.consulta("a) OR b", "filmes", ""), "title:(or)")
end

--- A fonte sem conta só mostra o que é de domínio público, em qualquer aba.
function test_archive__so_dominio_publico()
    each({ { "filmes" }, { "series" }, { "anime" } }, function(aba: string)
        assert_has(
            Archive.consulta("x", aba, ""),
            "licenseurl:(*publicdomain*)"
        )
    end)
    assert_has(Archive.url_busca("é", "filmes", "", "populares", 3), "page=3")
end

--- Campos ausentes e em lista são normais no Archive; id estranho é descartado.
function test_archive__le_busca()
    local itens, total = Archive.ler_busca(
        json.encode({
            response = {
                numFound = 30,
                docs = json.array({
                    {
                        identifier = "a_1",
                        title = json.array({ "Um", "Dois" }),
                        year = 1940,
                        avg_rating = 4.25,
                    },
                    { identifier = "../fuga", title = "x" },
                    { identifier = "b" },
                } :: { any }),
            },
        }),
        "filmes"
    )
    assert(itens)
    assert_eq(total, 30)
    assert_eq(#itens, 2)
    assert_eq(itens[1].title, "Um")
    assert_eq(itens[1].year, "1940")
    assert_eq(itens[1].rating, 8.5)
    assert_eq(itens[2].title, "b")
    assert_nil((Archive.ler_busca("<html>", "filmes")))
end

--- De várias codificações, a melhor vem primeiro, com a legenda do mesmo vídeo.
function test_archive__versoes_do_video()
    local alvos = Archive.alvos("filme", "Filme", {
        { name = "filme.ogv", height = "304", size = "10" },
        { name = "filme_512kb.mp4", height = "240", size = "10" },
        { name = "filme.mp4", height = "480", size = "575274912" },
        { name = "filme.asr.srt" },
        { name = "extras/cena 1.mp4", height = "480" },
        { name = "filme_archive.torrent" },
    })
    assert_eq(#alvos, 2)
    assert_eq(
        alvos[1].versoes[1].fonte,
        "https://archive.org/download/filme/extras/cena%201.mp4"
    )
    assert_eq(alvos[1].versoes[1].arquivo, "extras - cena 1.mp4")
    local versoes = alvos[2].versoes
    assert_eq(#versoes, 3)
    assert_eq(versoes[1].label, "480p MP4")
    assert_eq(
        versoes[1].legendas[1].value,
        "url:https://archive.org/download/filme/filme.asr.srt"
    )
end

function test_archive__descricao_sem_html()
    assert_eq(
        Archive.sem_html("<p>Tom &amp; Jerry</p>\n<br/>fim"),
        "Tom & Jerry fim"
    )
end

--- Só o `.torrent` do próprio Archive vai por HTTP; os outros são torrents.
function test_archive__reconhece_o_proprio_torrent()
    assert_eq(
        Archive.id_do_torrent(
            "https://archive.org/download/a_1/a_1_archive.torrent"
        ),
        "a_1"
    )
    each({
        { "https://archive.org/download/a/b_archive.torrent" },
        { "https://exemplo.org/download/a/a_archive.torrent" },
        { "magnet:?xt=urn:btih:abc" },
        { "/tmp/a_archive.torrent" },
    }, function(fonte: string)
        assert_nil(Archive.id_do_torrent(fonte))
    end)
end

function test_jellyfin__normaliza_o_endereco()
    each({
        { " casa:8096/ ", "http://casa:8096" },
        { "https://x.org/jf/web/#/home", "https://x.org/jf" },
        { "", "" },
    }, function(digitado: string, esperado: string)
        assert_eq(Jellyfin.normalizar(digitado), esperado)
    end)
end

--- Vírgula separa servidores; espaços, barra final e repetição não entram.
function test_api_servers__normaliza_a_lista()
    local lista = ApiServers.normalizar(
        " https://a.link/ , b.link, https://a.link/, ftp://x, "
    )
    assert_eq(#lista, 2)
    assert_eq(lista[1], "https://a.link")
    assert_eq(lista[2], "https://b.link")
end

--- O primeiro servidor pode falhar: o segundo responde e o pedido continua.
function test_api_servers__tenta_o_proximo_ate_responder()
    local chamadas: { string } = {}
    local function pedir(url: string): FetchResult
        table.insert(chamadas, url)
        if #chamadas == 1 then
            return { ok = false, status = 503, body = "", error = "fora do ar" }
        end
        return { ok = true, status = 200, body = "[]", error = "" }
    end
    local res, base = ApiServers.pedir_de(
        { "https://a.link", "https://b.link" },
        "/movies/1",
        pedir
    )
    assert_true(res.ok)
    assert(base)
    assert_eq(#chamadas, 2)
    assert_has(chamadas[1], "/movies/1")
end

--- Sem servidor que responda, o erro do último tenta é o que fica.
function test_api_servers__quando_todos_falham()
    local function pedir(_url: string): FetchResult
        return { ok = false, status = 502, body = "", error = "bad gateway" }
    end
    local res, base = ApiServers.pedir_de(
        { "https://a.link", "https://b.link" },
        "/status",
        pedir
    )
    assert_false(res.ok)
    assert_eq(res.error, "bad gateway")
    assert_nil(base)
end

--- Aspas no token abririam outro campo no cabeçalho.
function test_jellyfin__cabecalho_sem_injecao()
    assert_has(Jellyfin.cabecalho("d", 'a"b'), 'Token="ab"')
    assert_eq(string.find(Jellyfin.cabecalho("d", nil), "Token", 1, true), nil)
end

function test_jellyfin__login_invalido()
    assert_nil(Jellyfin.ler_login("<html>"))
    assert_nil(Jellyfin.ler_login('{"AccessToken":"x"}'))
    local conta =
        Jellyfin.ler_login('{"AccessToken":"x","User":{"Id":"1","Name":"n"}}')
    assert(conta)
    assert_eq(conta.id, "1")
end

function test_jellyfin__le_a_busca()
    local itens, total = Jellyfin.ler_busca(
        json.encode({
            TotalRecordCount = 9,
            Items = json.array({
                {
                    Id = "s1",
                    Name = "Série",
                    Type = "Series",
                    ChildCount = 3,
                    ProductionYear = 2010,
                    CommunityRating = 6.1,
                    ImageTags = { Primary = "t" },
                    UserData = { IsFavorite = true },
                },
                { Id = "../x", Name = "fora" },
            } :: { any }),
        }),
        "http://casa"
    )
    assert(itens)
    assert_eq(total, 9)
    assert_eq(#itens, 1)
    assert_eq(itens[1].tipo, "series")
    assert_eq(itens[1].temporadas, 3)
    assert_true(itens[1].favorito)
    assert_match(itens[1].capa_url, "^http://casa/Items/s1/Images/Primary")
    assert_nil((Jellyfin.ler_busca("[", "http://casa")))
end

--- A legenda embutida é contada à parte da externa; a versão maior vem antes.
function test_jellyfin__versoes_e_faixas()
    local versoes = Jellyfin.ler_versoes({
        Id = "f",
        MediaSources = {
            {
                Id = "sd",
                Name = "sd",
                Container = "avi",
                MediaStreams = { { Type = "Video", Height = 480 } },
            },
            {
                Id = "hd",
                Name = "hd",
                Container = "mov,mp4",
                Size = 1024 ^ 3,
                MediaStreams = {
                    { Type = "Video", Height = 1080 },
                    {
                        Type = "Audio",
                        Title = "Faixa 1",
                        Language = "por",
                        DisplayTitle = "Faixa 1 - Português - AAC - Default",
                    },
                    {
                        Type = "Subtitle",
                        Language = "eng",
                        IsExternal = true,
                        IsTextSubtitleStream = true,
                        Index = 3,
                    },
                    { Type = "Subtitle", Language = "por" },
                },
            },
        },
    })
    assert_eq(versoes[1].label, "1080p")
    assert_eq(versoes[1].arquivo, "hd.mp4")
    assert_eq(versoes[1].audios[1].label, "Português - AAC")
    assert_eq(
        versoes[1].legendas[1].value,
        "jellyfin:Videos/f/hd/Subtitles/3/0/Stream.srt"
    )
    assert_eq(versoes[1].legendas[2].value, "faixa:0")
    assert_eq(Ficha.preferida(versoes[1].audios, "pt"), "0")
    assert_nil(Ficha.preferida(versoes[1].audios, "ja"))
end

--- Um id de IMDb ou trailer malformado não vira link.
function test_jellyfin__links_so_no_formato_certo()
    local ficha = Jellyfin.ler_ficha(
        json.encode({
            Id = "f",
            Name = "F",
            Type = "Movie",
            RunTimeTicks = 60 * 90 * 10000000,
            ProviderIds = { Imdb = "tt1/../x" },
            RemoteTrailers = json.array({ { Url = "file:///etc/passwd" } }),
        }),
        "http://casa"
    )
    assert(ficha)
    assert_eq(ficha.imdb, "")
    assert_eq(ficha.trailer, "")
    assert_eq(ficha.duracao, "90 min")
    assert_eq(#ficha.alvos, 1)
end

function test_ficha__abre_no_proximo_episodio()
    local alvos: { any } = {
        { id = "1", assistido = true },
        { id = "2", assistido = false },
        { id = "3", assistido = false },
    }
    local proximo, primeiro =
        Ficha.inicial(alvos, "proximo"), Ficha.inicial(alvos, "primeiro")
    assert(proximo and primeiro)
    assert_eq(proximo.id, "2")
    assert_eq(primeiro.id, "1")
    local seguinte = Ficha.seguinte(alvos, "2")
    assert(seguinte)
    assert_eq(seguinte.id, "3")
    assert_nil(Ficha.seguinte(alvos, "3"))
end

function test_listas__marca_filtra_e_ordena()
    local a, b =
        item("a", "Zorro", "1940", 5, "movie"),
        item("b", "Alice", "1951", 8, "series")
    local lista = Listas.marcar(Listas.marcar({}, a, true), b, true)
    assert_eq(#Listas.marcar(lista, a, true), 2)
    assert_eq(#Listas.marcar(lista, a, false), 1)
    assert_true(Listas.tem(lista, "a"))
    assert_eq(#Listas.filtrar(lista, "series", ""), 1)
    assert_eq(#Listas.filtrar(lista, "", "zorro 1940"), 1)
    assert_eq(#Listas.filtrar(lista, "", "zorro 1951"), 0)
    assert_eq(Listas.ordenar(lista, "nome")[1].uid, "b")
    assert_eq(Listas.ordenar(lista, "nota")[1].uid, "b")
    assert_eq(Listas.ordenar(lista, "adicionados")[1].uid, "b")
end

function test_colecao__nomes_e_fontes()
    assert_eq(
        Colecao.nome("magnet:?xt=urn:btih:abc&dn=Um+Filme%21"),
        "Um Filme!"
    )
    assert_eq(Colecao.nome("/tmp/a.torrent"), "a")
    assert_true(Colecao.valida("magnet:?xt=urn:btih:abc"))
    assert_false(Colecao.valida("chaplin"))
    local lista =
        Colecao.guardar(Colecao.guardar({}, "/a.torrent"), "/b.torrent")
    lista = Colecao.guardar(lista, "/a.torrent")
    assert_eq(#lista, 2)
    assert_eq(lista[1].nome, "a")
    assert_eq(#Colecao.remover(lista, "/a.torrent"), 1)
end

function test_ajustes__numeros_digitados()
    assert_eq(Ajustes.inteiro("80", 0, 65535, 0), 80)
    assert_eq(Ajustes.inteiro("70000", 0, 65535, 0), 0)
    assert_eq(Ajustes.inteiro("1.5", 0, 10, 5), 5)
    assert_eq(Ajustes.velocidade("500", "KB/s"), 512000)
    assert_eq(Ajustes.velocidade("1,5", "MB/s"), 1572864)
    assert_eq(Ajustes.velocidade("abc", "KB/s"), 0)
end

--- O backup sai sem segredos, e um arquivo adulterado não os troca nem cria
--- campos.
function test_ajustes__backup_sem_segredos()
    Ajustes.gravar("tema", "claro")
    Ajustes.gravar("os_senha", "segredo")
    Ajustes.gravar("inexistente", 1)
    local copia = Ajustes.exportar()
    assert_eq(copia.tema, "claro")
    assert_nil(copia.os_senha)
    assert_nil(copia.inexistente)
    Ajustes.importar({
        tema = 3,
        titulos = "original",
        os_senha = "outra",
        inexistente = true,
    })
    local lido = Ajustes.ler()
    assert_eq(lido.tema, "claro")
    assert_eq(lido.titulos, "original")
    assert_eq(lido.os_senha, "segredo")
    Ajustes.restaurar()
    assert_eq(Ajustes.ler().tema, "escuro")
end

function test_legendas__busca()
    assert_has(Legendas.url_busca("tt0032599", "x", "pt"), "imdb_id=0032599")
    assert_has(Legendas.url_busca("", "Um Filme", "en"), "query=um%20filme")
    local faixas = Legendas.ler_busca(
        '{"data":[{"attributes":{"language":"en","release":"R",'
            .. '"files":[{"file_id":7}]}},{"attributes":{}}]}'
    )
    assert_eq(#faixas, 1)
    assert_eq(faixas[1].value, "os:7")
    assert_eq(#Legendas.ler_busca("erro"), 0)
end

function test_historico__retoma_de_onde_parou()
    assert_eq(Historico.inicio(entrada("a", 300, 1000)), 300)
    assert_eq(Historico.inicio(entrada("a", 5, 1000)), 0)
    assert_eq(Historico.inicio(entrada("a", 970, 1000)), 0)
    assert_eq(Historico.inicio(nil), 0)
    assert_true(Historico.assistido(entrada("a", 970, 1000)))
    assert_eq(#Historico.em_andamento({
        entrada("a", 300, 1000),
        entrada("b", 970, 1000),
    }), 1)
end

function test_historico__uma_entrada_por_midia()
    local lista = Historico.registrar(
        { entrada("a", 1, 9), entrada("b", 1, 9) },
        entrada("b", 5, 9)
    )
    assert_eq(#lista, 2)
    assert_eq(lista[1].key, "b")
    assert_eq(lista[1].position, 5)
    assert_eq(#Historico.remover(lista, "b"), 1)
end

--- O histórico gravado antes do Jellyfin só tinha o id do Archive.
function test_historico__le_o_formato_antigo()
    storage.set(
        "historico",
        json.array({
            {
                key = "https://x/f.mp4",
                title = "F",
                catalog_id = "f_1",
                position = 50,
                duration = 100,
            },
        })
    )
    local lido = Historico.ler()[1]
    storage.remove("historico")
    assert_eq(lido.fonte, "https://x/f.mp4")
    assert(lido.item)
    assert_eq(lido.item.uid, "ia:f_1")
end

function test_historico__tempo()
    assert_eq(Historico.tempo(65), "1:05")
    assert_eq(Historico.tempo(3725.8), "1:02:05")
end

function test_biblioteca__junta_o_progresso()
    local itens = Biblioteca.montar({
        { id = "/v/a.mp4", title = "a", path = "/v/a.mp4", size = "1 MB" },
        { id = "/v/b.mp4", title = "b", path = "/v/b.mp4", size = "1 MB" },
    }, { entrada("/v/a.mp4", 50, 100) })
    assert_eq(itens[1].status, "50% assistido")
    assert_eq(itens[2].status, "não assistido")
end

--- O `media` do Glacier (viewport) continua sendo o dele: a ponte não o cobre.
function test_ponte__nao_cobre_o_media_do_motor()
    assert_eq(type(media.width), "number")
    assert_eq(type(player.play), "function")
end

function test_ponte__erros_voltam_como_resultado()
    local res = player.play("/nao/existe.mp4")
    assert_false(res.ok)
    assert_match(res.error, "não encontrado")
    assert_false(torrents.add("nada").ok)
    assert_false(biblioteca.open_url("file:///etc/passwd").ok)
end

--- Num pacote com a temporada inteira, toca o episódio pedido, e não a amostra.
function test_torrent__escolhe_o_video()
    local pacote = {
        { index = 0, name = "Serie/Serie.S01E01.mkv", bytes = 900 },
        { index = 1, name = "Serie/Serie.S01E02.mkv", bytes = 800 },
        { index = 2, name = "Serie/Serie.S01E12.mkv", bytes = 990 },
        {
            index = 3,
            name = "Serie/Sample/Serie.S01E02.sample.mkv",
            bytes = 10,
        },
    }
    local function indice(
        arquivo: string,
        temporada: string,
        numero: string
    ): number?
        return Torrent.escolher(
            pacote,
            { arquivo = arquivo, temporada = temporada, numero = numero }
        )
    end
    assert_eq(indice("", "1", "2"), 1)
    assert_eq(indice("", "1", "1"), 0)
    assert_eq(indice("serie.s01e12.MKV", "1", "2"), 2)
    assert_eq(indice("", "", ""), 2)
    -- O pacote não tem S01E03: não se escolhe outro no lugar dele.
    assert_nil(indice("", "1", "3"))
    assert_eq(
        Torrent.escolher({
            { index = 7, name = "s 1x02.avi", bytes = 1 },
            { index = 8, name = "s 1x03.avi", bytes = 9 },
        }, { arquivo = "", temporada = "1", numero = "2" }),
        7
    )
    assert_nil(
        Torrent.escolher({}, { arquivo = "", temporada = "", numero = "" })
    )
end

--- Sozinho no torrent, o vídeo serve, a não ser que o nome diga outro episódio.
function test_torrent__video_unico_do_episodio()
    each({
        { "Serie - 05.mkv", 0 },
        { "Serie.105.1920x1080.mkv", 0 },
        { "Serie.S01E05.mkv", 0 },
        { "Serie.S01E04E05.mkv", 0 },
        { "Serie.S01E04-E06.mkv", 0 },
        { "Serie.S01E05-720p.mkv", 0 },
        { "Serie.S01E04-720p.mkv", -1 },
        { "Serie.S02E05.mkv", -1 },
        { "Serie 1x06.mkv", -1 },
    }, function(nome, esperado)
        local achado = Torrent.escolher(
            { { index = 0, name = nome, bytes = 1 } },
            { arquivo = "", temporada = "1", numero = "5" }
        )
        assert_eq(achado or -1, esperado)
    end)
    -- Com mais de um, um nome que não diz o episódio não basta.
    assert_nil(Torrent.escolher({
        { index = 0, name = "Serie - 05.mkv", bytes = 1 },
        { index = 1, name = "Serie - 06.mkv", bytes = 2 },
    }, { arquivo = "", temporada = "1", numero = "5" }))
end

--- A qualidade "0" é a melhor repetida; o link é de torrent, e diz o vídeo se
--- souber.
function test_popcorn__versoes_sao_torrents()
    local function magnet(letra: string): string
        return `magnet:?xt=urn:btih:{string.rep(letra, 40)}`
    end
    local ficha = Popcorn.ler_ficha(
        json.encode({
            imdb_id = "tt1",
            title = "Série",
            episodes = json.array({
                {
                    season = 1,
                    episode = 2,
                    title = "Dois",
                    torrents = {
                        ["0"] = { url = magnet("a"), quality = "1080p" },
                        ["480p"] = {
                            url = magnet("b"),
                            quality = "480p",
                            file = "dois.mkv",
                        },
                        ["1080p"] = { url = magnet("a"), quality = "1080p" },
                    },
                },
            }),
        }),
        "series"
    )
    assert(ficha)
    local versoes = ficha.alvos[1].versoes
    assert_eq(#versoes, 2)
    assert_eq(versoes[1].label, "1080p")
    assert_eq(versoes[1].torrent, "")
    assert_eq(versoes[2].label, "480p")
    assert_eq(versoes[2].torrent, "dois.mkv")
end
