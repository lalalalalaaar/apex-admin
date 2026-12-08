fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'apex-admin'
author 'Apex Scripts'
description 'Staff panel for Qbox / QBCore: players, spectate, noclip, bans, player database, staff chat, logs'
version '1.2.0'

shared_scripts {
    'config.lua',
    'locales/*.lua',
    'shared/locale.lua',
    'bridge/framework.lua',
}

client_scripts {
    'data/peds.lua',
    'client/main.lua',
    'client/tools.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
    'server/features.lua',
    'server/extra.lua',
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/app.js',
}

dependencies {
    'oxmysql',
}

-- Files buyers can edit when the resource is published through CFX Asset Escrow
escrow_ignore {
    'config.lua',
    'locales/*.lua',
    'bridge/framework.lua',
    'data/peds.lua',
}
