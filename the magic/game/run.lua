local levels = require "game.levels"
local M = {}
local IRRIGATION_GATE_DELAY = 0.9
local IRRIGATION_PLATE_RADIUS = 21

M.spells = {
    bolt = { name = "Магический снаряд", icon = "bolt", damage = 20, cooldown = 0 },
    ice = { name = "Ледяная волна", icon = "ice", damage = 30, cooldown = 10 },
    chain = { name = "Цепная молния", icon = "chain", damage = 24, cooldown = 0 },
    ring = { name = "Огненное кольцо", icon = "ring", damage = 28, cooldown = 0 },
}
M.spell_order = { "bolt", "ice", "chain", "ring" }
M.artifacts = {
    amulet = { name = "Амулет ученика", effect = "−15% входящего урона", icon = "amulet" },
    conductor = { name = "Кольцо проводника", effect = "+15% урона заклинаний", icon = "conductor" },
}
M.artifact_order = { "amulet", "conductor" }
M.foes = {
    mob = { hp = 40, reach = 33, area = 43, windup = 0.38, rest = 0.72, sight = 180, speed = 73, slowed = 34, damage = 14 },
    archer = { hp = 48, reach = 340, windup = 0.75, rest = 1.3 },
    guard = { hp = 160, reach = 50, area = 72, windup = 0.9, rest = 1.4, sight = 220, speed = 50, slowed = 24, damage = 22,
        ward = { reach = 120, area = 128, windup = 1.1, rest = 1.6, sight = 0, damage = 18, burst = true } },
    crystal = { hp = 30 },
}

function M.foe(spawn)
    return M.foes[spawn.kind or "mob"]
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end

local function distance(x, y)
    return math.sqrt(x * x + y * y)
end

local function unit(x, y)
    local length = distance(x, y)
    if length < 0.001 then return 0, 0 end
    return x / length, y / length
end

local function clamp(value, low, high)
    return math.min(high, math.max(low, value))
end

local function tick(timer, dt)
    if timer <= dt + 0.000001 then return 0 end
    return timer - dt
end

local function touches(rect, x, y, radius)
    local dx = x - clamp(x, rect.x, rect.x + rect.w)
    local dy = y - clamp(y, rect.y, rect.y + rect.h)
    return dx * dx + dy * dy <= radius * radius
end

local function hits(rects, x, y, radius)
    for _, rect in ipairs(rects) do
        if touches(rect, x, y, radius) then return true end
    end
    return false
end

function M.irrigation_open(state)
    local irrigation = state.irrigation
    return irrigation and irrigation.bloom_at and state.time - irrigation.bloom_at >= IRRIGATION_GATE_DELAY
end

local function slabs(level)
    return level.slabs or {}
end

function M.slab(state, index)
    local since = state.time - state.slabs[index]
    if slabs(M.level(state))[index].fake then return since < 3 and "gone" or "solid" end
    if since < 1 then return "crumbling" end
    return since < 4 and "gone" or "solid"
end

local function on_slab(state, level, x, y)
    for i, slab in ipairs(slabs(level)) do
        if M.slab(state, i) ~= "gone" and touches(slab, x, y, 0) then return true end
    end
    return false
end

local function wall_hit(state, level, x, y, radius)
    return hits(level.walls, x, y, radius)
        or (level.irrigation and not M.irrigation_open(state) and touches(level.irrigation.gate, x, y, radius))
end

local function allowed(state, level, x, y, radius, dashing)
    return x >= level.left + radius and x <= level.right - radius
        and y >= level.bottom + radius and y <= level.top - radius
        and not wall_hit(state, level, x, y, radius)
        and (dashing or not hits(level.gaps, x, y, radius) or on_slab(state, level, x, y))
end

local function move(state, level, actor, dx, dy, radius, dashing)
    if allowed(state, level, actor.x + dx, actor.y, radius, dashing) then actor.x = actor.x + dx end
    if allowed(state, level, actor.x, actor.y + dy, radius, dashing) then actor.y = actor.y + dy end
end

function M.level(state)
    return levels[state.progress.stage]
end

local function fresh_attempt(progress)
    local level = levels[progress.stage]
    local state = {
        status = "play", time = 0, player = {
            x = level.spawn.x, y = level.spawn.y, hp = 100, facing = 1,
            safe_x = level.spawn.x, safe_y = level.spawn.y, hurt = 0, dash = 0, dash_cd = 0,
            dash_x = 0, dash_y = 0,
        },
        enemies = {}, shots = {}, darts = {}, plates = {}, slabs = {}, effects = {}, cooldowns = {}, cast_delay = 0,
        progress = copy(progress), checkpoint = copy(progress),
        reward_found = progress.artifacts[level.reward.id] or progress.ranks[level.reward.id] ~= nil,
        notice = "", notice_time = 0,
    }
    for i, spawn in ipairs(level.enemies) do
        state.enemies[i] = { x = spawn.x, y = spawn.y, hp = M.foe(spawn).hp, facing = -1,
            attack = 0, wait = 0, hit = 0, slow = 0, tx = spawn.x, ty = spawn.y }
    end
    for i = 1, #level.plates do state.plates[i] = -10 end
    for i = 1, #slabs(level) do state.slabs[i] = -10 end
    if level.irrigation then state.irrigation = { count = 0 } end
    return state
end

function M.new()
    return fresh_attempt({ stage = 1, ranks = { bolt = 1 }, slots = { "bolt", false },
        artifacts = {}, active = false })
end

function M.advance(state)
    if state.status ~= "complete" or not levels[state.progress.stage + 1] then return nil end
    local progress = copy(state.progress)
    progress.stage = progress.stage + 1
    return fresh_attempt(progress)
end

function M.retry(state)
    return fresh_attempt(state.checkpoint)
end

function M.collect(state, id)
    if M.artifacts[id] then
        if state.progress.artifacts[id] then return false end
        state.progress.artifacts[id] = true
        state.notice = "Найден артефакт «" .. M.artifacts[id].name .. "»   ·   I — инвентарь"
    elseif M.spells[id] then
        if state.progress.ranks[id] then return false end
        state.progress.ranks[id] = 1
        state.notice = "Открыто заклинание «" .. M.spells[id].name .. "»"
    else
        return false
    end
    state.notice_time = 4
    return true
end

function M.equip_spell(state, id, slot)
    local progress = state.progress
    if (slot ~= 1 and slot ~= 2) or not progress.ranks[id] then return false end
    local other = 3 - slot
    if progress.slots[slot] == id then
        progress.slots[slot] = false
    else
        if progress.slots[other] == id then progress.slots[other] = progress.slots[slot] end
        progress.slots[slot] = id
    end
    return true
end

function M.equip_artifact(state, id)
    local progress = state.progress
    if not progress.artifacts[id] then return false end
    if progress.active == id then progress.active = false else progress.active = id end
    return true
end

local function kind(state, enemy)
    for i, other in ipairs(state.enemies) do
        if other == enemy then return M.level(state).enemies[i].kind end
    end
end

function M.shielded(state, enemy)
    if kind(state, enemy) ~= "guard" then return false end
    for i, other in ipairs(state.enemies) do
        if M.level(state).enemies[i].kind == "crystal" and other.hp > 0 then return true end
    end
    return false
end

function M.remaining(state)
    local result = 0
    for i, enemy in ipairs(state.enemies) do
        if enemy.hp > 0 and M.level(state).enemies[i].kind ~= "crystal" then result = result + 1 end
    end
    return result
end

function M.upgrade(state, id)
    local rank = state.progress.ranks[id]
    if state.status ~= "upgrade" or not rank or rank >= 6 then return false end
    state.progress.ranks[id] = rank + 1
    state.status = "complete"
    return true
end

function M.plate_down(state, index)
    return state.time - state.plates[index] < 3
end

function M.trap_phase(state, trap)
    local since = trap.plate and state.time - state.plates[trap.plate]
    local period = trap.period or 3.2
    local cycle = since and (since < 1.55 and 1.65 + since or 0) or 3.2 - period + (state.time + trap.phase) % period
    if cycle >= 2.35 then return "active" end
    if cycle >= 1.65 then return "warning" end
    return "idle"
end

local function effect(state, id, x, y, life, target_x, target_y)
    state.effects[#state.effects + 1] = {
        id = id, x = x, y = y, life = life, duration = life, tx = target_x, ty = target_y,
    }
end

local function hurt_player(state, damage)
    local player = state.player
    if player.hurt > 0 then return end
    if state.progress.active == "amulet" then damage = damage * 0.85 end
    player.hp = math.max(0, player.hp - damage)
    player.hurt = 0.65
    if player.hp <= 0 then state.status = "dead" end
end

local function notify(state, text)
    state.notice, state.notice_time = text, 2.6
end

local function hurt_enemy(state, enemy, damage)
    if M.shielded(state, enemy) then
        effect(state, "shield", enemy.x, enemy.y + 9, 0.32)
        if state.notice_time == 0 then notify(state, M.level(state).shielded) end
        return false
    end
    enemy.hp = math.max(0, enemy.hp - damage)
    enemy.hit = 0.16
    local crystal = kind(state, enemy) == "crystal"
    effect(state, enemy.hp > 0 and "hit" or crystal and "shatter" or "vanish", enemy.x, enemy.y + 9, 0.32)
    if crystal and enemy.hp == 0 then
        local left = 0
        for i, other in ipairs(state.enemies) do
            if M.level(state).enemies[i].kind == "crystal" and other.hp > 0 then left = left + 1 end
        end
        notify(state, left > 0 and "Кристалл разбит   ·   осталось " .. left or M.level(state).unshielded)
    end
    return true
end

local function deal(state, enemy, damage, id)
    if hurt_enemy(state, enemy, damage) and id == "ice" then enemy.slow = 2 end
end

local function visible(state, level, x, y, target_x, target_y)
    local steps = math.ceil(distance(target_x - x, target_y - y) / 10)
    for i = 1, steps do
        local t = i / steps
        if wall_hit(state, level, x + (target_x - x) * t, y + (target_y - y) * t, 1) then return false end
    end
    return true
end

function M.cast(state, slot, aim_x, aim_y)
    if state.status ~= "play" or state.cast_delay > 0 then return false end
    local id = state.progress.slots[slot]
    local spell = M.spells[id]
    if not spell or (state.cooldowns[id] or 0) > 0 then return false end
    local player, level = state.player, M.level(state)
    local dx, dy = unit(aim_x - player.x, aim_y - player.y)
    if dx == 0 and dy == 0 then dx = player.facing end
    if math.abs(dx) > 0.05 then player.facing = dx > 0 and 1 or -1 end
    local damage = spell.damage * (1 + (state.progress.ranks[id] - 1) * 0.2)
    if state.progress.active == "conductor" then damage = damage * 1.15 end

    state.cast_delay = 0.4
    state.cooldowns[id] = spell.cooldown
    if id == "ring" or id == "ice" then
        effect(state, id, player.x, player.y, 0.38, player.x + dx * 58, player.y + dy * 58)
        for _, enemy in ipairs(state.enemies) do
            local ex, ey = enemy.x - player.x, enemy.y - player.y
            local reach = distance(ex, ey)
            local in_cone = reach == 0 or (ex * dx + ey * dy) / reach >= 0.63
            if enemy.hp > 0 and reach <= (id == "ring" and 78 or 115)
                and (id == "ring" or in_cone) and visible(state, level, player.x, player.y, enemy.x, enemy.y) then
                deal(state, enemy, damage, id)
            end
        end
    else
        state.shots[#state.shots + 1] = { id = id, x = player.x, y = player.y,
            dx = dx, dy = dy, damage = damage, life = 0.9 }
        effect(state, "cast", player.x + dx * 14, player.y + dy * 14, 0.2)
    end
    return true
end

function M.dash(state, dx, dy, aim_x, aim_y)
    local player = state.player
    if state.status ~= "play" or player.dash_cd > 0 then return false end
    dx, dy = unit(dx, dy)
    if dx == 0 and dy == 0 then dx, dy = unit(aim_x - player.x, aim_y - player.y) end
    if dx == 0 and dy == 0 then dx = player.facing end
    player.dash, player.dash_cd = 0.18, 1
    player.dash_x, player.dash_y = dx, dy
    effect(state, "dash", player.x, player.y, 0.32)
    return true
end

local function chain(state, level, shot, primary)
    local candidates = {}
    for _, enemy in ipairs(state.enemies) do
        if enemy ~= primary and enemy.hp > 0 then
            local reach = distance(primary.x - enemy.x, primary.y - enemy.y)
            if reach <= 112 and visible(state, level, primary.x, primary.y, enemy.x, enemy.y) then
                candidates[#candidates + 1] = { enemy = enemy, reach = reach }
            end
        end
    end
    table.sort(candidates, function(a, b) return a.reach < b.reach end)
    for i = 1, math.min(#candidates, 2) do
        local enemy = candidates[i].enemy
        effect(state, "chain", primary.x, primary.y, 0.24, enemy.x, enemy.y)
        hurt_enemy(state, enemy, shot.damage * 0.5)
    end
end

local function advance_shots(state, level, dt)
    for i = #state.shots, 1, -1 do
        local shot = state.shots[i]
        local speed = shot.id == "chain" and 620 or 495
        shot.x, shot.y = shot.x + shot.dx * speed * dt, shot.y + shot.dy * speed * dt
        shot.life = shot.life - dt
        if shot.life <= 0 or wall_hit(state, level, shot.x, shot.y, 3)
            or shot.x < level.left or shot.x > level.right or shot.y < level.bottom or shot.y > level.top then
            table.remove(state.shots, i)
        else
            for _, enemy in ipairs(state.enemies) do
                if enemy.hp > 0 and distance(enemy.x - shot.x, enemy.y - shot.y) < 19 then
                    hurt_enemy(state, enemy, shot.damage)
                    if shot.id == "chain" then chain(state, level, shot, enemy) end
                    table.remove(state.shots, i)
                    break
                end
            end
        end
    end
end

local function advance_enemies(state, level, dt)
    local player = state.player
    for i, enemy in ipairs(state.enemies) do
        local foe = M.foe(level.enemies[i])
        if foe.ward and M.shielded(state, enemy) then foe = foe.ward end
        if enemy.hp > 0 and foe.reach then
            local archer = level.enemies[i].kind == "archer"
            enemy.hit = math.max(0, enemy.hit - dt)
            enemy.slow = math.max(0, enemy.slow - dt)
            enemy.wait = math.max(0, enemy.wait - dt)
            local dx, dy = player.x - enemy.x, player.y - enemy.y
            local reach = distance(dx, dy)
            if enemy.attack > 0 then
                enemy.attack = math.max(0, enemy.attack - dt)
                if enemy.attack == 0 and archer then
                    local ux, uy = unit(enemy.tx - enemy.x, enemy.ty - enemy.y)
                    state.darts[#state.darts + 1] = { x = enemy.x, y = enemy.y, dx = ux, dy = uy, life = 1.6 }
                    enemy.wait = foe.rest
                elseif enemy.attack == 0 then
                    if foe.burst then effect(state, "ward", enemy.x, enemy.y, 0.45) end
                    if reach < foe.area and visible(state, level, enemy.x, enemy.y, player.x, player.y) then
                        hurt_player(state, foe.damage)
                    end
                    enemy.wait = foe.rest
                end
            elseif archer then
                if reach < foe.reach and enemy.wait == 0 and visible(state, level, enemy.x, enemy.y, player.x, player.y) then
                    enemy.attack, enemy.tx, enemy.ty = foe.windup, player.x, player.y
                    if math.abs(dx) > 0.05 then enemy.facing = dx > 0 and 1 or -1 end
                end
            elseif reach < foe.reach and enemy.wait == 0 and visible(state, level, enemy.x, enemy.y, player.x, player.y) then
                enemy.attack = foe.windup
            elseif reach > 27 and reach < foe.sight and enemy.wait == 0
                and visible(state, level, enemy.x, enemy.y, player.x, player.y) then
                local ux, uy = unit(dx, dy)
                local speed = enemy.slow > 0 and foe.slowed or foe.speed
                move(state, level, enemy, ux * speed * dt, uy * speed * dt, 12, false)
                if math.abs(ux) > 0.05 then enemy.facing = ux > 0 and 1 or -1 end
            end
        end
    end
end

local function advance_darts(state, level, dt)
    local player = state.player
    for i = #state.darts, 1, -1 do
        local dart = state.darts[i]
        dart.x, dart.y = dart.x + dart.dx * 270 * dt, dart.y + dart.dy * 270 * dt
        dart.life = dart.life - dt
        if distance(player.x - dart.x, player.y - dart.y) < 14 then
            hurt_player(state, 12)
            table.remove(state.darts, i)
        elseif dart.life <= 0 or wall_hit(state, level, dart.x, dart.y, 3) then
            table.remove(state.darts, i)
        end
    end
end

local function step_irrigation(state, puzzle, previous_x, previous_y)
    local irrigation, player = state.irrigation, state.player
    if not puzzle or irrigation.bloom_at then return false end

    for i, plate in ipairs(puzzle.plates) do
        if distance(player.x - plate.x, player.y - plate.y) <= IRRIGATION_PLATE_RADIUS
            and distance(previous_x - plate.x, previous_y - plate.y) > IRRIGATION_PLATE_RADIUS then
            if i == 1 or i == irrigation.count + 1 then
                irrigation.count = i
                if i == #puzzle.plates then
                    irrigation.bloom_at = state.time
                    state.notice = "Оранжерея зацвела. Изгородь открывает проход!"
                else
                    state.notice = "Плита зажглась   ·   " .. i .. " / " .. #puzzle.plates
                end
            else
                irrigation.count = 0
                state.notice = "Порядок сбился. Вспомни, как растёт цветок"
            end
            state.notice_time = 3.2
            return true
        end
    end
    return false
end

function M.step(state, dt, dx, dy)
    if state.status ~= "play" then return false end
    local player, level = state.player, M.level(state)
    local previous_x, previous_y = player.x, player.y
    state.time = state.time + dt
    state.notice_time = math.max(0, state.notice_time - dt)
    state.cast_delay = tick(state.cast_delay, dt)
    player.dash_cd = tick(player.dash_cd, dt)
    player.hurt = math.max(0, player.hurt - dt)
    for id, time in pairs(state.cooldowns) do state.cooldowns[id] = tick(time, dt) end
    for i = #state.effects, 1, -1 do
        local fx = state.effects[i]
        fx.life = fx.life - dt
        if fx.life <= 0 then table.remove(state.effects, i) end
    end

    local dashing = player.dash > 0
    if dashing then
        local travel = math.min(dt, player.dash)
        move(state, level, player, player.dash_x * 595 * travel, player.dash_y * 595 * travel, 11, true)
        player.dash = math.max(0, player.dash - travel)
    else
        dx, dy = unit(dx, dy)
        if dx ~= 0 then player.facing = dx > 0 and 1 or -1 end
        move(state, level, player, dx * 172 * dt, dy * 172 * dt, 11, false)
    end
    if player.dash == 0 then
        for i, slab in ipairs(slabs(level)) do
            if M.slab(state, i) == "solid" and touches(slab, player.x, player.y, 0) then
                state.slabs[i] = state.time
                if slab.fake then notify(state, level.cracked) end
            end
        end
    end
    if not hits(level.gaps, player.x, player.y, 11) then
        player.safe_x, player.safe_y = player.x, player.y
    elseif player.dash == 0 and not on_slab(state, level, player.x, player.y) then
        player.hurt = 0
        hurt_player(state, 20)
        player.x, player.y = player.safe_x, player.safe_y
    end

    for i, plate in ipairs(level.plates) do
        if not M.plate_down(state, i) and touches(plate, player.x, player.y, 6) then state.plates[i] = state.time end
    end
    for _, trap in ipairs(level.traps) do
        if M.trap_phase(state, trap) == "active" and touches(trap, player.x, player.y, 8) then
            hurt_player(state, 18)
        end
    end
    if state.status == "dead" then return true end
    advance_shots(state, level, dt)
    advance_enemies(state, level, dt)
    advance_darts(state, level, dt)
    if state.status == "dead" then return true end

    local irrigation_changed = step_irrigation(state, level.irrigation, previous_x, previous_y)
    local reward = level.reward
    if not state.reward_found and (not level.irrigation or M.irrigation_open(state))
        and distance(player.x - reward.x, player.y - reward.y) < 23 then
        state.reward_found = true
        M.collect(state, reward.id)
        effect(state, "pickup", reward.x, reward.y, 0.8)
        return true
    end
    if distance(player.x - level.exit.x, player.y - level.exit.y) < 30 then
        if M.remaining(state) == 0 then
            state.status = "upgrade"
            return true
        end
        if state.notice_time == 0 then
            state.notice = level.locked
            state.notice_time = 2.6
        end
    end
    return irrigation_changed
end

function M.snapshot(state)
    local data = copy(state)
    data.effects = {}
    data.notice, data.notice_time = "", 0
    return data
end

local function has_numbers(item, fields)
    if type(item) ~= "table" then return false end
    for _, field in ipairs(fields) do
        local value = item[field]
        if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then return false end
    end
    return true
end

local function valid_progress(progress)
    if type(progress) ~= "table" or not levels[progress.stage] or type(progress.ranks) ~= "table"
        or type(progress.artifacts) ~= "table" or type(progress.slots) ~= "table" then return false end
    if progress.active ~= false and not progress.artifacts[progress.active] then return false end
    for id, rank in pairs(progress.ranks) do
        if not M.spells[id] or type(rank) ~= "number" or rank % 1 ~= 0 or rank < 1 or rank > 6 then return false end
    end
    for slot = 1, 2 do
        local id = progress.slots[slot]
        if id ~= false and not progress.ranks[id] then return false end
    end
    return not progress.slots[1] or progress.slots[1] ~= progress.slots[2]
end

function M.restore(data)
    if not has_numbers(data, { "time", "cast_delay" })
        or not has_numbers(data.player, { "x", "y", "hp", "facing", "safe_x", "safe_y",
            "hurt", "dash", "dash_cd", "dash_x", "dash_y" })
        or not valid_progress(data.progress) or not valid_progress(data.checkpoint) then return nil end
    local level = M.level(data)
    if data.slabs == nil then
        data.slabs = {}
        for i = 1, #slabs(level) do data.slabs[i] = -10 end
    end
    if data.status == "play" and type(data.enemies) == "table" and #data.enemies ~= #level.enemies then
        return fresh_attempt(data.checkpoint)
    end
    if type(data.enemies) ~= "table" or #data.enemies ~= #level.enemies
        or type(data.shots) ~= "table" or type(data.darts) ~= "table" or type(data.cooldowns) ~= "table"
        or type(data.plates) ~= "table" or #data.plates ~= #level.plates
        or type(data.slabs) ~= "table" or #data.slabs ~= #slabs(level)
        or type(data.reward_found) ~= "boolean" then return nil end
    if data.status ~= "play" and data.status ~= "dead"
        and data.status ~= "upgrade" and data.status ~= "complete" then return nil end
    for _, enemy in ipairs(data.enemies) do
        if not has_numbers(enemy, { "x", "y", "hp", "facing", "attack", "wait", "hit", "slow", "tx", "ty" }) then return nil end
    end
    for _, dart in ipairs(data.darts) do
        if not has_numbers(dart, { "x", "y", "dx", "dy", "life" }) then return nil end
    end
    for _, list in ipairs({ data.plates, data.slabs }) do
        for _, time in ipairs(list) do
            if type(time) ~= "number" or time ~= time then return nil end
        end
    end
    for _, shot in ipairs(data.shots) do
        if not has_numbers(shot, { "x", "y", "dx", "dy", "damage", "life" }) or not M.spells[shot.id] then return nil end
    end
    for id, timer in pairs(data.cooldowns) do
        if not M.spells[id] or type(timer) ~= "number" or not (timer >= 0 and timer <= M.spells[id].cooldown) then
            return nil
        end
    end
    local state = M.snapshot(data)
    if level.irrigation then
        local irrigation = state.irrigation
        local plate_count = #level.irrigation.plates
        if irrigation == nil then
            irrigation = { count = 0 }
            state.irrigation = irrigation
            -- Изгородь могла бы запереть игрока, сохранившегося у тайника до добавления полива.
            local gate, player = level.irrigation.gate, state.player
            if state.reward_found or (player.x > level.reward.x - 64
                and player.x <= gate.x + gate.w + 11 and player.y > gate.y - 27) then
                irrigation.count, irrigation.bloom_at = plate_count, state.time - 4
            end
        elseif not has_numbers(irrigation, { "count" }) or irrigation.count % 1 ~= 0
            or irrigation.count < 0 or irrigation.count > plate_count then
            return nil
        elseif irrigation.count == plate_count then
            if not has_numbers(irrigation, { "bloom_at" }) or irrigation.bloom_at > state.time then return nil end
        elseif irrigation.bloom_at ~= nil then
            return nil
        end
    end
    return state
end

return M
