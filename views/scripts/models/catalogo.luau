--!strict

export type Item = {
    id: string,
    title: string,
    year: number,
    kind: "movie" | "series",
    genre: string,
    rating: number,
    duration: string,
    description: string,
    color: string,
    source: string,
}

local items: { Item } = {
    {
        id = "aurora",
        title = "Aurora Boreal",
        year = 2024,
        kind = "movie",
        genre = "drama",
        rating = 8.1,
        duration = "1h 48m",
        description = "Uma fotógrafa volta à cidade onde cresceu e precisa decidir entre reconstruir o passado ou seguir adiante.",
        color = "#3B6FA8",
        source = "",
    },
    {
        id = "estacao",
        title = "Estação 7",
        year = 2025,
        kind = "series",
        genre = "suspense",
        rating = 7.6,
        duration = "2 temporadas",
        description = "Uma equipe científica isolada descobre que a estação guarda mais segredos do que experimentos.",
        color = "#7A4BA6",
        source = "",
    },
    {
        id = "silencio",
        title = "O Silêncio das Marés",
        year = 2023,
        kind = "movie",
        genre = "documentário",
        rating = 8.4,
        duration = "52m",
        description = "Registro sobre comunidades costeiras, mudanças climáticas e a memória guardada pelo oceano.",
        color = "#2E8B76",
        source = "",
    },
    {
        id = "constelacao",
        title = "Constelação Urbana",
        year = 2026,
        kind = "series",
        genre = "comédia",
        rating = 7.2,
        duration = "1 temporada",
        description = "Quatro amigos transformam uma oficina falida no ponto mais improvável — e vivo — da cidade.",
        color = "#B85C38",
        source = "",
    },
}

local Catalogo = {}

function Catalogo.listar(): { Item }
    local copy: { Item } = {}
    for _, item in items do
        table.insert(copy, table.clone(item))
    end
    return json.array(copy)
end

function Catalogo.categorias(): { any }
    local saida: { any } = {
        { label = "Tudo", value = "all" },
        { label = "Filmes", value = "movie" },
        { label = "Séries", value = "series" },
    }
    return json.array(saida)
end

function Catalogo.generos(): { string }
    return json.array({ "todos", "ação", "comédia", "documentário", "drama", "suspense" })
end

function Catalogo.por_id(id: string): Item?
    for _, item in items do
        if item.id == id then
            return table.clone(item)
        end
    end
    return nil
end

function Catalogo.filtrar(query: string, category: string, genre: string): { Item }
    local needle = string.lower((string.gsub(query, "%s+", "")))
    local cat = if category == "" then "all" else category
    local genero = string.lower(if genre == "" then "todos" else genre)
    local saida: { Item } = {}

    for _, item in items do
        local text = string.lower(`{item.title} {item.description} {item.genre} {item.year}`)
        local match_query = needle == "" or string.find(text, needle, 1, true) ~= nil
        local match_category = cat == "all" or item.kind == cat
        local match_genre = genero == "todos" or item.genre == genero

        if match_query and match_category and match_genre then
            table.insert(saida, table.clone(item))
        end
    end

    return json.array(saida)
end

function Catalogo.continuar(): { Item }
    local saida: { Item } = {}
    for index, item in items do
        if index <= 4 then
            table.insert(saida, table.clone(item))
        end
    end
    return json.array(saida)
end

return Catalogo
