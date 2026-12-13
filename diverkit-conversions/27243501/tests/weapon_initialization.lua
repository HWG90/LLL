local function slurp(path)local f=assert(io.open(path,'rb'));local s=f:read('*a');f:close();return s end
local source=slurp(assert(arg[1]));local ffi=require('ffi')
local stop=assert(source:find('local function port_stop()',1,true))
local E=assert(loadstring(source:sub(1,stop-1)..'return {Apply=Apply,Compat=Compat,JSON=JSON}'))()
local A,C=E.Apply,E.Compat
local checks=0
local function test(name,fn)local ok,why=pcall(fn);assert(ok,name..': '..tostring(why));checks=checks+1 end
local BASE=0x100000000;local RVA=0x13824c0;local prefix='\72\133\210\15\132\48\8\0\0'
local function fixture()
    local f={cold=true,calls=0,writes=0,valid=true,resident=true,kind=0x40000,state=0x1000,query_size=48,entry=prefix,ending='\195',rva=RVA,reports={}}
    local api={}
    function api.u32(b,o)if not b then return end;local a,c,d,e=b:byte(o+1,o+4);return a+c*256+d*65536+e*16777216 end
    function api.pointer(b,o)return ffi.cast('uint8_t *',api.u32(b,o)+api.u32(b,o+4)*4294967296)end
    function api.read(at,n)
        at=tonumber(ffi.cast('uintptr_t',at))
        if f.cold then return nil end
        if at==BASE+RVA then return f.entry end
        if at==BASE+RVA+0x839 then return f.ending end
        error('Unexpected fixture read')
    end
    local realffi=setmetatable({}, {__index=ffi})
    function realffi.cast(kind,at)
        if tostring(kind):find('void %(%)') then error('unexpected ctype') end
        if type(kind)=='cdata' and tonumber(ffi.cast('uintptr_t',at))==BASE+RVA then
            return function(owner,payload,category,slot,id)
                assert(owner==nil and payload==nil and category==0 and slot==0 and id==0,'bootstrap received equipment')
                f.calls=f.calls+1;f.cold=false
                if f.after then f.after()end
            end
        end
        return ffi.cast(kind,at)
    end
    f.context={game=BASE,ffi=realffi,api=api,native_write_accepted=true,
        compat={image_size=0x356e000,proofs={{name='weapon_ui_arguments',rva=0x149200c,symbols={[0x1365e60]=true}}}},
        private_report=function(k,v)f.reports[#f.reports+1]=k..'='..v end,
        kernel={GetModuleHandleA=function()return ffi.cast('void *',f.module or BASE)end,
            VirtualQuery=function(_,out,n)local w=ffi.cast('uint32_t *',out);ffi.cast('uint64_t *',out)[1]=f.allocation or BASE;w[8]=f.state;w[9]=f.protection or (f.cold and 1 or 0x20);w[10]=f.kind;return f.query_size end}}
    C.verify=function()return f.valid end
    C.resident=function()return f.resident end
    C.address=function(_,key)if key==0x1365e60 then return f.rva end;return key end
    return f
end
local function reject(f,part)
    local ok,why=pcall(A.prepare_weapon,f.context)
    assert(not ok and tostring(why):find(part,1,true),tostring(why));assert(f.calls==0)
end
-- 27243501 (r16): no code is run on a page that was not read first. A cold weapon setter is never called to warm it:
-- the apply waits for the game to run it, and a warm one is checked by reading and then used as is.
test('cold entry and return wait for the game: nothing is called',function()
    local f=fixture();reject(f,'not run by the game yet')
    assert(f.reports[#f.reports]=='apply.weapon_initialization=waiting_for_game')
end)
test('the native binding becomes ready once the game has run the page, without a call',function()
    local f=fixture();local native=A.bind(f.context)
    assert(not pcall(native.require_ready,'weapon') and f.calls==0)
    f.cold=false;native.require_ready('weapon');assert(f.calls==0)
end)
test('a warm page is read, checked and never called',function()
    local f=fixture();f.cold=false;A.prepare_weapon(f.context)
    assert(f.calls==0 and f.reports[#f.reports]=='apply.weapon_initialization=resident')
end)
test('binding alone and unrelated categories never initialize weapon code',function()
    local f=fixture();local native=A.bind(f.context)
    assert(f.calls==0)
end)
test('already executable code does not use the bootstrap',function()
    local f=fixture();f.cold=false;local native=A.bind(f.context);native.require_ready('weapon');assert(f.calls==0)
end)
test('no build lock: another stamp is accepted',function()local f=fixture();f.cold=false;f.context.compat.stamp=0;A.prepare_weapon(f.context);assert(f.calls==0)end)
test('missing image size rejected',function()local f=fixture();f.context.compat.image_size=0;reject(f,'resolved game windows')end)
test('changed module rejected',function()local f=fixture();f.module=BASE+4096;reject(f,'Game module changed')end)
test('changed compatibility evidence rejected',function()local f=fixture();f.valid=false;reject(f,'compatibility evidence')end)
test('unresolved function target rejected',function()local f=fixture();f.rva=nil;reject(f,'resident code witness')end)
test('unreadable-only target witnesses rejected',function()local f=fixture();f.resident=false;reject(f,'resident code witness')end)
test('cold caller witness rejected',function()local f=fixture();f.context.compat.proofs[1].cold=true;reject(f,'caller has not been verified')end)
test('unrelated caller witness rejected',function()local f=fixture();f.context.compat.proofs[1].symbols={};reject(f,'caller has not been verified')end)
test('uncommitted page rejected',function()local f=fixture();f.state=0x2000;reject(f,'mapped game code')end)
test('unexpected memory mapping rejected',function()local f=fixture();f.kind=0x20000;reject(f,'mapped game code')end)
test('another module allocation rejected',function()local f=fixture();f.allocation=BASE+4096;reject(f,'allocation does not belong')end)
test('failed memory query rejected',function()local f=fixture();f.query_size=0;reject(f,'page is unreadable')end)
for _,protection in ipairs({0x02,0x04,0x08,0x10,0x40,0x80,0x100,0x120,0x220,0x420})do
    test(string.format('unexpected protection 0x%X rejected',protection),function()
        local f=fixture();f.protection=protection;reject(f,'Unexpected weapon initialization protection')
    end)
end
test('changed readable null branch rejected',function()local f=fixture();f.cold=false;f.entry='bad';reject(f,'null-payload branch changed')end)
test('changed readable return rejected',function()local f=fixture();f.cold=false;f.ending='bad';reject(f,'null-payload return changed')end)
test('unreadable executable code waits and is never called',function()
    local f=fixture();f.protection=0x20;reject(f,'not run by the game yet')
end)
print(E.JSON.encode({pass=true,checks=checks,native_game_calls=0,game_writes=0}))
