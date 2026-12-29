"""Verify the capability policy and the entry point used by the SDK at the title."""
import unittest

from lupa.lua54 import LuaRuntime
from test_main_ui import FIXTURE, SCRIPTS


class GameBuildTests(unittest.TestCase):
    def runtime(self):
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.globals().scripts_path = SCRIPTS.as_posix()
        lua.execute('package.path=scripts_path.."/?.lua;"..package.path')
        lua.execute('policy=require("paintmanager.game_build")')
        return lua

    def test_only_qualified_builds_admit_native_operations(self):
        resolve = self.runtime().eval("policy.for_build")
        for build in ("25982825", "27024100", "27464364", "99999999", "unknown", "", None, 27464364):
            with self.subTest(build=build):
                profile = resolve(build, "25982825")
                full = build in ("25982825", "27024100", "27464364")
                self.assertEqual(profile.limited, not full)
                for key in ("recipes", "inventory", "apply", "editor", "mirror"):
                    self.assertEqual(profile[key], full, key)
                self.assertEqual(profile.accountIni, build != "25982825")
        self.assertTrue(resolve("unknown", "unknown").limited)

    def test_changing_a_returned_profile_cannot_bypass_a_second_check(self):
        self.runtime().execute("""
        local p=policy.for_build("99999999","25982825")
        p.inventory=true; p.apply=true; p.mirror=true
        local next=policy.for_build("99999999","25982825")
        assert(not next.inventory and not next.apply and not next.mirror)
        """)

    def test_title_preferences_do_not_wait_for_a_loaded_save_on_ini_builds(self):
        for build in ("27024100", "27464364", "99999999", "unknown"):
            with self.subTest(build=build):
                lua = self.runtime()
                lua.execute(FIXTURE)
                lua.globals().buildId = build
                lua.execute("""
                fixtureDeveloperTools=false
                debug.getinfo=function()
                    return {source="@D:/Steam/steamapps/common/Voyage/Voyage/Binaries/Win64/ue4ss/Mods/PaintManager/Scripts/main.lua"}
                end
                io.open=function(path,mode)
                    assert(mode=="r" and path:match("appmanifest_1783560.acf$"))
                    if buildId=="unknown" then return nil end
                    return {read=function()return '"buildid" "'..buildId..'"' end, close=function()end}
                end
                ModRef={GetSharedVariable=function() end}
                local resolver=function() return "only-the-verified-account" end
                package.loaded["paintmanager.save_bridge"]={settings_paths=resolver}
                package.loaded["paintmanager.caretakerkit"]={connect=function(options)
                    owner=options
                    return {apply=function(changes) owner.publish(changes);return true end}
                end}
                start()
                assert(owner and owner.accountStore==resolver and not owner.sessionOnly)
                assert(owner.publish and not fixture_preferences.loaded and not ui)
                owner.publish({shipRadiusCm=4500})
                assert(config.ship_radius_cm==4500)
                """)
