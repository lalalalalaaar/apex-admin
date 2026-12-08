# apex-admin

A free staff panel for FiveM servers running **Qbox** or **QBCore**. One menu for moderation, player lookup, bans, reports, staff chat, inventories, vehicles, weather and logs.

- Works on Qbox and QBCore, with ox_inventory, qb-inventory, ps-inventory or lj-inventory
- Ranks through ACE permissions, so they work the same on every framework
- Every action is checked on the server (permission, rank level, input limits, rate limits) and logged
- 6 languages: English, Deutsch, Français, Español, Português (BR), Türkçe
- Same keys and commands as ps-adminmenu, so staff do not have to relearn anything

![Players](images/01-players.png)

| | |
|---|---|
| ![Player actions](images/02-player-actions.png) | ![Self](images/06-self.png) |
| ![Player lookup](images/13-player-lookup.png) | ![Server](images/17-server.png) |

<details>
<summary>More screenshots</summary>

| | |
|---|---|
| ![Inventory](images/03-inventory.png) | ![Ban](images/04-ban.png) |
| ![Give car](images/05-give-car.png) | ![Vehicles](images/07-vehicles.png) |
| ![Items](images/08-items.png) | ![Weapons](images/09-weapons.png) |
| ![Peds](images/10-peds.png) | ![Reports](images/11-reports.png) |
| ![Staff chat](images/12-staff-chat.png) | ![Bans](images/14-bans.png) |
| ![Logs](images/15-logs.png) | ![Staff stats](images/16-staff-stats.png) |
| ![Stash owners](images/18-stash-owners.png) | ![Trunk and glovebox](images/19-trunk-glovebox.png) |

</details>

## Features

**Players**
- Go to, bring, spectate, freeze, routing bucket (rescue players stuck in another "dimension")
- Revive, heal, feed & water (hunger and thirst to 100), remove stress, kill
- Mute, cuff, warn, kick, ban, **offline ban**, screenshot of their screen (Fivemanage)
- Give / remove money, give items and weapons, set job and gang, change or reset ped, clothing menu
- **Give car** straight into their garage, with your own plate or a random one
- View and edit inventory, remove items, clear it (also offline by citizen ID)
- Fun actions: drunk, sound, fire, explode (Owner only by default)

**Player database**
- Lookup for everyone who ever joined, online or offline: playtime, first and last seen, known names
- Warn / kick / ban history and **staff notes** that stay with the player
- Ban list: edit reason or length, unban, and the screenshot taken at the moment of the ban

**Staff**
- Staff chat in the panel and with `/sc`
- `/report` system with claim and close
- Staff stats: online time, actions, reports closed and bans in the last 30 days

**Self**
- Noclip, god mode, invisible, infinite ammo, player names, player blips, show coords, delete laser
- Teleport to waypoint, to coordinates, back to the last spot
- Vehicle, item, weapon and ped browsers. They read your server's lists, add-on cars and peds included
- Quick vehicle tools: fix, delete, max upgrade, paint, refuel, change plate
- Saved locations shared by all staff

**Server**
- Revive all, revive in a radius, give an item or money to everyone
- **Open any stash** by name. For personal stashes, pick whose copy to open
- **Trunk and glovebox by plate**, also for cars parked in a garage (ox_inventory)
- Set a car in or out of the garage
- Announcements, scheduled and repeating announcements
- Weather, time and blackout
- Resource manager: start, stop and restart resources (Owner only by default)

## Requirements

| Resource | |
|---|---|
| [oxmysql](https://github.com/overextended/oxmysql) | **required** |
| [qbx_core](https://github.com/Qbox-project/qbx_core) or [qb-core](https://github.com/qbcore-framework/qb-core) | **required** |
| ox_inventory, qb-inventory, ps-inventory or lj-inventory | for inventory, stash and trunk tools |
| [fmsdk](https://docs.fivemanage.com/fivem-sdk/installation) + screencapture (or screenshot-basic) | optional: screenshots and Fivemanage logs |
| pma-voice or the default voice chat | optional: mute |
| illenium-appearance or qb-clothing | optional: clothing menu and ped reset |
| ox_fuel, cdn-fuel, ps-fuel or LegacyFuel | optional: refuel |
| qbx_medical or qb-ambulancejob | optional: revive through your medical script |
| qb-weathersync | optional: the panel uses its own weather sync when it is not there |

ox_lib is not required.

## Installation

1. Download the latest release and put the `apex-admin` folder in your `resources` folder. Keep the folder name `apex-admin`.
2. Import `apex_admin.sql` into your database.
3. In `server.cfg`, start it **after** oxmysql and your core:
   ```
   ensure oxmysql
   ensure qbx_core        # or qb-core
   ensure apex-admin
   ```
4. Give your staff a rank, also in `server.cfg`:
   ```
   add_ace group.god   apexadmin.god   allow
   add_ace group.admin apexadmin.admin allow
   add_ace group.mod   apexadmin.mod   allow

   add_principal identifier.license:YOUR_LICENSE group.god
   ```
   You can find your license in txAdmin's player list. Use `identifier.license:` lines: offline bans use them to stop anyone banning a higher-ranked staff member.
5. Restart the server, join, and press **PAGE DOWN** or type `/admin`.

**Optional: Fivemanage** (screenshots and a logs dashboard):
```
ensure screencapture         # only for screenshots, must start before fmsdk
ensure fmsdk                 # folder must be named fmsdk, directly in resources/
ensure apex-admin

set FIVEMANAGE_LOGS_API_KEY  "your-logs-key"
set FIVEMANAGE_MEDIA_API_KEY "your-media-key"   # only for screenshots
```
Both turn on by themselves when fmsdk is running. Without fmsdk, logs still go to the database and the panel's Logs tab.

## Usage

| What | Default |
|---|---|
| Open panel | `/admin` or **PAGE DOWN** |
| Noclip | `/nc` or **PAGE UP** |
| Delete vehicle / fix / teleport to marker | `/dv`, `/fix`, `/tpm` |
| Copy position to clipboard | `/vector2`, `/vector3`, `/vector4`, `/heading` |
| Full ammo in your weapon | `/setammo` |
| Staff chat | `/sc <message>` or the Chat tab |
| Player report (everyone) | `/report <message>` |
| Stop spectating | **BACKSPACE** |

Noclip: W/A/S/D to move, SPACE up, CTRL down, mouse wheel for speed, SHIFT faster, ALT slower.

Staff can rebind the keys in **Settings → Key Bindings → FiveM**. Staff commands are only registered for staff, so the core's own `/dv` or `/tpm` keep working for everyone else.

## Configuration

Everything is in `config.lua`:

- **Ranks and permissions**: three ranks by default (Owner, Admin, Moderator), each with its own list of allowed actions. A rank can only warn, kick, ban, freeze or clear the inventory of players with a **lower** level.
- **Language**: `Config.Locale`. Add your own in `locales/`.
- **Notifications**: `Config.Notify`. It can use your framework's own, `ox_lib`, `okokNotify`, `mythic_notify`, `pNotify`, `t-notify`, `brutal_notify`, `wasabi_notify` or `lation_ui`. For any other script, use `'custom'` with `Config.CustomNotify`:
  ```lua
  Config.Notify = 'custom'
  Config.CustomNotify = function(msg, typ)   -- typ: 'info' | 'success' | 'error' | 'warning'
      exports['my_notify']:Show(msg, typ, 5000)
  end
  ```
- **Keys and commands**: `Config.OpenKey`, `Config.NoclipKey`, `Config.Commands`.
- **Revive**: `Config.ReviveEvent` is the event your medical script listens to.
- **Clothing and fuel**: `Config.OpenClothing` and `Config.SetFuel` support the common scripts. Edit them for others.
- **Weather**: `'auto'` uses qb-weathersync when it runs, steps aside for Renewed-Weathersync, cd_easytime and vSync, and otherwise uses its own sync.
- Ban durations, give limits, give-car garage, stash size, automatic announcements, extra peds.

If your server blocks the resource manager's start/stop, add:
```
add_ace resource.apex-admin command allow
```

## Troubleshooting

- **The panel does not open**: your license has no rank. Check the `add_principal` line and restart the server.
- **Screenshots fail**: check that screencapture (or screenshot-basic) starts before fmsdk, and that `FIVEMANAGE_MEDIA_API_KEY` is set.
- **Notifications show in the panel's style**: the script in `Config.Notify` is not running. The F8 console says why.
- **A trunk will not open**: the plate must belong to an owned vehicle. On ox_inventory, parked cars open from the database and save when you close them.

## Support

Found a bug or have an idea? Open an issue on GitHub. Include your framework (Qbox or QBCore), your inventory script, and any error from the server console or F8.
