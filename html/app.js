'use strict';

const RES = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'apex-admin';

let T = {};               // UI strings from the locale file
let me = null;            // { id, rank, perms, banDurations, economy }
let selfState = {};
let speeds = 5;
let tab = null;
let players = [];
let selected = null;
let search = '';
let visible = false;

const $ = (sel) => document.querySelector(sel);
const content = $('#content');

// Everything shown from players or the database goes through esc()
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const t = (k, ...args) => { let s = T[k] ?? k; args.forEach((a) => { s = s.replace('%s', a); }); return s; };
const can = (p) => !!(me && me.perms && me.perms[p]);
const fmtTime = (unix) => unix ? new Date(unix * 1000).toLocaleString() : '';
const ago = (unix) => {
    const s = Math.max(0, Math.floor(Date.now() / 1000 - unix));
    if (s < 60) return s + 's';
    if (s < 3600) return Math.floor(s / 60) + 'm';
    return Math.floor(s / 3600) + 'h';
};

async function nui(name, data = {}) {
    try {
        const r = await fetch(`https://${RES}/${name}`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json; charset=UTF-8' },
            body: JSON.stringify(data),
        });
        return await r.json();
    } catch (e) {
        return null;
    }
}

function copy(text) {
    const ta = document.createElement('textarea');
    ta.value = text;
    document.body.appendChild(ta);
    ta.select();
    document.execCommand('copy');
    ta.remove();
    toast(t('copied'), 'success');
}

// ───────────────────────────── overlays ─────────────────────────────

function toast(text, type = 'info') {
    const el = document.createElement('div');
    el.className = `toast ${type}`;
    el.textContent = text;
    $('#toasts').appendChild(el);
    setTimeout(() => el.remove(), 5000);
}

let announceTimer;
function announce(title, text, by) {
    const el = $('#announce');
    el.innerHTML = `<div class="a-title">${esc(title)} · ${esc(by)}</div><div class="a-text">${esc(text)}</div>`;
    el.classList.remove('hidden');
    clearTimeout(announceTimer);
    announceTimer = setTimeout(() => el.classList.add('hidden'), 10000);
}

let warnTimer;
function warn(text) {
    const el = $('#warn');
    el.textContent = text;
    el.classList.remove('hidden');
    clearTimeout(warnTimer);
    warnTimer = setTimeout(() => el.classList.add('hidden'), 10000);
}

function noclipBadge(on, speed) {
    const el = $('#noclip');
    el.classList.toggle('hidden', !on);
    if (on) el.innerHTML = `NOCLIP · ${esc(T.speed || 'Speed')} <b>${speed}/${speeds}</b> · SHIFT x3 · ALT x0.25`;
}

// ───────────────────────────── fivemanage ─────────────────────────────

const fm = () => (me && me.fivemanage) || {};

// FiveM's NUI opens links in the player's real browser through invokeNative
function openUrl(url) {
    if (!/^https:\/\//.test(url)) return;
    if (typeof window.invokeNative === 'function') window.invokeNative('openUrl', url);
    else window.open(url, '_blank');
}

function showScreenshot(url, name) {
    if (!/^https:\/\//.test(url)) return;
    const box = $('#modal-box');
    box.classList.add('wide');
    box.dataset.view = 'screenshot';
    box.innerHTML = `
        <h2>${esc(t('screenshot'))} · ${esc(name)}</h2>
        <img class="shot" src="${esc(url)}" alt="">
        <div class="modal-foot">
            <button class="btn" id="s_copy">${esc(t('copy_link'))}</button>
            <button class="btn" id="s_open">${esc(t('open_fivemanage'))}</button>
            <button class="btn primary" id="s_close">${esc(t('close_report'))}</button>
        </div>`;
    $('#modal').classList.remove('hidden');
    $('#s_copy').onclick = () => copy(url);
    $('#s_open').onclick = () => openUrl(url);
    $('#s_close').onclick = () => $('#modal').classList.add('hidden');
}

// ───────────────────────────── modal ─────────────────────────────

// fields: [{ k, label, type: 'text'|'number'|'select'|'textarea'|'pick', opts: [{v, l, sub}], def, onPick }]
// 'pick' is a searchable list; typing a value that is not in the list is still allowed.
function modal(title, fields, onSubmit) {
    const box = $('#modal-box');
    box.classList.remove('wide');
    box.dataset.view = '';
    box.innerHTML = `<h2>${esc(title)}</h2>` + fields.map((f) => {
        const id = `f_${f.k}`;
        let input;
        if (f.type === 'pick') {
            input = `<input type="text" id="${id}" placeholder="${esc(t('pick_search'))}" autocomplete="off"><div class="pick" id="${id}_list"></div>`;
        } else if (f.type === 'select') {
            input = `<select id="${id}">${f.opts.map((o) => `<option value="${esc(o.v)}">${esc(o.l)}</option>`).join('')}</select>`;
        } else if (f.type === 'textarea') {
            input = `<textarea id="${id}" maxlength="200"></textarea>`;
        } else {
            input = `<input id="${id}" type="${f.type || 'text'}" value="${esc(f.def ?? '')}" maxlength="${f.max || 200}" placeholder="${esc(f.ph || '')}">`;
        }
        return `<label for="${id}">${esc(f.label)}${f.opt ? ` <span class="muted small">(${esc(t('optional'))})</span>` : ''}</label>${input}`;
    }).join('') + (fields.length ? '' : `<div class="muted">${esc(t('are_you_sure'))}</div>`) +
        `<div class="modal-foot"><button class="btn" id="m_cancel">${esc(t('cancel'))}</button><button class="btn primary" id="m_ok">${esc(t('confirm'))}</button></div>`;

    $('#modal').classList.remove('hidden');
    const first = box.querySelector('input, textarea, select');
    if (first) first.focus();

    fields.filter((f) => f.type === 'pick').forEach((f) => {
        const input = $(`#f_${f.k}`);
        const list = $(`#f_${f.k}_list`);
        const draw = () => {
            const q = input.value.trim().toLowerCase();
            const hits = f.opts.filter((o) => !q || String(o.v).toLowerCase().includes(q) || String(o.l).toLowerCase().includes(q));
            list.innerHTML = hits.slice(0, 80).map((o) => `
                <div class="pick-row ${String(o.v) === input.value ? 'sel' : ''}" data-v="${esc(o.v)}">
                    <span class="grow ellipsis">${esc(o.l)}</span><span class="muted small">${esc(o.sub ?? o.v)}</span>
                </div>`).join('') || `<div class="muted small" style="padding:8px">${esc(t('no_data'))}</div>`;
            list.querySelectorAll('.pick-row').forEach((r) => {
                r.onclick = () => {
                    input.value = r.dataset.v;
                    draw();
                    if (f.onPick) f.onPick(r.dataset.v);
                };
            });
        };
        input.oninput = () => { draw(); if (f.onPick) f.onPick(input.value.trim()); };
        draw();
    });

    const close = () => $('#modal').classList.add('hidden');
    $('#m_cancel').onclick = close;
    $('#m_ok').onclick = () => {
        const data = {};
        for (const f of fields) {
            const v = $(`#f_${f.k}`).value.trim();
            if (v === '') { if (f.opt) continue; return; }   // fields are required unless opt
            data[f.k] = f.type === 'number' || f.num ? Number(v) : v;
        }
        close();
        onSubmit(data);
    };
}

// ───────────────────────────── tabs ─────────────────────────────

const TABS = [
    { id: 'players', show: () => can('players') },
    { id: 'self', show: () => ['noclip', 'godmode', 'invisible', 'tpm', 'locations', 'spawnvehicle', 'setped', 'tunevehicle',
        'playernames', 'playerblips', 'devtools', 'refuel', 'plate'].some(can) },
    // Sub-tabs of Self: hidden in the sidebar, shown as a bar at the top of Self
    { id: 'vehicles', group: 'self', show: () => ['spawnvehicle', 'fixvehicle', 'deletevehicle'].some(can) },
    { id: 'items', group: 'self', show: () => can('giveitem') && me.economy },
    { id: 'weapons', group: 'self', show: () => can('giveweapon') },
    { id: 'peds', group: 'self', show: () => can('setped') || can('resetped') },
    { id: 'reports', show: () => can('reports') },
    { id: 'chat', show: () => can('staffchat') },
    { id: 'lookup', show: () => can('lookup') },
    { id: 'bans', show: () => can('unban') },
    { id: 'logs', show: () => can('logs') },
    { id: 'stats', show: () => can('staffstats') },
    { id: 'server', show: () => ['announce', 'weather', 'resources', 'massactions', 'storage', 'garage', 'clearinv'].some(can) },
];

const groupOf = (id) => { const x = TABS.find((y) => y.id === id); return (x && x.group) || id; };
// Visible pages of a group: the group's own page first, then its sub-tabs
const groupPages = (g) => TABS.filter((x) => (x.id === g || x.group === g) && x.show());

function renderTabs() {
    const cur = groupOf(tab);
    $('#tabs').innerHTML = TABS.filter((x) => !x.group && groupPages(x.id).length).map((x) =>
        `<button class="tab ${cur === x.id ? 'active' : ''}" data-tab="${x.id}">${esc(t(x.id))}<span id="badge_${x.id}"></span></button>`).join('');
    document.querySelectorAll('.tab').forEach((b) => {
        b.onclick = () => {
            const pages = groupPages(b.dataset.tab);
            if (groupOf(tab) !== b.dataset.tab) setTab(pages[0].id);
        };
    });
}

function setTab(id) {
    tab = id;
    renderTabs();
    loadTab();
}

function loadTab() {
    ({ players: loadPlayers, self: renderSelf, vehicles: loadVehicles, items: loadItems, weapons: loadWeapons, peds: loadPeds, reports: loadReports, chat: loadChat, lookup: loadLookup, bans: () => loadTable('bans'), logs: () => loadTable('logs'), stats: loadStats, server: renderServer }[tab] || (() => {}))();
    // Pages write their markup synchronously before any await, so the bar can go on top right away
    const pages = groupPages(groupOf(tab));
    if (pages.length > 1) {
        content.insertAdjacentHTML('afterbegin', `<div class="subtabs">${pages.map((x) =>
            `<button class="subtab ${x.id === tab ? 'active' : ''}" data-sub="${x.id}">${esc(t(x.id))}</button>`).join('')}</div>`);
        content.querySelectorAll('[data-sub]').forEach((b) => { b.onclick = () => { if (b.dataset.sub !== tab) setTab(b.dataset.sub); }; });
    }
}

// ───────────────────────────── players ─────────────────────────────

const PLAYER_ACTIONS = [
    { name: 'goto' }, { name: 'bring' }, { name: 'spectate' },
    { name: 'freeze' }, { name: 'revive' }, { name: 'heal' },
    { name: 'kill', danger: true, confirm: true },
    { name: 'warn', fields: () => [{ k: 'reason', label: t('reason') }] },
    { name: 'kick', danger: true, fields: () => [{ k: 'reason', label: t('reason') }] },
    {
        name: 'ban', danger: true, fields: () => [
            { k: 'hours', label: t('hours'), type: 'select', num: true, opts: me.banDurations.map((d) => ({ v: d.hours, l: d.label })) },
            { k: 'reason', label: t('reason') },
        ],
    },
    {
        name: 'givemoney', eco: true, fields: () => [
            { k: 'account', label: t('account'), type: 'select', opts: [{ v: 'cash', l: t('cash') }, { v: 'bank', l: t('bank') }] },
            { k: 'amount', label: t('amount'), type: 'number' },
        ],
    },
    {
        name: 'giveitem', eco: true, fields: async () => {
            const items = await catalog('items');
            return [
                { k: 'item', label: t('item'), type: 'pick', opts: items.map((i) => ({ v: i.name, l: i.label })) },
                { k: 'count', label: t('count'), type: 'number', def: 1 },
            ];
        },
    },
    {
        name: 'setjob', eco: true, fields: async () => {
            const jobs = await catalog('jobs');
            if (!jobs.length) return [{ k: 'job', label: t('job_name') }, { k: 'grade', label: t('grade'), type: 'number', def: 0 }];
            return [
                {
                    k: 'job', label: t('job_name'), type: 'pick', opts: jobs.map((j) => ({ v: j.name, l: j.label })),
                    onPick: (v) => {
                        const j = jobs.find((x) => x.name === v);
                        $('#f_grade').innerHTML = (j ? j.grades : []).map((g) =>
                            `<option value="${g.grade}">${esc(g.grade + ' · ' + g.label)}</option>`).join('');
                    },
                },
                { k: 'grade', label: t('grade'), type: 'select', num: true, opts: [] },
            ];
        },
    },
    {
        name: 'giveweapon', fields: async () => {
            const weapons = await catalog('weapons');
            return [
                { k: 'weapon', label: t('weapons'), type: 'pick', opts: weapons.map((w) => ({ v: w.name, l: w.label })) },
            ];
        },
    },
    {
        name: 'setped', fields: async () => {
            const peds = await catalog('peds');
            return [{ k: 'model', label: t('peds'), type: 'pick', opts: peds.map((p) => ({ v: p.model, l: p.label })) }];
        },
    },
    { name: 'resetped' },
    { name: 'screenshot', fm: true },
    { name: 'inventory', custom: (p) => openInventory(p) },
    // v1.2
    { name: 'setbucket', perm: 'bucket', fields: (p) => [{ k: 'bucket', label: t('bucket'), type: 'number', def: p.bucket ?? 0 }] },
    { name: 'stress' },
    { name: 'needs', perm: 'stress' },
    { name: 'mute' },
    { name: 'cuff' },
    { name: 'removemoney', danger: true, fields: () => [
        { k: 'account', label: t('account'), type: 'select', opts: [{ v: 'cash', l: t('cash') }, { v: 'bank', l: t('bank') }] },
        { k: 'amount', label: t('amount'), type: 'number' },
    ] },
    {
        name: 'givecar', fields: async () => {
            const cars = await catalog('vehlabels');
            return [
                { k: 'model', label: t('vehicle'), type: 'pick', opts: cars.map((v) => ({ v: v.model, l: v.brand ? `${v.brand} ${v.label}` : v.label })) },
                { k: 'plate', label: t('plate'), opt: true, max: 8, ph: t('plate_ph') },
                { k: 'garage', label: t('garage'), opt: true, ph: me.giveCarGarage || '' },
            ];
        },
    },
    { name: 'fixplayerveh', perm: 'fixvehicle' },
    { name: 'openinv' },
    { name: 'clearinv', danger: true, confirm: true },
    {
        name: 'setgang', fields: async () => {
            const gangs = await catalog('gangs');
            if (!gangs.length) return [{ k: 'gang', label: t('gang') }, { k: 'grade', label: t('grade'), type: 'number', def: 0 }];
            return [
                {
                    k: 'gang', label: t('gang'), type: 'pick', opts: gangs.map((g) => ({ v: g.name, l: g.label })),
                    onPick: (v) => {
                        const g = gangs.find((x) => x.name === v);
                        $('#f_grade').innerHTML = (g ? g.grades : []).map((gr) =>
                            `<option value="${gr.grade}">${esc(gr.grade + ' · ' + gr.label)}</option>`).join('');
                    },
                },
                { k: 'grade', label: t('grade'), type: 'select', num: true, opts: [] },
            ];
        },
    },
    { name: 'clothing' },
    { name: 'drunk', perm: 'troll' },
    { name: 'sound', perm: 'troll', fields: () => [{ k: 'sound', label: t('sound'), type: 'select',
        opts: ['alert', 'beep', 'bell'].map((s) => ({ v: s, l: t('sound_' + s) })) }] },
    { name: 'fire', perm: 'troll', danger: true, confirm: true },
    { name: 'explode', perm: 'troll', danger: true, confirm: true },
];

// How the player actions are grouped in the player view, in this order
const ACTION_GROUPS = [
    { id: 'grp_move', color: '#4fb3ef', acts: ['goto', 'bring', 'spectate', 'setbucket'] },
    { id: 'grp_health', color: '#2fbf71', acts: ['revive', 'heal', 'needs', 'stress', 'kill'] },
    { id: 'grp_mod', color: '#ef4f5f', acts: ['freeze', 'mute', 'cuff', 'screenshot', 'warn', 'kick', 'ban'] },
    { id: 'grp_money', color: '#f5c400', acts: ['givemoney', 'removemoney', 'giveitem', 'giveweapon'] },
    { id: 'grp_inv', color: '#f26b1d', acts: ['inventory', 'openinv', 'clearinv'] },
    { id: 'grp_char', color: '#7c5cff', acts: ['setjob', 'setgang', 'setped', 'resetped', 'clothing'] },
    { id: 'grp_vehicle', color: '#9aa0a6', acts: ['givecar', 'fixplayerveh'] },
    { id: 'grp_fun', color: '#e0479e', acts: ['drunk', 'sound', 'fire', 'explode'] },
];

function loadPlayers() {
    content.innerHTML = `
        <div class="toolbar">
            <h2 class="grow">${esc(t('players'))} <span class="muted" id="pcount"></span></h2>
            <input type="text" id="search" style="width:240px" placeholder="${esc(t('search'))}">
            <button class="btn" id="refresh">${esc(t('refresh'))}</button>
        </div>
        <div class="split"><div class="list" id="plist"></div><div class="detail" id="detail"><div class="empty">${esc(t('select_player'))}</div></div></div>`;
    const input = $('#search');
    input.value = search;
    input.oninput = () => { search = input.value; renderPlayerList(); };
    $('#refresh').onclick = refreshPlayers;
    refreshPlayers();
}

async function refreshPlayers() {
    players = (await nui('getPlayers')) || [];
    if (tab !== 'players') return;
    renderPlayerList();
    if (selected !== null) loadPlayer(selected);
}

function renderPlayerList() {
    const q = search.trim().toLowerCase();
    const list = players.filter((p) => !q || String(p.id) === q ||
        (p.name || '').toLowerCase().includes(q) || (p.char || '').toLowerCase().includes(q));
    $('#pcount').textContent = list.length;
    $('#plist').innerHTML = list.map((p) => `
        <div class="row ${selected === p.id ? 'sel' : ''}" data-id="${p.id}">
            <span class="pid">${p.id}</span>
            <div class="grow">
                <div class="ellipsis">${esc(p.name)}${p.rank ? `<span class="tag">${esc(p.rank)}</span>` : ''}${p.frozen ? '<span class="tag ice">❄</span>' : ''}</div>
                <div class="muted small ellipsis">${esc(p.char || '')}${p.job ? ' · ' + esc(p.job) : ''}</div>
            </div>
            <span class="muted small">${Number(p.ping) || 0}ms</span>
        </div>`).join('') || `<div class="empty">${esc(t('no_data'))}</div>`;
    document.querySelectorAll('#plist .row').forEach((r) => {
        r.onclick = () => { selected = Number(r.dataset.id); renderPlayerList(); loadPlayer(selected); };
    });
}

async function loadPlayer(id) {
    const p = await nui('getPlayer', { id });
    const el = $('#detail');
    if (!el || selected !== id) return;
    if (!p || !p.id) {
        el.innerHTML = `<div class="empty">${esc(t('select_player'))}</div>`;
        return;
    }
    const idents = Object.entries(p.identifiers || {}).filter(([, v]) => v);
    const allowed = (a) => a && can(a.perm || a.name) && (!a.eco || me.economy) && (!a.fm || fm().screenshots);
    const groups = ACTION_GROUPS.map((g) => ({ ...g, list: g.acts.map((n) => PLAYER_ACTIONS.find((a) => a.name === n)).filter(allowed) }))
        .filter((g) => g.list.length);
    const warns = Array.isArray(p.warns) ? p.warns : [];
    // Toggle buttons show what the player is now: "Unfreeze" when frozen, and so on
    const label = (a) => {
        if (a.name === 'freeze') return t(p.frozen ? 'unfreeze' : 'freeze_only');
        if (a.name === 'mute') return t(p.muted ? 'unmute' : 'mute');
        if (a.name === 'cuff') return t(p.cuffed ? 'uncuff' : 'cuff');
        return t(a.name);
    };
    el.innerHTML = `
        <div class="toolbar"><span class="pid">${p.id}</span><h2 class="grow ellipsis">${esc(p.name)}</h2>
            ${p.frozen ? `<span class="tag ice">${esc(t('frozen_tag'))}</span>` : ''}
            ${p.muted ? `<span class="tag off">${esc(t('muted_tag'))}</span>` : ''}
            ${p.cuffed ? `<span class="tag off">${esc(t('cuffed_tag'))}</span>` : ''}</div>
        <div class="kv">
            <div>${esc(t('character'))}</div><div>${esc(p.char || '-')}</div>
            <div>${esc(t('citizenid'))}</div><div>${p.citizenid ? `<span class="copy" data-copy="${esc(p.citizenid)}">${esc(p.citizenid)}</span>` : '-'}</div>
            <div>${esc(t('job'))}</div><div>${esc(p.job || '-')}</div>
            <div>${esc(t('rank'))}</div><div>${esc(p.rank || '-')}</div>
            <div>${esc(t('ping'))}</div><div>${Number(p.ping) || 0}ms</div>
            <div>${esc(t('bucket'))}</div><div>${Number(p.bucket) || 0}${Number(p.bucket) ? ` <span class="tag off">${esc(t('not_main_world'))}</span>` : ''}</div>
        </div>
        ${groups.map((g) => `
        <div class="agroup" style="--gc:${g.color}">
            <div class="agroup-title">${esc(t(g.id))}</div>
            <div class="actions">${g.list.map((a) => `<button class="btn ${a.danger ? 'danger' : ''}" data-act="${a.name}">${esc(label(a))}</button>`).join('')}</div>
        </div>`).join('')}
        <div class="section">${esc(t('identifiers'))}</div>
        <div class="kv">${idents.map(([k, v]) => `<div>${esc(k)}</div><div class="copy small" data-copy="${esc(v)}">${esc(v)}</div>`).join('')}</div>
        <div class="section">${esc(t('warnings'))} (${warns.length})</div>
        ${warns.map((w) => `<div class="small" style="margin-bottom:6px">${esc(w.reason)} <span class="muted">— ${esc(w.warned_by)}, ${esc(fmtTime(w.created_at))}</span></div>`).join('') || `<div class="muted small">-</div>`}
        <div id="pprofile"></div>`;

    if (can('lookup') && p.identifiers && p.identifiers.license) renderProfile($('#pprofile'), p.identifiers.license);
    el.querySelectorAll('[data-copy]').forEach((c) => { c.onclick = () => copy(c.dataset.copy); });
    el.querySelectorAll('[data-act]').forEach((b) => {
        const a = PLAYER_ACTIONS.find((x) => x.name === b.dataset.act);
        b.onclick = () => playerAction(a, p);
    });
}

async function playerAction(a, p) {
    const run = (data = {}) => {
        nui('action', { name: a.name, target: p.id, data });
        setTimeout(refreshPlayers, 400);
    };
    if (a.custom) return a.custom(p);
    if (a.fields) return modal(`${t(a.name)} · ${p.name}`, await a.fields(p), run);
    if (a.confirm) return modal(`${t(a.name)} · ${p.name}`, [], run);
    run();
}

// ───────────────────────────── self ─────────────────────────────

const PAINTS = ['#0d0d0d', '#f2f2f2', '#9aa0a6', '#c4161c', '#f26b1d', '#f5c400', '#2fbf71', '#1f6feb', '#7c5cff', '#e0479e'];

// ── recent picks, kept in the NUI's localStorage (per player, survives restarts) ──
const RECENT_MAX = 6;
function getRecent(kind) {
    try { return JSON.parse(localStorage.getItem(`apex-admin:recent:${kind}`)) || []; } catch (e) { return []; }
}
function pushRecent(kind, entry) {
    const list = [entry, ...getRecent(kind).filter((x) => x.v !== entry.v)].slice(0, RECENT_MAX);
    try { localStorage.setItem(`apex-admin:recent:${kind}`, JSON.stringify(list)); } catch (e) { /* storage full or blocked */ }
}

function spawnMyVehicle(model, label) {
    pushRecent('veh', { v: model, l: label || model });
    hide();
    nui('vehicle', { op: 'spawn', model });
}

function setMyPed(model, label) {
    pushRecent('ped', { v: model, l: label || model });
    nui('action', { name: 'setped', target: me.id, data: { model } });
    if (tab === 'self') setTimeout(renderSelf, 200);
}

// Search box with a drop-down list under it. opts: [{ v, l, sub }]
function inlinePick(input, list, opts, onChoose) {
    const draw = () => {
        const q = input.value.trim().toLowerCase();
        if (!q) { list.classList.add('hidden'); return; }
        const hits = opts.filter((o) => o.v.toLowerCase().includes(q) || String(o.l).toLowerCase().includes(q)).slice(0, 40);
        list.classList.remove('hidden');
        list.innerHTML = hits.map((o) => `
            <div class="pick-row" data-v="${esc(o.v)}">
                <span class="grow ellipsis">${esc(o.l)}</span><span class="muted small">${esc(o.sub ?? o.v)}</span>
            </div>`).join('') || `<div class="muted small" style="padding:8px">${esc(t('no_data'))}</div>`;
        list.querySelectorAll('.pick-row').forEach((r) => {
            r.onclick = () => {
                const o = opts.find((x) => x.v === r.dataset.v);
                input.value = '';
                list.classList.add('hidden');
                onChoose(o.v, o.l);
            };
        });
    };
    input.oninput = draw;
    input.onkeydown = (e) => {
        if (e.key !== 'Enter') return;
        const first = list.querySelector('.pick-row');
        if (first) first.click();
        else if (/^[\w]+$/.test(input.value.trim())) { onChoose(input.value.trim().toLowerCase()); input.value = ''; }
    };
}

// Self toggles and the permission each needs
const SELF_TOGGLES = [
    ['noclip', 'noclip'], ['godmode', 'godmode'], ['invisible', 'invisible'], ['infammo', 'godmode'],
    ['names', 'playernames'], ['blips', 'playerblips'], ['coords', 'devtools'], ['laser', 'devtools'],
];

function renderSelf() {
    const toggles = SELF_TOGGLES.filter(([, perm]) => can(perm)).map(([k]) => k);
    const vehBox = can('spawnvehicle') || can('fixvehicle') || can('deletevehicle');
    const pedBox = can('setped') || can('resetped');
    const chips = (kind) => getRecent(kind).map((r) =>
        `<button class="chip" data-${kind}="${esc(r.v)}" data-l="${esc(r.l)}">${esc(r.l)}</button>`).join('');

    content.innerHTML = `
        <h2>${esc(t('self'))}</h2>
        <div class="scroll self">
        <div class="cards four">${toggles.map((k) => `
            <div class="card" title="${esc(t('tg_' + k + '_hint'))}"><span>${esc(t('tg_' + k))}</span><div class="toggle ${selfState[k] ? 'on' : ''}" data-self="${k}"></div></div>`).join('')}
        </div>
        <div class="quick">
            <div class="qbox">
                <div class="section">${esc(t('teleport'))}</div>
                ${can('tpm') ? `
                <div class="toolbar">
                    <button class="btn" id="tpm">${esc(t('tpm'))}</button>
                    <button class="btn" id="tpback">${esc(t('tp_back'))}</button>
                </div>
                <div class="toolbar">
                    <input type="text" id="tpxyz" class="grow" placeholder="${esc(t('coords_ph'))}">
                    <button class="btn" id="tpgo">${esc(t('go'))}</button>
                </div>` : ''}
                <div class="toolbar">
                    <button class="btn" id="v3">${esc(t('copy_vec3'))}</button>
                    <button class="btn" id="v4">${esc(t('copy_vec4'))}</button>
                    <button class="btn" id="duty" title="${esc(t('duty_hint'))}">${esc(t('duty'))}</button>
                </div>
            </div>
            ${vehBox ? `
            <div class="qbox">
                <div class="section">${esc(t('quick_vehicle'))}</div>
                ${can('spawnvehicle') ? `
                <div class="qpick"><input type="text" id="qveh" placeholder="${esc(t('quick_vehicle_ph'))}" autocomplete="off"><div class="pick drop hidden" id="qveh_list"></div></div>
                <div class="chips">${chips('veh') || `<span class="muted small">${esc(t('no_recent'))}</span>`}</div>` : ''}
                <div class="toolbar">
                    ${can('fixvehicle') ? `<button class="btn" id="qfix">${esc(t('fix_vehicle'))}</button>` : ''}
                    ${can('tunevehicle') ? `<button class="btn" id="qup">${esc(t('upgrade'))}</button>` : ''}
                    ${can('refuel') ? `<button class="btn" id="qfuel">${esc(t('refuel'))}</button>` : ''}
                    ${can('deletevehicle') ? `<button class="btn danger" id="qdel">${esc(t('delete_vehicle'))}</button>` : ''}
                </div>
                ${can('plate') ? `
                <div class="toolbar">
                    <input type="text" id="qplate" maxlength="8" style="width:130px;text-transform:uppercase" placeholder="${esc(t('plate'))}">
                    <button class="btn" id="qplateset">${esc(t('set_plate'))}</button>
                </div>` : ''}
                ${can('tunevehicle') ? `
                <div class="toolbar">
                    <span class="muted small">${esc(t('paint'))}</span>
                    <select id="qwhich" style="width:120px">
                        <option value="both">${esc(t('both'))}</option>
                        <option value="primary">${esc(t('primary'))}</option>
                        <option value="secondary">${esc(t('secondary'))}</option>
                    </select>
                    <div class="swatches">${PAINTS.map((c) => `<button class="swatch" style="background:${c}" data-paint="${c}"></button>`).join('')}
                        <input type="color" id="qcustom" value="#7c5cff" title="Custom"></div>
                </div>` : ''}
            </div>` : ''}
            ${can('locations') ? `
            <div class="qbox">
                <div class="section">${esc(t('locations'))}</div>
                <div class="toolbar">
                    <input type="text" id="qlocname" class="grow" maxlength="60" placeholder="${esc(t('location_name'))}">
                    <button class="btn" id="qlocsave">${esc(t('save_location'))}</button>
                </div>
                <div id="qloclist" class="small"></div>
            </div>` : ''}
            ${pedBox ? `
            <div class="qbox">
                <div class="section">${esc(t('quick_ped'))}</div>
                ${can('setped') ? `
                <div class="qpick"><input type="text" id="qped" placeholder="${esc(t('quick_ped_ph'))}" autocomplete="off"><div class="pick drop hidden" id="qped_list"></div></div>
                <div class="chips">${chips('ped') || `<span class="muted small">${esc(t('no_recent'))}</span>`}</div>` : ''}
                <div class="toolbar">
                    ${can('resetped') ? `<button class="btn" id="qreset">${esc(t('reset_my_ped'))}</button>` : ''}
                </div>
            </div>` : ''}
        </div>
        </div>`;

    if ($('#qup')) $('#qup').onclick = () => nui('vehicle', { op: 'upgrade' });
    const paint = (hex) => {
        const n = parseInt(hex.slice(1), 16);
        nui('vehicle', { op: 'color', which: $('#qwhich').value, r: (n >> 16) & 255, g: (n >> 8) & 255, b: n & 255 });
    };
    content.querySelectorAll('[data-paint]').forEach((b) => { b.onclick = () => paint(b.dataset.paint); });
    if ($('#qcustom')) $('#qcustom').onchange = (e) => paint(e.target.value);
    if ($('#qlocsave')) {
        const save = () => {
            const name = $('#qlocname').value.trim();
            if (name) nui('action', { name: 'addlocation', data: { name } });
        };
        $('#qlocsave').onclick = save;
        $('#qlocname').onkeydown = (e) => { if (e.key === 'Enter') save(); };
        nui('getLocations').then((locs) => {
            const el = $('#qloclist');
            if (!el) return;
            el.innerHTML = (locs || []).map((l) => `
                <div class="srow">
                    <span class="grow ellipsis">${esc(l.name)} <span class="muted">· ${esc(l.created_by)}</span></span>
                    <button class="btn small" data-tploc="${l.id}">${esc(t('go'))}</button>
                    <button class="btn small danger" data-delloc="${l.id}">✕</button>
                </div>`).join('') || `<div class="muted">${esc(t('no_data'))}</div>`;
            el.querySelectorAll('[data-tploc]').forEach((b) => { b.onclick = () => nui('action', { name: 'tplocation', data: { id: Number(b.dataset.tploc) } }); });
            el.querySelectorAll('[data-delloc]').forEach((b) => {
                b.onclick = () => modal(t('locations'), [], () => nui('action', { name: 'dellocation', data: { id: Number(b.dataset.delloc) } }));
            });
        });
    }
    if ($('#qfix')) $('#qfix').onclick = () => nui('vehicle', { op: 'fix' });
    if ($('#qdel')) $('#qdel').onclick = () => nui('vehicle', { op: 'delete' });
    if ($('#qreset')) $('#qreset').onclick = () => nui('action', { name: 'resetped', target: me.id });
    content.querySelectorAll('[data-veh]').forEach((b) => { b.onclick = () => spawnMyVehicle(b.dataset.veh, b.dataset.l); });
    content.querySelectorAll('[data-ped]').forEach((b) => { b.onclick = () => setMyPed(b.dataset.ped, b.dataset.l); });
    if ($('#qveh')) catalog('vehicles').then((list) => {
        if ($('#qveh')) inlinePick($('#qveh'), $('#qveh_list'), list.map((v) => ({ v: v.model, l: v.label, sub: v.model })), spawnMyVehicle);
    });
    if ($('#qped')) catalog('peds').then((list) => {
        if ($('#qped')) inlinePick($('#qped'), $('#qped_list'), list.map((p) => ({ v: p.model, l: p.label, sub: p.model })), setMyPed);
    });
    content.querySelectorAll('[data-self]').forEach((el) => {
        el.onclick = async () => {
            const r = await nui('self', { name: el.dataset.self });
            if (r && typeof r.state === 'boolean') {
                selfState[el.dataset.self] = r.state;
                el.classList.toggle('on', r.state);
            }
        };
    });
    if ($('#tpm')) $('#tpm').onclick = () => nui('self', { name: 'tpm' });
    if ($('#tpback')) $('#tpback').onclick = () => nui('tool', { op: 'tpback' });
    if ($('#tpgo')) {
        // accepts "x y z", "x, y, z, h" or a pasted vector3(...) / vector4(...)
        const go = () => {
            const n = ($('#tpxyz').value.match(/-?\d+(\.\d+)?/g) || []).map(Number);
            if (n.length < 3) return toast(t('coords_ph'), 'error');
            nui('tool', { op: 'tpcoords', x: n[0], y: n[1], z: n[2], h: n[3] });
        };
        $('#tpgo').onclick = go;
        $('#tpxyz').onkeydown = (e) => { if (e.key === 'Enter') go(); };
    }
    $('#duty').onclick = () => nui('tool', { op: 'duty' });
    if ($('#qfuel')) $('#qfuel').onclick = () => nui('tool', { op: 'refuel' });
    if ($('#qplateset')) $('#qplateset').onclick = () => {
        const plate = $('#qplate').value.trim().toUpperCase();
        if (/^[A-Z0-9 ]{1,8}$/.test(plate)) nui('tool', { op: 'setplate', plate });
        else toast(t('invalid_plate'), 'error');
    };
    $('#v3').onclick = async () => { const c = await nui('coords'); if (c) copy(c.v3); };
    $('#v4').onclick = async () => { const c = await nui('coords'); if (c) copy(c.v4); };
}

// ───────────────────────────── catalogs ─────────────────────────────

const catalogs = {};
async function catalog(kind) {
    if (!catalogs[kind] || !catalogs[kind].length) {
        const list = await nui('getCatalog', { kind });
        catalogs[kind] = Array.isArray(list) ? list : [];
    }
    return catalogs[kind];
}

// Server action from the storage helpers below (the Server tab's own ct is local to renderServer)
const storageAct = (name, data) => nui('action', { name, data });

// Opens a stash. Personal stashes (one name, a copy per player) ask whose copy to open first.
async function openStash(name) {
    if (name.includes(':')) return storageAct('openstorage', { kind: 'stash', id: name });   // already "name:citizenid"
    const owners = await nui('stashOwners', { name });
    const personal = Array.isArray(owners) ? owners.filter((o) => o.owner) : [];
    if (!personal.length) return storageAct('openstorage', { kind: 'stash', id: name });
    const opts = owners.map((o) => o.owner
        ? { v: o.owner, l: o.name || o.owner,
            sub: [o.owner, t('items_n', o.items), o.online ? t('online') : ''].filter(Boolean).join(' · ') }
        : { v: '__shared', l: t('stash_shared'), sub: t('items_n', o.items) });
    modal(t('stash_whose', name), [{ k: 'owner', label: t('owner'), type: 'pick', opts }], (d) => {
        if (!opts.some((o) => o.v === d.owner)) return toast(t('pick_from_list'), 'error');   // typed text, not a row
        storageAct('openstorage', { kind: 'stash', id: d.owner === '__shared' ? name : `${name}:${d.owner}` });
    });
}

// Trunk or glovebox of a plate: asks which one, with the item count of each
async function openVehStorage(plate) {
    const info = (await nui('vehStorage', { plate })) || {};
    if (info.found === false) return toast(t('plate_not_found', plate), 'error');
    const count = (n) => (typeof n === 'number' ? t('items_n', n) : '');
    const opts = [
        { v: 'trunk', l: t('trunk'), sub: count(info.trunk) || ' ' },
        { v: 'glovebox', l: t('glovebox'), sub: count(info.glovebox) || ' ' },
    ];
    const title = info.out === false ? `${plate} · ${t('veh_parked')}` : plate;
    modal(title, [{ k: 'kind', label: t('open_vehstore'), type: 'pick', opts }], (d) => {
        if (d.kind !== 'trunk' && d.kind !== 'glovebox') return toast(t('pick_from_list'), 'error');
        // out in the world → its real inventory; parked → its saved items, written back when closed
        storageAct('openstorage', { kind: d.kind, id: plate });
    });
}

// Suggestions for the stash / plate fields in the Server tab (read fresh every time the tab opens)
async function fillStorageLists() {
    if (!$('#s_stash') && !$('#s_gplate')) return;
    const list = (id) => {
        let dl = document.getElementById(id);
        if (!dl) { dl = document.createElement('datalist'); dl.id = id; document.body.appendChild(dl); }
        return dl;
    };
    delete catalogs.stashes; delete catalogs.plates;
    if ($('#s_stash')) {
        const stashes = await catalog('stashes');
        list('dl_stashes').innerHTML = stashes.map((s) =>
            `<option value="${esc(s.name)}">${s.owners > 0 ? esc(t('stash_players', s.owners)) : ''}</option>`).join('');
    }
    const plates = await catalog('plates');
    list('dl_plates').innerHTML = plates.map((v) =>
        `<option value="${esc(v.plate)}">${esc(v.model || '')}</option>`).join('');
}

// ───────────────────────────── vehicles ─────────────────────────────

const vehFilter = { q: '', cls: '' };
const SHOW_MAX = 240;

async function loadVehicles() {
    const classes = Array.isArray(T.classes) ? T.classes : [];
    content.innerHTML = `
        <div class="toolbar">
            <h2 class="grow">${esc(t('vehicles'))} <span class="muted small" id="vcount"></span></h2>
            ${can('fixvehicle') ? `<button class="btn" id="vfix">${esc(t('fix_vehicle'))}</button>` : ''}
            ${can('deletevehicle') ? `<button class="btn danger" id="vdel">${esc(t('delete_vehicle'))}</button>` : ''}
        </div>
        ${can('spawnvehicle') ? `
        <div class="toolbar">
            <input type="text" id="vsearch" class="grow" placeholder="${esc(t('search'))}">
            <select id="vclass" style="width:200px">
                <option value="">${esc(t('all_classes'))}</option>
                ${classes.map((c, i) => `<option value="${i}">${esc(c)}</option>`).join('')}
            </select>
        </div>
        <div class="scroll"><div class="vgrid" id="vgrid"></div></div>` : ''}`;
    if ($('#vfix')) $('#vfix').onclick = () => nui('vehicle', { op: 'fix' });
    if ($('#vdel')) $('#vdel').onclick = () => nui('vehicle', { op: 'delete' });
    if (!can('spawnvehicle')) return;

    const list = await catalog('vehicles');
    if (tab !== 'vehicles') return;
    const input = $('#vsearch');
    const sel = $('#vclass');
    input.value = vehFilter.q;
    sel.value = vehFilter.cls;
    const draw = () => {
        const q = vehFilter.q.trim().toLowerCase();
        const hits = list.filter((v) => (vehFilter.cls === '' || String(v.class) === vehFilter.cls) &&
            (!q || v.model.includes(q) || v.label.toLowerCase().includes(q) || (v.make || '').toLowerCase().includes(q)));
        $('#vcount').textContent = hits.length > SHOW_MAX ? t('showing', SHOW_MAX, hits.length) : hits.length;
        $('#vgrid').innerHTML = hits.slice(0, SHOW_MAX).map((v) => `
            <div class="vcard" data-model="${esc(v.model)}">
                <div class="ellipsis"><b>${esc(v.label)}</b></div>
                <div class="muted small ellipsis">${esc(v.make || '')}${v.make ? ' · ' : ''}${esc(classes[v.class] || '')}</div>
                <div class="vfoot"><code class="small">${esc(v.model)}</code><span class="vspawn">${esc(t('spawn'))}</span></div>
            </div>`).join('') || `<div class="empty">${esc(t('no_data'))}</div>`;
        document.querySelectorAll('.vcard').forEach((c) => {
            c.onclick = () => {
                const v = list.find((x) => x.model === c.dataset.model);
                spawnMyVehicle(c.dataset.model, v && v.label);
            };
        });
    };
    input.oninput = () => { vehFilter.q = input.value; draw(); };
    sel.onchange = () => { vehFilter.cls = sel.value; draw(); };
    draw();
}

// ───────────────────────────── items ─────────────────────────────

let itemQuery = '';

async function loadItems() {
    content.innerHTML = `
        <div class="toolbar">
            <h2 class="grow">${esc(t('items'))} <span class="muted small" id="icount"></span></h2>
            <input type="text" id="isearch" style="width:260px" placeholder="${esc(t('search'))}">
        </div>
        <div class="scroll" id="ilist"></div>`;
    const list = await catalog('items');
    if (tab !== 'items') return;
    const input = $('#isearch');
    input.value = itemQuery;
    const draw = () => {
        const q = itemQuery.trim().toLowerCase();
        const hits = list.filter((i) => !q || i.name.toLowerCase().includes(q) || String(i.label).toLowerCase().includes(q));
        $('#icount').textContent = hits.length > SHOW_MAX ? t('showing', SHOW_MAX, hits.length) : hits.length;
        $('#ilist').innerHTML = hits.length ? `<table><tr><th>${esc(t('name'))}</th><th>${esc(t('item'))}</th><th></th></tr>
            ${hits.slice(0, SHOW_MAX).map((i) => `<tr>
                <td>${esc(i.label)}</td><td><code class="copy small" data-copy="${esc(i.name)}">${esc(i.name)}</code></td>
                <td style="text-align:right"><button class="btn small" data-give="${esc(i.name)}">${esc(t('give'))}</button></td>
            </tr>`).join('')}</table>` : `<div class="empty">${esc(t('no_data'))}</div>`;
        $('#ilist').querySelectorAll('[data-copy]').forEach((c) => { c.onclick = () => copy(c.dataset.copy); });
        $('#ilist').querySelectorAll('[data-give]').forEach((b) => { b.onclick = () => giveFromCatalog(b.dataset.give); });
    };
    input.oninput = () => { itemQuery = input.value; draw(); };
    draw();
}

// Online players for a select field, yourself first
async function playerOptions() {
    const online = (await nui('getPlayers')) || [];
    const opts = online.map((p) => ({ v: p.id, l: `#${p.id} ${p.name}` }));
    const mine = opts.findIndex((o) => o.v === me.id);
    if (mine > 0) opts.unshift(opts.splice(mine, 1)[0]);
    return opts;
}

// ───────────────────────────── weapons ─────────────────────────────

let weaponQuery = '';

async function loadWeapons() {
    content.innerHTML = `
        <div class="toolbar">
            <h2 class="grow">${esc(t('weapons'))} <span class="muted small" id="wcount"></span></h2>
            <input type="text" id="wsearch" style="width:260px" placeholder="${esc(t('search'))}">
        </div>
        <div class="scroll" id="wlist"></div>`;
    const list = await catalog('weapons');
    if (tab !== 'weapons') return;
    const input = $('#wsearch');
    input.value = weaponQuery;
    const draw = () => {
        const q = weaponQuery.trim().toLowerCase();
        const hits = list.filter((w) => !q || w.name.toLowerCase().includes(q) || String(w.label).toLowerCase().includes(q));
        $('#wcount').textContent = hits.length;
        $('#wlist').innerHTML = hits.length ? `<div class="vgrid">${hits.map((w) => `
            <div class="vcard" data-w="${esc(w.name)}">
                <div class="ellipsis"><b>${esc(w.label)}</b></div>
                <div class="vfoot"><code class="small ellipsis">${esc(w.name)}</code><span class="vspawn">${esc(t('give'))}</span></div>
            </div>`).join('')}</div>` : `<div class="empty">${esc(t('no_data'))}</div>`;
        $('#wlist').querySelectorAll('[data-w]').forEach((c) => { c.onclick = () => giveWeapon(c.dataset.w); });
    };
    input.oninput = () => { weaponQuery = input.value; draw(); };
    draw();
}

async function giveWeapon(weapon) {
    modal(`${t('giveweapon')} · ${weapon}`, [
        { k: 'target', label: t('player'), type: 'select', num: true, opts: await playerOptions() },
    ], (d) => nui('action', { name: 'giveweapon', target: d.target, data: { weapon } }));
}

// ───────────────────────────── peds ─────────────────────────────

const pedFilter = { q: '', cat: '' };
const PED_CATS = ['mp', 'story', 'law', 'gang', 'civ', 'work', 'animal', 'special', 'addon'];

async function loadPeds() {
    const cats = T.ped_cats || {};
    content.innerHTML = `
        <div class="toolbar">
            <h2 class="grow">${esc(t('peds'))} <span class="muted small" id="pcnt"></span></h2>
            ${can('resetped') ? `<button class="btn" id="preset">${esc(t('reset_my_ped'))}</button>` : ''}
        </div>
        ${can('setped') ? `
        <div class="toolbar">
            <input type="text" id="psearch" class="grow" placeholder="${esc(t('search'))}">
            <select id="pcat" style="width:200px">
                <option value="">${esc(t('all_categories'))}</option>
                ${PED_CATS.filter((k) => cats[k]).map((k) => `<option value="${k}">${esc(cats[k])}</option>`).join('')}
            </select>
        </div>
        <div class="scroll"><div class="vgrid" id="pgrid"></div></div>` : ''}`;
    if ($('#preset')) $('#preset').onclick = () => nui('action', { name: 'resetped', target: me.id });
    if (!can('setped')) return;

    const list = await catalog('peds');
    if (tab !== 'peds') return;
    const input = $('#psearch');
    const sel = $('#pcat');
    input.value = pedFilter.q;
    sel.value = pedFilter.cat;
    const draw = () => {
        const q = pedFilter.q.trim().toLowerCase();
        const hits = list.filter((p) => (!pedFilter.cat || p.cat === pedFilter.cat) &&
            (!q || p.model.toLowerCase().includes(q) || String(p.label).toLowerCase().includes(q)));
        $('#pcnt').textContent = hits.length;
        $('#pgrid').innerHTML = hits.map((p) => `
            <div class="vcard" data-model="${esc(p.model)}">
                <div class="ellipsis"><b>${esc(p.label)}</b></div>
                <div class="muted small ellipsis">${esc(cats[p.cat] || p.cat || '')}</div>
                <div class="vfoot"><code class="small ellipsis">${esc(p.model)}</code><span class="vspawn">${esc(t('setped'))}</span></div>
            </div>`).join('') || `<div class="empty">${esc(t('no_data'))}</div>`;
        $('#pgrid').querySelectorAll('[data-model]').forEach((c) => { c.onclick = () => setPed(c.dataset.model); });
    };
    input.oninput = () => { pedFilter.q = input.value; draw(); };
    sel.onchange = () => { pedFilter.cat = sel.value; draw(); };
    draw();
}

async function setPed(model) {
    modal(`${t('setped')} · ${model}`, [
        { k: 'target', label: t('player'), type: 'select', num: true, opts: await playerOptions() },
    ], (d) => {
        if (d.target === me.id) {
            const p = (catalogs.peds || []).find((x) => x.model === model);
            pushRecent('ped', { v: model, l: p ? p.label : model });
        }
        nui('action', { name: 'setped', target: d.target, data: { model } });
    });
}

async function giveFromCatalog(item) {
    const opts = await playerOptions();
    modal(`${t('give')} · ${item}`, [
        { k: 'target', label: t('player'), type: 'select', num: true, opts },
        { k: 'count', label: t('count'), type: 'number', def: 1 },
    ], (d) => nui('action', { name: 'giveitem', target: d.target, data: { item, count: d.count } }));
}

// ───────────────────────────── reports ─────────────────────────────

async function loadReports() {
    const list = (await nui('getReports')) || [];
    if (tab !== 'reports') return;
    setBadge(list.filter((r) => !r.claimedBy).length);
    content.innerHTML = `
        <div class="toolbar"><h2 class="grow">${esc(t('reports'))}</h2><button class="btn" id="refresh">${esc(t('refresh'))}</button></div>
        <div class="scroll">${list.map((r) => `
            <div class="report">
                <div class="report-head">
                    <b>#${r.id}</b><span class="pid">${r.src}</span><span class="grow ellipsis">${esc(r.name)}${r.online ? '' : `<span class="tag off">${esc(t('offline'))}</span>`}</span>
                    <span class="muted small">${ago(r.time)}</span>
                </div>
                <div class="report-text">${esc(r.text)}</div>
                <div class="report-foot">
                    <span class="grow muted small">${r.claimedBy ? esc(t('claimed_by', r.claimedBy)) : ''}</span>
                    ${r.online && can('goto') ? `<button class="btn small" data-goto="${r.src}">${esc(t('goto'))}</button>` : ''}
                    ${r.online && can('bring') ? `<button class="btn small" data-bring="${r.src}">${esc(t('bring'))}</button>` : ''}
                    ${r.claimedBy ? '' : `<button class="btn small" data-claim="${r.id}">${esc(t('claim'))}</button>`}
                    <button class="btn small danger" data-close="${r.id}">${esc(t('close_report'))}</button>
                </div>
            </div>`).join('') || `<div class="empty">${esc(t('no_data'))}</div>`}
        </div>`;
    $('#refresh').onclick = loadReports;
    content.querySelectorAll('[data-goto]').forEach((b) => { b.onclick = () => nui('action', { name: 'goto', target: Number(b.dataset.goto) }); });
    content.querySelectorAll('[data-bring]').forEach((b) => { b.onclick = () => nui('action', { name: 'bring', target: Number(b.dataset.bring) }); });
    content.querySelectorAll('[data-claim]').forEach((b) => { b.onclick = () => nui('action', { name: 'report_claim', data: { id: Number(b.dataset.claim) } }); });
    content.querySelectorAll('[data-close]').forEach((b) => { b.onclick = () => nui('action', { name: 'report_close', data: { id: Number(b.dataset.close) } }); });
}

function setBadge(n, id = 'reports') {
    const el = $(`#badge_${id}`);
    if (el) el.innerHTML = n > 0 ? `<span class="badge">${n}</span>` : '';
}

// ───────────────────────────── bans / logs ─────────────────────────────

const tableSearch = { bans: '', logs: '' };

function loadTable(kind) {
    content.innerHTML = `
        <div class="toolbar">
            <h2 class="grow">${esc(t(kind))}</h2>
            <input type="text" id="tsearch" style="width:240px" placeholder="${esc(t('search'))}">
            <button class="btn" id="refresh">${esc(t('refresh'))}</button>
            ${kind === 'logs' && fm().logs ? `<button class="btn primary" id="fmopen">${esc(t('open_fivemanage'))}</button>` : ''}
        </div>
        ${kind === 'logs' && fm().logs ? `<div class="fmnote">${esc(t('fivemanage_on', fm().dataset))}</div>` : ''}
        <div class="scroll" id="tbody"></div>`;
    if ($('#fmopen')) $('#fmopen').onclick = () => openUrl(fm().dashboard);
    const input = $('#tsearch');
    input.value = tableSearch[kind];
    let timer;
    input.oninput = () => {
        tableSearch[kind] = input.value;
        clearTimeout(timer);
        timer = setTimeout(() => fillTable(kind), 300);
    };
    $('#refresh').onclick = () => fillTable(kind);
    fillTable(kind);
}

async function fillTable(kind) {
    const rows = (await nui(kind === 'bans' ? 'getBans' : 'getLogs', { search: tableSearch[kind] })) || [];
    const body = $('#tbody');
    if (tab !== kind || !body) return;
    if (!rows.length) { body.innerHTML = `<div class="empty">${esc(t('no_data'))}</div>`; return; }

    if (kind === 'bans') {
        body.innerHTML = `<table><tr><th>#</th><th>${esc(t('name'))}</th><th>${esc(t('reason'))}</th><th>${esc(t('by'))}</th><th>${esc(t('expires'))}</th><th></th></tr>
            ${rows.map((b) => `<tr>
                <td>${b.id}</td><td>${esc(b.name)}<div class="muted small">${esc(b.license)}</div></td><td>${esc(b.reason)}</td>
                <td>${esc(b.banned_by)}<div class="muted small">${esc(fmtTime(b.created_at))}</div></td>
                <td>${b.expires_at > 0 ? esc(fmtTime(b.expires_at)) : esc(t('permanent'))}</td>
                <td class="nowrap">
                    ${b.screenshot ? `<button class="btn small" data-shot="${esc(b.screenshot)}" data-name="${esc(b.name)}">${esc(t('screenshot'))}</button>` : ''}
                    <button class="btn small" data-edit="${b.id}">${esc(t('edit'))}</button>
                    <button class="btn small danger" data-unban="${b.id}">${esc(t('unban'))}</button>
                </td>
            </tr>`).join('')}</table>`;
        body.querySelectorAll('[data-shot]').forEach((b) => { b.onclick = () => showScreenshot(b.dataset.shot, b.dataset.name); });
        body.querySelectorAll('[data-edit]').forEach((b) => {
            const ban = rows.find((x) => String(x.id) === b.dataset.edit);
            b.onclick = () => modal(`${t('edit')} #${ban.id} · ${ban.name}`, [
                { k: 'hours', label: t('hours'), type: 'select', num: true,
                    opts: [{ v: -1, l: t('keep_length') }, ...me.banDurations.map((d) => ({ v: d.hours, l: d.label }))] },
                { k: 'reason', label: t('reason'), def: ban.reason },
            ], (d) => nui('action', { name: 'editban', data: { id: ban.id, hours: d.hours, reason: d.reason } }));
        });
        body.querySelectorAll('[data-unban]').forEach((b) => {
            b.onclick = () => modal(`${t('unban')} #${b.dataset.unban}`, [], () => nui('action', { name: 'unban', data: { id: Number(b.dataset.unban) } }));
        });
    } else {
        body.innerHTML = `<table><tr><th>${esc(t('time'))}</th><th>${esc(t('staff'))}</th><th>${esc(t('action'))}</th><th>${esc(t('target'))}</th><th>${esc(t('details'))}</th></tr>
            ${rows.map((l) => `<tr>
                <td class="small muted">${esc(fmtTime(l.created_at))}</td><td>${esc(l.staff_name)}</td>
                <td><span class="tag">${esc(l.action)}</span></td><td>${esc(l.target_name || '')}</td>
                <td class="small">${l.action === 'screenshot' && /^https:\/\//.test(l.details || '')
                    ? `<button class="btn small" data-shot="${esc(l.details)}" data-name="${esc(l.target_name || '')}">${esc(t('screenshot'))}</button>`
                    : esc(l.details || '')}</td>
            </tr>`).join('')}</table>`;
        body.querySelectorAll('[data-shot]').forEach((b) => { b.onclick = () => showScreenshot(b.dataset.shot, b.dataset.name); });
    }
}

// ───────────────────────────── server ─────────────────────────────

const WEATHERS = ['EXTRASUNNY', 'CLEAR', 'CLOUDS', 'OVERCAST', 'RAIN', 'THUNDER', 'CLEARING', 'SMOG', 'FOGGY', 'SNOW', 'SNOWLIGHT', 'BLIZZARD', 'XMAS', 'HALLOWEEN', 'NEUTRAL'];
let resourceQuery = '';

async function renderServer() {
    const weatherOk = can('weather') && me.weather && me.weather !== 'none';
    content.innerHTML = `
        <h2>${esc(t('server'))}</h2>
        <div class="scroll self">
        <div class="quick">
            ${can('announce') ? `
            <div class="qbox">
                <div class="section">${esc(t('announce'))}</div>
                <textarea id="atext" maxlength="300" placeholder="${esc(t('announce_ph'))}"></textarea>
                <div class="toolbar">
                    <label class="mini">${esc(t('delay_min'))}<input type="number" id="adelay" value="0" min="0"></label>
                    <label class="mini">${esc(t('every_min'))}<input type="number" id="aevery" value="0" min="0"></label>
                    <span class="grow"></span>
                    <button class="btn" id="asched">${esc(t('schedule'))}</button>
                    <button class="btn primary" id="asend">${esc(t('send'))}</button>
                </div>
                <div class="section">${esc(t('scheduled'))}</div>
                <div id="slist" class="small"></div>
            </div>` : ''}
            ${can('weather') ? `
            <div class="qbox">
                <div class="section">${esc(t('weather'))}</div>
                ${weatherOk ? `
                <div class="toolbar">
                    <select id="wsel" class="grow">${WEATHERS.map((w) => `<option value="${w}">${w}</option>`).join('')}</select>
                    <button class="btn" id="wapply">${esc(t('apply'))}</button>
                </div>
                <div class="section">${esc(t('time_of_day'))}</div>
                <div class="toolbar">
                    <input type="number" id="thour" min="0" max="23" value="12" style="width:70px">
                    <span>:</span>
                    <input type="number" id="tmin" min="0" max="59" value="0" style="width:70px">
                    <label class="check"><input type="checkbox" id="tfreeze"> ${esc(t('freeze_time'))}</label>
                    <span class="grow"></span>
                    <button class="btn" id="tapply">${esc(t('apply'))}</button>
                </div>
                <div class="toolbar">
                    <span class="grow">${esc(t('blackout'))}</span>
                    <button class="btn small" data-blackout="1">${esc(t('on'))}</button>
                    <button class="btn small" data-blackout="0">${esc(t('off'))}</button>
                </div>
                <div class="muted small">${esc(me.weather)}</div>` : `<div class="muted small">${esc(t('weather_other'))}</div>`}
            </div>` : ''}
            ${can('massactions') ? `
            <div class="qbox">
                <div class="section">${esc(t('everyone'))}</div>
                <div class="toolbar">
                    <button class="btn" id="m_reviveall">${esc(t('reviveall'))}</button>
                    <span class="grow"></span>
                    <input type="number" id="m_radius" value="50" min="1" max="1000" style="width:80px">
                    <span class="muted small">m</span>
                    <button class="btn" id="m_reviveradius">${esc(t('reviveradius'))}</button>
                </div>
                <div class="toolbar">
                    <button class="btn" id="m_itemall">${esc(t('giveitemall'))}</button>
                    <button class="btn" id="m_moneyall">${esc(t('givemoneyall'))}</button>
                </div>
            </div>` : ''}
            ${can('storage') || can('garage') || can('clearinv') ? `
            <div class="qbox">
                <div class="section">${esc(t('storage_garage'))}</div>
                ${can('storage') ? `
                <div class="toolbar">
                    <input type="text" id="s_stash" list="dl_stashes" autocomplete="off" class="grow" maxlength="50" placeholder="${esc(t('stash_ph'))}">
                    <button class="btn" id="s_stashgo">${esc(t('open_stash'))}</button>
                </div>
                <div class="toolbar">
                    <input type="text" id="s_trunk" list="dl_plates" autocomplete="off" class="grow" maxlength="8" placeholder="${esc(t('plate'))}">
                    <button class="btn" id="s_trunkgo">${esc(t('open_vehstore'))}</button>
                </div>` : ''}
                ${can('garage') ? `
                <div class="toolbar">
                    <input type="text" id="s_gplate" list="dl_plates" autocomplete="off" class="grow" maxlength="8" placeholder="${esc(t('plate'))}">
                    <button class="btn" data-gstate="1">${esc(t('in_garage'))}</button>
                    <button class="btn" data-gstate="0">${esc(t('out_garage'))}</button>
                </div>` : ''}
                ${can('clearinv') ? `
                <div class="toolbar">
                    <input type="text" id="s_cid" class="grow" maxlength="20" placeholder="${esc(t('citizenid'))}">
                    <button class="btn danger" id="s_clearoff">${esc(t('clearinv_offline'))}</button>
                </div>` : ''}
            </div>` : ''}
        </div>
        ${can('resources') ? `
        <div class="qbox">
            <div class="toolbar">
                <div class="section grow">${esc(t('resources'))} <span id="rcount"></span></div>
                <input type="text" id="rsearch" style="width:220px" placeholder="${esc(t('search'))}">
            </div>
            <div id="rlist" class="rlist"></div>
        </div>` : ''}
        </div>`;

    // ── everyone ──
    const act = (name, data) => nui('action', { name, data });
    if ($('#m_reviveall')) {
        $('#m_reviveall').onclick = () => modal(t('reviveall'), [], () => act('reviveall'));
        $('#m_reviveradius').onclick = () => act('reviveradius', { radius: Number($('#m_radius').value) });
        $('#m_itemall').onclick = async () => {
            const items = await catalog('items');
            modal(t('giveitemall'), [
                { k: 'item', label: t('item'), type: 'pick', opts: items.map((i) => ({ v: i.name, l: i.label })) },
                { k: 'count', label: t('count'), type: 'number', def: 1 },
            ], (d) => act('giveitemall', d));
        };
        $('#m_moneyall').onclick = () => modal(t('givemoneyall'), [
            { k: 'account', label: t('account'), type: 'select', opts: [{ v: 'cash', l: t('cash') }, { v: 'bank', l: t('bank') }] },
            { k: 'amount', label: t('amount'), type: 'number' },
        ], (d) => act('givemoneyall', d));
    }

    // ── stash / trunk / garage / offline inventory ──
    const val = (id) => ($(id) ? $(id).value.trim() : '');
    fillStorageLists();
    if ($('#s_stashgo')) {
        $('#s_stashgo').onclick = () => { if (val('#s_stash')) openStash(val('#s_stash')); };
        $('#s_trunkgo').onclick = () => { if (val('#s_trunk')) openVehStorage(val('#s_trunk').toUpperCase()); };
    }
    content.querySelectorAll('[data-gstate]').forEach((b) => {
        b.onclick = () => { if (val('#s_gplate')) act('garagestate', { plate: val('#s_gplate').toUpperCase(), state: Number(b.dataset.gstate) }); };
    });
    if ($('#s_clearoff')) $('#s_clearoff').onclick = () => {
        const cid = val('#s_cid');
        if (cid) modal(`${t('clearinv_offline')} · ${cid}`, [], () => act('clearinvoffline', { citizenid: cid }));
    };

    if (can('announce')) {
        const text = () => $('#atext').value.trim();
        $('#asend').onclick = () => {
            if (!text()) return;
            nui('action', { name: 'announce', data: { text: text() } });
            $('#atext').value = '';
        };
        $('#asched').onclick = () => {
            if (!text()) return;
            nui('action', { name: 'schedule', data: { text: text(), delay: Number($('#adelay').value) || 0, every: Number($('#aevery').value) || 0 } });
            $('#atext').value = '';
        };
        const list = (await nui('getSchedules')) || [];
        if (tab !== 'server' || !$('#slist')) return;
        $('#slist').innerHTML = list.map((s) => `
            <div class="srow">
                <span class="grow">${esc(s.text)}<div class="muted">${esc(t('in_min', Math.ceil(s.inSeconds / 60)))} · ${s.every > 0 ? esc(t('every', s.every)) : esc(t('once'))} · ${esc(s.by)}</div></span>
                <button class="btn small danger" data-unsched="${s.id}">✕</button>
            </div>`).join('') || `<div class="muted">${esc(t('no_data'))}</div>`;
        $('#slist').querySelectorAll('[data-unsched]').forEach((b) => {
            b.onclick = () => nui('action', { name: 'unschedule', data: { id: Number(b.dataset.unsched) } });
        });
    }

    if (weatherOk) {
        $('#wapply').onclick = () => nui('action', { name: 'weather', data: { weather: $('#wsel').value } });
        $('#tapply').onclick = () => nui('action', { name: 'time', data: { hour: Number($('#thour').value), minute: Number($('#tmin').value), freeze: $('#tfreeze').checked } });
        content.querySelectorAll('[data-blackout]').forEach((b) => {
            b.onclick = () => nui('action', { name: 'blackout', data: { state: b.dataset.blackout === '1' } });
        });
    }

    if (can('resources')) {
        const res = (await nui('getResources')) || [];
        if (tab !== 'server' || !$('#rlist')) return;
        const input = $('#rsearch');
        input.value = resourceQuery;
        const draw = () => {
            const q = resourceQuery.trim().toLowerCase();
            const hits = res.filter((r) => !q || r.name.toLowerCase().includes(q));
            $('#rcount').textContent = `(${hits.length})`;
            $('#rlist').innerHTML = hits.map((r) => `
                <div class="srow">
                    <span class="grow ellipsis">${esc(r.name)}</span>
                    <span class="tag ${r.state === 'started' ? 'ok' : 'off'}">${esc(r.state)}</span>
                    ${r.state === 'started'
                        ? `<button class="btn small" data-res="restart" data-n="${esc(r.name)}">${esc(t('restart'))}</button>
                           <button class="btn small danger" data-res="stop" data-n="${esc(r.name)}">${esc(t('stop'))}</button>`
                        : `<button class="btn small" data-res="start" data-n="${esc(r.name)}">${esc(t('start'))}</button>`}
                </div>`).join('');
            $('#rlist').querySelectorAll('[data-res]').forEach((b) => {
                b.onclick = () => modal(`${t(b.dataset.res)} · ${b.dataset.n}`, [], () =>
                    nui('action', { name: 'resource', data: { name: b.dataset.n, op: b.dataset.res } }));
            });
        };
        input.oninput = () => { resourceQuery = input.value; draw(); };
        draw();
    }
}

// ───────────────────────────── helpers ─────────────────────────────

const fmtDur = (s) => {
    s = Math.max(0, Number(s) || 0);
    const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60);
    return h > 0 ? `${h}h ${m}m` : `${m}m`;
};
const fmtDate = (unix) => unix ? new Date(unix * 1000).toLocaleDateString() : '-';
const fmtClock = (unix) => unix ? new Date(unix * 1000).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) : '';

let audioCtx;
function beep(freq = 880) {
    try {
        audioCtx = audioCtx || new (window.AudioContext || window.webkitAudioContext)();
        const o = audioCtx.createOscillator();
        const g = audioCtx.createGain();
        o.frequency.value = freq;
        g.gain.setValueAtTime(0.08, audioCtx.currentTime);
        g.gain.exponentialRampToValueAtTime(0.0001, audioCtx.currentTime + 0.4);
        o.connect(g);
        g.connect(audioCtx.destination);
        o.start();
        o.stop(audioCtx.currentTime + 0.4);
    } catch (e) { /* no audio */ }
}

// ───────────────────────────── player profile (online and offline) ─────────────────────────────

let currentProfile = null;   // { el, license, opts }

async function renderProfile(el, license, opts = {}) {
    currentProfile = { el, license, opts };
    const p = await nui('getProfile', { license });
    if (!el.isConnected || !currentProfile || currentProfile.license !== license) return;
    if (!p || !p.license) { el.innerHTML = opts.header ? `<div class="empty">${esc(t('no_data'))}</div>` : ''; return; }

    const history = p.history || [];
    const count = (a) => history.filter((h) => h.action === a).length;
    el.innerHTML = `
        ${opts.header ? `
        <div class="toolbar">
            <h2 class="grow ellipsis">${esc(p.name)}${p.rank ? `<span class="tag">${esc(p.rank)}</span>` : ''}</h2>
            ${p.online ? `<span class="tag ok">${esc(t('online'))} · #${p.online}</span>` : `<span class="tag off">${esc(t('offline'))}</span>`}
        </div>` : `<div class="section">${esc(t('history'))}</div>`}
        <div class="stats">
            <div><b>${esc(fmtDur(p.playtime))}</b><span>${esc(t('playtime'))}</span></div>
            <div><b>${esc(fmtDate(p.first_seen))}</b><span>${esc(t('first_seen'))}</span></div>
            <div><b>${p.online ? esc(t('online')) : esc(fmtDate(p.last_seen))}</b><span>${esc(t('last_seen'))}</span></div>
            <div><b>${count('warn')} / ${count('kick')} / ${(p.bans || []).length}</b><span>${esc(t('warns_kicks_bans'))}</span></div>
        </div>
        ${opts.header ? `
        <div class="kv">${[['license', p.license], ['discord', p.discord], ['fivem', p.fivem], ['steam', p.steam]].filter(([, v]) => v)
            .map(([k, v]) => `<div>${k}</div><div class="copy small" data-copy="${esc(v)}">${esc(v)}</div>`).join('')}</div>` : ''}
        ${opts.header && !p.online && can('ban') ? `<div class="toolbar"><button class="btn danger" id="pr_ban">${esc(t('ban_offline'))}</button></div>` : ''}

        ${can('notes') ? `
        <div class="section">${esc(t('notes'))} (${(p.notes || []).length})</div>
        <div class="toolbar"><input type="text" id="pr_note" class="grow" maxlength="500" placeholder="${esc(t('note_ph'))}"><button class="btn" id="pr_add">${esc(t('add'))}</button></div>
        ${(p.notes || []).map((n) => `
            <div class="note"><span class="grow">${esc(n.note)}<div class="muted small">${esc(n.author)} · ${esc(fmtTime(n.created_at))}</div></span>
            <button class="btn small danger" data-delnote="${n.id}">✕</button></div>`).join('')}` : ''}

        <div class="section">${esc(t('names'))}</div>
        <div class="chips">${(p.names || []).map((n) => `<span class="chip static">${esc(n.name)}</span>`).join('')}</div>

        <div class="section">${esc(t('history'))}</div>
        ${history.map((h) => `
            <div class="hrow"><span class="tag">${esc(h.action)}</span><span class="grow small">${esc(h.details || '')}</span>
            <span class="muted small">${esc(h.staff_name)} · ${esc(fmtDate(h.created_at))}</span></div>`).join('') || `<div class="muted small">${esc(t('no_history'))}</div>`}
        ${(p.bans || []).filter((b) => b.screenshot).map((b) => `
            <button class="btn small" data-shot="${esc(b.screenshot)}" data-name="${esc(p.name)}">${esc(t('screenshot'))} · ban #${b.id}</button>`).join('')}`;

    el.querySelectorAll('[data-copy]').forEach((c) => { c.onclick = () => copy(c.dataset.copy); });
    el.querySelectorAll('[data-shot]').forEach((b) => { b.onclick = () => showScreenshot(b.dataset.shot, b.dataset.name); });
    el.querySelectorAll('[data-delnote]').forEach((b) => {
        b.onclick = () => nui('action', { name: 'delnote', data: { id: Number(b.dataset.delnote) } });
    });
    const add = el.querySelector('#pr_add');
    if (add) {
        const input = el.querySelector('#pr_note');
        const send = () => {
            const note = input.value.trim();
            if (note) nui('action', { name: 'addnote', data: { license: p.license, note } });
        };
        add.onclick = send;
        input.onkeydown = (e) => { if (e.key === 'Enter') send(); };
    }
    const ban = el.querySelector('#pr_ban');
    if (ban) {
        ban.onclick = () => modal(`${t('ban_offline')} · ${p.name}`, [
            { k: 'hours', label: t('hours'), type: 'select', num: true, opts: me.banDurations.map((d) => ({ v: d.hours, l: d.label })) },
            { k: 'reason', label: t('reason') },
        ], (d) => nui('action', { name: 'banoffline', data: { license: p.license, hours: d.hours, reason: d.reason } }));
    }
}

// ───────────────────────────── inventory ─────────────────────────────

let currentInv = null;

async function openInventory(p) {
    currentInv = p;
    const inv = await nui('getInventory', { id: p.id });
    const box = $('#modal-box');
    box.classList.add('wide');
    box.dataset.view = 'inventory';
    const items = (inv && inv.items) || [];
    const money = (inv && inv.money) || {};
    box.innerHTML = `
        <h2>${esc(t('inventory'))} · ${esc(p.name)}</h2>
        <div class="toolbar small">
            ${money.cash != null ? `<span class="tag ok">${esc(t('cash'))}: $${Number(money.cash).toLocaleString()}</span>` : ''}
            ${money.bank != null ? `<span class="tag">${esc(t('bank'))}: $${Number(money.bank).toLocaleString()}</span>` : ''}
            <span class="grow"></span><span class="muted">${items.length}</span>
        </div>
        <div class="scroll inv">${items.length ? `<table>
            ${items.map((i) => `<tr>
                <td class="muted small">${i.slot ?? ''}</td>
                <td>${esc(i.label)}<div><code class="small">${esc(i.name)}</code></div></td>
                <td style="text-align:right"><b>x${Number(i.count) || 0}</b></td>
                <td class="nowrap" style="text-align:right">${can('clearinv') ? `
                    <button class="btn small" data-rm="1" data-item="${esc(i.name)}" data-slot="${i.slot ?? ''}">${esc(t('remove_one'))}</button>
                    <button class="btn small danger" data-rm="${Number(i.count) || 1}" data-item="${esc(i.name)}" data-slot="${i.slot ?? ''}">${esc(t('remove_all'))}</button>` : ''}
                </td></tr>`).join('')}</table>` : `<div class="empty">${esc(t('no_data'))}</div>`}
        </div>
        <div class="modal-foot">
            ${can('clearinv') ? `<button class="btn danger" id="inv_clear">${esc(t('clearinv'))}</button>` : ''}
            <span class="grow"></span>
            <button class="btn primary" id="inv_close">${esc(t('close_report'))}</button>
        </div>`;
    $('#modal').classList.remove('hidden');
    $('#inv_close').onclick = () => { currentInv = null; $('#modal').classList.add('hidden'); };
    box.querySelectorAll('[data-rm]').forEach((b) => {
        b.onclick = () => nui('action', { name: 'removeitem', target: p.id,
            data: { item: b.dataset.item, count: Number(b.dataset.rm), slot: b.dataset.slot === '' ? null : Number(b.dataset.slot) } });
    });
    if ($('#inv_clear')) $('#inv_clear').onclick = () => modal(`${t('clearinv')} · ${p.name}`, [], () => nui('action', { name: 'clearinv', target: p.id }));
}

// ───────────────────────────── lookup ─────────────────────────────

let lookupQuery = '';
let lookupSel = null;

function loadLookup() {
    content.innerHTML = `
        <div class="toolbar">
            <h2 class="grow">${esc(t('lookup'))} <span class="muted small" id="lcount"></span></h2>
            <input type="text" id="lsearch" style="width:280px" placeholder="${esc(t('search_lookup'))}">
        </div>
        <div class="split"><div class="list" id="llist"></div><div class="detail" id="lprofile"><div class="empty">${esc(t('select_player'))}</div></div></div>`;
    const input = $('#lsearch');
    input.value = lookupQuery;
    let timer;
    input.oninput = () => {
        lookupQuery = input.value;
        clearTimeout(timer);
        timer = setTimeout(fillLookup, 300);
    };
    fillLookup();
    if (lookupSel) renderProfile($('#lprofile'), lookupSel, { header: true });
}

async function fillLookup() {
    const rows = (await nui('searchPlayers', { search: lookupQuery })) || [];
    if (tab !== 'lookup' || !$('#llist')) return;
    $('#lcount').textContent = rows.length;
    $('#llist').innerHTML = rows.map((r) => `
        <div class="row ${lookupSel === r.license ? 'sel' : ''}" data-lic="${esc(r.license)}">
            <div class="grow">
                <div class="ellipsis">${esc(r.name)}${r.online ? `<span class="tag ok">#${r.online}</span>` : ''}</div>
                <div class="muted small ellipsis">${esc(t('last_seen'))}: ${esc(fmtDate(r.last_seen))} · ${esc(fmtDur(r.playtime))}</div>
            </div>
        </div>`).join('') || `<div class="empty">${esc(t('no_data'))}</div>`;
    $('#llist').querySelectorAll('[data-lic]').forEach((r) => {
        r.onclick = () => {
            lookupSel = r.dataset.lic;
            $('#llist').querySelectorAll('.row').forEach((x) => x.classList.toggle('sel', x === r));
            renderProfile($('#lprofile'), lookupSel, { header: true });
        };
    });
}

// ───────────────────────────── staff chat ─────────────────────────────

let chatLog = [];
let unread = 0;

async function loadChat() {
    unread = 0;
    setBadge(0, 'chat');
    content.innerHTML = `
        <h2>${esc(t('chat'))}</h2>
        <div class="scroll chatlog" id="clog"></div>
        <div class="toolbar">
            <input type="text" id="cmsg" class="grow" maxlength="300" placeholder="${esc(t('chat_ph'))}">
            <button class="btn primary" id="csend">${esc(t('send'))}</button>
        </div>`;
    const input = $('#cmsg');
    const send = () => {
        const text = input.value.trim();
        if (!text) return;
        nui('action', { name: 'staffchat', data: { text } });
        input.value = '';
    };
    $('#csend').onclick = send;
    input.onkeydown = (e) => { if (e.key === 'Enter') send(); };
    input.focus();
    const list = await nui('getStaffChat');
    if (Array.isArray(list)) chatLog = list;
    renderChat();
}

function renderChat() {
    const el = $('#clog');
    if (!el || tab !== 'chat') return;
    el.innerHTML = chatLog.map((m) => `
        <div class="cmsg ${me && m.id === me.id ? 'mine' : ''}">
            <div class="small muted">${esc(m.from)}${m.rank ? ` <span class="tag">${esc(m.rank)}</span>` : ''} · ${esc(fmtClock(m.time))}</div>
            <div>${esc(m.text)}</div>
        </div>`).join('') || `<div class="empty">${esc(t('no_data'))}</div>`;
    el.scrollTop = el.scrollHeight;
}

function onStaffChat(m, sound) {
    chatLog.push(m);
    if (chatLog.length > 100) chatLog.shift();
    const mine = me && m.id === me.id;
    if (visible && tab === 'chat') {
        renderChat();
    } else if (!mine) {
        unread += 1;
        setBadge(unread, 'chat');
        toast(`${m.from}: ${m.text}`, 'info');
    }
    if (sound !== false && !mine) beep(660);
}

// ───────────────────────────── staff stats ─────────────────────────────

async function loadStats() {
    content.innerHTML = `<h2>${esc(t('stats'))}</h2><div class="scroll" id="stbody"></div>`;
    const rows = (await nui('getStaffStats')) || [];
    if (tab !== 'stats' || !$('#stbody')) return;
    $('#stbody').innerHTML = rows.length ? `<table>
        <tr><th>${esc(t('staff'))}</th><th>${esc(t('online_time'))}</th><th>${esc(t('actions_30d'))}</th>
            <th>${esc(t('reports_30d'))}</th><th>${esc(t('bans_30d'))}</th><th>${esc(t('last_seen'))}</th></tr>
        ${rows.map((r) => `<tr>
            <td>${r.online ? '<span class="dot"></span>' : ''}${esc(r.name)}${r.rank ? `<span class="tag">${esc(r.rank)}</span>` : ''}</td>
            <td>${esc(fmtDur(r.online_seconds))}</td><td>${Number(r.actions) || 0}</td>
            <td>${Number(r.reports) || 0}</td><td>${Number(r.bans) || 0}</td>
            <td class="small muted">${r.online ? esc(t('online')) : esc(fmtDate(r.last_seen))}</td>
        </tr>`).join('')}</table>` : `<div class="empty">${esc(t('no_data'))}</div>`;
}

// ───────────────────────────── open / close ─────────────────────────────

function open() {
    visible = true;
    $('#title').textContent = t('title');
    $('#rank').textContent = me.rank;
    $('#foot').textContent = `${me.framework} · ID ${me.id}`;
    $('#panel').classList.remove('hidden');
    // Lists are read again on every open, so items / cars / peds added meanwhile show up
    for (const k of Object.keys(catalogs)) delete catalogs[k];
    const first = TABS.find((x) => x.show());
    if (!tab || !TABS.find((x) => x.id === tab && x.show())) tab = first ? first.id : null;
    renderTabs();
    loadTab();
    if (tab !== 'reports' && can('reports')) nui('getReports').then((l) => setBadge((l || []).filter((r) => !r.claimedBy).length));
}

function hide() {
    visible = false;
    $('#panel').classList.add('hidden');
    $('#modal').classList.add('hidden');
}

window.addEventListener('keydown', (e) => {
    if (e.key !== 'Escape' || !visible) return;
    if (!$('#modal').classList.contains('hidden')) {
        $('#modal').classList.add('hidden');
        return;
    }
    hide();
    nui('close');
});

window.addEventListener('message', (e) => {
    const m = e.data || {};
    switch (m.action) {
        case 'open':
            T = m.ui || {};
            me = m.me;
            selfState = m.self || {};
            speeds = m.speeds || speeds;
            open();
            break;
        case 'close': hide(); break;
        case 'toast': toast(m.text, m.type); break;
        case 'announce': announce(m.title, m.text, m.by); break;
        case 'warn': warn(m.text); break;
        case 'copy': {   // /vector3 etc.: the game shows its own notification
            const ta = document.createElement('textarea');
            ta.value = String(m.text || '');
            document.body.appendChild(ta);
            ta.select();
            document.execCommand('copy');
            ta.remove();
            break;
        }
        case 'screenshot': if (visible) showScreenshot(m.url, m.name); else toast(`${t('screenshot')}: ${m.name}`, 'success'); break;
        case 'noclip': noclipBadge(m.state, m.speed); break;
        case 'self':
            selfState = m.self || {};
            if (visible && tab === 'self') loadTab();
            break;
        case 'staffchat': if (m.msg) onStaffChat(m.msg, m.sound); break;
        case 'ping': if (m.sound !== false) beep(m.kind === 'report' ? 990 : 660); break;
        case 'refresh':
            if (!visible) break;
            if (m.tab === 'profile') {
                if (currentProfile && currentProfile.el.isConnected) renderProfile(currentProfile.el, currentProfile.license, currentProfile.opts);
            } else if (m.tab === 'inventory') {
                if (currentInv && ($('#modal').classList.contains('hidden') || $('#modal-box').dataset.view === 'inventory')) openInventory(currentInv);
            } else if (m.tab === tab) loadTab();
            else if (m.tab === 'reports') nui('getReports').then((l) => setBadge((l || []).filter((r) => !r.claimedBy).length));
            break;
    }
});
