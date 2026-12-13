-- Read-only: run the packaged LuaJIT DiverKit's prepare() (PE headers, the 130 code
-- windows, catalog checks) in the running game. No UI, no hooks, no globals, no writes,
-- no native calls beyond kernel32 reads; the deployed instance is left as it is.
local PACKAGE=os.getenv('DIVERKIT_SOURCE') or 'DiverKit/Addon/47f553e241c375a6.lua'  -- path to the package's Addon source
local file=assert(io.open(PACKAGE,'rb'));local text=file:read('*a');file:close()
local stop=assert(text:find('local function port_stop()',1,true),'lifecycle anchor missing')
local E=assert(loadstring(text:sub(1,stop-1)..'return {prepare=prepare,Compat=Compat}','@diverkit-resolve-readonly'))()
local lines={}
local log={write=function(_,s)lines[#lines+1]=s end,flush=function()end}
local co=coroutine.create(function()return E.prepare(log)end)
local ok,context,steps=true,nil,0
repeat ok,context=coroutine.resume(co);steps=steps+1 until not ok or coroutine.status(co)=='dead'
local out={(ok and'prepare ok'or('prepare error: '..tostring(context)))..' resumes='..steps}
if ok and context then
 out[#out+1]='verify='..tostring(E.Compat.verify(context))..' verify_resident='..tostring(E.Compat.verify(context,true))
end
out[#out+1]=table.concat(lines)
return table.concat(out,'\n')
