-- The browser passes only the catalog id; playlist entries retain their original
-- paths so changing a release never replaces the queue or changes episode order.
local utils = require "mp.utils"
local opts = mp.get_property_native("options/script-opts") or {}
local id = opts["animelib-catalog"]
if not id or #id ~= 32 or not id:match("^%x+$") then return end
local filename = utils.join_path(os.getenv("TEMP"), "prism-versions-" .. id .. ".json")
local file = io.open(filename, "rb")
if not file then return end
local contents = file:read(1048577) or ""
file:close()
os.remove(filename)
if #contents > 1048576 then return end
local catalog = utils.parse_json(contents)
if type(catalog) ~= "table" then return end

local episodes, labels = {}, {}
local function media_url(value)
    return type(value) == "string" and value:match("^https?://[^%s%c]+$")
end
for _, entry in ipairs(catalog) do
    if type(entry) == "table" and media_url(entry.url) and type(entry.versions) == "table" then
        local versions = {}
        for _, v in ipairs(entry.versions) do
            if type(v) == "table" and media_url(v.url) and type(v.key) == "string"
                and type(v.title) == "string" then
                versions[#versions + 1] = v
            end
        end
        episodes[entry.url] = versions
        labels[entry.url] = {number=entry.number, season=entry.season}
    end
end

local preferred, selected, resume, landing
local autoplay = true
local function apply_autoplay()
    if not selected then return end
    local hold = mp.get_property_native("user-data/prism-hold")
    mp.set_property("file-local-options/keep-open", autoplay and not hold and "yes" or "always")
    mp.set_property_native("user-data/anime-autoplay", autoplay)
end
mp.register_script_message("toggle-autoplay", function()
    autoplay = not autoplay
    apply_autoplay()
end)
mp.add_hook("on_load", 5, function()
    local path = mp.get_property("path")
    local versions = episodes[path] or {}
    landing = nil
    selected = nil
    for _, v in ipairs(versions) do
        if v.url == path then selected = v end
        if v.key == preferred then selected = v; break end
    end
    local list = {}
    if selected then
        apply_autoplay()
        local queue = {}
        for i, item in ipairs(mp.get_property_native("playlist") or {}) do
            local label = labels[item.filename]
            if label then
                queue[#queue+1] = {index=i-1, season=label.season, number=label.number}
            end
        end
        mp.set_property_native("user-data/anime-queue", queue)
        preferred = preferred or selected.key
        mp.set_property("stream-open-filename", selected.url)
        if media_url(selected.sub) then
            mp.set_property_native("file-local-options/sub-files", {selected.sub})
        end
        if resume and resume.path == path then
            mp.set_property("file-local-options/start", tostring(resume.time))
            landing = resume.time
        end
        for _, v in ipairs(versions) do
            list[#list+1] = {key=v.key, title=v.title, kind=v.kind, active=v==selected}
        end
    end
    resume = nil
    mp.set_property("user-data/animelib-qualities", selected and selected.variants or "")
    mp.set_property_native("user-data/animelib-versions", list)
end)

mp.register_event("playback-restart", function()
    if not landing then return end
    local target = math.min(landing, math.max(0, mp.get_property_number("duration", landing + 1) - 0.1))
    landing = nil
    if math.abs(mp.get_property_number("time-pos", 0) - target) > 0.25 then
        mp.commandv("seek", target, "absolute+exact")
    end
end)

mp.register_script_message("animelib-select", function(key)
    local path = mp.get_property("path")
    for _, v in ipairs(episodes[path] or {}) do
        if v.key == key and v ~= selected then
            preferred = key
            resume = {path=path, time=mp.get_property_number("time-pos", 0)}
            mp.commandv("playlist-play-index", "current")
            return
        end
    end
end)
mp.register_event("end-file", function()
    selected = nil
    mp.set_property("user-data/animelib-qualities", "")
    mp.set_property_native("user-data/anime-queue", {})
    mp.set_property_native("user-data/animelib-versions", {})
end)
