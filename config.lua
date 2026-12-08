Config = {}

-- 'auto' | 'qbx' | 'qb'   (Qbox or QBCore only)
-- 'auto' picks the one that is installed: qbx_core first, then qb-core
Config.Framework = 'auto'

-- Which script shows apex-admin's notifications:
--   'framework'      Qbox / QBCore's own (default)
--   'ox_lib' | 'okokNotify' | 'mythic_notify' | 'pNotify' | 't-notify' | 'brutal_notify'
--   | 'wasabi_notify' | 'lation_ui'
--   'custom'         your own: fill in Config.CustomNotify below
--   'apex'           apex-admin's own toasts
-- If the chosen script is not running, apex-admin's own are used and the F8 console says why.
Config.Notify = 'framework'

-- Used when Config.Notify = 'custom'. Runs on the player's client.
-- msg = the text, typ = 'info' | 'success' | 'error' | 'warning'
Config.CustomNotify = function(msg, typ)
    -- exports['my_notify']:Show(msg, typ, 5000)
end

Config.Locale = 'en'   -- 'en' | 'de' | 'fr' | 'es' | 'pt-br' | 'tr'  (add your own in locales/)

-- Commands and default keys, the same as ps-adminmenu (PAGEDOWN = panel, PAGEUP = noclip).
-- Players can rebind keys in Settings → Key Bindings → FiveM; a key someone already rebound stays theirs.
Config.OpenCommand   = 'admin'
Config.OpenKey       = 'PAGEDOWN'
Config.NoclipCommand = 'nc'
Config.NoclipKey     = 'PAGEUP'    -- empty = not bound by default
Config.ReportCommand = 'report'
Config.ReportCooldown = 60         -- seconds between /report uses per player

-- Noclip speeds in metres per second. Mouse wheel changes speed, SHIFT = x3, ALT = x0.25
Config.NoclipSpeeds = { 2.0, 6.0, 15.0, 35.0, 80.0 }
Config.NoclipDefaultSpeed = 2      -- index in the list above

-- Staff ranks, highest first. A player gets the FIRST rank whose ACE they have.
-- server.cfg example:
--   add_ace group.admin apexadmin.admin allow
--   add_principal identifier.license:xxxxxxxx group.admin
-- `level` decides who can kick/ban/freeze/warn whom: you can only target lower levels.
--
-- Permissions: players goto bring spectate freeze revive heal kill warn kick ban unban
--              givemoney giveitem setjob noclip godmode invisible tpm announce reports logs
--              spawnvehicle fixvehicle deletevehicle giveweapon setped resetped screenshot
--              inventory clearinv notes lookup staffchat staffstats weather resources locations tunevehicle
--              removemoney setgang givecar openinv storage garage massactions bucket clothing
--              playernames playerblips devtools mute cuff troll stress refuel plate
--              (stress also covers "Feed & water": hunger and thirst to 100)
Config.Ranks = {
    {
        name = 'god', label = 'Owner', ace = 'apexadmin.god', level = 3,
        perms = { all = true },
    },
    {
        name = 'admin', label = 'Admin', ace = 'apexadmin.admin', level = 2,
        perms = {
            players = true, ['goto'] = true, bring = true, spectate = true, freeze = true,
            revive = true, heal = true, kill = true, warn = true, kick = true, ban = true, unban = true,
            givemoney = false, giveitem = true, setjob = true,
            noclip = true, godmode = true, invisible = true, tpm = true,
            announce = true, reports = true, logs = true,
            spawnvehicle = true, fixvehicle = true, deletevehicle = true,
            giveweapon = false, setped = true, resetped = true, screenshot = true,
            inventory = true, clearinv = true, notes = true, lookup = true, staffchat = true,
            staffstats = false, weather = true, resources = false, locations = true, tunevehicle = true,
            removemoney = false, setgang = true, givecar = false, openinv = true, storage = true, garage = true,
            massactions = true, bucket = true, clothing = true, playernames = true, playerblips = true,
            devtools = true, mute = true, cuff = true, troll = false, stress = true, refuel = true, plate = false,
        },
    },
    {
        name = 'mod', label = 'Moderator', ace = 'apexadmin.mod', level = 1,
        perms = {
            players = true, ['goto'] = true, bring = true, spectate = true, freeze = true,
            revive = true, heal = true, warn = true, kick = true,
            noclip = true, tpm = true, reports = true,
            fixvehicle = true, deletevehicle = true, resetped = true,
            inventory = true, notes = true, lookup = true, staffchat = true, locations = true,
            playernames = true, mute = true, cuff = true, stress = true, refuel = true, bucket = true,
        },
    },
}

-- Ban lengths shown in the panel. hours = 0 means permanent.
Config.BanDurations = {
    { label = '1 hour',    hours = 1 },
    { label = '1 day',     hours = 24 },
    { label = '3 days',    hours = 72 },
    { label = '1 week',    hours = 168 },
    { label = '30 days',   hours = 720 },
    { label = 'Permanent', hours = 0 },
}

-- Upper limits for give actions
Config.MaxGiveMoney = 1000000
Config.MaxGiveItem  = 100

-- Give car: the car goes into this garage (the model must be in your core's shared vehicles)
Config.GiveCar = { Garage = 'pillboxgarage' }

-- Short staff commands. Only registered for staff, so the core's own /dv, /tpm keep working for others.
-- Empty string = not registered.
Config.Commands = {
    dv = 'dv', fix = 'fix', tpm = 'tpm',
    -- copy your position to the clipboard (needs devtools, like "Show coords")
    vector2 = 'vector2', vector3 = 'vector3', vector4 = 'vector4', heading = 'heading',
    setammo = 'setammo',   -- 999 ammo in the weapon you hold (needs godmode, like "Infinite ammo")
}

-- "Open stash" on a stash no script has registered this session (ox_inventory):
-- apex-admin registers it with this size so its saved items load
Config.StashSlots = 50
Config.StashWeight = 100000

-- Player names: distance in metres for the ID + name above heads
Config.NamesDistance = 150.0

-- Opens the clothing menu on a player's client ("Clothing menu" button)
Config.OpenClothing = function()
    if GetResourceState('illenium-appearance') == 'started' then
        exports['illenium-appearance']:startPlayerCustomization(function(appearance)
            if appearance then TriggerServerEvent('illenium-appearance:server:saveAppearance', appearance) end
        end, { ped = false, headBlend = false, faceFeatures = false, headOverlays = false,
               components = true, props = true, tattoos = false })
    elseif GetResourceState('qb-clothing') == 'started' then
        TriggerEvent('qb-clothing:client:openMenu')
    else
        return false
    end
    return true
end

-- Sets the fuel of a vehicle to 100 on the staff member's client ("Refuel" button)
Config.SetFuel = function(veh)
    if GetResourceState('ox_fuel') == 'started' then
        Entity(veh).state:set('fuel', 100.0, true)
    elseif GetResourceState('cdn-fuel') == 'started' then
        exports['cdn-fuel']:SetFuel(veh, 100.0)
    elseif GetResourceState('ps-fuel') == 'started' then
        exports['ps-fuel']:SetFuel(veh, 100.0)
    elseif GetResourceState('LegacyFuel') == 'started' then
        exports['LegacyFuel']:SetFuel(veh, 100.0)
    end
    SetVehicleFuelLevel(veh, 100.0)
end

-- Staff chat: /sc <message> from the game chat, or the Chat tab in the panel
Config.StaffChatCommand = 'sc'

-- Short sound in the panel for new reports and staff chat messages
Config.Sounds = true

-- Weather and time from the Server tab.
-- 'auto': uses qb-weathersync if it runs; turns itself off if another known weather script runs
--         (Renewed-Weathersync, cd_easytime, vSync); otherwise uses apex-admin's own sync.
-- 'qb-weathersync' | 'builtin' | 'none'
Config.Weather = 'auto'

-- Announcements repeated automatically. every = minutes.
Config.AutoAnnouncements = {
    -- { text = 'Join our Discord: discord.gg/yourserver', every = 30 },
}

-- Add-on peds are found by themselves: every started resource with
-- `data_file 'PED_METADATA_FILE' 'peds.meta'` is read. Add peds here only to give them a nicer name,
-- or when their resource is escrowed or uses a wildcard path. Only streamed models are shown.
Config.ExtraPeds = {
    -- { model = 'my_addon_ped', label = 'My add-on ped' },
}

-- Runs on a player's client to give them their own character back after a ped change.
-- Adjust it if you use a different clothing / appearance script.
Config.ResetPed = function()
    if GetResourceState('illenium-appearance') == 'started' then
        ExecuteCommand('reloadskin')
    elseif GetResourceState('qb-clothing') == 'started' then
        TriggerServerEvent('qb-clothes:loadPlayerSkin')
    else
        return false   -- nothing found: apex-admin falls back to the freemode model
    end
    return true
end

-- Client event that the framework's medical script uses to revive a player.
-- Empty string = use the built-in revive (resurrects the ped only).
Config.ReviveEvent = {
    qbx = 'qbx_medical:client:playerRevived',
    qb  = 'hospital:client:Revive',
}

-- Fivemanage (https://fivemanage.com) through the fmsdk resource.
-- Logs need FIVEMANAGE_LOGS_API_KEY, screenshots need FIVEMANAGE_MEDIA_API_KEY + screencapture or screenshot-basic (set in server.cfg).
Config.Fivemanage = {
    Logs = 'auto',              -- true | false | 'auto' (on when fmsdk is started)
    Dataset = 'apex-admin',     -- dataset the staff logs go to
    Screenshots = 'auto',       -- true | false | 'auto'
    ScreenshotOnBan = true,     -- capture the player's screen when they are banned and keep it with the ban
    DashboardUrl = 'https://app.fivemanage.com',
}
