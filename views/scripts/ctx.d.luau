--!strict
-- GERADO POR `glacier check --tipos` — não edite à mão: a próxima geração
-- apaga.
--
-- O `ctx` é injetado pelo motor; este arquivo é o que o editor sabe sobre
-- ele. Cada chave vem de um `.luau` que a grava, de um
-- `props { prop(type = …) }` ou de um `state { … }` dos `.gv` da árvore.
-- A reserva `[string]: any`, no fim, deixa passar o que o scanner não
-- conheceu — tirá-la é o contrato fechado.
declare ctx: {
    -- gravadas por script
    achados_buscando: boolean,
    barra_tocando: number,
    busca_aberta: boolean,
    colecao_tipo: string,
    ficha_carregando: boolean,
    ficha_erro: string,
    genero: string,
    grade_contagem: string,
    grade_erro: string,
    grade_mais: boolean,
    grade_total: number,
    legendas_buscando: boolean,
    ordem_local: string,
    painel: string,
    player_usar: string,
    query: string,
    recorte: string,
    remoto_status: string,
    show_ficha: boolean,
    temporada: string,
    tipo: string,
    tocando: boolean,
    tocando_controles: boolean,
    tocando_pausado: boolean,
    tocando_tempo: string,
    tocando_titulo: string,
    torrent_source: string,
    -- props declaradas (`props { prop(type = …) }`)
    aba: string,
    abas: { { id: string, value: string, label: string } },
    achados: { { id: string, title: string, info: string } },
    altura: number,
    alvo: {
        tem: boolean,
        title: string,
        info: string,
        overview: string,
        retomar: string,
        onde: string,
        data: string,
    },
    campo: string,
    colecao: { { id: string, nome: string, fonte: string } },
    coracao: boolean,
    destaque: boolean,
    dica: string,
    episodios: {
        {
            id: string,
            numero: string,
            title: string,
            assistido: boolean,
            ativo: boolean,
            par: boolean,
        }
    },
    extra: string,
    ficha: {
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
    },
    grade: {
        {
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
            barra: string,
        }
    },
    idioma: string,
    item: {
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
        barra: string,
    },
    lado: number,
    largura: number,
    library: {
        {
            id: string,
            title: string,
            path: string,
            size: string,
            watched: boolean,
            status: string,
        }
    },
    ligada: boolean,
    ligado: boolean,
    meias: number,
    nome: string,
    nota: boolean,
    opcoes: { [any]: any },
    player: string,
    players: { { label: string, value: string } },
    rotulo: string,
    serie: boolean,
    temporadas: { { id: string, label: string } },
    torrents: {
        {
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
            videos: {
                {
                    index: number,
                    name: string,
                    size: string,
                    progress: number,
                }
            },
            barra: string,
        }
    },
    valor: string,
    versoes: { { id: string, label: string, dica: string, ativa: boolean } },
    -- lidas no markup, escritas por caminho nenhum que o scanner visse
    cfg_api_anime: any,
    cfg_api_filmes: any,
    cfg_api_series: any,
    cfg_baixar_max: any,
    cfg_botao_cache: any,
    cfg_colecao: any,
    cfg_enviar_max: any,
    cfg_os_chave: any,
    cfg_proxy: any,
    cfg_seedbox: any,
    festa: any,
    moldura: any,
    t: any,
    [string]: any,
}

-- 73 chave(s) em 60 vista(s) pelo scanner da árvore.

-- ── ViewModels ──────────────────────────────────────────────────────────────
-- O `vm` de cada `.vm.luau`: anote o parâmetro (`function(vm: NomeVm)`). Campo
-- de `store` é só leitura (grava-se pelo `Stores.x.set`), e lista ou objeto de
-- store chega ao `vm` como o JSON em texto. Prop sem tipo é `any`.

-- components/filtros.gv
export type ComponentsFiltrosVm = {
    chegaram: unknown,
    da_aba: {
        status: "loading" | "error" | "ready",
        data: { aba: string, lista: { { label: string, value: string } } }?,
        error: string,
        refreshing: boolean,
    },
    props: {
        aba: string,
        idioma: string,
    },
    reset: (self: ComponentsFiltrosVm, ...string) -> (),
    valid: (self: ComponentsFiltrosVm, ...string) -> boolean,
    reload: (self: ComponentsFiltrosVm, string) -> (),
}

-- components/stat_card.gv
export type ComponentsStatCardVm = {
    fixado: boolean,
    props: {
        rotulo: any,
        valor: any,
        destaque: boolean,
    },
    reset: (self: ComponentsStatCardVm, ...string) -> (),
    valid: (self: ComponentsStatCardVm, ...string) -> boolean,
}
