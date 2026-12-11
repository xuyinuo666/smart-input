#!/usr/bin/env python3
"""Zero-dependency SmartInput E2EE Cloud Clipboard Sync CLI Agent.

Works on Windows, macOS, and Linux with Python 3 standard library only
(uses `cryptography` if installed, otherwise uses built-in NIST SP 800-38D
pure-Python AES-256-GCM).
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import hmac
import json
import os
import platform
import shutil
import socket
import ssl
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from typing import Any

AAD_BYTES = b"smartinput-clipboard-v1"

# --- Pure-Python NIST SP 800-38D AES-256-GCM ---

_SBOX = (
    0x63, 0x7C, 0x77, 0x7B, 0xF2, 0x6B, 0x6F, 0xC5, 0x30, 0x01, 0x67, 0x2B, 0xFE, 0xD7, 0xAB, 0x76,
    0xCA, 0x82, 0xC9, 0x7D, 0xFA, 0x59, 0x47, 0xF0, 0xAD, 0xD4, 0xA2, 0xAF, 0x9C, 0xA4, 0x72, 0xC0,
    0xB7, 0xFD, 0x93, 0x26, 0x36, 0x3F, 0xF7, 0xCC, 0x34, 0xA5, 0xE5, 0xF1, 0x71, 0xD8, 0x31, 0x15,
    0x04, 0xC7, 0x23, 0xC3, 0x18, 0x96, 0x05, 0x9A, 0x07, 0x12, 0x80, 0xE2, 0xEB, 0x27, 0xB2, 0x75,
    0x09, 0x83, 0x2C, 0x1A, 0x1B, 0x6E, 0x5A, 0xA0, 0x52, 0x3B, 0xD6, 0xB3, 0x29, 0xE3, 0x2F, 0x84,
    0x53, 0xD1, 0x00, 0xED, 0x20, 0xFC, 0xB1, 0x5B, 0x6A, 0xCB, 0xBE, 0x39, 0x4A, 0x4C, 0x58, 0xCF,
    0xD0, 0xEF, 0xAA, 0xFB, 0x43, 0x4D, 0x33, 0x85, 0x45, 0xF9, 0x02, 0x7F, 0x50, 0x3C, 0x9F, 0xA8,
    0x51, 0xA3, 0x40, 0x8F, 0x92, 0x9D, 0x38, 0xF5, 0xBC, 0xB6, 0xDA, 0x21, 0x10, 0xFF, 0xF3, 0xD2,
    0xCD, 0x0C, 0x13, 0xEC, 0x5F, 0x97, 0x44, 0x17, 0xC4, 0xA7, 0x7E, 0x3D, 0x64, 0x5D, 0x19, 0x73,
    0x60, 0x81, 0x4F, 0xDC, 0x22, 0x2A, 0x90, 0x88, 0x46, 0xEE, 0xB8, 0x14, 0xDE, 0x5E, 0x0B, 0xDB,
    0xE0, 0x32, 0x3A, 0x0A, 0x49, 0x06, 0x24, 0x5C, 0xC2, 0xD3, 0xAC, 0x62, 0x91, 0x95, 0xE4, 0x79,
    0xE7, 0xC8, 0x37, 0x6D, 0x8D, 0xD5, 0x4E, 0xA9, 0x6C, 0x56, 0xF4, 0xEA, 0x65, 0x7A, 0xAE, 0x08,
    0xBA, 0x78, 0x25, 0x2E, 0x1C, 0xA6, 0xB4, 0xC6, 0xE8, 0xDD, 0x74, 0x1F, 0x4B, 0xBD, 0x8B, 0x8A,
    0x70, 0x3E, 0xB5, 0x66, 0x48, 0x03, 0xF6, 0x0E, 0x61, 0x35, 0x57, 0xB9, 0x86, 0xC1, 0x1D, 0x9E,
    0xE1, 0xF8, 0x98, 0x11, 0x69, 0xD9, 0x8E, 0x94, 0x9B, 0x1E, 0x87, 0xE9, 0xCE, 0x55, 0x28, 0xDF,
    0x8C, 0xA1, 0x89, 0x0D, 0xBF, 0xE6, 0x42, 0x68, 0x41, 0x99, 0x2D, 0x0F, 0xB0, 0x54, 0xBB, 0x16,
)
_RCON = (0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1B, 0x36)
_GF_R = 0xE1000000000000000000000000000000


def _xtime(a: int) -> int:
    return ((a << 1) ^ 0x1B) & 0xFF if (a & 0x80) else (a << 1) & 0xFF


def _aes256_expand_key(key: bytes) -> list[int]:
    if len(key) != 32:
        raise ValueError("AES-256 requires a 32-byte key")
    rk = list(key)
    rcon_idx = 1
    while len(rk) < 240:
        t = rk[-4:]
        if len(rk) % 32 == 0:
            t = [_SBOX[t[1]] ^ _RCON[rcon_idx], _SBOX[t[2]], _SBOX[t[3]], _SBOX[t[0]]]
            rcon_idx += 1
        elif len(rk) % 32 == 16:
            t = [_SBOX[b] for b in t]
        base = len(rk) - 32
        for i in range(4):
            rk.append(rk[base + i] ^ t[i])
    return rk


def _aes256_encrypt_block(rk: list[int], block: bytes) -> bytes:
    s = [block[i] ^ rk[i] for i in range(16)]
    for rnd in range(1, 15):
        for i in range(16):
            s[i] = _SBOX[s[i]]
        s[1], s[5], s[9], s[13] = s[5], s[9], s[13], s[1]
        s[2], s[10] = s[10], s[2]
        s[6], s[14] = s[14], s[6]
        s[15], s[11], s[7], s[3] = s[11], s[7], s[3], s[15]
        if rnd < 14:
            for c in range(0, 16, 4):
                a0, a1, a2, a3 = s[c], s[c + 1], s[c + 2], s[c + 3]
                u = a0 ^ a1 ^ a2 ^ a3
                s[c] ^= u ^ _xtime(a0 ^ a1)
                s[c + 1] ^= u ^ _xtime(a1 ^ a2)
                s[c + 2] ^= u ^ _xtime(a2 ^ a3)
                s[c + 3] ^= u ^ _xtime(a3 ^ a0)
        ro = rnd * 16
        for i in range(16):
            s[i] ^= rk[ro + i]
    return bytes(s)


def _gf_mul(x: int, y: int) -> int:
    z = 0
    v = y
    for i in range(127, -1, -1):
        if (x >> i) & 1:
            z ^= v
        v = (v >> 1) ^ _GF_R if (v & 1) else (v >> 1)
    return z


def _ghash(h_int: int, aad: bytes, data: bytes) -> bytes:
    y = 0
    for chunk_source in (aad, data):
        for off in range(0, len(chunk_source), 16):
            blk = chunk_source[off : off + 16]
            if len(blk) < 16:
                blk = blk + b"\x00" * (16 - len(blk))
            y = _gf_mul(y ^ int.from_bytes(blk, "big"), h_int)
    len_blk = (len(aad) * 8).to_bytes(8, "big") + (len(data) * 8).to_bytes(8, "big")
    y = _gf_mul(y ^ int.from_bytes(len_blk, "big"), h_int)
    return y.to_bytes(16, "big")


def _inc32(cb: bytes) -> bytes:
    ctr = (int.from_bytes(cb[12:16], "big") + 1) & 0xFFFFFFFF
    return cb[:12] + ctr.to_bytes(4, "big")


def _gctr(rk: list[int], icb: bytes, data: bytes) -> bytes:
    if not data:
        return b""
    out = bytearray(len(data))
    cb = icb
    for off in range(0, len(data), 16):
        ks = _aes256_encrypt_block(rk, cb)
        end = min(off + 16, len(data))
        for i in range(off, end):
            out[i] = data[i] ^ ks[i - off]
        cb = _inc32(cb)
    return bytes(out)


def _compute_j0(h_int: int, iv: bytes) -> bytes:
    if len(iv) == 12:
        return iv + b"\x00\x00\x00\x01"
    return _ghash(h_int, b"", iv)


def pure_aes256_gcm_encrypt(
    key: bytes, iv: bytes, plaintext: bytes, aad: bytes = b""
) -> tuple[bytes, bytes]:
    """Pure-Python NIST SP 800-38D AES-256-GCM encryption returning (ciphertext, tag)."""
    if not iv:
        raise ValueError("IV/nonce cannot be empty")
    rk = _aes256_expand_key(key)
    h_int = int.from_bytes(_aes256_encrypt_block(rk, b"\x00" * 16), "big")
    j0 = _compute_j0(h_int, iv)
    ct = _gctr(rk, _inc32(j0), plaintext)
    s = _ghash(h_int, aad, ct)
    tag = _gctr(rk, j0, s)
    return ct, tag


def pure_aes256_gcm_decrypt(
    key: bytes, iv: bytes, ciphertext: bytes, tag: bytes, aad: bytes = b""
) -> bytes:
    """Pure-Python NIST SP 800-38D AES-256-GCM decryption verifying 16-byte tag."""
    if not iv:
        raise ValueError("IV/nonce cannot be empty")
    if len(tag) != 16:
        raise ValueError("GCM tag must be 16 bytes")
    rk = _aes256_expand_key(key)
    h_int = int.from_bytes(_aes256_encrypt_block(rk, b"\x00" * 16), "big")
    j0 = _compute_j0(h_int, iv)
    s = _ghash(h_int, aad, ciphertext)
    expected_tag = _gctr(rk, j0, s)
    if not hmac.compare_digest(expected_tag, tag):
        raise ValueError("AES-GCM authentication failed")
    return _gctr(rk, _inc32(j0), ciphertext)


try:
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM as _CryptoAESGCM
except ImportError:  # pragma: no cover
    _CryptoAESGCM = None


def derive_key(secret_key: str) -> bytes:
    return hashlib.sha256(secret_key.encode("utf-8")).digest()


def compute_content_hash(text: str, secret_key: str) -> str:
    key = derive_key(secret_key)
    return hmac.new(key, text.encode("utf-8"), hashlib.sha256).hexdigest()


def encrypt_payload(
    text: str,
    secret_key: str,
    nonce: bytes | None = None,
    force_pure_python: bool = False,
) -> str:
    key = derive_key(secret_key)
    iv = os.urandom(12) if nonce is None else nonce
    if len(iv) != 12:
        raise ValueError("Nonce must be exactly 12 bytes")
    plaintext = json.dumps({"text": text}, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    if _CryptoAESGCM is not None and not force_pure_python:
        combined_ct_tag = _CryptoAESGCM(key).encrypt(iv, plaintext, AAD_BYTES)
        combined = iv + combined_ct_tag
    else:
        ct, tag = pure_aes256_gcm_encrypt(key, iv, plaintext, AAD_BYTES)
        combined = iv + ct + tag
    return base64.b64encode(combined).decode("ascii")


def decrypt_payload(
    payload_b64: str,
    secret_key: str,
    force_pure_python: bool = False,
) -> str:
    raw = base64.b64decode(payload_b64.encode("ascii"), validate=True)
    if len(raw) < 28:
        raise ValueError("Encrypted payload too short")
    iv = raw[:12]
    key = derive_key(secret_key)
    if _CryptoAESGCM is not None and not force_pure_python:
        plain = _CryptoAESGCM(key).decrypt(iv, raw[12:], AAD_BYTES)
    else:
        ct = raw[12:-16]
        tag = raw[-16:]
        plain = pure_aes256_gcm_decrypt(key, iv, ct, tag, AAD_BYTES)
    obj = json.loads(plain.decode("utf-8"))
    if not isinstance(obj, dict) or not isinstance(obj.get("text"), str):
        raise ValueError("Decrypted payload missing 'text' string")
    return obj["text"]


# --- Cross-Platform Clipboard Access ---


def read_system_clipboard() -> str:
    system = platform.system()
    if system == "Windows":
        cmd = [
            "powershell",
            "-NoProfile",
            "-Command",
            "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; Get-Clipboard -Raw",
        ]
        res = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", check=True)
        return res.stdout
    if system == "Darwin":
        env = dict(os.environ, LANG="en_US.UTF-8", LC_ALL="en_US.UTF-8")
        res = subprocess.run(["pbpaste"], capture_output=True, text=True, encoding="utf-8", env=env, check=True)
        return res.stdout
    # Linux / BSD
    if os.environ.get("WAYLAND_DISPLAY") and shutil.which("wl-paste"):
        res = subprocess.run(["wl-paste", "--no-newline"], capture_output=True, text=True, encoding="utf-8")
        if res.returncode == 0:
            return res.stdout
    if shutil.which("xclip"):
        res = subprocess.run(
            ["xclip", "-selection", "clipboard", "-o"],
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
        if res.returncode == 0:
            return res.stdout
    if shutil.which("xsel"):
        res = subprocess.run(
            ["xsel", "--clipboard", "--output"],
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
        if res.returncode == 0:
            return res.stdout
    raise RuntimeError("No supported clipboard reader found (wl-paste, xclip, or xsel)")


def write_system_clipboard(text: str) -> None:
    system = platform.system()
    if system == "Windows":
        b64 = base64.b64encode(text.encode("utf-8")).decode("ascii")
        ps_cmd = (
            f"[System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String('{b64}')) "
            "| Set-Clipboard"
        )
        subprocess.run(["powershell", "-NoProfile", "-Command", ps_cmd], check=True)
        return
    if system == "Darwin":
        env = dict(os.environ, LANG="en_US.UTF-8", LC_ALL="en_US.UTF-8")
        subprocess.run(["pbcopy"], input=text, text=True, encoding="utf-8", env=env, check=True)
        return
    if os.environ.get("WAYLAND_DISPLAY") and shutil.which("wl-copy"):
        subprocess.run(["wl-copy"], input=text, text=True, encoding="utf-8", check=True)
        return
    if shutil.which("xclip"):
        subprocess.run(["xclip", "-selection", "clipboard", "-i"], input=text, text=True, encoding="utf-8", check=True)
        return
    if shutil.which("xsel"):
        subprocess.run(["xsel", "--clipboard", "--input"], input=text, text=True, encoding="utf-8", check=True)
        return
    raise RuntimeError("No supported clipboard writer found (wl-copy, xclip, or xsel)")


# --- HTTP Client & Sync State ---


class SyncClient:
    def __init__(
        self,
        server_url: str,
        token: str,
        secret: str,
        device_id: str,
        device_name: str,
        insecure: bool = False,
        timeout: float = 10.0,
    ) -> None:
        self.server_url = server_url.rstrip("/")
        self.token = token
        self.secret = secret
        self.device_id = device_id
        self.device_name = device_name
        self.timeout = timeout
        self.ssl_ctx = ssl._create_unverified_context() if insecure else None

    def _request(
        self,
        method: str,
        path: str,
        body: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        url = f"{self.server_url}{path}"
        headers = {"Authorization": f"Bearer {self.token}"}
        data: bytes | None = None
        if body is not None:
            headers["Content-Type"] = "application/json"
            data = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=self.timeout, context=self.ssl_ctx) as resp:
                raw = resp.read().decode("utf-8")
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as exc:
            err_body = exc.read().decode("utf-8", errors="replace")
            raise RuntimeError(f"HTTP {exc.code}: {err_body}") from exc

    def ping(self) -> dict[str, Any]:
        return self._request("GET", "/api/v1/ping")

    def push(self, text: str) -> dict[str, Any]:
        payload = encrypt_payload(text, self.secret)
        content_hash = compute_content_hash(text, self.secret)
        return self._request(
            "POST",
            "/api/v1/clipboard",
            {
                "deviceId": self.device_id,
                "deviceName": self.device_name,
                "contentHash": content_hash,
                "payload": payload,
                "createdAt": int(time.time()),
            },
        )

    def pull_latest(self, since: int = 0, exclude_self: bool = True) -> dict[str, Any] | None:
        params = {"since": str(max(0, int(since)))}
        if exclude_self and self.device_id:
            params["excludeDevice"] = self.device_id
        qs = urllib.parse.urlencode(params)
        res = self._request("GET", f"/api/v1/clipboard/latest?{qs}")
        if not res.get("hasNew") or not res.get("item"):
            return None
        item = res["item"]
        text = decrypt_payload(item["payload"], self.secret)
        expected_hash = compute_content_hash(text, self.secret)
        if not hmac.compare_digest(expected_hash, item.get("contentHash", "")):
            raise ValueError("Decrypted item contentHash mismatch")
        return {
            "id": int(item["id"]),
            "text": text,
            "deviceId": item.get("deviceId", ""),
            "deviceName": item.get("deviceName", ""),
            "contentHash": expected_hash,
            "createdAt": int(item.get("createdAt", 0)),
        }


def load_state(path: str) -> dict[str, Any]:
    if os.path.exists(path):
        try:
            with open(path, "r", encoding="utf-8") as fh:
                data = json.load(fh)
            if isinstance(data, dict):
                return data
        except Exception:
            pass
    return {}


def save_state(path: str, state: dict[str, Any]) -> None:
    parent = os.path.dirname(os.path.abspath(path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    tmp = f"{path}.tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(state, fh, ensure_ascii=False, indent=2)
    os.replace(tmp, path)


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="SmartInput E2EE Cloud Clipboard Sync CLI Agent"
    )
    parser.add_argument("--server", default=os.environ.get("CLIPBOARD_SYNC_SERVER", ""), help="Server base URL")
    parser.add_argument("--token", default=os.environ.get("CLIPBOARD_SYNC_TOKEN", ""), help="Bearer auth token")
    parser.add_argument("--secret", default=os.environ.get("CLIPBOARD_SYNC_SECRET", ""), help="E2EE secret key")
    parser.add_argument(
        "--device-name",
        default=os.environ.get("CLIPBOARD_SYNC_DEVICE_NAME", socket.gethostname()),
        help="Human-readable device name",
    )
    parser.add_argument("--device-id", default="", help="Override persistent device ID")
    parser.add_argument(
        "--state-file",
        default=os.path.expanduser("~/.smartinput_clipboard_sync_state.json"),
        help="Path to local sync cursor/device state JSON",
    )
    parser.add_argument("--push", metavar="TEXT", help="Encrypt and push TEXT to cloud clipboard")
    parser.add_argument("--pull", action="store_true", help="Pull latest remote item and copy to local clipboard")
    parser.add_argument("--once", action="store_true", help="Perform one sync cycle (pull new, else push local change)")
    parser.add_argument("--watch", action="store_true", help="Continuously watch & sync clipboard")
    parser.add_argument("--interval", type=float, default=1.5, help="Watch poll interval in seconds (default 1.5)")
    parser.add_argument("--ping", action="store_true", help="Test server connectivity and auth")
    parser.add_argument("--no-clipboard", action="store_true", help="With --pull, print text without modifying system clipboard")
    parser.add_argument("--include-self", action="store_true", help="With --pull, do not exclude items pushed by this device")
    parser.add_argument("--insecure", action="store_true", help="Skip TLS certificate verification")
    return parser.parse_args(argv)


def sync_once(
    client: SyncClient,
    state: dict[str, Any],
    state_file: str,
    allow_push: bool = True,
) -> None:
    since = int(state.get("last_id", 0))
    remote = client.pull_latest(since=since, exclude_self=True)
    if remote is not None:
        write_system_clipboard(remote["text"])
        state["last_id"] = remote["id"]
        state["last_pulled_hash"] = remote["contentHash"]
        state["last_seen_local_hash"] = remote["contentHash"]
        save_state(state_file, state)
        sys.stderr.write(
            f"[pulled #{remote['id']} from {remote['deviceName']}] {len(remote['text'])} chars\n"
        )
        return

    if not allow_push:
        return

    local_text = read_system_clipboard()
    if not local_text:
        return
    local_hash = compute_content_hash(local_text, client.secret)
    if local_hash in (
        state.get("last_seen_local_hash"),
        state.get("last_pulled_hash"),
        state.get("last_pushed_hash"),
    ):
        return

    res = client.push(local_text)
    state["last_pushed_hash"] = local_hash
    state["last_seen_local_hash"] = local_hash
    if isinstance(res.get("id"), int):
        state["last_id"] = max(int(state.get("last_id", 0)), int(res["id"]))
    save_state(state_file, state)
    sys.stderr.write(f"[pushed #{res.get('id')}] {len(local_text)} chars\n")


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    if not args.server or not args.token:
        sys.stderr.write("Error: --server and --token (or env vars) are required.\n")
        return 2
    if not args.ping and not args.secret:
        sys.stderr.write("Error: --secret (or CLIPBOARD_SYNC_SECRET) is required for E2EE operations.\n")
        return 2

    state = load_state(args.state_file)
    device_id = args.device_id.strip() or state.get("device_id") or f"cli-{uuid.uuid4().hex[:12]}"
    if state.get("device_id") != device_id:
        state["device_id"] = device_id
        save_state(args.state_file, state)

    client = SyncClient(
        server_url=args.server,
        token=args.token,
        secret=args.secret,
        device_id=device_id,
        device_name=args.device_name,
        insecure=args.insecure,
    )

    if args.ping:
        res = client.ping()
        print(json.dumps(res, ensure_ascii=False))
        return 0

    if args.push is not None:
        text = sys.stdin.read() if args.push == "-" else args.push
        res = client.push(text)
        text_hash = compute_content_hash(text, client.secret)
        state["last_pushed_hash"] = text_hash
        state["last_seen_local_hash"] = text_hash
        if isinstance(res.get("id"), int):
            state["last_id"] = max(int(state.get("last_id", 0)), int(res["id"]))
        save_state(args.state_file, state)
        print(json.dumps(res, ensure_ascii=False))
        return 0

    if args.pull:
        remote = client.pull_latest(since=0, exclude_self=not args.include_self)
        if remote is None:
            sys.stderr.write("No remote clipboard item available.\n")
            return 1
        if not args.no_clipboard:
            write_system_clipboard(remote["text"])
        state["last_id"] = max(int(state.get("last_id", 0)), remote["id"])
        state["last_pulled_hash"] = remote["contentHash"]
        state["last_seen_local_hash"] = remote["contentHash"]
        save_state(args.state_file, state)
        print(remote["text"])
        return 0

    if args.once:
        sync_once(client, state, args.state_file)
        return 0

    if args.watch:
        try:
            initial = read_system_clipboard()
            if initial:
                state["last_seen_local_hash"] = compute_content_hash(initial, client.secret)
                save_state(args.state_file, state)
        except Exception:
            pass
        sys.stderr.write(
            f"Watching clipboard as '{args.device_name}' ({device_id}) every {args.interval:.2f}s...\n"
        )
        while True:
            try:
                sync_once(client, state, args.state_file)
            except KeyboardInterrupt:
                break
            except Exception as exc:
                sys.stderr.write(f"[sync warning] {exc}\n")
            try:
                time.sleep(max(0.2, args.interval))
            except KeyboardInterrupt:
                break
        return 0

    sys.stderr.write("Specify one of --ping, --push TEXT, --pull, --once, or --watch.\n")
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
