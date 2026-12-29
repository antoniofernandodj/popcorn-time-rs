--!strict
--!nolint FunctionUnused
-- O Seedbox (torrents e downloads em andamento) e a coleção de torrents. O Rust
-- é a fonte da verdade; aqui só se lê e se pede.

local Ajustes = require("../models/ajustes")
local Archive = require("../models/archive")
local Colecao = require("../models/colecao")
local Item = require("../models/item")
local FichaUI = require("ficha")
local Reproducao = require("reproducao")
local Tela = require("../models/tela")

local M = {}

-- O último JSON publicado: sem mudança, nada a redesenhar.
local ultimo = ""
local situacao = ""
local guardados: { Colecao.Guardado } = {}
local achados: { Archive.Achado } = {}

-- O tráfego das execuções anteriores e o desta.
local antes = { down = 0, up = 0 }
local agora = { down = 0, up = 0 }
local trafego_em = 0

-- Quem cuida do id: um download HTTP ou um torrent.
local function motor(id: string): any
    return if string.match(id, "^http%-") then downloads else torrents
end

local function avisar(res: CommandResult, sucesso: string?): boolean
    if not res.ok then
        toast({ message = tostring(res.error), kind = "error" })
    elseif sucesso then
        toast({ message = sucesso, kind = "success" })
    end
    return res.ok
end

local function publicar_colecao(): ()
    ctx.colecao = json.array(guardados)
end

local function gib(bytes: number): string
    return string.format("%.2f GiB", bytes / 1024 ^ 3)
end

local function publicar_trafego(): ()
    local down, up = antes.down + agora.down, antes.up + agora.up
    ctx.trafego = `{gib(down)} ↓   {gib(up)} ↑`
    ctx.taxa = if down > 0 then string.format("%.2f", up / down) else "0.00"
end

function M.semear(): ()
    ctx.torrents = json.array({} :: { Tela.TorrentDaTela })
    ctx.torrent_source = ""
    ctx.torrent_status = i18n.tr("Iniciando o motor…")
    ctx.colecao_tipo = "filmes"
    achados = {}
    ctx.achados = json.array(achados)
    ctx.achados_buscando = false
    ctx.achados_aviso = i18n.tr("Procure algo ou abra um .torrent / magnet…")
    guardados = Colecao.ler()
    publicar_colecao()
    local salvo = storage.get("trafego")
    if type(salvo) == "table" then
        antes =
            { down = tonumber(salvo.down) or 0, up = tonumber(salvo.up) or 0 }
    end
    publicar_trafego()
end

local ESTADOS: { string } = {
    "erro",
    "verificando arquivos",
    "concluído",
    "compartilhando",
    "na fila",
    "pausado",
    "baixando",
    "buscando metadados",
}

function M.sincronizar(): ()
    local bruto = torrents.list()
    if bruto == ultimo then
        return
    end
    ultimo = bruto
    local dados = json.decode(bruto)
    local prontos, pendentes = 0, 0
    for i, item in dados.items do
        json.array(item.videos)
        -- O `progressbar` lê uma chave do contexto, não um campo do item.
        item.barra = `barra_download_{i}`
        ctx[item.barra] = item.progress
        if table.find(ESTADOS, item.state) then
            item.state = i18n.tr(item.state)
        end
        if item.finished then
            prontos += 1
        elseif item.pending then
            pendentes += 1
        end
    end
    -- A Biblioteca esconde o que ainda está baixando, e só sabe disso com o
    -- motor de pé: relê quando ele sobe e quando algo entra, sai ou termina.
    local nova = `{dados.ready}:{#dados.items}:{pendentes}:{prontos}`
    if nova ~= situacao then
        situacao = nova
        Reproducao.carregar_biblioteca()
    end
    ctx.torrents = json.array(dados.items)
    ctx.torrent_status = if dados.error ~= ""
        then dados.error
        elseif not dados.ready then i18n.tr("Iniciando o motor…")
        else i18n.tr(
            "Com o app aberto, os torrents baixados são compartilhados "
                .. "com outros peers."
        )

    if dados.down ~= agora.down or dados.up ~= agora.up then
        agora = { down = dados.down, up = dados.up }
        publicar_trafego()
        if os.time() - trafego_em >= 30 then
            trafego_em = os.time()
            storage.set(
                "trafego",
                { down = antes.down + agora.down, up = antes.up + agora.up }
            )
        end
    end
end

--- Os torrents do Archive contam com "web seeds" (o próprio site como peer),
--- que o motor não tem: a maioria ficaria em 0% para sempre. O mesmo vídeo vem
--- por HTTP; com mais de um, a ficha abre para escolher.
local function baixar_do_archive(id: string): boolean
    local res =
        fetch(Archive.url_detalhe(id), { timeout = 30000, max_redirects = 3 })
    local ficha = if res.ok then Archive.ler_ficha(id, res.body) else nil
    if not ficha then
        toast({
            message = i18n.tr("Não consegui falar com o Internet Archive."),
            kind = "error",
        })
        return false
    end
    local versao = if ficha.alvos[1] then ficha.alvos[1].versoes[1] else nil
    if not versao then
        toast({
            message = i18n.tr(
                "Este item não tem vídeo que dê para reproduzir."
            ),
            kind = "error",
        })
        return false
    end
    if #ficha.alvos == 1 then
        FichaUI.baixar(ficha, versao)
    else
        ctx.painel = ""
        FichaUI.abrir(Item.novo(ficha :: any))
    end
    return true
end

local function adicionar(fonte: string): boolean
    local do_archive = Archive.id_do_torrent(fonte)
    if do_archive then
        return baixar_do_archive(do_archive)
    end
    if
        not avisar(
            torrents.add(fonte),
            i18n.tr("Torrent adicionado: buscando os metadados")
        )
    then
        return false
    end
    if Ajustes.ler().abrir_seedbox then
        ctx.painel = "seedbox"
    end
    M.sincronizar()
    return true
end

local function guardar(fonte: string, nome: string?): ()
    guardados = Colecao.guardar(guardados, fonte, nome)
    Colecao.gravar(guardados)
    publicar_colecao()
end

--- Um magnet, URL ou caminho baixa; qualquer outro texto é uma busca.
function procurar_torrents(): ()
    local texto = string.match(ctx.torrent_source, "^%s*(.-)%s*$") or ""
    if texto == "" then
        return
    end
    if Colecao.valida(texto) then
        if adicionar(texto) then
            ctx.torrent_source = ""
        end
        return
    end
    ctx.achados_buscando = true
    local res = fetch(
        Archive.url_torrents(texto, ctx.colecao_tipo),
        { timeout = 30000, max_redirects = 3 }
    )
    ctx.achados_buscando = false
    achados = (if res.ok then Archive.ler_torrents(res.body) else nil) or {}
    ctx.achados = json.array(achados)
    ctx.achados_aviso = if res.ok
        then i18n.tr("Nenhum resultado…")
        else i18n.tr("Não consegui falar com o Internet Archive.")
end

M.filtros = {
    colecao_tipo = function(valor: string): ()
        ctx.colecao_tipo = valor
        if not Colecao.valida(ctx.torrent_source) then
            after(0, procurar_torrents)
        end
    end,
}

function guardar_torrent(): ()
    local fonte = string.match(ctx.torrent_source, "^%s*(.-)%s*$") or ""
    if not Colecao.valida(fonte) then
        toast({
            message = i18n.tr(
                "Cole um magnet, uma URL ou o caminho de um .torrent."
            ),
            kind = "error",
        })
        return
    end
    guardar(fonte)
    ctx.torrent_source = ""
end

function escolher_torrent(): ()
    local caminho = open_file({
        title = i18n.tr("Escolha o .torrent"),
        filters = { { name = "Torrent", extensions = { "torrent" } } },
    })
    if not caminho then
        return
    end
    if ctx.painel ~= "colecao" then
        adicionar(caminho)
        return
    end
    -- Uma cópia: o original pode sair da pasta de onde veio.
    local bytes = read_file(caminho)
    local nome = Colecao.nome(caminho)
    local copia = `{ctx.__data_dir}/colecao/{string.gsub(
        nome,
        "[^%w%-%._ ]",
        "_"
    )}.torrent`
    if bytes and write_file(copia, bytes) then
        guardar(copia, nome)
    else
        toast({
            message = i18n.tr("Não consegui copiar o arquivo."),
            kind = "error",
        })
    end
end

function guardar_achado(id: string): ()
    for _, a in achados do
        if a.id == id then
            guardar(a.id, a.title)
            toast({
                message = i18n.tr("Guardado na coleção"),
                kind = "success",
            })
        end
    end
end

function abrir_guardado(id: string): ()
    adicionar(id)
end

function renomear_guardado(id: string): ()
    for _, g in guardados do
        if g.id == id then
            local nome = prompt({ title = i18n.tr("Renomear"), value = g.nome })
            if nome and nome ~= "" then
                g.nome = nome
                Colecao.gravar(guardados)
                publicar_colecao()
            end
            return
        end
    end
end

function remover_guardado(id: string): ()
    guardados = Colecao.remover(guardados, id)
    Colecao.gravar(guardados)
    publicar_colecao()
end

function pausar_torrent(id: string): ()
    avisar(motor(id).pause(id))
    M.sincronizar()
end

function retomar_torrent(id: string): ()
    avisar(motor(id).resume(id))
    M.sincronizar()
end

local function em_todos(acao: string): ()
    for _, item in ctx.torrents do
        if not item.pending and not item.finished then
            motor(item.id)[acao](item.id)
        end
    end
    M.sincronizar()
end

function pausar_todos(): ()
    em_todos("pause")
end

function retomar_todos(): ()
    em_todos("resume")
end

--- Tira da lista; o destino dos arquivos é o que está em Configurações.
function remover_torrent(id: string): ()
    local modo = Ajustes.ler().apagar_ao_remover
    local apagar = modo == "sempre"
    if modo == "perguntar" and not string.match(id, "^pendente%-") then
        local escolha = open_dialog("remover")
        if not escolha then
            return
        end
        apagar = escolha == "apagar"
    end
    avisar(
        motor(id).remove(id, apagar),
        if apagar
            then i18n.tr("Arquivos apagados")
            else i18n.tr("Removido da lista; os arquivos ficaram no disco")
    )
    M.sincronizar()
end

return M
