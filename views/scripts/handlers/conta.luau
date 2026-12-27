--!strict
--!nolint FunctionUnused
-- A conta do Jellyfin salva: o token, o servidor e os pedidos.

local Jellyfin = require("../models/jellyfin")

type Conta = { base: string, token: string, id: string, nome: string }

local conta: Conta? = nil

local M = {}

-- Chamado ao entrar e ao sair.
M.ao_mudar = function(): () end

-- Identifica esta instalação na lista de dispositivos do servidor.
local function dispositivo(): string
    local salvo = storage.get("dispositivo")
    if type(salvo) == "string" and salvo ~= "" then
        return salvo
    end
    local novo = ""
    for _ = 1, 4 do
        novo ..= string.format("%08x", math.random(0, 0x7fffffff))
    end
    storage.set("dispositivo", novo)
    return novo
end

local function publicar(): ()
    ctx.jf_conectado = conta ~= nil
    ctx.jf_status = if conta then `{conta.nome} · {conta.base}` else ""
end

local function aplicar(nova: Conta?): ()
    conta = nova
    if nova then
        jellyfin.configure(
            nova.base,
            Jellyfin.cabecalho(dispositivo(), nova.token)
        )
    else
        jellyfin.configure("", "")
    end
    publicar()
end

function M.semear(): ()
    local salvo = storage.get("jellyfin")
    local valida = type(salvo) == "table"
        and type(salvo.base) == "string"
        and type(salvo.token) == "string"
        and type(salvo.id) == "string"
    aplicar(if valida
        then {
            base = salvo.base,
            token = salvo.token,
            id = salvo.id,
            nome = tostring(salvo.nome),
        }
        else nil)
end

function M.conectado(): boolean
    return conta ~= nil
end

function M.base(): string
    return if conta then conta.base else ""
end

function M.usuario(): string
    return if conta then conta.id else ""
end

--- `caminho` começa com `/`. Suspende.
function M.pedir(
    caminho: string,
    opts: { method: string?, body: string? }?
): FetchResult
    local c = conta
    if not c then
        return {
            ok = false,
            status = 0,
            body = "",
            error = i18n.tr("Jellyfin não conectado"),
        }
    end
    local pedido = {
        method = if opts then opts.method else nil,
        body = if opts then opts.body else nil,
        timeout = 30000,
        headers = {
            Authorization = Jellyfin.cabecalho(dispositivo(), c.token),
            ["Content-Type"] = "application/json",
            Accept = "application/json",
        },
    }
    local res = fetch(c.base .. caminho, pedido)
    -- O servidor pode ter fechado a conexão reaproveitada: uma leitura se
    -- repete sem risco, um aviso ou uma marca não.
    if res.status == 0 and not (opts and opts.method) then
        res = fetch(c.base .. caminho, pedido)
    end
    -- Sessão encerrada no servidor: insistir só repetiria o erro.
    if res.status == 401 and conta == c then
        storage.remove("jellyfin")
        aplicar(nil)
        toast({
            message = i18n.tr(
                "O Jellyfin encerrou a sessão. Entre de novo em Configurações."
            ),
            kind = "error",
        })
        M.ao_mudar()
    end
    return res
end

return M
