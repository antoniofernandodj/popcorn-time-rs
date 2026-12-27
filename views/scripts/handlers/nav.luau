--!strict
--!nolint FunctionUnused

local function ir(rota: string): ()
    ctx.view = rota
end

function ir_home(): ()
    ir("home")
end

function ir_catalogo(): ()
    ir("catalogo")
end

function ir_biblioteca(): ()
    ir("biblioteca")
end

function ir_torrents(): ()
    ir("torrents")
end

function ir_config(): ()
    ir("config")
end

function ir_sobre(): ()
    ir("sobre")
end

return {}
