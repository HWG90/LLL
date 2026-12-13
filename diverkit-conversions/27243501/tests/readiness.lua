-- Real binding, preflight and apply controller, with an in-memory equipment
-- catalog and stand-ins for unrelated ownership/character/attachment services.
local function slurp(path)local f=assert(io.open(path,'rb'));local s=f:read('*a');f:close();return s end
local source=slurp(assert(arg[1]));local ffi=require('ffi')
local stop=assert(source:find('local function port_stop()',1,true))
local E=assert(loadstring(source:sub(1,stop-1)..'return {Apply=Apply,Compat=Compat,Model=Model,JSON=JSON,WeaponMods=WeaponMods,Extras=Extras,Character=Character,VehicleSkins=VehicleSkins}'))()
local A,C,M,J=E.Apply,E.Compat,E.Model,E.JSON
local checks=0
local function test(name,fn)local ok,why=pcall(fn);assert(ok,name..': '..tostring(why));checks=checks+1 end
local base,payload,inventory,card=0x100000,0x200000,0x300000,0x400000
local cells,calls={},{}
local function u32(n)return ffi.string(ffi.new('uint32_t[1]',n),4)end
local function addr(p)return tonumber(ffi.cast('uintptr_t',p))end
local initialized=0
local api={read=function(at,n)return cells[addr(at)] or string.rep('\0',n)end,
    u32=function(b,o)if not b then return end;local a,c,d,e=b:byte(o+1,o+4);return a+256*c+65536*d+16777216*e end,
    pointer=function(b,o)if o==8 then return ffi.cast('uint64_t *',b)[1] end;return inventory end}
local blocked='weapon';local evidence=true
C.verify=function()return evidence end;C.address=function(_,r)return r==0x1365e60 and 0x13824c0 or r end;C.resident=function()return true end
local refs={weapon=0x13824c0,commit=0x1751280,refresh=0x189c6b0,weapon_mod_slot=0x1035130}
local fakeffi=setmetatable({}, {__index=ffi})
function fakeffi.cast(kind,at)
    if type(kind)=='cdata' then
        for _,name in ipairs({'weapon','weapon_mod_slot','commit'})do
            if addr(at)==base+refs[name] then return function(_,value,_,_,id)
                if name=='weapon' and value==nil then
                    initialized=initialized+1;blocked=nil
                    return
                end
                calls[name]=(calls[name]or 0)+1
                if name=='weapon'then cells[payload+0x60]=u32(id)end
                return true
            end end
        end
    end
    return ffi.cast(kind,at)
end
local context={api=api,ffi=fakeffi,game=base,native_write_accepted=true,kernel={
    GetModuleHandleA=function()return ffi.cast('void *',base)end,
    VirtualQuery=function(at,out,size)local w=ffi.cast('uint32_t *',out);ffi.cast('uint64_t *',out)[1]=base;w[8]=0x1000;w[9]=blocked and addr(at)==base+refs[blocked] and 1 or 0x20;w[10]=0x40000;return size end}}
local current={schema_version=4,source_version='fixture',stratagems=J.array()}
for i,name in ipairs(M.fields)do current[name]=string.format('0x%08X',i)end
current.title='0x00000000';current.player_card='0x00000000';current.booster='0x00000000'
for i=1,4 do current.stratagems[i]={slot=i,enum=0,key=J.null}end
local target=M.copy_snapshot(current);target.pistol='0x00000099'
local fields={primary=true,pistol=true}
cells[payload]=u32(tonumber(current.primary:sub(3),16))
cells[payload+0x60]=u32(tonumber(current.pistol:sub(3),16))
cells[inventory+0x1cf8+4]=u32(1);cells[inventory+0x1cd4+4]=u32(1)
cells[inventory+32]=u32(tonumber(current.primary:sub(3),16))
cells[inventory+0x1cf8+12]=u32(1);cells[inventory+0x1cd4+12]=u32(2)
cells[inventory+64]=u32(0x99);cells[card+0x1ee11]='\1'
A.session=function()return 'same',{payload=payload,card=card,owner=0x500000}end
A.ownership=function()return function()end end
E.WeaponMods.preflight=function()return {switch=true,rebuild=false}end
E.WeaponMods.check=function()end
E.WeaponMods.apply=function(_,native,plan,check,changed)check();changed('primary_modifications');native.weapon_mod_slot()end
E.Character.preflight=function()end;E.Character.apply=function()end
E.Extras.preflight=function()end;E.Extras.apply=function()end
E.VehicleSkins.preflight=function()end
A.refresh_card=function()calls.refresh=(calls.refresh or 0)+1 end
local real_bind=A.bind
A.bind=function(c)
    local native=real_bind(c)
    for _,name in ipairs({'weapon','weapon_mod_slot','commit'})do
        if type(native[name])=='cdata' then native[name]=function(_,_,_,_,id)
            calls[name]=(calls[name]or 0)+1
            if name=='weapon'then cells[payload+0x60]=u32(id)end
            return true
        end end
    end
    return native
end
local reports={}
local controller=A.new(context,function()return current end,function(k,v)reports[k]=v end)
-- r16: start() queues; poll() runs it over three frames (target, preflight, changes). Drive it to the end, frame by
-- frame, and return what the synchronous start returned before; also check no frame did two stages.
local function start(c,t,now,f)
    local ok,why=c:start(t,now,f);if not ok then return ok,why end
    local frames=0
    while c.starting do
        frames=frames+1;assert(frames<=3,'start took more than three frames')
        local message=c:poll(now+frames)
        if message then return false,message end
    end
    return true,'Applying preset...'
end
test('an unverified bootstrap context rejects before changing primary modifications or equipment',function()
    local ok,why=start(controller,target,100,fields)
    assert(not ok and why:find('Weapon initialization requires the resolved game windows',1,true),why)
    assert(not controller.busy and next(calls)==nil)
    assert(reports['apply.operations']==0 and reports['apply.result']=='rejected')
    assert(api.u32(cells[payload+0x60],0)==tonumber(current.pistol:sub(3),16))
end)
test('a later apply rebinds after manual selection has made the weapon routine executable',function()
    blocked=nil;reports={}
    local ok,why=start(controller,target,200,fields);assert(ok,why)
    assert(controller.busy and calls.weapon==1 and calls.weapon_mod_slot==1 and calls.commit==1)
    assert(api.u32(cells[payload+0x60],0)==0x99)
end)
test('cold commit rejects the complete transaction before writes',function()
    blocked='commit';calls={};cells[payload+0x60]=u32(tonumber(current.pistol:sub(3),16))
    controller:cancel('fixture');local ok,why=start(controller,target,300,fields)
    assert(not ok and why:find('commit is not loaded yet',1,true),why);assert(next(calls)==nil)
end)
-- 27243501 (r16): DiverKit never runs the weapon setter to warm its page. A cold page rejects the apply before any
-- write and nothing is called; once the game has run the page itself, the next apply completes.
test('verified cold-start apply waits for the game to run the weapon page, then completes the normal transaction',function()
    blocked='weapon';calls={};cells[payload+0x60]=u32(tonumber(current.pistol:sub(3),16))
    context.compat={image_size=0x356e000,proofs={{name='weapon_ui_arguments',rva=0x149200c,symbols={[0x1365e60]=true}}}}
    cells[base+refs.weapon]='\72\133\210\15\132\48\8\0\0';cells[base+refs.weapon+0x839]='\195'
    controller:cancel('fixture')
    local before=initialized
    local ok,why=start(controller,target,400,fields)
    assert(not ok and why:find('not run by the game yet',1,true),why)
    assert(initialized==before and next(calls)==nil,'a cold setter was called')
    blocked=nil;controller:cancel('fixture');context.weapon_init_attempted=nil
    ok,why=start(controller,target,401,fields);assert(ok,why)
    assert(calls.weapon==1 and calls.weapon_mod_slot==1 and calls.commit==1)
    assert(controller.busy and api.u32(cells[payload+0x60],0)==0x99)
end)
test('excluded or unchanged weapons do not require a cold weapon routine',function()
    blocked='weapon';local native=real_bind(context)
    A.require_ready(context,native,{weapons={},gear={},info={card=card}})
end)
test('changed native compatibility evidence is still rejected',function()
    evidence=false;local ok,why=pcall(real_bind,context);evidence=true
    assert(not ok and why:find('Game compatibility evidence changed',1,true),why)
end)
test('all planned setter categories and deferred operations are checked',function()
    local seen={};local native={require_ready=function(name)seen[name]=true end}
    cells[card+0x1ee11]='\0';cells[card+0x1b818]=u32(1)
    A.require_ready(context,native,{weapons={{}},gear={{spec={name='helmet'}}},info={card=card},
        weapon_mods={switch=true},stratagem_changed=true,character={changes={{name='body_type'},{name='voice_pack',entry={id='random'}}}},
        extras={changes={{name='booster'},{name='title'}}},skins={changed=true}})
    for _,name in ipairs({'weapon','weapon_mod_slot','helmet','stratagem','rebuild','body_type','booster','booster_notify','booster_icon','title','vehicle_skins','commit','refresh','equipment_icons'})do assert(seen[name],name)end
    assert(not seen.voice_pack,'random voice uses flags, not the voice setter')
end)

local transmog=slurp(assert(arg[2]))
local first=assert(transmog:find('    local ran,accepted,message=pcall(original_start,instance,snapshot,now,others)',1,true))
local last=assert(transmog:find("    state.stage='equipment'",first,true))
local forward=assert(loadstring('return function(original_start,stop) local instance,snapshot,now,others={}, {}, 1, {}\n'..transmog:sub(first,last-1)..'end'))()
for _,message in ipairs({'Cannot apply: Weapon selection is not ready','Apply incomplete: changed after first write'})do
    test('Transmog preserves the original result: '..message,function()
        local cancelled=0
        local ok,why=forward(function()return false,message end,function(value)cancelled=cancelled+1;return value end)
        assert(not ok and why==message and cancelled==1,why)
    end)
end
test('unexpected DiverKit errors still cancel the prepared Transmog operation',function()
    local ok,why=forward(function()error('fixture',0)end,function(value)return value end)
    assert(not ok and why=='Apply incomplete: fixture',why)
end)
print(J.encode({pass=true,checks=checks,native_game_calls=0,game_writes=0}))
