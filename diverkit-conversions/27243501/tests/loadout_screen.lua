-- Screen.identity on a synthetic build-26088801 mission loadout screen.
-- 2026-10-28: deployed with the cold-page fix, DiverKit never showed its loadout panel
-- (no panel.visible in any DiverKit.log) while the Armory panel worked. The cards had
-- moved: game+1307fea writes card+0x1edf0 at owner+i*0x1ee18+0x728a8, so card 0 is at
-- owner+0x53ab8, not the 0x53a78 the CFFI port kept. Globals come from Compat.resolve
-- over the captured game.dll image; the heap is fake. No game, no native calls, no writes.
-- 26251122: the card writer at game+1307fea is byte-identical; run over the 26251122 capture.
-- 26568081: the same writer, moved +0x160 (game+130814a); run over the 26568081 image.
-- 26926980: the writer is game+1493b69 and writes [owner+i*0x1ee18+0x72988]: card 0 is at owner+0x53b98
-- (+0xe0). The loadout bucket is manager+0x65e8 (kind 0xe8), the local slot owner+0x28f0, the transition
-- byte owner+0x2928, the selector byte owner+0x278100, records 0xa38 apart with the peer at +0xa40.
-- usage: luajit loadout_screen.lua <diverkit.lua> <game.dll capture of the build the spec names>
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
local E=assert(loadstring(source:sub(1,stop-1)..'return {Compat=Compat,Screen=Screen,CURRENT=CURRENT,COMPAT_SPEC=COMPAT_SPEC}','@diverkit-export'))()
local Compat,Screen=E.Compat,E.Screen

local function unhex(s)return(s:gsub('..',function(v)return string.char(tonumber(v,16))end))end
local image=slurp(image_path)
do  -- the verified spec windows over the capture, as in cold_pages.lua
    local buffer=ffi.new('uint8_t[?]',#image);ffi.copy(buffer,image,#image)
    for _,p in ipairs(E.COMPAT_SPEC.patterns)do if p.current_rva then local b=unhex(p.hex);ffi.copy(buffer+p.current_rva,b,#b)end end
    image=ffi.string(buffer,#image)
end

local GAME=0x7ff6a0000000
local MANAGER,SESSION,OWNER=0x200000000,0x210000000,0x220000000
local regions,globals={},{}
local function region(base,size)local r={base=base,size=size,buf=ffi.new('uint8_t[?]',size)};regions[#regions+1]=r;return r end
local function at(address)
    for _,r in ipairs(regions)do if address>=r.base and address<r.base+r.size then return r.buf+(address-r.base)end end
    error(string.format('unmapped 0x%x',address))
end
local function put(address,ctype,value)ffi.cast(ctype..' *',at(address))[0]=value end
local api={}
function api.read(address,size)
    local rva=address-GAME
    if rva>=0 and rva+size<=#image then
        local g=globals[rva];if g and size==8 then return g end
        return image:sub(rva+1,rva+size)
    end
    for _,r in ipairs(regions)do
        if address>=r.base and address+size<=r.base+r.size then return ffi.string(r.buf+(address-r.base),size)end
    end
end
function api.u32(bytes,offset)
    if not bytes or offset<0 or offset+4>#bytes then return nil end
    local a,b,c,d=bytes:byte(offset+1,offset+4);return a+b*256+c*65536+d*16777216
end
function api.pointer(bytes,offset)
    offset=offset or 0
    if not bytes or offset<0 or offset+8>#bytes then return nil end
    local v=ffi.new('uint64_t[1]');ffi.copy(v,ffi.cast('const uint8_t *',bytes)+offset,8)
    if v[0]<0x10000 or v[0]>=0x800000000000ULL then return nil end
    return tonumber(v[0])
end
local context={api=api,game=GAME,ffi=ffi,private_override=false}
Compat.resolve(context,function()end)
local function pointer_bytes(v)local b=ffi.new('uint64_t[1]',v);return ffi.string(b,8)end
globals[Compat.address(context,E.CURRENT.manager)]=pointer_bytes(MANAGER)
globals[Compat.address(context,E.CURRENT.session)]=pointer_bytes(SESSION)

-- One mission loadout screen: local player in slot 1, their card third in the array.
local SLOT,CARD_INDEX,PEER=1,2,0x0110000100abcdef
region(MANAGER,0x6700);region(SESSION,0xb400);region(OWNER,0x278110)
put(MANAGER+0x65e8,'uint32_t',1);put(MANAGER+0x65f0,'uint64_t',OWNER);put(MANAGER+0x65f8,'uint32_t',0xe8)
put(SESSION+0xb398,'uint64_t',PEER)
put(OWNER+8,'uint32_t',1);put(OWNER+0x28f0,'uint32_t',SLOT);put(OWNER+SLOT*0xa38+0xa40,'uint64_t',PEER)
local CARD=OWNER+0x53b98+CARD_INDEX*0x1ee18
put(CARD+0x1edf0,'uint64_t',OWNER+SLOT*0xa38+0x10);put(CARD+0x1edfc,'uint32_t',SLOT)
local W=CARD+0x1b820
put(W,'uint32_t',0x10)
for offset,value in pairs({[84]=1,[100]=1,[140]=1,[148]=96,[156]=540,[36]=420,[40]=64})do put(W+offset,'float',value)end

test('no card lookup still uses an old base',function()
    assert(not source:find('0x53a78',1,true),'owner+0x53a78 left in')
    local _,old=source:gsub('owner%+0x53ab8%+%w+%*0x1ee18','');assert(old==0,old)
    local _,n=source:gsub('owner%+0x53b98%+%w+%*0x1ee18','');assert(n==2,n)
end)
test('mission loadout screen is recognised at owner+0x53b98',function()
    local token,box,detail=Screen.identity(context)
    assert(token,'loadout screen not recognised')
    assert(detail.card==CARD and detail.slot==SLOT and detail.owner==OWNER)
    assert(box.x==96 and box.y==540 and box.w==420 and box.h==64)
end)
test('other screens and transitions stay hidden',function()
    put(OWNER+8,'uint32_t',0);assert(Screen.identity(context)==nil,'landing map shown');put(OWNER+8,'uint32_t',1)
    put(OWNER+0x2928,'uint8_t',1);assert(Screen.identity(context)==nil,'transition shown');put(OWNER+0x2928,'uint8_t',0)
    put(OWNER+0x278100,'uint8_t',1);assert(Screen.identity(context)==nil,'selector shown');put(OWNER+0x278100,'uint8_t',0)
    put(W,'uint32_t',0);assert(Screen.identity(context)==nil,'hidden toggle shown');put(W,'uint32_t',0x10)
    put(CARD+0x1edfc,'uint32_t',SLOT+1);assert(Screen.identity(context)==nil,'other player card shown');put(CARD+0x1edfc,'uint32_t',SLOT)
    assert(Screen.identity(context))
end)

io.write('{"pass":true,"checks":',#checks,',"names":[')
for i,name in ipairs(checks)do io.write(i>1 and ','or'',string.format('%q',name))end
io.write('],"card_base":"owner+0x53b98","native_calls":0,"game_writes":0}\n')
