#!/usr/bin/env python3
"""Checks a built PencilTutor.app for what App Store Connect rejects on upload, before any upload is tried.

Usage: check_app_bundle.py <path to PencilTutor.app> <expected build number>
Prints one line per check (pass or FAIL with the reason) and exits 1 if any check failed.
"""
import plistlib
import sys
from pathlib import Path


def main() -> int:
    app = Path(sys.argv[1])
    expected_build = sys.argv[2]
    info = plistlib.loads((app / "Info.plist").read_bytes())
    icons = info.get("CFBundleIcons~ipad", {}).get("CFBundlePrimaryIcon", {})
    server_url = str(info.get("SERVER_URL", ""))
    version = str(info.get("CFBundleShortVersionString", ""))
    checks = [
        ("bundle id set", bool(info.get("CFBundleIdentifier")) and "$(" not in info.get("CFBundleIdentifier", ""),
         f"CFBundleIdentifier={info.get('CFBundleIdentifier')!r}"),
        ("version is numbers and dots", version.replace(".", "").isdigit() and version.count(".") <= 2,
         f"CFBundleShortVersionString={version!r}"),
        ("build number is the one this run set", str(info.get("CFBundleVersion")) == expected_build,
         f"CFBundleVersion={info.get('CFBundleVersion')!r}, expected {expected_build!r}"),
        ("export compliance answered (HTTPS only)", info.get("ITSAppUsesNonExemptEncryption") is False,
         f"ITSAppUsesNonExemptEncryption={info.get('ITSAppUsesNonExemptEncryption')!r}"),
        ("iPad only", info.get("UIDeviceFamily") == [2], f"UIDeviceFamily={info.get('UIDeviceFamily')!r}"),
        ("app icon compiled into the asset catalog", icons.get("CFBundleIconName") == "AppIcon" and (app / "Assets.car").exists(),
         f"CFBundleIcons~ipad={icons!r}, Assets.car exists={(app / 'Assets.car').exists()}"),
        ("privacy manifest bundled", (app / "PrivacyInfo.xcprivacy").exists(), "PrivacyInfo.xcprivacy missing from the app"),
        ("microphone purpose string", bool(info.get("NSMicrophoneUsageDescription")), "NSMicrophoneUsageDescription missing"),
        ("launch screen", "UILaunchScreen" in info, "UILaunchScreen missing"),
        ("all four iPad orientations (multitasking)", len(info.get("UISupportedInterfaceOrientations~ipad", [])) == 4,
         f"UISupportedInterfaceOrientations~ipad={info.get('UISupportedInterfaceOrientations~ipad')!r}"),
        ("server address is the production https one", server_url.startswith("https://") and "$(" not in server_url,
         f"SERVER_URL={server_url!r}"),
    ]
    failed = 0
    for name, ok, detail in checks:
        print(f"{'pass' if ok else 'FAIL'}: {name}" + ("" if ok else f" ({detail})"))
        failed += 0 if ok else 1
    print(f"app bundle checks: {len(checks) - failed} passed, {failed} failed; version {version} build {info.get('CFBundleVersion')}"
          f" bundle id {info.get('CFBundleIdentifier')}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
