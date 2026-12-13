-- The game contract over another build's images: which symbols are proven in place, adopted after the
-- search (moved), cold, or missing. luajit heal_report.lua foundation armory game.dll exe
local foundation_path,armory_path,game_path,exe_path=...
local here=(arg[0]:match('^(.*)/[^/]*$') or '.')
-- Reuse cold_pages.lua's loader and process up to the contract, without its checks.
local src=io.open(here..'/cold_pages.lua'):read('*a')
local cut=src:find('\nwarm_all%(%)\nlocal baseline')
assert(cut,'cold_pages.lua layout changed')
local chunk=assert(loadstring(src:sub(1,cut)..'\nreturn contract,tables',"@cold_pages_head"))
local contract=chunk(foundation_path,armory_path,game_path,'-',exe_path)
local reports={}
local c=contract(reports)
local tally,adopted,missing={},{},{}
for name,s in pairs(c.symbols)do
 local state=s.state
 if c.proposals[name]and c.proposals[name].state=='adopted'then state='adopted';adopted[#adopted+1]=name..' -> '..string.format('0x%x',s.spec.rva)end
 if state=='missing'then missing[#missing+1]=name..': '..tostring(s.reason)end
 tally[state]=(tally[state]or 0)+1
end
table.sort(adopted);table.sort(missing)
local caps={}
for name,entry in pairs(c.capabilities)do caps[#caps+1]=name..'='..entry.state..(entry.reason and(' ('..entry.reason..')')or'')end
table.sort(caps)
for name,p in pairs(c.proposals)do print("proposal",name,p.state,p.reason or (p.rva and string.format("0x%x",p.rva)) or "")end
for k,v in pairs(tally)do print('state',k,v)end
for _,line in ipairs(adopted)do print('adopted',line)end
for _,line in ipairs(missing)do print('missing',line)end
for _,line in ipairs(caps)do print('capability',line)end
