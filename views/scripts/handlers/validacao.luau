--!strict
--!nolint FunctionUnused
-- Confere, depois dos metadados, se o torrent que o catálogo entregou é mesmo o
-- vídeo pedido. A API pode servir um magnet de outra coisa, ou um pacote só com
-- um zip; nesse caso o app remove o torrent em vez de baixar e semear o arquivo
-- errado. Só o que ele mesmo pôs na sessão: o que já estava lá é do usuário, e
-- removê-lo apagaria os arquivos dele.

local Torrent = require("../models/torrent")

local M = {}

-- Fonte → o que se esperava dela. Um pacote pode ser pedido por vários
-- episódios.
local pendentes: { [string]: { Torrent.Procura } } = {}
-- As que ninguém pediu: se falharem, não há a quem avisar.
local calados: { [string]: boolean } = {}
-- Fonte que o app adicionou → os ids que já estavam na sessão. O `lookup`
-- sozinho não basta: a URL de um `.torrent` só é reconhecida na execução que a
-- adicionou.
local antes: { [string]: { [string]: boolean } } = {}

--- Chame antes de cada `torrents.add`: anota se é o app quem traz o torrent.
function M.registrar(fonte: string): ()
    local s = json.decode(torrents.lookup(fonte))
    if s.state == "ausente" or (s.state == "erro" and s.id == "") then
        local ids: { [string]: boolean } = {}
        for _, t in json.decode(torrents.list()).items do
            ids[t.id] = true
        end
        antes[fonte] = ids
    elseif s.state ~= "buscando" then
        antes[fonte] = nil
    end
    -- Ainda buscando, vale a anotação de quem pediu primeiro.
end

--- O torrent serviu: daqui em diante é do usuário, e o app não o tira mais.
function M.aceitar(fonte: string): ()
    antes[fonte] = nil
end

--- O torrent não serviu: sai com os arquivos, se foi o app quem o trouxe.
function M.descartar(fonte: string, id: string): ()
    -- Um download do mesmo pacote ainda vai conferir o episódio dele.
    if pendentes[fonte] then
        return
    end
    local ids = antes[fonte]
    antes[fonte] = nil
    if ids and not ids[id] then
        torrents.remove(id, true)
    end
end

--- Por que nenhum vídeo serviu.
function M.motivo(videos: { Torrent.Video }): string
    return i18n.tr(
        if #videos == 0
            then "Este item não tem vídeo que dê para reproduzir."
            else "Este torrent não tem o episódio pedido."
    )
end

function M.agendar(
    fonte: string,
    procura: Torrent.Procura,
    calado: boolean?
): ()
    calados[fonte] = calado == true and (not pendentes[fonte] or calados[fonte])
    local lista = pendentes[fonte] or {}
    table.insert(lista, procura)
    pendentes[fonte] = lista
end

--- Um tique do acompanhamento: confere os que já têm metadados.
function M.acompanhar(): ()
    for fonte, procuras in pendentes do
        local s = json.decode(torrents.lookup(fonte))
        if s.state == "buscando" or s.state == "verificando" then
            continue
        end
        pendentes[fonte] = nil
        local calado = calados[fonte]
        calados[fonte] = nil
        if s.state == "erro" then
            if not calado then
                toast({ message = s.error, kind = "error" })
            end
        elseif s.state == "pronto" then
            local faltam = 0
            for _, p in procuras do
                if not Torrent.escolher(s.videos, p) then
                    faltam += 1
                end
            end
            if faltam == #procuras then
                M.descartar(fonte, s.id)
            else
                M.aceitar(fonte)
            end
            if faltam > 0 and not calado then
                toast({ message = M.motivo(s.videos), kind = "error" })
            end
        end
    end
end

return M
