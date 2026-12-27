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
    grade_carregando: boolean,
    grade_contagem: string,
    grade_erro: string,
    grade_mais: boolean,
    grade_total: number,
    jf_erro: string,
    jf_senha: string,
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
    destaque: boolean,
    -- lidas no markup, escritas por caminho nenhum que o scanner visse
    aba: any,
    cfg_api_anime: any,
    cfg_api_filmes: any,
    cfg_api_series: any,
    cfg_baixar_max: any,
    cfg_botao_cache: any,
    cfg_cache: any,
    cfg_colecao: any,
    cfg_downloads: any,
    cfg_enviar_max: any,
    cfg_os_chave: any,
    cfg_os_senha: any,
    cfg_os_usuario: any,
    cfg_peers: any,
    cfg_porta: any,
    cfg_proxy: any,
    cfg_remoto_porta: any,
    cfg_remoto_senha: any,
    cfg_remoto_usuario: any,
    cfg_seedbox: any,
    cfg_torrents_ativos: any,
    cfg_videos: any,
    festa: any,
    jf_conectado: any,
    moldura: any,
    t: any,
    [string]: any,
}

-- 57 chave(s) em 31 vista(s) pelo scanner da árvore.

-- ── ViewModels ──────────────────────────────────────────────────────────────
-- O `vm` de cada `.vm.luau`: anote o parâmetro (`function(vm: NomeVm)`). Campo
-- de `store` é só leitura (grava-se pelo `Stores.x.set`), e lista ou objeto de
-- store chega ao `vm` como o JSON em texto. Prop sem `type =` é `any`.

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
