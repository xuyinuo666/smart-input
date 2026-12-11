#!/usr/bin/env python3
"""Zero-dependency SmartInput E2EE Cloud Clipboard Sync Server.

100% Python 3 standard library HTTP + SQLite (WAL) ring-buffer relay server.
The server never sees plaintext clipboard contents or the user's secret key.
"""

from __future__ import annotations

import argparse
import base64
import hmac
import json
import os
import signal
import sqlite3
import sys
import threading
import time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qs, urlparse

MAX_BODY_BYTES = 32 * 1024  # 32 KiB
DEFAULT_MAX_ITEMS = 200
DEFAULT_HOST = "127.0.0.1"
DEFAULT_PORT = 18765


WEB_CONSOLE_HTML = r"""<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>SmartInput Cloud Clipboard Console (E2EE)</title>
<style>
  :root {
    --bg: #0f172a;
    --card: #1e293b;
    --card-border: #334155;
    --text: #f1f5f9;
    --muted: #94a3b8;
    --accent: #38bdf8;
    --accent-hover: #0ea5e9;
    --ok: #22c55e;
    --warn: #f59e0b;
    --err: #ef4444;
    --input-bg: #0b1220;
  }
  * { box-sizing: border-box; }
  body {
    margin: 0;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "PingFang SC", "Microsoft YaHei", sans-serif;
    background: var(--bg);
    color: var(--text);
    line-height: 1.5;
  }
  .wrap { max-width: 920px; margin: 0 auto; padding: 20px 16px 48px; }
  header {
    display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between;
    gap: 12px; margin-bottom: 18px;
  }
  h1 { margin: 0; font-size: 1.25rem; font-weight: 600; }
  .badge {
    font-size: 0.78rem; padding: 4px 10px; border-radius: 999px;
    background: rgba(56, 189, 248, 0.14); color: var(--accent); border: 1px solid rgba(56, 189, 248, 0.35);
  }
  .card {
    background: var(--card); border: 1px solid var(--card-border);
    border-radius: 12px; padding: 16px; margin-bottom: 16px;
  }
  .card h2 { margin: 0 0 12px; font-size: 1rem; color: var(--text); }
  .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 12px; }
  label { display: block; font-size: 0.82rem; color: var(--muted); margin-bottom: 4px; }
  input, textarea {
    width: 100%; background: var(--input-bg); color: var(--text);
    border: 1px solid var(--card-border); border-radius: 8px;
    padding: 9px 11px; font-size: 0.92rem; font-family: inherit;
  }
  input:focus, textarea:focus { outline: none; border-color: var(--accent); }
  textarea { min-height: 92px; resize: vertical; }
  .row { display: flex; flex-wrap: wrap; gap: 10px; align-items: center; margin-top: 12px; }
  button {
    cursor: pointer; border: 1px solid var(--card-border); border-radius: 8px;
    background: #273549; color: var(--text); padding: 8px 14px; font-size: 0.88rem;
    font-weight: 500; transition: background 0.15s, border-color 0.15s;
  }
  button:hover { background: #334155; }
  button.primary { background: var(--accent); color: #082f49; border-color: var(--accent); font-weight: 600; }
  button.primary:hover { background: var(--accent-hover); }
  button.danger { background: rgba(239, 68, 68, 0.15); color: #fca5a5; border-color: rgba(239, 68, 68, 0.4); }
  button.danger:hover { background: rgba(239, 68, 68, 0.25); }
  .status { font-size: 0.85rem; color: var(--muted); margin-left: auto; }
  .status.ok { color: var(--ok); }
  .status.err { color: var(--err); }
  .status.warn { color: var(--warn); }
  .items { display: flex; flex-direction: column; gap: 10px; }
  .item {
    background: var(--input-bg); border: 1px solid var(--card-border);
    border-radius: 10px; padding: 12px;
  }
  .item-head {
    display: flex; flex-wrap: wrap; gap: 8px; align-items: center; justify-content: space-between;
    font-size: 0.8rem; color: var(--muted); margin-bottom: 8px;
  }
  .item-meta { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
  .pill {
    padding: 2px 8px; border-radius: 6px; font-size: 0.75rem;
    background: #1e293b; border: 1px solid var(--card-border); color: var(--text);
  }
  .pill.ok { color: #86efac; border-color: rgba(34, 197, 94, 0.4); }
  .pill.err { color: #fca5a5; border-color: rgba(239, 68, 68, 0.4); }
  .item-text {
    white-space: pre-wrap; word-break: break-word; font-size: 0.94rem;
    margin: 0; font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  }
  .inline-check { display: inline-flex; align-items: center; gap: 6px; font-size: 0.84rem; color: var(--muted); cursor: pointer; }
  .inline-check input { width: auto; }
  .hint { font-size: 0.78rem; color: var(--muted); margin-top: 8px; }
</style>
</head>
<body>
<div class="wrap">
  <header>
    <div>
      <h1>SmartInput 云剪贴板控制台</h1>
      <div class="hint">纯浏览器端 AES-256-GCM + HMAC-SHA256 端到端加密（兼容 HTTP 与 HTTPS，不上传密钥）</div>
    </div>
    <span class="badge">E2EE · smartinput-clipboard-v1</span>
  </header>

  <section class="card">
    <h2>连接与端到端密钥配置</h2>
    <div class="grid">
      <div>
        <label for="tokenInput">Auth Token (Bearer)</label>
        <input id="tokenInput" type="password" autocomplete="off" placeholder="输入服务器 Auth Token">
      </div>
      <div>
        <label for="secretInput">E2EE Secret Key</label>
        <input id="secretInput" type="password" autocomplete="off" placeholder="输入端到端加密密钥">
      </div>
      <div>
        <label for="deviceInput">本机设备名称</label>
        <input id="deviceInput" type="text" placeholder="WebConsole">
      </div>
    </div>
    <div class="row">
      <button id="saveBtn">保存配置到浏览器</button>
      <button id="toggleVisBtn">显示/隐藏密钥</button>
      <button id="pingBtn">测试连接</button>
      <button id="refreshBtn" class="primary">拉取列表</button>
      <label class="inline-check"><input id="autoRefreshChk" type="checkbox"> 每 4 秒自动刷新</label>
      <button id="clearCredsBtn">清除本地凭据</button>
      <span id="statusText" class="status">未连接</span>
    </div>
  </section>

  <section class="card">
    <h2>加密并推送到云端剪贴板</h2>
    <textarea id="pushTextarea" placeholder="在此粘贴或输入要发送到 iPhone / Mac / Windows 的文本..."></textarea>
    <div class="row">
      <button id="pushBtn" class="primary">加密并推送</button>
      <button id="clearRemoteBtn" class="danger">清空云端缓存</button>
      <span id="pushStatus" class="status"></span>
    </div>
  </section>

  <section class="card">
    <h2>云端最近记录</h2>
    <div id="itemsContainer" class="items">
      <div class="hint">配置 Auth Token 和 E2EE Secret Key 后点击“拉取列表”。</div>
    </div>
  </section>
</div>

<script>
(() => {
  "use strict";

  const te = new TextEncoder();
  const td = new TextDecoder("utf-8", { fatal: true });
  const AAD_BYTES = te.encode("smartinput-clipboard-v1");

  // --- Pure JS SHA-256 & HMAC-SHA256 ---
  const SHA256_K = new Uint32Array([
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
  ]);

  function rotr(x, n) { return (x >>> n) | (x << (32 - n)); }

  function sha256(msg) {
    const bitLen = msg.length * 8;
    const padLen = ((msg.length + 9 + 63) >> 6) << 6;
    const buf = new Uint8Array(padLen);
    buf.set(msg);
    buf[msg.length] = 0x80;
    const dv = new DataView(buf.buffer);
    dv.setUint32(padLen - 8, Math.floor(bitLen / 0x100000000), false);
    dv.setUint32(padLen - 4, bitLen >>> 0, false);

    const h = new Uint32Array([
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    ]);
    const w = new Uint32Array(64);
    for (let off = 0; off < padLen; off += 64) {
      for (let i = 0; i < 16; i++) w[i] = dv.getUint32(off + i * 4, false);
      for (let i = 16; i < 64; i++) {
        const s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
        const s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
      }
      let [a, b, c, d, e, f, g, hh] = h;
      for (let i = 0; i < 64; i++) {
        const S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        const ch = (e & f) ^ ((~e) & g);
        const temp1 = (hh + S1 + ch + SHA256_K[i] + w[i]) >>> 0;
        const S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        const maj = (a & b) ^ (a & c) ^ (b & c);
        const temp2 = (S0 + maj) >>> 0;
        hh = g; g = f; f = e; e = (d + temp1) >>> 0;
        d = c; c = b; b = a; a = (temp1 + temp2) >>> 0;
      }
      h[0] = (h[0] + a) >>> 0; h[1] = (h[1] + b) >>> 0;
      h[2] = (h[2] + c) >>> 0; h[3] = (h[3] + d) >>> 0;
      h[4] = (h[4] + e) >>> 0; h[5] = (h[5] + f) >>> 0;
      h[6] = (h[6] + g) >>> 0; h[7] = (h[7] + hh) >>> 0;
    }
    const out = new Uint8Array(32);
    const odv = new DataView(out.buffer);
    for (let i = 0; i < 8; i++) odv.setUint32(i * 4, h[i], false);
    return out;
  }

  function hmacSha256(key, data) {
    let k = key.length > 64 ? sha256(key) : key;
    const ipad = new Uint8Array(64);
    const opad = new Uint8Array(64);
    ipad.fill(0x36);
    opad.fill(0x5c);
    for (let i = 0; i < k.length; i++) {
      ipad[i] ^= k[i];
      opad[i] ^= k[i];
    }
    const inner = new Uint8Array(64 + data.length);
    inner.set(ipad);
    inner.set(data, 64);
    const innerHash = sha256(inner);
    const outer = new Uint8Array(64 + 32);
    outer.set(opad);
    outer.set(innerHash, 64);
    return sha256(outer);
  }

  function toHex(bytes) {
    let s = "";
    for (let i = 0; i < bytes.length; i++) s += bytes[i].toString(16).padStart(2, "0");
    return s;
  }

  // --- Pure JS AES-256 + NIST SP 800-38D GCM ---
  const SBOX = new Uint8Array([
    0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76,
    0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0,
    0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15,
    0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75,
    0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84,
    0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf,
    0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8,
    0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2,
    0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73,
    0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb,
    0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79,
    0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08,
    0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a,
    0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e,
    0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf,
    0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16
  ]);
  const RCON = [0x00,0x01,0x02,0x04,0x08,0x10,0x20,0x40,0x80,0x1b,0x36];

  function xtime(a) { return ((a << 1) ^ ((a & 0x80) ? 0x1b : 0)) & 0xff; }

  function aes256ExpandKey(key) {
    const rk = new Uint8Array(240);
    rk.set(key);
    let bytes = 32, rconIdx = 1;
    const temp = new Uint8Array(4);
    while (bytes < 240) {
      for (let i = 0; i < 4; i++) temp[i] = rk[bytes - 4 + i];
      if (bytes % 32 === 0) {
        const t = temp[0];
        temp[0] = SBOX[temp[1]] ^ RCON[rconIdx++];
        temp[1] = SBOX[temp[2]];
        temp[2] = SBOX[temp[3]];
        temp[3] = SBOX[t];
      } else if (bytes % 32 === 16) {
        for (let i = 0; i < 4; i++) temp[i] = SBOX[temp[i]];
      }
      for (let i = 0; i < 4; i++) {
        rk[bytes] = rk[bytes - 32] ^ temp[i];
        bytes++;
      }
    }
    return rk;
  }

  function aes256EncryptBlock(rk, input) {
    const s = new Uint8Array(input);
    for (let i = 0; i < 16; i++) s[i] ^= rk[i];
    for (let round = 1; round <= 14; round++) {
      for (let i = 0; i < 16; i++) s[i] = SBOX[s[i]];
      // ShiftRows (column-major)
      let t = s[1]; s[1] = s[5]; s[5] = s[9]; s[9] = s[13]; s[13] = t;
      t = s[2]; s[2] = s[10]; s[10] = t; t = s[6]; s[6] = s[14]; s[14] = t;
      t = s[15]; s[15] = s[11]; s[11] = s[7]; s[7] = s[3]; s[3] = t;
      if (round < 14) {
        for (let c = 0; c < 4; c++) {
          const i = c * 4;
          const a0 = s[i], a1 = s[i+1], a2 = s[i+2], a3 = s[i+3];
          const u = a0 ^ a1 ^ a2 ^ a3;
          s[i]   ^= u ^ xtime(a0 ^ a1);
          s[i+1] ^= u ^ xtime(a1 ^ a2);
          s[i+2] ^= u ^ xtime(a2 ^ a3);
          s[i+3] ^= u ^ xtime(a3 ^ a0);
        }
      }
      const ro = round * 16;
      for (let i = 0; i < 16; i++) s[i] ^= rk[ro + i];
    }
    return s;
  }

  const GF_R = 0xe1000000000000000000000000000000n;
  function bytesToBigInt(b) {
    let v = 0n;
    for (let i = 0; i < b.length; i++) v = (v << 8n) | BigInt(b[i]);
    return v;
  }
  function bigIntToBytes16(v) {
    const out = new Uint8Array(16);
    for (let i = 15; i >= 0; i--) { out[i] = Number(v & 0xffn); v >>= 8n; }
    return out;
  }
  function gfMul(x, y) {
    let z = 0n, v = y;
    for (let i = 127; i >= 0; i--) {
      if ((x >> BigInt(i)) & 1n) z ^= v;
      if (v & 1n) v = (v >> 1n) ^ GF_R;
      else v >>= 1n;
    }
    return z;
  }
  function ghash(HInt, aad, ct) {
    let y = 0n;
    const feed = (buf) => {
      for (let off = 0; off < buf.length; off += 16) {
        const blk = new Uint8Array(16);
        blk.set(buf.subarray(off, Math.min(off + 16, buf.length)));
        y = gfMul(y ^ bytesToBigInt(blk), HInt);
      }
    };
    feed(aad);
    feed(ct);
    const lenBlk = new Uint8Array(16);
    const dv = new DataView(lenBlk.buffer);
    const aadBits = aad.length * 8;
    const ctBits = ct.length * 8;
    dv.setUint32(0, Math.floor(aadBits / 0x100000000), false);
    dv.setUint32(4, aadBits >>> 0, false);
    dv.setUint32(8, Math.floor(ctBits / 0x100000000), false);
    dv.setUint32(12, ctBits >>> 0, false);
    y = gfMul(y ^ bytesToBigInt(lenBlk), HInt);
    return bigIntToBytes16(y);
  }

  function inc32(cb) {
    const out = new Uint8Array(cb);
    const dv = new DataView(out.buffer);
    dv.setUint32(12, (dv.getUint32(12, false) + 1) >>> 0, false);
    return out;
  }

  function gctr(rk, icb, input) {
    const out = new Uint8Array(input.length);
    let cb = new Uint8Array(icb);
    for (let off = 0; off < input.length; off += 16) {
      const ks = aes256EncryptBlock(rk, cb);
      const end = Math.min(off + 16, input.length);
      for (let i = off; i < end; i++) out[i] = input[i] ^ ks[i - off];
      cb = inc32(cb);
    }
    return out;
  }

  function aesGcmEncrypt(key32, nonce12, plaintext, aad) {
    const rk = aes256ExpandKey(key32);
    const H = aes256EncryptBlock(rk, new Uint8Array(16));
    const HInt = bytesToBigInt(H);
    const j0 = new Uint8Array(16);
    j0.set(nonce12, 0);
    j0[15] = 1;
    const ct = gctr(rk, inc32(j0), plaintext);
    const s = ghash(HInt, aad, ct);
    const tag = gctr(rk, j0, s);
    return { ct, tag };
  }

  function aesGcmDecrypt(key32, nonce12, ct, tag, aad) {
    const rk = aes256ExpandKey(key32);
    const H = aes256EncryptBlock(rk, new Uint8Array(16));
    const HInt = bytesToBigInt(H);
    const j0 = new Uint8Array(16);
    j0.set(nonce12, 0);
    j0[15] = 1;
    const s = ghash(HInt, aad, ct);
    const expectedTag = gctr(rk, j0, s);
    let diff = 0;
    for (let i = 0; i < 16; i++) diff |= expectedTag[i] ^ tag[i];
    if (diff !== 0) throw new Error("GCM authentication failed (wrong secret or tampered data)");
    return gctr(rk, inc32(j0), ct);
  }

  function b64Encode(bytes) {
    let bin = "";
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin);
  }

  function b64Decode(str) {
    const bin = atob(str);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  function deriveKey(secret) {
    return sha256(te.encode(secret));
  }

  function encryptClipboard(text, secret) {
    const key = deriveKey(secret);
    const nonce = new Uint8Array(12);
    crypto.getRandomValues(nonce);
    const plain = te.encode(JSON.stringify({ text }));
    const { ct, tag } = aesGcmEncrypt(key, nonce, plain, AAD_BYTES);
    const combined = new Uint8Array(12 + ct.length + 16);
    combined.set(nonce, 0);
    combined.set(ct, 12);
    combined.set(tag, 12 + ct.length);
    const contentHash = toHex(hmacSha256(key, te.encode(text)));
    return { payload: b64Encode(combined), contentHash };
  }

  function decryptClipboard(payloadB64, secret) {
    const raw = b64Decode(payloadB64);
    if (raw.length < 28) throw new Error("Invalid payload length");
    const key = deriveKey(secret);
    const nonce = raw.subarray(0, 12);
    const ct = raw.subarray(12, raw.length - 16);
    const tag = raw.subarray(raw.length - 16);
    const plainBytes = aesGcmDecrypt(key, nonce, ct, tag, AAD_BYTES);
    const obj = JSON.parse(td.decode(plainBytes));
    if (typeof obj.text !== "string") throw new Error("Missing text field");
    const expectedHash = toHex(hmacSha256(key, te.encode(obj.text)));
    return { text: obj.text, expectedHash };
  }

  // --- UI Logic ---
  const LS_KEY = "smartinput_cloud_clipboard_cfg_v1";
  const $ = (id) => document.getElementById(id);
  const basePath = window.location.pathname.replace(/\/+$/, "");
  const apiUrl = (path) => `${basePath}/${path.replace(/^\/+/, "")}`;

  function getCfg() {
    return {
      token: $("tokenInput").value.trim(),
      secret: $("secretInput").value,
      deviceName: $("deviceInput").value.trim() || "WebConsole",
      deviceId: localStorage.getItem("smartinput_web_device_id") || (() => {
        const rnd = new Uint8Array(8);
        crypto.getRandomValues(rnd);
        const id = "web-" + toHex(rnd);
        localStorage.setItem("smartinput_web_device_id", id);
        return id;
      })()
    };
  }

  function setStatus(msg, cls = "") {
    const el = $("statusText");
    el.textContent = msg;
    el.className = "status" + (cls ? " " + cls : "");
  }

  function saveCfg() {
    const c = getCfg();
    localStorage.setItem(LS_KEY, JSON.stringify({
      token: c.token, secret: c.secret, deviceName: c.deviceName
    }));
    setStatus("已保存到浏览器本地存储", "ok");
  }

  function loadCfg() {
    try {
      const raw = localStorage.getItem(LS_KEY);
      if (raw) {
        const obj = JSON.parse(raw);
        if (obj.token) $("tokenInput").value = obj.token;
        if (obj.secret) $("secretInput").value = obj.secret;
        if (obj.deviceName) $("deviceInput").value = obj.deviceName;
      }
    } catch (_) {}
    if (!$("deviceInput").value) $("deviceInput").value = "WebConsole";
  }

  async function apiFetch(path, opts = {}) {
    const { token } = getCfg();
    if (!token) throw new Error("请先填写 Auth Token");
    const headers = Object.assign({ "Authorization": `Bearer ${token}` }, opts.headers || {});
    const res = await fetch(apiUrl(path), Object.assign({}, opts, { headers }));
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
    return data;
  }

  async function copyTextCompat(text, btn) {
    let ok = false;
    if (navigator.clipboard && window.isSecureContext) {
      try { await navigator.clipboard.writeText(text); ok = true; } catch (_) {}
    }
    if (!ok) {
      const ta = document.createElement("textarea");
      ta.value = text;
      ta.style.position = "fixed";
      ta.style.opacity = "0";
      document.body.appendChild(ta);
      ta.focus();
      ta.select();
      try { ok = document.execCommand("copy"); } catch (_) {}
      document.body.removeChild(ta);
    }
    if (btn) {
      const orig = btn.textContent;
      btn.textContent = ok ? "已复制 ✓" : "复制失败";
      setTimeout(() => { btn.textContent = orig; }, 1500);
    }
  }

  async function testPing() {
    try {
      const t0 = performance.now();
      const res = await apiFetch("api/v1/ping");
      const ms = Math.round(performance.now() - t0);
      setStatus(`连接正常 (${ms}ms · ${res.itemCount} 条缓存)`, "ok");
    } catch (e) {
      setStatus(`连接失败: ${e.message}`, "err");
    }
  }

  async function refreshList() {
    const { secret } = getCfg();
    try {
      const res = await apiFetch("api/v1/clipboard/list?limit=20");
      const container = $("itemsContainer");
      container.innerHTML = "";
      const items = res.items || [];
      if (items.length === 0) {
        container.innerHTML = `<div class="hint">云端暂无剪贴板记录。</div>`;
        setStatus("已刷新（0 条）", "ok");
        return;
      }
      for (const item of items) {
        const card = document.createElement("div");
        card.className = "item";

        const head = document.createElement("div");
        head.className = "item-head";
        const meta = document.createElement("div");
        meta.className = "item-meta";
        const ts = new Date(item.createdAt * 1000).toLocaleString();
        meta.innerHTML = `<span class="pill">#${item.id}</span><span class="pill"></span><span>${ts}</span>`;
        meta.children[1].textContent = item.deviceName || item.deviceId;

        const actions = document.createElement("div");
        actions.className = "item-meta";

        const body = document.createElement("pre");
        body.className = "item-text";

        if (!secret) {
          meta.insertAdjacentHTML("beforeend", `<span class="pill">未输入密钥</span>`);
          body.textContent = item.payload;
        } else {
          try {
            const dec = decryptClipboard(item.payload, secret);
            const hashOk = dec.expectedHash === item.contentHash;
            const badge = document.createElement("span");
            badge.className = "pill " + (hashOk ? "ok" : "err");
            badge.textContent = hashOk ? "E2EE 已解密" : "HMAC 不匹配";
            meta.appendChild(badge);
            body.textContent = dec.text;

            const copyBtn = document.createElement("button");
            copyBtn.textContent = "一键复制";
            copyBtn.onclick = () => copyTextCompat(dec.text, copyBtn);
            actions.appendChild(copyBtn);
          } catch (err) {
            const badge = document.createElement("span");
            badge.className = "pill err";
            badge.textContent = "解密失败（密钥不匹配）";
            meta.appendChild(badge);
            body.textContent = item.payload;
          }
        }

        head.appendChild(meta);
        head.appendChild(actions);
        card.appendChild(head);
        card.appendChild(body);
        container.appendChild(card);
      }
      setStatus(`已拉取 ${items.length} 条记录`, "ok");
    } catch (e) {
      setStatus(`拉取失败: ${e.message}`, "err");
    }
  }

  async function pushClipboard() {
    const text = $("pushTextarea").value;
    const cfg = getCfg();
    const ps = $("pushStatus");
    if (!text) { ps.textContent = "请输入要推送的内容"; ps.className = "status warn"; return; }
    if (!cfg.secret) { ps.textContent = "请先填写 E2EE Secret Key"; ps.className = "status err"; return; }
    try {
      const { payload, contentHash } = encryptClipboard(text, cfg.secret);
      const res = await apiFetch("api/v1/clipboard", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          deviceId: cfg.deviceId,
          deviceName: cfg.deviceName,
          contentHash,
          payload,
          createdAt: Math.floor(Date.now() / 1000)
        })
      });
      ps.textContent = `已加密推送 (#${res.id})`;
      ps.className = "status ok";
      await refreshList();
    } catch (e) {
      ps.textContent = `推送失败: ${e.message}`;
      ps.className = "status err";
    }
  }

  async function clearRemote() {
    if (!confirm("确定清空云端所有剪贴板记录吗？")) return;
    try {
      await apiFetch("api/v1/clipboard", { method: "DELETE" });
      $("pushStatus").textContent = "已清空云端缓存";
      $("pushStatus").className = "status ok";
      await refreshList();
    } catch (e) {
      $("pushStatus").textContent = `清空失败: ${e.message}`;
      $("pushStatus").className = "status err";
    }
  }

  let timer = null;
  $("autoRefreshChk").addEventListener("change", (e) => {
    if (timer) { clearInterval(timer); timer = null; }
    if (e.target.checked) timer = setInterval(refreshList, 4000);
  });
  $("saveBtn").onclick = saveCfg;
  $("toggleVisBtn").onclick = () => {
    const t = $("tokenInput").type === "password" ? "text" : "password";
    $("tokenInput").type = t;
    $("secretInput").type = t;
  };
  $("clearCredsBtn").onclick = () => {
    localStorage.removeItem(LS_KEY);
    $("tokenInput").value = "";
    $("secretInput").value = "";
    setStatus("已清除本地保存的凭据");
  };
  $("pingBtn").onclick = testPing;
  $("refreshBtn").onclick = refreshList;
  $("pushBtn").onclick = pushClipboard;
  $("clearRemoteBtn").onclick = clearRemote;
  $("pushTextarea").addEventListener("keydown", (e) => {
    if ((e.ctrlKey || e.metaKey) && e.key === "Enter") pushClipboard();
  });

  loadCfg();
  if ($("tokenInput").value) refreshList();
})();
</script>
</body>
</html>
"""


class ClipboardRingStore:
    """Thread-safe SQLite WAL ring buffer storing encrypted clipboard payloads."""

    def __init__(self, db_path: str, max_items: int = DEFAULT_MAX_ITEMS) -> None:
        self.db_path = db_path
        self.max_items = max(1, int(max_items))
        self._lock = threading.Lock()
        parent = os.path.dirname(os.path.abspath(db_path))
        if parent:
            os.makedirs(parent, exist_ok=True)
        self._conn = sqlite3.connect(db_path, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        with self._lock:
            self._conn.execute("PRAGMA journal_mode=WAL;")
            self._conn.execute("PRAGMA synchronous=NORMAL;")
            self._conn.execute("PRAGMA busy_timeout=5000;")
            self._conn.execute(
                """
                CREATE TABLE IF NOT EXISTS clipboard_items (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    device_id TEXT NOT NULL,
                    device_name TEXT NOT NULL,
                    content_hash TEXT NOT NULL,
                    payload TEXT NOT NULL,
                    created_at INTEGER NOT NULL
                )
                """
            )
            self._conn.execute(
                "CREATE INDEX IF NOT EXISTS idx_clipboard_items_id ON clipboard_items(id)"
            )
            self._conn.commit()

    def close(self) -> None:
        with self._lock:
            self._conn.close()

    def count(self) -> int:
        with self._lock:
            row = self._conn.execute("SELECT COUNT(*) AS cnt FROM clipboard_items").fetchone()
            return int(row["cnt"]) if row else 0

    def insert(
        self,
        device_id: str,
        device_name: str,
        content_hash: str,
        payload: str,
        created_at: int,
    ) -> dict[str, Any]:
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO clipboard_items (device_id, device_name, content_hash, payload, created_at)
                VALUES (?, ?, ?, ?, ?)
                """,
                (device_id, device_name, content_hash, payload, created_at),
            )
            row_id = int(cur.lastrowid)
            self._conn.execute(
                """
                DELETE FROM clipboard_items
                WHERE id NOT IN (
                    SELECT id FROM clipboard_items ORDER BY id DESC LIMIT ?
                )
                """,
                (self.max_items,),
            )
            self._conn.commit()
            return {"id": row_id, "createdAt": created_at}

    @staticmethod
    def _row_to_dict(row: sqlite3.Row) -> dict[str, Any]:
        return {
            "id": int(row["id"]),
            "deviceId": row["device_id"],
            "deviceName": row["device_name"],
            "contentHash": row["content_hash"],
            "payload": row["payload"],
            "createdAt": int(row["created_at"]),
        }

    def latest(self, since: int = 0, exclude_device: str = "") -> dict[str, Any] | None:
        with self._lock:
            if exclude_device:
                row = self._conn.execute(
                    """
                    SELECT id, device_id, device_name, content_hash, payload, created_at
                    FROM clipboard_items
                    WHERE id > ? AND device_id != ?
                    ORDER BY id DESC LIMIT 1
                    """,
                    (since, exclude_device),
                ).fetchone()
            else:
                row = self._conn.execute(
                    """
                    SELECT id, device_id, device_name, content_hash, payload, created_at
                    FROM clipboard_items
                    WHERE id > ?
                    ORDER BY id DESC LIMIT 1
                    """,
                    (since,),
                ).fetchone()
            return self._row_to_dict(row) if row else None

    def list_items(self, limit: int = 20) -> list[dict[str, Any]]:
        clamped = max(1, min(int(limit), self.max_items))
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT id, device_id, device_name, content_hash, payload, created_at
                FROM clipboard_items
                ORDER BY id DESC LIMIT ?
                """,
                (clamped,),
            ).fetchall()
            return [self._row_to_dict(r) for r in rows]

    def clear(self) -> int:
        with self._lock:
            cur = self._conn.execute("DELETE FROM clipboard_items")
            self._conn.commit()
            return int(cur.rowcount)


class ClipboardSyncHTTPServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(
        self,
        server_address: tuple[str, int],
        handler_cls: type[BaseHTTPRequestHandler],
        store: ClipboardRingStore,
        auth_token: str,
    ) -> None:
        self.store = store
        self.auth_token = auth_token
        super().__init__(server_address, handler_cls)


class ClipboardSyncHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server: ClipboardSyncHTTPServer

    def log_message(self, format: str, *args: Any) -> None:
        # Keep logs compact without leaking sensitive headers.
        sys.stderr.write(
            f"[{time.strftime('%Y-%m-%d %H:%M:%S')}] {self.address_string()} - {format % args}\n"
        )

    def _send_common_headers(self) -> None:
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, DELETE, OPTIONS")
        self.send_header("X-Content-Type-Options", "nosniff")

    def _send_json(
        self,
        status: int,
        payload: dict[str, Any],
        extra_headers: dict[str, str] | None = None,
    ) -> None:
        body = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self._send_common_headers()
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        if extra_headers:
            for k, v in extra_headers.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _send_html(self, status: int, html_text: str) -> None:
        body = html_text.encode("utf-8")
        self.send_response(status)
        self._send_common_headers()
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _require_auth(self) -> bool:
        auth = self.headers.get("Authorization", "")
        if not auth.startswith("Bearer "):
            self._send_json(
                HTTPStatus.UNAUTHORIZED,
                {"ok": False, "error": "unauthorized"},
                {"WWW-Authenticate": "Bearer"},
            )
            return False
        token = auth[len("Bearer "):].strip()
        if not token or not hmac.compare_digest(token, self.server.auth_token):
            self._send_json(
                HTTPStatus.UNAUTHORIZED,
                {"ok": False, "error": "unauthorized"},
                {"WWW-Authenticate": "Bearer"},
            )
            return False
        return True

    def _read_json_body(self) -> dict[str, Any] | None:
        raw_len = self.headers.get("Content-Length")
        if raw_len is None:
            self._send_json(HTTPStatus.LENGTH_REQUIRED, {"ok": False, "error": "missing Content-Length"})
            return None
        try:
            content_len = int(raw_len)
        except ValueError:
            self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "invalid Content-Length"})
            return None
        if content_len < 0:
            self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "negative Content-Length"})
            return None
        if content_len > MAX_BODY_BYTES:
            self._send_json(
                HTTPStatus.REQUEST_ENTITY_TOO_LARGE,
                {"ok": False, "error": f"payload exceeds {MAX_BODY_BYTES} bytes"},
            )
            return None
        data = self.rfile.read(content_len)
        if len(data) > MAX_BODY_BYTES:
            self._send_json(
                HTTPStatus.REQUEST_ENTITY_TOO_LARGE,
                {"ok": False, "error": f"payload exceeds {MAX_BODY_BYTES} bytes"},
            )
            return None
        try:
            obj = json.loads(data.decode("utf-8"))
        except Exception:
            self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "invalid JSON"})
            return None
        if not isinstance(obj, dict):
            self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "JSON body must be an object"})
            return None
        return obj

    def do_OPTIONS(self) -> None:
        self.send_response(HTTPStatus.NO_CONTENT)
        self._send_common_headers()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        path = parsed.path
        qs = parse_qs(parsed.query, keep_blank_values=True)

        if path in ("/", "/index.html"):
            self._send_html(HTTPStatus.OK, WEB_CONSOLE_HTML)
            return

        if path == "/api/v1/health":
            self._send_json(HTTPStatus.OK, {"ok": True})
            return

        if path == "/api/v1/ping":
            if not self._require_auth():
                return
            self._send_json(
                HTTPStatus.OK,
                {
                    "ok": True,
                    "itemCount": self.server.store.count(),
                    "serverTime": int(time.time()),
                },
            )
            return

        if path == "/api/v1/clipboard/latest":
            if not self._require_auth():
                return
            since_raw = (qs.get("since") or ["0"])[0].strip() or "0"
            try:
                since = max(0, int(since_raw))
            except ValueError:
                self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "invalid since parameter"})
                return
            exclude_device = (qs.get("excludeDevice") or [""])[0].strip()
            item = self.server.store.latest(since=since, exclude_device=exclude_device)
            self._send_json(
                HTTPStatus.OK,
                {
                    "ok": True,
                    "hasNew": item is not None,
                    "item": item,
                },
            )
            return

        if path == "/api/v1/clipboard/list":
            if not self._require_auth():
                return
            limit_raw = (qs.get("limit") or ["20"])[0].strip() or "20"
            try:
                limit = int(limit_raw)
            except ValueError:
                self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "invalid limit parameter"})
                return
            items = self.server.store.list_items(limit=limit)
            self._send_json(HTTPStatus.OK, {"ok": True, "items": items})
            return

        self._send_json(HTTPStatus.NOT_FOUND, {"ok": False, "error": "not found"})

    def do_POST(self) -> None:
        parsed = urlparse(self.path)
        if parsed.path != "/api/v1/clipboard":
            self._send_json(HTTPStatus.NOT_FOUND, {"ok": False, "error": "not found"})
            return
        if not self._require_auth():
            return
        body = self._read_json_body()
        if body is None:
            return

        device_id = body.get("deviceId")
        device_name = body.get("deviceName", "unknown")
        content_hash = body.get("contentHash")
        payload = body.get("payload")
        created_at_raw = body.get("createdAt")

        if not isinstance(device_id, str) or not device_id.strip() or len(device_id) > 128:
            self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "invalid deviceId"})
            return
        if not isinstance(device_name, str) or len(device_name) > 128:
            self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "invalid deviceName"})
            return
        if not isinstance(content_hash, str) or not content_hash.strip() or len(content_hash) > 128:
            self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "invalid contentHash"})
            return
        if not isinstance(payload, str) or not payload.strip():
            self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "invalid payload"})
            return

        try:
            decoded = base64.b64decode(payload.encode("ascii"), validate=True)
        except Exception:
            self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "payload must be valid base64"})
            return
        if len(decoded) < 28:  # 12B nonce + 16B GCM tag
            self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "payload too short for AES-GCM"})
            return

        if isinstance(created_at_raw, (int, float)) and not isinstance(created_at_raw, bool):
            created_at = int(created_at_raw)
        else:
            created_at = int(time.time())

        res = self.server.store.insert(
            device_id=device_id.strip(),
            device_name=device_name.strip() or "unknown",
            content_hash=content_hash.strip().lower(),
            payload=payload.strip(),
            created_at=created_at,
        )
        self._send_json(HTTPStatus.OK, {"ok": True, "id": res["id"], "createdAt": res["createdAt"]})

    def do_DELETE(self) -> None:
        parsed = urlparse(self.path)
        if parsed.path != "/api/v1/clipboard":
            self._send_json(HTTPStatus.NOT_FOUND, {"ok": False, "error": "not found"})
            return
        if not self._require_auth():
            return
        deleted = self.server.store.clear()
        self._send_json(HTTPStatus.OK, {"ok": True, "deleted": deleted})


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="SmartInput E2EE Cloud Clipboard Sync Server")
    parser.add_argument("--host", default=os.environ.get("CLIPBOARD_SYNC_HOST", DEFAULT_HOST))
    parser.add_argument(
        "--port",
        type=int,
        default=int(os.environ.get("CLIPBOARD_SYNC_PORT", str(DEFAULT_PORT))),
    )
    parser.add_argument(
        "--db",
        default=os.environ.get("CLIPBOARD_SYNC_DB", "./clipboard_sync.db"),
    )
    parser.add_argument(
        "--token",
        default=os.environ.get("CLIPBOARD_SYNC_TOKEN", ""),
    )
    parser.add_argument(
        "--max-items",
        type=int,
        default=int(os.environ.get("CLIPBOARD_SYNC_MAX_ITEMS", str(DEFAULT_MAX_ITEMS))),
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    token = (args.token or "").strip()
    if not token:
        sys.stderr.write("Error: Bearer auth token must be provided via --token or CLIPBOARD_SYNC_TOKEN.\n")
        return 2

    store = ClipboardRingStore(db_path=args.db, max_items=args.max_items)
    server = ClipboardSyncHTTPServer((args.host, args.port), ClipboardSyncHandler, store, token)

    def _handle_sig(signum: int, _frame: Any) -> None:
        sys.stderr.write(f"Received signal {signum}, shutting down...\n")
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, _handle_sig)
    signal.signal(signal.SIGINT, _handle_sig)

    sys.stderr.write(
        f"SmartInput clipboard sync server listening on http://{args.host}:{args.port} "
        f"(db={args.db}, max_items={store.max_items})\n"
    )
    try:
        server.serve_forever()
    finally:
        server.server_close()
        store.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
