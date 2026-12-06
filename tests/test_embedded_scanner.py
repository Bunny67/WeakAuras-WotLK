from pathlib import Path
import unittest
from lupa.lua51 import LuaRuntime
D=Path(__file__).resolve().parent
def env():
 l=LuaRuntime(unpack_returned_tuples=True);l.execute((D/'scanner_fixture.lua').read_text('utf-8'));l.execute((D.parent/'WeakAuras/Libs/LibGetFrame-1.0/LibGetFrame-1.0.lua').read_text('utf-8-sig'));l.execute('LGF=LibStub("LibGetFrame-1.0")');return l
class ScannerTests(unittest.TestCase):
    def test_oversized_child_count_never_calls_native_getchildren(self):
        l=env();l.execute('local n=0;function debugprofilestop()n=n+.01;return n end;UIParent.fakeCount=20000;LGF.GetUnitFrame("raid1");tick(10);assert((UIParent.childReads or 0)==0)')
    def test_empty_and_idle(self):
        l=env();self.assertEqual('IDLE',l.globals().start())
        l.execute('before=LGF.MortoizeScanFix.GetDiagnostics().operations;tick(1000)')
        self.assertTrue(l.eval('before==LGF.MortoizeScanFix.GetDiagnostics().operations and LGF.GetUnitFrame("raid1")==nil'))
    def test_wide_linear_resources(self):
        for width in [2500,5000]:
            with self.subTest(width=width):
                l=env();l.globals().namedButtons(width);l.globals().start()
                d=l.globals().LGF.MortoizeScanFix.GetDiagnostics()
                self.assertEqual(1,d.completed);self.assertEqual(width+1,d.maxNodes)
                self.assertLess(d.operations,20*width+100)
                self.assertLess(l.eval('collectgarbage("count")'),width*6+1000)
                self.assertTrue(l.eval('LGF.GetUnitFrame("player")~=nil'))
        l=env();l.execute('for j=1,4 do local p=make("Group"..j,nil,UIParent);for i=1,2500 do make("Unit"..j.."x"..i,"Button",p,"raid1")end end')
        l.globals().start();self.assertEqual(10005,l.globals().LGF.MortoizeScanFix.GetDiagnostics().maxNodes)
        self.assertEqual(1,l.globals().LGF.MortoizeScanFix.GetDiagnostics().completed)
    def test_extreme_width_is_rejected_before_native_return(self):
        l=env();l.globals().namedButtons(10000);l.globals().start()
        self.assertTrue(l.eval('engine().state=="DEGRADED" and (UIParent.childReads or 0)==0 and engine().stats.completed==0'))
    def test_postorder_and_depth_boundary(self):
        l=env();l.execute('parent=make("Parent","Button",UIParent,"raid1");child=make("Child","Button",parent,"raid2");sibling=make("Sibling","Button",UIParent,"raid1")')
        l.globals().start();self.assertEqual('Child,Parent,Sibling',l.eval('table.concat(T.unitReads,",")'))
        l=env();l.execute('local f=UIParent;for i=1,48 do f=make("Depth"..i,"Frame",f)end;allowed=make("Allowed","Button",f,"raid1");denied=make("Denied","Button",allowed,"raid2")')
        l.globals().start();self.assertTrue(l.eval('LGF.GetUnitFrame("raid1")==allowed and LGF.GetUnitFrame("raid2")==nil'))
    def test_failed_scan_preserves_cache_and_retry_stops(self):
        l=env();l.execute('good=make("Good","Button",UIParent,"raid1")');l.globals().start()
        l.execute('bad=make("Bad",nil,UIParent);bad.broken=true;T.events={};LGF.ScanForUnitFrames()')
        self.assertEqual('DEGRADED',l.globals().finish())
        self.assertTrue(l.eval('LGF.GetUnitFrame("raid1")==good and #T.events==0'))
        d=l.globals().LGF.MortoizeScanFix.GetDiagnostics();self.assertEqual(3,d.aborted);self.assertEqual(2,d.retries)
        l.execute('before=LGF.MortoizeScanFix.GetDiagnostics().started;for i=1,100 do event("RAID_ROSTER_UPDATE")end;tick(1000)')
        self.assertTrue(l.eval('before==LGF.MortoizeScanFix.GetDiagnostics().started and T.warnings==1'))
        l.execute('bad.broken=nil');l.globals().rescan();self.assertEqual('IDLE',l.globals().LGF.MortoizeScanFix.GetDiagnostics().state)
    def test_capacity_boundary_and_preflight(self):
        for count,completed in [(3,True),(4,True),(5,False)]:
            with self.subTest(nodes=count):
                l=env();l.execute('engine().limits.nodes=4')
                l.execute('for i=1,'+str(count-1)+' do make("Node"..i,nil,UIParent)end')
                l.globals().start();self.assertEqual(completed,l.globals().LGF.MortoizeScanFix.GetDiagnostics().completed==1)
        l=env();l.execute('UIParent.fakeCount=20000');l.globals().start()
        self.assertTrue(l.eval('(UIParent.childReads or 0)==0 and engine().state=="DEGRADED"'))
    def test_world_change_cancels_stale_job(self):
        l=env();l.execute('namedButtons(1000);LGF.GetUnitFrame("raid1");tick(2);old=engine().job;UIParent.children={};fresh=make("Fresh","Button",UIParent,"raid2");event("PLAYER_ENTERING_WORLD")')
        l.globals().finish();self.assertTrue(l.eval('LGF.GetUnitFrame("raid1")==nil and LGF.GetUnitFrame("raid2")==fresh and engine().job==nil'))
        self.assertEqual(1,l.globals().LGF.MortoizeScanFix.GetDiagnostics().completed)
    def test_atomic_callback_reentry_and_error_cleanup(self):
        l=env();l.execute('a=make("A","Button",UIParent,"raid1");b=make("B","Button",UIParent,"raid2");checked=false;LGF.RegisterCallback("test","GETFRAME_REFRESH",function()assert(LGF.GetUnitFrame("raid1")==a and LGF.GetUnitFrame("raid2")==b);if not checked then checked=true;LGF.ScanForUnitFrames()end;error("consumer")end)')
        l.globals().start();d=l.globals().LGF.MortoizeScanFix.GetDiagnostics()
        self.assertEqual(2,d.completed);self.assertEqual(2,d.callbackErrors);self.assertEqual('IDLE',d.state)
    def test_native_query_faults_never_publish_partial_results(self):
        for fault in ['GetChildren','GetName','SecureButton_GetUnit']:
            with self.subTest(fault=fault):
                l=env();l.execute('good=make("Good","Button",UIParent,"raid1")');l.globals().start()
                if fault=='SecureButton_GetUnit':l.execute('good.badUnit=true')
                else:l.execute('good.'+fault+'=function()error("native query fault")end')
                l.execute('T.events={};LGF.ScanForUnitFrames()');l.globals().finish()
                self.assertTrue(l.eval('engine().state=="DEGRADED" and engine().stats.completed==1 and #T.events==0 and engine().job==nil'))
    def test_world_change_during_diff_and_callback(self):
        l=env();l.execute('namedButtons(30);engine().limits.ops=1;LGF.GetUnitFrame("raid1")')
        for _ in range(1000):
            if l.globals().LGF.MortoizeScanFix.GetDiagnostics().state=='DIFFING':break
            l.globals().tick(1)
        self.assertEqual('DIFFING',l.globals().LGF.MortoizeScanFix.GetDiagnostics().state)
        l.execute('UIParent.children={};fresh=make("Fresh","Button",UIParent,"raid2");event("PLAYER_ENTERING_WORLD")')
        l.globals().finish();self.assertTrue(l.eval('LGF.GetUnitFrame("raid1")==nil and LGF.GetUnitFrame("raid2")==fresh and engine().stats.completed==1'))
        l.execute('LGF.RegisterCallback("world","GETFRAME_REFRESH",function()if not T.once then T.once=true;event("PLAYER_ENTERING_WORLD")end end)')
        l.globals().rescan();self.assertTrue(l.eval('engine().state=="IDLE" and engine().stats.completed==3'))
    def test_later_library_minor_invalidates_retained_marker(self):
        l=env();l.globals().start();l.execute('LibStub:NewLibrary("LibGetFrame-1.0",77);replacement=function()return "new"end;LGF.GetUnitFrame=replacement;event("RAID_ROSTER_UPDATE");tick(10)')
        self.assertFalse(l.globals().LGF.MortoizeScanFix.IsCurrent())
        self.assertTrue(l.eval('LGF.GetUnitFrame==replacement and engine()==nil and LGF.MortoizeScanFix.GetDiagnostics().state=="DISPOSED" and LGF.MortoizeScanFix.GetDiagnostics().superseded==77'))
    def test_worker_replacement_invalidates_marker(self):
        l=env();l.globals().start();l.execute('engine().frame:SetScript("OnUpdate",function()end)')
        self.assertFalse(l.globals().LGF.MortoizeScanFix.IsCurrent())
    def test_child_limit_boundary_and_clock_fallback(self):
        for count,completed in [(5999,True),(6000,True),(6001,False)]:
            with self.subTest(count=count):
                l=env();l.globals().namedButtons(count);l.globals().start()
                self.assertEqual(completed,l.globals().LGF.MortoizeScanFix.GetDiagnostics().completed==1)
        for clock in ['nil','function()return -GetTime()end','function()T.clock=(T.clock or 0)+0.4;return T.clock end']:
            with self.subTest(clock=clock):
                l=env();l.execute('debugprofilestop='+clock+';namedButtons(500);LGF.GetUnitFrame("raid1");tick(1)')
                self.assertLessEqual(l.globals().LGF.MortoizeScanFix.GetDiagnostics().operations,128)
                if 'T.clock' in clock:self.assertLess(l.globals().LGF.MortoizeScanFix.GetDiagnostics().operations,10)
                l.globals().finish();self.assertEqual(1,l.globals().LGF.MortoizeScanFix.GetDiagnostics().completed)
    def test_callback_event_order_and_unit_arguments(self):
        l=env();l.execute('f=make("Named","Button",UIParent,"raid1")');l.globals().start()
        l.execute('assert(T.events[1][1]=="GETFRAME_REFRESH" and T.events[2][1]=="FRAME_UNIT_UPDATE" and T.events[2][2]==f and T.events[2][3]=="raid1" and T.events[2][4]==nil);T.events={};f.unit="raid2"');l.globals().rescan()
        l.execute('assert(T.events[1][1]=="GETFRAME_REFRESH" and T.events[2][1]=="FRAME_UNIT_UPDATE" and T.events[2][3]=="raid2" and T.events[2][4]==nil);T.events={};f:Hide()');l.globals().rescan()
        l.execute('assert(T.events[1][1]=="GETFRAME_REFRESH" and T.events[2][1]=="FRAME_UNIT_REMOVED" and T.events[2][2]==f and T.events[2][3]=="raid2")')
if __name__=='__main__':unittest.main()
