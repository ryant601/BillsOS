"""Save the team already selected in Xcode without editing the tracked project."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

TEAM = re.compile(r"[A-Z0-9]{10}")
BUNDLE = re.compile(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+")


def read_config(path):
    if not path.exists():
        return {}
    values = {}
    for line in path.read_text().splitlines():
        match = re.fullmatch(r"\s*([A-Z_]+)\s*=\s*([^/\s]+)\s*(?://.*)?", line)
        if match:
            values[match[1]] = match[2]
    return values


def settings_for(objects, owner):
    config_list = objects.get(owner.get("buildConfigurationList"), {})
    return [objects[key].get("buildSettings", {})
            for key in config_list.get("buildConfigurations", [])]


def selected_settings(project):
    objects = project["objects"]
    root = objects[project["rootObject"]]
    targets = [(key, objects[key]) for key in root.get("targets", [])]
    app_id, app = next(((key, target) for key, target in targets
                        if target.get("name") == "Spareday"), (None, None))
    if app is None:
        raise ValueError("Could not find the Spareday app target.")
    app_settings = settings_for(objects, app)
    project_settings = settings_for(objects, root)
    teams = {str(row.get("DEVELOPMENT_TEAM", "")) for row in app_settings}
    teams = {team for team in teams if TEAM.fullmatch(team)}
    if len(teams) > 1:
        raise ValueError("Debug and Release have different teams. Select the same team for both in Xcode.")
    team = next(iter(teams), None)
    if not team:
        candidate = root.get("attributes", {}).get("TargetAttributes", {}).get(app_id, {}).get("DevelopmentTeam", "")
        team = candidate if TEAM.fullmatch(candidate) else None
    if not team:
        candidates = {str(row.get("DEVELOPMENT_TEAM", "")) for row in project_settings}
        candidates = {value for value in candidates if TEAM.fullmatch(value)}
        if len(candidates) == 1:
            team = candidates.pop()
    bundle = None
    for row in app_settings + project_settings:
        candidate = str(row.get("PRODUCT_BUNDLE_IDENTIFIER", ""))
        if BUNDLE.fullmatch(candidate):
            bundle = candidate
            break
        candidate = str(row.get("BILLSOS_BUNDLE_ID", ""))
        if BUNDLE.fullmatch(candidate):
            bundle = candidate
            break
    return team, bundle


def save_config(path, team, bundle):
    if not TEAM.fullmatch(team or ""):
        raise ValueError("A valid 10-character Apple team ID is required.")
    if not BUNDLE.fullmatch(bundle or ""):
        raise ValueError("Enter a valid app bundle identifier.")
    replacements = {"DEVELOPMENT_TEAM": team, "BILLSOS_BUNDLE_ID": bundle}
    lines = path.read_text().splitlines() if path.exists() else ["// Local Mac signing settings. Git ignores this file."]
    result = []
    written = set()
    for line in lines:
        match = re.match(r"\s*(DEVELOPMENT_TEAM|BILLSOS_BUNDLE_ID)\s*=", line)
        if match:
            key = match[1]
            if key not in written:
                result.append(key + " = " + replacements[key])
                written.add(key)
        else:
            result.append(line)
    for key, value in replacements.items():
        if key not in written:
            result.append(key + " = " + value)
    text = "\n".join(result) + "\n"
    path.parent.mkdir(parents=True, exist_ok=True)
    temp_path = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as stream:
            temp_path = Path(stream.name)
            stream.write(text)
        os.replace(temp_path, path)
    finally:
        if temp_path and temp_path.exists():
            temp_path.unlink()


def main():
    root = Path(__file__).resolve().parents[1]
    path = root / "Configuration" / "Local.xcconfig"
    existing = read_config(path)
    try:
        raw = subprocess.check_output(["/usr/bin/plutil", "-convert", "json", "-o", "-",
                                       str(root / "Spareday.xcodeproj" / "project.pbxproj")])
        team, bundle = selected_settings(json.loads(raw))
        team = (sys.argv[1] if len(sys.argv) > 1 else team) or existing.get("DEVELOPMENT_TEAM")
        bundle = (sys.argv[2] if len(sys.argv) > 2 else bundle) or existing.get("BILLSOS_BUNDLE_ID", "com.billsos.personal")
        if not team:
            raise ValueError("In Xcode, select BillsOS under TARGETS, choose your Team in Signing & Capabilities, then close Xcode and run Save-Signing.command again. You only need to do this once.")
        save_config(path, team, bundle)
        print("Saved signing for BillsOS and its widget on this Mac.")
        print("Reopen Xcode. Future Pull updates will keep this setting.")
    except (ValueError, OSError, subprocess.CalledProcessError, KeyError) as error:
        print("Signing was not changed. " + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
