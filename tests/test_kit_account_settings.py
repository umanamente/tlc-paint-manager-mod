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
            local registrations, definitions=0,0
            Key={F10=121}; ModifierKey={CONTROL=1,ALT=3}
            function RegisterKeyBind() registrations=registrations+1 end
            function LoopInGameThreadWithDelay() return 1 end
            sdk.connect=function(info)
                local mod=assert(connect(info))
                local define=mod.settings.define
                mod.settings.define=function(id,spec)
                    definitions=definitions+1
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
            assert(integration.apply({showNames=true,uiLanguage="ru"}))
            language="ru"
            integration.refresh()
            assert(label.resolve()==require("paintmanager.i18n").text_for("ru","ui.settings.names"))
            assert(snapshot.showNames and registrations==1 and definitions==1)
            integration:disconnect()
        """)

    def test_first_menu_edit_survives_creation_of_the_first_save_directory(self):
        account = self.root / "SaveGames" / "76500000000000001"
        early = self.root / "PaintManager.76500000000000001.settings.ini"
        self.lua.globals().library = (account / "PaintManager.library.json").as_posix()
        self.lua.globals().early = early.as_posix()
        self.lua.execute("""
            function reopen()
                store=require("paintmanager.kit_account_settings").new(fields,function()
                    return library,early,has_directory==true
                end)
                repeat store.step() until not store.loading()
            end
            reopen()
            local v,s=store.read()
            assert(v and not next(v))
            assert(store.apply({shipRadiusMeters=50},s))
        """)
        self.assertFalse(account.exists())
        self.assertTrue(early.is_file())
        account.mkdir(parents=True)
        self.lua.execute("""
            has_directory=true
            reopen()
            local v,s=store.read()
            assert(v.shipRadiusMeters==50)
            assert(store.apply({shipRadiusMeters=45},s))
        """)
        self.assertFalse((account / "PaintManager.settings.ini").exists())
        self.assertIn("shipRadiusMeters=45", early.read_text())
        early.unlink()
        self.lua.execute("reopen(); assert(store.read().shipRadiusMeters==50)")

    def test_switching_accounts_rejects_old_edits_even_with_identical_settings(self):
        first = self.root / "PaintManager.settings.ini"
        second = self.root / "other" / first.name
        second.parent.mkdir()
        for ini in (first, second):
            ini.write_text("formatVersion=1\nshowNames=true\n", encoding="utf-8")
        self.lua.globals().other = (second.parent / "PaintManager.library.json").as_posix()
        self.lua.execute("""
            reset()
            local _, old = store.read()
            library = other
            local ok, reason = store.apply({showNames=false}, old)
            assert(not ok and reason=="settings_conflict")
            local values, current = store.read()
            assert(values.showNames and old ~= current)
            assert(store.apply({showNames=false}, current))
        """)
        self.assertIn("showNames=true", first.read_text())
        self.assertIn("showNames=false", second.read_text())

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
