local M = {}
local cinema = require "cinema"
local extras, ask, show, button, hide
local num, prop = mp.get_property_number, mp.get_property_native
local loaded, cancelled, previous_keep, deadline, count, gain, quitting
local scope, start_mark, used, manual_button, counted
local marks = {}
local card = mp.create_osd_overlay("ass-events")
local visible, split
local cancelled_id, play_next_id
local function episode_id()
    local k=num("user-data/kodik-position")
    if k then return "kodik:"..k end
    return mp.get_property("path","")..":"..num("playlist-pos",-1)
end
local function close_card()
    if not visible then return end
    visible = false
    card:remove()
    mp.disable_key_bindings("prism_next")
end

function M.blocked() return cancelled or count == 1 or quitting end
local function hold()
    mp.set_property_native("user-data/prism-hold", not not M.blocked())
    if not loaded then return end
    if M.blocked() then
        previous_keep = previous_keep or mp.get_property("keep-open")
        mp.set_property("file-local-options/keep-open","always")
        close_card()
    elseif previous_keep then
        if #(prop("user-data/anime-queue") or {})>0 and not num("user-data/kodik-position") then
            previous_keep=prop("user-data/anime-autoplay") and "yes" or "always"
        end
        mp.set_property("file-local-options/keep-open",previous_keep)
        previous_keep = nil
    end
end
local function restore()
    if gain then mp.set_property_number("volume-gain",gain); gain=nil end
end
local function finish()
    if quitting then return end
    quitting=true
    hold()
    mp.commandv("quit")
end
local function arm(minutes, episodes)
    restore()
    deadline = minutes and mp.get_time()+minutes*60
    count = episodes
    counted = num("user-data/kodik-position") or num("playlist-pos")
    hold()
    show(minutes and ("Закрою mpv через "..minutes.." мин") or
        episodes and ("До закрытия mpv · серий: "..episodes) or "Таймер выключен", 3,nil,"timer")
end
local function remaining()
    return num("duration",0)-num("time-pos",0)
end
local function timer_tick()
    if quitting then return end
    local left
    if deadline then
        left=deadline-mp.get_time()
        if left<=0 then return finish() end
    elseif count==1 and loaded and num("duration",0)>0 then
        left=remaining()/math.max(.01,num("speed",1))
    end
    if not left or left>5 then return restore() end
    gain=gain or num("volume-gain",0)
    mp.set_property_number("volume-gain",math.max(-96,gain-60*(1-math.max(0,left)/5)^2))
end

local function next_item()
    local k=num("user-data/kodik-position")
    local i=(k or num("playlist-pos",-1))+1
    local q=prop("user-data/anime-queue") or {}
    if #q>0 then
        if prop("user-data/anime-autoplay")==false then return end
        for _,ep in ipairs(q) do
            if ep.index==i and ep.hint~="Недоступно" then return tonumber(ep.number) or i+1,k end
        end
    elseif i<num("playlist-count",0) and mp.get_property("keep-open")~="always" then
        return i+1
    end
end
local function advance()
    local n,k=next_item()
    if not n or M.blocked() then return end
    close_card()
    play_next_id=episode_id()
    if k then mp.commandv("script-message-to","kodik","episode",k+1)
    else mp.commandv("playlist-next") end
end
local function cancel()
    cancelled=true
    cancelled_id=episode_id()
    hold()
    show("Автопереход отменён для этой серии",2,nil,"info")
end
mp.set_key_bindings({{"mbtn_left",function()
    if not visible then return end
    if mp.get_mouse_pos()>=split then cancel() else advance() end
end},{"mbtn_left_dbl","ignore"}},"prism_next","force")

local function draw(n,left)
    local w,h=mp.get_osd_size()
    if w<200 or h<140 then return close_card() end
    local sc=math.min(w/375,h/232,math.max(.76,h/720))
    local x,y=w-344*sc,h-216*sc
    if extras.get().cinema>0 then
        local d=prop("osd-dimensions") or {}
        x=math.max(8, x-math.max(0,d.mr or 0))
        y=math.max(8, math.min(y,h-(d.mb or 0)-136*sc))
    end
    local accent=(require("menu").accent() or "#8C7CFF"):sub(2)
    accent=accent:sub(5,6)..accent:sub(3,4)..accent:sub(1,2)
    local a=require("mp.assdraw").ass_new()
    local function pos(dx,dy,align,c)
        a:new_event(); a:an(align); a:pos(x+dx*sc,y+dy*sc)
        a:append("{\\bord0\\shad0\\1c&H"..c.."&}")
    end
    local function rect(dx,dy,width,height,r,c)
        pos(dx,dy,7,c); a:draw_start()
        a:round_rect_cw(0,0,width*sc,height*sc,r*sc); a:draw_stop()
    end
    local function text(dx,dy,size,t,c,align)
        pos(dx,dy,align or 4,c or "FFFFFF")
        a:append(("{\\fnSegoe UI Semibold\\fs%.2f}"):format(size*sc)..t)
    end
    rect(0,0,320,120,16,"211C19")
    text(18,25,20,"Следующая серия · "..n)
    text(302,25,18,math.ceil(left).." с","E1DAD7",6)
    rect(18,49,284,4,2,"524D49")
    rect(18,49,math.max(4,284*left/15),4,2,accent)
    split=x+206*sc
    local mx,my=mp.get_mouse_pos()
    local over=my>=y+66*sc and my<=y+108*sc
    rect(12,66,190,42,10,over and mx>=x+12*sc and mx<split and "FFFFFF" or "F5EEEB")
    text(107,87,17,"Смотреть сейчас","211C19",5)
    text(256,87,17,"Отмена",over and mx>=split and accent or "FFFFFF",5)
    card.res_x,card.res_y,card.z,card.data=w,h,1050,a.text
    card:update()
    mp.set_mouse_area(x+12*sc,y+66*sc,x+308*sc,y+108*sc,"prism_next")
    mp.enable_key_bindings("prism_next")
    visible=true
end

local function tick()
    timer_tick()
    if not loaded then return end
    local t=num("time-pos")
    local m=marks[scope]
    if t and m and not used and t>=m[1] and t<m[2] and extras.get().skip~="off" then
        used=true
        local function jump()
            manual_button=false
            mp.commandv("seek",m[2],"absolute+exact")
        end
        if extras.get().skip=="auto" and t-m[1]<1.5 then jump()
        else
            manual_button=true
            button({label="Пропустить опенинг",side="right",seconds=math.min(10,m[2]-t),fn=jump})
        end
    elseif manual_button and (not m or not t or t<m[1] or t>=m[2]) then
        hide(); manual_button=false
    end
    if not extras.get().next_card or M.blocked() then return close_card() end
    local left=remaining()
    if not t or left<=0 or left>15 or require("menu").is_open() then return close_card() end
    local n=next_item()
    if not n then return close_card() end
    draw(n,left)
end

local function opening()
    local rows={}
    for _,v in ipairs({{"ask","Показать кнопку"},{"auto","Пропускать автоматически"},{"off","Выключить"}}) do
        rows[#rows+1]={title=v[2],active=extras.get().skip==v[1],action=function()
            extras.set("skip",v[1]); return "keep"
        end}
    end
    rows[#rows].separator=true
    local m=marks[scope]
    rows[#rows+1]={title="Отметить начало здесь",hint=start_mark and math.floor(start_mark).." с",action=function()
        start_mark=num("time-pos")
        if start_mark then show("Теперь отметь конец опенинга",3,nil,"timer") end
    end}
    rows[#rows+1]={title="Отметить конец здесь",action=function()
        local t=num("time-pos")
        if not start_mark or not t or t<=start_mark then return show("Сначала отметь начало опенинга",3,nil,"info") end
        marks[scope]={start_mark,t}
        start_mark=nil; used=true
        show("Интервал сохранён до закрытия mpv",3,nil,"check")
    end}
    if m or start_mark then rows[#rows+1]={title="Сбросить метки",hint=m and ("%d–%d с"):format(m[1],m[2]),action=function()
        marks[scope]=nil; start_mark=nil; return "keep"
    end} end
    return {title="Пропуск по главам и меткам",items=rows}
end
local function sleep_menu()
    local rows={{title="Выключить таймер",action=function() arm() end}}
    for _,n in ipairs({15,30,45,60,90}) do
        rows[#rows+1]={title="Через "..n.." мин",action=function() arm(n) end}
    end
    rows[#rows+1]={title="Свой интервал…",separator=true,action=function()
        mp.add_timeout(.05,function()
            ask("Минут до закрытия mpv:","",function(s)
                local n=tonumber((s:gsub(",",".")))
                if n and n>0 and n<=1440 then arm(n) else show("Введи от 0 до 1440 минут",3,nil,"info") end
            end)
        end)
    end}
    for n=1,3 do
        rows[#rows+1]={title=n==1 and "После этой серии" or "После "..n.." серий",active=count==n,action=function() arm(nil,n) end}
    end
    return {title="Закрыть mpv",items=rows}
end
function M.items(rows)
    local s=extras.get()
    rows[#rows+1]={title="ПРОСМОТР",header=true}
    rows[#rows+1]={title="Опенинг и главы",icon="fast_forward",submenu=opening,
        hint=({ask="Кнопка",auto="Авто",off="Выкл"})[s.skip]}
    rows[#rows+1]={title="Карточка следующей серии",icon="skip_next",hint=s.next_card and "15 с" or "Выкл",
        action=function() extras.set("next_card",not s.next_card); return "keep" end}
    rows[#rows+1]={title="Таймер сна",icon="timer",submenu=sleep_menu,
        hint=deadline and math.ceil((deadline-mp.get_time())/60).." мин" or count and "Серий: "..count or "Выкл"}
    rows[#rows+1]={title="Кинотеатр",icon="movie",submenu=cinema.menu,hint=cinema.label(),separator=true}
end
function M.init(e,a,s,b,h)
    extras,ask,show,button,hide=e,a,s,b,h
    cinema.init(e)
    mp.register_event("file-loaded",function()
        loaded=true
        local current=episode_id()
        if cancelled_id~=current then cancelled_id=nil end
        cancelled=cancelled_id~=nil
        if play_next_id and play_next_id~=current then mp.set_property_bool("pause",false) end
        play_next_id=nil
        local id=num("user-data/kodik-position") or num("playlist-pos")
        if count and counted and counted~=id and count>1 then count=count-1 end
        counted=id
        local path=mp.get_property("path","")
        local queue=prop("user-data/anime-queue") or {}
        scope=path:find("://",1,true) and path or require("mp.utils").split_path(path)
        for _,ep in ipairs(queue) do
            if ep.index==id then scope="anime:"..tostring(ep.season or 1); break end
        end
        hold()
    end)
    mp.observe_property("eof-reached","bool",function(_,v)
        if loaded and v and count==1 then finish() end
    end)
    mp.register_event("end-file",function(ev)
        if loaded and count and ev.reason=="eof" then
            if count==1 then finish() else count=count-1; counted=nil end
        end
        loaded,cancelled,previous_keep,start_mark,used,manual_button=false,nil,nil,nil,nil,nil
        restore(); close_card(); hide(); hold()
    end)
    mp.add_periodic_timer(.2,tick)
end
return M
