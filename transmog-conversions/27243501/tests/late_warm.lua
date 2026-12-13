-- Functions the game had not run when the search for moved functions ran (8.0.1, 2026-12-12: compare_pair,
-- actor_set_body, offer_to_kit ... cold until the Armory opened) are looked for once they can be read, the way the
-- search does, instead of being concluded 'not found' at their old place.
-- luajit late_warm.lua foundation armory game.dll exe   (images of a build the symbols moved on: 27243501)
local foundation_path,armory_path,game_path,exe_path=...
local here=(arg[0]:match('^(.*)/[^/]*$') or '.')
local src=io.open(here..'/cold_pages.lua'):read('*a')
local cut=src:find('\nwarm_all%(%)\nlocal baseline')
assert(cut,'cold_pages.lua layout changed')
local chunk=assert(loadstring(src:sub(1,cut)..[[
return contract,set_cold,warm_all,function(dt)now=now+dt end,GAME,EXE]],'@cold_pages_head'))
local contract,set_cold,warm_all,tick,GAME,EXE=chunk(foundation_path,armory_path,game_path,'-',exe_path)

-- Warm: what moves and what the search adopts.
warm_all()
local warm=contract({})
local moved={}
for name,p in pairs(warm.proposals)do if p.state=='adopted'then moved[#moved+1]=name end end
table.sort(moved)
assert(#moved>0,'nothing moved on these images: use a build whose functions moved')

-- Cold: every moved function's old page and the pages around it, as in the game before the Armory opens.
for _,name in ipairs(moved)do
 local spec=warm.symbols[name].spec
 local base=(spec.module=='game'and GAME or EXE)
 local old=warm.symbols[name].relocate and warm.symbols[name].relocate.row[1] or nil
 set_cold(base+spec.rva-0x1000,0x3000)
end
local reports={}
local c=contract(reports)
local cold=0
for _,name in ipairs(moved)do if c.symbols[name].state=='cold'then cold=cold+1 end end
assert(cold>0,'no moved function was cold at the search')

-- The game runs the code: asked again, each is found where the warm search found it.
warm_all();tick(5)
local ok,bad=0,{}
-- A search may take a few asks (it reads its window a piece at a time); the game asks every frame.
for _=1,20 do for _,name in ipairs(moved)do c:address(name)end;tick(1.5)end
for _,name in ipairs(moved)do
 local address,why=c:address(name)
 local want=warm.symbols[name].address
 if address==want then ok=ok+1 else bad[#bad+1]=name..' '..tostring(address)..' '..tostring(why)end
end
local adopted=0
for _,line in ipairs(reports)do if line:find('game.symbol.adopted',1,true)then adopted=adopted+1 end end
print(string.format('{"moved":%d,"cold_at_search":%d,"found_later":%d,"adopted_reports":%d,"bad":[%s]}',#moved,cold,ok,adopted,
 #bad>0 and('"'..table.concat(bad,'","')..'"')or''))
assert(#bad==0,'not found after warming: '..table.concat(bad,'; '))
