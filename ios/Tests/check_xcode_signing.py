"""Mac CI: verify both targets inherit local signing, and absence remains valid."""
import json
from pathlib import Path
import subprocess

root=Path(__file__).resolve().parents[1]
local=root/"Configuration"/"Local.xcconfig"
if local.exists():
    raise SystemExit("Run this check in a clean checkout; it will not replace an existing local config.")


def check(bundle, team=None):
    result=subprocess.check_output(["xcodebuild","-project",str(root/"Spareday.xcodeproj"),"-alltargets","-configuration","Debug","-sdk","iphonesimulator","-showBuildSettings","-json","CODE_SIGNING_ALLOWED=NO"],stderr=subprocess.DEVNULL)
    settings={row["target"]:row["buildSettings"] for row in json.loads(result)}
    assert settings["Spareday"]["PRODUCT_BUNDLE_IDENTIFIER"]==bundle
    assert settings["SparedayWidget"]["PRODUCT_BUNDLE_IDENTIFIER"]==bundle+".widget"
    for name in ["Spareday","SparedayWidget"]:
        assert settings[name]["TARGETED_DEVICE_FAMILY"] == "1", name
    if team:
        for name in ["Spareday","SparedayWidget"]:
            assert settings[name]["DEVELOPMENT_TEAM"]==team,name


check("com.billsos.personal")
try:
    local.write_text("DEVELOPMENT_TEAM = ABCDE12345\nBILLSOS_BUNDLE_ID = com.example.signingcheck\n")
    check("com.example.signingcheck","ABCDE12345")
finally:
    local.unlink(missing_ok=True)
print("App/widget signing inheritance and optional local configuration passed.")
