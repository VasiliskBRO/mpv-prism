-- Four small BGRA textures scaled by mpv, entirely outside the video rectangle.
local M = {}
local names = {[0]="Выкл","Мягкое свечение","Ambilight","Погружение"}
local extras, timer, original, frame, busy, generation
local live, history = {}, {}
local file = require("mp.utils").join_path(os.getenv("TEMP"),"prism-light-"..mp.get_property("pid")..".bgra")
local function clear()
    for id in pairs(live) do mp.commandv("overlay-remove",id) end
    live,history={},{}
    os.remove(file)
end
local function obstructed()
    return (require("pet").bar or {}).visible or require("menu").is_open()
end
local function render(shot)
    if obstructed() then return clear() end
    local d=mp.get_property_native("osd-dimensions")
    if not d or not d.ml or d.w<=0 or d.h<=0 then return clear() end
    local mode=extras.get().cinema
    local brightness=extras.get().intensity/100
    local w,h=shot.w,shot.h
    local function sample(x,y)
        local p=math.floor(math.max(0,math.min(1,y))*(h-1))*shot.stride
            +4*math.floor(math.max(0,math.min(1,x))*(w-1))+1
        return shot.data:byte(p,p+2)
    end
    local l,r,t,b=d.ml,d.mr,d.mt,d.mb
    local strips={{0,0,d.w,t},{0,d.h-b,d.w,b},{0,t,l,d.h-t-b},{d.w-r,t,r,d.h-t-b}}
    local data, jobs, offset={}, {}, 0
    local function color(x,y,sx,sy)
        local B,G,R=0,0,0
        for i=-1,1 do for j=-1,1 do
            local blue,green,red=sample(x+i*sx,y+j*sy)
            B,G,R=B+blue,G+green,R+red
        end end
        return B/9,G/9,R/9
    end
    local B,G,R=color(.5,.5,.38,.38)
    for i,box in ipairs(strips) do
        -- Reuse the idle screen slots only during playback.
        local id=59+i
        if box[3]>0 and box[4]>0 then
            local horizontal=i<=2
            local nx,ny=horizontal and 48 or 8,horizontal and 8 or 36
            jobs[#jobs+1]={id,box,offset,nx,ny}
            offset=offset+nx*ny*4
            local last=history[i] or {}
            history[i]=last
            for y=0,ny-1 do for x=0,nx-1 do
                local u,v=(x+.5)/nx,(y+.5)/ny
                local depth=({1-v,v,1-u,u})[i]
                local edge=mode==3 and .02+.23*depth or .07
                local px,py=u,v
                if horizontal then py=i==1 and edge or 1-edge
                else px=i==3 and edge or 1-edge end
                local blue,green,red=B,G,R
                if mode~=1 then
                    local blur=mode==2 and .085 or .025
                    blue,green,red=color(px,py,blur,blur)
                end
                local k=brightness*(1-depth*(mode==3 and .42 or .95))
                local idx=y*nx+x
                local old=last[idx]
                local function smooth(c,j)
                    return math.floor(.5+(old and old[j]*.55+c*k*.45 or c*k))
                end
                local a,c,f=smooth(blue,1),smooth(green,2),smooth(red,3)
                last[idx]={a,c,f}
                data[#data+1]=string.char(a,c,f,255)
            end end
        elseif live[id] then mp.commandv("overlay-remove",id); live[id]=nil end
    end
    if #jobs==0 then return end
    local out=io.open(file,"wb")
    if not out then return end
    out:write(table.concat(data)); out:close()
    for _,job in ipairs(jobs) do
        local id,box,off,nx,ny=unpack(job)
        mp.commandv("overlay-add",id,box[1],box[2],file,off,"bgra",nx,ny,nx*4,box[3],box[4])
        live[id]=true
    end
end
local function update(force)
    if busy or not original or mp.get_property_native("window-minimized") then return end
    if obstructed() then
        if next(live) then clear() end
        frame=nil
        return
    end
    if not force and frame and mp.get_property_native("pause") then return end
    local d=mp.get_property_native("osd-dimensions")
    if d and d.ml and math.max(d.ml,d.mr,d.mt,d.mb)<=0 then
        if next(live) then clear() end
        return
    end
    local token=generation
    busy=true
    mp.command_native_async({"screenshot-raw","video"},function(ok,shot)
        busy=false
        if token~=generation or not ok or not shot or not shot.data then return end
        frame=true
        render(shot)
    end)
end
local function stop()
    timer:kill()
    generation=(generation or 0)+1
    frame=nil
    clear()
    local prev=original
    original=nil
    for p,v in pairs(prev or {}) do mp.set_property_number(p,v) end
end
local function apply()
    stop()
    local mode=extras.get().cinema
    if mode==0 or not mp.get_property_native("video-params") then return end
    original={}
    if mode>1 then
        for _,side in ipairs({"left","right","top","bottom"}) do
            local p="video-margin-ratio-"..side
            original[p]=mp.get_property_number(p,0)
            mp.set_property_number(p,math.max(original[p],mode==2 and .045 or .075))
        end
    end
    timer:resume()
    update(true)
end
function M.label() return names[extras.get().cinema] end
function M.menu()
    local rows={}
    for i=0,3 do
        rows[#rows+1]={title=names[i],hint=i==1 and "Только в полях" or nil,active=extras.get().cinema==i,
            action=function() extras.set("cinema",i); apply(); return "keep" end}
    end
    rows[#rows+1]={title="ИНТЕНСИВНОСТЬ",header=true}
    for _,n in ipairs({20,40,60,80,100}) do
        rows[#rows+1]={title=n.." %",active=extras.get().intensity==n,
            action=function() extras.set("intensity",n); history={}; frame=nil; return "keep" end}
    end
    return {title="Кинотеатр",items=rows}
end
function M.init(e)
    extras=e
    timer=mp.add_periodic_timer(.4,update)
    timer:kill()
    mp.register_event("file-loaded",apply)
    mp.register_event("playback-restart",function()
        if not original and extras.get().cinema>0 then apply() else frame=nil end
    end)
    mp.observe_property("osd-dimensions","native",function() frame=nil end)
    mp.register_event("end-file",stop)
    mp.register_event("shutdown",stop)
end
return M
