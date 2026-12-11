"""Current-build HUD resources and unavailable native-module fallback."""
from pathlib import Path
import struct, unittest
from lupa import lua51
ROOT=Path(__file__).resolve().parents[1]
class SteamFont(unittest.TestCase):
 def test_current_resources_and_byte_proof(self):
  lua=lua51.LuaRuntime(encoding=None,unpack_returned_tuples=True)
  module=lua.execute((ROOT/'src/steam/font.lua').read_bytes())
  base=0x180000000;owner=0x300000000;pe=0x100
  # The 27243501 rows (font.proofs.json); the PE header no longer matters.
  rows={0x13A78E4:'488b3dfda8f601f3450f108ec4000000',0x13A78F4:'488b356db5f601410f28cc450f28dcf30f590df5610401',
        0x13A78D0:'488b1d1199fb01440f28e6f3440f5925984e0401'}
  regions={base+k:bytes.fromhex(v) for k,v in rows.items()}
  regions.update({base+0x33121E8:bytes.fromhex('0102030405060708'),base+0x3312E68:bytes.fromhex('1122334455667788'),base+0x33611E8:struct.pack('<Q',owner),owner+24:bytes.fromhex('aabbccddeeff1234')})
  lua.globals().reader=lambda a,n:regions.get(int(a),b'')[:int(n)]
  lua.execute(b"memory={address=function(x)return x end,read=function(a,n)return reader(a,n)end};accept=true;sr={IdString64={from_hex=function(x)return x end},Application={can_get=function()return accept end}}")
  resolver=module[b'new'](lua.globals().memory,base,None)
  result=resolver[b'resolve'](lua.globals().sr)
  self.assertEqual((result[b'font'],result[b'atlas'],result[b'material']),(b'0807060504030201',b'8877665544332211',b'3412ffeeddccbbaa'))
  # a header from any build is ignored
  regions[base+0x3c]=struct.pack('<I',pe);regions[base+pe+8]=struct.pack('<I',0x6AB3B43F)
  self.assertIsNotNone(resolver[b'resolve'](lua.globals().sr))
  # the 26926980 rows prove the same globals
  for k in rows: del regions[base+k]
  regions.update({base+0x13A78F4:bytes.fromhex('488b3deda8f601f3450f108ec4000000'),
                  base+0x13A7904:bytes.fromhex('488b355db5f601410f28cc450f28dcf30f590df5610401'),
                  base+0x13A78E0:bytes.fromhex('488b1d0199fb01440f28e6f3440f5925984e0401')})
  self.assertIsNotNone(resolver[b'resolve'](lua.globals().sr))
  # one changed byte (a moved global) or a cold page: no font
  regions[base+0x13A78F4]=bytes.fromhex('488b3deea8f601f3450f108ec4000000')
  self.assertIsNone(resolver[b'resolve'](lua.globals().sr))
  regions[base+0x13A78F4]=b''
  self.assertIsNone(resolver[b'resolve'](lua.globals().sr))
  regions[base+0x13A78F4]=bytes.fromhex('488b3deda8f601f3450f108ec4000000');lua.globals().accept=False
  self.assertIsNone(resolver[b'resolve'](lua.globals().sr))
  lua.globals().accept=True;regions[base+0x33611E8]=bytes(8)
  self.assertIsNone(resolver[b'resolve'](lua.globals().sr))
 def test_unavailable_native_module_keeps_fallback(self):
  lua=lua51.LuaRuntime(encoding=None)
  lua.execute(b"package.loadlib=function()return nil,'native loader refused' end;os.getenv=function()return 'C:/fixture' end")
  module=lua.execute((ROOT/'src/steam/font.lua').read_bytes())
  self.assertIsNone(module[b'new']()[b'resolve'](None))
if __name__=='__main__':unittest.main()
