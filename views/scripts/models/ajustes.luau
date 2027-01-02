--!strict
-- As configurações: os padrões, a leitura e a gravação. A tela liga cada campo
-- ao de mesmo nome em `Stores.ajustes`.

local SERVIDORES = table.concat({
    "https://fusme.link/",
    "https://jfper.link/",
    "https://uxert.link/",
    "https://yrkde.link/",
}, ",")

local PADROES: { [string]: any } = {
    -- Interface
    tema = "escuro",
    tela_inicial = "filmes",
    aba_filmes = true,
    aba_series = true,
    aba_anime = true,
    aba_favoritos = true,
    aba_assistidos = true,
    aba_biblioteca = true,
    mostrar_nota = true,
    favorito_sempre = false,
    abrir_seedbox = true,
    busca_aberta = false,
    lembrar_filtros = "padrao",
    assistidos_modo = "escurecer",
    serie_abre = "proximo",
    capa_tamanho = "100",
    transparencia = "media",
    moldura_nativa = false,
    sempre_visivel = false,
    bandeja = false,
    festejar = true,
    -- Idioma
    idioma = "pt-BR",
    titulos = "traduzido",
    -- Legendas
    legenda_idioma = "",
    -- A aparência, no formato do `subtitle_style` do `videoplayer`.
    legenda_estilo = json.object({}),
    -- Reprodução
    player = "vlc",
    audio_idioma = "",
    tela_cheia = false,
    proximo_auto = false,
    passthrough = false,
    -- Recursos
    colecao = true,
    seedbox = true,
    botao_cache = true,
    -- Controle remoto
    remoto = false,
    remoto_porta = "8008",
    remoto_usuario = "popcorn",
    remoto_senha = "",
    -- Servidores
    -- API Server(s): várias URLs separadas por vírgula. Uma é escolhida ao
    -- acaso e, se falhar, o app tenta a próxima.
    api_filmes = SERVIDORES,
    api_series = SERVIDORES,
    api_anime = SERVIDORES,
    api_auto_atualizar = false,
    -- Conexão
    torrents_ativos = "5",
    peers = "55",
    baixar_max = "",
    enviar_max = "",
    unidade = "KB/s",
    porta = "0",
    proxy = "",
    -- Pastas; vazio é a do sistema
    videos = "",
    downloads = "",
    cache = "",
    limpar_cache = false,
    apagar_ao_remover = "perguntar",
}

-- O que não sai num arquivo de backup.
local SEGREDOS = { "remoto_senha" }

local Ajustes = { padroes = PADROES }

local function salvos(): { [string]: any }
    local salvo = storage.get("ajustes")
    return if type(salvo) == "table" then salvo else {}
end

--- Tudo, com o padrão no que falta ou tem o tipo errado.
function Ajustes.ler(): { [string]: any }
    local salvo = salvos()
    local saida: { [string]: any } = {}
    for nome, padrao in PADROES do
        local valor = salvo[nome]
        saida[nome] = if type(valor) == type(padrao) then valor else padrao
    end
    local pastas = biblioteca.folders() :: { [string]: string }
    for _, nome in { "videos", "downloads", "cache" } do
        if saida[nome] == "" then
            saida[nome] = pastas[nome]
        end
    end
    if saida.player == "" then
        saida.player = PADROES.player
    end
    return saida
end

function Ajustes.gravar(nome: string, valor: any): ()
    if PADROES[nome] == nil then
        return
    end
    local salvo = salvos()
    salvo[nome] = valor
    storage.set("ajustes", salvo)
end

function Ajustes.restaurar(): ()
    storage.remove("ajustes")
end

--- Um número inteiro digitado, dentro da faixa; fora dela, `padrao`.
function Ajustes.inteiro(
    valor: any,
    minimo: number,
    maximo: number,
    padrao: number
): number
    local n = tonumber(valor)
    if not n or n ~= math.floor(n) or n < minimo or n > maximo then
        return padrao
    end
    return n
end

--- `500` + `KB/s` → bytes por segundo; vazio, zero ou lixo é sem limite.
function Ajustes.velocidade(valor: any, unidade: string): number
    local n = tonumber((string.gsub(tostring(valor), ",", ".")))
    if not n or n <= 0 then
        return 0
    end
    local fator = if unidade == "MB/s" then 1024 * 1024 else 1024
    return math.min(math.floor(n * fator), 4000000000)
end

--- Só o que o usuário mudou, sem senhas nem chaves.
function Ajustes.exportar(): { [string]: any }
    local saida: { [string]: any } = {}
    -- Um campo que o app já não usa pode ser uma senha antiga.
    for nome, valor in salvos() do
        if PADROES[nome] ~= nil and not table.find(SEGREDOS, nome) then
            saida[nome] = valor
        end
    end
    return saida
end

--- Aceita só campos conhecidos com o tipo certo.
function Ajustes.importar(dados: any): ()
    if type(dados) ~= "table" then
        return
    end
    local salvo = salvos()
    for nome, padrao in PADROES do
        if
            type(dados[nome]) == type(padrao) and not table.find(SEGREDOS, nome)
        then
            salvo[nome] = dados[nome]
        end
    end
    storage.set("ajustes", salvo)
end

return Ajustes
