import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("signing", Path(__file__).resolve().parents[1] / "scripts" / "save_signing.py")
signing = importlib.util.module_from_spec(spec)
spec.loader.exec_module(signing)


def fixture():
    return {"rootObject":"project","objects":{
        "project":{"targets":["app","widget"],"buildConfigurationList":"project-configs","attributes":{"TargetAttributes":{}}},
        "project-configs":{"buildConfigurations":["project-debug"]},
        "project-debug":{"buildSettings":{}},
        "app":{"name":"Spareday","buildConfigurationList":"app-configs"},
        "widget":{"name":"SparedayWidget"},
        "app-configs":{"buildConfigurations":["debug","release"]},
        "debug":{"buildSettings":{"DEVELOPMENT_TEAM":"ABCDE12345","PRODUCT_BUNDLE_IDENTIFIER":"com.example.personal"}},
        "release":{"buildSettings":{"DEVELOPMENT_TEAM":"ABCDE12345","PRODUCT_BUNDLE_IDENTIFIER":"com.example.personal"}}
    }}


class SigningTests(unittest.TestCase):
    def test_uses_app_selection_and_literal_bundle(self):
        self.assertEqual(signing.selected_settings(fixture()), ("ABCDE12345","com.example.personal"))

    def test_xcode_attribute_fallback_and_inherited_bundle(self):
        data=fixture()
        for key in ["debug","release"]:
            data["objects"][key]["buildSettings"]={"PRODUCT_BUNDLE_IDENTIFIER":"$(BILLSOS_BUNDLE_ID)"}
        data["objects"]["project"]["attributes"]["TargetAttributes"]={"app":{"DevelopmentTeam":"ZYXWV98765"}}
        self.assertEqual(signing.selected_settings(data),("ZYXWV98765",None))

    def test_conflicting_teams_are_not_silently_chosen(self):
        data=fixture()
        data["objects"]["release"]["buildSettings"]["DEVELOPMENT_TEAM"]="ZYXWV98765"
        with self.assertRaises(ValueError):
            signing.selected_settings(data)

    def test_atomic_saved_config_is_repeatable_and_preserves_other_local_settings(self):
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/"Local.xcconfig"
            path.write_text("// My Mac\nCUSTOM_SETTING = keep\nDEVELOPMENT_TEAM = ZYXWV98765\n")
            signing.save_config(path,"ABCDE12345","com.example.personal")
            text=path.read_text()
            signing.save_config(path,"ABCDE12345","com.example.personal")
            self.assertEqual(path.read_text(),text)
            self.assertIn("CUSTOM_SETTING = keep",text)
            self.assertEqual(signing.read_config(path)["DEVELOPMENT_TEAM"],"ABCDE12345")
            with self.assertRaises(ValueError):
                signing.save_config(path,"bad-team","com.example.personal")
            self.assertEqual(path.read_text(),text)


if __name__ == "__main__":
    unittest.main()
