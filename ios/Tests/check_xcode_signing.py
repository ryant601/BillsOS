"""Mac CI: verify both targets inherit local signing, and absence remains valid."""
import json
import sys
import plistlib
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


# The disposable CI preview has no signing team. Both installed Mac configurations
# must request the app's own Keychain group, scoped to the signing prefix.
project = (root/"Spareday.xcodeproj/project.pbxproj").read_text()
assert project.count("CODE_SIGN_ENTITLEMENTS = BillsOSMac/SignedMac.entitlements;") == 2
signed = plistlib.loads((root/"BillsOSMac/SignedMac.entitlements").read_bytes())
assert signed.pop("keychain-access-groups") == ["$(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)"]
assert signed.pop("com.apple.developer.aps-environment") == "development"
assert project.count("CODE_SIGN_ENTITLEMENTS = BillsOS/BillsOS.entitlements;") == 2
assert plistlib.loads((root/"BillsOS/BillsOS.entitlements").read_bytes())["aps-environment"] == "development"
assert signed == plistlib.loads((root/"BillsOSMac/BillsOSMac.entitlements").read_bytes())

check("com.billsos.personal")
try:
    local.write_text("DEVELOPMENT_TEAM = ABCDE12345\nBILLSOS_BUNDLE_ID = com.example.signingcheck\n")
    check("com.example.signingcheck","ABCDE12345")
finally:
    local.unlink(missing_ok=True)
print("App/widget signing inheritance and optional local configuration passed.")

# Check the shipped artwork as part of every native signing check.
subprocess.run([sys.executable, str(root/"scripts/check_brand.py")], check=True)
