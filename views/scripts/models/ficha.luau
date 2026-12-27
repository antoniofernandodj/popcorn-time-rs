--!strict
-- A ficha de um título, no formato que as duas fontes devolvem.

export type Faixa = {
    label: string,
    -- Legenda: `faixa:<n>`, `jellyfin:<caminho>`, `url:<url>` ou `os:<arquivo>`.
    -- Áudio: `<n>`.
    value: string,
    -- Código ISO 639-2 (`por`), ou vazio.
    idioma: string,
}

export type Versao = {
    id: string,
    label: string,
    -- `jellyfin:<caminho>` ou uma URL.
    fonte: string,
    -- O que o gerenciador de downloads busca.
    download: string,
    arquivo: string,
    bytes: number,
    -- Só num torrent: o nome do vídeo dentro dele, ou vazio se a fonte não diz.
    torrent: string?,
    legendas: { Faixa },
    audios: { Faixa },
}

--- O que dá para tocar: um filme, ou um episódio.
export type Alvo = {
    id: string,
    -- Identidade no histórico.
    key: string,
    numero: string,
    temporada: string,
    -- `AAAA-MM-DD`, ou vazio.
    data: string,
    title: string,
    overview: string,
    -- Segundos em que o servidor diz que parou.
    posicao: number,
    duracao: number,
    assistido: boolean,
    versoes: { Versao },
}

export type Temporada = { id: string, label: string }

export type Ficha = {
    uid: string,
    id: string,
    fonte: string,
    tipo: string,
    title: string,
    original: string,
    year: string,
    duracao: string,
    generos: string,
    classificacao: string,
    -- `Continuing`/`Ended`, numa série do Jellyfin.
    situacao: string,
    rating: number,
    overview: string,
    imdb: string,
    trailer: string,
    capa_url: string,
    -- A capa em tamanho grande, só dos filmes.
    cartaz_url: string,
    fundo_url: string,
    favorito: boolean,
    assistido: boolean,
    alvos: { Alvo },
}

local IDIOMAS: { [string]: { string } } = {
    pt = { "por", "pt", "pob" },
    en = { "eng", "en" },
    es = { "spa", "es" },
    fr = { "fre", "fra", "fr" },
    de = { "ger", "deu", "de" },
    it = { "ita", "it" },
    ja = { "jpn", "ja" },
}

local Ficha = {}

--- O `value` da faixa no idioma preferido, ou nil.
function Ficha.preferida(faixas: { Faixa }, idioma: string): string?
    for _, codigo in IDIOMAS[idioma] or {} do
        for _, faixa in faixas do
            if faixa.idioma == codigo then
                return faixa.value
            end
        end
    end
    return nil
end

--- O episódio em que a ficha abre: o próximo não assistido, ou o primeiro.
function Ficha.inicial(alvos: { Alvo }, modo: string): Alvo?
    if modo == "proximo" then
        for _, alvo in alvos do
            if not alvo.assistido then
                return alvo
            end
        end
    end
    return alvos[1]
end

--- O que vem depois de `id` na mesma lista.
function Ficha.seguinte(alvos: { Alvo }, id: string): Alvo?
    for i, alvo in alvos do
        if alvo.id == id then
            return alvos[i + 1]
        end
    end
    return nil
end

return Ficha
