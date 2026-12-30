--!strict
-- A tela de configurações. Cada mudança vale e é gravada na hora; o que depende
-- da abertura do app avisa.

local Ajustes = require("../models/ajustes")
local ApiServers = require("../models/api_servers")
local Capas = require("capas")
local CatalogoUI = require("catalogo")
local Colecao = require("../models/colecao")
local LegendasUI = require("legendas")
local Listas = require("../models/listas")
local Marcas = require("marcas")
local Reproducao = require("reproducao")
local Stores = require("../stores")
local Tela = require("../models/tela")

local M = {}

local function opcoes(pares: { { string } }): { Tela.Opcao }
    local saida: { Tela.Opcao } = {}
    for _, par in pares do
        table.insert(saida, { label = par[1], value = par[2] })
    end
    return json.array(saida)
end

-- O de dentro precisa da libmpv na máquina: sem ela, a linha diz o que falta.
local function players(): { Tela.Opcao }
    local saida = opcoes({ { "VLC", "vlc" }, { "mpv", "mpv" } })
    if media.platform ~= "android" then
        local serve, falta = video.available()
        table.insert(saida, 1, {
            label = i18n.tr("Dentro do app"),
            value = "dentro",
            falta = if serve then nil else tostring(falta),
        })
    end
    return saida
end

local function traduzir(): ()
    local tr = i18n.tr
    Stores.opcoes.set({
        op_tema = opcoes({
            { tr("Oficial - Escuro"), "escuro" },
            { tr("Oficial - Claro"), "claro" },
            { tr("Preto e amarelo"), "amarelo" },
            { "Flat UI", "flat" },
        }),
        op_tela = opcoes({
            { tr("Filmes"), "filmes" },
            { tr("Séries"), "series" },
            { "Anime", "anime" },
            { tr("Favoritos"), "favoritos" },
            { tr("Assistidos"), "assistidos" },
            { tr("Biblioteca"), "biblioteca" },
        }),
        op_assistidos = opcoes({
            { tr("Mostrar"), "mostrar" },
            { tr("Escurecer"), "escurecer" },
            { tr("Ocultar"), "ocultar" },
        }),
        op_filtros = opcoes({
            { tr("Padrão"), "padrao" },
            { tr("Lembrar os últimos"), "lembrar" },
        }),
        op_transparencia = opcoes({
            { tr("Alta"), "alta" },
            { tr("Média"), "media" },
            { tr("Baixa"), "baixa" },
        }),
        op_player = players(),
        op_colecao = opcoes({
            { tr("Filmes"), "filmes" },
            { tr("Séries"), "series" },
            { "Anime", "anime" },
        }),
        op_serie = opcoes({
            { tr("Próximo episódio"), "proximo" },
            { tr("Primeiro episódio"), "primeiro" },
        }),
        op_capa = opcoes({
            { "75%", "75" },
            { "100%", "100" },
            { "125%", "125" },
            { "150%", "150" },
            { "175%", "175" },
            { "200%", "200" },
        }),
        op_idioma = opcoes({
            { tr("O do sistema"), "" },
            { "Português (Brasil)", "pt-BR" },
            { "English", "en" },
        }),
        op_faixa = opcoes({
            { tr("Nenhum"), "" },
            { "Português", "pt" },
            { "English", "en" },
            { "Español", "es" },
            { "Français", "fr" },
            { "Deutsch", "de" },
            { "Italiano", "it" },
            { "日本語", "ja" },
        }),
        op_titulos = opcoes({
            { tr("Só o traduzido"), "traduzido" },
            { tr("Só o original"), "original" },
            { tr("Traduzido (original)"), "ambos" },
        }),
        op_unidade = opcoes({ { "KB/s", "KB/s" }, { "MB/s", "MB/s" } }),
        op_apagar = opcoes({
            { tr("Perguntar sempre"), "perguntar" },
            { tr("Sempre apagar"), "sempre" },
            { tr("Nunca apagar"), "nunca" },
        }),
    })
end

-- A moldura só muda na abertura, com a janela.
local semeado = false

function M.semear(): ()
    local a = Ajustes.ler()
    Stores.ajustes.set(a)
    if not semeado then
        semeado = true
        Stores.navegacao.set("moldura", a.moldura_nativa)
    end
    Stores.sistema.set({
        estado_remoto = "",
        banco = biblioteca.folders().data,
    })
    -- O `date` do motor é o do sistema: o gorro só aparece em dezembro.
    Stores.navegacao.set(
        "festa",
        a.festejar and string.sub(date.today(), 6, 7) == "12"
    )
    set_style(a.tema)
    traduzir()
end

-- O que o motor escolheu ao abrir, antes de qualquer preferência.
local idioma_do_sistema = "pt-BR"

local function valer_idioma(): ()
    local idioma = Ajustes.ler().idioma
    i18n.set_locale(if idioma ~= "" then idioma else idioma_do_sistema)
end

--- Antes de qualquer `i18n.tr`.
function M.aplicar_idioma(): ()
    idioma_do_sistema = i18n.locale()
    valer_idioma()
end

--- Falso enquanto o motor ainda sobe.
function M.aplicar_limites(): boolean
    local a = Ajustes.ler()
    local res = torrents.limits(
        Ajustes.velocidade(a.baixar_max, a.unidade),
        Ajustes.velocidade(a.enviar_max, a.unidade),
        Ajustes.inteiro(a.torrents_ativos, 0, 100, 5)
    )
    return res.ok
end

function M.aplicar_remoto(): ()
    local a = Ajustes.ler()
    if not a.remoto then
        remoto.stop()
        Stores.sistema.set("estado_remoto", "")
        return
    end
    local porta = Ajustes.inteiro(a.remoto_porta, 1024, 65535, 8008)
    local res = remoto.start(porta, a.remoto_usuario, a.remoto_senha)
    Stores.sistema.set(
        "estado_remoto",
        if res.ok then `http://{res.message}` else tostring(res.error)
    )
end

--- Com a atualização automática ligada, confere os servidores e põe os vivos
--- primeiro. Roda depois que a janela abre, para não segurar a primeira tela.
local atualizando = false
function M.aplicar_api_servers(): ()
    if atualizando or not Ajustes.ler().api_auto_atualizar then
        return
    end
    atualizando = true
    after(0, function(): ()
        local total = ApiServers.atualizar_tudo()
        atualizando = false
        if not Ajustes.ler().api_auto_atualizar then
            return
        end
        if total > 0 then
            local a = Ajustes.ler()
            for _, campo in { "api_filmes", "api_series", "api_anime" } do
                Stores.ajustes.set(campo, a[campo])
            end
        end
    end)
end

-- `nav` monta a barra; ele depende deste módulo, e não o contrário.
M.ao_mudar_abas = function(): () end
-- A ficha aberta por baixo das configurações.
M.ao_mudar_idioma = function(): () end
M.ao_mudar_titulos = function(): () end

local function abas(): ()
    M.ao_mudar_abas()
end

local function limites(): ()
    M.aplicar_limites()
end

local REINICIAR: { [string]: boolean } = {
    moldura_nativa = true,
    sempre_visivel = true,
    bandeja = true,
    porta = true,
    proxy = true,
    peers = true,
}

-- O que fazer depois de gravar cada campo; os ausentes valem no próximo uso.
local EFEITOS: { [string]: () -> () } = {
    tema = function(): ()
        set_style(Ajustes.ler().tema)
    end,
    idioma = function(): ()
        valer_idioma()
        traduzir()
        CatalogoUI.traduzir()
        CatalogoUI.recarregar(0)
        M.ao_mudar_abas()
        M.ao_mudar_idioma()
    end,
    aba_filmes = abas,
    aba_series = abas,
    aba_anime = abas,
    aba_favoritos = abas,
    aba_assistidos = abas,
    aba_biblioteca = abas,
    capa_tamanho = function(): ()
        CatalogoUI.dimensionar()
        CatalogoUI.publicar()
    end,
    mostrar_nota = CatalogoUI.publicar,
    assistidos_modo = CatalogoUI.publicar,
    titulos = function(): ()
        CatalogoUI.publicar()
        M.ao_mudar_titulos()
    end,
    busca_aberta = function(): ()
        Stores.filtros.set("busca_aberta", Ajustes.ler().busca_aberta)
    end,
    festejar = function(): ()
        Stores.navegacao.set(
            "festa",
            Ajustes.ler().festejar and string.sub(date.today(), 6, 7) == "12"
        )
    end,
    torrents_ativos = limites,
    baixar_max = limites,
    enviar_max = limites,
    unidade = limites,
    remoto = M.aplicar_remoto,
    remoto_porta = M.aplicar_remoto,
    remoto_usuario = M.aplicar_remoto,
    remoto_senha = M.aplicar_remoto,
    api_auto_atualizar = M.aplicar_api_servers,
    videos = Reproducao.carregar_biblioteca,
    downloads = Reproducao.carregar_biblioteca,
}

local rodada: { [string]: number } = {}

local function gravar(nome: string, valor: any, espera: number): ()
    Stores.ajustes.set(nome, valor)
    Ajustes.gravar(nome, valor)
    rodada[nome] = (rodada[nome] or 0) + 1
    local minha = rodada[nome]
    -- Num campo de texto, só depois da última tecla.
    after(espera, function(): ()
        if minha ~= rodada[nome] then
            return
        end
        if EFEITOS[nome] then
            EFEITOS[nome]()
        end
        if REINICIAR[nome] then
            toast({
                message = i18n.tr("Vale a partir da próxima abertura do app."),
                kind = "info",
            })
        end
    end)
end

--- De um menu suspenso.
M.definir = function(nome: string, valor: string): ()
    gravar(nome, valor, 0)
end

--- De uma caixa de marcar.
function M.alternar(nome: string): ()
    gravar(nome, Stores.ajustes[nome] ~= true, 0)
end

--- De um campo de texto, que já gravou no store.
function M.digitar(nome: string): ()
    gravar(nome, tostring(Stores.ajustes[nome]), 900)
end

--- A aparência da legenda, que o painel já gravou no store.
function M.guardar_estilo(): ()
    gravar("legenda_estilo", Stores.ajustes.legenda_estilo, 300)
end

function M.escolher_pasta(nome: string): ()
    local pasta = pick_folder({ title = i18n.tr("Escolha a pasta") })
    if pasta then
        gravar(nome, pasta, 0)
    end
end

function M.abrir_pasta(nome: string): ()
    local pasta = if nome == "banco"
        then biblioteca.folders().data
        else Ajustes.ler()[nome]
    local res = biblioteca.open_folder(pasta)
    if not res.ok then
        toast({ message = tostring(res.error), kind = "error" })
    end
end

function M.limpar_cache(): ()
    local res = imagens.clear(Ajustes.ler().cache)
    Capas.esquecer()
    CatalogoUI.recarregar(0)
    toast({
        message = if res.ok
            then i18n.tr("Cache limpo")
            else tostring(res.error),
        kind = if res.ok then "success" else "error",
    })
end

function M.exportar_dados(): ()
    local destino = save_file({
        title = i18n.tr("Exportar os dados"),
        default_name = "popcorn-time-rs.json",
        filters = { { name = "JSON", extensions = { "json" } } },
    })
    if not destino then
        return
    end
    local ok, erro = write_file(
        destino,
        json.encode({
            app = "popcorn-time-rs",
            versao = 1,
            ajustes = json.object(Ajustes.exportar()),
            favoritos = json.array(Marcas.lista("favorito")),
            assistidos = json.array(Marcas.lista("assistido")),
            episodios = json.array(Marcas.episodios()),
            historico = json.array(Reproducao.historico()),
            colecao = json.array(Colecao.ler()),
        })
    )
    toast({
        message = if ok
            then i18n.tr("Dados exportados, sem senhas")
            else tostring(erro),
        kind = if ok then "success" else "error",
    })
end

function M.importar_dados(): ()
    local origem = open_file({
        title = i18n.tr("Importar os dados"),
        filters = { { name = "JSON", extensions = { "json" } } },
    })
    local texto = if origem then read_file(origem) else nil
    if not texto then
        return
    end
    local ok, dados = pcall(json.decode, texto)
    if not ok or type(dados) ~= "table" or dados.app ~= "popcorn-time-rs" then
        toast({
            message = i18n.tr("Este arquivo não é uma exportação do app."),
            kind = "error",
        })
        return
    end
    local certeza = confirm({
        title = i18n.tr("Importar os dados?"),
        message = i18n.tr(
            "Favoritos, assistidos, histórico, coleção e configurações "
                .. "serão substituídos."
        ),
    })
    if not certeza then
        return
    end
    Ajustes.importar(dados.ajustes)
    for _, nome in
        { "favoritos", "assistidos", "episodios", "historico", "colecao" }
    do
        if type(dados[nome]) == "table" then
            storage.set(nome, json.array(dados[nome]))
        end
    end
    -- Passa pelos leitores, que descartam o que não tem o formato certo.
    for _, nome in { "favoritos", "assistidos" } do
        Listas.gravar(nome, Listas.ler(nome))
    end
    M.ao_restaurar()
    toast({ message = i18n.tr("Dados importados"), kind = "success" })
end

-- O app inteiro precisa se reler.
M.ao_restaurar = function(): () end

local function confirmar(titulo: string): boolean
    return confirm({
        title = titulo,
        message = i18n.tr("Não dá para desfazer."),
    })
end

function M.limpar_favoritos(): ()
    if confirmar(i18n.tr("Limpar os favoritos deste app?")) then
        Marcas.limpar("favorito")
    end
end

function M.limpar_assistidos(): ()
    if confirmar(i18n.tr("Limpar os assistidos e o histórico deste app?")) then
        Marcas.limpar("assistido")
        Reproducao.limpar()
    end
end

function M.restaurar_ajustes(): ()
    if confirmar(i18n.tr("Voltar às configurações iniciais?")) then
        Ajustes.restaurar()
        M.ao_restaurar()
    end
end

function M.redefinir_tudo(): ()
    if
        not confirmar(
            i18n.tr(
                "Apagar configurações, favoritos, histórico e coleção?"
            )
        )
    then
        return
    end
    for _, nome in
        {
            "ajustes",
            "favoritos",
            "assistidos",
            "episodios",
            "historico",
            "colecao",
            "filtros",
            "trafego",
            "volume",
        }
    do
        storage.remove(nome)
    end
    LegendasUI.esquecer_tudo()
    M.ao_restaurar()
end

return M
