from __future__ import annotations

import json
import threading
from pathlib import Path
from typing import Optional

from pydantic import BaseModel, Field

STARTER_FREE_CREDITS = 3

CREDIT_PACKS: dict[str, int] = {
    "com.themestudio.credits.10": 10,
    "com.themestudio.credits.30": 30,
    "com.themestudio.pro.monthly": 100,
}


class AccountQuota(BaseModel):
    user_id: str
    credits_remaining: int
    free_starter_credits: int = STARTER_FREE_CREDITS
    active_mode: str = Field(description="byok, managed, or local_demo")
    byok_configured: bool = False


class RedeemCreditsRequest(BaseModel):
    product_id: str
    transaction_id: str


class CreditLedger:
    """Thread-safe per-user managed credit ledger (file-backed; swap for Firestore/Postgres in prod)."""

    def __init__(self, ledger_path: Path) -> None:
        self.ledger_path = ledger_path
        self.ledger_path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()

    def _read(self) -> dict:
        if not self.ledger_path.is_file():
            return {"users": {}, "transactions": []}
        try:
            return json.loads(self.ledger_path.read_text(encoding="utf-8"))
        except Exception:
            return {"users": {}, "transactions": []}

    def _write(self, data: dict) -> None:
        self.ledger_path.write_text(json.dumps(data, indent=2), encoding="utf-8")

    def get_balance(self, user_id: str) -> int:
        with self._lock:
            data = self._read()
            users = data.setdefault("users", {})
            if user_id not in users:
                users[user_id] = STARTER_FREE_CREDITS
                self._write(data)
            return int(users[user_id])

    def consume(self, user_id: str, amount: int = 1) -> tuple[bool, int]:
        """Atomically deduct credits. Returns (allowed, remaining_balance)."""
        if amount <= 0:
            return True, self.get_balance(user_id)
        with self._lock:
            data = self._read()
            users = data.setdefault("users", {})
            balance = int(users.get(user_id, STARTER_FREE_CREDITS))
            if balance < amount:
                users[user_id] = balance
                self._write(data)
                return False, balance
            new_balance = balance - amount
            users[user_id] = new_balance
            self._write(data)
            return True, new_balance

    def refund(self, user_id: str, amount: int = 1) -> int:
        with self._lock:
            data = self._read()
            users = data.setdefault("users", {})
            balance = int(users.get(user_id, STARTER_FREE_CREDITS)) + max(0, amount)
            users[user_id] = balance
            self._write(data)
            return balance

    def redeem_pack(self, user_id: str, product_id: str, transaction_id: str) -> tuple[int, int]:
        """Idempotently credit a StoreKit 2 purchase. Returns (credits_added, new_balance)."""
        credits_to_add = CREDIT_PACKS.get(product_id)
        if credits_to_add is None:
            raise ValueError(f"Unknown product_id: {product_id}")

        with self._lock:
            data = self._read()
            txns: list[str] = data.setdefault("transactions", [])
            users = data.setdefault("users", {})
            current = int(users.get(user_id, STARTER_FREE_CREDITS))
            if transaction_id in txns:
                return 0, current
            txns.append(transaction_id)
            new_balance = current + credits_to_add
            users[user_id] = new_balance
            self._write(data)
            return credits_to_add, new_balance


async def verify_gemini_api_key(api_key: str) -> tuple[bool, str]:
    """Ephemerally verify a user-provided Gemini API key without storing or logging it."""
    cleaned = api_key.strip()
    if len(cleaned) < 10:
        return False, "API key looks too short."
    try:
        from google import genai

        client = genai.Client(api_key=cleaned)
        # Lightweight metadata call to confirm the key is accepted by Google AI Studio.
        models = list(client.models.list(config={"page_size": 1}))
        if models:
            return True, "Connected to your Google AI Studio quota."
        return True, "Key accepted."
    except Exception as exc:
        msg = str(exc)
        if "API_KEY_INVALID" in msg or "400" in msg or "401" in msg or "403" in msg:
            return False, "Invalid or unauthorized Gemini API key."
        return False, "Could not reach Gemini API right now (check network or key)."
