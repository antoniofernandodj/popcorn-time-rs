--!strict
-- Pede capas e fundos ao Rust e avisa quando chegam.

local Ajustes = require("../models/ajustes")

local M = {}

local caminhos: { [string]: string } = {}
local esperando: { [string]: { (string) -> () } } = {}
local pendentes = 0
local relogio: Timer? = nil

local function recolher(): ()
    local chegou = false
    for _, pronta in json.decode(imagens.ready()) do
        local avisos = esperando[pronta.key]
        if avisos then
            chegou = true
            esperando[pronta.key] = nil
            pendentes -= 1
            caminhos[pronta.key] = pronta.path
            for _, avisar in avisos do
                avisar(pronta.path)
            end
        end
    end
    if pendentes <= 0 and relogio then
        relogio:cancel()
        relogio = nil
    end
    if chegou then
        M.ao_recolher()
    end
end

-- Uma vez por leva, para a grade se redesenhar uma vez só.
M.ao_recolher = function(): () end

--- O caminho local, ou vazio se ainda não chegou (ou se falhou).
function M.caminho(url: string): string
    return caminhos[url] or ""
end

--- `nome` vira o arquivo no cache; `modo` é `capa` ou `fundo`.
function M.pedir(
    url: string,
    nome: string,
    modo: string,
    ao_chegar: ((string) -> ())?
): ()
    if url == "" then
        return
    end
    if caminhos[url] then
        if ao_chegar then
            ao_chegar(caminhos[url])
        end
        return
    end
    if esperando[url] then
        if ao_chegar then
            table.insert(esperando[url], ao_chegar)
        end
        return
    end
    -- A marca da imagem no nome: trocada no servidor, ela é baixada de novo.
    local marca = string.match(url, "[?&]tag=(%w+)") or ""
    local arquivo = string.gsub(`{nome}{marca}`, "[^%w%-]", "_")
    local pasta = if string.match(modo, "^fundo") then "fundos" else "capas"
    local res = imagens.request(
        url,
        url,
        `{Ajustes.ler().cache}/{pasta}/{arquivo}.jpg`,
        modo
    )
    if not res.ok then
        return
    end
    esperando[url] = if ao_chegar then { ao_chegar } else {}
    pendentes += 1
    if not relogio then
        relogio = every(200, recolher)
    end
end

--- Depois de limpar o cache: os caminhos conhecidos não existem mais.
function M.esquecer(): ()
    caminhos = {}
end

return M
