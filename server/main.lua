-- apex-admin server: permissions, actions, bans, warns, reports, logs.
-- Every request from a client is checked here; the client is never trusted.

local frozen = {}          -- [src] = true
local lastAction = {}      -- [src] = GetGameTimer() of the last accepted action
local prevBucket = {}      -- [src] = routing bucket before spectating
local reports, nextReport = {}, 0
local reportCooldown = {}  -- [src] = os.time()

local ALL_PERMS = {
    'players', 'goto', 'bring', 'spectate', 'freeze', 'revive', 'heal', 'kill', 'warn', 'kick', 'ban',
    'unban', 'givemoney', 'giveitem', 'setjob', 'noclip', 'godmode', 'invisible', 'tpm', 'announce',
    'reports', 'logs', 'spawnvehicle', 'fixvehicle', 'deletevehicle', 'giveweapon', 'setped', 'resetped', 'screenshot',
    'inventory', 'clearinv', 'notes', 'lookup', 'staffchat', 'staffstats', 'weather', 'resources', 'locations', 'tunevehicle',
    -- v1.2
    'removemoney', 'setgang', 'givecar', 'openinv', 'storage', 'garage', 'massactions', 'bucket', 'clothing',
    'playernames', 'playerblips', 'devtools', 'mute', 'cuff', 'troll', 'stress', 'refuel', 'plate',
}

-- Add-on peds: every started resource that declares `data_file 'PED_METADATA_FILE' '...'`
-- is read, and the model names in its peds.meta are listed. Wildcard paths cannot be read.
local function addonPeds()
    local list, seen = {}, {}
    for i = 0, GetNumResources() - 1 do
        local res = GetResourceByFindIndex(i)
        if res and GetResourceState(res) == 'started' then
            for n = 0, GetNumResourceMetadata(res, 'data_file') - 1 do
                if GetResourceMetadata(res, 'data_file', n) == 'PED_METADATA_FILE' then
                    local path = GetResourceMetadata(res, 'data_file_extra', n) or ''
                    local ok, decoded = pcall(json.decode, path)
                    if ok and type(decoded) == 'string' then path = decoded end
                    local meta = not path:find('*', 1, true) and LoadResourceFile(res, path)
                    for name in (meta or ''):gmatch('<Item[^>]*>%s*<Name>%s*([%w_%-]+)%s*</Name>') do
                        local m = name:lower()
                        if not seen[m] then
                            seen[m] = true
                            list[#list + 1] = { model = m, resource = res }
                        end
                    end
                end
            end
        end
    end
    return list
end

-- Item / job / weapon / add-on lists for the pickers. Read again when any resource starts
-- or stops, and at most once a minute otherwise, so new items, cars and peds show up by themselves.
local CATALOG_TTL = 60000
local catalogCache = {}

-- Suggestions for the stash / plate fields in the Server tab, read from whatever inventory tables exist
local function tableExists(name)
    return MySQL.scalar.await('SELECT 1 FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = ? LIMIT 1', { name }) ~= nil
end

-- { { name, owners }, ... }: every stash name once. owners = how many players have their own copy of it
-- (ox_inventory personal stashes: same name, one row per owner). The panel asks whose to open.
local function stashNames()
    local q
    if tableExists('ox_inventory') then
        q = [[SELECT name AS id, SUM(owner IS NOT NULL AND owner <> '') AS owners
              FROM ox_inventory GROUP BY name ORDER BY name LIMIT 1000]]
    elseif tableExists('inventories') then
        q = 'SELECT identifier AS id, 0 AS owners FROM inventories ORDER BY identifier LIMIT 1000'         -- qb-inventory 2.x
    elseif tableExists('stashitems') then
        q = 'SELECT DISTINCT stash AS id, 0 AS owners FROM stashitems ORDER BY stash LIMIT 1000'           -- old qb-inventory
    else
        return {}
    end
    local out = {}
    for _, r in ipairs(MySQL.query.await(q) or {}) do
        local id = tostring(r.id or '')
        -- trunks / gloveboxes / drops have their own field or are temporary
        if id ~= '' and not id:find('^trunk') and not id:find('^glovebox') and not id:find('^drop') then
            out[#out + 1] = { name = id, owners = tonumber(r.owners) or 0 }
        end
    end
    return out
end

local function ownedPlates()
    if not tableExists('player_vehicles') then return {} end
    local out = {}
    for _, r in ipairs(MySQL.query.await('SELECT plate, vehicle FROM player_vehicles ORDER BY plate LIMIT 2000') or {}) do
        if r.plate then out[#out + 1] = { plate = r.plate, model = r.vehicle } end
    end
    return out
end

local CATALOGS = {
    stashes   = { perm = 'storage',              load = stashNames },
    plates    = { perm = { 'storage', 'garage' }, load = ownedPlates },
    items     = { perm = 'giveitem',     load = function() return Bridge.GetItems() end },
    jobs      = { perm = 'setjob',       load = function() return Bridge.GetJobs() end },
    gangs     = { perm = 'setgang',      load = function() return Bridge.GetGangs() end },
    weapons   = { perm = 'giveweapon',   load = function() return Bridge.GetWeapons() end },
    peds      = { perm = 'setped',       load = addonPeds },
    vehlabels = { perm = 'spawnvehicle', load = function() return Bridge.GetVehicleLabels() end },
}
local function getCatalog(kind)
    local c = catalogCache[kind]
    if c and GetGameTimer() - c.at < CATALOG_TTL then return c.list end
    local ok, list = pcall(CATALOGS[kind].load)
    if not ok or type(list) ~= 'table' then
        print(('^3[apex-admin] could not read the %s list: %s^7'):format(kind, tostring(list)))
        list = {}
    end
    catalogCache[kind] = { list = list, at = GetGameTimer() }
    return list
end
AddEventHandler('onResourceStart', function() catalogCache = {} end)
AddEventHandler('onResourceStop', function() catalogCache = {} end)

local validHours = {}
for _, d in ipairs(Config.BanDurations) do validHours[d.hours] = true end

-- ─────────────────────────────── helpers ───────────────────────────────

local function rankOf(src)
    if not src or src == 0 then return nil end
    for _, r in ipairs(Config.Ranks) do
        if IsPlayerAceAllowed(src, r.ace) then return r end
    end
end

local function can(src, perm)
    local r = rankOf(src)
    return r ~= nil and (r.perms.all == true or r.perms[perm] == true)
end

local function level(src)
    local r = rankOf(src)
    return r and r.level or 0
end

local function online(id)
    return type(id) == 'number' and GetPlayerName(id) ~= nil
end

local function notify(src, msg, typ)
    TriggerClientEvent('apex-admin:client:notify', src, msg, typ or 'info')
end

-- trimmed, length-limited string or nil
local function str(v, max)
    if type(v) ~= 'string' then return nil end
    v = v:sub(1, (max or 200) * 2)   -- cap before pattern matching
    v = v:gsub('^%s+', ''):gsub('%s+$', '')
    if v == '' then return nil end
    return v:sub(1, max or 200)
end

-- whole number within [min, max] or nil
local function int(v, min, max)
    v = tonumber(v)
    if not v or v ~= math.floor(v) or v < min or v > max then return nil end
    return math.floor(v)
end

-- { license = 'license:..', discord = 'discord:..', ... } (IP is deliberately skipped)
local function ids(src)
    local t = {}
    for _, id in ipairs(GetPlayerIdentifiers(src)) do
        local kind = id:match('^(%w+):')
        if kind and kind ~= 'ip' then t[kind] = id end
    end
    return t
end

local function eachStaff(perm, fn)
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        if can(id, perm) then fn(id) end
    end
end

local function staffName(src)
    return src == 0 and 'console' or (GetPlayerName(src) or ('#' .. src))
end

-- fmsdk takes the picture through screencapture (newer fmsdk) or screenshot-basic (older)
local function captureReady()
    return GetResourceState('screencapture') == 'started' or GetResourceState('screenshot-basic') == 'started'
end
-- fmsdk versions return the link in different shapes ({ url }, { data = { url } }, a plain string...):
-- take the first https link found anywhere in the result
local function imageUrl(res, depth)
    depth = depth or 0
    if type(res) == 'string' then return res:match('^https://') and res or nil end
    if type(res) ~= 'table' or depth > 3 then return nil end
    for _, k in ipairs({ 'url', 'link', 'presignedUrl' }) do
        local u = imageUrl(res[k], depth + 1)
        if u then return u end
    end
    for _, v in pairs(res) do
        local u = imageUrl(v, depth + 1)
        if u then return u end
    end
end
-- Fivemanage: 'auto' means "on when the fmsdk resource is running"
local function fmEnabled(setting)
    if type(setting) == 'string' then setting = setting:lower() end
    if setting == false or setting == 'false' then return false end
    -- true, 'true' and 'auto' all mean "on when fmsdk runs"
    return GetResourceState('fmsdk') == 'started'
end

-- Actions that punish or affect a player are logged as 'warn' so they stand out in the dashboard
local WARN_ACTIONS = { kick = true, ban = true, kill = true, freeze = true, warn = true, giveweapon = true, givemoney = true, unban = true }

local function fivemanageLog(src, action, target, details, sName, tName)
    if not fmEnabled(Config.Fivemanage.Logs) then return end
    local r = rankOf(src)
    local meta = {
        action = action,
        staff = sName,
        staffRank = r and r.label or nil,
        target = tName,
        details = details,
        resource = 'apex-admin',
    }
    -- the SDK attaches license / discord / steam ids for these
    if src ~= 0 then meta.playerSource = src end
    if target then meta.targetSource = target end

    local message = tName and ('%s: %s -> %s'):format(action, sName, tName) or ('%s: %s'):format(action, sName)
    if details then message = message .. ' | ' .. details end

    local ok, err = pcall(function()
        exports.fmsdk:Log(Config.Fivemanage.Dataset, WARN_ACTIONS[action] and 'warn' or 'info', message, meta)
    end)
    if not ok then print(('[apex-admin] Fivemanage log failed: %s'):format(err)) end
end

-- Writes to the database, the server console and Fivemanage.
-- Call it before DropPlayer so the target's name and license are still available.
-- target: an online server id, or { name =, license = } for an offline player
local function log(src, action, target, details)
    local sName = staffName(src)
    local sLic = src ~= 0 and ids(src).license or nil
    local tName, tLic
    if type(target) == 'table' then
        tName, tLic, target = target.name, target.license, nil
    else
        tName = target and GetPlayerName(target) or nil
        tLic = target and ids(target).license or nil
    end

    fivemanageLog(src, action, target, details, sName, tName)

    MySQL.insert('INSERT INTO apex_admin_logs (staff_name, staff_license, action, target_name, target_license, details, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        { sName, sLic or '', action, tName or '', tLic or '', details and details:sub(1, 255) or '', os.time() })

    print(('[apex-admin] %s -> %s%s%s'):format(sName, action,
        tName and (' -> ' .. tName) or '', details and (' | ' .. details) or ''))
end

local function done(src, label)
    notify(src, L('action_done', label), 'success')
    return true
end

-- ─────────────────────────────── actions ───────────────────────────────
-- perm: required permission. target: needs an online target. harmful: target must be lower rank.
-- fn(src, target, data) returns true, or false + message.

local Actions = {}

Actions['goto'] = { perm = 'goto', target = true, fn = function(src, t)
    TriggerClientEvent('apex-admin:client:setback', src, GetEntityCoords(GetPlayerPed(src)))   -- for "Teleport back"
    local c = GetEntityCoords(GetPlayerPed(t))
    SetPlayerRoutingBucket(src, GetPlayerRoutingBucket(t))
    SetEntityCoords(GetPlayerPed(src), c.x, c.y, c.z + 1.0, false, false, false, false)
    log(src, 'goto', t)
    return done(src, 'goto')
end }

Actions.bring = { perm = 'bring', target = true, fn = function(src, t)
    local c = GetEntityCoords(GetPlayerPed(src))
    SetPlayerRoutingBucket(t, GetPlayerRoutingBucket(src))
    SetEntityCoords(GetPlayerPed(t), c.x + 1.0, c.y, c.z, false, false, false, false)
    log(src, 'bring', t)
    return done(src, 'bring')
end }

Actions.spectate = { perm = 'spectate', target = true, fn = function(src, t)
    if t == src then return false, L('invalid_input') end
    if prevBucket[src] == nil then prevBucket[src] = GetPlayerRoutingBucket(src) end
    SetPlayerRoutingBucket(src, GetPlayerRoutingBucket(t))
    TriggerClientEvent('apex-admin:client:spectate', src, t, GetPlayerName(t), GetEntityCoords(GetPlayerPed(t)))
    log(src, 'spectate', t)
    return true
end }

-- Sent by the client when spectating ends: put the staff member back in their own bucket
Actions.spectate_end = { perm = 'spectate', free = true, fn = function(src)
    if prevBucket[src] ~= nil then
        SetPlayerRoutingBucket(src, prevBucket[src])
        prevBucket[src] = nil
    end
    return true
end }

Actions.freeze = { perm = 'freeze', target = true, harmful = true, fn = function(src, t)
    local state = not frozen[t]
    frozen[t] = state or nil
    FreezeEntityPosition(GetPlayerPed(t), state)
    TriggerClientEvent('apex-admin:client:freeze', t, state)
    notify(t, L(state and 'frozen' or 'unfrozen'), 'warning')
    log(src, state and 'freeze' or 'unfreeze', t)
    return done(src, state and 'freeze' or 'unfreeze')
end }

Actions.revive = { perm = 'revive', target = true, fn = function(src, t)
    Bridge.Revive(t)
    notify(t, L('revived'), 'success')
    log(src, 'revive', t)
    return done(src, 'revive')
end }

Actions.heal = { perm = 'heal', target = true, fn = function(src, t)
    TriggerClientEvent('apex-admin:client:heal', t)
    notify(t, L('healed'), 'success')
    log(src, 'heal', t)
    return done(src, 'heal')
end }

Actions.kill = { perm = 'kill', target = true, harmful = true, fn = function(src, t)
    TriggerClientEvent('apex-admin:client:kill', t)
    log(src, 'kill', t)
    return done(src, 'kill')
end }

Actions.warn = { perm = 'warn', target = true, harmful = true, fn = function(src, t, d)
    local reason = str(d.reason, 200)
    if not reason then return false, L('invalid_input') end
    MySQL.insert('INSERT INTO apex_admin_warns (license, name, reason, warned_by, created_at) VALUES (?, ?, ?, ?, ?)',
        { ids(t).license or '', GetPlayerName(t), reason, staffName(src), os.time() })
    TriggerClientEvent('apex-admin:client:warn', t, L('warned', reason))
    log(src, 'warn', t, reason)
    return done(src, 'warn')
end }

Actions.kick = { perm = 'kick', target = true, harmful = true, fn = function(src, t, d)
    local reason = str(d.reason, 200)
    if not reason then return false, L('invalid_input') end
    log(src, 'kick', t, reason)
    DropPlayer(t, L('kicked', reason))
    return done(src, 'kick')
end }

Actions.ban = { perm = 'ban', target = true, harmful = true, fn = function(src, t, d)
    local reason = str(d.reason, 200)
    local hours = tonumber(d.hours)
    if not reason or not hours or not validHours[hours] then return false, L('invalid_input') end

    -- evidence: capture the player's screen right before they are dropped (Fivemanage, optional)
    local shot = ''
    if Config.Fivemanage.ScreenshotOnBan and fmEnabled(Config.Fivemanage.Screenshots)
        and captureReady() then
        notify(src, L('screenshot_wait'), 'info')
        local ok, res = pcall(function()
            return exports.fmsdk:takeServerImage(t, {
                name = ('apex-admin ban: %s'):format(GetPlayerName(t)),
                description = ('Banned by %s: %s'):format(staffName(src), reason),
                playerSource = t,
            }, 15000)
        end)
        local url = ok and imageUrl(res)
        if type(url) == 'string' and url:match('^https://') then
            shot = url:sub(1, 255)
        else
            -- the ban still goes ahead, only without the picture
            print(('^3[apex-admin] ban screenshot failed for %s: %s^7'):format(GetPlayerName(t) or t, ok and json.encode(res) or tostring(res)))
            notify(src, L('screenshot_failed'), 'error')
        end
        if not online(t) then return false, L('player_offline') end   -- they left while we waited
    end

    local i = ids(t)
    local now = os.time()
    local expires = hours > 0 and (now + hours * 3600) or 0   -- 0 = permanent
    local banId = MySQL.insert.await(
        'INSERT INTO apex_admin_bans (name, license, license2, discord, fivem, steam, reason, banned_by, expires_at, created_at, screenshot) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        { GetPlayerName(t), i.license or '', i.license2 or '', i.discord or '', i.fivem or '', i.steam or '', reason, staffName(src), expires, now, shot })

    log(src, 'ban', t, ('%s | %s'):format(hours > 0 and (hours .. 'h') or 'permanent', reason))
    DropPlayer(t, expires > 0 and L('banned_temp', os.date('!%Y-%m-%d %H:%M', expires), reason, banId)
        or L('banned_perm', reason, banId))
    return done(src, 'ban')
end }

Actions.unban = { perm = 'unban', fn = function(src, _, d)
    local id = int(d.id, 1, 2^31)
    if not id then return false, L('invalid_input') end
    local row = MySQL.single.await('SELECT name FROM apex_admin_bans WHERE id = ?', { id })
    if not row then return false, L('invalid_input') end
    MySQL.update.await('DELETE FROM apex_admin_bans WHERE id = ?', { id })
    log(src, 'unban', nil, ('#%s %s'):format(id, row.name))
    TriggerClientEvent('apex-admin:client:refresh', src, 'bans')
    return done(src, 'unban')
end }

Actions.givemoney = { perm = 'givemoney', target = true, fn = function(src, t, d)
    local amount = int(d.amount, 1, Config.MaxGiveMoney)
    local account = d.account
    if account ~= 'cash' and account ~= 'bank' then return false, L('invalid_input') end
    if not amount then return false, L('amount_limit', Config.MaxGiveMoney) end
    if not Bridge.AddMoney(t, account, amount) then return false, L('core_refused', account) end
    log(src, 'givemoney', t, ('%s %s'):format(amount, account))
    return done(src, 'givemoney')
end }

Actions.giveitem = { perm = 'giveitem', target = true, fn = function(src, t, d)
    if not Bridge.HasEconomy and GetResourceState('ox_inventory') ~= 'started' then return false, L('not_supported') end
    local item = str(d.item, 64)
    local count = int(d.count, 1, Config.MaxGiveItem)
    if not item or not item:match('^[%w_%-]+$') or not count then return false, L('invalid_input') end
    if not Bridge.AddItem(t, item:lower(), count) then return false, L('invalid_input') end
    log(src, 'giveitem', t, ('%sx %s'):format(count, item:lower()))
    return done(src, 'giveitem')
end }

Actions.setjob = { perm = 'setjob', target = true, fn = function(src, t, d)
    if not Bridge.HasEconomy then return false, L('not_supported') end
    local job = str(d.job, 50)
    local grade = int(d.grade, 0, 100)
    if not job or not job:match('^[%w_%-]+$') or not grade then return false, L('invalid_input') end
    if not Bridge.SetJob(t, job:lower(), grade) then return false, L('invalid_input') end
    log(src, 'setjob', t, ('%s %s'):format(job:lower(), grade))
    return done(src, 'setjob')
end }

Actions.giveweapon = { perm = 'giveweapon', target = true, fn = function(src, t, d)
    -- Weapons are inventory items on Qbox / QBCore; ammo is given as an item from the Items list
    local wanted = str(d.weapon, 64)
    if not wanted then return false, L('invalid_input') end
    -- only weapons that exist in the server's own weapon list
    local weapon
    for _, w in ipairs(getCatalog('weapons')) do
        if w.name:lower() == wanted:lower() then weapon = w.name break end
    end
    if not weapon then return false, L('invalid_input') end
    if not Bridge.GiveWeapon(t, weapon) then return false, L('invalid_input') end
    log(src, 'giveweapon', t, weapon)
    return done(src, 'giveweapon')
end }

-- Captures the target's screen through Fivemanage and shows it to the staff member
local shooting = {}   -- [target] = true while a capture is running
Actions.screenshot = { perm = 'screenshot', target = true, fn = function(src, t)
    if not fmEnabled(Config.Fivemanage.Screenshots) or not captureReady() then
        return false, L('not_supported')
    end
    if shooting[t] then return false, L('too_fast') end
    shooting[t] = true
    notify(src, L('screenshot_wait'), 'info')

    local targetName = GetPlayerName(t)
    local ok, res = pcall(function()
        return exports.fmsdk:takeServerImage(t, {
            name = ('apex-admin: %s'):format(targetName),
            description = ('Requested by %s'):format(staffName(src)),
            playerSource = t,
        }, 15000)
    end)
    shooting[t] = nil

    local url = ok and imageUrl(res)
    if type(url) ~= 'string' or not url:match('^https://') then
        print(('[apex-admin] screenshot failed: %s'):format(ok and json.encode(res) or tostring(res)))
        return false, L('screenshot_failed')
    end
    log(src, 'screenshot', online(t) and t or nil, url)
    TriggerClientEvent('apex-admin:client:screenshot', src, url, targetName)
    return true
end }

-- Changing someone else's ped needs a higher rank; changing your own does not
Actions.setped = { perm = 'setped', target = true, harmful = true, fn = function(src, t, d)
    local model = str(d.model, 40)
    if not model or not model:match('^[%w_]+$') then return false, L('invalid_input') end
    TriggerClientEvent('apex-admin:client:setped', t, model:lower())
    if t ~= src then notify(t, L('ped_changed'), 'info') end
    log(src, 'setped', t, model:lower())
    return done(src, 'setped')
end }

Actions.resetped = { perm = 'resetped', target = true, fn = function(src, t)
    TriggerClientEvent('apex-admin:client:resetped', t)
    log(src, 'resetped', t)
    return done(src, 'resetped')
end }

-- After a staff member spawns a vehicle on their client, hand them the keys
Actions.givekeys = { perm = 'spawnvehicle', free = true, fn = function(src, _, d)
    local net = tonumber(d.net)
    if not net then return false, L('invalid_input') end
    Bridge.GiveKeys(src, net)
    return true
end }

Actions.announce = { perm = 'announce', fn = function(src, _, d)
    local text = str(d.text, 300)
    if not text then return false, L('invalid_input') end
    TriggerClientEvent('apex-admin:client:announce', -1, text, staffName(src))
    log(src, 'announce', nil, text)
    return true
end }

Actions.report_claim = { perm = 'reports', fn = function(src, _, d)
    local r = reports[tonumber(d.id)]
    if not r then return false, L('invalid_input') end
    r.claimedBy = staffName(src)
    if online(r.src) then notify(r.src, L('report_claimed', r.claimedBy, r.id), 'info') end
    log(src, 'report_claim', nil, ('#%s'):format(r.id))
    eachStaff('reports', function(id) TriggerClientEvent('apex-admin:client:refresh', id, 'reports') end)
    return true
end }

Actions.report_close = { perm = 'reports', fn = function(src, _, d)
    local r = reports[tonumber(d.id)]
    if not r then return false, L('invalid_input') end
    reports[r.id] = nil
    if online(r.src) then notify(r.src, L('report_closed', r.id), 'info') end
    log(src, 'report_close', nil, ('#%s'):format(r.id))
    eachStaff('reports', function(id) TriggerClientEvent('apex-admin:client:refresh', id, 'reports') end)
    return true
end }

RegisterNetEvent('apex-admin:server:action', function(name, target, data)
    local src = source
    local a = type(name) == 'string' and Actions[name]
    if not a then return end

    if not a.free then
        local now = GetGameTimer()
        if lastAction[src] and now - lastAction[src] < 250 then return notify(src, L('too_fast'), 'error') end
        lastAction[src] = now
    end

    if not can(src, a.perm) then return notify(src, L('no_permission'), 'error') end

    if a.target then
        target = tonumber(target)
        if not online(target) then return notify(src, L('player_offline'), 'error') end
        if a.harmful and target ~= src and level(target) >= level(src) then
            return notify(src, L('higher_rank'), 'error')
        end
    end

    local ok, err = a.fn(src, target, type(data) == 'table' and data or {})
    if ok == false then notify(src, err or L('invalid_input'), 'error') end
end)

-- Shared with server/features.lua (loaded after this file)
Admin = {
    Actions = Actions, ALL_PERMS = ALL_PERMS, validHours = validHours, meHooks = {},
    can = can, rankOf = rankOf, level = level, online = online, notify = notify, str = str, int = int,
    ids = ids, eachStaff = eachStaff, staffName = staffName, log = log, done = done, fmEnabled = fmEnabled,
    getCatalog = getCatalog, frozen = frozen, lastAction = lastAction, tableExists = tableExists,
}

-- ─────────────────────────────── callbacks ───────────────────────────────

Bridge.CreateCallback('apex-admin:getMe', function(src, cb)
    local r = rankOf(src)
    if not r then return cb(nil) end
    local perms = {}
    for _, p in ipairs(ALL_PERMS) do perms[p] = r.perms.all == true or r.perms[p] == true end
    local out = {
        id = src,
        rank = r.label,
        perms = perms,
        banDurations = Config.BanDurations,
        economy = Bridge.HasEconomy,
        framework = Bridge.Name,
        fivemanage = {
            logs = fmEnabled(Config.Fivemanage.Logs),
            screenshots = fmEnabled(Config.Fivemanage.Screenshots) and captureReady(),
            dataset = Config.Fivemanage.Dataset,
            dashboard = Config.Fivemanage.DashboardUrl,
        },
        sounds = Config.Sounds,
        giveCarGarage = Config.GiveCar and Config.GiveCar.Garage or '',
    }
    for _, hook in ipairs(Admin.meHooks) do hook(src, out) end
    cb(out)
end)

-- Self toggles: the server only approves and logs them, the client applies them
-- name → permission it needs
local SELF = {
    noclip = 'noclip', godmode = 'godmode', invisible = 'invisible', tpm = 'tpm',
    spawnvehicle = 'spawnvehicle', fixvehicle = 'fixvehicle', deletevehicle = 'deletevehicle', tunevehicle = 'tunevehicle',
    infammo = 'godmode', tpcoords = 'tpm', tpback = 'tpm', refuel = 'refuel',
    names = 'playernames', blips = 'playerblips', coords = 'devtools', laser = 'devtools', laserdelete = 'devtools',
    copycoords = 'devtools', setammo = 'godmode',   -- /vector2 /vector3 /vector4 /heading, /setammo
}
local NO_LOG = { copycoords = true }   -- harmless and frequent: not worth a log line
Bridge.CreateCallback('apex-admin:self', function(src, cb, d)
    if type(d.name) ~= 'string' or not SELF[d.name] or not can(src, SELF[d.name]) then return cb(false) end
    local now = GetGameTimer()
    if lastAction[src] and now - lastAction[src] < 250 then return cb(false) end
    lastAction[src] = now
    local details
    if d.name == 'spawnvehicle' or d.name == 'laserdelete' then
        details = str(d.model, 40)
        if not details or not details:match('^[%w_]+$') then return cb(false) end
    elseif d.name == 'tpcoords' then
        details = str(d.coords, 80)
    elseif d.state ~= nil then
        details = d.state and 'on' or 'off'
    end
    if not NO_LOG[d.name] then log(src, d.name, nil, details) end
    cb(true)
end)

Bridge.CreateCallback('apex-admin:getCatalog', function(src, cb, d)
    local c = type(d.kind) == 'string' and CATALOGS[d.kind]
    if not c then return cb({}) end
    local allowed = false
    for _, p in ipairs(type(c.perm) == 'table' and c.perm or { c.perm }) do
        if can(src, p) then allowed = true break end
    end
    if not allowed then return cb({}) end
    cb(getCatalog(d.kind))
end)

Bridge.CreateCallback('apex-admin:getPlayers', function(src, cb)
    if not can(src, 'players') then return cb({}) end
    local list = {}
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        local r = rankOf(id)
        list[#list + 1] = {
            id = id,
            name = GetPlayerName(id),
            char = Bridge.GetCharName(id),
            job = Bridge.GetJobLabel(id),
            ping = GetPlayerPing(id),
            rank = r and r.label or nil,
            frozen = frozen[id] == true,
        }
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    cb(list)
end)

Bridge.CreateCallback('apex-admin:getPlayer', function(src, cb, d)
    local id = tonumber(d.id)
    if not can(src, 'players') or not online(id) then return cb(nil) end
    local i = ids(id)
    local warns = i.license and MySQL.query.await(
        'SELECT reason, warned_by, created_at FROM apex_admin_warns WHERE license = ? ORDER BY id DESC LIMIT 20',
        { i.license }) or {}
    local r = rankOf(id)
    local extra = Admin.playerExtras and Admin.playerExtras(id) or {}
    cb({
        id = id,
        muted = extra.muted,
        cuffed = extra.cuffed,
        name = GetPlayerName(id),
        char = Bridge.GetCharName(id),
        job = Bridge.GetJobLabel(id),
        ping = GetPlayerPing(id),
        rank = r and r.label or nil,
        frozen = frozen[id] == true,
        bucket = GetPlayerRoutingBucket(id),
        citizenid = Bridge.CitizenId(id),
        identifiers = { license = i.license, discord = i.discord, fivem = i.fivem, steam = i.steam },
        warns = warns,
    })
end)

Bridge.CreateCallback('apex-admin:getReports', function(src, cb)
    if not can(src, 'reports') then return cb({}) end
    local list = {}
    for _, r in pairs(reports) do
        list[#list + 1] = {
            id = r.id, src = r.src, name = r.name, text = r.text, time = r.time,
            claimedBy = r.claimedBy, online = online(r.src),
        }
    end
    table.sort(list, function(a, b) return a.id > b.id end)
    cb(list)
end)

Bridge.CreateCallback('apex-admin:getBans', function(src, cb, d)
    if not can(src, 'unban') then return cb({}) end
    local q = ('%%%s%%'):format(str(d.search, 60) or '')
    cb(MySQL.query.await(
        'SELECT id, name, license, reason, banned_by, expires_at, created_at, screenshot FROM apex_admin_bans WHERE (expires_at = 0 OR expires_at > ?) AND (name LIKE ? OR license LIKE ? OR discord LIKE ?) ORDER BY id DESC LIMIT 100',
        { os.time(), q, q, q }) or {})
end)

Bridge.CreateCallback('apex-admin:getLogs', function(src, cb, d)
    if not can(src, 'logs') then return cb({}) end
    local q = ('%%%s%%'):format(str(d.search, 60) or '')
    cb(MySQL.query.await(
        'SELECT staff_name, action, target_name, details, created_at FROM apex_admin_logs WHERE staff_name LIKE ? OR target_name LIKE ? OR action LIKE ? OR details LIKE ? ORDER BY id DESC LIMIT 150',
        { q, q, q, q }) or {})
end)

-- ─────────────────────────────── reports ───────────────────────────────

RegisterCommand(Config.ReportCommand, function(src, args)
    if src == 0 then return end
    local text = str(table.concat(args, ' '), 300)
    if not text then return notify(src, L('report_usage'), 'error') end

    local now = os.time()
    local last = reportCooldown[src]
    if last and now - last < Config.ReportCooldown then
        return notify(src, L('report_cooldown', Config.ReportCooldown - (now - last)), 'error')
    end
    reportCooldown[src] = now

    -- keep memory bounded: drop the oldest when too many are open
    local count, oldest = 0, nil
    for id in pairs(reports) do
        count = count + 1
        if not oldest or id < oldest then oldest = id end
    end
    if count >= 200 then reports[oldest] = nil end

    nextReport = nextReport + 1
    reports[nextReport] = { id = nextReport, src = src, name = GetPlayerName(src), text = text, time = now }
    notify(src, L('report_sent', nextReport), 'success')
    log(src, 'report', nil, ('#%s %s'):format(nextReport, text))

    eachStaff('reports', function(id)
        notify(id, L('report_new', nextReport, GetPlayerName(src)), 'warning')
        TriggerClientEvent('apex-admin:client:refresh', id, 'reports')
        TriggerClientEvent('apex-admin:client:ping', id, 'report')
    end)
end, false)

-- ─────────────────────────────── bans on connect ───────────────────────────────

AddEventHandler('playerConnecting', function(_, _, deferrals)
    local src = source
    deferrals.defer()
    Wait(0)
    deferrals.update(L('checking_ban'))

    local i = ids(src)
    local ok, ban = pcall(MySQL.single.await,
        'SELECT id, reason, expires_at FROM apex_admin_bans WHERE (expires_at = 0 OR expires_at > ?) AND (license = ? OR license2 = ? OR discord = ? OR fivem = ? OR steam = ?) ORDER BY expires_at = 0 DESC, expires_at DESC LIMIT 1',
        -- missing identifiers become '-', which never matches a stored value ('' or a real id)
        { os.time(), i.license or '-', i.license2 or '-', i.discord or '-', i.fivem or '-', i.steam or '-' })

    if not ok then
        print(('[apex-admin] ban check failed: %s'):format(ban))
        return deferrals.done()   -- fail open so a DB hiccup does not lock everyone out
    end

    if ban then
        if ban.expires_at > 0 then
            return deferrals.done(L('banned_temp', os.date('!%Y-%m-%d %H:%M', ban.expires_at), ban.reason, ban.id))
        end
        return deferrals.done(L('banned_perm', ban.reason, ban.id))
    end
    deferrals.done()
end)

AddEventHandler('playerDropped', function()
    local src = source
    frozen[src], lastAction[src], prevBucket[src], reportCooldown[src], shooting[src] = nil, nil, nil, nil, nil
end)
