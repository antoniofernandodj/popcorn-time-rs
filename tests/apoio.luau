--!strict
-- O que os testes das telas têm em comum.

local M = {}

export type Opcoes = {
    -- Largura e altura da janela.
    medida: { number }?,
    -- O que o disco já tem quando o app abre: `{ favoritos = { … } }`.
    salvos: { [string]: any }?,
}

--- O app aberto. O `storage` da tela é o da VM dela, então quem grava é o
--- `eval`.
function M.nova(opcoes: Opcoes?): TestComponent
    local o: Opcoes = opcoes or {}
    local tela = component("views/app.gv")
    if o.medida then
        tela:set_viewport(o.medida[1], o.medida[2])
    end
    for nome, valor in o.salvos or {} do
        tela:set("semente", valor)
        tela:eval(`storage.set("{nome}", ctx.semente)`)
    end
    tela:call("init")
    return tela
end

--- Um campo de um store, com o tipo dele. `campo` pode descer: `alvo.title`.
function M.ler(tela: TestComponent, loja: string, campo: string): any
    tela:eval(`ctx.lido = require("stores").{loja}.{campo}`)
    return tela:value("lido")
end

function M.gravar(
    tela: TestComponent,
    loja: string,
    campo: string,
    valor: any
): ()
    tela:set("semente", valor)
    tela:eval(`require("stores").{loja}.set("{campo}", ctx.semente)`)
end

--- O que uma expressão vale dentro da tela, como texto.
function M.dentro(tela: TestComponent, expressao: string): string?
    tela:eval(`ctx.lido = tostring({expressao})`)
    return tela:get("lido")
end

--- Roda um comando do ViewModel de `componente`.
function M.comando(
    tela: TestComponent,
    componente: string,
    nome: string,
    ...: any
): ()
    tela:vm(componente):call(nome, ...)
end

--- A caixa de marcar de uma configuração.
function M.alternar(tela: TestComponent, campo: string): ()
    tela:eval(`require("handlers/ajustes").alternar("{campo}")`)
end

--- A escolha num menu suspenso, sem abri-lo.
function M.escolher(tela: TestComponent, campo: string, valor: string): ()
    tela:eval(`require("handlers/escolhas").escolher("{campo}", "{valor}")`)
end

return M
