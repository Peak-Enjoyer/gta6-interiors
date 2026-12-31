-- Interiors 1.2: shows the doors and interiors around you on the screen, and opens them.
-- For LMB 0.9.1 + VISE 1.2.1 (game build 1.0.2.1). Offline story mode only.
--
-- Open IVY (F6, or RB + D-pad right) and pick Interiors; it is in the shared Mods list (F7) too.
--   Door Overlay        a mark on every door around you: locked, closed, open, sealed or broken.
--   Interiors on Screen a mark on every interior found so far. The game has no list of them, so this
--                       finds them while you move around and remembers them, also after a restart.
--   Open / Unlock       every door within the range at once.
--   Unlock As I Go      while it is on, locked doors unlock by themselves when you come near.
--   Lock Them Again     puts back the locks this mod took off.
-- Sealed doors are fixed shut by the game itself: nothing can open them, and there is mostly nothing
-- behind them. Doors are only known while the game has them loaded, about a few streets around you.
-- It never works longer than about a millisecond a frame, and switches itself off should it ever slow
-- the game down (the first version did: VISE's own door lookups take milliseconds each).
-- Remove the mod by deleting this file.

local UI = require("ui_kit")
local Nav = require("world_nav")

local RANGES = { 25, 50, 100, 200 }  -- metres
local AUTO_RANGE = 40                -- how near a locked door unlocks by itself
local MOST_DOORS, MOST_ROOMS = 60, 25 -- marks on the screen at most
local TEXT_RANGE = 45                -- doors further away get a dot without words
local MOST_FOUND, MOST_PLACES = 400, 1300 -- interiors and doors remembered at most: the save file has 64 KB

local SEALED = 16777216              -- the flag of doors that are fixed shut, together with the lock
local BUDGET = 0.001                 -- seconds of work a frame
local TOO_SLOW, STRIKES = 0.006, 12  -- this many frames slower than this: it stops

---------------------------------------------------------------------------
-- Settings and small helpers
---------------------------------------------------------------------------

local clock = 0
local reported = {}

local function log(text)
    vise.log(string.sub("interiors: " .. text, 1, 250))
end

local function pick(name, options, usual)
    local value = vise.storage.get(name)
    return table.find(options, value) ~= nil and value or usual
end

local OVERLAYS, ROOMS = { "Off", "Locked Only", "All Doors" }, { "Off", "Nearby", "All Found" }
local overlay = pick("overlay", OVERLAYS, "All Doors")
local rooms_shown = pick("rooms", ROOMS, "Nearby")
local range = pick("range", RANGES, 50)
local auto_on = vise.storage.get("auto") == true

-- The clock of this frame: work that can wait stops when the time is used up.
local seconds = vise.time.clock
local started, strikes, stopped = 0, 0, false

local function out_of_time()
    return seconds() - started > BUDGET
end

-- Calls the game. Gives nil when the call fails, and logs each failing call once.
local function call(name, sig, ...)
    local ok, a, b, c, d = pcall(vise.native.call, name, sig, ...)
    if not ok then
        if not reported[name] then
            reported[name] = true
            log(name .. " failed: " .. tostring(a))
        end
        return nil
    end
    return a, b, c, d
end

local message, message_until = nil, 0
local function tell(text)
    message, message_until = text, clock + 4
    log(text)
end

local px, py, pz = nil, 0, 0         -- where you are; px is nil while there is nobody

local function distance(spot)
    local dx, dy, dz = spot.x - px, spot.y - py, spot.z - pz
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---------------------------------------------------------------------------
-- Interiors found so far
---------------------------------------------------------------------------

local found, found_keys = {}, {}     -- { x, y, z, hash }
local found_changed, save_at = false, 0
local spot_buffer, hash_buffer = buffer.create(32), buffer.create(8)
local room_of_id, forget_ids_at = {}, 0 -- the game's number of a loaded interior -> its entry; numbers change

local function key_of(x, y, z, hash)
    return string.format("%08X:%d:%d:%d", hash, math.floor(x / 4 + 0.5), math.floor(y / 4 + 0.5), math.floor(z / 4 + 0.5))
end

local function add_room(x, y, z, hash)
    local key = key_of(x, y, z, hash)
    if found_keys[key] == nil then
        if #found >= MOST_FOUND then
            return nil
        end
        local room = { x = x, y = y, z = z, hash = hash }
        found[#found + 1] = room
        found_keys[key] = room
        found_changed = true
    end
    return found_keys[key]
end

for part in string.gmatch(tostring(vise.storage.get("found") or ""), "[^;]+") do
    local hash, x, y, z = string.match(part, "^(%x+),([%d.-]+),([%d.-]+),([%d.-]+)$")
    x, y, z = tonumber(x or ""), tonumber(y or ""), tonumber(z or "")
    if hash ~= nil and x ~= nil and y ~= nil and z ~= nil then
        add_room(x, y, z, tonumber(hash, 16))
    end
end
found_changed = false

local function save_found()
    local out = {}
    for i, room in ipairs(found) do
        out[i] = string.format("%X,%.1f,%.1f,%.1f", room.hash, room.x, room.y, room.z)
    end
    local ok, saved = pcall(vise.storage.set, "found", table.concat(out, ";"))
    if not ok or saved ~= true then
        log("could not save the interiors: " .. tostring(saved))
    end
    found_changed = false
end

-- The interior at a point, or nil. Gives its entry and the game's number for it.
local function room_at(x, y, z)
    local id = call("INTERIOR::GET_INTERIOR_AT_COORDS", "v3->i32", x, y, z)
    if type(id) ~= "number" or id == 0 then
        return nil
    end
    if room_of_id[id] == nil then
        if call("INTERIOR::IS_VALID_INTERIOR", "i32->b", id) ~= true then
            return nil
        end
        buffer.fill(spot_buffer, 0, 0)
        buffer.fill(hash_buffer, 0, 0)
        call("INTERIOR::GET_INTERIOR_LOCATION_AND_NAMEHASH", "i32,buf,buf->", id, spot_buffer, hash_buffer)
        -- A place of three numbers 8 bytes apart. When it makes no sense, the point asked for will do.
        local rx, ry, rz = buffer.readf32(spot_buffer, 0), buffer.readf32(spot_buffer, 8), buffer.readf32(spot_buffer, 16)
        if rx ~= rx or ry ~= ry or rz ~= rz or math.abs(rx - x) > 300 or math.abs(ry - y) > 300 or math.abs(rz - z) > 100 then
            rx, ry, rz = x, y, z
        end
        room_of_id[id] = add_room(rx, ry, rz, buffer.readu32(hash_buffer, 0))
    end
    return room_of_id[id], id
end

-- Looks around you for interiors without a door the game knows, a few points at a time.
local STEP, REACH, HEIGHTS = 8, 6, { -4, 1, 5, 9 }
local grid_at, grid_wait = 0, 0
local grid_x, grid_y, grid_z = 0, 0, 0

local function look_around()
    if clock < grid_wait then
        return
    end
    if grid_at == 0 then
        grid_x, grid_y, grid_z = px, py, pz
    end
    local side = REACH * 2 + 1
    local all = side * side * #HEIGHTS
    for _ = 1, 16 do
        if out_of_time() then
            return
        end
        if grid_at >= all then
            grid_at, grid_wait = 0, clock + 2
            return
        end
        local flat = grid_at % (side * side)
        room_at(grid_x + (flat % side - REACH) * STEP, grid_y + (flat // side - REACH) * STEP,
            grid_z + HEIGHTS[grid_at // (side * side) + 1])
        grid_at = grid_at + 1
    end
end

---------------------------------------------------------------------------
-- Doors
---------------------------------------------------------------------------

local doors = {}                     -- the door's number -> { id, x, y, z, state, ... }
local count, at, round = 0, 0, 0     -- a pass over all doors of the game, some each tick
local pass_wait = 0
local known = 0                      -- doors the game knows at the moment
local swept = false                  -- the ones no longer loaded were taken out after this pass

local function refresh(door)
    local ratio = call("OBJECT::_GET_DOOR_OPEN_RATIO", "u64->f32", door.id)
    if type(ratio) ~= "number" or ratio ~= ratio then
        door.state = nil
    elseif call("OBJECT::_IS_BROKEN_DOOR", "u64->b", door.id) == true then
        door.state = "Broken"
    elseif math.abs(ratio) > 0.08 then
        door.state = "Open"
    elseif call("OBJECT::_IS_LOCKED_DOOR", "u64->b", door.id) == true then
        door.state = call("OBJECT::_GET_DOOR_IS_FLAG_SET", "u64,u64->b", door.id, SEALED) == true and "Sealed" or "Locked"
    else
        door.state = "Closed"
    end
end

-- The numbers of all doors. Slow to ask for (9 ms), and they hardly change: once a minute.
local ids, ids_at, places, wanted = {}, 0, {}, {}
local list_wait = 0

local function read_list()
    if clock < list_wait then
        return at < count
    end
    if ids_at == 0 then
        known = call("VISE::_DOOR_SNAPSHOT", "->i32") or 0
        ids_at = 1
        return false -- enough for this frame
    end
    while ids_at <= known and not out_of_time() do
        local id = call("VISE::_DOOR_SNAPSHOT_AT", "i32->u64", ids_at - 1)
        ids[ids_at] = type(id) == "string" and id or nil
        ids_at = ids_at + 1
    end
    if ids_at > known then
        for i = known + 1, #ids do
            ids[i] = nil
        end
        count, ids_at, list_wait = known, 0, clock + 60
    end
    return false
end

-- Where the doors are. Only VISE can tell, and that takes about 13 ms a door: one short hitch. But doors
-- never move, so each is asked for once and then remembered, also after a restart. While you walk that is
-- one every few seconds, faster while you stand still, and at once with "Find Doors Here Now".
-- (Do not go through the objects around you instead: a handle for each of them crashed the game.)
local places_changed, places_known = false, 0
local place_wait, hurry_until = 6.0, 0
local still_since, still_x, still_y = 0, 0, 0
local checked = false                -- the remembered places still fit the doors of this game

for id, x, y, z in string.gmatch(tostring(vise.storage.get("places") or ""), "(%x+):(-?%d+),(-?%d+),(-?%d+);") do
    places["0x" .. id] = { x = tonumber(x) / 10, y = tonumber(y) / 10, z = tonumber(z) / 10 }
    places_known = places_known + 1
end

local function save_places()
    local out = {}
    for id, place in pairs(places) do
        if place then
            out[#out + 1] = string.format("%s:%d,%d,%d;", string.sub(id, 3), math.floor(place.x * 10 + 0.5),
                math.floor(place.y * 10 + 0.5), math.floor(place.z * 10 + 0.5))
        end
    end
    local ok, saved = pcall(vise.storage.set, "places", table.concat(out))
    if not ok or saved ~= true then
        log("could not save the doors: " .. tostring(saved))
    end
    places_changed = false
end

local function ask_place(id)
    local there, x, y, z = call("VISE::_DOOR_GET_POS", "u64->b,v3", id)
    if there == true and type(x) == "number" and x == x and y == y and z == z then
        return { x = x, y = y, z = z }
    end
    return nil
end

local function find_places()
    if math.abs(px - still_x) + math.abs(py - still_y) > 1 then
        still_x, still_y, still_since = px, py, clock
    end
    if clock < place_wait or #wanted == 0 then
        return
    end
    local pause = clock < hurry_until and 0.05 or clock - still_since > 2 and 0.6 or 4
    place_wait = clock + pause
    local id = table.remove(wanted)
    if places[id] then
        return
    end
    local place = ask_place(id)
    places[id] = place
    if place ~= nil and places_known < MOST_PLACES then
        places_known = places_known + 1
        places_changed = true
    end
end

-- Once: is a remembered door still where it was? Otherwise everything remembered is thrown away.
local function check_memory(id, place)
    checked = true
    local now = ask_place(id)
    if now ~= nil and math.abs(now.x - place.x) + math.abs(now.y - place.y) + math.abs(now.z - place.z) > 2 then
        log("the remembered doors do not fit this game any more: starting over")
        places, places_known, doors, places_changed = {}, 0, {}, true
        return false
    end
    return true
end

local function read_doors()
    find_places()
    if ids_at ~= 0 or clock >= list_wait then
        read_list()
        return
    end
    if at >= count then
        if round > 0 and count > 0 and not swept then
            swept = true
            for id, door in pairs(doors) do -- not seen in this pass: no longer loaded
                if door.round ~= round then
                    doors[id] = nil
                end
            end
        end
        if clock < pass_wait then
            return
        end
        pass_wait = clock + 1
        round, at, swept = round + 1, 0, false
    end
    while at < count and not out_of_time() do
        at = at + 1
        local id = ids[at]
        if id ~= nil and call("OBJECT::DOOR_SYSTEM_GET_IS_PHYSICS_LOADED", "u64->b", id) == true then
            local place = places[id]
            if place == nil then
                places[id] = false -- asked for
                wanted[#wanted + 1] = id
            elseif place and not checked and not check_memory(id, place) then
                return
            elseif place then
                local door = doors[id]
                if door == nil then
                    door = { id = id, x = place.x, y = place.y, z = place.z }
                    doors[id] = door
                end
                door.round = round
                if door.state == nil then
                    refresh(door)
                end
            end
        end
    end
end

-- Which interior a door belongs to: looked up once, a step to each side of it.
local SIDES = { { 1.3, 0 }, { -1.3, 0 }, { 0, 1.3 }, { 0, -1.3 } }
local function find_room(door)
    door.looked = true
    for _, side in ipairs(SIDES) do
        local room, id = room_at(door.x + side[1], door.y + side[2], door.z + 1)
        if room ~= nil then
            door.room, door.room_id = room, id
            return
        end
    end
end

---------------------------------------------------------------------------
-- Opening and locking
---------------------------------------------------------------------------

local mine = {}                      -- doors this mod unlocked: number -> true
local jobs = {}                      -- { door, open, tries, at, quiet }
local tally = nil                    -- what the last button press did

local function queue(door, open, quiet)
    for _, job in ipairs(jobs) do
        if job.door.id == door.id then
            job.open = job.open or open
            return
        end
    end
    jobs[#jobs + 1] = { door = door, open = open, tries = 0, at = clock, quiet = quiet }
end

local function finish(job, how)
    if not job.quiet and tally ~= nil then
        tally[how] = (tally[how] or 0) + 1
    end
end

-- One step for a door: unlock, then swing it open, then see whether the game left it that way.
local function work(job)
    local door = job.door
    refresh(door)
    if door.state == nil then
        finish(job, "gone")
        return true
    elseif door.state == "Sealed" then
        finish(job, "sealed")
        return true
    elseif door.state == "Broken" or door.state == "Open" then
        finish(job, "done")
        return true
    elseif door.state == "Locked" then
        if job.tries >= 3 then
            finish(job, "refused")
            door.refused = clock
            return true
        end
        job.tries = job.tries + 1
        mine[door.id] = true
        call("OBJECT::_REQUEST_SET_DOOR_FLAGS", "u64,b,i32,i32,i32->", door.id, true, 1, 0, 0)
        if door.room_id ~= nil then -- some interiors are switched off outside their mission
            call("INTERIOR::DISABLE_INTERIOR", "i32,b->", door.room_id, false)
        end
        job.at = clock + 0.3
        return false
    end
    if job.open and not job.swung then
        job.swung = true
        call("OBJECT::_SET_DOOR_OPEN_RATIO", "u64,f32,b,i32->", door.id, 1.0, false, 2)
        job.at = clock + 1.2
        return false
    end
    finish(job, "done")
    return true
end

local function do_jobs()
    local left = 3
    for i = #jobs, 1, -1 do
        if left > 0 and clock >= jobs[i].at then
            left = left - 1
            if work(jobs[i]) then
                table.remove(jobs, i)
            end
        end
    end
    if tally ~= nil and #jobs == 0 then
        local parts = { (tally.done or 0) .. ((tally.done or 0) == 1 and " door is " or " doors are ") .. tally.word }
        if tally.sealed ~= nil then
            parts[#parts + 1] = tally.sealed .. " sealed shut by the game"
        end
        if tally.refused ~= nil then
            parts[#parts + 1] = tally.refused .. " kept locked by the game"
        end
        tell(table.concat(parts, ", ") .. ".")
        tally = nil
    end
end

local function do_all(open)
    if px == nil then
        return
    end
    local n = 0
    tally = { word = open and "open" or "unlocked" }
    for _, door in pairs(doors) do
        if door.state ~= nil and distance(door) <= range and (open or door.state == "Locked") then
            queue(door, open, false)
            n = n + 1
        end
    end
    if n == 0 then
        tally = nil
        tell(open and "No doors within " .. range .. " m." or "No locked doors within " .. range .. " m.")
    end
end

local function lock_again()
    local n = 0
    jobs, tally = {}, nil
    for id in pairs(mine) do
        call("OBJECT::_SET_DOOR_OPEN_RATIO", "u64,f32,b,i32->", id, 0.0, false, 2)
        call("OBJECT::_REQUEST_SET_DOOR_FLAGS", "u64,b,i32,i32,i32->", id, true, 1, 1, 0)
        n = n + 1
    end
    mine = {}
    if auto_on then
        auto_on = false
        vise.storage.set("auto", false)
    end
    tell(n == 0 and "This mod has not unlocked any doors." or n .. (n == 1 and " door is" or " doors are") .. " locked again.")
end

---------------------------------------------------------------------------
-- What is shown: worked out here, drawn below
---------------------------------------------------------------------------

local near_doors, near_rooms = {}, {} -- sorted by distance
local sums = { Locked = 0, Closed = 0, Open = 0, Sealed = 0, Broken = 0 }
local sort_at = 0

local function by_distance(a, b)
    return a.far < b.far
end

local function choose()
    if clock < sort_at then
        return
    end
    sort_at = clock + 0.25
    near_doors, near_rooms = {}, {}
    sums = { Locked = 0, Closed = 0, Open = 0, Sealed = 0, Broken = 0 }
    for _, door in pairs(doors) do
        if door.state ~= nil then
            door.far = distance(door)
            if door.far <= range then
                sums[door.state] = sums[door.state] + 1
                near_doors[#near_doors + 1] = door
            end
            if auto_on and door.state == "Locked" and door.far <= AUTO_RANGE and clock - (door.refused or -60) > 30 then
                queue(door, false, true)
            end
        end
    end
    table.sort(near_doors, by_distance)
    for _, room in ipairs(found) do
        room.far = distance(room)
        near_rooms[#near_rooms + 1] = room
    end
    table.sort(near_rooms, by_distance)
end

-- Brings the doors around you up to date, some each frame: the nearest are the first of every round.
local fresh_at, fresh_wait = 1, 0
local function keep_fresh()
    if clock < fresh_wait then
        return
    end
    while not out_of_time() do
        local door = near_doors[fresh_at]
        if door == nil or fresh_at > MOST_DOORS * 2 then
            fresh_at, fresh_wait = 1, clock + 0.15
            return
        end
        fresh_at = fresh_at + 1
        refresh(door)
        if not door.looked then
            find_room(door)
        end
    end
end

local marks = {}                     -- { sx, sy, kind, words, far } with 0..1 places on the screen
local bx, by = buffer.create(8), buffer.create(8)

local function on_screen(x, y, z)
    if call("GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "v3,buf,buf->b", x, y, z, bx, by) ~= true then
        return nil
    end
    local sx, sy = buffer.readf32(bx, 0), buffer.readf32(by, 0)
    if sx ~= sx or sy ~= sy or sx < 0 or sx > 1 or sy < 0 or sy > 1 then
        return nil
    end
    return sx, sy
end

local function ivy_open()
    if not vise.exports.has("ivy.busy") then
        return false
    end
    local ok, open = pcall(vise.exports.call, "ivy.busy")
    return ok and open == true
end

local function make_marks()
    local out = {}
    if (overlay ~= "Off" or rooms_shown ~= "Off") and not UI.busy() and not ivy_open() then
        if overlay ~= "Off" then
            for _, door in ipairs(near_doors) do
                if #out >= MOST_DOORS then
                    break
                end
                if door.state ~= nil and (overlay == "All Doors" or door.state == "Locked") then
                    local sx, sy = on_screen(door.x, door.y, door.z + 1.2)
                    if sx ~= nil then
                        out[#out + 1] = { sx = sx, sy = sy, kind = door.state, far = door.far,
                            words = door.far <= TEXT_RANGE and door.state .. (door.room ~= nil and ", interior" or "") or nil }
                    end
                end
            end
        end
        local n = 0
        for _, room in ipairs(rooms_shown ~= "Off" and near_rooms or {}) do
            if n >= MOST_ROOMS or rooms_shown == "Nearby" and room.far > range * 2 then
                break
            end
            local sx, sy = on_screen(room.x, room.y, room.z + 2)
            if sx ~= nil then
                n = n + 1
                out[#out + 1] = { sx = sx, sy = sy, kind = "Room", far = room.far, words = "Interior" }
            end
        end
    end
    marks = out
end

local COLORS = {
    Locked = { 1.00, 0.36, 0.47 }, Closed = { 1.00, 0.80, 0.38 }, Open = { 0.42, 0.90, 0.55 },
    Sealed = { 0.62, 0.62, 0.68 }, Broken = { 0.62, 0.62, 0.68 }, Room = { 0.45, 0.76, 1.00 },
}

local function draw()
    local ui = vise.ui
    local w, h = ui.viewport_size()
    if w <= 0 or h <= 0 then
        return
    end
    local k = h / 1080
    local taken = {}                 -- words never lie on top of each other: the nearest come first
    for _, mark in ipairs(marks) do
        local x, y, c = mark.sx * w, mark.sy * h, COLORS[mark.kind]
        local fade = math.clamp(1.15 - mark.far / 400, 0.4, 1)
        local r = (mark.kind == "Room" and 7 or 5) * k
        ui.draw_rect(x - r - 1.5 * k, y - r - 1.5 * k, 2 * r + 3 * k, 2 * r + 3 * k, 0, 0, 0, 0.45 * fade, mark.kind == "Room" and 3 * k or r + 1.5 * k)
        ui.draw_rect(x - r, y - r, 2 * r, 2 * r, c[1], c[2], c[3], fade, mark.kind == "Room" and 2 * k or r)
        if mark.words ~= nil then
            local words, size = mark.words .. "  " .. math.floor(mark.far + 0.5) .. " m", 15 * k
            local tw = ui.measure_text_px(words, size, 1)
            local left, top = x + r + 6 * k, y - 12 * k
            local free = tw > 0
            for _, box in ipairs(taken) do
                if left < box[3] and left + tw + 12 * k > box[1] and top < box[4] and top + 24 * k > box[2] then
                    free = false
                    break
                end
            end
            if free then
                taken[#taken + 1] = { left, top, left + tw + 12 * k, top + 24 * k }
                ui.draw_rect(left, top, tw + 12 * k, 24 * k, 0.04, 0.04, 0.06, 0.62 * fade, 5 * k)
                ui.draw_text_px(left + 6 * k, top + 3 * k, words, size, 1, 1, 1, fade, 1, 0)
            end
        end
    end
    if message ~= nil and clock < message_until then
        local tw = ui.measure_text_px(message, 20 * k, 1)
        ui.draw_rect(w / 2 - tw / 2 - 16 * k, h * 0.8 - 8 * k, tw + 32 * k, 40 * k, 0.04, 0.04, 0.06, 0.7, 8 * k)
        ui.draw_text_px(w / 2, h * 0.8, message, 20 * k, 1, 1, 1, 1, 1, 1)
    end
end

vise.ui.on_hud(function()
    local ok, problem = pcall(draw)
    if not ok and not reported.draw then
        reported.draw = true
        log("drawing failed: " .. tostring(problem))
    end
end)

---------------------------------------------------------------------------
-- Menus: the page in IVY and in the shared Mods list
---------------------------------------------------------------------------

local function step(options, now, dir, around)
    local i = (table.find(options, now) or 1) + (dir or 1)
    if around then
        i = (i - 1) % #options + 1
    end
    return options[math.clamp(i, 1, #options)]
end

local todo = nil                     -- menu buttons are done in the next tick, where the game may be asked

local function change(id, dir, around)
    if id == "overlay" then
        overlay = step(OVERLAYS, overlay, dir, around)
        vise.storage.set("overlay", overlay)
    elseif id == "rooms" then
        rooms_shown = step(ROOMS, rooms_shown, dir, around)
        vise.storage.set("rooms", rooms_shown)
    elseif id == "range" then
        range, sort_at = step(RANGES, range, dir, around), 0
        vise.storage.set("range", range)
    elseif id == "auto" then
        auto_on = not auto_on
        vise.storage.set("auto", auto_on)
    else
        todo = id
        if stopped then -- choosing something starts it again
            stopped, strikes = false, 0
        end
    end
end

local LABELS = {
    { "open", "Open All Doors Here" }, { "unlock", "Unlock All Doors Here" }, { "lock", "Lock Them Again" },
    { "find", "Find Doors Here Now" },
}

local function shared_rows()
    local rows = {
        { header = true, label = "Doors Within " .. range .. " m" },
        { id = "open", label = "Open All Doors Here", value = tostring(#near_doors), once = true, close = true },
        { id = "unlock", label = "Unlock All Doors Here", value = sums.Locked .. " locked", once = true, close = true },
        { id = "auto", label = "Unlock As I Go", value = auto_on and "On" or "Off" },
        { id = "lock", label = "Lock Them Again", once = true, close = true },
        { id = "find", label = "Find Doors Here Now", value = #wanted == 0 and "All found" or #wanted .. " left", once = true, close = true },
        { header = true, label = "On Screen" },
        { id = "overlay", label = "Door Overlay", value = overlay },
        { id = "rooms", label = "Interiors on Screen", value = rooms_shown },
        { id = "range", label = "Range", value = range .. " m" },
        { header = true, label = "Interiors Found: " .. #found },
    }
    for i = 1, math.min(8, #near_rooms) do
        local room = near_rooms[i]
        rows[#rows + 1] = { id = "go" .. i, label = string.format("Interior %08X", room.hash),
            value = math.floor((room.far or 0) + 0.5) .. " m, set route", once = true, close = true }
    end
    return rows
end

local function shared_title()
    return "Interiors", "Find and open doors and interiors", stopped and "Paused" or auto_on and "Unlocking" or overlay ~= "Off" and "Overlay" or "Off"
end

for name, fn in pairs({ rows = shared_rows, change = change, title = shared_title }) do
    local ok, problem = pcall(vise.exports.provide, "interiors." .. name, fn)
    if not ok then
        log("not shared with IVY: " .. tostring(problem))
    end
end

local page = {}

function page.open()
    local rows = {}
    for _, entry in ipairs(LABELS) do
        rows[#rows + 1] = UI.action(entry[2], function()
            UI.close_all()
            change(entry[1])
        end)
    end
    rows[#rows + 1] = UI.toggle("Unlock As I Go", auto_on, function() change("auto") end,
        { desc = "Locked doors unlock by themselves when you come near." })
    rows[#rows + 1] = UI.choice("Door Overlay", OVERLAYS, table.find(OVERLAYS, overlay), function(value)
        overlay = value
        vise.storage.set("overlay", overlay)
    end)
    rows[#rows + 1] = UI.choice("Interiors on Screen", ROOMS, table.find(ROOMS, rooms_shown), function(value)
        rooms_shown = value
        vise.storage.set("rooms", rooms_shown)
    end)
    rows[#rows + 1] = UI.info("Interiors Found", tostring(#found))
    UI.page({ title = "Interiors", tabs = { { name = "Doors", rows = rows } } }):open()
end

UI.mods_pad = nil -- no controller buttons for the Mods list: LB + RB belongs to the weapon wheel
UI.register("Interiors", page, { desc = "Find and open doors and interiors." })

---------------------------------------------------------------------------
-- Every frame
---------------------------------------------------------------------------

-- Once after loading: how long each question to the game takes, one of each a frame. For vise.log.
local costs, cost_round = {}, 0
local function timed(name, fn)
    local from = seconds()
    local a, b, c, d = fn()
    local cost = costs[name] or { 0, 0 }
    costs[name] = { cost[1] + seconds() - from, cost[2] + 1 }
    return a, b, c, d
end

local function measure()
    cost_round = cost_round + 1
    local id = ids[(cost_round * 97) % math.max(1, count) + 1]
    if id ~= nil then
        timed("loaded", function() return call("OBJECT::DOOR_SYSTEM_GET_IS_PHYSICS_LOADED", "u64->b", id) end)
        timed("state", function() refresh({ id = id }) end)
    end
    if cost_round == 12 then
        local out = {}
        for name, cost in pairs(costs) do
            out[#out + 1] = string.format("%s %.3f", name, cost[1] / cost[2] * 1000)
        end
        table.sort(out)
        log("milliseconds each: " .. table.concat(out, ", "))
    end
end

local was_dark = false

local function game_tick()
    -- Nothing while the game loads: doors and interiors come and go then.
    if call("CAMERA::IS_SCREEN_FADED_OUT", "->b") == true then
        if not was_dark then
            was_dark = true
            doors, jobs, tally, marks, near_doors, near_rooms = {}, {}, nil, {}, {}, {}
            at, round, grid_at, room_of_id, wanted = count, 0, 0, {}, {}
            for id, place in pairs(places) do -- asked for, but no answer yet
                if not place then
                    places[id] = nil
                end
            end
        end
        return
    end
    if was_dark then
        was_dark = false
        pass_wait, grid_wait = clock + 2, clock + 2
    end
    local me = call("PLAYER::PLAYER_PED_ID", "->h")
    if me == nil or not vise.native.handle_valid(me) then
        px, marks = nil, {}
        return
    end
    local x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, true)
    if type(x) ~= "number" or x ~= x then
        px, marks = nil, {}
        return
    end
    px, py, pz = x, y, z
    if clock >= forget_ids_at then
        forget_ids_at, room_of_id = clock + 10, {}
    end
    if cost_round < 12 and count > 0 then
        measure()
    end
    choose()
    if todo ~= nil then
        local id = todo
        todo = nil
        if id == "open" or id == "unlock" then
            do_all(id == "open")
        elseif id == "lock" then
            lock_again()
        elseif id == "find" then
            hurry_until, place_wait = clock + 10, clock
            tell(#wanted == 0 and "All doors around here are found." or "Finding " .. #wanted .. " doors: the game stutters for a moment.")
        else
            local room = near_rooms[tonumber(string.match(id, "^go(%d+)$") or "") or 0]
            if room ~= nil then
                tell(Nav.set_waypoint(room.x, room.y, room.z) and "The route is on your map." or "The game did not take the route.")
            end
        end
    end
    do_jobs()
    make_marks()
    keep_fresh()
    read_doors()
    look_around()
    if found_changed and clock >= save_at then
        save_at = clock + 10
        save_found()
    elseif places_changed and clock >= save_at then
        save_at = clock + 20
        save_places()
    end
end

local told = false
vise.on_tick(function(dt)
    clock += dt
    if not stopped and vise.native.available() then
        started = seconds()
        local ok, problem = pcall(game_tick)
        local took = seconds() - started
        strikes = took > TOO_SLOW and clock > hurry_until and strikes + 1 or math.max(0, strikes - 0.05)
        if strikes >= STRIKES then
            stopped, marks = true, {}
            tell("Interiors switched itself off: it was slowing the game down.")
            log(string.format("the last frame took %.1f ms", took * 1000))
        end
        if not ok and not reported.tick then
            reported.tick = true
            log("stopped by an error: " .. tostring(problem))
        end
        if not told and clock > 12 and round >= 4 and at >= count then
            told = true
            local loaded = 0
            for _ in pairs(doors) do
                loaded = loaded + 1
            end
            log(known .. " doors known to the game, " .. loaded .. " loaded with a place, " .. #wanted .. " still to find, " .. places_known .. " remembered, " .. #near_doors .. " within " .. range .. " m, " .. sums.Locked .. " locked, "
                .. sums.Sealed .. " sealed, " .. #found .. " interiors found")
        end
    end
    local ok, problem = pcall(UI.tick, dt)
    if not ok and not reported.ui then
        reported.ui = true
        log("menu failed: " .. tostring(problem))
    end
end)

vise.on_unload(function()
    if found_changed then
        save_found()
    end
    if places_changed then
        save_places()
    end
end)

log("loaded: overlay " .. overlay .. ", " .. #found .. " interiors remembered")
