-- apex-admin v1.2 server: money / gang / car tools, inventories and stashes, actions for everyone,
-- routing buckets, mute / cuff / fun actions, player blips, plates and garage state.
-- Uses the helpers that server/main.lua shares through the global `Admin`.

local A = Admin
local Actions = A.Actions
local can, log, str, int, online, done, notify = A.can, A.log, A.str, A.int, A.online, A.done, A.notify

local function players()
    local list = {}
    for _, id in ipairs(GetPlayers()) do list[#list + 1] = tonumber(id) end
    return list
end

local function cleanPlate(v)
    v = str(v, 8)
    if not v then return nil end
    v = v:upper()
    return v:match('^[%w ]+$') and v or nil
end

-- ─────────────────────────────── money / gang / stress ───────────────────────────────

Actions.removemoney = { perm = 'removemoney', target = true, harmful = true, fn = function(src, t, d)
    local amount = int(d.amount, 1, Config.MaxGiveMoney)
    local account = d.account
    if account ~= 'cash' and account ~= 'bank' then return false, L('invalid_input') end
    if not amount then return false, L('amount_limit', Config.MaxGiveMoney) end
    if not Bridge.RemoveMoney(t, account, amount) then return false, L('core_refused', account) end
    log(src, 'removemoney', t, ('%s %s'):format(amount, account))
    return done(src, 'removemoney')
end }

Actions.setgang = { perm = 'setgang', target = true, fn = function(src, t, d)
    local gang = str(d.gang, 50)
    local grade = int(d.grade, 0, 100)
    if not gang or not gang:match('^[%w_%-]+$') or not grade then return false, L('invalid_input') end
    if not Bridge.SetGang(t, gang:lower(), grade) then return false, L('invalid_input') end
    log(src, 'setgang', t, ('%s %s'):format(gang:lower(), grade))
    return done(src, 'setgang')
end }

-- Hunger and thirst to 100. Same permission as "Remove stress" (the player's needs)
Actions.needs = { perm = 'stress', target = true, fn = function(src, t)
    if not Bridge.FillNeeds(t) then return false, L('invalid_input') end
    log(src, 'needs', t)
    return done(src, 'needs')
end }

Actions.stress = { perm = 'stress', target = true, fn = function(src, t)
    if not Bridge.RelieveStress(t) then return false, L('invalid_input') end
    log(src, 'stress', t)
    return done(src, 'stress')
end }

-- ─────────────────────────────── give car ───────────────────────────────

local function plateTaken(plate)
    return MySQL.scalar.await('SELECT 1 FROM player_vehicles WHERE plate = ? LIMIT 1', { plate }) ~= nil
end

local function newPlate()
    local chars = 'ABCDEFGHJKLMNPRSTUVWXYZ0123456789'
    for _ = 1, 20 do
        local p = ''
        for _ = 1, 8 do
            local i = math.random(1, #chars)
            p = p .. chars:sub(i, i)
        end
        if not plateTaken(p) then return p end
    end
end

Actions.givecar = { perm = 'givecar', target = true, fn = function(src, t, d)
    local model = str(d.model, 40)
    if not model then return false, L('invalid_input') end
    model = model:lower()
    -- garages only handle cars the core knows, so the model must be in its vehicle list
    local known = false
    for _, v in ipairs(A.getCatalog('vehlabels')) do
        if v.model == model then known = true break end
    end
    if not known then return false, L('car_unknown') end

    local plate
    if d.plate and d.plate ~= '' then
        plate = cleanPlate(d.plate)
        if not plate then return false, L('invalid_input') end
        if plateTaken(plate) then return false, L('plate_taken') end
    else
        plate = newPlate()
        if not plate then return false, L('invalid_input') end
    end
    local garage = (d.garage and d.garage ~= '') and str(d.garage, 50) or Config.GiveCar.Garage
    if not garage or not garage:match('^[%w_%-]+$') then return false, L('invalid_input') end

    if not Bridge.GiveCar(t, model, plate, garage) then return false, L('invalid_input') end
    notify(t, L('car_received', model, plate, garage), 'success')
    log(src, 'givecar', t, ('%s | %s | %s'):format(model, plate, garage))
    return done(src, 'givecar')
end }

-- ─────────────────────────────── inventories / stashes / garage ───────────────────────────────

Actions.openinv = { perm = 'openinv', target = true, harmful = true, fn = function(src, t)
    if t == src then return false, L('not_on_self') end
    Bridge.OpenPlayerInventory(src, t)
    log(src, 'openinv', t)
    return true
end }

-- ─────────────── trunk / glovebox of a parked vehicle (ox_inventory) ───────────────
-- ox_inventory opens a vehicle's storage only while the vehicle exists. For a parked one the saved items
-- (player_vehicles.trunk / glovebox) go into a temporary stash; when the staff member closes it, what is
-- left is written back. Slots are renumbered. If the owner takes the vehicle out meanwhile, nothing is
-- written (ox_inventory already loaded the old contents) and the staff member is told.
local parkedEdits = {}   -- [temporary stash id] = { plate, kind, staff }

local function openParked(src, kind, plate)
    local ok, row = pcall(function()
        return MySQL.single.await(('SELECT %s AS data FROM player_vehicles WHERE TRIM(plate) = ? LIMIT 1'):format(kind), { plate })
    end)
    if not ok or not row then return false, 'veh_not_out' end
    for _, e in pairs(parkedEdits) do
        if e.plate == plate and e.kind == kind then return false, 'storage_busy' end   -- one editor at a time
    end

    local okD, data = pcall(json.decode, row.data or '[]')
    local items = {}
    if okD and type(data) == 'table' then
        for _, it in pairs(data) do
            if type(it) == 'table' and it.name then items[#items + 1] = { it.name, tonumber(it.count) or 1, it.metadata } end
        end
    end
    local okC, id = pcall(function()
        return exports.ox_inventory:CreateTemporaryStash({
            label = ('%s · %s'):format(kind == 'trunk' and 'Trunk' or 'Glovebox', plate),
            slots = math.max(Config.StashSlots or 50, #items),
            maxWeight = Config.StashWeight or 100000,
            items = items,
        })
    end)
    if not okC or not id then
        print(('^3[apex-admin] parked %s %s: could not create the temporary stash: %s^7'):format(kind, plate, tostring(id)))
        return false, 'storage_failed'
    end
    parkedEdits[id] = { plate = plate, kind = kind, staff = src }
    exports.ox_inventory:forceOpenInventory(src, 'stash', id)
    log(src, 'edit' .. kind, nil, plate)
    return true
end

local function saveParked(id)
    local e = parkedEdits[id]
    if not e then return end
    parkedEdits[id] = nil
    if Bridge.VehicleByPlate and Bridge.VehicleByPlate(e.plate) then
        if online(e.staff) then notify(e.staff, L('storage_not_saved'), 'error') end
        print(('^3[apex-admin] %s %s not saved: the vehicle was taken out while it was open^7'):format(e.kind, e.plate))
        return
    end
    local out = {}
    for _, it in pairs(exports.ox_inventory:GetInventoryItems(id) or {}) do
        if type(it) == 'table' and it.name then
            out[#out + 1] = { name = it.name, count = it.count, slot = it.slot,
                metadata = (type(it.metadata) == 'table' and next(it.metadata)) and it.metadata or nil }
        end
    end
    MySQL.update.await(('UPDATE player_vehicles SET %s = ? WHERE TRIM(plate) = ?'):format(e.kind), { json.encode(out), e.plate })
    pcall(function() exports.ox_inventory:ClearInventory(id) end)   -- the temporary stash is not needed anymore
end

AddEventHandler('ox_inventory:closedInventory', function(_, inventoryId)
    if parkedEdits[inventoryId] then saveParked(inventoryId) end
end)

AddEventHandler('playerDropped', function()
    local src = source
    for id, e in pairs(parkedEdits) do
        if e.staff == src then saveParked(id) end
    end
end)

Actions.openstorage = { perm = 'storage', fn = function(src, _, d)
    local kind = d.kind
    local id
    if kind == 'trunk' or kind == 'glovebox' then
        id = cleanPlate(d.id)
    elseif kind == 'stash' then
        id = str(d.id, 50)
        if id and not id:match('^[%w_%-%.:]+$') then id = nil end
    end
    if not id then return false, L('invalid_input') end
    local opened, why = Bridge.OpenStorage(src, kind, id)
    if not opened and why == 'veh_not_out' and GetResourceState('ox_inventory') == 'started' then
        opened, why = openParked(src, kind, id)   -- vehicle in the garage: edit its saved items
    end
    if not opened then return false, L(why or 'not_supported') end
    log(src, 'open' .. kind, nil, id)
    return true
end }

Actions.garagestate = { perm = 'garage', fn = function(src, _, d)
    local plate = cleanPlate(d.plate)
    local st = int(d.state, 0, 1)
    if not plate or not st then return false, L('invalid_input') end
    local n = MySQL.update.await('UPDATE player_vehicles SET state = ? WHERE plate = ?', { st, plate })
    if not n or n < 1 then return false, L('plate_unknown') end
    log(src, 'garagestate', nil, ('%s -> %s'):format(plate, st == 1 and 'in garage' or 'out'))
    return done(src, 'garagestate')
end }

-- Changes the plate of the vehicle the staff member sits in, and of its garage record if it is owned
Actions.setplate = { perm = 'plate', fn = function(src, _, d)
    local plate = cleanPlate(d.plate)
    local veh = GetVehiclePedIsIn(GetPlayerPed(src), false)
    if not plate then return false, L('invalid_input') end
    if veh == 0 then return false, L('not_in_vehicle') end
    if plateTaken(plate) then return false, L('plate_taken') end
    local old = (GetVehicleNumberPlateText(veh) or ''):gsub('^%s+', ''):gsub('%s+$', '')
    if old ~= '' then
        MySQL.update.await("UPDATE player_vehicles SET mods = JSON_SET(mods, '$.plate', ?) WHERE plate = ? AND JSON_VALID(mods)", { plate, old })
        MySQL.update.await('UPDATE player_vehicles SET plate = ? WHERE plate = ?', { plate, old })
    end
    SetVehicleNumberPlateText(veh, plate)
    Bridge.GiveKeys(src, NetworkGetNetworkIdFromEntity(veh))
    log(src, 'setplate', nil, ('%s -> %s'):format(old, plate))
    return done(src, 'setplate')
end }

-- Clears the inventory of a character that is not online, by citizen id
Actions.clearinvoffline = { perm = 'clearinv', fn = function(src, _, d)
    local cid = str(d.citizenid, 20)
    if not cid or not cid:match('^[%w]+$') then return false, L('invalid_input') end
    for _, id in ipairs(players()) do
        if Bridge.CitizenId(id) == cid then return false, L('use_online') end
    end
    local row = MySQL.single.await('SELECT license, charinfo FROM players WHERE citizenid = ?', { cid })
    if not row then return false, L('citizen_unknown') end
    local r = row.license and A.rankOfLicense and A.rankOfLicense(row.license)
    if r and r.level >= A.level(src) then return false, L('higher_rank') end
    MySQL.update.await("UPDATE players SET inventory = '[]' WHERE citizenid = ?", { cid })
    local okC, ci = pcall(json.decode, row.charinfo or '')
    if not okC or type(ci) ~= 'table' then ci = {} end
    log(src, 'clearinv', { name = ('%s %s (%s)'):format(ci.firstname or '', ci.lastname or '', cid), license = row.license }, 'offline')
    return done(src, 'clearinv')
end }

-- ─────────────────────────────── everyone ───────────────────────────────

Actions.reviveall = { perm = 'massactions', fn = function(src)
    for _, id in ipairs(players()) do
        Bridge.Revive(id)
        notify(id, L('revived'), 'success')
    end
    log(src, 'reviveall')
    return done(src, 'reviveall')
end }

Actions.reviveradius = { perm = 'massactions', fn = function(src, _, d)
    local radius = int(d.radius, 1, 1000)
    if not radius then return false, L('invalid_input') end
    local c = GetEntityCoords(GetPlayerPed(src))
    local n = 0
    for _, id in ipairs(players()) do
        if #(GetEntityCoords(GetPlayerPed(id)) - c) <= radius then
            Bridge.Revive(id)
            notify(id, L('revived'), 'success')
            n = n + 1
        end
    end
    log(src, 'reviveradius', nil, ('%sm, %s players'):format(radius, n))
    return done(src, ('reviveradius (%s)'):format(n))
end }

Actions.giveitemall = { perm = 'massactions', fn = function(src, _, d)
    local item = str(d.item, 64)
    local count = int(d.count, 1, Config.MaxGiveItem)
    if not item or not item:match('^[%w_%-]+$') or not count then return false, L('invalid_input') end
    item = item:lower()
    local n = 0
    for _, id in ipairs(players()) do
        if Bridge.AddItem(id, item, count) then n = n + 1 end
    end
    if n == 0 then return false, L('invalid_input') end
    log(src, 'giveitemall', nil, ('%sx %s to %s players'):format(count, item, n))
    return done(src, 'giveitemall')
end }

Actions.givemoneyall = { perm = 'massactions', fn = function(src, _, d)
    local amount = int(d.amount, 1, Config.MaxGiveMoney)
    local account = d.account
    if account ~= 'cash' and account ~= 'bank' then return false, L('invalid_input') end
    if not amount then return false, L('amount_limit', Config.MaxGiveMoney) end
    local n = 0
    for _, id in ipairs(players()) do
        if Bridge.AddMoney(id, account, amount) then n = n + 1 end
    end
    log(src, 'givemoneyall', nil, ('%s %s to %s players'):format(amount, account, n))
    return done(src, 'givemoneyall')
end }

-- ─────────────────────────────── routing bucket ───────────────────────────────

Actions.setbucket = { perm = 'bucket', target = true, harmful = true, fn = function(src, t, d)
    local b = int(d.bucket, 0, 65535)
    if not b then return false, L('invalid_input') end
    SetPlayerRoutingBucket(t, b)
    log(src, 'setbucket', t, tostring(b))
    return done(src, 'setbucket')
end }

-- ─────────────────────────────── clothing / vehicle of a player ───────────────────────────────

Actions.clothing = { perm = 'clothing', target = true, fn = function(src, t)
    TriggerClientEvent('apex-admin:client:clothing', t)
    log(src, 'clothing', t)
    return done(src, 'clothing')
end }

Actions.fixplayerveh = { perm = 'fixvehicle', target = true, fn = function(src, t)
    if GetVehiclePedIsIn(GetPlayerPed(t), false) == 0 then return false, L('target_no_vehicle') end
    TriggerClientEvent('apex-admin:client:fixveh', t)
    log(src, 'fixplayerveh', t)
    return done(src, 'fixplayerveh')
end }

-- ─────────────────────────────── mute / cuff / fun ───────────────────────────────

local muted, cuffed = {}, {}

-- Mumble mute through the native, so it works with pma-voice and any other Mumble voice script.
-- Only other players notice it: the muted player can still talk, nobody hears them.
Actions.mute = { perm = 'mute', target = true, harmful = true, fn = function(src, t)
    muted[t] = not muted[t] or nil
    MumbleSetPlayerMuted(t, muted[t] == true)
    notify(t, L(muted[t] and 'muted' or 'unmuted'), 'warning')
    log(src, muted[t] and 'mute' or 'unmute', t)
    return done(src, muted[t] and 'mute' or 'unmute')
end }

Actions.cuff = { perm = 'cuff', target = true, harmful = true, fn = function(src, t)
    cuffed[t] = not cuffed[t] or nil
    TriggerClientEvent('apex-admin:client:cuff', t, cuffed[t] == true)
    log(src, cuffed[t] and 'cuff' or 'uncuff', t)
    return done(src, cuffed[t] and 'cuff' or 'uncuff')
end }

Actions.drunk = { perm = 'troll', target = true, harmful = true, fn = function(src, t)
    TriggerClientEvent('apex-admin:client:drunk', t)
    log(src, 'drunk', t)
    return done(src, 'drunk')
end }

Actions.fire = { perm = 'troll', target = true, harmful = true, fn = function(src, t)
    TriggerClientEvent('apex-admin:client:fire', t)
    log(src, 'fire', t)
    return done(src, 'fire')
end }

Actions.explode = { perm = 'troll', target = true, harmful = true, fn = function(src, t)
    TriggerClientEvent('apex-admin:client:explode', t)
    log(src, 'explode', t)
    return done(src, 'explode')
end }

local SOUNDS = { alert = true, beep = true, bell = true }
Actions.sound = { perm = 'troll', target = true, harmful = true, fn = function(src, t, d)
    if not SOUNDS[d.sound] then return false, L('invalid_input') end
    TriggerClientEvent('apex-admin:client:sound', t, d.sound)
    log(src, 'sound', t, d.sound)
    return done(src, 'sound')
end }

AddEventHandler('playerDropped', function()
    muted[source], cuffed[source] = nil, nil
end)

-- Extra fields for the player detail view
A.playerExtras = function(id)
    return { muted = muted[id] == true, cuffed = cuffed[id] == true }
end

-- ─────────────────────────────── player blips ───────────────────────────────

local blipAsk = {}
Bridge.CreateCallback('apex-admin:getBlips', function(src, cb)
    if not can(src, 'playerblips') then return cb({}) end
    local now = GetGameTimer()
    if blipAsk[src] and now - blipAsk[src] < 1000 then return cb(nil) end
    blipAsk[src] = now
    local list = {}
    for _, id in ipairs(players()) do
        if id ~= src then
            local ped = GetPlayerPed(id)
            local c = GetEntityCoords(ped)
            list[#list + 1] = { id = id, name = GetPlayerName(id), x = c.x, y = c.y, z = c.z, h = GetEntityHeading(ped),
                veh = GetVehiclePedIsIn(ped, false) ~= 0 }
        end
    end
    cb(list)
end)

AddEventHandler('playerDropped', function() blipAsk[source] = nil end)

-- Trunk / glovebox of a plate: how many items each holds and whether the vehicle is out (ox_inventory
-- saves both in player_vehicles). { found, out, trunk = n|nil, glovebox = n|nil }
local function countItems(raw)
    local ok, data = pcall(json.decode, raw or '[]')
    local n = 0
    if ok and type(data) == 'table' then for _ in pairs(data) do n = n + 1 end end
    return n
end

Bridge.CreateCallback('apex-admin:vehStorage', function(src, cb, d)
    local plate = type(d) == 'table' and cleanPlate(d.plate)
    if not can(src, 'storage') or not plate then return cb({}) end
    local veh = Bridge.VehicleByPlate and Bridge.VehicleByPlate(plate)
    local res = { out = veh ~= nil, found = veh ~= nil }
    if A.tableExists('player_vehicles') then
        local ok, row = pcall(function()
            return MySQL.single.await('SELECT trunk, glovebox FROM player_vehicles WHERE TRIM(plate) = ? LIMIT 1', { plate })
        end)
        if not ok then   -- no trunk / glovebox columns (not ox_inventory): only check the plate is owned
            row = MySQL.single.await('SELECT plate FROM player_vehicles WHERE TRIM(plate) = ? LIMIT 1', { plate })
        end
        if row then
            res.found = true
            if ok then res.trunk, res.glovebox = countItems(row.trunk), countItems(row.glovebox) end
        end
    end
    cb(res)
end)

-- Who has their own copy of a stash (ox_inventory personal stashes share one name, one row per owner).
-- { { owner = citizenid or '' (shared copy), name = character name, items = n, online = bool }, ... }
Bridge.CreateCallback('apex-admin:stashOwners', function(src, cb, d)
    local name = type(d) == 'table' and str(d.name, 50)
    if not can(src, 'storage') or not name or not A.tableExists('ox_inventory') then return cb({}) end

    local withPlayers = A.tableExists('players')
    local rows = MySQL.query.await(withPlayers
        and [[SELECT i.owner, i.data, p.charinfo FROM ox_inventory i
              LEFT JOIN players p ON p.citizenid = i.owner WHERE i.name = ? LIMIT 500]]
        or 'SELECT owner, data FROM ox_inventory WHERE name = ? LIMIT 500', { name }) or {}

    local onlineCids = {}
    for _, id in ipairs(GetPlayers()) do
        local cid = Bridge.CitizenId(tonumber(id))
        if cid then onlineCids[cid] = true end
    end

    local out = {}
    for _, r in ipairs(rows) do
        local owner = r.owner and tostring(r.owner) or ''
        local items = 0
        local okD, data = pcall(json.decode, r.data or '[]')
        if okD and type(data) == 'table' then for _ in pairs(data) do items = items + 1 end end
        local charName
        local okC, ci = pcall(json.decode, r.charinfo or '')
        if okC and type(ci) == 'table' and ci.firstname then charName = ('%s %s'):format(ci.firstname, ci.lastname or '') end
        out[#out + 1] = { owner = owner, name = charName, items = items, online = onlineCids[owner] == true }
    end
    -- shared copy first, then by character name
    table.sort(out, function(a, b)
        if (a.owner == '') ~= (b.owner == '') then return a.owner == '' end
        return (a.name or a.owner) < (b.name or b.owner)
    end)
    cb(out)
end)
