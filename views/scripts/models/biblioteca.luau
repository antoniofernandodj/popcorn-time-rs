--!strict

export type Item = {
    id: string,
    title: string,
    path: string,
    watched: boolean,
    position: number,
}

local Library = {}

function Library.listar(): { Item }
    return json.array({
        {
            id = "local-1",
            title = "Aurora Boreal — corte de trabalho",
            path = "/home/antonio/Videos/aurora-boreal.mp4",
            watched = false,
            position = 18,
        },
        {
            id = "local-2",
            title = "O Silêncio das Marés",
            path = "/home/antonio/Videos/silencio-das-mares.mkv",
            watched = true,
            position = 100,
        },
    })
end

return Library
