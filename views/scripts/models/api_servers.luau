--!strict
-- Os API Servers do Popcorn Time: uma lista por tipo de catálogo, separada por
-- vírgula. A cada pedido o app sorteia um servidor; se ele falhar, tenta o
-- próximo até um responder.

local Ajustes = require("ajustes")

local CAMPOS: { [string]: string } = {
    filmes = "api_filmes",
    series = "api_series",
    anime = "api_anime",
}

local Api = {}

--- Só URLs http/https, sem barra no fim, sem repetições.
function Api.normalizar(valor: any): { string }
    local saida: { string } = {}
    if type(valor) ~= "string" then
        return saida
    end
    for parte in string.gmatch(valor, "[^,]+") do
        local url = string.match(parte, "^%s*(.-)%s*$") or ""
        if url ~= "" then
            if not string.match(url, "^https?://") then
                -- Um endereço sem esquema ganha `https://`; um esquema que não
                -- é http/https é descartado.
                if string.match(url, "^[^/]+://") then
                    url = ""
                else
                    url = `https://{url}`
                end
            end
            url = string.gsub(url, "/+$", "")
            if
                string.match(url, "^https?://[^/]+")
                and not table.find(saida, url)
            then
                table.insert(saida, url)
            end
        end
    end
    return saida
end

--- Os servidores configurados para `aba` (`filmes`, `series` ou `anime`).
function Api.listar(aba: string): { string }
    local campo = CAMPOS[aba]
    if not campo then
        return {}
    end
    return Api.normalizar(Ajustes.ler()[campo])
end

--- Uma cópia embaralhada: é a ordem em que o app tenta os servidores.
function Api.embaralhar(lista: { string }): { string }
    local copia: { string } = {}
    for _, url in lista do
        table.insert(copia, url)
    end
    for i = #copia, 2, -1 do
        local j = math.random(i)
        copia[i], copia[j] = copia[j], copia[i]
    end
    return copia
end

--- Um servidor ao acaso, ou nil se o campo está vazio.
function Api.selecionar(aba: string): string?
    local lista = Api.listar(aba)
    if #lista == 0 then
        return nil
    end
    return lista[math.random(#lista)]
end

export type Pedido = (url: string, opcoes: any?) -> FetchResult

--- `GET caminho` no primeiro servidor que responder. O sorteio é a carga; o
--- laço é o failover. `pedir` existe para os testes injetarem um fetch falso, e
--- `sinal` cancela: um pedido cancelado não passa ao próximo servidor.
function Api.pedir_de(
    lista: { string },
    caminho: string,
    pedir: Pedido?,
    sinal: AbortController?
): (FetchResult, string?)
    local func: Pedido = pedir or fetch
    local ultimo: FetchResult = {
        ok = false,
        status = 0,
        body = "",
        error = "nenhum API Server configurado",
    }
    local caminho_seguro = if string.sub(caminho, 1, 1) == "/"
        then caminho
        else `/{caminho}`
    for _, base in Api.embaralhar(lista) do
        local res = func(
            `{base}{caminho_seguro}`,
            { timeout = 30000, max_redirects = 3, signal = sinal }
        )
        if res.ok then
            return res, base
        end
        ultimo = res
        if sinal and sinal:aborted() then
            break
        end
    end
    return ultimo, nil
end

--- O mesmo, lendo a lista do tipo de catálogo.
function Api.pedir(
    aba: string,
    caminho: string,
    sinal: AbortController?
): (FetchResult, string?)
    return Api.pedir_de(Api.listar(aba), caminho, nil, sinal)
end

--- Confere cada servidor pelo `/status` e reordena o campo: os que respondem
--- vêm primeiro. Se nenhum responder, a lista do usuário fica como estava.
function Api.atualizar(aba: string, pedir: Pedido?): number
    local campo = CAMPOS[aba]
    local lista = Api.listar(aba)
    if not campo or #lista == 0 then
        return 0
    end
    local func: Pedido = pedir or fetch
    local vivos: { string } = {}
    local mortos: { string } = {}
    for _, base in lista do
        local res = func(`{base}/status`, { timeout = 5000, max_redirects = 3 })
        if res.ok then
            table.insert(vivos, base)
        else
            table.insert(mortos, base)
        end
    end
    if #vivos == 0 then
        return 0
    end
    for _, base in mortos do
        table.insert(vivos, base)
    end
    Ajustes.gravar(campo, table.concat(vivos, ","))
    return #vivos - #mortos
end

--- A atualização automática dos três campos; devolve quantos responderam.
function Api.atualizar_tudo(pedir: Pedido?): number
    local total = 0
    for aba in CAMPOS do
        total += Api.atualizar(aba, pedir)
    end
    return total
end

return Api
