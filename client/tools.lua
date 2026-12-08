-- apex-admin v1.2 client: infinite ammo, player names and blips, coords display, delete laser,
-- teleport to coords / back, refuel, duty, staff commands, and the effects of mute / cuff / fun actions.
-- Uses the helpers client/main.lua shares through the global `ClientAdmin`.

local CA = ClientAdmin
local notify = CA.notify
local extra = CA.extraState     -- infammo / names / blips / coords / laser → true / false
local backPos = nil             -- where "Teleport back" goes

local function approve(name, data)
    data = data or {}
    data.name = name
    return Bridge.Await('apex-admin:self', data)
end

-- ─────────────────────────────── teleport ───────────────────────────────

function CA.markBack()
    local ped = PlayerPedId()
    backPos = vector4(GetEntityCoords(ped), GetEntityHeading(ped))
end

RegisterNetEvent('apex-admin:client:setback', function(c)
    if type(c) == 'vector3' then backPos = vector4(c.x, c.y, c.z, GetEntityHeading(PlayerPedId())) end
end)

local function teleportTo(x, y, z, h)
    local ped = PlayerPedId()
    RequestCollisionAtCoord(x, y, z)
    SetPedCoordsKeepVehicle(ped, x, y, z)
    if h then
        local veh = GetVehiclePedIsIn(ped, false)
        SetEntityHeading(veh ~= 0 and veh or ped, h)
    end
end

local function tpCoords(d)
    local x, y, z, h = tonumber(d.x), tonumber(d.y), tonumber(d.z), tonumber(d.h)
    if not x or not y or not z or math.abs(x) > 20000 or math.abs(y) > 20000 or z < -500 or z > 3000 then
        return notify(L('invalid_input'), 'error')
    end
    if not approve('tpcoords', { coords = ('%.1f %.1f %.1f'):format(x, y, z) }) then return notify(L('no_permission'), 'error') end
    CA.markBack()
    teleportTo(x, y, z, h)
end

local function tpBack()
    if not backPos then return notify(L('no_back'), 'error') end
    if not approve('tpback') then return notify(L('no_permission'), 'error') end
    local target = backPos
    CA.markBack()          -- pressing it again goes back to where you were
    teleportTo(target.x, target.y, target.z, target.w)
end

-- ─────────────────────────────── vehicle / job ───────────────────────────────

local function refuel()
    local veh = CA.nearbyVehicle()
    if veh == 0 then return notify(L('not_in_vehicle'), 'error') end
    if not approve('refuel') then return notify(L('no_permission'), 'error') end
    CA.takeControl(veh)
    pcall(Config.SetFuel, veh)
    notify(L('action_done', 'refuel'), 'success')
end

-- Whose copy of a stash to open (Server tab → Open stash)
RegisterNUICallback('stashOwners', function(d, cb)
    cb(Bridge.Await('apex-admin:stashOwners', { name = type(d) == 'table' and d.name or nil }) or {})
end)

-- Trunk or glovebox of a plate (Server tab → Open vehicle storage)
RegisterNUICallback('vehStorage', function(d, cb)
    cb(Bridge.Await('apex-admin:vehStorage', { plate = type(d) == 'table' and d.plate or nil }) or {})
end)

RegisterNUICallback('tool', function(d, cb)
    cb(1)
    if type(d) ~= 'table' then return end
    if d.op == 'tpcoords' then tpCoords(d)
    elseif d.op == 'tpback' then tpBack()
    elseif d.op == 'refuel' then refuel()
    elseif d.op == 'duty' then TriggerServerEvent('QBCore:ToggleDuty')
    elseif d.op == 'setplate' then
        TriggerServerEvent('apex-admin:server:action', 'setplate', nil, { plate = d.plate })
    end
end)

-- ─────────────────────────────── toggles ───────────────────────────────

local function draw2d(text, x, y, scale)
    SetTextFont(4)
    SetTextScale(scale, scale)
    SetTextColour(255, 255, 255, 230)
    SetTextOutline()
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayText(x, y)
end

local function draw3d(text, c)
    local on, x, y = World3dToScreen2d(c.x, c.y, c.z)
    if not on then return end
    SetTextCentre(true)
    draw2d(text, x, y, 0.32)
end

-- Names: ID and name above every player in range
local function namesLoop()
    while extra.names do
        local me = PlayerPedId()
        local myPos = GetEntityCoords(me)
        for _, pl in ipairs(GetActivePlayers()) do
            local ped = GetPlayerPed(pl)
            if ped ~= me then
                local c = GetEntityCoords(ped)
                if #(c - myPos) < Config.NamesDistance then
                    local talking = NetworkIsPlayerTalking(pl) and ' ~g~●' or ''
                    draw3d(('[%s] %s%s'):format(GetPlayerServerId(pl), GetPlayerName(pl), talking), c + vector3(0.0, 0.0, 1.05))
                end
            end
        end
        Wait(0)
    end
end

-- Blips: every player on the map, positions from the server (they may be out of range)
local blips = {}
local function clearBlips()
    for id, b in pairs(blips) do
        RemoveBlip(b)
        blips[id] = nil
    end
end

local function blipsLoop()
    while extra.blips do
        local list = Bridge.Await('apex-admin:getBlips')
        if type(list) == 'table' then
            local seen = {}
            for _, p in ipairs(list) do
                seen[p.id] = true
                local b = blips[p.id]
                if not b or not DoesBlipExist(b) then
                    b = AddBlipForCoord(p.x, p.y, p.z)
                    SetBlipScale(b, 0.8)
                    SetBlipCategory(b, 7)
                    blips[p.id] = b
                end
                SetBlipCoords(b, p.x, p.y, p.z)
                SetBlipSprite(b, p.veh and 225 or 1)
                SetBlipColour(b, p.veh and 3 or 0)
                SetBlipRotation(b, math.floor(p.h or 0))
                ShowHeadingIndicatorOnBlip(b, true)
                BeginTextCommandSetBlipName('STRING')
                AddTextComponentSubstringPlayerName(('[%s] %s'):format(p.id, p.name))
                EndTextCommandSetBlipName(b)
            end
            for id, b in pairs(blips) do
                if not seen[id] then RemoveBlip(b) blips[id] = nil end
            end
        end
        Wait(2000)
    end
    clearBlips()
end

local function coordsLoop()
    while extra.coords do
        local ped = PlayerPedId()
        local c = GetEntityCoords(ped)
        draw2d(('X %.2f   Y %.2f   Z %.2f   H %.1f'):format(c.x, c.y, c.z, GetEntityHeading(ped)), 0.40, 0.01, 0.42)
        Wait(0)
    end
end

local function infAmmoLoop()
    while extra.infammo do
        SetPedInfiniteAmmoClip(PlayerPedId(), true)
        Wait(500)
    end
    SetPedInfiniteAmmoClip(PlayerPedId(), false)
end

-- Delete laser: aim at a vehicle, object or NPC and press E
local function rotToDir(rot)
    local x, z = math.rad(rot.x), math.rad(rot.z)
    local n = math.abs(math.cos(x))
    return vector3(-math.sin(z) * n, math.cos(z) * n, math.sin(x))
end

local function laserLoop()
    while extra.laser do
        local cam = GetGameplayCamCoord()
        local dest = cam + rotToDir(GetGameplayCamRot(2)) * 150.0
        local ray = StartExpensiveSynchronousShapeTestLosProbe(cam.x, cam.y, cam.z, dest.x, dest.y, dest.z, -1, PlayerPedId(), 0)
        local _, hit, pos, _, ent = GetShapeTestResult(ray)
        local from = GetEntityCoords(PlayerPedId())
        if hit == 1 then
            local deletable = ent ~= 0 and DoesEntityExist(ent) and GetEntityType(ent) ~= 0
                and not (IsEntityAPed(ent) and IsPedAPlayer(ent))
            local r, g = deletable and 255 or 120, deletable and 60 or 120
            DrawLine(from.x, from.y, from.z, pos.x, pos.y, pos.z, r, g, 60, 255)
            DrawMarker(28, pos.x, pos.y, pos.z, 0, 0, 0, 0, 0, 0, 0.12, 0.12, 0.12, r, g, 60, 200, false, false, 2, false, nil, nil, false)
            if deletable then
                draw2d(L('laser_help'), 0.45, 0.90, 0.45)
                if IsControlJustPressed(0, 38) then
                    local model = ('%08x'):format(GetEntityModel(ent) & 0xFFFFFFFF)
                    if approve('laserdelete', { model = model }) then
                        CA.takeControl(ent)
                        SetEntityAsMissionEntity(ent, true, true)
                        DeleteEntity(ent)
                    end
                end
            end
        end
        Wait(0)
    end
end

local LOOPS = { names = namesLoop, blips = blipsLoop, coords = coordsLoop, infammo = infAmmoLoop, laser = laserLoop }

function CA.extraToggle(name)
    if not LOOPS[name] then return nil end
    local new = not extra[name]
    if not approve(name, { state = new }) then
        notify(L('no_permission'), 'error')
        return extra[name] or false
    end
    extra[name] = new
    if new then CreateThread(LOOPS[name]) end
    CA.pushSelf()
    return new
end

-- ─────────────────────────────── effects from staff ───────────────────────────────

local cuffed = false
RegisterNetEvent('apex-admin:client:cuff', function(on)
    cuffed = on
    local ped = PlayerPedId()
    if not on then
        ClearPedTasks(ped)
        SetEnableHandcuffs(ped, false)
        notify(L('uncuffed'), 'info')
        return
    end
    notify(L('cuffed'), 'warning')
    RequestAnimDict('mp_arresting')
    local deadline = GetGameTimer() + 3000
    while not HasAnimDictLoaded('mp_arresting') and GetGameTimer() < deadline do Wait(10) end
    CreateThread(function()
        while cuffed do
            ped = PlayerPedId()
            SetEnableHandcuffs(ped, true)
            SetCurrentPedWeapon(ped, `WEAPON_UNARMED`, true)
            if not IsEntityPlayingAnim(ped, 'mp_arresting', 'idle', 3) then
                TaskPlayAnim(ped, 'mp_arresting', 'idle', 8.0, -8.0, -1, 49, 0.0, false, false, false)
            end
            for _, c in ipairs({ 21, 22, 23, 24, 25, 37, 44, 45, 140, 141, 142, 143, 257, 263, 264 }) do
                DisableControlAction(0, c, true)
            end
            Wait(0)
        end
    end)
end)

RegisterNetEvent('apex-admin:client:drunk', function()
    local ped = PlayerPedId()
    RequestAnimSet('move_m@drunk@verydrunk')
    local deadline = GetGameTimer() + 3000
    while not HasAnimSetLoaded('move_m@drunk@verydrunk') and GetGameTimer() < deadline do Wait(10) end
    SetPedMovementClipset(ped, 'move_m@drunk@verydrunk', 1.0)
    SetPedIsDrunk(ped, true)
    ShakeGameplayCam('DRUNK_SHAKE', 2.0)
    SetTimecycleModifier('spectator5')
    Wait(60000)
    ped = PlayerPedId()
    ResetPedMovementClipset(ped, 1.0)
    SetPedIsDrunk(ped, false)
    StopGameplayCamShaking(true)
    ClearTimecycleModifier()
end)

RegisterNetEvent('apex-admin:client:fire', function()
    StartEntityFire(PlayerPedId())
end)

RegisterNetEvent('apex-admin:client:explode', function()
    local c = GetEntityCoords(PlayerPedId())
    AddExplosion(c.x, c.y, c.z, 2, 1.0, true, false, 1.0)
end)

local SOUNDS = {
    alert = { 'TIMER_STOP', 'HUD_MINI_GAME_SOUNDSET' },
    beep  = { 'Beep_Red', 'DLC_HEIST_HACKING_SNAKE_SOUNDS' },
    bell  = { 'CHECKPOINT_PERFECT', 'HUD_MINI_GAME_SOUNDSET' },
}
RegisterNetEvent('apex-admin:client:sound', function(kind)
    local s = SOUNDS[kind]
    if s then PlaySoundFrontend(-1, s[1], s[2], true) end
end)

RegisterNetEvent('apex-admin:client:clothing', function()
    CA.closeMenu()      -- the panel holds NUI focus, the clothing menu needs it (staff using it on themselves)
    Wait(150)
    local ok, opened = pcall(Config.OpenClothing)
    if not ok or not opened then
        print(('[apex-admin] Config.OpenClothing failed: %s'):format(ok and 'no clothing script found' or tostring(opened)))
        notify(L('no_clothing'), 'error')
    end
end)

-- Staff fixed the vehicle this player is in
RegisterNetEvent('apex-admin:client:fixveh', function()
    local veh = GetVehiclePedIsIn(PlayerPedId(), false)
    if veh == 0 then return end
    SetVehicleFixed(veh)
    SetVehicleDeformationFixed(veh)
    SetVehicleEngineHealth(veh, 1000.0)
    SetVehicleBodyHealth(veh, 1000.0)
    SetVehicleDirtLevel(veh, 0.0)
end)

-- Older qb-inventory, ps-inventory and lj-inventory open other inventories from the client
RegisterNetEvent('apex-admin:client:openinv', function(kind, id)
    if kind == 'stash' then
        TriggerServerEvent('inventory:server:OpenInventory', 'stash', id)
        TriggerEvent('inventory:client:SetCurrentStash', id)
    else
        TriggerServerEvent('inventory:server:OpenInventory', kind, id)
    end
end)

-- ─────────────────────────────── staff commands ───────────────────────────────
-- Registered only for staff, so the core's own /dv and /tpm keep working for everyone else.

CreateThread(function()
    while not NetworkIsPlayerActive(PlayerId()) do Wait(500) end
    Wait(2000)
    local me = Bridge.Await('apex-admin:getMe')
    if not me or not me.perms then return end
    -- default names fill in what an older config.lua does not list; '' in the config turns one off
    local cmds = {}
    for k, v in pairs({ dv = 'dv', fix = 'fix', tpm = 'tpm', vector2 = 'vector2', vector3 = 'vector3',
                        vector4 = 'vector4', heading = 'heading', setammo = 'setammo' }) do
        local set = Config.Commands and Config.Commands[k]
        if set == nil then set = v end
        cmds[k] = set
    end
    if cmds.dv and cmds.dv ~= '' and me.perms.deletevehicle then
        RegisterCommand(cmds.dv, function() CreateThread(CA.deleteVehicle) end, false)
    end
    if cmds.fix and cmds.fix ~= '' and me.perms.fixvehicle then
        RegisterCommand(cmds.fix, function() CreateThread(CA.fixVehicle) end, false)
    end
    if cmds.tpm and cmds.tpm ~= '' and me.perms.tpm then
        RegisterCommand(cmds.tpm, function() CreateThread(function() CA.toggleSelf('tpm') end) end, false)
    end

    -- /vector2 /vector3 /vector4 /heading: copy the position to the clipboard (like ps-adminmenu)
    if me.perms.devtools then
        local function r(n) return math.floor(n * 100 + 0.5) / 100 end
        local formats = {
            vector2 = function(c) return ('vector2(%s, %s)'):format(r(c.x), r(c.y)) end,
            vector3 = function(c) return ('vector3(%s, %s, %s)'):format(r(c.x), r(c.y), r(c.z)) end,
            vector4 = function(c, h) return ('vector4(%s, %s, %s, %s)'):format(r(c.x), r(c.y), r(c.z), r(h)) end,
            heading = function(_, h) return tostring(r(h)) end,
        }
        for key, fmt in pairs(formats) do
            local name = cmds[key]
            if name and name ~= '' then
                RegisterCommand(name, function()
                    CreateThread(function()
                        if not approve('copycoords') then return notify(L('no_permission'), 'error') end
                        local ped = PlayerPedId()
                        local text = fmt(GetEntityCoords(ped), GetEntityHeading(ped))
                        SendNUIMessage({ action = 'copy', text = text })
                        notify(L('copied_text', text), 'success')
                    end)
                end, false)
            end
        end
    end

    -- /setammo: 999 ammo in the weapon in hand
    if cmds.setammo and cmds.setammo ~= '' and me.perms.godmode then
        RegisterCommand(cmds.setammo, function()
            CreateThread(function()
                local ped = PlayerPedId()
                local weapon = GetSelectedPedWeapon(ped)
                if weapon == `WEAPON_UNARMED` then return notify(L('no_weapon'), 'error') end
                if not approve('setammo') then return notify(L('no_permission'), 'error') end
                SetPedAmmo(ped, weapon, 999)
                notify(L('ammo_set', 999), 'success')
            end)
        end, false)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    clearBlips()
    if cuffed then
        ClearPedTasks(PlayerPedId())
        SetEnableHandcuffs(PlayerPedId(), false)
    end
    SetPedInfiniteAmmoClip(PlayerPedId(), false)
end)
