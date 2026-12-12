local run = require "game.run"
local M = {}
local VERSION = 3
local VERSION_2_STAGES = { 1, 3, 4 }

local function path(index)
    return sys.get_save_file("the_magic", "courtyard_" .. index)
end

local function restore(saved)
    if saved.version == VERSION then return run.restore(saved.run) end
    if saved.version ~= 2 or type(saved.run) ~= "table" then return nil end

    local data = saved.run
    for _, key in ipairs({ "progress", "checkpoint" }) do
        local progress = data[key]
        if type(progress) ~= "table" or not VERSION_2_STAGES[progress.stage] then return nil end
        progress.stage = VERSION_2_STAGES[progress.stage]
    end
    return run.restore(data)
end

local function settings_path()
    return sys.get_save_file("the_magic", "settings")
end

function M.load_settings()
    local ok, saved = pcall(sys.load, settings_path())
    saved = ok and type(saved) == "table" and saved or {}
    local function volume(value)
        if type(value) ~= "number" or value ~= value then return 1 end
        return math.max(0, math.min(1, value))
    end
    return { music = volume(saved.music), sfx = volume(saved.sfx) }
end

function M.save_settings(settings)
    pcall(sys.save, settings_path(), settings)
end

function M.open()
    local store = { generation = 0, index = 2 }
    for index = 1, 2 do
        local ok, saved = pcall(sys.load, path(index))
        if ok and type(saved) == "table"
            and type(saved.generation) == "number" and saved.generation > store.generation then
            local state = restore(saved)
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
