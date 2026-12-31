-- One mpv playlist entry remains the anchor; alternate URLs are resolved only
-- for the selected episode and its three successors. No network listener in mpv.
local utils = require "mp.utils"
local opts = mp.get_property_native("options/script-opts") or {}
local id = opts["kodik-series"]
if not id or #id ~= 32 or not id:match("^%x+$") then return end
local temp = os.getenv("TEMP")
local base = utils.join_path(temp, "prism-kodik-" .. id)
local function read(path)
    local f = io.open(path, "rb")
    if not f then return end
    local text = f:read(1048577) or ""
    f:close()
    if #text <= 1048576 then return utils.parse_json(text) end
end
local path = utils.join_path(temp, "prism-versions-" .. id .. ".json")
local data = (read(path) or {})[1]
os.remove(path)
if type(data) ~= "table" or type(data.series) ~= "table" then return end
local series = data.series
local pos = (tonumber(data.at) or 0) + 1
if type(series[pos])~="table" or type(data.versions)~="table"
    or type(data.versions[1])~="table" or type(data.versions[1].key)~="string" then return end
local key = data.versions[1].key
local active, auto, busy, pending, serial, resume, landing, ended = false, true, nil, nil, 0
local continue_playing = false
local function valid(url)
    return type(url)=="string" and url:match("^https?://[^%s%c]+/%d+%.mp4:hls:manifest%.m3u8")
end
local function merge(ep, rows)
    ep.list = ep.list or {}
    ep.map = ep.map or {}
    if type(rows)~="table" then return end
    for _, v in ipairs(rows) do
        if type(v)=="table" and type(v.key)=="string" and type(v.title)=="string" then
            local old = ep.map[v.key]
            if not old then
                old = {key=v.key, title=v.title, kind=v.kind}
                ep.list[#ep.list+1] = old
                ep.map[v.key] = old
            end
            if valid(v.url) then old.url, old.variants = v.url, v.variants end
        end
    end
end
for i, ep in ipairs(series) do
    if type(ep)~="table" then return end
    ep.list,ep.map={},{}
    merge(ep, i == pos and data.versions or ep.versions)
end
local function ready(i, wanted)
    local v = series[i] and series[i].map[wanted]
    return v and v.url
end
local function publish()
    if not active then return end
    local queue, versions = {}, {}
    for i, ep in ipairs(series) do
        local hint = "Нужна вкладка"
        if ready(i,key) then hint = "Готово"
        elseif busy and busy.index == i then hint = "Загрузка…"
        elseif #ep.list>0 and not ep.map[key] then hint = "Другой перевод"
        elseif ep.empty then hint = "Недоступно" end
        queue[i] = {number=ep.number,season=ep.season,index=i-1,hint=hint}
    end
    for i,v in ipairs(series[pos].list) do
        versions[i]={title=v.title,key=v.key,kind=v.kind,active=v.key==key,needs_tab=not v.url}
    end
    mp.set_property_native("user-data/kodik-position",pos-1)
    mp.set_property_native("user-data/anime-queue",queue)
    mp.set_property_native("user-data/animelib-versions",versions)
    mp.set_property_native("user-data/anime-autoplay",auto)
end
local function online()
    local stamp = read(base .. ".alive")
    return type(stamp)=="number" and os.time()-stamp < 16
end
local function ask(i,wanted)
    serial = serial + 1
    local file = io.open(base .. ".writing","wb")
    if not file then return false end
    file:write(utils.format_json({id=serial,index=i-1,key=wanted}))
    file:close()
    os.remove(base .. ".ask")
    if not os.rename(base .. ".writing",base .. ".ask") then return false end
    busy = {index=i,key=wanted,id=serial,start=mp.get_time()}
    publish()
    return true
end
local function choose(i,wanted)
    if not active or not series[i] then return end
    pending = nil
    if i == pos and wanted == key then return end
    if ready(i,wanted) then
        continue_playing = i ~= pos and mp.get_property_native("eof-reached")
        resume = i == pos and mp.get_property_number("time-pos",0) or 0
        pos, key = i, wanted
        mp.commandv("playlist-play-index","current")
        return
    end
    local ep = series[i]
    if #ep.list>0 and not ep.map[wanted] then
        local choices = {}
        for n,v in ipairs(ep.list) do
            choices[n]={title=v.title,key=v.key,kind=v.kind,needs_tab=not v.url}
        end
        mp.set_property_native("user-data/kodik-choice",{index=i-1,number=ep.number,list=choices})
        mp.commandv("script-binding","hybrid/kodik-choice")
        return
    end
    if not online() and not busy then
        mp.osd_message("Эта версия не подготовлена. Открой серию кнопкой mpv на сайте.",5)
        return
    end
    pending = {index=i,key=wanted}
    mp.osd_message("Загружаю серию " .. tostring(ep.number) .. "…",3)
end

local function pump()
    if not active then return end
    if busy then
        local result = read(base .. ".reply")
        if result then os.remove(base .. ".reply") end
        local success = type(result)=="table" and result.id==busy.id
        if not success and mp.get_time()-busy.start < 32 then return end
        os.remove(base .. ".ask")
        local i, wanted = busy.index, busy.key
        busy = nil
        local ep = series[i]
        if success then merge(ep,result.rows) end
        ep.empty = success and #ep.list==0
        ep.tried = wanted
        publish()
        if pending and pending.index==i and pending.key==wanted then
            pending = nil
            if ready(i,wanted) or (#ep.list>0 and not ep.map[wanted]) then
                choose(i,wanted)
            else
                mp.osd_message("Серия не загрузилась. Проверь вкладку Kodik или выбери другую серию.",5)
            end
            return
        end
    end
    if pending then
        if not online() or not ask(pending.index,pending.key) then
            pending=nil
            mp.osd_message("Нет связи с вкладкой Kodik. Доступны серии с отметкой «Готово».",5)
        end
        return
    end
    if not online() then return end
    for i=pos+1,math.min(pos+3,#series) do
        local ep = series[i]
        if not ready(i,key) and ep.tried~=key and (#ep.list==0 or ep.map[key]) then
            ask(i,key)
            return
        end
    end
end
local timer = mp.add_periodic_timer(0.65,pump)
timer:kill()
mp.add_hook("on_load",5,function()
    active = mp.get_property("path")==data.url
    if not active then return end
    local ep = series[pos]
    local v = ep.map[key]
    if not v or not v.url then return end
    ended = false
    mp.set_property("stream-open-filename",v.url)
    mp.set_property("file-local-options/keep-open","always")
    mp.set_property("file-local-options/force-media-title", "Kodik · Серия " .. tostring(ep.number) .. " · " .. v.title)
    mp.set_property("user-data/animelib-qualities",v.variants or "")
    if resume then
        mp.set_property("file-local-options/start",tostring(resume))
        landing, resume = resume > 0 and resume or nil, nil
    end
    publish()
    timer:resume()
end)
mp.register_event("playback-restart",function()
    if not active then return end
    if continue_playing then
        continue_playing = false
        mp.set_property_bool("pause",false)
    end
    if not landing then return end
    local t = math.min(landing,math.max(0,mp.get_property_number("duration",landing+1)-0.25))
    landing = nil
    if math.abs(mp.get_property_number("time-pos",0)-t)>0.25 then mp.commandv("seek",t,"absolute+exact") end
end)
mp.observe_property("eof-reached","bool",function(_,eof)
    if not active then return end
    if not eof then ended=false; return end
    if ended or not auto or not series[pos+1] or mp.get_property_native("user-data/prism-hold") then return end
    ended=true
    choose(pos+1,key)
end)
mp.register_script_message("episode",function(index,wanted)
    if tonumber(index) then choose(tonumber(index)+1,wanted or key) end
end)
mp.register_script_message("toggle-autoplay",function() auto=not auto; publish() end)
mp.register_event("end-file",function()
    if not active then return end
    active=false
    pending=nil
    timer:kill()
    mp.set_property_native("user-data/kodik-position",nil)
    mp.set_property_native("user-data/anime-queue",{})
    mp.set_property_native("user-data/animelib-versions",{})
    mp.set_property("user-data/animelib-qualities","")
end)
