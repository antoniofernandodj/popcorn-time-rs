--!strict
-- `init` e os handlers deste arquivo são chamados pelo MOTOR, pelo nome — o
-- luau-lsp não tem como ver essa chamada e os reporta como código morto. É o
-- único aviso falso que um projeto novo produz, e ele fica desligado aqui para
-- que a saída do `make luau` seja só o que importa.
--!nolint FunctionUnused

require("handlers/nav")

local Catalogo = require("models/catalogo")
local Biblioteca = require("models/biblioteca")
local Torrents = require("models/torrents")

function init(): ()
    ctx.view = "home"
    ctx.query = ""
    ctx.category = "all"
    ctx.genre = "todos"
    ctx.categories = Catalogo.categorias()
    ctx.genres = Catalogo.generos()
    ctx.detalhe = nil
    ctx.show_detail = false
    ctx.torrent_source = ""
    ctx.torrent_status = "O motor torrent usa o binário rqbit nesta versão."
    ctx.player_command = "mpv"
    ctx.torrent_command = "rqbit"
    ctx.library_path = "~/Videos"

    publicar_catalogo()
    ctx.library = Biblioteca.listar()
    ctx.torrents = Torrents.listar()
end

function publicar_catalogo(): ()
    ctx.catalogo = Catalogo.filtrar(ctx.query, ctx.category, ctx.genre)
    ctx.continuar = Catalogo.continuar()
    ctx.catalogo_count = #ctx.catalogo
end

function set_busca(): ()
    publicar_catalogo()
end

function set_category(): ()
    publicar_catalogo()
end

function set_genre(): ()
    publicar_catalogo()
end

function limpar_filtros(): ()
    ctx.query = ""
    ctx.category = "all"
    ctx.genre = "todos"
    publicar_catalogo()
end

function abrir(id: string): ()
    local item = Catalogo.por_id(id)
    if item == nil then
        return
    end
    ctx.detalhe = item
    ctx.show_detail = true
end

function fechar_detalhe(): ()
    ctx.show_detail = false
    ctx.detalhe = nil
end

function reproduzir(source: string): ()
    local res = media.play(source)
    if res.ok then
        toast({ message = res.message, kind = "success" })
    else
        toast({ message = res.error, kind = "error" })
    end
end

function reproduzir_detalhe(): ()
    if ctx.detalhe ~= nil then
        reproduzir(tostring(ctx.detalhe.source))
    end
end

function reproduzir_biblioteca(id: string): ()
    for _, item in Biblioteca.listar() do
        if item.id == id then
            reproduzir(item.path)
            return
        end
    end
end

function adicionar_torrent(): ()
    local source = (string.gsub(ctx.torrent_source or "", "^%s+", ""))
    source = (string.gsub(source, "%s+$", ""))
    if source == "" then
        toast({ message = "Cole um magnet, URL ou caminho .torrent", kind = "error" })
        return
    end

    local res = media.torrent_add(source)
    if not res.ok then
        local erro = tostring(res.error)
        ctx.torrent_status = erro
        toast({ message = erro, kind = "error" })
        return
    end

    ctx.torrents = Torrents.adicionar("torrent externo", source)
    ctx.torrent_source = ""
    ctx.torrent_status = tostring(res.message)
    toast({ message = "Torrent adicionado", kind = "success" })
end

function remover_torrent(id: string): ()
    ctx.torrents = Torrents.remover(id)
    toast({ message = "Entrada removida", kind = "info" })
end

function parar_torrents(): ()
    local res = media.torrent_stop()
    if res.ok then
        local message = tostring(res.message)
        ctx.torrent_status = message
        toast({ message = message, kind = "success" })
    else
        local erro = tostring(res.error)
        ctx.torrent_status = erro
        toast({ message = erro, kind = "error" })
    end
end

function abrir_downloads(): ()
    toast({ message = "A pasta padrão é ~/Downloads/popcorn-time-rs", kind = "info" })
end

function recarregar_biblioteca(): ()
    ctx.library = Biblioteca.listar()
    toast({ message = "Biblioteca recarregada", kind = "success" })
end
