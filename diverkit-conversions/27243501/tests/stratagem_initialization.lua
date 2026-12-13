local function slurp(p)local f=assert(io.open(p,'rb'));local s=f:read('*a');f:close();return s end
local s=slurp(arg[1]);local image=slurp(arg[2]);local stop=assert(s:find('local function port_stop()',1,true));local E=assert(loadstring(s:sub(1,stop-1)..'return {A=Apply,C=Compat,J=JSON}'))();local ffi=require('ffi')
-- 27243501 (r16): setter 0x18db6a0 (+0x4c0), UI caller 0x1491de0 (-0x10). The setter is never called to warm its page.
local B,R,U,K,L=0x100000000,0x18db6a0,0x1491de0,0x189cf80,0x189d050
-- The setter's page as the game holds it once run (26926980 bytes, unchanged in the guard and RET): cmp edx,4; jae ret.
local WARM={[R]=string.char(0x83,0xfa,4,0x0f,0x83,0xbc,0,0,0),[R+0xc5]=string.char(0xc3)}
local function u32(b,o)local a,c,d,e=b:byte(o+1,o+4);return a+c*256+d*65536+e*16777216 end
local function fixture()
 local f={page=1,caller_page=32,calls=0,valid=true,kind=0x40000,state=0x1000}
 local api={u32=u32,pointer=function(b,o)return ffi.cast('void *',u32(b,o)+u32(b,o+4)*4294967296) end}
 function api.read(at,n)local r=tonumber(ffi.cast('uintptr_t',at))-B;if r==U then return f.caller or image:sub(r+1,r+n) end; assert(r==R or r==R+0xc5);if f.page~=32 or f.missing then return nil end;if r==R and f.branch then return f.branch end;if r~=R and f.ending then return f.ending end;return WARM[r] end
 local stub=setmetatable({}, {__index=ffi})
 function stub.cast(k,at)
  if type(k)=='cdata' then return function(card,slot,id) assert(tonumber(ffi.cast('uintptr_t',at))==B+R and card==nil and slot==4 and id==0);f.calls=f.calls+1;f.page=32;if f.after then f.after() end end end
  return ffi.cast(k,at)
 end
 E.C.address=function(_,key)if key==K then return f.target or R elseif key==L then return R+0xd0 else return key end end
 E.C.resident=function(_,key)return (key~=K and key~=L) or (f.page==32 and not f.badproof)end
 E.C.verify=function()return f.valid end
 f.context={game=B,compat={image_size=0x356e000},native_write_accepted=true,ffi=stub,api=api,kernel={GetModuleHandleA=function()return ffi.cast('void *',B)end,VirtualQuery=function(at,out)
  local r=tonumber(ffi.cast('uintptr_t',at))-B;local w=ffi.cast('uint32_t *',out);ffi.cast('uint64_t *',out)[1]=f.alloc or B;w[8]=f.state;w[10]=f.kind;w[9]=r==U and f.caller_page or ((r==R or r==R+0xd0) and f.page or 32);return 48 end}}
 return f
end
local n=0
local function test(fn)fn();n=n+1 end
local function reject(edit)local f=fixture();edit(f);assert(not pcall(E.A.prepare_stratagem,f.context) and f.calls==0)end
-- Confirm the caller's rel32s from the actual capture independently of the Lua strings (the setter's own page is
-- cold in the 8.0.1 capture; DiverKit checks its guard and RET when the game has run it).
test(function()local function disp(pos)return u32(image,pos) end;assert(U+17+disp(U+13)==R and U+32+disp(U+28)==R+0xd0)end)
test(function()local f=fixture();assert(E.A.prepare_stratagem(f.context,true)==1 and f.calls==0 and not f.context.strat_init_attempted)end)
test(function()local f=fixture();local a=E.A.bind(f.context);assert(not pcall(a.require_ready,'stratagem') and f.calls==0 and f.page==1);f.page=32;a.require_ready('stratagem');a.require_ready('rebuild');assert(f.calls==0)end)
test(function()local f=fixture();local ok,why=pcall(E.A.prepare_stratagem,f.context);assert(not ok and tostring(why):find('not run by the game yet',1,true) and f.calls==0)end)
test(function()local f=fixture();f.page=32;f.context.compat.stamp=0;assert(E.A.prepare_stratagem(f.context)==32 and f.calls==0)end)
test(function()local f=fixture();f.page=32;local a=E.A.bind(f.context);a.require_ready('stratagem');a.require_ready('rebuild');assert(f.calls==0)end)
test(function()local f=fixture();local a=E.A.bind(f.context);a.require_ready('helmet');assert(f.calls==0)end)
for _,edit in ipairs({function(f)f.valid=false end,function(f)f.context.native_write_accepted=false end,function(f)f.context.compat.image_size=0 end,function(f)f.alloc=B+4096 end,function(f)f.target=R+1 end,function(f)f.kind=0x20000 end,function(f)f.state=0x2000 end,function(f)f.caller='bad' end,function(f)f.caller_page=1 end,function(f)f.page=0x40 end,function(f)f.page=32;f.branch='bad' end,function(f)f.page=32;f.ending='bad' end,function(f)f.page=32;f.missing=true end,function(f)f.context.strat_init_attempted=true end}) do test(function()reject(edit)end)end
print(E.J.encode({pass=true,checks=n,native_game_calls=0,game_writes=0}))
