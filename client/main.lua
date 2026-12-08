-- apex-admin client: menu, noclip, spectate, self toggles and target-side effects.
-- Nothing here is trusted by the server; staff-only effects are approved by a server callback first.

local menuOpen = false
local state = { noclip = false, godmode = false, invisible = false }
local spectating = nil          -- { id, name, ret = vector3, ped }
local frozenByStaff = false
local speedIdx = Config.NoclipDefaultSpeed
local ncEntity = nil
local loopRunning = false
local applied = { hidden = false, invincible = false }
local lastFollow = 0
local stopSpectate              -- forward declaration

local NC_DISABLE = { 14, 15, 16, 17, 19, 20, 21, 22, 23, 24, 25, 30, 31, 32, 33, 34, 35, 36, 44, 75, 85, 241, 242 }

-- Config.Notify: 'framework' = the server's own notifications (Qbox / QBCore), 'apex' = apex-admin's
local function notify(msg, typ)
    if Bridge.Notify and Bridge.Notify(msg, typ) then return end
    SendNUIMessage({ action = 'toast', text = msg, type = typ or 'info' })
end

-- Shared with client/tools.lua (loaded after this file)
ClientAdmin = { extraState = {} }

local function selfSnapshot()
    local s = { noclip = state.noclip, godmode = state.godmode, invisible = state.invisible }
    for k, v in pairs(ClientAdmin.extraState) do s[k] = v end
    return s
end

local function anyActive()
    return state.noclip or state.godmode or state.invisible or spectating ~= nil
end

-- Applies visibility / invincibility from the flags. Only resets what we set ourselves,
-- so other scripts that make the player invincible are not overridden.
local function sync(ped)
    local hidden = state.invisible or state.noclip or spectating ~= nil
    if hidden then
        SetEntityVisible(ped, false, false)
        SetLocalPlayerVisibleLocally(true)
        SetEntityAlpha(ped, 120, false)
    elseif applied.hidden then
        SetEntityVisible(ped, true, false)
        ResetEntityAlpha(ped)
    end
    applied.hidden = hidden

    local inv = state.godmode or state.noclip or spectating ~= nil
    if inv then
        SetEntityInvincible(ped, true)
        SetPlayerInvincible(PlayerId(), true)
    elseif applied.invincible then
        SetEntityInvincible(ped, false)
        SetPlayerInvincible(PlayerId(), false)
    end
    applied.invincible = inv
end

-- ─────────────────────────────── noclip ───────────────────────────────

local function noclipEntity(ped)
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped then return veh end
    return ped
end

local function grab(ent)
    SetEntityCollision(ent, false, false)
    FreezeEntityPosition(ent, true)
end

local function noclipTick(ped)
    if not ncEntity or not DoesEntityExist(ncEntity) then
        ncEntity = noclipEntity(ped)
        grab(ncEntity)
    end

    for i = 1, #NC_DISABLE do DisableControlAction(0, NC_DISABLE[i], true) end

    if IsDisabledControlJustPressed(0, 241) and speedIdx < #Config.NoclipSpeeds then
        speedIdx = speedIdx + 1
        SendNUIMessage({ action = 'noclip', state = true, speed = speedIdx })
    elseif IsDisabledControlJustPressed(0, 242) and speedIdx > 1 then
        speedIdx = speedIdx - 1
        SendNUIMessage({ action = 'noclip', state = true, speed = speedIdx })
    end

    local speed = Config.NoclipSpeeds[speedIdx]
    if IsDisabledControlPressed(0, 21) then speed = speed * 3.0 end      -- SHIFT
    if IsDisabledControlPressed(0, 19) then speed = speed * 0.25 end     -- ALT

    local rot = GetGameplayCamRot(2)
    local rx, rz = math.rad(rot.x), math.rad(rot.z)
    local cx = math.abs(math.cos(rx))
    local fwd = vector3(-math.sin(rz) * cx, math.cos(rz) * cx, math.sin(rx))
    local right = vector3(math.cos(rz), math.sin(rz), 0.0)
    local up = vector3(0.0, 0.0, 1.0)

    local move = vector3(0.0, 0.0, 0.0)
    if IsDisabledControlPressed(0, 32) then move = move + fwd end       -- W
    if IsDisabledControlPressed(0, 33) then move = move - fwd end       -- S
    if IsDisabledControlPressed(0, 34) then move = move - right end     -- A
    if IsDisabledControlPressed(0, 35) then move = move + right end     -- D
    if IsDisabledControlPressed(0, 22) then move = move + up end        -- SPACE
    if IsDisabledControlPressed(0, 36) then move = move - up end        -- CTRL

    local pos = GetEntityCoords(ncEntity)
    if #move > 0.0 then pos = pos + norm(move) * speed * GetFrameTime() end
    SetEntityCoordsNoOffset(ncEntity, pos.x, pos.y, pos.z, true, true, true)
    SetEntityHeading(ncEntity, rot.z)
end

local function startLoop()
    if loopRunning then return end
    loopRunning = true
    CreateThread(function()
        while anyActive() do
            local ped = PlayerPedId()
            sync(ped)
            if state.noclip then noclipTick(ped) end
            if spectating then
                -- spectate housekeeping (inline to keep one per-frame thread)
                local s = spectating
                if s.ped then
                    if IsControlJustPressed(0, 177) or IsDisabledControlJustPressed(0, 177) then
                        stopSpectate()
                    else
                        local pl = GetPlayerFromServerId(s.id)
                        local tped = pl ~= -1 and GetPlayerPed(pl) or 0
                        if tped == 0 or not DoesEntityExist(tped) then
                            stopSpectate()
                        else
                            if tped ~= s.ped then
                                s.ped = tped
                                NetworkSetInSpectatorMode(true, tped)
                            end
                            local now = GetGameTimer()
                            if now - lastFollow > 500 then
                                -- keep our hidden ped under the target so they stay in scope
                                lastFollow = now
                                local c = GetEntityCoords(tped)
                                SetEntityCoords(ped, c.x, c.y, c.z - 15.0, false, false, false, false)
                            end
                        end
                    end
                end
            end
            Wait(0)
        end
        sync(PlayerPedId())   -- everything off: restore what we changed
        loopRunning = false
    end)
end

local function setNoclip(on)
    local ped = PlayerPedId()
    if on then
        ncEntity = noclipEntity(ped)
        grab(ncEntity)
    elseif ncEntity then
        if DoesEntityExist(ncEntity) then
            SetEntityCollision(ncEntity, true, true)
            FreezeEntityPosition(ncEntity, false)
            -- drop onto the ground below instead of falling
            local c = GetEntityCoords(ncEntity)
            local found, z = GetGroundZFor_3dCoord(c.x, c.y, c.z, false)
            if found then SetEntityCoords(ncEntity, c.x, c.y, z, false, false, false, false) end
        end
        ncEntity = nil
    end
    state.noclip = on
    SendNUIMessage({ action = 'noclip', state = on, speed = speedIdx })
    if on then startLoop() end
end

-- ─────────────────────────────── teleport ───────────────────────────────

local function teleportToWaypoint()
    local blip = GetFirstBlipInfoId(8)
    if not DoesBlipExist(blip) then return false end
    local c = GetBlipInfoIdCoord(blip)
    local ped = PlayerPedId()
    if ClientAdmin.markBack then ClientAdmin.markBack() end
    local ent = noclipEntity(ped)
    FreezeEntityPosition(ent, true)
    local placed = false
    for z = 1000.0, 0.0, -50.0 do
        SetPedCoordsKeepVehicle(ped, c.x, c.y, z)
        RequestCollisionAtCoord(c.x, c.y, z)
        Wait(40)
        local found, gz = GetGroundZFor_3dCoord(c.x, c.y, z, false)
        if found then
            SetPedCoordsKeepVehicle(ped, c.x, c.y, gz + 1.0)
            placed = true
            break
        end
    end
    if not placed then SetPedCoordsKeepVehicle(ped, c.x, c.y, 100.0) end
    if not state.noclip then FreezeEntityPosition(ent, false) end
    return true
end

-- ─────────────────────────────── self toggles ───────────────────────────────

-- Returns the new state (or nil for one-shot actions)
local function toggleSelf(name)
    if name == 'tpm' then
        if not DoesBlipExist(GetFirstBlipInfoId(8)) then return notify(L('no_waypoint'), 'error') end
        if not Bridge.Await('apex-admin:self', { name = 'tpm' }) then return notify(L('no_permission'), 'error') end
        teleportToWaypoint()
        return nil
    end
    if state[name] == nil then
        -- infinite ammo, player names / blips, coords, delete laser live in client/tools.lua
        if ClientAdmin.extraToggle then return ClientAdmin.extraToggle(name) end
        return nil
    end
    if name == 'noclip' and spectating then return state.noclip end

    local new = not state[name]
    if not Bridge.Await('apex-admin:self', { name = name, state = new }) then
        notify(L('no_permission'), 'error')
        return state[name]
    end

    if name == 'noclip' then
        setNoclip(new)
    else
        state[name] = new
        if new then startLoop() end
    end
    SendNUIMessage({ action = 'self', self = selfSnapshot() })
    return new
end

-- ─────────────────────────────── spectate ───────────────────────────────

stopSpectate = function()
    local s = spectating
    if not s then return end
    spectating = nil
    NetworkSetInSpectatorMode(false, s.ped or PlayerPedId())
    local ped = PlayerPedId()
    RequestCollisionAtCoord(s.ret.x, s.ret.y, s.ret.z)
    SetEntityCoords(ped, s.ret.x, s.ret.y, s.ret.z, false, false, false, false)
    FreezeEntityPosition(ped, false)
    SetEntityCollision(ped, true, true)
    TriggerServerEvent('apex-admin:server:action', 'spectate_end')
end

RegisterNetEvent('apex-admin:client:spectate', function(target, name, coords)
    if spectating then stopSpectate() end
    if state.noclip then setNoclip(false) end

    local ped = PlayerPedId()
    spectating = { id = target, name = name, ret = GetEntityCoords(ped) }
    startLoop()
    FreezeEntityPosition(ped, true)
    SetEntityCollision(ped, false, false)
    SetEntityCoords(ped, coords.x, coords.y, coords.z - 15.0, false, false, false, false)

    local tped
    local deadline = GetGameTimer() + 5000
    while GetGameTimer() < deadline and spectating do
        local pl = GetPlayerFromServerId(target)
        if pl ~= -1 and DoesEntityExist(GetPlayerPed(pl)) then
            tped = GetPlayerPed(pl)
            break
        end
        Wait(100)
    end
    if not spectating then return end
    if not tped then
        notify(L('spectate_failed'), 'error')
        return stopSpectate()
    end
    spectating.ped = tped
    NetworkSetInSpectatorMode(true, tped)
    notify(L('spectate_help', name), 'info')
end)

-- ─────────────────────────────── effects from staff ───────────────────────────────

RegisterNetEvent('apex-admin:client:freeze', function(on)
    frozenByStaff = on
    if not on then
        local ped = PlayerPedId()
        local veh = GetVehiclePedIsIn(ped, false)
        FreezeEntityPosition(veh ~= 0 and veh or ped, false)
        return
    end
    CreateThread(function()
        while frozenByStaff do
            local ped = PlayerPedId()
            local veh = GetVehiclePedIsIn(ped, false)
            FreezeEntityPosition(veh ~= 0 and veh or ped, true)
            Wait(500)
        end
    end)
end)

RegisterNetEvent('apex-admin:client:revive', function()
    local ped = PlayerPedId()
    local c = GetEntityCoords(ped)
    NetworkResurrectLocalPlayer(c.x, c.y, c.z, GetEntityHeading(ped), true, false)
    ped = PlayerPedId()
    SetEntityHealth(ped, GetEntityMaxHealth(ped))
    ClearPedBloodDamage(ped)
    ClearPedTasksImmediately(ped)
end)

RegisterNetEvent('apex-admin:client:heal', function()
    local ped = PlayerPedId()
    SetEntityHealth(ped, GetEntityMaxHealth(ped))
    ClearPedBloodDamage(ped)
end)

RegisterNetEvent('apex-admin:client:kill', function()
    SetEntityHealth(PlayerPedId(), 0)
end)

RegisterNetEvent('apex-admin:client:warn', function(text)
    SendNUIMessage({ action = 'warn', text = text })
end)

RegisterNetEvent('apex-admin:client:announce', function(text, by)
    SendNUIMessage({ action = 'announce', title = L('announcement'), text = text, by = by })
end)

RegisterNetEvent('apex-admin:client:notify', function(msg, typ)
    notify(msg, typ)
end)

RegisterNetEvent('apex-admin:client:staffchat', function(m)
    SendNUIMessage({ action = 'staffchat', msg = m, sound = Config.Sounds })
end)

RegisterNetEvent('apex-admin:client:ping', function(kind)
    SendNUIMessage({ action = 'ping', kind = kind, sound = Config.Sounds })
end)

-- Saved-location teleport (approved and logged by the server)
RegisterNetEvent('apex-admin:client:teleport', function(x, y, z, h)
    if ClientAdmin.markBack then ClientAdmin.markBack() end
    local ped = PlayerPedId()
    RequestCollisionAtCoord(x, y, z)
    SetPedCoordsKeepVehicle(ped, x, y, z)
    SetEntityHeading(GetVehiclePedIsIn(ped, false) ~= 0 and GetVehiclePedIsIn(ped, false) or ped, h or 0.0)
end)

RegisterNetEvent('apex-admin:client:screenshot', function(url, name)
    SendNUIMessage({ action = 'screenshot', url = url, name = name })
end)

RegisterNetEvent('apex-admin:client:refresh', function(tab)
    if menuOpen then SendNUIMessage({ action = 'refresh', tab = tab }) end
end)

-- ─────────────────────────────── vehicles ───────────────────────────────

-- Vehicle and ped lists are built again when any resource starts or stops,
-- so a car or ped pack added with `ensure` shows up without restarting apex-admin
local vehicleCache, pedCache
local function dropCatalogs() vehicleCache, pedCache = nil, nil end
AddEventHandler('onClientResourceStart', dropCatalogs)
AddEventHandler('onClientResourceStop', dropCatalogs)

-- Every vehicle model the client has streamed, add-ons included
local function vehicleCatalog()
    if vehicleCache then return vehicleCache end
    -- Names from the framework's vehicle list come first: add-on cars often have no game label
    local named = {}
    for _, v in ipairs(Bridge.Await('apex-admin:getCatalog', { kind = 'vehlabels' }) or {}) do named[v.model] = v end
    local list = {}
    for _, model in ipairs(GetAllVehicleModels()) do
        local hash = joaat(model)
        local disp = GetDisplayNameFromVehicleModel(hash)
        local label = GetLabelText(disp)
        if label == 'NULL' then label = disp end
        local make = GetMakeNameFromVehicleModel(hash) or ''
        local makeLabel = make ~= '' and GetLabelText(make) or ''
        if makeLabel == 'NULL' then makeLabel = make end
        local fwv = named[model:lower()]
        if fwv then
            label = fwv.label ~= '' and fwv.label or label
            if fwv.brand ~= '' then makeLabel = fwv.brand end
        end
        if label == 'CARNOTFOUND' or label == '' then label = model end
        list[#list + 1] = { model = model:lower(), label = label, make = makeLabel, class = GetVehicleClassFromName(hash) }
    end
    table.sort(list, function(a, b) return a.label:lower() < b.label:lower() end)
    vehicleCache = list
    return list
end

-- The vehicle the player is in, or the last one they used if it is close
local function nearbyVehicle()
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 then return veh end
    veh = GetVehiclePedIsIn(ped, true)
    if veh ~= 0 and DoesEntityExist(veh) and #(GetEntityCoords(veh) - GetEntityCoords(ped)) < 10.0 then return veh end
    return 0
end

local function takeControl(veh)
    NetworkRequestControlOfEntity(veh)
    local deadline = GetGameTimer() + 1000
    while not NetworkHasControlOfEntity(veh) and GetGameTimer() < deadline do
        Wait(10)
        NetworkRequestControlOfEntity(veh)
    end
end

local function spawnVehicle(model)
    if type(model) ~= 'string' or not model:match('^[%w_]+$') then return notify(L('invalid_input'), 'error') end
    local hash = joaat(model)
    if not IsModelInCdimage(hash) or not IsModelAVehicle(hash) then return notify(L('invalid_input'), 'error') end
    if not Bridge.Await('apex-admin:self', { name = 'spawnvehicle', model = model }) then
        return notify(L('no_permission'), 'error')
    end

    RequestModel(hash)
    local deadline = GetGameTimer() + 8000
    while not HasModelLoaded(hash) and GetGameTimer() < deadline do Wait(10) end
    if not HasModelLoaded(hash) then return notify(L('invalid_input'), 'error') end

    if state.noclip then setNoclip(false) end
    local ped = PlayerPedId()
    local old = GetVehiclePedIsIn(ped, false)
    if old ~= 0 and GetPedInVehicleSeat(old, -1) == ped then
        takeControl(old)
        SetEntityAsMissionEntity(old, true, true)
        DeleteVehicle(old)
    end

    local c, h = GetEntityCoords(ped), GetEntityHeading(ped)
    local veh = CreateVehicle(hash, c.x, c.y, c.z, h, true, false)
    SetModelAsNoLongerNeeded(hash)
    SetPedIntoVehicle(ped, veh, -1)
    SetVehicleOnGroundProperly(veh)
    SetVehicleNumberPlateText(veh, ('ADMIN%03d'):format(math.random(0, 999)))
    SetVehicleFuelLevel(veh, 100.0)
    SetVehRadioStation(veh, 'OFF')
    SetVehicleEngineOn(veh, true, true, false)

    local tries = 0
    while not NetworkGetEntityIsNetworked(veh) and tries < 50 do
        Wait(20)
        tries = tries + 1
    end
    TriggerServerEvent('apex-admin:server:action', 'givekeys', nil, { net = NetworkGetNetworkIdFromEntity(veh) })
    notify(L('vehicle_spawned', model), 'success')
end

local function fixVehicle()
    local veh = nearbyVehicle()
    if veh == 0 then return notify(L('not_in_vehicle'), 'error') end
    if not Bridge.Await('apex-admin:self', { name = 'fixvehicle' }) then return notify(L('no_permission'), 'error') end
    takeControl(veh)
    SetVehicleFixed(veh)
    SetVehicleDeformationFixed(veh)
    SetVehicleEngineHealth(veh, 1000.0)
    SetVehicleBodyHealth(veh, 1000.0)
    SetVehiclePetrolTankHealth(veh, 1000.0)
    SetVehicleDirtLevel(veh, 0.0)
    notify(L('action_done', 'fix'), 'success')
end

local function deleteVehicle()
    local veh = nearbyVehicle()
    if veh == 0 then return notify(L('not_in_vehicle'), 'error') end
    if not Bridge.Await('apex-admin:self', { name = 'deletevehicle' }) then return notify(L('no_permission'), 'error') end
    takeControl(veh)
    SetEntityAsMissionEntity(veh, true, true)
    DeleteVehicle(veh)
    notify(L('action_done', 'delete'), 'success')
end

-- Max performance upgrade and paint for the vehicle the staff member is in
local PERF_MODS = { 11, 12, 13, 15, 16 }   -- engine, brakes, transmission, suspension, armour

local function tuneVehicle(op, data)
    local veh = nearbyVehicle()
    if veh == 0 then return notify(L('not_in_vehicle'), 'error') end
    if not Bridge.Await('apex-admin:self', { name = 'tunevehicle' }) then return notify(L('no_permission'), 'error') end
    takeControl(veh)
    SetVehicleModKit(veh, 0)
    if op == 'upgrade' then
        for _, mod in ipairs(PERF_MODS) do
            local n = GetNumVehicleMods(veh, mod)
            if n > 0 then SetVehicleMod(veh, mod, n - 1, false) end
        end
        ToggleVehicleMod(veh, 18, true)   -- turbo
        ToggleVehicleMod(veh, 22, true)   -- xenon lights
        SetVehicleFixed(veh)
    elseif op == 'color' then
        local r, g, b = tonumber(data.r), tonumber(data.g), tonumber(data.b)
        if not r or not g or not b then return end
        r, g, b = math.floor(math.max(0, math.min(255, r))), math.floor(math.max(0, math.min(255, g))), math.floor(math.max(0, math.min(255, b)))
        if data.which ~= 'secondary' then SetVehicleCustomPrimaryColour(veh, r, g, b) end
        if data.which ~= 'primary' then SetVehicleCustomSecondaryColour(veh, r, g, b) end
    end
    notify(L('action_done', op), 'success')
end

-- ─────────────────────────────── weather / time (built-in sync) ───────────────────────────────
-- Only active after a staff member sets weather or time while Config.Weather resolves to 'builtin'.

CreateThread(function()
    local current, transitionUntil = nil, 0
    while true do
        local w = GlobalState.apexWeather
        if w then
            if w ~= current then
                current = w
                SetWeatherTypeOvertimePersist(w, 15.0)
                transitionUntil = GetGameTimer() + 15000
            elseif GetGameTimer() > transitionUntil then
                ClearOverrideWeather()
                ClearWeatherTypePersist()
                SetWeatherTypePersist(w)
                SetWeatherTypeNow(w)
                SetWeatherTypeNowPersist(w)
                if w == 'XMAS' then SetForceVehicleTrails(true) SetForcePedFootstepsTracks(true)
                else SetForceVehicleTrails(false) SetForcePedFootstepsTracks(false) end
            end
        end

        local t = GlobalState.apexTime
        if t then
            local mins = t.h * 60 + t.m
            if not t.freeze then mins = mins + math.floor((GetCloudTimeAsInt() - t.at) / 2) end   -- 2 s = 1 game minute
            mins = mins % 1440
            NetworkOverrideClockTime(math.floor(mins / 60), mins % 60, 0)
        end

        if GlobalState.apexBlackout ~= nil then
            SetArtificialLightsState(GlobalState.apexBlackout)
            SetArtificialLightsStateAffectsVehicles(false)
        end
        Wait(1000)
    end
end)

-- ─────────────────────────────── peds ───────────────────────────────

local function pedCatalog()
    if pedCache then return pedCache end
    local list, seen = {}, {}
    local function add(model, label, cat)
        model = model:lower()
        if seen[model] then return end
        if IsModelInCdimage(joaat(model)) then
            seen[model] = true
            list[#list + 1] = { model = model, label = label, cat = cat }
        end
    end
    for _, p in ipairs(PedList) do add(p.m, p.l, p.c) end
    for _, p in ipairs(Config.ExtraPeds or {}) do add(p.model, p.label or p.model, 'addon') end
    -- Add-on peds found in the peds.meta of every started resource
    for _, p in ipairs(Bridge.Await('apex-admin:getCatalog', { kind = 'peds' }) or {}) do
        if type(p.model) == 'string' then add(p.model, p.model, 'addon') end
    end
    pedCache = list
    return list
end

local function applyModel(hash)
    RequestModel(hash)
    local deadline = GetGameTimer() + 8000
    while not HasModelLoaded(hash) and GetGameTimer() < deadline do Wait(10) end
    if not HasModelLoaded(hash) then return false end

    if state.noclip then setNoclip(false) end   -- noclip holds the old ped entity
    local ped = PlayerPedId()
    local health, armour = GetEntityHealth(ped), GetPedArmour(ped)
    SetPlayerModel(PlayerId(), hash)
    SetModelAsNoLongerNeeded(hash)
    ped = PlayerPedId()
    SetPedDefaultComponentVariation(ped)
    SetEntityHealth(ped, math.min(health, GetEntityMaxHealth(ped)))
    SetPedArmour(ped, armour)
    return true
end

RegisterNetEvent('apex-admin:client:setped', function(model)
    if type(model) ~= 'string' then return end
    local hash = joaat(model)
    if not IsModelInCdimage(hash) or not IsModelAPed(hash) or not applyModel(hash) then
        notify(L('invalid_input'), 'error')
    end
end)

RegisterNetEvent('apex-admin:client:resetped', function()
    local ok, handled = pcall(Config.ResetPed)
    if ok and handled then return end
    applyModel(joaat('mp_m_freemode_01'))
end)

-- ─────────────────────────────── menu ───────────────────────────────

local function closeMenu()
    menuOpen = false
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'close' })
end

local function openMenu()
    if menuOpen then return end
    local me = Bridge.Await('apex-admin:getMe')
    if not me then return notify(L('no_permission'), 'error') end
    menuOpen = true
    SetNuiFocus(true, true)
    SendNUIMessage({ action = 'open', me = me, ui = UiStrings(), self = selfSnapshot(), speeds = #Config.NoclipSpeeds })
end

RegisterCommand(Config.OpenCommand, function() CreateThread(openMenu) end, false)
RegisterKeyMapping(Config.OpenCommand, L('menu_help'), 'keyboard', Config.OpenKey)

RegisterCommand(Config.NoclipCommand, function()
    CreateThread(function() toggleSelf('noclip') end)
end, false)
RegisterKeyMapping(Config.NoclipCommand, L('noclip_help'), 'keyboard', Config.NoclipKey)

TriggerEvent('chat:addSuggestion', '/' .. Config.ReportCommand, L('report_help'), { { name = 'message', help = '' } })

RegisterNUICallback('close', function(_, cb)
    closeMenu()
    cb(1)
end)

for _, name in ipairs({
    'getPlayers', 'getPlayer', 'getReports', 'getBans', 'getLogs', 'searchPlayers', 'getProfile', 'getInventory',
    'getStaffChat', 'getStaffStats', 'getResources', 'getSchedules', 'getLocations',
}) do
    RegisterNUICallback(name, function(data, cb)
        cb(Bridge.Await('apex-admin:' .. name, data) or {})
    end)
end

-- Actions that open something in the game world close the panel first
local CLOSE_ON = { spectate = true, openinv = true, openstorage = true }

RegisterNUICallback('action', function(d, cb)
    if type(d) ~= 'table' or type(d.name) ~= 'string' then return cb(0) end
    if CLOSE_ON[d.name] then closeMenu() end
    TriggerServerEvent('apex-admin:server:action', d.name, d.target, d.data)
    cb(1)
end)

RegisterNUICallback('getCatalog', function(d, cb)
    local kind = type(d) == 'table' and d.kind
    if kind == 'vehicles' then return cb(vehicleCatalog()) end
    if kind == 'peds' then return cb(pedCatalog()) end
    cb(Bridge.Await('apex-admin:getCatalog', { kind = kind }) or {})
end)

RegisterNUICallback('vehicle', function(d, cb)
    cb(1)
    if type(d) ~= 'table' then return end
    if d.op == 'spawn' then
        closeMenu()
        spawnVehicle(d.model)
    elseif d.op == 'fix' then
        fixVehicle()
    elseif d.op == 'delete' then
        deleteVehicle()
    elseif d.op == 'upgrade' or d.op == 'color' then
        tuneVehicle(d.op, d)
    end
end)

RegisterNUICallback('self', function(d, cb)
    cb({ state = toggleSelf(type(d) == 'table' and d.name or '') })
end)

RegisterNUICallback('coords', function(_, cb)
    local ped = PlayerPedId()
    local c = GetEntityCoords(ped)
    cb({
        v3 = ('vector3(%.2f, %.2f, %.2f)'):format(c.x, c.y, c.z),
        v4 = ('vector4(%.2f, %.2f, %.2f, %.2f)'):format(c.x, c.y, c.z, GetEntityHeading(ped)),
    })
end)

ClientAdmin.notify = notify
ClientAdmin.nearbyVehicle = nearbyVehicle
ClientAdmin.takeControl = takeControl
ClientAdmin.fixVehicle = fixVehicle
ClientAdmin.deleteVehicle = deleteVehicle
ClientAdmin.toggleSelf = toggleSelf
ClientAdmin.closeMenu = closeMenu
ClientAdmin.isNoclip = function() return state.noclip end
ClientAdmin.pushSelf = function() SendNUIMessage({ action = 'self', self = selfSnapshot() }) end

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    if spectating then stopSpectate() end
    if state.noclip then setNoclip(false) end
    state.godmode, state.invisible = false, false
    sync(PlayerPedId())
    if frozenByStaff then FreezeEntityPosition(PlayerPedId(), false) end
    SetNuiFocus(false, false)
end)
