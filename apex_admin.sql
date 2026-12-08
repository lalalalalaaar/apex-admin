-- apex-admin tables. Import once into your server database.
-- Times are unix seconds (UTC). expires_at = 0 means a permanent ban.
-- Missing identifiers are stored as '' (empty), never NULL.

CREATE TABLE IF NOT EXISTS `apex_admin_bans` (
    `id`         INT          NOT NULL AUTO_INCREMENT,
    `name`       VARCHAR(100) NOT NULL,
    `license`    VARCHAR(80)  NOT NULL DEFAULT '',
    `license2`   VARCHAR(80)  NOT NULL DEFAULT '',
    `discord`    VARCHAR(60)  NOT NULL DEFAULT '',
    `fivem`      VARCHAR(60)  NOT NULL DEFAULT '',
    `steam`      VARCHAR(60)  NOT NULL DEFAULT '',
    `reason`     VARCHAR(255) NOT NULL,
    `banned_by`  VARCHAR(100) NOT NULL,
    `expires_at` BIGINT       NOT NULL DEFAULT 0,
    `created_at` BIGINT       NOT NULL,
    `screenshot` VARCHAR(255) NOT NULL DEFAULT '',
    PRIMARY KEY (`id`),
    KEY `idx_license` (`license`),
    KEY `idx_license2` (`license2`),
    KEY `idx_discord` (`discord`),
    KEY `idx_fivem` (`fivem`),
    KEY `idx_steam` (`steam`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `apex_admin_warns` (
    `id`         INT          NOT NULL AUTO_INCREMENT,
    `license`    VARCHAR(80)  NOT NULL DEFAULT '',
    `name`       VARCHAR(100) NOT NULL,
    `reason`     VARCHAR(255) NOT NULL,
    `warned_by`  VARCHAR(100) NOT NULL,
    `created_at` BIGINT       NOT NULL,
    PRIMARY KEY (`id`),
    KEY `idx_license` (`license`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `apex_admin_logs` (
    `id`             INT          NOT NULL AUTO_INCREMENT,
    `staff_name`     VARCHAR(100) NOT NULL,
    `staff_license`  VARCHAR(80)  NOT NULL DEFAULT '',
    `action`         VARCHAR(32)  NOT NULL,
    `target_name`    VARCHAR(100) NOT NULL DEFAULT '',
    `target_license` VARCHAR(80)  NOT NULL DEFAULT '',
    `details`        VARCHAR(255) NOT NULL DEFAULT '',
    `created_at`     BIGINT       NOT NULL,
    PRIMARY KEY (`id`),
    KEY `idx_created` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Every player who has joined: used for offline bans, player lookup and playtime
CREATE TABLE IF NOT EXISTS `apex_admin_players` (
    `license`    VARCHAR(80)  NOT NULL,
    `license2`   VARCHAR(80)  NOT NULL DEFAULT '',
    `discord`    VARCHAR(60)  NOT NULL DEFAULT '',
    `fivem`      VARCHAR(60)  NOT NULL DEFAULT '',
    `steam`      VARCHAR(60)  NOT NULL DEFAULT '',
    `name`       VARCHAR(100) NOT NULL,
    `first_seen` BIGINT       NOT NULL,
    `last_seen`  BIGINT       NOT NULL,
    `playtime`   BIGINT       NOT NULL DEFAULT 0,
    PRIMARY KEY (`license`),
    KEY `idx_name` (`name`),
    KEY `idx_last_seen` (`last_seen`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Every name a license has used
CREATE TABLE IF NOT EXISTS `apex_admin_names` (
    `license`    VARCHAR(80)  NOT NULL,
    `name`       VARCHAR(100) NOT NULL,
    `first_used` BIGINT       NOT NULL,
    PRIMARY KEY (`license`, `name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Staff notes about a player
CREATE TABLE IF NOT EXISTS `apex_admin_notes` (
    `id`         INT          NOT NULL AUTO_INCREMENT,
    `license`    VARCHAR(80)  NOT NULL,
    `note`       VARCHAR(500) NOT NULL,
    `author`     VARCHAR(100) NOT NULL,
    `created_at` BIGINT       NOT NULL,
    PRIMARY KEY (`id`),
    KEY `idx_license` (`license`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Staff online time (action counts come from apex_admin_logs)
CREATE TABLE IF NOT EXISTS `apex_admin_staff` (
    `license`        VARCHAR(80)  NOT NULL,
    `name`           VARCHAR(100) NOT NULL,
    `online_seconds` BIGINT       NOT NULL DEFAULT 0,
    `last_seen`      BIGINT       NOT NULL,
    PRIMARY KEY (`license`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Saved teleport locations, shared by all staff
CREATE TABLE IF NOT EXISTS `apex_admin_locations` (
    `id`         INT          NOT NULL AUTO_INCREMENT,
    `name`       VARCHAR(60)  NOT NULL,
    `x`          DOUBLE       NOT NULL,
    `y`          DOUBLE       NOT NULL,
    `z`          DOUBLE       NOT NULL,
    `h`          DOUBLE       NOT NULL DEFAULT 0,
    `created_by` VARCHAR(100) NOT NULL,
    `created_at` BIGINT       NOT NULL,
    PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Upgrading from an earlier test install? Run this once:
-- ALTER TABLE `apex_admin_bans` ADD COLUMN `screenshot` VARCHAR(255) NOT NULL DEFAULT '';
