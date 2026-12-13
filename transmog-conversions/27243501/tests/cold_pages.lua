-- Cold code pages, offline, in stock LuaJIT.
--
-- Build 26088801 keeps code the game has not run yet unreadable: a read that
-- touches such a page fails as a whole. These cases run the port's own
-- GameContract, Adapter and NativeGrid over the captured current images, with
-- chosen pages failing to read the way they do in the game, and check that
-- cold code is waited for, never concluded gone, and found once it can be read.
--
-- usage: luajit cold_pages.lua <foundation.lua> <armory.lua> <game.dll image>
--        <live .text overlay | -> <exe image>
-- The images must be of the build the sources' symbol tables name: 26088801
-- is evidence/game-26088801.dll with transmog-live-text.bin over it; 26251122
-- is evidence/game-26251122.dll, a merged live capture that already holds its
-- decrypted .text, so its overlay is `-` (none). 26568081 and 26926980 are the
-- update workspace's runtime/images (merged live captures, overlay `-`).
-- A code page no capture session held is all zeros in such an image. Here it
-- reads the way it does in the game before its code has run: not at all. A
-- witness on such a page cannot be proven by this fixture; the result names it
-- in `not_captured` (26926980: the two create_render_target witnesses on exe
-- page 0x3db000).
-- Read-only. No game process, no native calls. Prints one JSON line.
local foundation_path,armory_path,game_path,text_path,exe_path=...
assert(exe_path,'usage: luajit cold_pages.lua foundation armory game.dll text exe')

local function slurp(path)local f=assert(io.open(path,'rb'));local s=f:read('*a');f:close();return s end
local sources={slurp(foundation_path),slurp(armory_path)}

-- The bundle's modules by name, loaded as globals the way the bundle's locals
-- see each other.
local function load_module(name)
 for _,text in ipairs(sources)do
  local head='local '..name..' = (function()'
  local a=text:find(head,1,true)
  if a then
   local b=assert(text:find('\nend)()',a,true),'module end not found: '..name)
   local code='return (function()'..text:sub(a+#head,b+#'\nend)()'-1)
   local chunk=assert(loadstring(code,'@'..name))
   local value=chunk();rawset(_G,name,value);return value
  end
 end
 error('module not in the bundle: '..name)
end

-- A controllable clock: the modules time-slice and rate-limit by os.clock().
local now=0
os.clock=function()return now end

-- Memory: the captured game.dll with the live .text over it, and the exe.
local game_image=slurp(game_path)
local text=text_path=='-'and''or slurp(text_path)
game_image=game_image:sub(1,0x1000)..text..game_image:sub(0x1000+#text+1)
local exe_image=slurp(exe_path)
local GAME,EXE=0x180000000,0x140000000
-- A heap of zeros outside both images, for the game objects a screen reading
-- follows; they are written into it through `patched`.
local HEAP,heap_image=0x200000000,string.rep('\0',0x400000)
local PAGE=4096
local cold={}          -- absolute page address -> true
local patched={}       -- absolute address -> byte string, laid over memory
local counts={reads=0,failed=0,absent={},absent_pages=0}   -- absent: absolute page address -> true, a code page the capture never held
local function image_of(at)
 if at>=GAME and at<GAME+#game_image then return game_image,GAME end
 if at>=EXE and at<EXE+#exe_image then return exe_image,EXE end
 if at>=HEAP and at<HEAP+#heap_image then return heap_image,HEAP end
end
local function read(at,n)
 counts.reads=counts.reads+1
 local image,base=image_of(at)
 if not image or n<1 or at+n>base+#image then counts.failed=counts.failed+1;return nil end
 local first=at-at%PAGE
 for page=first,at+n-1,PAGE do if cold[page]or counts.absent[page]then counts.failed=counts.failed+1;return nil end end
 local s=image:sub(at-base+1,at-base+n)
 for address,bytes in pairs(patched)do
  if address<at+n and address+#bytes>at then
   local parts={}
   for i=1,n do
    local o=at+i-1-address
    parts[i]=(o>=0 and o<#bytes)and bytes:sub(o+1,o+1)or s:sub(i,i)
   end
   s=table.concat(parts)
  end
 end
 return s
end
local function set_cold(address,length)
 for page=address-address%PAGE,address+(length or 1)-1,PAGE do cold[page]=true end
end
local function warm_all()cold={}end

local process={
 module=function(name)if name=='game.dll'then return GAME end;if name==nil then return EXE end end,
 read=function(at,n)if type(at)~='number'or n<1 then return nil end;return read(at,n)end,
 same=function(at,bytes)return read(at,#bytes)==bytes end,
 data=function(at)return read(at,8)~=nil end,
 executable=function(at)return read(at,1)~=nil end,
}

for _,name in ipairs({'GameTerms','GameEngineLayout','GameCatalogLayout','GameCustomizationLayout','GameGridLayout',
 'GameGridSymbols','GameArmoryLayout','GameArmorySymbols','GameRenderLayout','GameRenderSymbols','GamePackageLayout',
 'GamePackageSymbols','GameImage','NativeDisassembler','GameDecode','ByteProof','GameContract','CompatSpec','CatalogCompat','Adapter',
 'BootGame','NativeGridFocus','NativeGridModel','NativeGridProducers','NativeGrid','NativeGridRenewal'})do load_module(name)end

-- The code pages the capture never held: all zeros, in an executable section.
do
 local zero=string.rep('\0',PAGE);local n=0
 for _,module in ipairs({{GAME,game_image},{EXE,exe_image}})do
  local base,image=module[1],module[2]
  local header=GameImage.parse(function(rva,size)return image:sub(rva+1,rva+size)end)
  for _,section in ipairs(header.sections)do if section.exec then
   for page=section.rva-section.rva%PAGE,section.rva+section.size-1,PAGE do
    if image:sub(page+1,page+PAGE)==zero then counts.absent[base+page]=true;n=n+1 end
   end
  end end
 end
 counts.absent_pages=n
end

local checks,results={},{}
local function check(ok,what)assert(ok,what);checks[#checks+1]=what end
local function unhex(h)return(h:gsub('%x%x',function(p)return string.char(tonumber(p,16))end))end

---------------------------------------------------------------------------
-- 1. The game contract.
local mods={GameContract=GameContract,GameArmorySymbols=GameArmorySymbols,GameRenderSymbols=GameRenderSymbols,
 GamePackageSymbols=GamePackageSymbols,BootExtras=true}
local tables=BootGame.tables(mods)
local function contract(reports)
 local c=GameContract.new{process=process,image=GameImage,tables=tables,decode=GameDecode.decode,
  report=function(k,v)reports[#reports+1]=k..'='..tostring(v)end}
 for _=1,100000 do if c:step()=='ready'then return c end end
 error('contract did not finish')
end
local function symbol(c,name)return c.symbols[name]end

warm_all()
local baseline=contract({})
local warm_states={}
for name,entry in pairs(baseline.capabilities)do warm_states[name]=entry.state end
results.contract_warm=warm_states
check(baseline.symbols.set_uv.state=='proven'and baseline.symbols.model_widget_update.state=='proven',
 'contract: every staged witness is proven on the captured current image')
-- Witnesses on a page the capture never held: cold in every run of this
-- fixture, as in a game that has not run that code. Nothing else may be cold
-- on the warm image, and none of them may be concluded gone.
results.not_captured={}
for name,entry in pairs(baseline.symbols)do
 local spec=entry.spec
 local at=spec and spec.rva and spec.bytes and (spec.module=='game'and GAME or EXE)+spec.rva
 local held=true
 if at then for page=at-at%PAGE,at+#spec.bytes/2-1,PAGE do if counts.absent[page]then held=false end end end
 if not held then results.not_captured[#results.not_captured+1]=name end
 check(entry.state~='missing'and(entry.state~='cold'or not held),'contract: '..name..' is cold on the warm image only where the capture lacks its page ('..tostring(entry.state)..')')
end
table.sort(results.not_captured)
results.not_captured_json=#results.not_captured==0 and''or'"'..table.concat(results.not_captured,'","')..'"'
function results.waits_for_capture(why)
 for _,name in ipairs(results.not_captured)do if tostring(why):find(name,1,true)then return true end end
 return false
end

-- In the game at startup: set_uv, text_template, model_widget_update and the
-- actor code were unreadable (HD2Transmog.log, 2026-10-25 03:35).
local COLD_SYMBOLS={'set_uv','text_template','text_plain','model_widget_update','actor_ready','offer_to_kit','ui_render'}
for _,name in ipairs(COLD_SYMBOLS)do
 local spec=baseline.symbols[name].spec
 set_cold((spec.module=='game'and GAME or EXE)+spec.rva,#spec.bytes/2)
end
local reports={}
local c=contract(reports)
for _,name in ipairs(COLD_SYMBOLS)do
 check(symbol(c,name).state=='cold','contract: unreadable '..name..' is cold, not missing')
 check(c.proposals[name]==nil,'contract: no search proposal ("gone") for cold '..name)
end
check(symbol(c,'kit_registry').state=='cold'or symbol(c,'kit_registry').state=='proven',
 'contract: a global read out of a cold function waits with it')
check(symbol(c,'actor_manager').state=='cold','contract: actor_manager, read from cold offer_to_kit, is cold')
for _,name in ipairs({'extras','model','previews','render'})do
 local state,why=c:capability(name)
 check(state=='unknown'and tostring(why):find(GameContract.COLD,1,true)~=nil,
  'contract: capability '..name..' is unknown while its code is cold ('..tostring(why)..')')
end
check(c:capability('packages')=='pass','contract: an unaffected capability still passes')
local address,why=c:address('set_uv')
check(address==nil and why:find(GameContract.COLD,1,true),'contract: address() of cold code is nil and says not loaded yet')
local described=c:describe()
check(described:find('symbol\tset_uv\tcold',1,true)~=nil,'contract: game-contract.txt names cold symbols')

-- Asked every frame while cold: one read a second at most.
local before=counts.reads
for _=1,600 do c:address('set_uv');c:capability('extras')end
check(counts.reads-before<=2*(#COLD_SYMBOLS+4),'contract: cold rechecks are rate limited ('..(counts.reads-before)..' reads for 1200 asks)')

-- The game runs the code: everything is found again and passes.
warm_all();now=now+5
for _,name in ipairs({'extras','model','previews','render'})do
 local state,why=c:capability(name)
 check(state=='pass'or(state=='unknown'and results.waits_for_capture(why)),
  'contract: capability '..name..' passes once its code can be read ('..tostring(state)..' '..tostring(why)..')')
end
check(c:address('set_uv')==GAME+baseline.symbols.set_uv.spec.rva,'contract: set_uv proven at its staged address after warming')
check(symbol(c,'actor_manager').state=='proven','contract: derived global proven after its function warmed')
local loaded=0;for _,line in ipairs(reports)do if line:find('game.symbol.loaded',1,true)then loaded=loaded+1 end end
check(loaded>=#COLD_SYMBOLS,'contract: each symbol that loaded later is reported')

-- Code that can be read and differs is still missing and off, never cold.
local spec=baseline.symbols.show_model.spec
patched[GAME+spec.rva]='\204\204\204\204'
local c2=contract({})
check(symbol(c2,'show_model').state=='missing','contract: readable but different code is missing')
check(c2:capability('extras')=='off','contract: a capability with changed code is off')
patched={}

---------------------------------------------------------------------------
-- 2. The startup UI and catalogue adapters.
local function run_adapter(spec,target)
 local reports={}
 local a=Adapter.new(nil,function(k,v)reports[#reports+1]=k..'='..tostring(v)end,
  {base=GAME,read=function(at,n)return read(at,n)end},spec,target,nil,nil)
 local steps=0
 while steps<200000 do
  steps=steps+1
  local ok,phase=pcall(a.step,a)
  if not ok then return a,'error: '..tostring(phase),steps,reports end
  if phase=='ready'or a.phase=='awaiting'or a.phase=='failed'then break end
 end
 return a,a.phase,steps,reports
end
local function globals_of(a,target)
 if target=='catalog'then local b=a:data_bridge();return{b.armor_catalog,b.progression}end
 local b=a:debug_bridge();return{b.menu_global,b.manager_global,b.session_global}
end
for _,case in ipairs({{CatalogCompat,'catalog',{'gear_catalog_categories','progression_owned_layout'}},{CompatSpec,'armory',{'manager','font','armory_registration'}}})do
 local spec,target,hidden=case[1],case[2],case[3]
 warm_all()
 local warm,phase=run_adapter(spec,target)
 check(phase=='ready','adapter '..target..': resolves on the warm captured image')
 local expected=globals_of(warm,target)
 -- Cold: the witnesses of some required patterns, plus every 9th code page.
 warm_all()
 local header=GameImage.parse(function(rva,n)return read(GAME+rva,n)end)
 local sections=0
 for _,section in ipairs(header.sections)do if section.exec then
  sections=sections+1
  for page=section.rva,section.rva+section.size-1,PAGE*9 do cold[GAME+page]=true end
 end end
 local by_name={};for _,s in ipairs(spec)do by_name[s.name]=s end
 for _,name in ipairs(hidden)do set_cold(GAME+by_name[name].wake_rva,#by_name[name].hex/2)end
 local a,cold_phase,_,reports=run_adapter(spec,target)
 check(cold_phase=='awaiting','adapter '..target..': cold pages make it wait for its witnesses, not fail ('..tostring(cold_phase)..')')
 check((a.cold_pages or 0)>0,'adapter '..target..': unreadable pages were skipped ('..tostring(a.cold_pages)..')')
 local waiting={};for _,name in ipairs(a.waiting)do waiting[name]=true end
 for _,name in ipairs(hidden)do check(waiting[name],'adapter '..target..': waits for '..name)end
 -- Waiting reads only the witnesses, at most once a second.
 before=counts.reads
 for _=1,300 do a:step()end
 check(counts.reads==before,'adapter '..target..': no reads within the wake second')
 now=now+1.5;a:step()
 check(counts.reads-before<=#a.waiting,'adapter '..target..': one small read per witness per wake')
 -- The game runs that code: a fresh full scan finds what the warm one did.
 warm_all();now=now+1.5
 local steps=0
 while a.phase~='ready'and steps<200000 do steps=steps+1;a:step()end
 check(a.phase=='ready'and a.cold_retries==1,'adapter '..target..': rescans and resolves once the witnesses can be read')
 local found=globals_of(a,target)
 for i=1,#expected do check(found[i]==expected[i],'adapter '..target..': global '..i..' equals the warm resolution')end
end

---------------------------------------------------------------------------
-- 2b. A launch with the mission loadout code unreadable.
-- Build 26251122 keeps the mission loadout screen's code unreadable until that
-- screen first opens (live page probe, LLtM batch 2808, 2026-10-29 19:43).
-- These witnesses lie in it; the ship Armory must not wait for them.
local LOADOUT={'session','loadout_registration','loadout_flags','loadout_state','local_slot','record_peer',
 'loadout_payload','player_card_address','player_card_payload','loadout_view_setter','loadout_view_stratagems',
 'equipment_button_owner','equipment_button_size','equipment_button_top_attachment','gear_payload'}
local function loadout_pages(names,make)
 for _,spec in ipairs({CompatSpec,CatalogCompat})do for _,s in ipairs(spec)do
  for _,name in ipairs(names)do if s.name==name then make(GAME+s.wake_rva,#s.hex/2)end end
 end end
end
local function warm_pages(address,length)
 for page=address-address%PAGE,address+length-1,PAGE do cold[page]=nil end
end
-- The screens, as the game lays them out, over fake objects: the menu, the UI
-- manager with the ship Armory registered, and the mission's Equipment
-- controller with its Armor picker up for the local player in slot 0.
local L,C,FONT=GameGridLayout,GameCustomizationLayout,GameArmoryLayout.ui_font
local MENU_GLOBAL,MANAGER_GLOBAL,SESSION_GLOBAL,MATERIAL_GLOBAL=GAME+0x301c0c0,GAME+0x2ec52a0,GAME+0x301c190,GAME+0x33611e8
local EQUIPMENT,SESSION,MENU,MANAGER,MATERIAL,SHIP=HEAP,HEAP+0x280000,HEAP+0x290000,HEAP+0x2a0000,HEAP+0x2b0000,HEAP+0x300000
local function le(n,size)local t={};for i=1,size do t[i]=string.char(n%256);n=math.floor(n/256)end;return table.concat(t)end
local function put(at,bytes)patched[at]=bytes end
local function visible_grid(grid)
 local bar,W=grid+L.grid.scrollbar,L.widget
 put(bar+W.alpha,le(0x3f800000,4))                                        -- 1.0
 put(bar+W.scale_x,le(0x3f800000,4));put(bar+W.scale_y,le(0x3f800000,4))
 put(bar+W.world_x,le(0x42c80000,4));put(bar+W.world_y,le(0x42c80000,4))  -- 100.0
 put(bar+W.width,le(0x43c80000,4));put(bar+W.height,le(0x43c80000,4))    -- 400.0
end
local function show(screen_id)
 patched={}
 put(MENU_GLOBAL,le(MENU,8));put(MANAGER_GLOBAL,le(MANAGER,8));put(SESSION_GLOBAL,le(SESSION,8));put(MATERIAL_GLOBAL,le(MATERIAL,8))
 put(MATERIAL+FONT.material_hash,'\1\2\3\4\5\6\7\8')
 local state=MENU+L.menu.state
 put(state+L.menu.screen,le(screen_id,4));put(state+L.menu.stack,le(screen_id,4));put(state+L.menu.depth,le(1,4))
 local R=L.ui_manager
 put(MANAGER+R.controller_count,le(1,4))
 put(MANAGER+R.controllers+R.controller_pointer,le(SHIP,8));put(MANAGER+R.controllers+R.controller_type,le(R.armory_type,4))
 visible_grid(SHIP+L.armory.grid)
 local B,E=C.loadout_bucket,L.equipment
 put(MANAGER+B.at+B.at_0x00,le(B.at_0x00_active,4));put(MANAGER+B.at+B.owner,le(EQUIPMENT,8));put(MANAGER+B.at+B.type,le(B.type_loadout,4))
 put(EQUIPMENT+E.view,le(E.view_equipment,4));put(EQUIPMENT+E.picker,'\1');put(EQUIPMENT+E.at_0x2818,le(E.at_0x2818_picker,4))
 local peer='\17\0\0\1\0\0\16\1'
 put(SESSION+L.session.peer,peer);put(EQUIPMENT+E.slot_peer,peer)
 visible_grid(EQUIPMENT+E.grid)
end
local function rescanned(reports)
 for _,line in ipairs(reports)do if line=='adapter.status=current_witnesses_available_rescanning'then return true end end
 return false
end

warm_all()
local warm_ui=run_adapter(CompatSpec,'armory')
local warm_catalog=run_adapter(CatalogCompat,'catalog')
local warm_globals,warm_data=globals_of(warm_ui,'armory'),warm_catalog:data_bridge()
loadout_pages(LOADOUT,set_cold)

local cat,cat_phase=run_adapter(CatalogCompat,'catalog')
check(cat_phase=='ready','launch: the catalogue resolver resolves with the loadout code unreadable ('..tostring(cat_phase)..')')
local data=cat:data_bridge()
check(data.armor_catalog==warm_data.armor_catalog and data.progression==warm_data.progression,
 'launch: the catalogue resolves the armor catalogue and progression of the warm resolution')
check(data.players==GAME+0x2ec4898,'launch: the catalogue resolves the players global from code the game runs at startup')

local ui,ui_phase,_,ui_reports=run_adapter(CompatSpec,'armory')
check(ui_phase=='ready','launch: the Armory adapter resolves with the loadout code unreadable ('..tostring(ui_phase)..')')
local found=globals_of(ui,'armory')
for i=1,#warm_globals do check(found[i]==warm_globals[i],'launch: Armory global '..i..' equals the warm resolution')end
check(ui:debug_bridge().deployment_picker_proven==false,'launch: the Equipment layout is unproven while its code is unreadable')
local waits={};for _,name in ipairs(ui.waiting or{})do waits[name]=true end
for _,name in ipairs(LOADOUT)do
 if name~='gear_payload'then check(waits[name],'launch: the Armory adapter watches '..name)end
end
check(not waits.deployment_picker_grid,'launch: a witness that was read is not watched')

show(L.screen.armory)
local reading,why=ui:sample()
check(reading and reading.kind=='armory','launch: the ship Armory is read right after launch ('..tostring(why)..')')
show(L.screen.equipment)
reading,why=ui:sample()
check(reading==nil,'launch: no Equipment reading while its layout is unproven ('..tostring(why)..')')

-- Watching reads only the witnesses, at most once a second.
before=counts.reads
for _=1,300 do ui:step();cat:step()end
check(counts.reads==before,'launch: no reads within the wake second')
now=now+1.5;ui:step();cat:step()
check(counts.reads-before<=#ui.waiting,'launch: one small read per watched witness per wake')

-- Part of the loadout code loads: no rescan until all of it can be read.
loadout_pages({'session','loadout_registration','loadout_flags','loadout_state'},warm_pages)
now=now+1.5
for _=1,10 do ui:step()end
check(ui.phase=='ready'and ui.cold_retries==0,'launch: no rescan while part of the loadout code is unreadable')

-- The loadout screen opens and the game runs its code: the same full scan
-- from pristine state, after which the Equipment readings are on.
patched={};warm_all();now=now+1.5
local steps=0
while steps<200000 and not(ui.phase=='ready'and ui.cold_retries==1)do steps=steps+1;ui:step()end
check(ui.phase=='ready'and ui.cold_retries==1 and rescanned(ui_reports),'launch: the Armory adapter rescans once the loadout code can be read')
check(ui:debug_bridge().deployment_picker_proven==true and ui.waiting==nil,'launch: the rescan proves the Equipment layout')
found=globals_of(ui,'armory')
for i=1,#warm_globals do check(found[i]==warm_globals[i],'launch: after the rescan Armory global '..i..' equals the warm resolution')end
show(L.screen.equipment)
reading,why=ui:sample()
check(reading and reading.kind=='deployment','launch: the Equipment screen is read after the rescan ('..tostring(why)..')')
show(L.screen.armory)
reading,why=ui:sample()
check(reading and reading.kind=='armory','launch: the ship Armory is still read after the rescan ('..tostring(why)..')')
for _=1,300 do now=now+1.5;cat:step()end
check(cat.phase=='ready'and cat.cold_retries==0,'launch: the catalogue resolver keeps its resolution when the loadout code loads')

-- Right after launch the ship has not run extra_booster_host yet either. The
-- catalogue waits for it, as the Armory adapter does, and never resolves
-- without the players global (live 2026-10-30: it resolved 4 s before that
-- code ran, and the local player stayed unread for the whole launch).
patched={};warm_all();loadout_pages(LOADOUT,set_cold)
local booster;for _,s in ipairs(CatalogCompat)do if s.name=='extra_booster_host'then booster=s end end
set_cold(GAME+booster.wake_rva,#booster.hex/2)
local early,early_phase=run_adapter(CatalogCompat,'catalog')
check(early_phase=='awaiting','launch: the catalogue waits for the startup code that holds the players global ('..tostring(early_phase)..')')
warm_pages(GAME+booster.wake_rva,#booster.hex/2);now=now+1.5
steps=0
while early.phase~='ready'and steps<200000 do steps=steps+1;early:step()end
check(early.phase=='ready'and early:data_bridge().players==GAME+0x2ec4898,
 'launch: once that code has run the catalogue resolves with the players global')
patched={};warm_all()

---------------------------------------------------------------------------
-- 3. The Armory equipment grid.
-- The progression global the catalogue resolver proves (progression_owned_layout).
local PROGRESSION=GAME+0x301c198
local function run_grid(progression,options)
 options=options or{}
 local reports={}
 local bridge={base=GAME,read=function(at,n)return read(at,n)end,verify=function()return true end,
  manager_global=MANAGER_GLOBAL,menu_global=MENU_GLOBAL,progression_global=progression,
  session_global=SESSION_GLOBAL,deployment_picker_proven=true,catalog_bridge=options.catalog}
 local g=NativeGrid.new(bridge,function(k,v)reports[#reports+1]=k..'='..tostring(v)end,options.backend or{},nil)
 local phase,why
 for _=1,200000 do phase,why=g:step();if phase~='resolving'then break end end
 return g,phase,why,reports
end
local function proven(reports)
 local names={}
 for _,line in ipairs(reports)do
  local name,what=line:match('^grid%.([%w_]+)=(.*)$')
  if name and what:find('verified',1,true)then names[name]=true end
 end
 return names
end
local function reported(reports,key)
 local value;for _,line in ipairs(reports)do local k,v=line:match('^([%w_.]+)=(.*)$');if k==key then value=v end end
 return value
end
-- Where a grid pattern is in the captured image.
local function locate(name)
 for _,p in ipairs(GameGridSymbols.PATTERNS)do if p.name==name then
  local bytes=unhex(p.hex)
  local ignore={};for _,r in ipairs(p.wild or{})do for o=r[1],r[2]do ignore[o+1]=true end end
  local at=game_image:find(bytes:sub(1,8),0x1001,true)
  while at do
   local same=true
   for j=1,#bytes do if not ignore[j]and bytes:byte(j)~=game_image:byte(at+j-1)then same=false;break end end
   if same then return GAME+at-1 end
   at=game_image:find(bytes:sub(1,8),at+1,true)
  end
 end end
 error('pattern not located: '..name)
end
warm_all()
local grid,phase,_,warm_reports=run_grid(nil)
check(phase=='ready','grid: resolves on the warm captured image')
check(#grid.cold_parts==0 and not grid:cold('selection'),'grid: nothing is cold on the warm image')
check(reported(warm_reports,'grid.progression')=='selection','grid: warm progression comes from the selection proof')
local warm_proven=proven(warm_reports)
local _,agree_phase,_,agree_reports=run_grid(PROGRESSION)
check(agree_phase=='ready'and reported(agree_reports,'grid.progression')=='selection and catalog',
 'grid: the catalogue progression agrees with the selection proof')
local _,_,_,conflict_reports=run_grid(PROGRESSION+8)
check(reported(conflict_reports,'grid.progression')=='unavailable'and not proven(conflict_reports).selection,
 'grid: a catalogue progression that differs from the selection proof is refused')

-- Joining a mission in progress: the ship Armory never ran, so the code of
-- selection, commit_source and thumbnail is still unreadable (HD2Transmog.log,
-- 2026-10-29 00:29: "selection is not loaded yet" until the Armory opened).
-- The pod's picker has everything else.
for _,name in ipairs({'selection','commit_source','thumbnail'})do set_cold(locate(name),64)end
local pod,pod_phase,pod_why,pod_reports=run_grid(PROGRESSION)
check(pod_phase=='ready','grid: made at once without the Armory-only code ('..tostring(pod_why)..')')
check(pod:cold('selection')and pod:cold('commit_source')and pod:cold('thumbnail')and #pod.cold_parts==3,
 'grid: the parts left out are named cold ('..table.concat(pod.cold_parts,',')..')')
check(reported(pod_reports,'grid.cold_parts')=='selection,commit_source,thumbnail','grid: the cold parts are reported')
check(reported(pod_reports,'grid.progression')=='catalog','grid: progression comes from the catalogue while selection is cold')
local pod_proven=proven(pod_reports)
for _,name in ipairs({'deployment_apply','list_clear','list_append','list_finish','highlight','logical_solver','logical_groups'})do
 check(pod_proven[name],'grid: the pod presentation keeps '..name)
end
check(not pod:cold('deployment_apply'),'grid: the armor setter is not cold in the pod')

-- The Nov 5 failure: manual Apply must use the mission setter and catalogue
-- players proof, not the unreadable ship Armory commit_source. These are
-- fake objects over the captured build, with mock writes/calls only.
load_module('ArmorRefreshBridge')
local PLAYERS,PLAYER,PROFILE,OFFERS=HEAP+0x2c0000,HEAP+0x2c1000,HEAP+0x2d0000,HEAP+0x2e0000
local PLAYER_ID=17
local function picker(category)
 show(L.screen.equipment)
 local E,G,P=L.equipment,L.grid,L.players
 local payload=EQUIPMENT+E.slot_payload
 local card=EQUIPMENT+E.cards+E.card_binding
 put(card+E.binding_payload,le(payload,8));put(card+E.binding_player,le(PLAYER_ID,4));put(card+E.binding_slot,le(0,4))
 put(EQUIPMENT+E.category,le(category,4))
 put(warm_data.players,le(PLAYERS,8));put(PLAYERS+P.count,le(1,4));put(PLAYERS+P.local_count,le(1,4))
 put(PLAYERS+P.local_player,le(PLAYER,8));put(PLAYER+P.player_id,le(PLAYER_ID,4))
 put(warm_data.armor_catalog,le(PROFILE,8));put(PROGRESSION,le(OFFERS,8))
 local O=L.progression
 put(OFFERS+O.offer_count,le(1,4));put(OFFERS+O.offers+O.offer_id,le(101,4));put(OFFERS+O.offers+O.offer_kit,le(10,4))
 local g=EQUIPMENT+E.grid
 local V=L.view
 local view=g-L.preview.grid+L.preview.view
 put(view+V.mode,le(V.single,4));put(view+V.category,le(category,4))
 put(g+G.item_count,le(1,4));put(g+G.highlighted_offer,le(101,4))
 put(g+G.visible_row_count,le(1,4));put(g+G.visible_items+4,le(1,4))
 put(g+G.row_count,le(1,4));put(g+G.row_items,le(1,4))
 for _,field in ipairs({'armor','helmet','cape'})do put(payload+L.payload[field],le(10,4))end
 local owned=true
 local old,new='armor:0000000a','armor:0000000b'
 local catalog={category=category,records={[old]={item_id=10,category=category},[new]={item_id=11,category=category}},
  owned={[old]=true,[new]=true},verify_owned=function()return owned end}
 return catalog,payload,function(value)owned=value end
end
local data_ok=true
local deployment_data={players=warm_data.players,armor_catalog=warm_data.armor_catalog,
 verify=function()return data_ok and warm_data.verify()end}
local writes,calls=0,0
local backend={executable=function()return true end,
 write_armor=function(at,value)writes=writes+1;put(at,le(value,4));return true end,
 deployment_commit=function(entry,profile,player,value)
  check(profile==PROFILE and player==PLAYER_ID and value==11,'deployment: correct profile/player/item passed to mock setter')
  calls=calls+1;return true
 end}
local deployment,deploy_phase=run_grid(PROGRESSION,{catalog=deployment_data,backend=backend})
check(deploy_phase=='ready'and deployment:cold('commit_source'),'deployment: resolves with only the ship commit source cold')
for category=0,2 do
 local catalog,payload,owned=picker(category)
 check(deployment:commit_capabilities(category).commit_verified,'deployment: category '..category..' has its own commit proof')
 check(not deployment:commit_capabilities(category,{reconcile=true}).commit_verified,'deployment: profile reconcile still requires the ship')
 local samples=0
 local refresh,why=ArmorRefreshBridge.new(deployment,{sample=function()samples=samples+1;return{}end},catalog)
 check(refresh~=nil and samples==1,'deployment: refresh creation passes the old rejection ('..tostring(why)..')')
 local snap,why=deployment:commit_snapshot(catalog)
 check(snap and deployment:verify_commit(snap),'deployment: category '..category..' has a protected snapshot ('..tostring(why)..')')
 local before_writes,before_calls=writes,calls
 owned(false)
 local accepted=deployment:commit_owned('armor:0000000b',snap,catalog)
 check(not accepted and writes==before_writes and calls==before_calls,'deployment: ownership loss refuses before writes')
 owned(true)
 accepted,why=deployment:commit_owned('armor:0000000b',snap,catalog)
 check(accepted and writes==before_writes+1 and calls==before_calls+1,'deployment: category '..category..' commits via mock setter ('..tostring(why)..')')
 for _,field in ipairs({'armor','helmet','cape'})do
  local target=({[0]='armor',[1]='helmet',[2]='cape'})[category]
  check(read(payload+L.payload[field],4)==le(field==target and 11 or 10,4),'deployment: '..field..' is changed only for its category')
 end
 check(not deployment:verify_commit(snap),'deployment: a completed Apply invalidates its old snapshot')
end
local catalog=picker(0)
local snap=assert(deployment:commit_snapshot(catalog))
local before_writes,before_calls=writes,calls
put(PLAYER+L.players.player_id,le(PLAYER_ID+1,4))
check(not deployment:verify_commit(snap),'deployment: changed local player invalidates the snapshot')
check(not deployment:commit_owned('armor:0000000b',snap,catalog)and writes==before_writes and calls==before_calls,
 'deployment: changed local player cannot write or call')
catalog=picker(0);snap=assert(deployment:commit_snapshot(catalog))
data_ok=false
check(not deployment:commit_capabilities(0).commit_verified and not deployment:verify_commit(snap),
 'deployment: lost catalogue proof revokes capabilities and existing snapshot')
check(not deployment:commit_owned('armor:0000000b',snap,catalog)and writes==before_writes and calls==before_calls,
 'deployment: lost catalogue proof cannot write or call')
data_ok=true
catalog=picker(0);put(PLAYERS+L.players.flags,le(L.players.flag_bit_3,4))
check(not deployment:commit_snapshot(catalog),'deployment: ready player cannot start Apply')
catalog=picker(0);snap=assert(deployment:commit_snapshot(catalog))
show(L.screen.armory)
check(not deployment:commit_capabilities(0).commit_verified,'deployment: cold ship commit is still unavailable in ship Armory')
check(not deployment:verify_commit(snap),'deployment: switching screens invalidates the snapshot')
picker(0)
check(not pod:commit_capabilities(0).commit_verified,'deployment: missing catalogue and ship proofs fails closed')
local old_players=deployment_data.players;deployment_data.players=nil
check(not deployment:commit_capabilities(0).commit_verified,'deployment: missing catalogue players proof fails closed')
deployment_data.players=old_players
local old_profile=deployment_data.armor_catalog;deployment_data.armor_catalog=old_profile+8
check(not deployment:commit_capabilities(0).commit_verified,'deployment: conflicting profile proof fails closed')
deployment_data.armor_catalog=old_profile
catalog=picker(0);snap=assert(deployment:commit_snapshot(catalog))
deployment_data.players=old_players+8;put(old_players+8,le(PLAYERS,8))
check(not deployment:verify_commit(snap),'deployment: replacement players proof invalidates the existing snapshot')
check(not deployment:commit_owned('armor:0000000b',snap,catalog)and writes==before_writes and calls==before_calls,
 'deployment: replacement players proof cannot write or call through an old snapshot')
deployment_data.players=old_players
patched={}
-- Break just the helmet setter's semantic proof in the fake image. The
-- independently proven armor and cape paths must remain usable.
local apply_at=locate('deployment_apply')
local apply_rows=GameDecode.decode(read(apply_at,98),apply_at-GAME,256)
local helmet_setter
for i,row in ipairs(apply_rows)do if row.op==GameGridSymbols.OPS.accessory_store[L.category.helmet]then
 helmet_setter=tonumber(assert(apply_rows[i+2].op:match('^call 0x(%x+)$')),16)
end end
assert(helmet_setter,'fixture: helmet setter found from its proven caller')
local setter_rows=GameDecode.decode(read(GAME+helmet_setter,GameGridSymbols.LENGTHS.player_setter),helmet_setter,256)
local broken
for i,row in ipairs(setter_rows)do if row.op=='mov rdi, rcx'then
 put(GAME+row.rva,string.rep(string.char(0x90),setter_rows[i+1].rva-row.rva));broken=true;break
end end
assert(broken,'fixture: helmet setter requirement found')
local partial_setters,partial_phase=run_grid(PROGRESSION,{catalog=deployment_data,backend=backend})
check(partial_phase=='ready','deployment: an unverified accessory setter does not disable the grid')
for category=0,2 do
 catalog=picker(category)
 check(partial_setters:commit_capabilities(category).commit_verified==(category~=L.category.helmet),
  'deployment: only the unverified helmet category loses commit capability ('..category..')')
 local observed,why=partial_setters:commit_snapshot(catalog)
 check((observed~=nil)==(category~=L.category.helmet),
  'deployment: only the unverified helmet category refuses snapshots ('..category..': '..tostring(why)..')')
end
patched={}

local _,_,_,lone_reports=run_grid(nil)
check(reported(lone_reports,'grid.progression')=='unavailable','grid: without the catalogue a cold selection leaves no progression')

-- Other optional parts on cold pages: left out and named, never a failed grid.
warm_all()
for _,name in ipairs({'deployment_apply','detail_input'})do set_cold(locate(name),64)end
local cold_grid,cold_phase,cold_why,cold_reports=run_grid(PROGRESSION)
check(cold_phase=='ready'and cold_grid:cold('deployment_apply')and cold_grid:cold('detail_input'),
 'grid: optional functions on cold pages leave a ready grid with them named cold ('..tostring(cold_why)..')')
local cold_proven=proven(cold_reports)
check(not cold_proven.deployment_apply and not cold_proven.detail_input,'grid: the cold optional parts are left out')
picker(0)
check(not cold_grid:commit_capabilities(0).commit_verified,'deployment: cold category setter still fails closed')
patched={}
-- A required function on a cold page still fails the scan as cold, to be retried.
warm_all();set_cold(locate('consume'),64)
local required,required_phase,required_why=run_grid(PROGRESSION)
check(required_phase=='failed'and required.cold==true and tostring(required_why):find('not loaded yet',1,true)~=nil,
 'grid: a required function on a cold page fails as cold ('..tostring(required_why)..')')
warm_all()
local again,again_phase,_,again_reports=run_grid(PROGRESSION)
check(again_phase=='ready'and #again.cold_parts==0,'grid: the scan after the code loaded resolves complete')
show(L.screen.armory)
check(again:commit_capabilities(0).commit_verified,'deployment: original ship commit is available once its code is warm')
patched={}
local again_proven=proven(again_reports)
for name in pairs(warm_proven)do check(again_proven[name],'grid: rescan proves '..name..' like the warm scan')end

---------------------------------------------------------------------------
-- 4. Renewing a grid that was made with cold parts.
local function stub(phase,cold)return{phase=phase,cold_parts=cold or{}}end
local made=0
local spare
local function make()made=made+1;spare=stub('resolving');return spare end
local r=NativeGridRenewal.new()
local partial=stub('ready',{'selection','commit_source','thumbnail'})
check(r:step(partial,false,nil,make)==partial and made==0,'renewal: none while no picker is open')
local current,line=r:step(partial,true,'deployment',make)
check(current==spare and made==1 and tostring(line):find('scanning again for selection',1,true),'renewal: a picker opening starts one')
check(r:step(spare,true,'deployment',make)==spare and made==1,'renewal: the new grid is used while it resolves')
spare.phase='ready';spare.cold_parts={'selection','commit_source','thumbnail'}
local kept=spare
current=r:step(spare,true,'deployment',make)
check(current==kept and made==1,'renewal: an equally complete new grid is kept, and not renewed again in the same opening')
r:step(current,false,'deployment',make)
check(r:step(current,true,'deployment',make)==current and made==1,'renewal: a screen where a renewal found nothing new is not renewed again')
current,line=r:step(current,true,'armory',make)
check(current==spare and made==2,'renewal: another screen may still renew')
spare.phase='ready';spare.cold_parts={'thumbnail'}
local better=spare
check(r:step(spare,true,'armory',make)==better,'renewal: a more complete grid is kept')
r:step(better,false,'armory',make)
current=r:step(better,true,'armory',make)
check(current==spare and made==3,'renewal: a screen where it found more may renew again')
spare.phase='failed'
check(r:step(spare,true,'armory',make)==better,'renewal: a failed new grid gives the previous one back')
local whole=stub('ready')
r:step(whole,false,'armory',make)
check(r:step(whole,true,'armory',make)==whole and made==3,'renewal: a complete grid is never renewed')
local capped=NativeGridRenewal.new();local partial_grid=stub('ready',{'a','b','c','d','e'})
for i=1,NativeGridRenewal.ATTEMPTS+2 do
 capped:step(partial_grid,false,'armory',make)
 local s=capped:step(partial_grid,true,'armory',make)
 if s~=partial_grid then
  local cold={};for j=1,#partial_grid.cold_parts-1 do cold[j]=partial_grid.cold_parts[j]end
  s.phase='ready';s.cold_parts=cold;partial_grid=capped:step(s,true,'armory',make)
 end
end
check(#partial_grid.cold_parts==5-NativeGridRenewal.ATTEMPTS,'renewal: at most '..NativeGridRenewal.ATTEMPTS..' renewals per screen')
-- A picker that closed before its renewal resolved was not open for the game
-- to run its code: finding nothing new then does not end that screen's
-- renewals (live 2026-10-30: a one-second Armory visit left preview_notify
-- cold for the launch, and variant previews failed).
local brief=NativeGridRenewal.new()
check(brief:step(stub('ready',{'category_text','preview_notify'}),true,'armory',make)==spare,'renewal: a brief Armory opening starts one')
local pending=spare
brief:step(pending,false,'armory',make)
pending.phase='ready';pending.cold_parts={'category_text','preview_notify'}
check(brief:step(pending,false,'armory',make)==pending,'renewal: its equal grid is kept')
local before_made=made
check(brief:step(pending,true,'armory',make)==spare and made==before_made+1,
 'renewal: a screen whose picker closed before the renewal resolved renews at its next opening')

---------------------------------------------------------------------------
-- 5. Cold parts whose code the game runs later in the same picker opening.
-- Live 2026-11-10: the hover code had not run by either Armory scan, so the
-- screen was marked as tried; the player then hovered a card, the code became
-- readable, and every variant preview still failed for the rest of the launch
-- ("native stat/perk widget proof unavailable"). A grid says when code its
-- cold parts wait for can be read, and that starts a scan whatever was tried.
local function settle(g,calls)for _=1,calls or 400 do if g:warmed()then return true end end;return false end
-- The hover wrapper's tail call: the detail function preview_notify proves next.
local notify=locate('preview_notify')
local wrapper=game_image:sub(notify-GAME+1,notify-GAME+192)
local tail_at=assert(wrapper:find('\65\15\148\192',1,true),'hover wrapper tail not found')
local jump=assert(wrapper:find('\233',tail_at,true),'hover wrapper jump not found')
local a,b,c,d=wrapper:byte(jump+1,jump+4);local rel=a+b*256+c*65536+d*16777216;if rel>=2147483648 then rel=rel-4294967296 end
local detail=notify+jump-1+5+rel
-- (a) A part that was found, with code it reads next still cold.
warm_all();patched={}
local far=detail+GameGridSymbols.LENGTHS.preview_details-1
check(far-far%PAGE~=notify-notify%PAGE,'fixture: the detail function reaches a page the hover wrapper is not on')
set_cold(far,1)
local hover_grid,hover_phase,hover_why,hover_reports=run_grid(PROGRESSION)
check(hover_phase=='ready'and hover_grid:cold('preview_notify')and #hover_grid.cold_parts==1,
 'warm: preview_notify is cold while its detail function is unreadable ('..tostring(hover_why)..')')
check(not settle(hover_grid),'warm: nothing to scan for while that code stays unreadable')
warm_all()
check(settle(hover_grid),'warm: the grid says so once the detail function can be read')
check(not settle(hover_grid),'warm: and says so once')
local hovered=run_grid(PROGRESSION)
check(#hovered.cold_parts==0,'warm: the scan that follows proves preview_notify')
-- (b) A part whose pattern lay on a cold page, among cold pages that hold nothing.
warm_all()
local category=locate('category_text')
set_cold(category,1)
local elsewhere=GAME+0x200000
check(math.abs(elsewhere-category)>2*PAGE and math.abs(elsewhere-notify)>2*PAGE,'fixture: an unrelated code page')
set_cold(elsewhere,1)
local text_grid,text_phase=run_grid(PROGRESSION)
check(text_phase=='ready'and text_grid:cold('category_text')and #text_grid.cold_parts==1,'warm: category_text is cold with its page')
check(not settle(text_grid),'warm: nothing while its page stays unreadable')
cold[elsewhere-elsewhere%PAGE]=nil
check(not settle(text_grid),'warm: a page that holds none of the cold patterns starts nothing')
cold[category-category%PAGE]=nil
check(settle(text_grid),'warm: the grid says so once the page with the pattern can be read')
check(not settle(text_grid),'warm: and says so once')
-- (c) The stat and perk widget functions of a variant preview.
warm_all()
local seen=run_grid(PROGRESSION)
check(seen:target('detail_stats')and seen:target('detail_passive'),'warm: the stat and perk widgets are proven on the warm image')
local stats_at=seen:target('detail_stats')
check(stats_at-stats_at%PAGE~=notify-notify%PAGE and stats_at-stats_at%PAGE~=detail-detail%PAGE,
 'fixture: the stat widget function is on a page of its own')
set_cold(stats_at,1)
local widget_grid,widget_phase=run_grid(PROGRESSION)
check(widget_phase=='ready'and not widget_grid:target('detail_stats')and widget_grid:cold('variant_widgets'),
 'warm: unreadable widget functions are cold, not concluded missing')
check(not settle(widget_grid),'warm: nothing while the widget code stays unreadable')
warm_all()
check(settle(widget_grid),'warm: the grid says so once the widget code can be read')
-- (d) The renewal scans again on that word, on a screen it had given up on.
local function warming(cold_parts)local g=stub('ready',cold_parts);g.warm=false;function g:warmed()local w=self.warm;self.warm=false;return w end;return g end
local late=NativeGridRenewal.new()
local stuck=warming({'category_text','preview_notify'})
check(late:step(stuck,true,'armory',make)==spare,'late: the opening scan starts')
spare.phase='ready';spare.cold_parts={'category_text','preview_notify'};spare.warm=false;spare.warmed=stuck.warmed
stuck=late:step(spare,true,'armory',make)
before_made=made
check(late:step(stuck,true,'armory',make)==stuck and made==before_made,'late: a screen where nothing new was found is left alone')
stuck.warm=true
current,line=late:step(stuck,false,'armory',make)
check(current==stuck and made==before_made,'late: no scan while no picker is open')
stuck.warm=true
current,line=late:step(stuck,true,'armory',make)
check(current==spare and made==before_made+1 and tostring(line):find('the game has loaded',1,true),
 'late: code that became readable starts a scan on a screen already tried ('..tostring(line)..')')
spare.phase='ready';spare.cold_parts={'category_text'};spare.warm=false;spare.warmed=stuck.warmed
local fewer=spare
check(late:step(spare,true,'armory',make)==fewer,'late: the more complete grid is kept')
fewer.warm=true
check(late:step(fewer,true,'armory',make)==spare and made==before_made+2,'late: and scans again when its last part can be read')
spare.phase='failed'
check(late:step(spare,true,'armory',make)==fewer,'late: a failed scan gives the previous grid back')
check(late:step(fewer,true,'armory',make)==fewer and made==before_made+2,'late: which waits for the next code to load')

print(string.format('{"pass":true,"checks":%d,"reads":%d,"failed_reads":%d,"not_captured_pages":%d,"not_captured":[%s]}',
 #checks,counts.reads,counts.failed,counts.absent_pages,results.not_captured_json))
