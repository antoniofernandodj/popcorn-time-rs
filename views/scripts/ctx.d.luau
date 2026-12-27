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
    category: string,
    genre: string,
    library_path: string,
    player_command: string,
    query: string,
    show_detail: boolean,
    torrent_command: string,
    torrent_source: string,
    torrent_status: string,
    view: string,
    -- props declaradas (`props { prop(type = …) }`)
    ativo: boolean,
    destaque: boolean,
    -- lidas no markup, escritas por caminho nenhum que o scanner visse
    catalogo_count: any,
    categories: any,
    genres: any,
    [string]: any,
}

-- 15 chave(s) em 12 vista(s) pelo scanner da árvore.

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
