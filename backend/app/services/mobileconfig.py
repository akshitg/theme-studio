from __future__ import annotations

import plistlib
import uuid
from pathlib import Path

from app.models import ThemeManifest


def build_mobileconfig_profile(manifest: ThemeManifest, theme_dir: Path) -> bytes:
    """Build an iOS Configuration Profile (.mobileconfig) installing all custom icons as Web Clips."""
    payloads: list[dict] = []

    for icon in manifest.slots.icon_pack.icons:
        if not icon.filename:
            continue
        icon_path = theme_dir / icon.filename
        if not icon_path.exists():
            continue

        icon_bytes = icon_path.read_bytes()
        payloads.append(
            {
                "FullScreen": False,
                "Icon": icon_bytes,
                "IgnoreManifestScope": True,
                "IsRemovable": True,
                "Label": icon.display_name,
                "PayloadDescription": f"Custom {manifest.title} icon for {icon.display_name}",
                "PayloadDisplayName": f"{icon.display_name} ({manifest.title})",
                "PayloadIdentifier": f"com.themestudio.webclip.{manifest.theme_id}.{icon.app_id}",
                "PayloadOrganization": "Theme Studio",
                "PayloadType": "com.apple.webClip.managed",
                "PayloadUUID": str(uuid.uuid5(uuid.NAMESPACE_DNS, f"{manifest.theme_id}:{icon.app_id}")).upper(),
                "PayloadVersion": 1,
                "Precomposed": True,
                "TargetApplicationBundleIdentifier": icon.app_id,
                "URL": icon.url_scheme,
            }
        )

    profile = {
        "PayloadContent": payloads,
        "PayloadDescription": f"Installs the '{manifest.title}' Home Screen icon pack ({len(payloads)} icons).",
        "PayloadDisplayName": f"{manifest.title} Icon Pack",
        "PayloadIdentifier": f"com.themestudio.profile.{manifest.theme_id}",
        "PayloadOrganization": "Theme Studio",
        "PayloadRemovalDisallowed": False,
        "PayloadType": "Configuration",
        "PayloadUUID": str(uuid.uuid5(uuid.NAMESPACE_DNS, f"profile:{manifest.theme_id}")).upper(),
        "PayloadVersion": 1,
    }
    return plistlib.dumps(profile, fmt=plistlib.FMT_XML)
