-- apex-admin server features: player database and lookup, notes, offline bans, ban editing,
-- inventory, staff chat, staff stats, weather / time, resources, scheduled announcements, saved locations.
-- Uses the helpers that server/main.lua shares through the global `Admin`.

local A = Admin
local Actions = A.Actions
local can, log, str, int, ids, online, done = A.can, A.log, A.str, A.int, A.ids, A.online, A.done

local function validLicense(v)
    v = str(v, 80)
    return v and v:match('^license:%x+$') and v or nil
end

local function onlineByLicense(lic)
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        if ids(id).license == lic then return id end
    end
end

-- Rank of a player who may be offline, through their license principal
-- (works for `add_principal identifier.license:... group.x` lines in server.cfg)
local function rankOfLicense(lic)
    for _, r in ipairs(Config.Ranks) do
        if IsPrincipalAceAllowed('identifier.' .. lic, r.ace) then return r end
    end
end
A.rankOfLicense = rankOfLicense   -- used by server/extra.lua

local function refreshStaff(tab, perm)
    A.eachStaff(perm, function(id) TriggerClientEvent('apex-admin:client:refresh', id, tab) end)
end

-- ─────────────────────────────── player database ───────────────────────────────

local sessions = {}   -- [src] = { license, since, staff }

-- Adds the time since the last flush to playtime (and staff online time)
local function flush(src, final)
    local s = sessions[src]
    if not s then return end
    local now = os.time()
    local secs = now - s.since
    s.since = now
    if secs > 0 then
        MySQL.update('UPDATE apex_admin_players SET playtime = playtime + ?, last_seen = ? WHERE license = ?', { secs, now, s.license })
        if s.staff then
            MySQL.update('UPDATE apex_admin_staff SET online_seconds = online_seconds + ?, last_seen = ? WHERE license = ?', { secs, now, s.license })
        end
    end
    if final then sessions[src] = nil end
end

local function track(src)
    local i = ids(src)
    if not i.license or sessions[src] then return end
    local name, now = GetPlayerName(src), os.time()
    MySQL.insert([[INSERT INTO apex_admin_players (license, license2, discord, fivem, steam, name, first_seen, last_seen)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE license2 = VALUES(license2), discord = VALUES(discord), fivem = VALUES(fivem),
        steam = VALUES(steam), name = VALUES(name), last_seen = VALUES(last_seen)]],
        { i.license, i.license2 or '', i.discord or '', i.fivem or '', i.steam or '', name, now, now })
    MySQL.insert('INSERT IGNORE INTO apex_admin_names (license, name, first_used) VALUES (?, ?, ?)', { i.license, name, now })

    local staff = A.rankOf(src) ~= nil
    if staff then
        MySQL.insert([[INSERT INTO apex_admin_staff (license, name, last_seen) VALUES (?, ?, ?)
            ON DUPLICATE KEY UPDATE name = VALUES(name), last_seen = VALUES(last_seen)]], { i.license, name, now })
    end
    sessions[src] = { license = i.license, since = now, staff = staff }
end

AddEventHandler('playerJoining', function() track(source) end)
AddEventHandler('playerDropped', function() flush(source, true) end)
AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for src in pairs(sessions) do flush(src) end
end)

CreateThread(function()
    for _, id in ipairs(GetPlayers()) do track(tonumber(id)) end   -- resource restarted with players online
    while true do
        Wait(300000)
        for src in pairs(sessions) do flush(src) end
    end
end)

-- ─────────────────────────────── lookup / profile ───────────────────────────────

Bridge.CreateCallback('apex-admin:searchPlayers', function(src, cb, d)
    if not can(src, 'lookup') then return cb({}) end
    local q = ('%%%s%%'):format(str(d.search, 60) or '')
    local rows = MySQL.query.await([[SELECT license, name, last_seen, playtime FROM apex_admin_players
        WHERE name LIKE ? OR license LIKE ? OR discord LIKE ?
        OR license IN (SELECT license FROM apex_admin_names WHERE name LIKE ?)
        ORDER BY last_seen DESC LIMIT 100]], { q, q, q, q }) or {}
    local on = {}
    for _, id in ipairs(GetPlayers()) do
        local lic = ids(tonumber(id)).license
        if lic then on[lic] = tonumber(id) end
    end
    for _, r in ipairs(rows) do r.online = on[r.license] end
    cb(rows)
end)

Bridge.CreateCallback('apex-admin:getProfile', function(src, cb, d)
    local lic = validLicense(d.license)
    if not lic or not can(src, 'lookup') then return cb(nil) end
    local p = MySQL.single.await('SELECT * FROM apex_admin_players WHERE license = ?', { lic })
    if not p then return cb(nil) end

    local onlineId = onlineByLicense(lic)
    local live = (onlineId and sessions[onlineId]) and (os.time() - sessions[onlineId].since) or 0
    local r = rankOfLicense(lic)
    cb({
        license = lic, name = p.name, discord = p.discord, fivem = p.fivem, steam = p.steam,
        first_seen = p.first_seen, last_seen = p.last_seen, playtime = p.playtime + live,
        online = onlineId, rank = r and r.label or nil,
        names = MySQL.query.await('SELECT name, first_used FROM apex_admin_names WHERE license = ? ORDER BY first_used DESC LIMIT 20', { lic }) or {},
        history = MySQL.query.await([[SELECT staff_name, action, details, created_at FROM apex_admin_logs
            WHERE target_license = ? AND action IN ('warn', 'kick', 'ban', 'unban', 'editban', 'freeze', 'kill', 'clearinv')
            ORDER BY id DESC LIMIT 50]], { lic }) or {},
        bans = MySQL.query.await('SELECT id, reason, banned_by, expires_at, created_at, screenshot FROM apex_admin_bans WHERE license = ? ORDER BY id DESC', { lic }) or {},
        notes = can(src, 'notes') and (MySQL.query.await('SELECT id, note, author, created_at FROM apex_admin_notes WHERE license = ? ORDER BY id DESC LIMIT 50', { lic }) or {}) or {},
    })
end)

-- ─────────────────────────────── notes ───────────────────────────────

Actions.addnote = { perm = 'notes', fn = function(src, _, d)
    local lic, note = validLicense(d.license), str(d.note, 500)
    if not lic or not note then return false, L('invalid_input') end
    local p = MySQL.single.await('SELECT name FROM apex_admin_players WHERE license = ?', { lic })
    if not p then return false, L('invalid_input') end
    MySQL.insert.await('INSERT INTO apex_admin_notes (license, note, author, created_at) VALUES (?, ?, ?, ?)',
        { lic, note, A.staffName(src), os.time() })
    log(src, 'note', { name = p.name, license = lic }, note)
    TriggerClientEvent('apex-admin:client:refresh', src, 'profile')
    return done(src, 'note')
end }

Actions.delnote = { perm = 'notes', fn = function(src, _, d)
    local id = int(d.id, 1, 2 ^ 31)
    local row = id and MySQL.single.await('SELECT n.note, n.license, p.name FROM apex_admin_notes n LEFT JOIN apex_admin_players p ON p.license = n.license WHERE n.id = ?', { id })
    if not row then return false, L('invalid_input') end
    MySQL.update.await('DELETE FROM apex_admin_notes WHERE id = ?', { id })
    log(src, 'delnote', { name = row.name or '', license = row.license }, row.note)
    TriggerClientEvent('apex-admin:client:refresh', src, 'profile')
    return true
end }

-- ─────────────────────────────── offline ban / edit ban ───────────────────────────────

Actions.banoffline = { perm = 'ban', fn = function(src, _, d)
    local lic, reason, hours = validLicense(d.license), str(d.reason, 200), tonumber(d.hours)
    if not lic or not reason or not hours or not A.validHours[hours] then return false, L('invalid_input') end

    -- still online after all: use the normal ban (rank check included)
    local onlineId = onlineByLicense(lic)
    if onlineId then
        if onlineId ~= src and A.level(onlineId) >= A.level(src) then return false, L('higher_rank') end
        return Actions.ban.fn(src, onlineId, d)
    end

    local r = rankOfLicense(lic)
    if r and r.level >= A.level(src) then return false, L('higher_rank') end
    local p = MySQL.single.await('SELECT * FROM apex_admin_players WHERE license = ?', { lic })
    if not p then return false, L('invalid_input') end

    local now = os.time()
    MySQL.insert.await([[INSERT INTO apex_admin_bans (name, license, license2, discord, fivem, steam, reason, banned_by, expires_at, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)]],
        { p.name, lic, p.license2, p.discord, p.fivem, p.steam, reason, A.staffName(src), hours > 0 and (now + hours * 3600) or 0, now })
    log(src, 'ban', { name = p.name, license = lic }, ('offline | %s | %s'):format(hours > 0 and (hours .. 'h') or 'permanent', reason))
    TriggerClientEvent('apex-admin:client:refresh', src, 'profile')
    return done(src, 'ban')
end }

-- hours = -1 keeps the current expiry; otherwise the new length counts from now
Actions.editban = { perm = 'unban', fn = function(src, _, d)
    local id, reason, hours = int(d.id, 1, 2 ^ 31), str(d.reason, 200), tonumber(d.hours)
    if not id or not reason or not hours or (hours ~= -1 and not A.validHours[hours]) then return false, L('invalid_input') end
    local row = MySQL.single.await('SELECT name, license, expires_at FROM apex_admin_bans WHERE id = ?', { id })
    if not row then return false, L('invalid_input') end
    local expires = hours == -1 and row.expires_at or (hours > 0 and (os.time() + hours * 3600) or 0)
    MySQL.update.await('UPDATE apex_admin_bans SET reason = ?, expires_at = ? WHERE id = ?', { reason, expires, id })
    log(src, 'editban', { name = row.name, license = row.license },
        ('#%s | %s | %s'):format(id, hours == -1 and 'same length' or (hours > 0 and (hours .. 'h') or 'permanent'), reason))
    TriggerClientEvent('apex-admin:client:refresh', src, 'bans')
    return done(src, 'editban')
end }

-- ─────────────────────────────── inventory ───────────────────────────────

Bridge.CreateCallback('apex-admin:getInventory', function(src, cb, d)
    local t = tonumber(d.id)
    if not can(src, 'inventory') or not online(t) then return cb(nil) end
    cb(Bridge.GetInventory(t))
end)

Actions.removeitem = { perm = 'clearinv', target = true, harmful = true, fn = function(src, t, d)
    local item, count, slot = str(d.item, 64), int(d.count, 1, 100000), tonumber(d.slot)
    if not item or not item:match('^[%w_%-]+$') or not count then return false, L('invalid_input') end
    if not Bridge.RemoveItem(t, item, count, slot) then return false, L('invalid_input') end
    log(src, 'removeitem', t, ('%sx %s'):format(count, item))
    TriggerClientEvent('apex-admin:client:refresh', src, 'inventory')
    return done(src, 'removeitem')
end }

Actions.clearinv = { perm = 'clearinv', target = true, harmful = true, fn = function(src, t)
    if not Bridge.ClearInventory(t) then return false, L('not_supported') end
    log(src, 'clearinv', t)
    TriggerClientEvent('apex-admin:client:refresh', src, 'inventory')
    return done(src, 'clearinv')
end }

-- ─────────────────────────────── staff chat ───────────────────────────────

local chat = {}
local chatLimit = {}

local function staffSay(src, text)
    local now = GetGameTimer()
    if chatLimit[src] and now - chatLimit[src] < 500 then return end
    chatLimit[src] = now
    local r = A.rankOf(src)
    local m = { from = A.staffName(src), id = src, rank = r and r.label or '', text = text, time = os.time() }
    chat[#chat + 1] = m
    if #chat > 100 then table.remove(chat, 1) end
    A.eachStaff('staffchat', function(id) TriggerClientEvent('apex-admin:client:staffchat', id, m) end)
end

Actions.staffchat = { perm = 'staffchat', free = true, fn = function(src, _, d)
    local text = str(d.text, 300)
    if not text then return false, L('invalid_input') end
    staffSay(src, text)
    return true
end }

RegisterCommand(Config.StaffChatCommand, function(src, args)
    if src == 0 or not can(src, 'staffchat') then return end
    local text = str(table.concat(args, ' '), 300)
    if text then staffSay(src, text) end
end, false)

Bridge.CreateCallback('apex-admin:getStaffChat', function(src, cb)
    cb(can(src, 'staffchat') and chat or {})
end)

AddEventHandler('playerDropped', function() chatLimit[source] = nil end)

-- ─────────────────────────────── staff stats ───────────────────────────────

Bridge.CreateCallback('apex-admin:getStaffStats', function(src, cb)
    if not can(src, 'staffstats') then return cb({}) end
    local since = os.time() - 30 * 86400
    local rows = MySQL.query.await([[SELECT s.license, s.name, s.online_seconds, s.last_seen,
        (SELECT COUNT(*) FROM apex_admin_logs l WHERE l.staff_license = s.license AND l.created_at > ?) AS actions,
        (SELECT COUNT(*) FROM apex_admin_logs l WHERE l.staff_license = s.license AND l.created_at > ? AND l.action = 'report_close') AS reports,
        (SELECT COUNT(*) FROM apex_admin_logs l WHERE l.staff_license = s.license AND l.created_at > ? AND l.action = 'ban') AS bans
        FROM apex_admin_staff s ORDER BY s.online_seconds DESC LIMIT 100]], { since, since, since }) or {}
    for _, r in ipairs(rows) do
        local id = onlineByLicense(r.license)
        r.online = id ~= nil
        if id and sessions[id] then r.online_seconds = r.online_seconds + (os.time() - sessions[id].since) end
        local rank = rankOfLicense(r.license)
        r.rank = rank and rank.label or ''
        r.license = nil
    end
    cb(rows)
end)

-- ─────────────────────────────── weather / time ───────────────────────────────

local WEATHERS = {
    EXTRASUNNY = true, CLEAR = true, CLOUDS = true, OVERCAST = true, RAIN = true, THUNDER = true, CLEARING = true,
    SMOG = true, FOGGY = true, SNOW = true, SNOWLIGHT = true, BLIZZARD = true, XMAS = true, HALLOWEEN = true, NEUTRAL = true,
}
local OTHER_WEATHER = { 'Renewed-Weathersync', 'cd_easytime', 'vSync', 'vsync' }

local function weatherMode()
    local m = Config.Weather
    if m ~= 'auto' then return m end
    if GetResourceState('qb-weathersync') == 'started' then return 'qb-weathersync' end
    for _, r in ipairs(OTHER_WEATHER) do
        if GetResourceState(r) == 'started' then return 'none' end
    end
    return 'builtin'
end

table.insert(A.meHooks, function(_, out) out.weather = weatherMode() end)

Actions.weather = { perm = 'weather', fn = function(src, _, d)
    local mode = weatherMode()
    local w = type(d.weather) == 'string' and d.weather:upper()
    if not w or not WEATHERS[w] then return false, L('invalid_input') end
    if mode == 'qb-weathersync' then exports['qb-weathersync']:setWeather(w)
    elseif mode == 'builtin' then GlobalState.apexWeather = w
    else return false, L('not_supported') end
    log(src, 'weather', nil, w)
    return done(src, 'weather')
end }

Actions.time = { perm = 'weather', fn = function(src, _, d)
    local mode = weatherMode()
    local h, m = int(d.hour, 0, 23), int(d.minute, 0, 59)
    local freeze = d.freeze == true
    if not h or not m then return false, L('invalid_input') end
    if mode == 'qb-weathersync' then
        exports['qb-weathersync']:setTime(h, m)
        exports['qb-weathersync']:setTimeFreeze(freeze)
    elseif mode == 'builtin' then
        GlobalState.apexTime = { h = h, m = m, freeze = freeze, at = os.time() }
    else
        return false, L('not_supported')
    end
    log(src, 'time', nil, ('%02d:%02d%s'):format(h, m, freeze and ' (frozen)' or ''))
    return done(src, 'time')
end }

Actions.blackout = { perm = 'weather', fn = function(src, _, d)
    local mode, on = weatherMode(), d.state == true
    if mode == 'qb-weathersync' then exports['qb-weathersync']:setBlackout(on)
    elseif mode == 'builtin' then GlobalState.apexBlackout = on
    else return false, L('not_supported') end
    log(src, 'blackout', nil, on and 'on' or 'off')
    return done(src, 'blackout')
end }

-- ─────────────────────────────── resources ───────────────────────────────

Bridge.CreateCallback('apex-admin:getResources', function(src, cb)
    if not can(src, 'resources') then return cb({}) end
    local list = {}
    for i = 0, GetNumResources() - 1 do
        local name = GetResourceByFindIndex(i)
        if name then list[#list + 1] = { name = name, state = GetResourceState(name) } end
    end
    table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
    cb(list)
end)

Actions.resource = { perm = 'resources', fn = function(src, _, d)
    local name, op = str(d.name, 100), d.op
    if not name or (op ~= 'start' and op ~= 'stop' and op ~= 'restart') then return false, L('invalid_input') end
    local st = GetResourceState(name)
    if st == 'missing' or st == 'unknown' then return false, L('invalid_input') end
    if name == GetCurrentResourceName() then return false, L('resource_self') end
    log(src, 'resource', nil, ('%s %s'):format(op, name))
    if op == 'stop' or op == 'restart' then StopResource(name) end
    if op == 'start' or op == 'restart' then StartResource(name) end
    SetTimeout(500, function() TriggerClientEvent('apex-admin:client:refresh', src, 'server') end)
    return done(src, op .. ' ' .. name)
end }

-- ─────────────────────────────── scheduled announcements ───────────────────────────────

local schedules, nextSchedule = {}, 0

local function addSchedule(text, delayMin, everyMin, by)
    nextSchedule = nextSchedule + 1
    schedules[nextSchedule] = { id = nextSchedule, text = text, at = os.time() + delayMin * 60, every = everyMin, by = by }
end

for _, a in ipairs(Config.AutoAnnouncements or {}) do
    if type(a.text) == 'string' and tonumber(a.every) and a.every > 0 then addSchedule(a.text, a.every, a.every, 'Server') end
end

CreateThread(function()
    while true do
        Wait(5000)
        local now = os.time()
        for id, s in pairs(schedules) do
            if now >= s.at then
                TriggerClientEvent('apex-admin:client:announce', -1, s.text, s.by)
                if s.every > 0 then s.at = now + s.every * 60 else schedules[id] = nil end
            end
        end
    end
end)

Bridge.CreateCallback('apex-admin:getSchedules', function(src, cb)
    if not can(src, 'announce') then return cb({}) end
    local list, now = {}, os.time()
    for _, s in pairs(schedules) do
        list[#list + 1] = { id = s.id, text = s.text, every = s.every, by = s.by, inSeconds = math.max(0, s.at - now) }
    end
    table.sort(list, function(a, b) return a.inSeconds < b.inSeconds end)
    cb(list)
end)

Actions.schedule = { perm = 'announce', fn = function(src, _, d)
    local text, delay, every = str(d.text, 300), int(d.delay, 0, 1440), int(d.every, 0, 1440)
    if not text or not delay or not every then return false, L('invalid_input') end
    local count = 0
    for _ in pairs(schedules) do count = count + 1 end
    if count >= 50 then return false, L('invalid_input') end
    addSchedule(text, delay, every, A.staffName(src))
    log(src, 'schedule', nil, ('in %sm, every %sm: %s'):format(delay, every, text))
    refreshStaff('server', 'announce')
    return done(src, 'schedule')
end }

Actions.unschedule = { perm = 'announce', fn = function(src, _, d)
    local s = schedules[tonumber(d.id)]
    if not s then return false, L('invalid_input') end
    schedules[s.id] = nil
    log(src, 'unschedule', nil, s.text)
    refreshStaff('server', 'announce')
    return true
end }

-- ─────────────────────────────── saved locations ───────────────────────────────

Bridge.CreateCallback('apex-admin:getLocations', function(src, cb)
    if not can(src, 'locations') then return cb({}) end
    cb(MySQL.query.await('SELECT id, name, x, y, z, h, created_by FROM apex_admin_locations ORDER BY name') or {})
end)

Actions.addlocation = { perm = 'locations', fn = function(src, _, d)
    local name = str(d.name, 60)
    if not name then return false, L('invalid_input') end
    local ped = GetPlayerPed(src)
    local c = GetEntityCoords(ped)
    MySQL.insert.await('INSERT INTO apex_admin_locations (name, x, y, z, h, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        { name, c.x, c.y, c.z, GetEntityHeading(ped), A.staffName(src), os.time() })
    log(src, 'addlocation', nil, ('%s (%.1f, %.1f, %.1f)'):format(name, c.x, c.y, c.z))
    refreshStaff('self', 'locations')
    return done(src, 'addlocation')
end }

Actions.dellocation = { perm = 'locations', fn = function(src, _, d)
    local id = int(d.id, 1, 2 ^ 31)
    local row = id and MySQL.single.await('SELECT name FROM apex_admin_locations WHERE id = ?', { id })
    if not row then return false, L('invalid_input') end
    MySQL.update.await('DELETE FROM apex_admin_locations WHERE id = ?', { id })
    log(src, 'dellocation', nil, row.name)
    refreshStaff('self', 'locations')
    return true
end }

Actions.tplocation = { perm = 'locations', fn = function(src, _, d)
    local id = int(d.id, 1, 2 ^ 31)
    local row = id and MySQL.single.await('SELECT name, x, y, z, h FROM apex_admin_locations WHERE id = ?', { id })
    if not row then return false, L('invalid_input') end
    TriggerClientEvent('apex-admin:client:teleport', src, row.x, row.y, row.z, row.h)
    log(src, 'tplocation', nil, row.name)
    return true
end }
