local strings = Locales[Config.Locale] or Locales.en

-- L('key', ...) → translated string with %s placeholders filled in (falls back to English)
function L(key, ...)
    local s = strings[key] or Locales.en[key] or key
    if select('#', ...) > 0 then
        local ok, out = pcall(string.format, s, ...)
        if ok then return out end
    end
    return s
end

-- Strings for the NUI panel: English first, then the chosen language on top,
-- so a translation that misses a key still shows English instead of the raw key.
local merged
function UiStrings()
    if merged then return merged end
    local base, cur = Locales.en.ui, strings.ui
    if not cur or cur == base then
        merged = base
        return merged
    end
    merged = {}
    for k, v in pairs(base) do merged[k] = v end
    for k, v in pairs(cur) do merged[k] = v end
    return merged
end
