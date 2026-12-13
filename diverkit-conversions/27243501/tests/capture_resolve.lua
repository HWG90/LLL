-- Compat.resolve over a raw game.dll capture, with no spec bytes laid over it: every window is read
-- from the capture, and a code page the capture never reached is unreadable, as an undecrypted page
-- is in game. The capture's own ImageBase is the module address, so the pointer tables inside it
-- (stratagem names) resolve. Optionally the exe capture checks the title-atlas witness the same way.
-- 26251122 (2026-10-29): game.dll code did not move; .rdata moved by blocks, so 28 windows carry new
-- displacement bytes; the stratagem name table moved -0x320 with identical names.
-- 26568081 (2026-11-11): game.dll code moved by blocks (0, +0x160, +0x170); the name table moved +0x350 with
-- identical names. The image is the merged capture rebased to its preferred base (its ImageBase field).
-- 26926980 (Update 8.0.0): game.dll relinked; 127 windows placed again (r12). r13: the optional rows
-- paint_category_set, paint_catalog_items (vehicle skins) and weapon_mods_ui_select (slot switching) are placed too. The name table moved to 0x2211f50 and grew 154 -> 168
-- entries: every old name kept in order, 14 inserted, so enum hints move (EagleBomb stays 3).
-- No game, no native calls, no writes.
-- usage: luajit capture_resolve.lua <diverkit.lua> <game.dll capture> [<helldivers2.exe capture>]
local source_path,image_path,exe_path=assert(arg[1],'source path'),assert(arg[2],'game.dll capture path'),arg[3]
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
local E=assert(loadstring(source:sub(1,stop-1)..'return {Compat=Compat,Apply=Apply,Model=Model,Icons=Icons,JSON=JSON,COMPAT_SPEC=COMPAT_SPEC}','@diverkit-export'))()
local Compat,SPEC=E.Compat,E.COMPAT_SPEC

local function u16(s,o)return s:byte(o+1)+s:byte(o+2)*256 end
local function u32(s,o)local a,b,c,d=s:byte(o+1,o+4);return a+b*256+c*65536+d*16777216 end
local function u64(s,o)return u32(s,o)+u32(s,o+4)*4294967296 end
local function pe(image)
    local at=u32(image,60);local count,optional=u16(image,at+6),u16(image,at+20)
    local sections={}
    for i=0,count-1 do
        local h=at+24+optional+i*40
        sections[#sections+1]={rva=u32(image,h+12),size=u32(image,h+8),execute=math.floor(u32(image,h+36)/0x20000000)%2==1}
    end
    return {stamp=u32(image,at+8),base=u64(image,at+48),sections=sections}
end

local function memory(image)
    local info=pe(image);local m={image=image,base=info.base,stamp=info.stamp,unreadable={}}
    local zero=string.rep('\0',4096)
    local function executable(rva)
        for _,s in ipairs(info.sections)do if s.execute and rva>=s.rva and rva<s.rva+s.size then return true end end
    end
    m.api={}
    function m.api.read(address,size)
        local rva=address-m.base
        if rva<0 or size<1 or rva+size>#m.image then return nil end
        for page=rva-rva%4096,rva+size-1,4096 do
            if executable(page) and m.image:sub(page+1,page+4096)==zero then m.unreadable[page]=true;return nil end
        end
        return m.image:sub(rva+1,rva+size)
    end
    function m.api.u32(bytes,offset)
        if not bytes or offset<0 or offset+4>#bytes then return nil end
        return u32(bytes,offset)
    end
    function m.api.pointer(bytes,offset)
        offset=offset or 0
        if not bytes or offset<0 or offset+8>#bytes then return nil end
        local v=u64(bytes,offset)
        if v<0x10000 or v>=0x800000000000 then return nil end
        return v
    end
    return m
end

local image=slurp(image_path)
local m=memory(image)
local function context()
    return {api=m.api,game=m.base,ffi=ffi,private_override=false,private_report=function()end}
end

test('no build lock: another game.dll stamp resolves the same windows',function()
    local h=u32(image,60)+8
    local other=memory(image:sub(1,h)..string.char((image:byte(h+1)+1)%256)..image:sub(h+2,-1))
    assert(other.stamp~=m.stamp)
    local layout=Compat.resolve({api=other.api,game=other.base,ffi=ffi,private_override=false},function()end)
    assert(layout and #layout.proofs>0)
end)

local resolved,log
local ICON_A,ICON_B=0x2220f70,0x2220fa0   -- 27243501: icon colour table +0x40 (same 0x60 bytes)
test('the raw capture resolves through its own immutable windows',function()
    local c=context();log={}
    local layout=Compat.resolve(c,function(k,v)log[k]=v end)
    assert(log['compat.status']=='resolved' and log['compat.resolution']=='current_immutable_windows',tostring(log['compat.resolution']))
    -- Only windows on pages the capture never reached are deferred.
    local cold={};for _,p in ipairs(layout.proofs)do if p.cold then cold[#cold+1]=p.name end end
    assert(table.concat(cold,',')==(log['compat.not_loaded_yet'] or ''))
    -- 27243501: the capture holds only the pages the game had run; each deferred window sits on one it never reached.
    for _,p in ipairs(layout.proofs)do if p.cold then assert(m.api.read(m.base+p.rva,#p.bytes)==nil,p.name)end end
    COLD_COUNT=#cold
    assert(log['compat.optional_missing']==nil,tostring(log['compat.optional_missing']))
    for _,p in ipairs(layout.proofs)do
        if not p.cold then assert(m.api.read(m.base+p.rva,#p.bytes)==p.bytes,p.name)end
    end
    assert(layout.stratagem_count==168 and layout.title_count==62 and layout.card_count==95 and layout.booster_count==24
        and layout.pose_count==26 and layout.emote_count==30 and layout.voice_count==4,'catalog counts changed')
    assert(Compat.verify(c))
    resolved=c
end)

test('a cold window that warms with other displacements relocates in place; other fixed bytes still refuse',function()
    local c=context();local layout=Compat.resolve(c,function()end)
    local warm={};for _,p in ipairs(layout.proofs)do if not p.cold then for k in pairs(p.symbols)do warm[k]=true end end end
    local s;for _,p in ipairs(layout.proofs)do if p.cold and p.spec then
        for _,e in ipairs(p.spec.extracts)do if e.kind=='relative' and e.size==4 and e.symbol~=nil and e.symbol~=E.JSON.null and not warm[e.symbol] and p.mask:byte(e.offset+1)==0 then s=s or {p,e} end end
    end end
    assert(s,'no cold window with a masked rel32')
    local p,e=s[1],s[2]
    local function with(bytes,at,new)return bytes:sub(1,at)..new..bytes:sub(at+#new+1)end
    local old=Compat.address(c,e.symbol)
    local moved=with(p.bytes,e.offset,string.char(0x10,0,0,0))
    local want=p.rva+e['end']+0x10
    if want>=layout.image_size then return end
    local saved=c.api.read
    c.api.read=function(a,n)if a==c.game+p.rva and n==#p.bytes then return moved end return saved(a,n)end
    local fixed;for i=1,#p.bytes do if p.mask:byte(i)~=0 then fixed=i break end end
    assert(Compat.verify(c),'warmed window not accepted')
    assert(not p.cold and Compat.address(c,e.symbol)==want and want~=old,string.format('%s %x %x',p.name,Compat.address(c,e.symbol),want))
    c.api.read=saved
    local c2=context();local l2=Compat.resolve(c2,function()end)
    for _,q in ipairs(l2.proofs)do if q.name==p.name then
        local bad=with(q.bytes,fixed-1,string.char((q.bytes:byte(fixed)+1)%256))
        c2.api.read=function(a,n)if a==c2.game+q.rva and n==#q.bytes then return bad end return saved(a,n)end
        assert(not Compat.verify(c2,true),'fixed byte change accepted')
        c2.api.read=saved
    end end
end)

test('every native DiverKit calls resolves to its 27243501 RVA (26926980 map moved by the shift runs), vehicle_skins to the per-category setter',function()
    -- From builds/26926980/maps/diverkit/symbols.json (26568081 -> 26926980): these RVAs must come out of this image.
    local expected={[0x1455a00]=0x1478b70,[0x18e1f20]=0x19206c0,[0x1035130]=0xf87320,[0x1365e60]=0x13824b0,
        [0x8760b0]=0x8c5fa0,[0x875cd0]=0x8c5bc0,[0x875ec0]=0x8c5db0,[0x189cf80]=0x18db6a0,[0x189d050]=0x18db770,
        [0x136fb90]=0x138e4f0,[0x1751280]=0x1770e50,[0x189c6b0]=0x18dadf0,[0x18989e0]=0x18d7010,[0x877060]=0x8c6f50,
        [0x876ed0]=0x8c6dc0,[0x1266140]=0x127a0e0,[0x875800]=0x8c56f0,[0x875110]=0x8c5000,[0x875270]=0x8c5160,
        [0x1893c70]=0x18d2300,[0xbe5eb0]=0xc64920,[0x874f80]=0x8c4e70,[0x876a50]=0x8c6940,
        [0x8762a0]=0x8c6190,[0x72faa0]=0x72faa0,[0x11cd81d]=0x11cd81d,[0x19ff98b]=0x1a411c6}
    local missing={}
    for key,rva in pairs(expected)do
        local ok,at=pcall(Compat.address,resolved,key)
        if not ok then missing[#missing+1]=string.format('%x unresolved',key)
        elseif at~=rva then missing[#missing+1]=string.format('%x -> %x, the map says %x',key,at,rva)end
    end
    table.sort(missing);assert(#missing==0,table.concat(missing,'; '))
    assert(not pcall(Compat.address,resolved,0x6ee790),'the 26568081 batch setter key resolved on 8.0.1')
    for _,name in ipairs({'paint_category_set','paint_catalog_items','weapon_mods_ui_select'})do
        assert(not Compat.missing(resolved,name),name)
    end
end)

test('.rdata that moved resolves by content: stratagem names, icon colours',function()
    -- 27243501: the name table moved +0x370 (0x2211f50 -> 0x22122c0, read from the capture's own code).
    assert(Compat.address(resolved,0x21d4dd0)==0x22122c0,string.format('%x',Compat.address(resolved,0x21d4dd0)))
    assert(Compat.address(resolved,0x21e89b0)==ICON_A and Compat.address(resolved,0x21e89e0)==ICON_B,
        string.format('icon colours %x %x',Compat.address(resolved,0x21e89b0),Compat.address(resolved,0x21e89e0)))
    local seen,count={},0
    for enum=1,resolved.compat.stratagem_count-1 do
        local name=assert(Compat.stratagem_name(resolved,enum),'no name for '..enum)
        assert(not seen[name],'duplicate '..name);seen[name]=enum;count=count+1
    end
    assert(count==167)
    assert(seen.EagleBomb==3 and seen.AutomaticCannon==27 and seen.OrbitalNapalmBarrage==117 and seen.OrbitalStrike==151)
end)

test('a preset saved on 26088801 is accepted and its stratagems remap by name',function()
    local J,M=E.JSON,E.Model
    local s={schema_version=4,source_version='pe_1792524381',stratagems=J.array(),primary_mod_slot=1}
    for i,k in ipairs(M.fields)do s[k]=string.format('0x%08X',0x10000+i)end
    s.title='0x4D9331BC';s.player_card='0x5BDC31E8';s.booster='0x4233BB28'
    s.vehicle_skins=J.array();for i=1,12 do s.vehicle_skins[i]='0x00000000'end
    -- Deliberately wrong enum hints: the name decides.
    for i,k in ipairs({'OrbitalStrike','EagleBomb','OrbitalNapalmBarrage','AutomaticCannon'})do s.stratagems[i]={slot=i,key=k,enum=i+1}end
    M.validate_snapshot(J.decode(J.encode(s)))
    local out=Compat.remap(resolved,s,M)
    assert(out.stratagems[1].enum==151 and out.stratagems[2].enum==3 and out.stratagems[3].enum==117 and out.stratagems[4].enum==27)
    assert(out.source_version=='pe_1792524381','source version is carried, not checked')
    s.stratagems[1].key='NoSuchStratagem'
    local ok,why=pcall(Compat.remap,resolved,s,M)
    assert(not ok and tostring(why):find('Stratagem missing from this game: NoSuchStratagem',1,true),tostring(why))
end)

test('thumbnail probe (read-only) resolves over the capture; thumb_uv is optional with no place',function()
    local a=assert(source:find('local SPEC=JSON.decode([====[[{"name":"reward_label"',1,true),'thumbnail SPEC')
    local b=assert(source:find('local Native=(function()',a,true),'thumbnail probe end')
    local f=assert(loadstring(source:sub(a,b-1)..'return Probe,SPEC','@diverkit-probe'))
    setfenv(f,setmetatable({JSON=E.JSON},{__index=_G}))
    local Probe,TS=f()
    local optional=0
    for _,p in ipairs(TS)do if p.optional then optional=optional+1;assert(p.name=='thumb_uv' and p.current_rva==nil)end end
    assert(optional==1)
    local r=Probe.resolve(m.api.read,m.base)
    assert(r.stamp==m.stamp and r.targets.thumbnail and r.codes.thumb_uv==nil and #r.proofs==#TS-1)
    for _,p in ipairs(r.proofs)do assert(p.rva==p.spec.current_rva,p.spec.name)end
end)

if exe_path then
    test('title atlas query witness matches the exe capture at its gui+0x348 slot',function()
        local exe=memory(slurp(exe_path))
        local ROOT,GUI=0x300000000,0x310000000
        local function q(v)local b=ffi.new('uint64_t[1]',v);return ffi.string(b,8)end
        local fake={[ROOT+0xd0]=q(GUI)}
        local text=assert(source:match('address==module%+(0x%x+)\n'),'atlas rva');fake[GUI+0x348]=q(exe.base+tonumber(text))
        local root_at=m.base+Compat.address(resolved,0x3326308);fake[root_at]=q(ROOT)
        local api={u32=m.api.u32,pointer=m.api.pointer}
        function api.read(address,size)
            if fake[address] and size==8 then return fake[address]end
            if address>=exe.base and address<exe.base+#exe.image then return exe.api.read(address,size)end
            return m.api.read(address,size)
        end
        local c={api=api,game=m.base,ffi=ffi,compat=resolved.compat,
            kernel={GetModuleHandleA=function()return ffi.cast('void *',exe.base)end,
                VirtualQuery=function(_,region,size)local w=ffi.cast('uint32_t *',region);w[8]=0x1000;w[9]=0x20;return size end}}
        local query=assert(E.Icons.atlas_resolver(c),'atlas resolver unavailable')
        assert(type(query)=='function')
    end)
end

io.write('{"pass":true,"checks":',#checks,',"names":[')
for i,name in ipairs(checks)do io.write(i>1 and ','or'',string.format('%q',name))end
io.write('],"stamp":"',string.format('0x%x',m.stamp),'","unreadable_pages":',(function()local n=0;for _ in pairs(m.unreadable)do n=n+1 end;return n end)(),
    ',"native_calls":0,"game_writes":0}\n')
