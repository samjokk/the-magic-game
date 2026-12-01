local run = require "game.run"
local M = {}
local VERSION = 2

local function path(index)
    return sys.get_save_file("the_magic", "courtyard_" .. index)
end

function M.open()
    local store = { generation = 0, index = 2 }
    for index = 1, 2 do
        local ok, saved = pcall(sys.load, path(index))
        if ok and type(saved) == "table" and saved.version == VERSION
            and type(saved.generation) == "number" and saved.generation > store.generation then
            local state = run.restore(saved.run)
            if state then
                store.generation, store.index, store.saved = saved.generation, index, state
            end
        end
    end
    return store
end

function M.write(store, state)
    local data = run.snapshot(state)
    local generation, index = store.generation + 1, 3 - store.index
    local ok, written = pcall(sys.save, path(index), {
        version = VERSION, generation = generation, run = data,
    })
    if ok and written then
        store.generation, store.index, store.saved = generation, index, data
        return true
    end
    return false
end

return M
