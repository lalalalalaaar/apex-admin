-- Framework layer for Qbox (qbx_core) and QBCore (qb-core).
-- The rest of apex-admin only talks to `Bridge`, never to the framework directly.
-- This file is left open under escrow so servers with an edited core can adapt it.

Bridge = {}
local IS_SERVER = IsDuplicityVersion()

local function present(res)
    local s = GetResourceState(res)
    return s ~= 'missing' and s ~= 'unknown'
end

local fw = Config.Framework or 'auto'
if fw == 'auto' then
    -- qbx_core also "provides" qb-core, so check Qbox first
    if present('qbx_core') then fw = 'qbx'
    elseif present('qb-core') then fw = 'qb'
    else fw = 'none' end
end
if fw ~= 'qbx' and fw ~= 'qb' then
    print('^1[apex-admin] Qbox (qbx_core) or QBCore (qb-core) is required. Set Config.Framework to \'qbx\' or \'qb\', and start apex-admin after your core.^7')
    fw = present('qbx_core') and 'qbx' or 'qb'
end
Bridge.Name = fw

local QB
local function qb()
    if not QB then QB = exports['qb-core']:GetCoreObject() end
    return QB
end

-- ─────────────────────────────── callbacks ───────────────────────────────
-- Own request/response over net events, so callbacks behave the same on Qbox and QBCore.
local CB_REQ, CB_RES = 'apex-admin:cb:req', 'apex-admin:cb:res'

if IS_SERVER then
    local handlers = {}

    -- handler(source, cb, data)
    function Bridge.CreateCallback(name, handler)
        handlers[name] = handler
    end

    -- Flood guard: at most 40 requests a second per player; over that the caller gets nil at once
    local calls = {}
    AddEventHandler('playerDropped', function() calls[source] = nil end)

    RegisterNetEvent(CB_REQ, function(name, id, data)
        local src = source
        local handler = type(name) == 'string' and handlers[name]
        if not handler or type(id) ~= 'number' then return end
        local now, c = GetGameTimer(), calls[src]
        if not c or now - c.t >= 1000 then c = { t = now, n = 0 } calls[src] = c end
        c.n = c.n + 1
        if c.n > 40 then return TriggerClientEvent(CB_RES, src, id, nil) end
        handler(src, function(result)
            TriggerClientEvent(CB_RES, src, id, result)
        end, type(data) == 'table' and data or {})
    end)
else
    local pending, nextId = {}, 0

    -- Blocking call; returns the server's result. Use from a thread / NUI callback.
    function Bridge.Await(name, data)
        nextId = nextId + 1
        local p = promise.new()
        pending[nextId] = p
        TriggerServerEvent(CB_REQ, name, nextId, data)
        return Citizen.Await(p)
    end

    RegisterNetEvent(CB_RES, function(id, result)
        local p = pending[id]
        pending[id] = nil
        if p then p:resolve(result) end
    end)

    -- ─────────── notifications (Config.Notify) ───────────
    -- Each sender gets (msg, typ) with typ 'info' | 'success' | 'error' | 'warning'.
    -- Add your own here, or use Config.Notify = 'custom' with Config.CustomNotify in config.lua.
    local TITLE = 'Staff'
    local OXT = { info = 'inform', success = 'success', error = 'error', warning = 'warning' }
    local QBT = { info = 'primary', success = 'success', error = 'error', warning = 'error' }
    local NOTIFY = {
        framework = function(msg, typ)
            if fw == 'qbx' then return exports.qbx_core:Notify(msg, OXT[typ], 5000) end
            exports['qb-core']:GetCoreObject().Functions.Notify(msg, QBT[typ], 5000)
        end,
        ox_lib = function(msg, typ)
            TriggerEvent('ox_lib:notify', { title = TITLE, description = msg, type = OXT[typ], duration = 5000 })
        end,
        okokNotify = function(msg, typ) exports['okokNotify']:Alert(TITLE, msg, 5000, typ, false) end,
        mythic_notify = function(msg, typ) exports['mythic_notify']:DoHudText(OXT[typ], msg) end,
        pNotify = function(msg, typ)
            exports['pNotify']:SendNotification({ text = msg, type = typ, timeout = 5000, layout = 'centerRight' })
        end,
        ['t-notify'] = function(msg, typ) exports['t-notify']:Alert({ style = typ, message = msg, duration = 5000 }) end,
        brutal_notify = function(msg, typ) exports['brutal_notify']:SendAlert(TITLE, msg, 5000, typ, false) end,
        wasabi_notify = function(msg, typ) exports['wasabi_notify']:notify(TITLE, msg, 5000, typ) end,
        lation_ui = function(msg, typ) exports['lation_ui']:notify({ title = TITLE, message = msg, type = typ }) end,
        custom = function(msg, typ)
            if type(Config.CustomNotify) ~= 'function' then error('Config.CustomNotify is not a function') end
            Config.CustomNotify(msg, typ)
        end,
    }

    -- Shows a notification with the script chosen in Config.Notify.
    -- Returns false when it cannot ('apex', unknown name, script not started or it errors):
    -- apex-admin then shows its own.
    local warned = {}
    function Bridge.Notify(msg, typ)
        typ = OXT[typ] and typ or 'info'
        local name = Config.Notify or 'framework'
        local send = NOTIFY[name]
        if not send then return false end
        if name ~= 'framework' and name ~= 'custom' and GetResourceState(name) ~= 'started' then
            if not warned[name] then
                warned[name] = true
                print(('^3[apex-admin] Config.Notify = \'%s\' but that resource is not started; using apex-admin\'s own notifications^7'):format(name))
            end
            return false
        end
        local ok, err = pcall(send, msg, typ)
        if not ok and not warned[name .. ':err'] then
            warned[name .. ':err'] = true
            print(('^3[apex-admin] notification via %s failed: %s^7'):format(name, tostring(err)))
        end
        return ok
    end
end

-- ─────────────────────────────── server ───────────────────────────────
if not IS_SERVER then return end

local function player(src)
    if fw == 'qbx' then return exports.qbx_core:GetPlayer(src) end
    return qb().Functions.GetPlayer(src)
end

local function oxInv() return GetResourceState('ox_inventory') == 'started' end

-- Give money / item / set job always work on Qbox and QBCore
Bridge.HasEconomy = true

-- Character name, or nil when the character is not loaded yet
function Bridge.GetCharName(src)
    local p = player(src)
    local ci = p and p.PlayerData and p.PlayerData.charinfo
    if ci then return ('%s %s'):format(ci.firstname or '', ci.lastname or '') end
end

function Bridge.GetJobLabel(src)
    local p = player(src)
    local j = p and p.PlayerData and p.PlayerData.job
    if not j then return nil end
    local grade = type(j.grade) == 'table' and (j.grade.name or j.grade.level) or j.grade
    return ('%s - %s'):format(j.label or j.name, grade or '')
end

-- account: 'cash' | 'bank'
-- Logs why the core refused a money change, so server owners can see it in the console
local function moneyResult(what, src, account, amount, ok, res)
    if ok and res ~= false then return true end
    print(('^3[apex-admin] %s %s %s for %s refused by %s: %s^7'):format(what, amount, account, src,
        fw == 'qbx' and 'qbx_core' or 'qb-core', ok and 'returned false (balance too low, or a money hook blocked it)' or tostring(res)))
    return false
end

function Bridge.AddMoney(src, account, amount)
    if fw == 'qbx' then
        local ok, res = pcall(function() return exports.qbx_core:AddMoney(src, account, amount, 'apex-admin') end)
        return moneyResult('AddMoney', src, account, amount, ok, res)
    end
    local p = player(src)
    if not p then return false end
    local ok, res = pcall(p.Functions.AddMoney, account, amount, 'apex-admin')
    return moneyResult('AddMoney', src, account, amount, ok, res)
end

function Bridge.AddItem(src, item, count)
    if oxInv() then
        if not exports.ox_inventory:Items(item) then return false end
        return exports.ox_inventory:AddItem(src, item, count) and true or false
    end
    local p = player(src)
    if not p then return false end
    if fw == 'qb' and not qb().Shared.Items[item] then return false end
    return p.Functions.AddItem(item, count) and true or false
end

function Bridge.SetJob(src, job, grade)
    local p = player(src)
    if not p then return false end
    return p.Functions.SetJob(job, grade) and true or false
end

function Bridge.RemoveMoney(src, account, amount)
    if fw == 'qbx' then
        local ok, res = pcall(function() return exports.qbx_core:RemoveMoney(src, account, amount, 'apex-admin') end)
        return moneyResult('RemoveMoney', src, account, amount, ok, res)
    end
    local p = player(src)
    if not p then return false end
    local ok, res = pcall(p.Functions.RemoveMoney, account, amount, 'apex-admin')
    return moneyResult('RemoveMoney', src, account, amount, ok, res)
end

function Bridge.SetGang(src, gang, grade)
    local p = player(src)
    if not p then return false end
    return p.Functions.SetGang(gang, grade) and true or false
end

-- { { name, label, grades = { { grade, label } } } }, same shape as Bridge.GetJobs()
function Bridge.GetGangs()
    local gangs
    if fw == 'qbx' then gangs = exports.qbx_core:GetGangs() else gangs = qb().Shared.Gangs end
    local list = {}
    for name, g in pairs(gangs or {}) do
        local grades = {}
        for k, gr in pairs(g.grades or {}) do
            local n = tonumber(k)
            if n then grades[#grades + 1] = { grade = n, label = gr.name or gr.label or tostring(n) } end
        end
        table.sort(grades, function(a, b) return a.grade < b.grade end)
        list[#list + 1] = { name = name, label = g.label or name, grades = grades }
    end
    table.sort(list, function(a, b) return a.label < b.label end)
    return list
end

-- Sets stress to 0 (qb-hud / qbx_hud read the `stress` metadata)
function Bridge.RelieveStress(src)
    local p = player(src)
    if not p then return false end
    p.Functions.SetMetaData('stress', 0)
    TriggerClientEvent('hud:client:UpdateStress', src, 0)
    return true
end

-- Sets hunger and thirst to 100 (the `hunger` / `thirst` metadata the core and the HUD use)
function Bridge.FillNeeds(src)
    local p = player(src)
    if not p then return false end
    for _, key in ipairs({ 'hunger', 'thirst' }) do
        local ok = fw == 'qbx' and pcall(function() exports.qbx_core:SetMetadata(src, key, 100) end)
        if not ok then p.Functions.SetMetaData(key, 100) end
        Player(src).state:set(key, 100, true)   -- qbx_hud reads these state bags
    end
    TriggerClientEvent('hud:client:UpdateNeeds', src, 100, 100)   -- qb-hud
    return true
end

function Bridge.CitizenId(src)
    local p = player(src)
    return p and p.PlayerData and p.PlayerData.citizenid
end

-- Puts a car in the player's garage. Returns the plate, or nil + reason.
function Bridge.GiveCar(src, model, plate, garage)
    local p = player(src)
    if not p or not p.PlayerData then return nil end
    local cid, lic = p.PlayerData.citizenid, p.PlayerData.license
    if GetResourceState('qbx_vehicles') == 'started' then
        local ok, id = pcall(function()
            return exports.qbx_vehicles:CreatePlayerVehicle({ model = model, citizenid = cid, garage = garage, props = { plate = plate } })
        end)
        if not ok or not id then return nil end
        return plate
    end
    MySQL.insert.await('INSERT INTO player_vehicles (license, citizenid, vehicle, hash, mods, plate, garage, state) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        { lic, cid, model, joaat(model), json.encode({ plate = plate }), plate, garage, 1 })
    return plate
end

-- Opens a player's inventory for a staff member. Returns false when no supported inventory runs.
function Bridge.OpenPlayerInventory(staff, target)
    if oxInv() then
        exports.ox_inventory:forceOpenInventory(staff, 'player', target)
        return true
    end
    if GetResourceState('qb-inventory') == 'started' then
        local ok = pcall(function() exports['qb-inventory']:OpenInventoryById(staff, target) end)
        if ok then return true end
    end
    -- older qb-inventory, ps-inventory, lj-inventory open it from the staff member's client
    TriggerClientEvent('apex-admin:client:openinv', staff, 'otherplayer', target)
    return true
end

-- kind: 'stash' (by name), 'trunk' or 'glovebox' (by plate)
-- Returns true, or false + a locale key saying why.
local function trim(s) return (tostring(s or ''):gsub('^%s+', ''):gsub('%s+$', '')) end

local function vehicleByPlate(plate)
    plate = trim(plate):upper()
    for _, veh in ipairs(GetAllVehicles()) do
        if DoesEntityExist(veh) and trim(GetVehicleNumberPlateText(veh)):upper() == plate then return veh end
    end
end
Bridge.VehicleByPlate = vehicleByPlate

function Bridge.OpenStorage(staff, kind, id)
    if oxInv() then
        local ox = exports.ox_inventory
        if kind == 'stash' then
            -- "name:owner" (a personal stash, as the suggestions list it) or just "name"
            local name, owner = id:match('^(.-):(.+)$')
            if not name or name == '' then name, owner = id, nil end
            -- ox_inventory only opens stashes registered this session (by the script that owns them).
            -- When nothing registered it, register it here so its saved items load from the database.
            local okGet, inv = pcall(function() return ox:GetInventory(owner and { id = name, owner = owner } or name, owner or false) end)
            if not okGet or not inv then
                local okReg, err = pcall(function()
                    ox:RegisterStash(name, name, Config.StashSlots or 50, Config.StashWeight or 100000, owner and true or nil)
                end)
                if not okReg then print(('^3[apex-admin] RegisterStash %s failed: %s^7'):format(name, tostring(err))) return false, 'storage_failed' end
            end
            local ok, err = pcall(function()
                ox:forceOpenInventory(staff, 'stash', owner and { id = name, owner = owner } or name)
            end)
            if not ok then print(('^3[apex-admin] open stash %s failed: %s^7'):format(id, tostring(err))) return false, 'storage_failed' end
            return true
        end
        -- trunk / glovebox: ox_inventory opens them only while the vehicle exists in the world
        local veh = vehicleByPlate(id)
        if not veh then return false, 'veh_not_out' end
        local plate = trim(GetVehicleNumberPlateText(veh))
        local ok, err = pcall(function()
            ox:forceOpenInventory(staff, kind, { id = kind .. plate, netid = NetworkGetNetworkIdFromEntity(veh) })
        end)
        if not ok then print(('^3[apex-admin] open %s %s failed: %s^7'):format(kind, plate, tostring(err))) return false, 'storage_failed' end
        return true
    end
    if GetResourceState('qb-inventory') == 'started' then
        local ok = pcall(function()
            exports['qb-inventory']:OpenInventory(staff, kind == 'stash' and id or (kind .. '-' .. id))
        end)
        if ok then return true end
    end
    TriggerClientEvent('apex-admin:client:openinv', staff, kind, id)
    return true
end

-- { { name, label }, ... } of every item the inventory knows
function Bridge.GetItems()
    local list = {}
    local function add(name, label) list[#list + 1] = { name = name, label = label or name } end
    if oxInv() then
        for name, it in pairs(exports.ox_inventory:Items() or {}) do add(name, it.label) end
    elseif fw == 'qb' then
        for name, it in pairs(qb().Shared.Items or {}) do add(name, it.label) end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

-- { { name, label, grades = { { grade, label }, ... } }, ... }
function Bridge.GetJobs()
    local jobs
    if fw == 'qbx' then jobs = exports.qbx_core:GetJobs() else jobs = qb().Shared.Jobs end

    local list = {}
    for name, j in pairs(jobs or {}) do
        local grades = {}
        for k, g in pairs(j.grades or {}) do
            local n = tonumber(k) or tonumber(g.grade)
            if n then grades[#grades + 1] = { grade = n, label = g.label or g.name or tostring(n) } end
        end
        table.sort(grades, function(a, b) return a.grade < b.grade end)
        list[#list + 1] = { name = name, label = j.label or name, grades = grades }
    end
    table.sort(list, function(a, b) return a.label < b.label end)
    return list
end

-- { { name, label }, ... } of every weapon players can be given
function Bridge.GetWeapons()
    local list, seen = {}, {}
    local function add(name, label)
        if not name or seen[name:lower()] then return end
        seen[name:lower()] = true
        list[#list + 1] = { name = name, label = label or name }
    end
    if oxInv() then
        for name, it in pairs(exports.ox_inventory:Items() or {}) do
            if it.weapon then add(name, it.label) end
        end
    elseif fw == 'qb' then
        for _, w in pairs(qb().Shared.Weapons or {}) do add(w.name, w.label) end
    end
    table.sort(list, function(a, b) return tostring(a.label):lower() < tostring(b.label):lower() end)
    return list
end

-- { { model, label, brand }, ... }: names the core gives vehicles. Add-on cars often
-- have no game label, so the panel uses these first.
function Bridge.GetVehicleLabels()
    local list = {}
    local vehicles
    if fw == 'qbx' then
        local ok, v = pcall(function() return exports.qbx_core:GetVehiclesByName() end)
        vehicles = ok and v or nil
    else
        vehicles = qb().Shared.Vehicles
    end
    for key, v in pairs(vehicles or {}) do
        local model = v.model or key
        if type(model) == 'string' and model ~= '' then
            list[#list + 1] = { model = model:lower(), label = v.name or model, brand = v.brand or '' }
        end
    end
    return list
end

-- weapon must be a name from Bridge.GetWeapons()
function Bridge.GiveWeapon(src, weapon)
    if oxInv() then return exports.ox_inventory:AddItem(src, weapon, 1) and true or false end
    local p = player(src)
    return p and p.Functions.AddItem(weapon, 1) and true or false
end

-- ── inventory (view / remove / clear) ──

-- { items = { { slot, name, label, count } }, money = { cash =, bank = } }
function Bridge.GetInventory(src)
    local items, money = {}, {}
    local p = player(src)
    if oxInv() then
        for _, it in pairs(exports.ox_inventory:GetInventoryItems(src) or {}) do
            items[#items + 1] = { slot = it.slot, name = it.name, label = it.label or it.name, count = it.count }
        end
    elseif p and p.PlayerData then
        for _, it in pairs(p.PlayerData.items or {}) do
            items[#items + 1] = { slot = it.slot, name = it.name, label = it.label or it.name, count = it.amount or it.count }
        end
    end
    if p and p.PlayerData and p.PlayerData.money then
        money = { cash = p.PlayerData.money.cash, bank = p.PlayerData.money.bank }
    end
    table.sort(items, function(a, b) return (a.slot or 0) < (b.slot or 0) end)
    return { items = items, money = money }
end

function Bridge.RemoveItem(src, name, count, slot)
    if oxInv() then return exports.ox_inventory:RemoveItem(src, name, count, nil, slot) and true or false end
    local p = player(src)
    return p and p.Functions.RemoveItem(name, count, slot) and true or false
end

function Bridge.ClearInventory(src)
    if oxInv() then exports.ox_inventory:ClearInventory(src) return true end
    local p = player(src)
    if not p then return false end
    p.Functions.ClearInventory()
    return true
end

-- Keys for a vehicle a staff member just spawned (network id from their client)
function Bridge.GiveKeys(src, netId)
    local veh = 0
    for _ = 1, 20 do
        veh = NetworkGetEntityFromNetworkId(netId)
        if veh ~= 0 and DoesEntityExist(veh) then break end
        Wait(50)
    end
    if veh == 0 or not DoesEntityExist(veh) then return end
    if GetResourceState('qbx_vehiclekeys') == 'started' then
        exports.qbx_vehiclekeys:GiveKeys(src, veh)
    elseif GetResourceState('qb-vehiclekeys') == 'started' then
        TriggerClientEvent('vehiclekeys:client:SetOwner', src, GetVehicleNumberPlateText(veh))
    end
end

function Bridge.Revive(src)
    local ev = Config.ReviveEvent[fw]
    if ev and ev ~= '' then
        TriggerClientEvent(ev, src)
    else
        TriggerClientEvent('apex-admin:client:revive', src)
    end
end
