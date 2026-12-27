from __future__ import annotations

import plistlib
import uuid
from pathlib import Path

from app.models import ThemeManifest

# Fixed top-level & per-app identifiers ensure installing a new theme's .mobileconfig
# automatically replaces the previous Theme Studio icon pack in place on iOS
# instead of duplicating 16 more icons on the Home Screen.
ACTIVE_PROFILE_IDENTIFIER = "com.themestudio.active-icon-pack"
ACTIVE_PROFILE_UUID = str(uuid.uuid5(uuid.NAMESPACE_DNS, ACTIVE_PROFILE_IDENTIFIER)).upper()


def build_mobileconfig_profile(manifest: ThemeManifest, theme_dir: Path) -> bytes:
    """Build an iOS Configuration Profile (.mobileconfig) that installs or replaces icons in place."""
    payloads: list[dict] = []

    for icon in manifest.slots.icon_pack.icons:
        if not icon.filename:
            continue
        icon_path = theme_dir / icon.filename
        if not icon_path.exists():
            continue

        icon_bytes = icon_path.read_bytes()
        clip_identifier = f"com.themestudio.webclip.{icon.app_id}"
        payloads.append(
            {
                "FullScreen": False,
                "Icon": icon_bytes,
                "IgnoreManifestScope": True,
                "IsRemovable": True,
                "Label": icon.display_name,
                "PayloadDescription": f"Custom {manifest.title} icon for {icon.display_name}",
                "PayloadDisplayName": f"{icon.display_name} ({manifest.title})",
                "PayloadIdentifier": clip_identifier,
                "PayloadOrganization": "Theme Studio",
                "PayloadType": "com.apple.webClip.managed",
                "PayloadUUID": str(uuid.uuid5(uuid.NAMESPACE_DNS, clip_identifier)).upper(),
                "PayloadVersion": 1,
                "Precomposed": True,
                "TargetApplicationBundleIdentifier": icon.app_id,
                "URL": icon.url_scheme,
            }
        )

    profile = {
        "PayloadContent": payloads,
        "PayloadDescription": (
            f"Installs or updates your active Theme Studio icon pack to '{manifest.title}' "
            f"({len(payloads)} icons, replaces previous Theme Studio icons in place)."
        ),
        "PayloadDisplayName": f"Theme Studio Icons — {manifest.title}",
        "PayloadIdentifier": ACTIVE_PROFILE_IDENTIFIER,
        "PayloadOrganization": "Theme Studio",
        "PayloadRemovalDisallowed": False,
        "PayloadType": "Configuration",
        "PayloadUUID": ACTIVE_PROFILE_UUID,
        "PayloadVersion": 1,
    }
    return plistlib.dumps(profile, fmt=plistlib.FMT_XML)
