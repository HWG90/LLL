-- Offline regressions for preset metadata preservation and language refresh.
-- No Transmog adapter, game, native calls, or filesystem writes are involved.
-- usage: luajit review_regressions.lua <diverkit.lua>
local path=assert(arg[1],'diverkit.lua')
local f=assert(io.open(path,'rb'));local source=f:read('*a');f:close()
local stop=assert(source:find('local function port_stop()',1,true),'lifecycle anchor missing')
local E=assert(loadstring(source:sub(1,stop-1)..'return {Model=Model,JSON=JSON,Cosmetics=Cosmetics,Panel=Panel,Performance=Performance,PadHotkeys=PadHotkeys,'
    ..'Pointer=Pointer,LastPlayed=LastPlayed,Icons=Icons,IconJob=IconJob,FramePlan=FramePlan,DefenseIcon=DefenseIcon,'
    ..'log_value=log_value,flush_logs=flush_logs}','@diverkit-export'))()
local M,J=E.Model,E.JSON
local checks,failures={},{}
local function test(name,fn)
    local ok,why=pcall(fn)
    if ok then checks[#checks+1]=name
    else failures[#failures+1]=name;io.stderr:write('FAIL ',name,': ',tostring(why),'\n') end
end
local function snapshot(version)
    local s={schema_version=version or 4,source_version='luajit_26251122',stratagems=J.array()}
    for i,k in ipairs(M.fields)do s[k]=string.format('0x%08X',i)end
    for i=1,4 do s.stratagems[i]={slot=i,enum=i,key='Orbital'..i}end
    if s.schema_version==4 then
        s.title='0x00000000';s.player_card='0x00000000';s.booster='0x00000000'
        s.vehicle_skins=J.array();for i=1,12 do s.vehicle_skins[i]='0x00000000'end
    end
    s.transmog={version=1,label='Saved custom armor',appearance_id='armor:'..s.armor:sub(3):lower(),
        stats_id='native-stats:00000004',passive_variant_id='passive:'..string.rep('ab',16)}
    return s
end
local function store(snapshot)
    local db=M.empty();db.next_id=2
    db.presets[1]={id=1,slot=1,name='Saved recipe',icon_title_id=J.null,loadout=snapshot}
    local files={['presets.json']=J.encode(db)}
    local fs={read=function(name)return files[name],files[name]and nil or'missing'end,
        write_atomic=function(name,text)files[name]=text;return true end}
    return M.new(fs),files
end

test('vehicle paint edits preserve saved Transmog recipes with the adapter absent',function()
    local saved=snapshot();local expected=J.encode(saved.transmog);local st,files=store(saved)
    local paints=J.array();for i=1,12 do paints[i]='0x00000020'end
    assert(st:set_vehicle_skins(1,paints,snapshot()))
    local persisted=J.decode(files['presets.json']).presets[1].loadout
    assert(persisted.transmog and J.encode(persisted.transmog)==expected,'saved recipe was removed or changed')
    assert(J.encode(persisted.vehicle_skins)==J.encode(paints),'paint edit was not saved')
    local reloaded=M.new({read=function(name)return files[name],files[name]and nil or'missing'end})
    assert(J.encode(reloaded.db.presets[1].loadout.transmog)==expected,'recipe changed after reload')
end)
test('legacy paint upgrades preserve the saved recipe and disable newly inherited cosmetics',function()
    local saved=snapshot(3);local expected=J.encode(saved.transmog);local st,files=store(saved)
    local current=snapshot();assert(st:set_vehicle_skins(1,current.vehicle_skins,current))
    local preset=J.decode(files['presets.json']).presets[1]
    assert(preset.loadout.schema_version==4 and preset.loadout.transmog and J.encode(preset.loadout.transmog)==expected)
    assert(preset.apply_fields.vehicle_skins and not preset.apply_fields.title and not preset.apply_fields.player_card and not preset.apply_fields.booster)
end)
test('legacy cosmetic upgrades retain unrelated saved Transmog recipes',function()
    local saved=snapshot(3);local expected=J.encode(saved.transmog);local st,files=store(saved)
    assert(st:set_cosmetic(1,'title','0x00000021',snapshot()))
    local persisted=J.decode(files['presets.json']).presets[1].loadout
    assert(persisted.title=='0x00000021' and persisted.transmog and J.encode(persisted.transmog)==expected)
end)
test('snapshot copies own their Transmog metadata',function()
    local saved=snapshot();local copy=M.copy_snapshot(saved)
    assert(copy.transmog and J.encode(copy.transmog)==J.encode(saved.transmog))
    copy.transmog.label='Edited copy';assert(saved.transmog.label=='Saved custom armor')
end)
test('snapshot copies retain both absent metadata and an explicit cleared recipe',function()
    local saved=snapshot();saved.transmog=nil;assert(M.copy_snapshot(saved).transmog==nil)
    saved.transmog=false;assert(M.copy_snapshot(saved).transmog==false)
end)

-- Execute the actual language-refresh branch rather than a duplicate of it.
local first=assert(source:find('        if observe_language(now,function() return Cosmetics.localizer(context) end) then',1,true))
local last=assert(source:find('        local cover=Screen.redaction_box',first,true))
local refresh=assert(loadstring('return function(state,Cosmetics,context,engine,icons,observe_language)\n'
    ..'local now,cached_handles,next_handles,render_revision=10,{},100,0\n'
    ..source:sub(first,last-1)..'return cached_handles,next_handles,render_revision end','@language-refresh'))()
local function changed()return true end
test('language changes refresh the open skin picker through the existing reader',function()
    assert(type(E.Cosmetics.read_skins)=='function','skin reader does not exist')
    local fresh={{label='Translated vehicle'}};local state={editor='skins',skin_catalog={{label='Old vehicle'}}}
    local context={};local calls=0
    local api={read_skins=function(c)assert(c==context);calls=calls+1;return fresh end}
    local handles,next_handles,revision=refresh(state,api,context,{}, {},changed)
    assert(calls==1 and state.skin_catalog==fresh,'open skin catalog did not refresh')
    assert(handles==nil and next_handles==0 and revision==1)
end)
test('a failed skin refresh keeps the existing usable catalog',function()
    local old={{label='Old vehicle'}};local state={editor='skins',skin_catalog=old};local calls=0
    refresh(state,{read_skins=function()calls=calls+1;error('catalog unavailable')end},{},{},{},changed)
    assert(calls==1 and state.skin_catalog==old)
end)
test('an unchanged language does not reread the skin catalog',function()
    local old={};local state={editor='skins',skin_catalog=old};local calls=0
    local _,next_handles,revision=refresh(state,{read_skins=function()calls=calls+1 end},{},{},{},function()return false end)
    assert(calls==0 and state.skin_catalog==old and next_handles==100 and revision==0)
end)
test('ordinary cosmetic language refresh still forwards the selected category',function()
    local fresh={};local state={editor='cosmetic',cosmetic_kind='title'}
    refresh(state,{read=function(_,_,kind)assert(kind=='title');return fresh end},{},{},{},changed)
    assert(state.cosmetic_choices==fresh)
end)

-- r14 deployment-tick costs (harness run 20261208-233550: 16 ms max, 7 ticks over 8 ms).
local function panel_view(db,icons,current,revision)
    return {presets=db.presets,icons=icons,current=current,selected=1,slot_count=10,render_revision=revision,
        anchor={x=109.9,y=732,w=840,h=84},panel_layout={scale=100,x=0,y=0,free=false,locked=false},
        random_fields={primary=true},hover='select:3',notice='Double-click to apply',editor=J.null,menu=false}
end
local function title_icons(n)
    local icons=J.array()
    for i=1,n do icons[i]={id='stratagem:S'..i,kind='stratagem',label='Stratagem '..i,colors=J.array({J.array({0.1,0.2,0.3,1})})} end
    return icons
end
test('view signature: an unchanged frame reuses the last signature without encoding',function()
    local st=store(snapshot());local icons=title_icons(200);local current=snapshot();local cache={}
    local first=E.Panel.view_signature(panel_view(st.db,icons,current,'1:0'),cache)
    collectgarbage('collect');local before=collectgarbage('count')
    for _=1,200 do assert(E.Panel.view_signature(panel_view(st.db,icons,current,'1:0'),cache)==first) end
    -- 200 views are built here (about 1.5 KiB each); r13 also encoded ~11 KiB per frame.
    local grown=collectgarbage('count')-before
    assert(grown<600,string.format('%.0f KiB for 200 unchanged frames',grown))
end)
test('view signature: prepare spreads the bulk encoding and gives the same signature',function()
    local st=store(snapshot());local icons=title_icons(200);local current=snapshot()
    local plain=E.Panel.view_signature(panel_view(st.db,icons,current,'1:0'),{})
    -- A clock that moves 1 ms per read: every slice stops after a child or two.
    local t=0;local function clock() t=t+0.001;return t end
    local cache={};local view=panel_view(st.db,icons,current,'1:0');local frames=0
    repeat frames=frames+1;assert(frames<2000,'prepare never finished') until E.Panel.prepare_signature(view,cache,clock,0.0015)
    assert(frames>10,'prepare did not spread: '..frames..' frames')
    for _,key in ipairs({'presets','icons','current'}) do
        assert(cache[key] and cache[key].encoded==J.encode(view[key]),key..' encoded differently')
    end
    -- The first signature after it encodes nothing: JSON.encode of a bulk field would fail here.
    local encode=J.encode;local bulk={[view.presets]=true,[view.icons]=true,[view.current]=true}
    J.encode=function(v) assert(not bulk[v],'bulk field encoded again');return encode(v) end
    local ok,signature=pcall(E.Panel.view_signature,view,cache);J.encode=encode
    assert(ok,signature);assert(signature==plain)
end)
test('view signature: in-place edits of small view tables still change it',function()
    local st=store(snapshot());local icons=title_icons(3);local cache={}
    local view=panel_view(st.db,icons,snapshot(),'1:0');local first=E.Panel.view_signature(view,cache)
    view.panel_layout.x=0.25;local moved=E.Panel.view_signature(view,cache)
    assert(moved~=first)
    view.anchor.y=700;assert(E.Panel.view_signature(view,cache)~=moved)
    view.hover=nil;assert(E.Panel.view_signature(view,cache)~=moved)
end)
test('view signature: replaced icons/current are compared by content, presets again per revision',function()
    local st=store(snapshot());local cache={}
    local first=E.Panel.view_signature(panel_view(st.db,title_icons(5),snapshot(),'1:0'),cache)
    -- A periodic re-read that returns the same content keeps the signature (no GUI rebuild).
    assert(E.Panel.view_signature(panel_view(st.db,title_icons(5),snapshot(),'1:0'),cache)==first)
    assert(E.Panel.view_signature(panel_view(st.db,title_icons(6),snapshot(),'1:0'),cache)~=first)
    local icons=title_icons(6);local base=E.Panel.view_signature(panel_view(st.db,icons,snapshot(),'1:0'),cache)
    st.db.presets[1].name='Renamed in place'
    assert(E.Panel.view_signature(panel_view(st.db,icons,snapshot(),'1:0'),cache)==base,'presets re-encoded without a revision change')
    assert(E.Panel.view_signature(panel_view(st.db,icons,snapshot(),'2:0'),cache)~=base,'in-place preset edit missed after the revision changed')
end)
test('XInput: empty slots scanned at most once a second, a connected pad every frame (no engine pads)',function()
    local calls,connected=0,false
    local fake={cdef=function()end,new=function()return{[0]={packet=0,buttons=0,lt=0,rt=0,lx=0,ly=0,rx=0,ry=0}}end,cast=function(_,v)return v end,
        load=function()return{XInputGetState=function(index)calls=calls+1;return (connected and index==2) and 0 or 1167 end}end}
    local read=E.PadHotkeys.reader(fake)
    for frame=0,99 do assert(read(10000+frame*7)==nil) end
    assert(calls==4,calls)
    assert(read(11000)==nil and calls==8,calls)
    connected=true;assert(read(11500)==nil and calls==8)
    local pad=read(12001);assert(pad and pad.source=='XInput2' and calls==11,calls)
    for frame=1,10 do assert(read(12001+frame)) end
    assert(calls==21,calls)
    connected=false;assert(read(12100)==nil and calls==22);assert(read(12101)==nil and calls==26,calls)
    assert(read(12102)==nil and calls==26,calls)
end)
test('XInput: no call at all while the engine reports no pad; scanned once the engine reports one',function()
    local calls,connected,engine_pad=0,false,false
    local fake={cdef=function()end,new=function()return{[0]={packet=0,buttons=0,lt=0,rt=0,lx=0,ly=0,rx=0,ry=0}}end,cast=function(_,v)return v end,
        load=function()return{XInputGetState=function(index)calls=calls+1;return (connected and index==1) and 0 or 1167 end}end}
    local pad_connected=function() return engine_pad end
    local engine={Pad1={connected=pad_connected},Pad2={connected=pad_connected},Pad3={connected=pad_connected},Pad4={connected=function() return false end}}
    local read=E.PadHotkeys.reader(fake,engine)
    for frame=0,999 do assert(read(10000+frame*7)==nil) end
    assert(calls==0,calls)
    engine_pad=true;connected=true
    local pad;for frame=0,200 do pad=read(20000+frame*7);if pad then break end end
    assert(pad and pad.source=='XInput1' and calls==2,calls)
    local before=calls;for frame=1,10 do assert(read(22000+frame)) end;assert(calls-before==10)
    local broken={Pad1={connected=function() error('x') end}}
    calls=0;read=E.PadHotkeys.reader(fake,broken);connected=false;assert(read(1)==nil and calls==4,'an engine error falls back to the scan')
end)
test('pointer: per frame only the foreground window and cursor are read; geometry every 250 ms',function()
    local count={}
    local function bump(name) count[name]=(count[name] or 0)+1 end
    local user={GetForegroundWindow=function()bump('fg');return 'hwnd' end,
        GetWindowThreadProcessId=function(_,pid)bump('pid');pid[0]=101;return 1 end,
        GetCursorPos=function(p)bump('cursor');p[0].x=1100;p[0].y=600;return 1 end,
        ScreenToClient=function(_,p)bump('s2c');p[0].x=p[0].x-100;p[0].y=p[0].y-50;return 1 end,
        GetClientRect=function(_,r)bump('rect');r[0].left=0;r[0].top=0;r[0].right=1920;r[0].bottom=1080;return 1 end}
    local fake={cdef=function()end,load=function()return user end,cast=function(_,v)return v end,new=function()return{[0]={}}end}
    local engine={Mouse={button_id=function()return 0 end,button=function()return 0 end},Gui={resolution=function()return 1920,1080 end}}
    local pointer=E.Pointer.new(fake,{GetCurrentProcessId=function()return 101 end},engine)
    local s
    for frame=0,99 do s=assert(pointer:sample(5000+frame)) end
    -- screen (1100,600) is client (1000,550): y flips to 1080-550
    assert(s.x==1000 and s.y==530 and s.down==false,s.x..','..s.y)
    assert(count.fg==100 and count.cursor==100 and count.s2c==1 and count.rect==1 and count.pid==1,
        string.format('fg %d cursor %d s2c %d rect %d pid %d',count.fg,count.cursor,count.s2c,count.rect,count.pid))
    pointer:sample(5250);assert(count.s2c==2 and count.rect==2 and count.pid==2)
end)
test('last played: an unloaded mode window waits instead of reporting changed evidence, then is checked once',function()
    local window=string.rep('\72',94);local readable=false;local reads=0
    local root=0x5000;local mem={}
    local context={game=0x1000,compat={proofs={{name='last_played_mission_mode',rva=0x10,bytes=window}},addresses={[0x3326340]=0x20}}}
    context.api={read=function(at,n)reads=reads+1
            if at==0x1010 then return readable and window or nil end
            if at==0x1020 then return '\0\80\0\0\0\0\0\0' end
            if at==0x5000+0xae30c then return '\4\0\0\0' end
        end,
        pointer=function(b)return b=='\0\80\0\0\0\0\0\0' and root or nil end,
        u32=function(b,o)local a,b2,c,d=b:byte(o+1,o+4);return a+b2*256+c*65536+d*16777216 end}
    local ok,why=pcall(E.LastPlayed.mode,context)
    assert(not ok and why==E.LastPlayed.mode_not_loaded,tostring(why))
    readable=true
    local before=reads;assert(E.LastPlayed.mode(context)==4)
    assert(reads-before==5,'first check: window + mode sample (2 reads, 2 re-reads): '..(reads-before))
    local after=reads;assert(E.LastPlayed.mode(context)==4)
    assert(reads-after==4,'proof window read again: '..(reads-after))
    local ok2,why2=pcall(E.LastPlayed.mode,{game=0x1000,api=context.api,
        compat={proofs={{name='last_played_mission_mode',rva=0x10,bytes=string.rep('\73',94)}},addresses=context.compat.addresses}})
    assert(not ok2 and tostring(why2):find('Deployment mode evidence changed',1,true),tostring(why2))
end)
test('perf log: sections and reads are reported per phase next to perf.tick',function()
    local lines={};local perf=E.Performance.new(function(k,v)lines[#lines+1]=k..'='..tostring(v) end)
    perf:section('capture',0.002);perf:section('draw',0.0005);perf:sample('deployment',0.004,1000,12)
    perf:section('draw',0.0015);perf:sample('deployment',0.009,2000,3)
    -- The slow tick names what shared it, at once.
    assert(lines[1]=='perf.slow_tick={"draw":1.5,"ms":9,"phase":"deployment","reads":3}',lines[1])
    table.remove(lines,1)
    perf:flush(3000)
    assert(lines[1]=='perf.tick={"max_ms":9,"mean_ms":6.5,"over_8ms":1,"phase":"deployment","samples":2}',lines[1])
    local s=J.decode(assert(lines[2]:match('^perf%.sections=(.*)$'),lines[2]))
    assert(s.phase=='deployment' and s.ticks==2 and s.reads_max==12 and s.reads_mean==7.5)
    assert(s.capture.n==1 and s.capture.mean_ms==2 and s.draw.n==2 and s.draw.mean_ms==1 and s.draw.max_ms==1.5)
    assert(not lines[2]:find('over_8ms',1,true),'sections must not match the harness over_8ms rule')
    assert(lines[3]:match('^perf%.shared_lua_heap_kib=%d+$'))
    local timer,kind=E.Performance.timer(require('ffi'),{})
    assert(kind=='os_clock' and timer==os.clock,'no counter: falls back to os.clock')
end)

-- r15: run 20261209-035825 had one deployment tick of 11.28 ms: the one-off title icon read
-- (1748 reads, 4.27 ms) and the panel's first build (6.88 ms) in the same frame.
local ffi=require('ffi')
local function icon_context(titles,strata)
    local reads=0
    local addresses=setmetatable({},{__index=function(_,k)return k end})
    local game=0x10000000
    local function read(at,n)
        reads=reads+1
        local off=at-game
        if off>=0x32af3e0 and off<0x32af3e0+titles*104 then
            local i=math.floor((off-0x32af3e0)/104)
            return string.char(i%250+1,1,0,0)..string.rep('\0',n-4)
        end
        if off>=0x37cb600 and off<0x37cb600+strata*8 then return string.rep('\0',n) end
        return string.rep('\0',n)
    end
    local context={game=game,ffi=ffi,compat={addresses=addresses,title_count=titles,stratagem_count=strata},
        api={read=read,pointer=function()return nil end,u32=function(b,o)local a,b2,c,d=b:byte(o+1,o+4);return a+b2*256+c*65536+d*16777216 end}}
    local engine={Application={can_get=function()return true end},IdString64={from_hex=function(h)return h end},Gui={triangle=function()end}}
    return context,engine,function()return reads end
end
test('icons: the catalogue read is spread over frames with a per-frame read cap, same result',function()
    local context,engine,count=icon_context(62,168)
    local direct=J.encode(J.array((E.Icons.read(context,engine))))
    local total=count()
    assert(total>200,'fixture too small: '..total)
    local saved=E.IconJob.max_reads;E.IconJob.max_reads=40
    local ok,why=pcall(function()
        local job=E.IconJob.new(context,engine,function()return 0 end)
        local frames,most=0,0
        repeat
            local before=count();local done=job:step();frames=frames+1
            most=math.max(most,count()-before)
            assert(frames<100,'icon read never finished')
        until done
        assert(job.ok,tostring(job.error))
        assert(most<=40,'one frame did '..most..' reads')
        assert(frames>=math.ceil(total/40),'frames '..frames)
        assert(job.reads==total and J.encode(job.icons)==direct)
        -- A refresh that reads the same catalogue keeps the previous table (no panel rebuild).
        local again=E.IconJob.new(context,engine,function()return 0 end,job.icons)
        repeat until again:step()
        assert(again.ok and again.icons==job.icons)
        -- A different catalogue is taken; the comparison runs inside the job (no JSON encode of both in one frame).
        local changed=J.decode(J.encode(job.icons));changed[1]=J.decode(J.encode(changed[1]));local k=next(changed[1]);changed[1][k]='changed'
        local third=E.IconJob.new(context,engine,function()return 0 end,changed)
        repeat until third:step()
        assert(third.ok and third.icons~=changed and J.encode(third.icons)==direct)
    end)
    E.IconJob.max_reads=saved
    assert(ok,why)
end)
test('icons: the time share also ends a frame',function()
    local context,engine,count=icon_context(62,168)
    local now=0;local job=E.IconJob.new(context,engine,function()now=now+0.0001;return now end)
    local frames=0;repeat frames=frames+1 until job:step()
    -- 0.1 ms per clock read: about 15 timed reads per 1.5 ms share.
    assert(job.ok and frames>=8,'frames '..frames)
end)
test('frame plan: capture, readiness check, an icon slice and a GUI rebuild never share a frame',function()
    -- r14's panel opening: capture on the first visible frame, icons 300 ms later together
    -- with the first build (the panel had waited for its layout), then the readiness check.
    local plan=E.FramePlan.new();local frames={}
    local icon_slices=4;local built=false
    local capture_due,session_due,icons_due=true,false,true
    for frame=1,12 do
        plan:begin();local ran={}
        if capture_due and plan:claim('capture') then ran[#ran+1]='capture';capture_due=false;session_due=true
        elseif session_due and frame>=3 and plan:claim('session') then ran[#ran+1]='session';session_due=false end
        if icons_due and plan:claim('icons') then ran[#ran+1]='icons';icon_slices=icon_slices-1;icons_due=icon_slices>0 end
        local result
        if not built then
            if plan:defer_draw() then result='deferred' else result='built';built=true;ran[#ran+1]='build' end
        else result='same' end
        plan:drawn(result)
        frames[frame]=ran
        assert(#ran<=1,'frame '..frame..': '..table.concat(ran,'+'))
    end
    assert(frames[1][1]=='capture' and frames[2][1]=='build','first frames: '..tostring(frames[1][1])..', '..tostring(frames[2][1]))
    local seen={}
    for _,ran in ipairs(frames) do for _,k in ipairs(ran) do seen[k]=(seen[k] or 0)+1 end end
    assert(seen.capture==1 and seen.session==1 and seen.build==1 and seen.icons==4)
end)
local function gui_engine()
    local calls={triangle=0,rect=0,text=0,created=0}
    local function v(...)return{...}end
    local engine={calls=calls,
        Application={main_world=function()return'main'end,worlds=function()return{'main','ui'}end,can_get=function()return true end},
        World={create_screen_gui=function()calls.created=calls.created+1;return{id=calls.created}end,destroy_gui=function()end},
        IdString64={from_hex=function(h)return h end},
        Material={set_scalar=function()end,set_vector2=function()end,set_vector4=function()end,set_texture=function()end},
        Vector2=setmetatable({x=function(a)return a[1]end},{__call=function(_,...)return v(...)end}),
        Vector3=v,Color=v,
        Gui={resolution=function()return 1920,1080 end,material=function()return{}end,
            rect=function()calls.rect=calls.rect+1 end,text=function()calls.text=calls.text+1 end,
            text_extents=function(_,s)return{0,0},{#s*8,16}end,triangle=function()calls.triangle=calls.triangle+1 end}}
    return engine
end
local function panel_frame_view(db,revision)
    return {presets=db.presets,selected=1,slot_count=5,render_revision=revision,anchor={x=100,y=500,w=420,h=42},
        icons=J.array(),current=J.null,notice='',menu=false,collapsed=false,picker=false,hover=J.null,locked=false,busy=false,
        editor=J.null,random_fields={primary=true},background=1,panel_layout={scale=100,x=0,y=0,free=false,locked=false},
        confirm=J.null}
end
local handles={font='f',material='m',atlas='a'}
test('panel: the first build queues its triangle meshes; later frames draw them within the budget',function()
    local engine=gui_engine();local st=store(snapshot())
    local surface=E.Panel.new(engine);local now=0;surface.timer=function()now=now+0.0001;return now end
    local view=panel_frame_view(st.db,'1:0')
    assert(surface:draw(view,handles)=='built')
    assert(engine.calls.triangle==0,'first build drew '..engine.calls.triangle..' triangles')
    assert(engine.calls.rect>0 and surface.queue)
    local frames=0
    while surface.queue do
        local before=engine.calls.triangle
        assert(surface:draw(panel_frame_view(st.db,'1:0'),handles)=='same');frames=frames+1
        assert(frames<200,'queue never drained')
    end
    assert(frames>=2 and engine.calls.triangle>E.DefenseIcon.triangle_count,'frames '..frames..' triangles '..engine.calls.triangle)
    -- A rebuild of a GUI that already shows (hover, notice) draws everything at once.
    local v2=panel_frame_view(st.db,'1:0');v2.notice='Changed'
    local before=engine.calls.triangle
    assert(surface:draw(v2,handles)=='built' and not surface.queue and engine.calls.triangle>before)
end)
test('panel: a rebuild measures only strings it has not measured; text is drawn in the rebuild frame',function()
    local engine=gui_engine();local st=store(snapshot())
    local measured=0;local measure=engine.Gui.text_extents
    engine.Gui.text_extents=function(...)measured=measured+1;return measure(...)end
    local surface=E.Panel.new(engine)
    assert(surface:draw(panel_frame_view(st.db,'1:0'),handles)=='built')
    local first=measured;assert(first>0)
    local v2=panel_frame_view(st.db,'1:0');v2.notice='Changed'
    local texts=engine.calls.text
    assert(surface:draw(v2,handles)=='built')
    assert(engine.calls.text>texts,'rebuild did not draw its text in its own frame')
    assert(measured-first<=2,'rebuild measured '..(measured-first)..' strings again')
    -- Another font measures again.
    assert(surface:draw(v2,{font='g',material='m',atlas='a'})=='built' and measured>first+2)
end)
test('panel: the backing (fill, hatching, badge) is its own GUI, kept across rebuilds and made before the main GUI',function()
    local engine=gui_engine();local st=store(snapshot())
    local made={};local create=engine.World.create_screen_gui
    engine.World.create_screen_gui=function(...)local g=create(...);made[#made+1]=g;return g end
    -- editor=nil: the shared view helper leaves JSON null there, which opens the Apply editor box.
    local function pv() local v=panel_frame_view(st.db,'1:0');v.editor=nil;return v end
    local surface=E.Panel.new(engine)
    assert(surface:draw(pv(),handles)=='built')
    while surface.queue or surface.decor_queue do assert(surface:draw(pv(),handles)=='same') end
    assert(#made==2 and surface.decor==made[1] and surface.gui==made[2],'decor first, then main')
    -- A notice change rebuilds the main GUI only: no new backing, far fewer triangles than the first build.
    local first_tris=engine.calls.triangle
    local v2=pv();v2.notice='Changed'
    local before=engine.calls.triangle
    assert(surface:draw(v2,handles)=='built')
    assert(#made==3 and surface.decor==made[1] and surface.gui==made[3],'backing kept')
    assert(engine.calls.triangle-before<first_tris/4,'rebuild drew '..(engine.calls.triangle-before)..' of '..first_tris..' triangles')
    -- A geometry change (collapse) remakes the backing, again before the main GUI.
    local v3=pv();v3.collapsed=true
    assert(surface:draw(v3,handles)=='built')
    assert(#made==5 and surface.decor==made[4] and surface.gui==made[5])
    surface:clear();assert(not surface.decor and not surface.gui)
end)
test('panel: a rebuild on a frame that already ran a one-off waits (deferred), with no GUI calls',function()
    local engine=gui_engine();local st=store(snapshot())
    local surface=E.Panel.new(engine)
    assert(surface:draw(panel_frame_view(st.db,'1:0'),handles,nil,true)=='deferred')
    assert(engine.calls.created==0 and engine.calls.rect==0)
    assert(surface:draw(panel_frame_view(st.db,'1:0'),handles,nil,false)=='built')
    local queued=surface.queue and #surface.queue.items or 0
    assert(queued>0)
    -- No queued mesh is drawn on a frame that ran another one-off.
    local before=engine.calls.triangle
    assert(surface:draw(panel_frame_view(st.db,'1:0'),handles,nil,true)=='same' and engine.calls.triangle==before)
end)
test('log lines are flushed once per update, not per line',function()
    local writes,flushes=0,0
    local file={write=function()writes=writes+1 end,flush=function()flushes=flushes+1 end}
    for i=1,20 do E.log_value(file,'title_icons.k'..i,i) end
    assert(writes==20 and flushes==0)
    E.flush_logs();assert(flushes==1);E.flush_logs();assert(flushes==1)
end)

test('tick: every one-off goes through the frame plan; no full icon read inside a frame',function()
    local first=assert(source:find('    local function step_icons(',1,true),'step_icons missing')
    local last=assert(source:find('\n    -- LLL owns scheduling',first,true),'tick end')
    local body=source:sub(first,last)
    assert(not body:find('pcall(Icons.read',1,true),'a whole Icons.read runs inside one tick')
    assert(body:find('IconJob.new(',1,true) and body:find('icon_job:step()',1,true))
    assert(body:find("if now>=next_sample and plan:claim('capture') then",1,true),'capture not planned')
    assert(body:find("if now>=next_session and plan:claim('session') then",1,true),'readiness check not planned')
    assert(body:find("if (icon_job or now>=next_icons) and plan:claim('icons') then",1,true),'icons not planned')
    assert(body:find('handles(),previews,plan:defer_draw())',1,true) and body:find('plan:drawn(',1,true),'draw not planned')
    assert(body:find('plan:begin()',1,true))
end)

io.write(J.encode({pass=#failures==0,checks=#checks,names=J.array(checks),failures=J.array(failures),native_calls=0,game_writes=0}),'\n')
if #failures>0 then os.exit(1)end
