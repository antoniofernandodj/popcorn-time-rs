--!strict
--!nolint FunctionUnused
-- A grade de capas: a busca nas fontes e as listas guardadas aqui.

local Ajustes = require("../models/ajustes")
local Archive = require("../models/archive")
local Capas = require("capas")
local Conta = require("conta")
local Historico = require("../models/historico")
local Item = require("../models/item")
local Jellyfin = require("../models/jellyfin")
local Listas = require("../models/listas")
local Marcas = require("marcas")
local Reproducao = require("reproducao")

local M = {}

-- Cresce a cada busca: uma resposta atrasada não sobrescreve a mais nova.
local rodada = 0
local pagina = 1
local itens: { Item.Item } = {}

local LOCAIS: { [string]: boolean } = { favoritos = true, assistidos = true }

local function da_rede(): boolean
    return not LOCAIS[ctx.aba] and ctx.aba ~= "biblioteca"
end

local function publicar(): ()
    local a = Ajustes.ler()
    local saida: { any } = {}
    for i, item in itens do
        local assistido = item.assistido or Marcas.tem(item.uid, "assistido")
        local na_aba = ctx.aba == "assistidos"
        if not (assistido and a.assistidos_modo == "ocultar" and da_rede()) then
            -- O `progressbar` lê uma chave do contexto, não um campo do item.
            local barra = ""
            if na_aba and ctx.recorte == "andamento" then
                local entrada = Historico.achar(Reproducao.historico(), item.id)
                barra = `barra_grade_{i}`
                ctx[barra] = Historico.porcento(entrada)
            end
            local favorito = item.favorito or Marcas.tem(item.uid, "favorito")
            table.insert(saida, {
                uid = item.uid,
                title = Item.cortar(Item.titulo(item, a.titulos), ctx.capa_l),
                year = item.year,
                temporadas = if item.temporadas == 1
                    then i18n.tr("1 Temporada")
                    elseif item.temporadas > 1 then string.format(i18n.tr("%d Temporadas"), item.temporadas)
                    else "",
                poster = Capas.caminho(item.capa_url),
                nota = if item.rating > 0 then string.format("%.1f/10", item.rating) else "",
                meias = Item.meias(item.rating),
                favorito = favorito,
                dica_favorito = i18n.t(if favorito then "ui.remover_dos_favoritos" else "ui.adicionar_aos_favoritos"),
                dica_assistido = i18n.t(if assistido then "ui.marcar_como_nao_visto" else "ui.marcar_como_visto"),
                assistido = assistido,
                escuro = assistido and a.assistidos_modo == "escurecer" and not na_aba,
                barra = barra,
            })
        end
    end
    ctx.grade = json.array(saida)
    ctx.grade_contagem = if ctx.genero == "" and ctx.grade_total > 0 then ` ({ctx.grade_total})` else ""
end
M.publicar = publicar

local function pedir_capas(novos: { Item.Item }): ()
    for _, item in novos do
        Capas.pedir(item.capa_url, item.uid, "capa")
    end
end

-- As listas locais não precisam de rede.
local function mostrar_local(): ()
    if ctx.aba == "assistidos" and ctx.recorte == "andamento" then
        itens = {}
        for _, entrada in Historico.em_andamento(Reproducao.historico()) do
            local origem = entrada.item or Item.novo({ uid = entrada.key, title = entrada.title })
            local item = Item.novo(origem :: any)
            -- Aqui cada cartão é uma mídia: dois episódios são dois cartões.
            item.uid, item.id, item.title = `hist:{entrada.key}`, entrada.key, entrada.title
            item.year = `{Historico.tempo(entrada.position)} / {Historico.tempo(entrada.duration)}`
            item.assistido = false
            table.insert(itens, item)
        end
        itens = Listas.filtrar(itens, "", ctx.query)
    else
        local campo = if ctx.aba == "favoritos" then "favorito" else "assistido"
        itens = Listas.filtrar(Marcas.lista(campo), ctx.tipo, ctx.query)
        if ctx.aba == "favoritos" then
            itens = Listas.ordenar(itens, ctx.ordem_local)
        end
    end
    ctx.grade_carregando = false
    ctx.grade_erro = ""
    ctx.grade_mais = false
    ctx.grade_total = #itens
    pedir_capas(itens)
    publicar()
end

local function pedir_pagina(alvo: number): ({ Item.Item }?, number, string)
    if ctx.fonte == "jf" then
        local caminho = Jellyfin.busca(Conta.usuario(), ctx.query, ctx.aba, ctx.genero, ctx.ordem, alvo)
        local res = Conta.pedir(caminho)
        if not res.ok then
            return nil, 0, `{i18n.tr("Não consegui falar com o Jellyfin:")} {res.error}`
        end
        local novos, total = Jellyfin.ler_busca(res.body, Conta.base())
        return novos, total, i18n.tr("O Jellyfin devolveu uma resposta inesperada.")
    end
    local url = Archive.url_busca(ctx.query, ctx.aba, ctx.genero, ctx.ordem, alvo)
    local res = fetch(url, { timeout = 30000, max_redirects = 3 })
    if not res.ok then
        return nil, 0, `{i18n.tr("Não consegui falar com o Internet Archive:")} {res.error}`
    end
    local novos, total = Archive.ler_busca(res.body, ctx.aba)
    return novos, total, i18n.tr("O Internet Archive devolveu uma resposta inesperada.")
end

local function buscar(minha: number, alvo: number): ()
    local novos, total, erro = pedir_pagina(alvo)
    if minha ~= rodada then
        return
    end
    ctx.grade_carregando = false
    if not novos then
        ctx.grade_erro = erro
        return
    end
    if alvo == 1 then
        itens = {}
    end
    pagina = alvo
    for _, item in novos do
        table.insert(itens, item)
    end
    ctx.grade_total = total
    ctx.grade_mais = alvo * Archive.por_pagina < total
    pedir_capas(novos)
    publicar()
end

-- `on_change` não pode suspender (o motor descarta a ação repetida enquanto ela
-- roda, e as teclas se perderiam): a busca sai num temporizador, que também
-- junta as teclas digitadas em sequência.
function M.recarregar(espera: number): ()
    rodada += 1
    local minha = rodada
    if ctx.aba == "biblioteca" then
        return
    end
    if not da_rede() then
        mostrar_local()
        return
    end
    ctx.grade_carregando = true
    ctx.grade_erro = ""
    after(espera, function(): ()
        if minha == rodada then
            buscar(minha, 1)
        end
    end)
end

local function carregar_generos(): ()
    if not da_rede() then
        return
    end
    if ctx.fonte ~= "jf" then
        ctx.generos = Archive.generos()
        return
    end
    ctx.generos = json.array({ { label = i18n.tr("Todos"), value = "" } })
    local aba = ctx.aba
    after(0, function(): ()
        local res = Conta.pedir(Jellyfin.caminho_generos(Conta.usuario(), aba))
        if res.ok and aba == ctx.aba and ctx.fonte == "jf" then
            ctx.generos = Jellyfin.ler_generos(res.body)
        end
    end)
end

--- Decide a fonte pela preferência e pela conta.
function M.escolher_fonte(): ()
    local preferida = Ajustes.ler().fonte
    ctx.fonte = if Conta.conectado() and preferida ~= "ia" then "jf" else "ia"
end

--- As opções dos seletores, no idioma atual.
function M.traduzir(): ()
    ctx.ordens = json.array({
        { label = i18n.tr("Populares"), value = "populares" },
        { label = i18n.tr("Adicionados há pouco"), value = "recentes" },
        { label = i18n.tr("Ano"), value = "ano" },
        { label = i18n.tr("Nome"), value = "nome" },
        { label = i18n.tr("Avaliação"), value = "nota" },
    })
    ctx.ordens_locais = json.array({
        { label = i18n.tr("Adicionados há pouco"), value = "adicionados" },
        { label = i18n.tr("Ano"), value = "ano" },
        { label = i18n.tr("Nome"), value = "nome" },
        { label = i18n.tr("Avaliação"), value = "nota" },
    })
    ctx.tipos = json.array({
        { label = i18n.tr("Tudo"), value = "" },
        { label = i18n.tr("Filmes"), value = "movie" },
        { label = i18n.tr("Séries"), value = "series" },
    })
    ctx.recortes = json.array({
        { label = i18n.tr("Itens Assistidos"), value = "assistidos" },
        { label = i18n.tr("Em andamento"), value = "andamento" },
    })
    ctx.fontes = json.array({
        { label = "Jellyfin", value = "jf" },
        { label = "Internet Archive", value = "ia" },
    })
    carregar_generos()
end

function M.dimensionar(): ()
    local escala = Ajustes.inteiro(Ajustes.ler().capa_tamanho, 50, 200, 100) / 100
    ctx.capa_l = math.floor(134 * escala)
    ctx.capa_a = math.floor(197 * escala)
    -- O cartão inteiro: a imagem, o título, o ano e os dois vãos entre eles.
    ctx.capa_cartao = ctx.capa_a + 40
end

function M.semear(): ()
    local a = Ajustes.ler()
    local salvos = if a.lembrar_filtros == "lembrar" then storage.get("filtros") else nil
    local filtros: any = if type(salvos) == "table" then salvos else {}
    ctx.query = ""
    ctx.genero = ""
    ctx.ordem = tostring(filtros.ordem or "populares")
    ctx.tipo = ""
    ctx.recorte = "assistidos"
    ctx.ordem_local = "adicionados"
    ctx.grade_contagem = ""
    ctx.generos = json.array({})
    ctx.grade = json.array({})
    ctx.grade_total = 0
    ctx.grade_mais = false
    ctx.grade_carregando = false
    ctx.grade_erro = ""
    ctx.busca_aberta = a.busca_aberta
    M.dimensionar()
    M.escolher_fonte()
    M.traduzir()
end

--- Troca de aba: o gênero de uma não existe na outra.
function M.trocar_aba(aba: string): ()
    ctx.aba = aba
    ctx.genero = ""
    ctx.tipo = ""
    itens = {}
    ctx.grade = json.array({})
    ctx.grade_mais = false
    ctx.grade_total = 0
    ctx.grade_contagem = ""
    carregar_generos()
    M.recarregar(0)
end

function M.achar(uid: string): Item.Item?
    for _, item in itens do
        if item.uid == uid then
            return item
        end
    end
    return nil
end

--- Uma marca mudou: `uid` vazio é a lista inteira.
function M.ao_marcar(uid: string, campo: string, valor: boolean): ()
    if not da_rede() then
        mostrar_local()
        return
    end
    local item = M.achar(uid)
    if item then
        (item :: any)[campo] = valor
    end
    publicar()
end

function set_busca(): ()
    M.recarregar(400)
end

function abrir_busca(): ()
    ctx.busca_aberta = true
end

function fechar_busca(): ()
    ctx.busca_aberta = Ajustes.ler().busca_aberta
    if ctx.query ~= "" then
        ctx.query = ""
        M.recarregar(0)
    end
end

local function filtro(chave: string): (string) -> ()
    return function(valor: string): ()
        ctx[chave] = valor
        M.recarregar(0)
    end
end

-- O que cada menu da barra faz com a escolha.
M.filtros = {
    genero = filtro("genero"),
    tipo = filtro("tipo"),
    recorte = filtro("recorte"),
    ordem_local = filtro("ordem_local"),
    ordem = function(valor: string): ()
        storage.set("filtros", { ordem = valor })
        filtro("ordem")(valor)
    end,
    fonte = function(valor: string): ()
        ctx.fonte = valor
        ctx.genero = ""
        carregar_generos()
        M.recarregar(0)
    end,
}

function tentar_de_novo(): ()
    M.recarregar(0)
end

function carregar_mais(): ()
    if ctx.grade_carregando then
        return
    end
    ctx.grade_carregando = true
    ctx.grade_erro = ""
    buscar(rodada, pagina + 1)
end

function alternar_favorito(uid: string): ()
    local item = M.achar(uid)
    if item and not string.match(uid, "^hist:") then
        Marcas.definir(item, "favorito", not (item.favorito or Marcas.tem(uid, "favorito")))
    end
end

function alternar_assistido(uid: string): ()
    -- Em "Em andamento", o olho tira da lista.
    local key = string.match(uid, "^hist:(.+)$")
    if key then
        Reproducao.esquecer(key)
        return
    end
    local item = M.achar(uid)
    if item then
        Marcas.definir(item, "assistido", not (item.assistido or Marcas.tem(uid, "assistido")))
    end
end

Capas.ao_recolher = publicar

M.fechar_busca = fechar_busca
M.mostrar_local = mostrar_local

return M
