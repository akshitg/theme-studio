from pathlib import Path
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    gemini_api_key: str = ""
    youtube_api_key: str = ""

    gemini_text_model: str = "gemini-3.8-flash"
    gemini_image_model: str = "gemini-nano-banana-3"
    gemini_audio_model: str = "lyria-3.5"

    storage_dir: Path = Path("./data/themes")
    base_url: str = "http://localhost:8000"
    max_upload_mb: int = 25
    ringtone_max_seconds: float = 29.5

    @property
    def ai_enabled(self) -> bool:
        return bool(self.gemini_api_key.strip())


settings = Settings()
