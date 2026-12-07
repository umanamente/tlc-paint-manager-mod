"""Real SDK file adapter, account isolation and one-time migration from a v0.3 library."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from lupa.lua54 import LuaRuntime

SCRIPTS = Path(__file__).resolve().parents[1] / "src/PaintManager/Scripts"


class KitSettingsTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.lua = LuaRuntime(unpack_returned_tuples=True)
        self.lua.globals().scripts = SCRIPTS.as_posix()
        self.lua.globals().library = (self.root / "PaintManager.library.json").as_posix()
        self.lua.execute("""
            package.path=scripts.."/?.lua;"..package.path
            local Format=require("paintmanager.kit_preferences")
            local Module=require("paintmanager.kit_account_settings")
            local doc=require("paintmanager.state_document")
            fields=Format.fields(function(key) return key end)
            function reset()
                store=Module.new(fields,function() return library end)
                repeat store.step() until not store.loading()
            end
            function oldLibrary()
                local value=doc.new()
                value.sections.settings.data.showNames=true
                value.sections.settings.data.shipRadiusCm=3750
                local j=doc.begin_encode(value)
                repeat j:step_one() until j:get_progress().state ~= "running"
                local file=assert(io.open(library,"wb"))
                assert(file:write(assert(j:get_encoded()))); assert(file:close())
            end
        """)

    def test_migrate_once_restart_and_reject_stale_account_and_clock(self):
        self.lua.execute("oldLibrary()")
        old = self.root / "PaintManager.library.json"
        original = old.read_bytes()
        self.lua.execute("""
            reset()
            local v,rev=store.read()
            assert(v.showNames==true and v.shipRadiusMeters==37.5)
            assert(not store.apply({paintTransferQuantity="1.5"},rev))
            assert(not store.apply({uiLanguage="unknown"},rev))
            assert(store.apply({showNames=false,paintTransferQuantity="all",uiLanguage="ru"},rev))
            assert(not store.apply({showNames=true},rev))
            reset()
            v,rev=store.read()
            assert(v.showNames==false and v.paintTransferQuantity=="all" and v.uiLanguage=="ru")
            library=nil
            assert(not store.apply({showNames=true},rev))
            assert(not store.read())
        """)
        self.assertEqual(old.read_bytes(), original)

    def test_relabel_preserves_session_settings_and_does_not_rebind_the_key(self):
        self.lua.execute("""
            local sdk=require("paintmanager.vendor.CaretakerKitClient")
            local connect=sdk.connect
            local language="en"
            local registrations=0
            Key={F10=121}; ModifierKey={CONTROL=1,ALT=3}
            function RegisterKeyBind() registrations=registrations+1 end
            function LoopInGameThreadWithDelay() return 1 end
            sdk.connect=function(info)
                local mod=assert(connect(info))
                local define=mod.settings.define
                mod.settings.define=function(id,spec)
                    label=spec.fields[1].label
                    return define(id,spec)
                end
                return mod
            end
            local integration=require("paintmanager.caretakerkit").connect({
                version="0.4.0-dev.1", shortcut="Ctrl+Alt+F10", sessionOnly=true,
                text=function(key) return language.." "..key end,
                language=function() return language end, writing=function() return false end,
                toggle=function() end, openSettings=function() end,
                publish=function(values) snapshot=values end,
            })
            assert(integration.apply({showNames=true}))
            language="ru"
            integration.refresh()
            assert(label=="ru ui.settings.names" and snapshot.showNames and registrations==1)
            integration:disconnect()
        """)

    def test_future_settings_file_is_preserved(self):
        ini = self.root / "PaintManager.settings.ini"
        future = b"formatVersion=2\nshowNames=false\n"
        ini.write_bytes(future)
        self.lua.execute("""
            reset()
            local value,reason=store.read()
            assert(not value and reason=="settings_schema_version")
            assert(not store.apply({showNames=true},""))
        """)
        self.assertEqual(ini.read_bytes(), future)

    def test_invalid_source_blocks_writes_and_keeps_input(self):
        path = self.root / "PaintManager.library.json"
        path.write_bytes(b"{bad")
        self.lua.execute("""
            reset()
            local v,reason=store.read()
            assert(not v and reason=="settings_import_failed")
            assert(not store.apply({showNames=true},""))
        """)
        self.assertEqual(path.read_bytes(), b"{bad")
        self.assertFalse((self.root / "PaintManager.settings.ini").exists())
