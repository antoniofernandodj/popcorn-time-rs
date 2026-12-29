--!strict
-- A grade de capas: a busca nas fontes e as listas guardadas aqui.

local Ajustes = require("../models/ajustes")
local ApiServers = require("../models/api_servers")
local Capas = require("capas")
local Historico = require("../models/historico")
local Item = require("../models/item")
local Listas = require("../models/listas")
local Marcas = require("marcas")
local Popcorn = require("../models/popcorn")
local Reproducao = require("reproducao")
local Stores = require("../stores")
local Tela = require("../models/tela")

local M = {}

-- Cresce a cada busca: uma resposta atrasada não sobrescreve a mais nova.
local rodada = 0
-- O pedido em voo: a busca nova cancela a de antes.
local pedido: AbortController? = nil
local pagina = 1
local itens: { Item.Item } = {}

-- Uma página inteira deles: a que chega ocupa o mesmo espaço, e a rolagem não
-- pula.
local ESQUELETOS: { any } = {}
for i = 1, Popcorn.por_pagina do
    ESQUELETOS[i] = { id = `esqueleto:{i}` }
end

local function carregando(sim: boolean): ()
    Stores.grade.set({
        carregando = sim,
        esqueletos = json.array(if sim then ESQUELETOS else {}),
    })
end

local LOCAIS: { [string]: boolean } = { favoritos = true, assistidos = true }

local function da_rede(): boolean
    return not LOCAIS[Stores.navegacao.aba]
        and Stores.navegacao.aba ~= "biblioteca"
end

local function publicar(): ()
    local a = Ajustes.ler()
    local saida: { Tela.Cartao } = {}
    for _, item in itens do
        local assistido = item.assistido or Marcas.tem(item.uid, "assistido")
        local na_aba = Stores.navegacao.aba == "assistidos"
        if not (assistido and a.assistidos_modo == "ocultar" and da_rede()) then
            local andamento = na_aba and Stores.filtros.recorte == "andamento"
            local favorito = item.favorito or Marcas.tem(item.uid, "favorito")
            table.insert(saida, {
                uid = item.uid,
                title = Item.cortar(
                    Item.titulo(item, a.titulos),
                    Stores.grade.capa_l
                ),
                year = item.year,
                temporadas = if item.temporadas == 1
                    then i18n.tr("1 Temporada")
                    elseif item.temporadas > 1 then string.format(
                        i18n.tr("%d Temporadas"),
                        item.temporadas
                    )
                    else "",
                poster = Capas.caminho(item.capa_url),
                nota = if item.rating > 0
                    then string.format("%.1f/10", item.rating)
                    else "",
                meias = Item.meias(item.rating),
                favorito = favorito,
                dica_favorito = i18n.t(
                    if favorito
                        then "ui.remover_dos_favoritos"
                        else "ui.adicionar_aos_favoritos"
                ),
                dica_assistido = i18n.t(
                    if assistido
                        then "ui.marcar_como_nao_visto"
                        else "ui.marcar_como_visto"
                ),
                assistido = assistido,
                escuro = if assistido and not na_aba
                    then a.assistidos_modo == "escurecer"
                    else false,
                andamento = andamento,
                barra = Tela.barra(
                    if andamento
                        then Historico.porcento(
                            Historico.achar(Reproducao.historico(), item.id)
                        )
                        else 0
                ),
            })
        end
    end
    Stores.grade.set("cartoes", json.array(saida))
    Stores.grade.set(
        "contagem",
        if Stores.filtros.genero == "" and Stores.grade.total > 0
            then ` ({Stores.grade.total})`
            else ""
    )
end
M.publicar = publicar

local function pedir_capas(novos: { Item.Item }): ()
    for _, item in novos do
        Capas.pedir(item.capa_url, item.uid, "capa")
    end
end

-- As listas locais não precisam de rede.
local function mostrar_local(): ()
    if
        Stores.navegacao.aba == "assistidos"
        and Stores.filtros.recorte == "andamento"
    then
        itens = {}
        for _, entrada in Historico.em_andamento(Reproducao.historico()) do
            local origem = entrada.item
                or Item.novo({ uid = entrada.key, title = entrada.title })
            local item = Item.novo(origem :: any)
            -- Aqui cada cartão é uma mídia: dois episódios são dois cartões.
            item.uid, item.id, item.title =
                `hist:{entrada.key}`, entrada.key, entrada.title
            -- O título da entrada traz o episódio; o original do item, não.
            item.original = ""
            item.year = `{Historico.tempo(entrada.position)} / {Historico.tempo(
                entrada.duration
            )}`
            item.assistido = false
            table.insert(itens, item)
        end
        itens = Listas.filtrar(itens, "", Stores.filtros.query)
    else
        local campo = if Stores.navegacao.aba == "favoritos"
            then "favorito"
            else "assistido"
        itens = Listas.filtrar(
            Marcas.lista(campo),
            Stores.filtros.tipo,
            Stores.filtros.query
        )
        if Stores.navegacao.aba == "favoritos" then
            itens = Listas.ordenar(itens, Stores.filtros.ordem_local)
        end
    end
    carregando(false)
    Stores.grade.set({
        erro = "",
        mais = false,
        total = #itens,
    })
    pedir_capas(itens)
    publicar()
end

local function pedir_pagina(alvo: number): ({ Item.Item }?, number, string)
    local caminho = Popcorn.caminho_pagina(
        Stores.navegacao.aba,
        alvo,
        Stores.filtros.query,
        Stores.filtros.genero,
        Stores.filtros.ordem,
        i18n.locale()
    )
    local sinal = abort_controller()
    pedido = sinal
    local res = ApiServers.pedir(Stores.navegacao.aba, caminho, sinal)
    if not res.ok then
        return nil,
            0,
            `{i18n.tr("Não consegui falar com o servidor:")} {res.error}`
    end
    local novos = Popcorn.ler_pagina(res.body, Stores.navegacao.aba)
    return novos, 0, i18n.tr("O servidor devolveu uma resposta inesperada.")
end

--- Os que a grade ainda não tem. Cada página sai de um servidor sorteado, e a
--- ordem deles anda entre um pedido e outro: o mesmo título volta.
function M.ineditos(atuais: { Item.Item }, novos: { Item.Item }): { Item.Item }
    local vistos: { [string]: boolean } = {}
    for _, item in atuais do
        vistos[item.uid] = true
    end
    local saida: { Item.Item } = {}
    for _, item in novos do
        if not vistos[item.uid] then
            vistos[item.uid] = true
            table.insert(saida, item)
        end
    end
    return saida
end

local function buscar(minha: number, alvo: number): ()
    local novos, total, erro = pedir_pagina(alvo)
    if minha ~= rodada then
        return
    end
    carregando(false)
    if not novos then
        Stores.grade.set("erro", erro)
        return
    end
    if alvo == 1 then
        itens = {}
        Stores.grade.set("total", 0)
    end
    pagina = alvo
    local ineditos = M.ineditos(itens, novos)
    for _, item in ineditos do
        table.insert(itens, item)
    end
    Stores.grade.set({
        total = Stores.grade.total + #ineditos,
        -- Uma página só de repetidos é o fim: a grade pede a próxima sozinha,
        -- e um servidor que devolve sempre a última não pode prendê-la nisso.
        mais = #ineditos > 0 and (if total > 0
            then alvo * Popcorn.por_pagina < total
            else #novos >= Popcorn.por_pagina),
    })
    pedir_capas(ineditos)
    publicar()
end

-- `on_change` não pode suspender (o motor descarta a ação repetida enquanto ela
-- roda, e as teclas se perderiam): a busca sai num temporizador, que também
-- junta as teclas digitadas em sequência.
function M.recarregar(espera: number): ()
    if pedido then
        pedido:abort()
        pedido = nil
    end
    rodada += 1
    local minha = rodada
    if Stores.navegacao.aba == "biblioteca" then
        return
    end
    if not da_rede() then
        mostrar_local()
        return
    end
    -- A lista de antes responde a outro filtro: os esqueletos entram no lugar.
    itens = {}
    Stores.grade.set({
        total = 0,
        mais = false,
        erro = "",
    })
    carregando(true)
    publicar()
    after(espera, function(): ()
        if minha == rodada then
            buscar(minha, 1)
        end
    end)
end

--- As opções dos seletores, no idioma atual.
function M.traduzir(): ()
    -- O menu de gêneros até os da aba chegarem (`filtros.gv`).
    Stores.opcoes.set({
        sem_generos = json.array({ { label = i18n.tr("Todos"), value = "" } }),
        ordens = json.array({
            { label = i18n.tr("Populares"), value = "populares" },
            { label = i18n.tr("Adicionados há pouco"), value = "recentes" },
            { label = i18n.tr("Ano"), value = "ano" },
            { label = i18n.tr("Nome"), value = "nome" },
            { label = i18n.tr("Avaliação"), value = "nota" },
        }),
        ordens_locais = json.array({
            { label = i18n.tr("Adicionados há pouco"), value = "adicionados" },
            { label = i18n.tr("Ano"), value = "ano" },
            { label = i18n.tr("Nome"), value = "nome" },
            { label = i18n.tr("Avaliação"), value = "nota" },
        }),
        tipos = json.array({
            { label = i18n.tr("Tudo"), value = "" },
            { label = i18n.tr("Filmes"), value = "movie" },
            { label = i18n.tr("Séries"), value = "series" },
        }),
        recortes = json.array({
            { label = i18n.tr("Itens Assistidos"), value = "assistidos" },
            { label = i18n.tr("Em andamento"), value = "andamento" },
        }),
    })
end

-- No celular as capas dividem a largura toda. O recuo da `.grade` e o vão entre
-- as `.capas` são os do `app.gss`.
local RECUO, VAO = 20, 8

--- A largura da capa: a da preferência ou, no celular, a que enche a linha.
function M.largura_da_capa(escala: number): number
    local base = math.floor(134 * escala)
    if not media.is("celular") then
        return base
    end
    local util = media.width - RECUO
    -- Um pouco menor que a do desktop: três por linha a partir de 360 px.
    local alvo = base * 0.8
    local colunas = math.max(1, math.floor((util + VAO) / (alvo + VAO)))
    return math.floor((util - VAO * (colunas - 1)) / colunas)
end

local largura_medida = 0

function M.dimensionar(): ()
    local escala = Ajustes.inteiro(Ajustes.ler().capa_tamanho, 50, 200, 100)
        / 100
    largura_medida = media.width
    local largura = M.largura_da_capa(escala)
    local altura = math.floor(largura * 197 / 134)
    Stores.grade.set({
        capa_l = largura,
        capa_a = altura,
        -- O cartão inteiro: a imagem, o título, o ano e os vãos entre eles.
        capa_cartao = altura + 40,
    })
end

--- O motor não avisa quando a janela muda de tamanho ou o celular gira.
function M.acompanhar(): ()
    if media.width == largura_medida then
        return
    end
    local antes = Stores.grade.capa_l
    M.dimensionar()
    if Stores.grade.capa_l ~= antes then
        publicar()
    end
end

function M.semear(): ()
    local a = Ajustes.ler()
    local salvos = if a.lembrar_filtros == "lembrar"
        then storage.get("filtros")
        else nil
    local filtros: any = if type(salvos) == "table" then salvos else {}
    Stores.filtros.reset()
    Stores.filtros.set({
        ordem = tostring(filtros.ordem or "populares"),
        busca_aberta = a.busca_aberta,
    })
    Stores.grade.reset()
    M.dimensionar()
    M.traduzir()
end

--- Troca de aba: o gênero de uma não existe na outra.
function M.trocar_aba(aba: string): ()
    Stores.navegacao.set("aba", aba)
    Stores.filtros.set({
        genero = "",
        tipo = "",
    })
    itens = {}
    Stores.grade.set({
        cartoes = json.array({} :: { Tela.Cartao }),
        mais = false,
        total = 0,
        contagem = "",
    })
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

--- O texto da busca mudou.
function M.buscar(): ()
    M.recarregar(400)
end

function M.abrir_busca(): ()
    Stores.filtros.set("busca_aberta", true)
end

--- `false` se já estava fechada, ou sempre aberta (Configurações) e vazia.
function M.fechar_busca(): boolean
    local sempre = Ajustes.ler().busca_aberta
    local mudou = Stores.filtros.busca_aberta ~= sempre
    Stores.filtros.set("busca_aberta", sempre)
    if Stores.filtros.query ~= "" then
        Stores.filtros.set("query", "")
        M.recarregar(0)
        mudou = true
    end
    return mudou
end

local function filtro(campo: string): (string) -> ()
    return function(valor: string): ()
        Stores.filtros.set(campo, valor)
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
}

--- A rolagem chegou perto do fim. A busca sai num temporizador, como em
--- `recarregar`: presa no pedido, esta ação seria descartada na lista seguinte.
function M.carregar_mais(): ()
    if Stores.grade.carregando or not da_rede() then
        return
    end
    Stores.grade.set("erro", "")
    carregando(true)
    local minha = rodada
    after(0, function(): ()
        if minha == rodada then
            buscar(minha, pagina + 1)
        end
    end)
end

--- Só a página que falhou; o que já está na grade fica.
function M.tentar_de_novo(): ()
    if #itens > 0 then
        M.carregar_mais()
    else
        M.recarregar(0)
    end
end

function M.alternar_favorito(uid: string): ()
    local item = M.achar(uid)
    if item and not string.match(uid, "^hist:") then
        Marcas.definir(
            item,
            "favorito",
            not (item.favorito or Marcas.tem(uid, "favorito"))
        )
    end
end

function M.alternar_assistido(uid: string): ()
    -- Em "Em andamento", o olho tira da lista.
    local key = string.match(uid, "^hist:(.+)$")
    if key then
        Reproducao.esquecer(key)
        return
    end
    local item = M.achar(uid)
    if item then
        Marcas.definir(
            item,
            "assistido",
            not (item.assistido or Marcas.tem(uid, "assistido"))
        )
    end
end

Capas.ao_recolher = publicar

M.mostrar_local = mostrar_local

return M
