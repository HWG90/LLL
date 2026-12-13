-- Offline checks for the plain LuaJIT DiverKit (build 26926980), run with stock luajit.
-- The CFFI candidate's 13 preservation checks (native-work/check_diverkit_runtime.py)
-- run unchanged against the real LuaJIT ffi/bit, plus LuaJIT-only checks: the
-- adapter is gone, read_api's size_t/uintptr_t handling, and the LLL lifecycle.
-- No game, no native calls, no writes; start_presets never gets past its loader check.
-- usage: luajit runtime.lua <diverkit.lua> <full-context-live.json>
local source_path,context_path=assert(arg[1],'source path'),assert(arg[2],'full-context-live.json path')
local function slurp(path)local f=assert(io.open(path,'rb'));local t=f:read('*a');f:close();return t end
local source=slurp(source_path)
local ffi=require('ffi')

local checks={}
local function test(name,fn)
    local ok,why=pcall(fn)
    if not ok then io.stderr:write('FAIL ',name,': ',tostring(why),'\n');os.exit(1)end
    checks[#checks+1]=name
end

-- Test seam exists only in this process: cut before the lifecycle and export the modules.
local stop=assert(source:find('local function port_stop()',1,true),'lifecycle anchor missing')
local E=assert(loadstring(source:sub(1,stop-1)..'return {JSON=JSON,Model=Model,Compat=Compat,Apply=Apply,Pointer=Pointer,'
    ..'PadHotkeys=PadHotkeys,Randomize=Randomize,Character=Character,Extras=Extras,VehicleSkins=VehicleSkins,'
    ..'Transmog=Transmog,LastPlayed=LastPlayed,I18n=I18n,read_api=read_api,pointer_text=pointer_text}','@diverkit-export'))()
local J,M,R=E.JSON,E.Model,E.Randomize

local function snapshot(version)
    local s={schema_version=version or 4,source_version='luajit_26088801',stratagems=J.array()}
    for i,k in ipairs(M.fields)do s[k]=string.format('0x%08X',i)end
    s.title='0x00000000';s.player_card='0x00000000';s.booster='0x00000000'
    s.body_type='0x00000031';s.victory_pose='0x00000032';s.voice_pack='random';s.primary_mod_slot=3
    s.vehicle_skins=J.array();for i=1,12 do s.vehicle_skins[i]='0x00000000'end
    for i=1,4 do s.stratagems[i]={slot=i,enum=i,key='Orbital'..i}end
    return s
end
local function memory_store(initial)
    local files=initial or{};local writes=0
    local fs={read=function(name)return files[name],files[name]and nil or'missing'end,
        write_atomic=function(name,text)writes=writes+1;files[name]=text;return true end}
    return M.new(fs),files,function()return writes end
end

test('plain LuaJIT source: addon line first, no PORT51/cffi adapter or helper DLL',function()
    assert(source:sub(1,34)=='-- HD2-Addon: mods/codex/loadouts\n')
    for _,needle in ipairs({'PORT51','compat51',"require('cffi')",'hd2_nativeinfo','mod.require'})do
        assert(not source:find(needle,1,true),needle)
    end
    assert(source:find("\nlocal BUILD='diverkit%-alpha8%.14%.31%-luajit%-27243501%-r%d+'\n"),'build tag')
end)
test('apply accepted (26088801 and 26251122 live; moved on 26568081, relinked on 26926980); title textures and thumbnail jobs stay off',function()
    assert(source:find('context.native_write_accepted=true;context.native_title_read_accepted=false',1,true))
    assert(source:find("local M={enabled=false,resource='thumbnail_canvas'",1,true))
end)
test('complete schema4 JSON round trip',function()
    local s=snapshot();local d=J.decode(J.encode(s));M.validate_snapshot(d)
    assert(d.primary_mod_slot==3 and d.voice_pack=='random'and #d.vehicle_skins==12)
    assert(#d.stratagems==4 and #M.apply_categories==14)
end)
test('100 slots preserve hidden presets and all extended fields',function()
    local st,files=memory_store();assert(st:set_slot_count(100));assert(st:save(snapshot(),nil,100))
    assert(st:set_slot_count(1));assert(#st.db.presets==1 and st.db.presets[1].slot==100)
    local st2=memory_store(files);assert(st2.db.presets[1].loadout.primary_mod_slot==3)
    assert(st2.db.presets[1].loadout.body_type=='0x00000031')
end)
test('legacy schema2 retains equipment and upgrades metadata',function()
    local s=snapshot();s.schema_version=2;s.source_version=nil;s.game_build=25327279
    s.title=nil;s.player_card=nil;s.booster=nil;s.body_type=nil;s.voice_pack=nil;s.victory_pose=nil;s.vehicle_skins=nil
    local d=M.copy_snapshot(s);assert(d.schema_version==3 and d.source_version=='legacy_25327279')
    local st=memory_store();assert(st:save(s));assert(st:set_cosmetic(1,'title','0x00000009',snapshot()))
    local p=st.db.presets[1];assert(p.loadout.schema_version==4 and p.apply_fields.title and not p.apply_fields.booster)
    assert(p.loadout.primary==s.primary and p.loadout.primary_mod_slot==3)
end)
test('selective apply preserves unrelated character and vehicle fields',function()
    local old=snapshot();local current=snapshot();current.primary='0x00000055';current.body_type='0x00000066'
    local d=M.compose(old,current,{primary=true});assert(d.primary==old.primary and d.body_type==current.body_type)
    assert(d.primary_mod_slot==3 and #d.vehicle_skins==12)
end)
test('Armory overwrite preserves stratagems and booster',function()
    local st=memory_store();assert(st:save(snapshot()));local next=snapshot();next.stratagems[1].key='EagleNew'
    next.booster='0x00000024';next.armor='0x00000041';assert(st:save_armory(next,1))
    assert(st.db.presets[1].loadout.stratagems[1].key=='Orbital1'and st.db.presets[1].loadout.booster=='0x00000000')
    assert(st.db.presets[1].loadout.armor==next.armor)
end)
test('backup corruption refuses writes without discarding presets',function()
    local st,files=memory_store();assert(st:save(snapshot()));files['presets.json.bak']=files['presets.json'];files['presets.json']='corrupt'
    local fallback,_,writes=memory_store(files);assert(fallback.locked and fallback.load_status=='backup'and #fallback.db.presets==1)
    assert(not fallback:rename(1,'New'));assert(writes()==0)
end)
test('native writes fail closed before binding or mutation',function()
    local ok,why=pcall(E.Apply.bind,{});assert(not ok and tostring(why):find('validation is pending',1,true))
end)
test('new stratagem IDs are remapped by stable name',function()
    local C=E.Compat;local original=C.stratagem_name
    C.stratagem_name=function(_,enum)return({[152]='Orbital1',[151]='Orbital2',[150]='Orbital3',[149]='Orbital4'})[enum]end
    local s=C.remap({compat={stratagem_count=154}},snapshot(),M);C.stratagem_name=original
    assert(s.stratagems[1].enum==152 and s.stratagems[4].enum==149)
end)
test('randomizer preserves carried-slot and service restrictions',function()
    -- 26926980: the game's exclusion groups moved to bits 22-24, so the random-only reservations moved above them.
    assert(R.slot_mask('AutomaticCannon')==0x6000000 and R.slot_mask('Flamethrower')==0x2000000)
    assert(R.exclusion_reason('ReinforcementBeacon')=='mission_or_service')
    local p={stratagems={},flags={}};for i=1,12 do local flags=i<=4 and 0x2000000 or 0
        p.stratagems[i]={enum=i,key='Orbital'..i,flags=flags};p.flags[i]=flags end
    local d=R.choose(p,snapshot(),{},R.rng(23),{stratagems=true});local used,carried={},0
    for _,v in ipairs(d.stratagems)do assert(not used[v.enum]);used[v.enum]=true;if v.enum<=4 then carried=carried+1 end end
    assert(carried<=1)
end)
test('26926980 exclusion groups (bits 22-24) keep conflicting stratagems apart in random kits',function()
    for _,group in ipairs({0x400000,0x800000,0x1000000})do
        local p={stratagems={},flags={}};for i=1,12 do local flags=i<=6 and group or 0
            p.stratagems[i]={enum=i,key='Orbital'..i,flags=flags};p.flags[i]=flags end
        for seed=1,25 do
            local d=R.choose(p,snapshot(),{},R.rng(seed),{stratagems=true});local grouped=0
            for _,v in ipairs(d.stratagems)do if v.enum<=6 then grouped=grouped+1 end end
            assert(grouped<=1,string.format('group 0x%x seed %d: %d',group,seed,grouped))
        end
    end
end)
test('new typed support items preserve conservative carried reservations',function()
    assert(R.slot_mask('SniperRifleDuo')==0x6000000 and R.slot_mask('LaserRifleIon')==0x6000000)
    assert(R.slot_mask('UnknownFutureWeapon')==nil)
end)
test('pointer click rearming ignores held entry and changed targets',function()
    local fake={cdef=function()end,load=function()return{}end,cast=function(_,v)return v end,new=function()return{[0]={}}end}
    local pointer=E.Pointer.new(fake,{GetCurrentProcessId=function()return 101 end},{Mouse={button_id=function()return 0 end}})
    assert(pointer:step({down=true},'a')==nil)
    assert(pointer:step({down=false},'a')==nil)
    assert(pointer:step({down=true},'a')==nil)
    assert(pointer:step({down=false},'b')==nil)
    assert(pointer:step({down=true},'a')==nil)
    assert(pointer:step({down=false},'a')=='a')
    pointer:reset();assert(pointer:step({down=true},'a')==nil)
end)
test('all original lifecycle callbacks are scoped',function()
    assert(type(E.Transmog.new)=='function'and type(E.LastPlayed.new)=='function')
    assert(type(E.Character.capture)=='function'and type(E.VehicleSkins.capture)=='function')
end)
test('all 153 actual current stratagem keys have explicit randomizer metadata',function()
    local names=J.decode(slurp(context_path)).features.stratagem_names.names
    local rows,kinds=0,{}
    for key,kind in pairs(names)do
        assert(R.slot_mask(key)~=nil or R.exclusion_reason(key)~=nil,'unresolved '..key)
        assert(not kinds[kind]);kinds[kind]=true;rows=rows+1
    end
    assert(rows==153,rows)
end)

-- LuaJIT ffi semantics the CFFI adapter used to paper over: size_t counts,
-- uintptr_t pointers above 4 GiB and %X of 47-bit addresses.
test('read_api reads, bounds and formats real LuaJIT cdata',function()
    local blob=ffi.new('uint8_t[16]',{0,0,0x34,0x12,0xf6,0x7f,0,0, 1,0,0,0,0,0,0,0})
    local short=false
    local kernel={GetCurrentProcess=function()return nil end,GetLastError=function()return 5 end,
        ReadProcessMemory=function(_,address,target,size,count)
            assert(ffi.istype('const void *',address))
            ffi.copy(target,address,size);count[0]=short and size-1 or size;return 1
        end}
    local api=E.read_api(ffi,kernel)
    local at=tonumber(ffi.cast('uintptr_t',blob))
    local bytes,status,count=api.read(at,16)
    assert(status=='ok'and type(count)=='number'and count==16 and #bytes==16)
    local p=assert(api.pointer(bytes,0));assert(tonumber(ffi.cast('uintptr_t',p))==0x7ff612340000)
    assert(api.pointer(bytes,8)==nil,'pointer below 64 KiB accepted')
    assert(api.u32(bytes,8)==1)
    assert(E.pointer_text(ffi,p)=='0x7FF612340000')
    short=true;local none,why,partial=api.read(at,16);assert(none==nil and why=='partial_read'and partial==15)
    assert(api.read(at,262145)==nil and api.read(nil,4)==nil)
end)
test('LLL lifecycle: refused start leaves no globals and cleanup stays idempotent',function()
    local definition=assert(loadstring(source,'@diverkit'))()
    assert(definition.live_lua_api==1 and definition.name=='DiverKit')
    assert(definition.version:match('^diverkit%-alpha8%.14%.31%-luajit%-27243501%-r%d+$'),definition.version)
    assert(type(definition.on_enable)=='function'and type(definition.on_update)=='function'and type(definition.on_disable)=='function')
    assert(rawget(_G,'CowboyBingusModLoader')==nil)
    local cleanups={}
    local ok,why=pcall(definition.on_enable,{on_cleanup=function(fn)cleanups[#cleanups+1]=fn end})
    assert(not ok and tostring(why):find('Loader unavailable',1,true),tostring(why))
    assert(rawget(_G,'CodexLoadouts')==nil and #cleanups==1)
    assert(definition.on_update()==nil and definition.on_disable()==true and cleanups[1]()==true)
    local other={}
    rawset(_G,'CodexLoadouts',other)
    ok,why=pcall(definition.on_enable,nil)
    assert(not ok and tostring(why):find('Another DiverKit instance',1,true),tostring(why))
    assert(rawget(_G,'CodexLoadouts')==other,'cleanup removed another instance');rawset(_G,'CodexLoadouts',nil)
    assert(rawget(_G,'update')==nil and rawget(_G,'shutdown')==nil,'process callbacks touched')
end)

io.write('{"pass":true,"checks":',#checks,',"names":[')
for i,name in ipairs(checks)do io.write(i>1 and ','or'',string.format('%q',name))end
io.write('],"vm":"',jit.version,'","native_calls":0,"game_writes":0}\n')
