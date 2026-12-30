--!strict
-- O torrent que está tocando: velocidade, peers e os trechos que já chegaram.

local Stores = require("../stores")

local M = {}

type Alvo = { id: string, arquivo: number }

local alvo: Alvo? = nil
-- O último JSON e a duração dele: sem mudança, nada a redesenhar.
local ultimo = ""
-- O que toca já está inteiro no disco.
local completo = false

--- O vídeo mudou. Só o do servidor de torrents tem o que acompanhar.
function M.abrir(fonte: string): ()
    local id, arquivo =
        string.match(fonte, "^http://127%.0%.0%.1:%d+/stream/(%x+)/(%d+)$")
    alvo = if id and arquivo
        then { id = id, arquivo = tonumber(arquivo) or 0 }
        else nil
    ultimo = ""
    -- Um site gasta a mesma banda que o download do próximo gastaria.
    completo = not alvo and not string.match(fonte, "^https?://")
    Stores.transmissao.reset()
end

function M.fechar(): ()
    M.abrir("http://")
end

--- Não há mais nada a baixar do que toca.
function M.completo(): boolean
    return completo
end

local function velocidade(mb: number): string
    return string.format("%.1f MB/s", mb)
end

--- Um tique. `duracao` é a do vídeo, em segundos; zero, ainda não se sabe.
function M.acompanhar(duracao: number): ()
    if not alvo or completo and Stores.transmissao.torrent ~= "" then
        return
    end
    local texto = torrents.file(alvo.id, alvo.arquivo)
    if `{duracao}{texto}` == ultimo then
        return
    end
    ultimo = `{duracao}{texto}`
    local t = json.decode(texto)
    if t.state == "ausente" then
        return
    end
    -- Com a duração ainda desconhecida não há onde pôr os trechos.
    completo = t.state == "pronto" and duracao > 0
    local trechos: { { number } } = {}
    for _, parte in t.parts do
        table.insert(trechos, { parte[1] * duracao, parte[2] * duracao })
    end
    Stores.transmissao.set({
        torrent = t.state,
        baixando = velocidade(t.down),
        enviando = velocidade(t.up),
        peers = t.peers,
        feito = `{t.done} / {t.size}`,
        porcento = t.progress,
        trechos = json.array(if duracao > 0 then trechos else {}),
    })
end

return M
