from app.models import CatalogApp

# Curated catalog of popular iOS apps and their URL schemes for .mobileconfig Web Clips.
DEFAULT_APP_CATALOG: list[CatalogApp] = [
    CatalogApp(app_id="com.apple.mobilephone", display_name="Phone", url_scheme="tel://", glyph_hint="classic telephone handset", category="essentials"),
    CatalogApp(app_id="com.apple.MobileSMS", display_name="Messages", url_scheme="sms://", glyph_hint="speech bubble", category="essentials"),
    CatalogApp(app_id="com.apple.mobilesafari", display_name="Safari", url_scheme="x-web-search://", glyph_hint="compass needle", category="essentials"),
    CatalogApp(app_id="com.apple.camera", display_name="Camera", url_scheme="camera://", glyph_hint="camera aperture lens", category="essentials"),
    CatalogApp(app_id="com.apple.mobileslideshow", display_name="Photos", url_scheme="photos-redirect://", glyph_hint="stylized flower prism", category="essentials"),
    CatalogApp(app_id="com.apple.mobilemail", display_name="Mail", url_scheme="message://", glyph_hint="sealed envelope", category="essentials"),
    CatalogApp(app_id="com.apple.mobilenotes", display_name="Notes", url_scheme="mobilenotes://", glyph_hint="lined notepad", category="productivity"),
    CatalogApp(app_id="com.apple.mobilecal", display_name="Calendar", url_scheme="calshow://", glyph_hint="calendar page", category="productivity"),
    CatalogApp(app_id="com.apple.Maps", display_name="Maps", url_scheme="maps://", glyph_hint="folded map pin", category="utilities"),
    CatalogApp(app_id="com.apple.weather", display_name="Weather", url_scheme="weather://", glyph_hint="sun behind cloud", category="utilities"),
    CatalogApp(app_id="com.apple.Preferences", display_name="Settings", url_scheme="App-Prefs://", glyph_hint="interlocking gears", category="utilities"),
    CatalogApp(app_id="com.apple.mobiletimer", display_name="Clock", url_scheme="clock-alarm://", glyph_hint="minimalist clock dial", category="utilities"),
    CatalogApp(app_id="com.spotify.client", display_name="Spotify", url_scheme="spotify://", glyph_hint="sound waves disc", category="media"),
    CatalogApp(app_id="com.google.ios.youtube", display_name="YouTube", url_scheme="youtube://", glyph_hint="play triangle screen", category="media"),
    CatalogApp(app_id="com.burbn.instagram", display_name="Instagram", url_scheme="instagram://", glyph_hint="retro square camera", category="social"),
    CatalogApp(app_id="net.whatsapp.WhatsApp", display_name="WhatsApp", url_scheme="whatsapp://", glyph_hint="chat bubble phone", category="social"),
]


def select_catalog_apps(app_ids: list[str] | None = None) -> list[CatalogApp]:
    if not app_ids:
        return list(DEFAULT_APP_CATALOG)
    by_id = {app.app_id: app for app in DEFAULT_APP_CATALOG}
    selected = [by_id[aid] for aid in app_ids if aid in by_id]
    return selected or list(DEFAULT_APP_CATALOG)
