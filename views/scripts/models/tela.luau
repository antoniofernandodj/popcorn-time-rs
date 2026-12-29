--!strict
-- O que os handlers publicam e as telas leem. O `.gv` importa daqui (`type X
-- from`), então um campo que mude só de um lado é acusado: pelo `luau-lsp` em
-- quem publica, pelo `glacier check` em quem mostra.

--- Uma linha de um menu suspenso.
export type Opcao = { label: string, value: string }

--- A de uma faixa da ficha: `curto` é o que cabe no botão.
export type OpcaoDeFaixa = { label: string, value: string, curto: string }

--- `value` é para o menu do celular.
export type Aba = { id: string, value: string, label: string }

--- Um título da grade.
export type Cartao = {
    uid: string,
    title: string,
    year: string,
    temporadas: string,
    poster: string,
    nota: string,
    meias: number,
    favorito: boolean,
    assistido: boolean,
    dica_favorito: string,
    dica_assistido: string,
    escuro: boolean,
    -- A chave do contexto que a barra de progresso lê, ou vazio.
    barra: string,
}

export type Episodio = {
    id: string,
    numero: string,
    title: string,
    assistido: boolean,
    ativo: boolean,
    -- As linhas pares têm outro fundo.
    par: boolean,
}

export type VersaoDaTela = {
    id: string,
    label: string,
    dica: string,
    ativa: boolean,
}

--- O filme ou o episódio escolhido.
export type AlvoDaTela = {
    -- Se há o que tocar.
    tem: boolean,
    title: string,
    info: string,
    overview: string,
    retomar: string,
    onde: string,
    data: string,
}

--- O alto da ficha.
export type FichaDaTela = {
    title: string,
    meta: { string },
    meias: number,
    nota: string,
    overview: string,
    poster: string,
    cartaz: string,
    fundo: string,
    imdb: string,
    trailer: string,
    serie: boolean,
    favorito: boolean,
    assistido: boolean,
}

export type VideoDoTorrent = {
    index: number,
    name: string,
    size: string,
    progress: number,
}

--- Uma linha do Seedbox: o que `torrents.list()` devolve, mais a `barra`.
export type TorrentDaTela = {
    id: string,
    name: string,
    state: string,
    error: string,
    detail: string,
    path: string,
    progress: number,
    pending: boolean,
    paused: boolean,
    finished: boolean,
    videos: { VideoDoTorrent },
    barra: string,
}

return {}
