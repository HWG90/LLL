-- Model.compose with HD2 Transmog attached, using Transmog's own preset check.
-- 2026-10-30: Armory Apply refused presets with "Transmog preset armor differs" whenever the
-- preset's armor was not the armor being worn under a Transmog look. compose copies the current
-- snapshot, takes the preset's armor, then validates; Transmog's validate wrapper checked the
-- worn armor's recipe against the preset's armor before its compose wrapper put the preset's
-- recipe in. Transmog's metadata() is loaded from the deployed package; the three wrappers are
-- the ones its DiverKit adapter installs (ArmoryInterface DiverKitCompat). No game, no writes.
-- usage: luajit transmog_compose.lua <diverkit.lua> <Transmog ArmoryInterface/29541cbc088af816.lua>
local source_path,transmog_path=assert(arg[1],'diverkit.lua'),assert(arg[2],'Transmog ArmoryInterface lua')
local function slurp(path)local f=assert(io.open(path,'rb'));local t=f:read('*a');f:close();return t end
local source,transmog=slurp(source_path),slurp(transmog_path)

local checks={}
local function test(name,fn)
    local ok,why=pcall(fn)
    if not ok then io.stderr:write('FAIL ',name,': ',tostring(why),'\n');os.exit(1)end
    checks[#checks+1]=name
end

local stop=assert(source:find('local function port_stop()',1,true),'lifecycle anchor missing')
local E=assert(loadstring(source:sub(1,stop-1)..'return {Model=Model,JSON=JSON,Apply=Apply}','@diverkit-export'))()
local Model,J=E.Model,E.JSON

-- Run the deployed adapter's data-only compatibility probe before installing wrappers.
local contract_first=assert(transmog:find('local DiverKitCompat = (function()',1,true),'Transmog adapter not found')
local contract_last=assert(transmog:find('function M.find(root,state)',contract_first,true),'Transmog contract end not found')
local compat=assert(loadstring(transmog:sub(contract_first,contract_last-1)..'return M end)() return DiverKitCompat','@transmog-contract'))()
test('DiverKit passes the deployed Transmog adapter contract',function()
    local ok,why=compat.supported(Model,E.Apply);assert(ok,why)
end)

-- Transmog's preset check, exactly as shipped.
local first=assert(transmog:find("local fields={'label','appearance_id','stats_id','passive_variant_id'}\n",1,true),'Transmog metadata() not found')
local last=assert(transmog:find('M.metadata=metadata\n',first,true),'Transmog metadata() end not found')
local metadata=assert(loadstring(transmog:sub(first,last-1)..'return metadata','@hd2transmog/armory-metadata'))()

-- The wrappers Transmog's adapter installs on DiverKit's Model.
local originals={validate=Model.validate_snapshot,copy=Model.copy_snapshot,compose=Model.compose}
Model.validate_snapshot=function(s)originals.validate(s);metadata(s.transmog,s.armor);return s end
Model.copy_snapshot=function(s)local out=originals.copy(s);out.transmog=metadata(s.transmog,s.armor);return out end
Model.compose=function(saved,current,mask)
    local out=originals.compose(saved,current,mask)
    local chosen=(mask==nil or mask.armor==true)and saved or current
    out.transmog=metadata(chosen.transmog,out.armor);return out
end

local function look(armor,label)
    return {version=1,label=label,appearance_id='armor:'..armor:sub(3):lower(),
        stats_id='native-stats:'..armor:sub(3):lower(),passive_variant_id='passive:'..string.rep('ab',16)}
end
local function snapshot(armor,record)
    local s={schema_version=4,source_version='luajit_26251122',stratagems=J.array()}
    for i,k in ipairs(Model.fields)do s[k]=string.format('0x%08X',i)end
    s.title='0x00000000';s.player_card='0x00000000';s.booster='0x00000000'
    s.body_type='0x00000031';s.victory_pose='0x00000032';s.voice_pack='random';s.primary_mod_slot=1
    s.vehicle_skins=J.array();for i=1,12 do s.vehicle_skins[i]='0x00000000'end
    for i=1,4 do s.stratagems[i]={slot=i,enum=i,key='Orbital'..i}end
    s.armor=armor;s.transmog=record
    return s
end
-- The user's presets 2 and 3 (2026-10-30) and a Transmog look worn on another armor.
local preset=snapshot('0xA2441063',look('0xA2441063','SS-15 Focal Point - SIEGE-READY'))
local worn=snapshot('0x4A545F06',look('0x4A545F06',"DS-42 Federation's Blade - TRUE GRIT"))
local armory_fields={primary=true,pistol=true,grenade=true,armor=true,helmet=true,cape=true,
    stratagems=false,booster=false,title=true,player_card=true,vehicle_skins=true,body_type=true,victory_pose=true,voice_pack=true}

test('a preset with another armor composes over a worn Transmog look',function()
    local out=Model.compose(preset,worn,armory_fields)
    assert(out.armor=='0xA2441063'and out.transmog.appearance_id=='armor:a2441063',out.transmog and out.transmog.appearance_id)
    assert(out.transmog.label=='SS-15 Focal Point - SIEGE-READY')
end)
test('with armor excluded the worn look stays with the worn armor',function()
    local fields={};for k,v in pairs(armory_fields)do fields[k]=v end;fields.armor=false
    local out=Model.compose(preset,worn,fields)
    assert(out.armor=='0x4A545F06'and out.transmog.appearance_id=='armor:4a545f06')
end)
test('the whole preset carries its own look',function()
    local out=Model.compose(preset,worn,nil)
    assert(out.armor=='0xA2441063'and out.transmog.appearance_id=='armor:a2441063')
end)
test('a preset saved without a look clears the worn one',function()
    local plain=snapshot('0xA2441063',nil)
    local out=Model.compose(plain,worn,armory_fields)
    assert(out.armor=='0xA2441063'and out.transmog==nil)
end)
test('a mismatched saved recipe is still refused',function()
    local bad=snapshot('0xA2441063',look('0x4A545F06','wrong'))
    local ok,why=pcall(Model.compose,bad,worn,armory_fields)
    assert(not ok and tostring(why):find('Transmog preset armor differs',1,true),tostring(why))
end)

io.write('{"pass":true,"checks":',#checks,',"names":[')
for i,name in ipairs(checks)do io.write(i>1 and ','or'',string.format('%q',name))end
io.write('],"transmog_metadata":"deployed package","native_calls":0,"game_writes":0}\n')
