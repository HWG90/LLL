-- Compat.resolve against build 26088801 with a code page the game has not run yet.
-- Live (LLtM batch 2346, 2026-10-27): 129 of 130 DiverKit windows matched and
-- weapon_mods_ui_select (game+1881236, page 1881000) refused reads, which stopped
-- the old resolver with "Executable section unavailable". Memory here is the captured
-- game.dll image with the verified spec windows laid over it; chosen pages are
-- unreadable the way undecrypted pages are. No game, no native calls, no writes.
-- 26251122: same window and page (game.dll code did not move); run over the 26251122 capture.
-- 26568081: the window moved +0x160 within the same page (game+1881396); run over the 26568081 image.
-- 26926980: weapon_mods_ui_select has no place (optional row, no current_rva), so the cold window is now
-- armory_preview_refresh (game+147c270, alone on page 147c000); armory_preview is also vouched for by
-- armory_preview_open and armory_preview_rebuild. Run over the 26926980 image.
-- r13: weapon_mods_ui_select is placed again (game+1a40d06), vehicle skins use the per-category setter
-- (paint_category_set game+72faa0, paint_catalog_items game+11cd81d); the cold window stays armory_preview_refresh.
-- usage: luajit cold_pages.lua <diverkit.lua> <game.dll capture of the build the spec names>
local source_path,image_path=assert(arg[1],'source path'),assert(arg[2],'game.dll image path')
local function slurp(path)local f=assert(io.open(path,'rb'));local t=f:read('*a');f:close();return t end
local source=slurp(source_path)
local ffi=require('ffi')

local checks={}
local function test(name,fn)
    local ok,why=pcall(fn)
    if not ok then io.stderr:write('FAIL ',name,': ',tostring(why),'\n');os.exit(1)end
    checks[#checks+1]=name
end

local stop=assert(source:find('local function port_stop()',1,true),'lifecycle anchor missing')
local E=assert(loadstring(source:sub(1,stop-1)..'return {Compat=Compat,Apply=Apply,VehicleSkins=VehicleSkins,WeaponMods=WeaponMods,JSON=JSON,COMPAT_SPEC=COMPAT_SPEC}','@diverkit-export'))()
local Compat,SPEC=E.Compat,E.COMPAT_SPEC

local function unhex(s)return(s:gsub('..',function(v)return string.char(tonumber(v,16))end))end
local base_image=slurp(image_path)
-- Some windows cover the same instructions (session/root); each must read back intact.
local function overlay(image,windows)
    local buffer=ffi.new('uint8_t[?]',#image);ffi.copy(buffer,image,#image)
    for _,w in ipairs(windows)do assert(w[1]+#w[2]<=#image);ffi.copy(buffer+w[1],w[2],#w[2])end
    for _,w in ipairs(windows)do assert(ffi.string(buffer+w[1],#w[2])==w[2],'overlapping windows disagree')end
    return ffi.string(buffer,#image)
end
local windows,by_name={},{}
local placed=0
for _,p in ipairs(SPEC.patterns)do
    if p.current_rva then  -- optional rows with no place on this build are left out
        local w={p.current_rva,unhex(p.hex)};windows[#windows+1]=w;by_name[p.name]={rva=p.current_rva,bytes=w[2],spec=p}
        placed=placed+1
    else assert(p.optional,p.name..' has no place and is not optional') end
end
local image=overlay(base_image,windows)
assert(#image==#base_image)

local GAME=0x7ff6a0000000
local function memory(cold)
    local m={image=image,cold=cold or{}}
    m.api={}
    function m.api.read(address,size)
        local rva=address-GAME
        if rva<0 or size<1 or rva+size>#m.image then return nil end
        for page in pairs(m.cold)do if rva<page+4096 and rva+size>page then return nil end end
        return m.image:sub(rva+1,rva+size)
    end
    function m.api.u32(bytes,offset)
        if not bytes or offset<0 or offset+4>#bytes then return nil end
        local a,b,c,d=bytes:byte(offset+1,offset+4);return a+b*256+c*65536+d*16777216
    end
    function m.context()
        local reports={}
        return {api=m.api,game=GAME,private_override=false,reports=reports,
            private_report=function(k,v)reports[#reports+1]=k..'='..tostring(v)end},reports
    end
    return m
end
local COLD=0x147c000
local mods=by_name.armory_preview_refresh
assert(mods and mods.rva>=COLD and mods.rva+#mods.bytes<=COLD+4096,'cold window moved')
for name,w in pairs(by_name)do
    if name~='armory_preview_refresh' then assert(w.rva+#w.bytes<=COLD or w.rva>=COLD+4096,name..' shares the cold page') end
end
local function page(name)local w=by_name[name];return w.rva-w.rva%4096 end

test('every window resident: resolves through the verified windows only',function()
    local m=memory();local context,reports=m.context()
    local log={};local layout=Compat.resolve(context,function(k,v)log[k]=v end)
    assert(log['compat.resolution']=='current_immutable_windows'and log['compat.status']=='resolved')
    assert(log['compat.not_loaded_yet']==nil and Compat.verify(context,true))
    assert(layout.stratagem_count>=150,layout.stratagem_count)
end)
local resolved
test('armory_preview_refresh not run yet: resolves, defers only that window',function()
    local m=memory({[COLD]=true});local context=m.context()
    local log={};local layout=Compat.resolve(context,function(k,v)log[k]=v end)
    assert(log['compat.status']=='resolved'and log['compat.resolution']=='current_immutable_windows')
    assert(log['compat.not_loaded_yet']=='armory_preview_refresh',tostring(log['compat.not_loaded_yet']))
    local cold=0;for _,p in ipairs(layout.proofs)do if p.cold then cold=cold+1;assert(p.name=='armory_preview_refresh')end end
    assert(cold==1 and #layout.proofs==placed)
    -- armory_preview as that window says it (its own place or a rel32 extract), and as the resident windows agree.
    local want=mods.spec.rva==0x18e1f20 and mods.rva
    for _,e in ipairs(mods.spec.extracts)do if e.symbol==0x18e1f20 then
        local rel=m.api.u32(mods.bytes,e.offset);if rel>=2^31 then rel=rel-2^32 end;want=mods.rva+e['end']+rel
    end end
    assert(want and Compat.address(context,0x18e1f20)==want)
    resolved={m=m,context=context}
end)
-- VirtualQuery stand-in: committed and executable, except pages listed in noexec.
local noexec={}
local function kernel()
    return {GetModuleHandleA=function()return ffi.cast('void *',GAME)end,
        VirtualQuery=function(at,region,size)
            local page=tonumber(ffi.cast('uintptr_t',at))-GAME;page=page-page%4096
            local words=ffi.cast('uint32_t *',region);words[8]=0x1000;words[9]=noexec[page]and 0x01 or 0x20
            return size
        end}
end
test('readers keep working while the window stays unreadable; only its function refuses',function()
    local m,context=resolved.m,resolved.context
    assert(Compat.verify(context)==true and Compat.verify(context,true)==false)
    context.native_write_accepted=true;context.ffi=ffi;context.kernel=kernel()
    local native=E.Apply.bind(context)
    -- armory_preview is located by the cold window and by two resident ones.
    assert(type(native.weapon)=='cdata' and type(native.commit)=='cdata' and type(native.stratagem)=='cdata')
    assert(Compat.resident(context,0x18e1f20),'armory_preview_open/rebuild vouch for armory_preview')
    assert(type(native.armory_preview)=='cdata')
end)
test('a function whose code page is not executable yet is refused alone',function()
    local _,context=resolved.m,resolved.context
    local at=Compat.address(context,0x1365e60);noexec[at-at%4096]=true
    local native=E.Apply.bind(context);noexec={}
    assert(type(native.weapon)=='function'and type(native.commit)=='cdata')
    local ok,why=pcall(native.weapon)
    assert(not ok and tostring(why):find('Weapon selection is unavailable',1,true),tostring(why))
end)
test('a function vouched for only by unrun code is refused alone',function()
    local m=memory({[COLD]=true,[page('armory_preview_open')]=true,[page('armory_preview_rebuild')]=true})
    local context=m.context();Compat.resolve(context,function()end)
    context.native_write_accepted=true;context.ffi=ffi;context.kernel=kernel()
    local native=E.Apply.bind(context)
    assert(type(native.armory_preview)=='function'and type(native.weapon)=='cdata')
    local ok,why=pcall(native.armory_preview)
    assert(not ok and tostring(why):find('armory_preview is not loaded yet',1,true),tostring(why))
end)
test('once the game runs it the window is checked like the rest',function()
    local m,context=resolved.m,resolved.context
    m.cold={};assert(Compat.verify(context,true)==true)
    for _,p in ipairs(context.compat.proofs)do assert(not p.cold,p.name)end
    m.cold={[COLD]=true};assert(Compat.verify(context)==false,'a checked window went unreadable and still passed')
    m.cold={}
    local changed=mods.bytes:sub(1,-2)..string.char((mods.bytes:byte(-1)+1)%256)
    m.image=overlay(image,{{mods.rva,changed}})
    assert(Compat.verify(context)==false,'changed code passed')
end)
test('a changed resident window still fails by name, never on unreadable pages',function()
    local probe=by_name.manager
    local changed=probe.bytes:sub(1,-2)..string.char((probe.bytes:byte(-1)+1)%256)
    local m=memory({[COLD]=true});m.image=overlay(image,{{probe.rva,changed}})
    local ok,why=pcall(Compat.resolve,m.context(),function()end)
    assert(not ok and tostring(why):find('Unsupported game layout',1,true),tostring(why))
end)
-- r13 (26926980): the optional rows are placed; a build without one of them still resolves and only its
-- feature goes off (vehicle skins: either of its two windows).
test('optional windows placed: vehicle skins and slot switching on; a missing one turns only its feature off',function()
    local m=memory();local context=m.context()
    local log={};local layout=Compat.resolve(context,function(k,v)log[k]=v end)
    assert(log['compat.status']=='resolved' and log['compat.resolution']=='current_immutable_windows')
    assert(log['compat.optional_missing']==nil,tostring(log['compat.optional_missing']))
    local seen={}
    for _,p in ipairs(layout.proofs)do seen[p.name]=true;assert(p.name~='paint_batch_set',p.name)end
    assert(seen.paint_category_set and seen.paint_catalog_items and seen.weapon_mods_ui_select)
    assert(Compat.address(context,0x72faa0)==0x72faa0 and Compat.address(context,0x19ff98b)==0x1a411c6)  -- 8.0.1: 0x1a40d06 +0x4c0
    assert(not pcall(Compat.address,context,0x6ee790),'the 26568081 batch setter key resolved')
    assert(not E.VehicleSkins.off(context) and not Compat.missing(context,'weapon_mods_ui_select'))
    context.native_write_accepted=true;context.ffi=ffi;context.kernel=kernel()
    local native=E.Apply.bind(context)
    assert(type(native.vehicle_skins)=='cdata' and type(native.weapon_mod_slot)=='cdata')
    assert(pcall(native.require_ready,'vehicle_skins'))
    -- Without either vehicle-skin window: off, the preset keeps the current paint, nothing reaches the setter.
    for _,gone in ipairs({'paint_category_set','paint_catalog_items'})do
        context.compat.missing={[gone]=true}
        assert(E.VehicleSkins.off(context))
        native=E.Apply.bind(context)
        assert(type(native.vehicle_skins)=='function' and type(native.weapon_mod_slot)=='cdata')
        local ok,why=pcall(native.require_ready,'vehicle_skins')
        assert(not ok and why=='Vehicle skins are off on this game build',tostring(why))
        ok,why=pcall(E.VehicleSkins.choices,context)
        assert(not ok and tostring(why):find('Vehicle skins are off on this game build',1,true),tostring(why))
        local current={vehicle_skins=E.JSON.array()};for i=1,12 do current.vehicle_skins[i]=string.format('0x%08X',i)end
        local target={vehicle_skins=E.JSON.array()};for i=1,12 do target.vehicle_skins[i]=string.format('0x%08X',100+i)end
        local reports={}
        local plan=E.VehicleSkins.preflight(context,{payload=0},target,current,true,function(k,v)reports[k]=v end)
        assert(plan==nil and E.VehicleSkins.same(target.vehicle_skins,current.vehicle_skins) and target.vehicle_skins~=current.vehicle_skins)
        assert(reports['apply.vehicle_skins_skipped']:find('off_on_this_game_build',1,true))
    end
end)
-- Vehicle skins over the 8.0.0 layout, in memory: category records {+4 parent, +8 category, +0xc label,
-- +0x18 items, +0x20 count}, 0x38-byte items {+8 id, +0x18 label}; the setter stands in for game+0x72faa0
-- with its semantics (the category itself when the id is in its catalog, every category whose parent it is,
-- then the profile copy). Categories 1 and 2 hang off 0, 3 off 1; the rest are roots.
test('vehicle skins on 8.0.0: new catalog layout, roots first through the per-category setter',function()
    local G,H=0x7ff6a0000000,0x500000000
    local SIZE=0x80000;local heap=ffi.new('uint8_t[?]',SIZE)
    local globals=ffi.new('uint8_t[0x400]')
    local function u32at(at)return ffi.cast('uint32_t *',heap+(at-H))end
    local function ptrat(at)return ffi.cast('uint64_t *',heap+(at-H))end
    local SESSION,PLAYERS,PROFILE,CATS,ITEMS,PAYLOAD=H,H+0x10000,H+0x40000,H+0x48000,H+0x50000,H+0x70000
    ffi.copy(heap+(SESSION+0xb398-H),'PEER0001',8)
    u32at(PLAYERS+0x2ed00)[0]=2
    ffi.copy(heap+(PLAYERS-H),'PEER0000',8);ffi.copy(heap+(PLAYERS+0x1768-H),'PEER0001',8)
    local REC=PLAYERS+0x1768+0x38
    local parents={[0]=12,0,0,1,12,12,12,12,12,12,12,12}
    local catalog={}
    ffi.cast('uint32_t *',globals+0x100)[0]=12
    for c=0,11 do
        local rec=CATS+c*0x40;ffi.cast('uint64_t *',globals+0x200)[c]=rec
        u32at(rec+4)[0]=parents[c];u32at(rec+8)[0]=c;u32at(rec+0xc)[0]=0x1000+c
        local ids={0,0xa1,0xa2,0xb0+c};catalog[c]={}
        local items=ITEMS+c*0x400;ptrat(rec+0x18)[0]=items;u32at(rec+0x20)[0]=#ids
        for j,id in ipairs(ids)do u32at(items+(j-1)*0x38+8)[0]=id;u32at(items+(j-1)*0x38+0x18)[0]=0x2000+id;catalog[c][id]=true end
    end
    u32at(REC+0x14c)[0]=12;u32at(PROFILE+0xba4)[0]=12;u32at(PAYLOAD+0x14c)[0]=12
    local api={}
    function api.read(at,n)
        if at>=G and at+n<=G+0x400 then return ffi.string(globals+(at-G),n)end
        if at>=H and at+n<=H+SIZE then return ffi.string(heap+(at-H),n)end
    end
    function api.u32(b,o)if not b or o+4>#b then return nil end local a,c,d,e=b:byte(o+1,o+4);return a+c*256+d*65536+e*16777216 end
    function api.pointer(b,o)o=o or 0;local v=ffi.new('uint64_t[1]');ffi.copy(v,ffi.cast('const uint8_t *',b)+o,8);local x=tonumber(v[0]);return x~=0 and x or nil end
    ptrat(H+0x7f000)[0]=SESSION;ptrat(H+0x7f008)[0]=PLAYERS;ptrat(H+0x7f010)[0]=PROFILE
    local gp=ffi.cast('uint64_t *',globals+0x300);gp[0]=SESSION;gp[1]=PLAYERS;gp[2]=PROFILE
    local context={api=api,game=G,private_override=true,
        compat={proofs={},addresses={[0x348e3f8]=0x100,[0x37c8180]=0x200,[0x347cef0]=0x300,[0x347ce50]=0x308,[0x347cdd8]=0x310}}}
    local calls={}
    local native={vehicle_skins=function(unused,category,id)
        assert(unused==nil)
        calls[#calls+1]=string.format('%d=%X',category,id)
        if category==12 then return false end
        for i=0,11 do
            if parents[i]==category or (i==category and catalog[i][id])then u32at(REC+0x150+i*4)[0]=id end
        end
        ffi.copy(heap+(PROFILE+0xba4-H),heap+(REC+0x14c-H),52)
        return true
    end}
    local writes={}
    native.write_gear=function(at,before,value)writes[#writes+1]=string.format('%X=%X',at-PAYLOAD,value);u32at(at)[0]=value end
    local function snapshot()local s=E.JSON.array();for i=1,12 do s[i]=string.format('0x%08X',u32at(REC+0x14c+i*4)[0])end return s end
    -- the picker reads the new layout: labels from +0xc and item +0x18, linked categories grouped under their root
    local rows=E.VehicleSkins.choices(context,function(key)return string.format('L%X',key)end)
    assert(#rows==9 and rows[1].category==0 and rows[1].label=='L1000',tostring(rows[1].label))
    assert(table.concat(rows[1].members,',')=='0,1,2,3' and #rows[1].choices==3,table.concat(rows[1].members,','))
    assert(rows[1].choices[1].label=='Default' and rows[1].choices[2].id=='0x000000A1' and rows[1].choices[2].label=='L20A1')
    local target={vehicle_skins=E.VehicleSkins.choose(context,snapshot(),0,'0x000000A1')}
    target.vehicle_skins=E.VehicleSkins.choose(context,target.vehicle_skins,5,'0x000000B5')
    assert(target.vehicle_skins[1]=='0x000000A1' and target.vehicle_skins[4]=='0x000000A1' and target.vehicle_skins[6]=='0x000000B5')
    local current={vehicle_skins=snapshot()}
    local plan=E.VehicleSkins.preflight(context,{armory=true},target,current,true)
    assert(plan and plan.changed and not plan.skipped)
    E.VehicleSkins.apply(context,native,target,{armory=true},current)
    -- root 0 writes 1 and 2 with it; 3 hangs off 1 and is set on its own; 5 is a root
    assert(table.concat(calls,' ')=='0=A1 5=B5 3=A1',table.concat(calls,' '))
    assert(E.VehicleSkins.same(snapshot(),target.vehicle_skins) and #E.VehicleSkins.confirm(context,target)==0)
    assert(#writes==0,'the Armory has no loadout cache')
    -- On the mission loadout screen the loadout payload cache follows (only the changed slots).
    calls={};current={vehicle_skins=snapshot()}
    for i=1,12 do u32at(PAYLOAD+0x14c+i*4)[0]=u32at(REC+0x14c+i*4)[0] end
    target={vehicle_skins=E.VehicleSkins.choose(context,current.vehicle_skins,0,'0x000000A2')}
    plan=E.VehicleSkins.preflight(context,{payload=PAYLOAD},target,current,true)
    assert(plan.changed)
    E.VehicleSkins.apply(context,native,target,{payload=PAYLOAD},current)
    assert(table.concat(calls,' ')=='0=A2 3=A2',table.concat(calls,' '))
    assert(table.concat(writes,' ')=='150=A2 154=A2 158=A2 15C=A2',table.concat(writes,' '))
    -- A setter that does not take (the game refusing) is reported, never retried past twelve calls.
    native.vehicle_skins=function()return false end
    target={vehicle_skins=E.VehicleSkins.choose(context,snapshot(),4,'0x000000B4')}
    local ok,why=pcall(E.VehicleSkins.apply,context,native,target,{armory=true},{vehicle_skins=snapshot()})
    assert(not ok and tostring(why):find('Vehicle skin selection rejected',1,true),tostring(why))
    native.vehicle_skins=function()return true end
    ok,why=pcall(E.VehicleSkins.apply,context,native,target,{armory=true},{vehicle_skins=snapshot()})
    assert(not ok and tostring(why):find('was not confirmed',1,true),tostring(why))
    -- the order puts every category after its parent
    local order=E.VehicleSkins.order({{parent=12},{parent=0},{parent=0},{parent=1},{parent=12},{parent=12},{parent=12},{parent=12},{parent=12},{parent=12},{parent=12},{parent=3}})
    assert(table.concat(order,',')=='1,5,6,7,8,9,10,11,2,3,4,12',table.concat(order,','))
    ok,why=pcall(E.VehicleSkins.order,{{parent=1},{parent=0},{parent=12},{parent=12},{parent=12},{parent=12},{parent=12},{parent=12},{parent=12},{parent=12},{parent=12},{parent=12}})
    assert(not ok and tostring(why):find('Cyclic',1,true),tostring(why))
end)
test('weapon-mod slot switching gated on its window: off keeps the active configuration, placed switches',function()
    -- Profile storage as WeaponMods reads it: global -> progression, records at +0x11a2dc, 512 x 0x94.
    local G,PROG=0x7ff6a0000000,0x300000000;local BASE=PROG+0x11a2dc;local ID=0x1234abcd
    local SIZE=512*0x94+64  -- records, then the editor's pending block at +0x12800
    local store=ffi.new('uint8_t[?]',SIZE)
    local rec=ffi.cast('uint32_t *',store+5*0x94);rec[0]=ID;rec[2]=0  -- slot 1 active
    local api={}
    function api.read(at,n)
        if at==G+0x40 and n==8 then local v=ffi.new('uint64_t[1]',PROG);return ffi.string(v,8)end
        if at>=BASE and at+n<=BASE+SIZE then return ffi.string(store+(at-BASE),n)end
    end
    function api.u32(b,o)local a,c,d,e=b:byte(o+1,o+4);return a+c*256+d*65536+e*16777216 end
    function api.pointer(b,o)o=o or 0;local v=ffi.new('uint64_t[1]');ffi.copy(v,ffi.cast('const uint8_t *',b)+o,8);return tonumber(v[0])end
    local context={api=api,game=G,compat={addresses={[0x347cef8]=0x40},missing={weapon_mods_ui_select=true}}}
    local snapshot={primary=string.format('0x%08X',ID),primary_mod_slot=2}
    local reports={}
    local plan=E.WeaponMods.preflight(context,{armory=true},snapshot,snapshot,true,function(k,v)reports[k]=v end)
    assert(plan.absent and plan.slot_switch_off and not plan.switch)
    assert(reports['apply.primary_mods']:find('slot_switch_off_on_this_game_build',1,true),tostring(reports['apply.primary_mods']))
    assert(E.WeaponMods.confirm_armory(context,plan) and E.WeaponMods.mission_matches(context,0,snapshot))
    -- The saved slot that is already active needs no switch and is checked as before.
    snapshot.primary_mod_slot=1;reports={}
    plan=E.WeaponMods.preflight(context,{armory=true},snapshot,snapshot,true,function(k,v)reports[k]=v end)
    assert(not plan.absent and not plan.switch and plan.slot==1 and reports['apply.primary_mods']==nil)
    assert(E.WeaponMods.confirm_armory(context,plan))
    -- With the window present the same preset switches, as on 26568081.
    context.compat.missing={};snapshot.primary_mod_slot=2
    plan=E.WeaponMods.preflight(context,{armory=true},snapshot,snapshot,true)
    assert(plan.switch and not plan.absent)
end)

io.write('{"pass":true,"checks":',#checks,',"names":[')
for i,name in ipairs(checks)do io.write(i>1 and ','or'',string.format('%q',name))end
io.write('],"cold_page":"game+147c000","native_calls":0,"game_writes":0}\n')
