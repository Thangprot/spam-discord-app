#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
AUTO SELL KEY APP BOT (DISCORD USER TOKEN + AUTOBANK.DEV + CLOUDFLARE WORKER)
- Chạy bằng Token User Discord (Gateway v9 WebSocket + REST v9, không bị lỗi Bot prefix)
- Nhập trực tiếp Token User Discord & Token Auto Nạp Autobank.dev ngay tại CMD
- Super Admin cố định: 1242677443366748224 (chỉnh giá Giờ / Tháng / Năm, gói ưu đãi, ngân hàng, Seller)
- Quyền Seller: tự động giảm 30% giá mọi gói Key
- Giới hạn chống spam đơn: mỗi người tạo tối đa 3 đơn trong 10 phút
- Tạo mã QR động VietQR theo đúng số tiền + nội dung riêng từng đơn & tự động duyệt qua https://autobank.dev/
- Ở Server: gọi bằng cách tag @TênBot <lệnh> và nhận Key qua tin nhắn riêng (DM)
- Ở Tin nhắn riêng (DM): nhắn lệnh trực tiếp không cần tag
"""

import asyncio
import base64
import hashlib
import hmac
import json
import math
import os
import random
import re
import string
import struct
import sys
import time
import urllib.parse
import zlib
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

try:
    import aiohttp
except ImportError:
    print("[!] Đang tự động cài đặt thư viện aiohttp...")
    import subprocess
    subprocess.check_call([sys.executable, "-m", "pip", "install", "aiohttp"])
    import aiohttp

# Bật hiển thị tiếng Việt UTF-8 & màu ANSI chuẩn trên CMD Windows
if os.name == "nt":
    os.system("")
    try:
        sys.stdout.reconfigure(encoding="utf-8")
        sys.stderr.reconfigure(encoding="utf-8")
    except Exception:
        pass

# ==============================================================================
# HẰNG SỐ & CẤU HÌNH MẶC ĐỊNH
# ==============================================================================

SUPER_ADMIN_ID = "1242677443366748224"
SELLER_DISCOUNT_PERCENT = 30
MAX_ORDERS_PER_WINDOW = 3
ORDER_RATE_WINDOW_SECONDS = 600   # 10 phút tối đa 3 đơn / người
ORDER_EXPIRE_SECONDS = 900        # Đơn chờ thanh toán hết hạn sau 15 phút
LATE_PAYMENT_GRACE_SECONDS = 1800 # Vẫn khớp giao dịch trễ trong vòng 30 phút để khách không mất tiền
AUTOBANK_POLL_SECONDS = 6         # Chu kỳ quét lịch sử Autobank.dev (giây)

DEFAULT_WORKER_URL = "https://key.nqtaff01.workers.dev"
AUTOBANK_HISTORY_URL = "https://autobank.dev/apiv2/autobank/history"
DISCORD_API_BASE = "https://discord.com/api/v9"
DISCORD_GATEWAY_URL = "wss://gateway.discord.gg/?v=9&encoding=json"

BASE_DIR = Path(__file__).resolve().parent
CONFIG_PATH = BASE_DIR / "bot_sell_config.json"
DATA_PATH = BASE_DIR / "bot_sell_data.json"

USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/131.0.0.0 Safari/537.36"
)

SUPER_PROPERTIES_B64 = base64.b64encode(
    json.dumps(
        {
            "os": "Windows",
            "browser": "Chrome",
            "device": "",
            "system_locale": "vi-VN",
            "browser_user_agent": USER_AGENT,
            "browser_version": "131.0.0.0",
            "os_version": "10",
            "referrer": "",
            "referring_domain": "",
            "referrer_current": "",
            "referring_domain_current": "",
            "release_channel": "stable",
            "client_build_number": 346892,
            "client_event_source": None,
        },
        separators=(",", ":"),
    ).encode("utf-8")
).decode("ascii")

# Bảng ánh xạ tên viết tắt ngân hàng Việt Nam sang mã chuẩn VietQR (img.vietqr.io)
VIETQR_BANK_MAP: Dict[str, str] = {
    "MB": "MB",
    "MBBANK": "MB",
    "VCB": "VCB",
    "VIETCOMBANK": "VCB",
    "ACB": "ACB",
    "BIDV": "BIDV",
    "ICB": "ICB",
    "CTG": "ICB",
    "VIETINBANK": "ICB",
    "TCB": "TCB",
    "TECHCOMBANK": "TCB",
    "TPB": "TPB",
    "TPBANK": "TPB",
    "VPB": "VPB",
    "VPBANK": "VPB",
    "MSB": "MSB",
    "OCB": "OCB",
    "SHB": "SHB",
    "STB": "STB",
    "SACOMBANK": "STB",
    "HDB": "HDB",
    "HDBANK": "HDB",
    "VIB": "VIB",
    "EIB": "EIB",
    "EXIMBANK": "EIB",
    "SEAB": "SEAB",
    "SEABANK": "SEAB",
    "LPB": "LPB",
    "LPBANK": "LPB",
    "LIENVIETPOSTBANK": "LPB",
    "ABB": "ABB",
    "ABBBANK": "ABB",
    "BAB": "BAB",
    "BACABANK": "BAB",
    "NAB": "NAB",
    "NAMABANK": "NAB",
    "VBA": "VBA",
    "AGRIBANK": "VBA",
    "CAKE": "CAKE",
    "UBANK": "UBANK",
    "TIMO": "TIMO",
    "BVB": "BVB",
    "BAOVIETBANK": "BVB",
    "PVCB": "PVCB",
    "PVCOMBANK": "PVCB",
    "SCB": "SCB",
    "WOORI": "WVN",
    "WVN": "WVN",
}

# Danh mục chức năng bán lẻ (khớp 100% với FEATURE_CATALOG trên Cloudflare Worker!)
FEATURE_CATALOG_BOT: Dict[str, Dict[str, Any]] = {
    "spam":        {"label": "💬 Spam — Treo Nhây",       "default_pct": 30, "aliases": ["spam", "sp", "nhay", "treonhay"]},
    "treo_ngon":   {"label": "📜 Treo Ngôn Nhiều Dòng",   "default_pct": 30, "aliases": ["ngon", "treongon", "treo_ngon"]},
    "fake_typing": {"label": "⌨️ Fake Typing",            "default_pct": 20, "aliases": ["typing", "faketyping", "fake_typing"]},
    "multi_task":  {"label": "⚡ Chạy Song Song Đa Nhiệm", "default_pct": 35, "aliases": ["multi", "songsong", "multitask", "multi_task", "danhien", "danhiệm"]},
    "voice":       {"label": "🎙️ Treo Voice 24/7",         "default_pct": 30, "aliases": ["voice", "treo", "treovoice", "room"]},
    "music":       {"label": "🎵 Xả Nhạc Voice",           "default_pct": 30, "aliases": ["music", "nhac", "xanhac"]},
    "live_mic":    {"label": "🎤 Live Mic 1000dB & Vang",  "default_pct": 35, "aliases": ["mic", "livemic", "live_mic", "noimic"]},
    "fake_game":   {"label": "🎮 Fake Game Presence",      "default_pct": 25, "aliases": ["game", "fakegame", "fake_game"]},
    "auto_quest":  {"label": "🎁 Auto Quest Discord Orbs", "default_pct": 30, "aliases": ["quest", "orbs", "autoquest", "auto_quest"]},
    "bot_nuke":    {"label": "🤖 Bot Nuke Server",         "default_pct": 40, "aliases": ["botnuke", "bot_nuke", "bnuke"]},
    "user_nuke":   {"label": "🔥 User Nuke Server",        "default_pct": 40, "aliases": ["usernuke", "user_nuke", "unuke"]},
}
FEATURE_ALIAS_TO_ID: Dict[str, str] = {}
for _fid, _fmeta in FEATURE_CATALOG_BOT.items():
    FEATURE_ALIAS_TO_ID[_fid] = _fid
    for _al in _fmeta["aliases"]:
        FEATURE_ALIAS_TO_ID[_al] = _fid


def parse_features_tokens(tokens: List[str]) -> Tuple[Optional[List[str]], List[str]]:
    """
    Phân tích danh sách chức năng từ các tham số lệnh (VD: ['spam'], ['voice,music'], ['mic', 'game']).
    Trả về (allowed_features_or_none_if_invalid, unknown_tokens).
    Nếu không truyền tham số hoặc truyền 'full'/'all' -> trả về (['all'], []).
    """
    if not tokens:
        return (["all"], [])
    raw_items: List[str] = []
    for t in tokens:
        for part in re.split(r"[,+/|]+", t.strip().lower()):
            if part:
                raw_items.append(part)
    if not raw_items:
        return (["all"], [])
    if any(x in ("all", "full", "fullall", "tatca", "*") for x in raw_items):
        return (["all"], [])
    resolved: List[str] = []
    unknown: List[str] = []
    for item in raw_items:
        fid = FEATURE_ALIAS_TO_ID.get(item)
        if fid:
            if fid not in resolved:
                resolved.append(fid)
        else:
            unknown.append(item)
    if unknown:
        return (None, unknown)
    if len(resolved) >= len(FEATURE_CATALOG_BOT):
        return (["all"], [])
    return (resolved, [])


def format_features_label_bot(allowed_features: Optional[List[str]]) -> str:
    if not allowed_features or "all" in allowed_features:
        return "🌟 Full Tất Cả Chức Năng"
    return ", ".join(FEATURE_CATALOG_BOT.get(f, {}).get("label", f) for f in allowed_features)


# ==============================================================================
# HÀM TIỆN ÍCH HIỂN THỊ & ĐỊNH DẠNG
# ==============================================================================

class C:
    RESET = "\033[0m"
    BOLD = "\033[1m"
    GREEN = "\033[92m"
    CYAN = "\033[96m"
    YELLOW = "\033[93m"
    RED = "\033[91m"
    MAGENTA = "\033[95m"


def log_info(msg: str) -> None:
    now_str = datetime.now().strftime("%H:%M:%S")
    print(f"{C.CYAN}[{now_str}]{C.RESET} {msg}", flush=True)


def log_ok(msg: str) -> None:
    now_str = datetime.now().strftime("%H:%M:%S")
    print(f"{C.GREEN}[{now_str}] [OK]{C.RESET} {msg}", flush=True)


def log_warn(msg: str) -> None:
    now_str = datetime.now().strftime("%H:%M:%S")
    print(f"{C.YELLOW}[{now_str}] [WARN]{C.RESET} {msg}", flush=True)


def log_err(msg: str) -> None:
    now_str = datetime.now().strftime("%H:%M:%S")
    print(f"{C.RED}[{now_str}] [ERR]{C.RESET} {msg}", flush=True)


def mask_secret(val: str) -> str:
    s = (val or "").strip()
    if len(s) <= 10:
        return "*" * len(s)
    return f"{s[:6]}...{s[-4:]}"


def format_vnd(amount: int) -> str:
    return f"{int(amount):,}đ"


def format_ts(epoch_sec: float) -> str:
    if not epoch_sec:
        return "N/A"
    return datetime.fromtimestamp(epoch_sec).strftime("%d/%m/%Y %H:%M:%S")


def normalize_bank_code(raw: str) -> str:
    cleaned = re.sub(r"[^A-Z0-9]", "", (raw or "").strip().upper())
    return VIETQR_BANK_MAP.get(cleaned, cleaned)


def parse_money_input(raw: str) -> Optional[int]:
    """Hỗ trợ nhập tiền linh hoạt: 5000, 5,000, 5k, 100k, 1tr, 1.5tr, 500000..."""
    s = (raw or "").strip().lower().replace(",", "").replace("_", "").replace("đ", "").replace("vnd", "")
    if not s:
        return None
    mult = 1
    if s.endswith("tr") or s.endswith("trieu"):
        s = re.sub(r"(trieu|tr)$", "", s).strip()
        mult = 1_000_000
    elif s.endswith("m"):
        s = s[:-1].strip()
        mult = 1_000_000
    elif s.endswith("k"):
        s = s[:-1].strip()
        mult = 1_000
    try:
        val = int(round(float(s) * mult))
        return val if val >= 0 else None
    except ValueError:
        return None


def parse_duration_spec(raw: str) -> Optional[Dict[str, Any]]:
    """
    Phân tích chuỗi thời hạn mua key theo Số Giờ / Số Tháng / Số Năm:
    - Giờ:   1h, 3h, 6gio, 12 giờ, 24g
    - Tháng: 1thang, 2 tháng, 3m, 6th
    - Năm:   1nam, 2 năm, 1y
    Trả về dict: {unit: 'hour'|'month'|'year', count: int, days: int, hours: int, canonical: str, label: str}
    """
    s = (raw or "").strip().lower()
    s = re.sub(r"\s+", "", s)
    if not s:
        return None

    m = re.match(r"^(\d+)(h|g|gio|giờ|hr|hour|hours|thang|tháng|th|m|month|months|nam|năm|y|yr|year|years)$", s)
    if not m:
        return None

    count = int(m.group(1))
    unit_raw = m.group(2)
    if count <= 0:
        return None

    if unit_raw in ("h", "g", "gio", "giờ", "hr", "hour", "hours"):
        if count > 720:
            return None
        return {
            "unit": "hour",
            "count": count,
            "days": 0,
            "hours": count,
            "canonical": f"{count}h",
            "label": f"{count} Giờ",
        }

    if unit_raw in ("thang", "tháng", "th", "m", "month", "months"):
        if count > 60:
            return None
        return {
            "unit": "month",
            "count": count,
            "days": count * 30,
            "hours": 0,
            "canonical": f"{count}thang",
            "label": f"{count} Tháng ({count * 30} ngày)",
        }

    if unit_raw in ("nam", "năm", "y", "yr", "year", "years"):
        if count > 10:
            return None
        return {
            "unit": "year",
            "count": count,
            "days": count * 365,
            "hours": 0,
            "canonical": f"{count}nam",
            "label": f"{count} Năm ({count * 365} ngày)",
        }

    return None


def extract_discord_user_id(raw: str) -> Optional[str]:
    """Trích xuất Discord User ID từ mention <@123456> hoặc chuỗi số."""
    m = re.search(r"(\d{15,22})", raw or "")
    return m.group(1) if m else None


# ==============================================================================
# BỘ TẠO ẢNH MÃ QR LICENSE KEY THUẦN PYTHON (ISO/IEC 18004 + PNG ZLIB — 0 PHỤ THUỘC)
# ==============================================================================

class LicenseKeyQRGenerator:
    """
    Tạo ảnh PNG mã QR chuẩn ISO/IEC 18004 trực tiếp trong RAM bằng thư viện chuẩn Python
    (không cần cài thêm Pillow/qrcode, không gửi Key ra API bên thứ ba, quét cực nhạy trên iOS!).
    Hỗ trợ Byte Mode cho chuỗi tới 78 byte (Version 1-M, 2-M, 3-M, 4-L — 1 khối Reed-Solomon duy nhất).
    """

    # (version, ecl_format_bits [M=0, L=1], data_codewords, ec_codewords)
    _SPECS: List[Tuple[int, int, int, int]] = [
        (1, 0, 16, 10),  # V1-M (21x21): tối đa 14 byte
        (2, 0, 28, 16),  # V2-M (25x25): tối đa 26 byte (chuẩn cho QT-XXXX-XXXX-XXXX)
        (3, 0, 44, 26),  # V3-M (29x29): tối đa 42 byte
        (4, 1, 80, 20),  # V4-L (33x33): tối đa 78 byte
    ]

    @staticmethod
    def _gf_mul(x: int, y: int) -> int:
        z = 0
        for i in range(7, -1, -1):
            z = (z << 1) ^ ((z >> 7) * 0x11D)
            z ^= ((y >> i) & 1) * x
        return z

    @classmethod
    def _rs_remainder(cls, data: List[int], degree: int) -> List[int]:
        div = [0] * (degree - 1) + [1]
        root = 1
        for _ in range(degree):
            for j in range(degree):
                div[j] = cls._gf_mul(div[j], root)
                if j + 1 < degree:
                    div[j] ^= div[j + 1]
            root = cls._gf_mul(root, 0x02)

        rem = [0] * degree
        for b in data:
            factor = b ^ rem.pop(0)
            rem.append(0)
            for j in range(degree):
                rem[j] ^= cls._gf_mul(div[j], factor)
        return rem

    @classmethod
    def encode_matrix(cls, text: str) -> List[List[bool]]:
        payload = text.strip().encode("utf-8")
        spec = None
        for v, ecl_bits, dcw, ecw in cls._SPECS:
            if len(payload) + 2 <= dcw:
                spec = (v, ecl_bits, dcw, ecw)
                break
        if spec is None:
            payload = payload[:76]
            spec = cls._SPECS[-1]

        version, ecl_bits, data_cw, ec_cw = spec
        size = version * 4 + 17

        # 1. Đóng gói bit Byte Mode (0100) + độ dài 8-bit + dữ liệu + padding 0xEC/0x11
        bits: List[int] = [0, 1, 0, 0]
        n = len(payload)
        for i in range(7, -1, -1):
            bits.append((n >> i) & 1)
        for byte_val in payload:
            for i in range(7, -1, -1):
                bits.append((byte_val >> i) & 1)

        cap_bits = data_cw * 8
        for _ in range(min(4, cap_bits - len(bits))):
            bits.append(0)
        while len(bits) % 8 != 0:
            bits.append(0)

        data_bytes = [
            sum(bits[idx + b] << (7 - b) for b in range(8))
            for idx in range(0, len(bits), 8)
        ]
        pad_seq = [0xEC, 0x11]
        while len(data_bytes) < data_cw:
            data_bytes.append(pad_seq[len(data_bytes) % 2])

        all_codewords = data_bytes + cls._rs_remainder(data_bytes, ec_cw)
        code_bits: List[int] = []
        for cw in all_codewords:
            for i in range(7, -1, -1):
                code_bits.append((cw >> i) & 1)

        # 2. Khởi tạo lưới & đặt các mẫu chức năng cố định (Finder, Separator, Alignment, Timing, Format)
        modules = [[False] * size for _ in range(size)]
        is_func = [[False] * size for _ in range(size)]

        def set_func(x: int, y: int, dark: bool) -> None:
            if 0 <= x < size and 0 <= y < size:
                modules[y][x] = dark
                is_func[y][x] = True

        for fx, fy in ((3, 3), (size - 4, 3), (3, size - 4)):
            for dy in range(-4, 5):
                for dx in range(-4, 5):
                    xx, yy = fx + dx, fy + dy
                    if 0 <= xx < size and 0 <= yy < size:
                        dist = max(abs(dx), abs(dy))
                        set_func(xx, yy, dist != 2 and dist != 4)

        for i in range(size):
            if not is_func[6][i]:
                set_func(i, 6, i % 2 == 0)
            if not is_func[i][6]:
                set_func(6, i, i % 2 == 0)

        if version >= 2:
            ac = size - 7
            for dy in range(-2, 3):
                for dx in range(-2, 3):
                    set_func(ac + dx, ac + dy, max(abs(dx), abs(dy)) != 1)

        # Đánh dấu vùng Format Bits trước khi rải dữ liệu
        def draw_format(fmt_mask: int) -> None:
            fmt_data = (ecl_bits << 3) | fmt_mask
            rem = fmt_data
            for _ in range(10):
                rem = (rem << 1) ^ ((rem >> 9) * 0x537)
            fbits = ((fmt_data << 10) | rem) ^ 0x5412

            def gbit(idx: int) -> bool:
                return ((fbits >> idx) & 1) != 0

            for i in range(6):
                set_func(8, i, gbit(i))
            set_func(8, 7, gbit(6))
            set_func(8, 8, gbit(7))
            set_func(7, 8, gbit(8))
            for i in range(9, 15):
                set_func(14 - i, 8, gbit(i))

            for i in range(8):
                set_func(size - 1 - i, 8, gbit(i))
            for i in range(8, 15):
                set_func(8, size - 15 + i, gbit(i))
            set_func(8, size - 8, True)  # Dark module bắt buộc

        draw_format(0)

        # 3. Rải dữ liệu Zigzag 2 cột từ phải sang trái (bỏ qua cột timing x = 6)
        bit_idx = 0
        right = size - 1
        upward = True
        while right >= 1:
            if right == 6:
                right -= 1
            ys = range(size - 1, -1, -1) if upward else range(size)
            for y in ys:
                for x in (right, right - 1):
                    if not is_func[y][x]:
                        dark_val = (code_bits[bit_idx] == 1) if bit_idx < len(code_bits) else False
                        modules[y][x] = dark_val
                        bit_idx += 1
            upward = not upward
            right -= 2

        # 4. Chọn Mask tốt nhất (ít vùng đồng màu nhất) trong 8 Mask chuẩn
        base_modules = [row[:] for row in modules]

        def mask_cond(m: int, x: int, y: int) -> bool:
            if m == 0:
                return (x + y) % 2 == 0
            if m == 1:
                return y % 2 == 0
            if m == 2:
                return x % 3 == 0
            if m == 3:
                return (x + y) % 3 == 0
            if m == 4:
                return ((y // 2) + (x // 3)) % 2 == 0
            if m == 5:
                return ((x * y) % 2 + (x * y) % 3) == 0
            if m == 6:
                return (((x * y) % 2 + (x * y) % 3) % 2) == 0
            return (((x + y) % 2 + (x * y) % 3) % 2) == 0

        best_mask = 0
        best_penalty = 10**9
        for m in range(8):
            for y in range(size):
                for x in range(size):
                    modules[y][x] = base_modules[y][x] ^ (not is_func[y][x] and mask_cond(m, x, y))
            draw_format(m)

            # Tính điểm phạt đơn giản hóa chuẩn hàng/cột + khối 2x2
            pen = 0
            for y in range(size):
                run_c = 1
                for x in range(1, size):
                    if modules[y][x] == modules[y][x - 1]:
                        run_c += 1
                        if run_c == 5:
                            pen += 3
                        elif run_c > 5:
                            pen += 1
                    else:
                        run_c = 1
            for x in range(size):
                run_c = 1
                for y in range(1, size):
                    if modules[y][x] == modules[y - 1][x]:
                        run_c += 1
                        if run_c == 5:
                            pen += 3
                        elif run_c > 5:
                            pen += 1
                    else:
                        run_c = 1
            for y in range(size - 1):
                for x in range(size - 1):
                    c = modules[y][x]
                    if c == modules[y][x + 1] == modules[y + 1][x] == modules[y + 1][x + 1]:
                        pen += 3
            if pen < best_penalty:
                best_penalty = pen
                best_mask = m

        for y in range(size):
            for x in range(size):
                modules[y][x] = base_modules[y][x] ^ (not is_func[y][x] and mask_cond(best_mask, x, y))
        draw_format(best_mask)
        return modules

    @classmethod
    def make_png(cls, key_text: str, scale: int = 16, quiet_zone: int = 4) -> bytes:
        """Xuất ảnh PNG đen-trắng sắc nét (Grayscale 8-bit) cho chuỗi License Key."""
        matrix = cls.encode_matrix(key_text)
        m_size = len(matrix)
        total_modules = m_size + quiet_zone * 2
        img_px = total_modules * scale

        white_row = b"\x00" + (b"\xff" * img_px)
        raw_rows: List[bytes] = [white_row] * (quiet_zone * scale)

        for y in range(m_size):
            row_buf = bytearray(1 + img_px)
            row_buf[0] = 0  # PNG filter type 0 (None)
            # Quiet zone trái
            left_pad = quiet_zone * scale
            row_buf[1 : 1 + left_pad] = b"\xff" * left_pad
            pos = 1 + left_pad
            for x in range(m_size):
                val = b"\x00" if matrix[y][x] else b"\xff"
                row_buf[pos : pos + scale] = val * scale
                pos += scale
            # Quiet zone phải
            row_buf[pos : pos + left_pad] = b"\xff" * left_pad
            built = bytes(row_buf)
            for _ in range(scale):
                raw_rows.append(built)

        raw_rows.extend([white_row] * (quiet_zone * scale))
        raw_stream = b"".join(raw_rows)

        def png_chunk(chunk_type: bytes, data: bytes) -> bytes:
            crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
            return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)

        ihdr = struct.pack(">IIBBBBB", img_px, img_px, 8, 0, 0, 0, 0)  # 8-bit Grayscale
        idat = zlib.compress(raw_stream, level=6)
        return (
            b"\x89PNG\r\n\x1a\n"
            + png_chunk(b"IHDR", ihdr)
            + png_chunk(b"IDAT", idat)
            + png_chunk(b"IEND", b"")
        )


# ==============================================================================
# LƯU TRỮ DỮ LIỆU BỀN VỮNG (GIÁ, SELLER, ĐƠN HÀNG, CHỐNG TRÙNG GIAO DỊCH)
# ==============================================================================

class SellDatabase:
    def __init__(self, path: Path) -> None:
        self.path = path
        self.lock = asyncio.Lock()
        self.data: Dict[str, Any] = {
            "admins": [SUPER_ADMIN_ID],
            "sellers": {},  # user_id -> {"added_by": str, "added_at": float}
            "prices": {
                "hour": 5000,     # Giá mặc định 1 Giờ (Full chức năng — Admin chỉnh tùy ý bằng lệnh setgia)
                "month": 100000,  # Giá mặc định 1 Tháng (Full chức năng)
                "year": 500000,   # Giá mặc định 1 Năm (Full chức năng)
            },
            "feature_price_pct": {
                k: v["default_pct"] for k, v in FEATURE_CATALOG_BOT.items()
            },
            "custom_packages": {},  # VD: {"3h": 12000, "6thang": 450000}
            "max_devices": 1,
            "key_prefix": "QT",
            "bank": {
                "bank_code": "",
                "account_no": "",
                "account_name": "",
            },
            "rate_limits": {},      # user_id -> [epoch_sec, ...]
            "orders": {},           # order_code -> order_dict
            "processed_tx_ids": [], # Danh sách transactionID Autobank đã cộng/xuất key
        }
        self._load()

    def _load(self) -> None:
        if not self.path.exists():
            self._save_sync()
            return
        try:
            loaded = json.loads(self.path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                for k, v in loaded.items():
                    if k in ("prices", "bank", "feature_price_pct") and isinstance(v, dict):
                        self.data[k].update(v)
                    else:
                        self.data[k] = v
        except Exception as exc:
            log_warn(f"Không đọc được {self.path.name}, dùng dữ liệu mặc định: {exc}")

        if SUPER_ADMIN_ID not in self.data.get("admins", []):
            self.data.setdefault("admins", []).append(SUPER_ADMIN_ID)
        self._save_sync()

    def _save_sync(self) -> None:
        tmp_path = self.path.with_suffix(".tmp")
        tmp_path.write_text(
            json.dumps(self.data, ensure_ascii=False, indent=2),
            encoding="utf-8",
        )
        tmp_path.replace(self.path)

    async def save(self) -> None:
        async with self.lock:
            self._save_sync()

    def is_admin(self, user_id: str) -> bool:
        uid = str(user_id)
        return uid == SUPER_ADMIN_ID or uid in self.data.get("admins", [])

    def is_seller(self, user_id: str) -> bool:
        return str(user_id) in self.data.get("sellers", {})

    def calculate_price(
        self,
        spec: Dict[str, Any],
        user_id: str,
        allowed_features: Optional[List[str]] = None,
    ) -> Tuple[int, int, int]:
        """Trả về (base_price, discount_percent, final_price), tự tính theo chức năng lẻ nếu thuê lẻ."""
        canonical = spec["canonical"]
        custom = self.data.get("custom_packages", {}).get(canonical)
        if custom is not None and int(custom) > 0:
            full_price = int(custom)
        else:
            unit_price = int(self.data["prices"].get(spec["unit"], 0))
            full_price = unit_price * int(spec["count"])

        if full_price <= 0:
            return (0, 0, 0)

        af = allowed_features or ["all"]
        if "all" in af:
            base_price = full_price
        else:
            pct_map = self.data.get("feature_price_pct", {})
            total_pct = sum(
                int(pct_map.get(fid, FEATURE_CATALOG_BOT.get(fid, {}).get("default_pct", 35)))
                for fid in af
            )
            capped_pct = max(5, min(100, total_pct))
            base_price = max(1000, int(round(full_price * capped_pct / 100.0)))

        if self.is_seller(user_id):
            disc = SELLER_DISCOUNT_PERCENT
            final_price = max(1000, int(round(base_price * (100 - disc) / 100.0)))
            return (base_price, disc, final_price)

        return (base_price, 0, base_price)

    async def check_and_record_order_rate(self, user_id: str) -> Tuple[bool, int]:
        """
        Kiểm tra giới hạn tối đa 3 đơn trong 10 phút (600s) cho mỗi người.
        Trả về (allowed, wait_seconds_if_blocked).
        """
        uid = str(user_id)
        now = time.time()
        async with self.lock:
            rl_map = self.data.setdefault("rate_limits", {})
            history = [
                float(t)
                for t in rl_map.get(uid, [])
                if now - float(t) < ORDER_RATE_WINDOW_SECONDS
            ]
            if len(history) >= MAX_ORDERS_PER_WINDOW:
                rl_map[uid] = history
                self._save_sync()
                oldest = min(history)
                wait_sec = max(1, int(math.ceil(ORDER_RATE_WINDOW_SECONDS - (now - oldest))))
                return (False, wait_sec)

            history.append(now)
            rl_map[uid] = history
            self._save_sync()
            return (True, 0)

    async def generate_unique_order_code(self) -> str:
        async with self.lock:
            orders = self.data.setdefault("orders", {})
            for _ in range(100):
                digits = "".join(random.choices(string.digits, k=6))
                code = f"QT{digits}"
                if code not in orders:
                    return code
            return f"QT{int(time.time()) % 1000000:06d}"


# ==============================================================================
# KẾT NỐI CLOUDFLARE WORKER TỰ ĐỘNG XUẤT KEY APP
# ==============================================================================

class CloudflareKeyIssuer:
    def __init__(self, worker_url: str, admin_secret: str, admin_pin: str = "") -> None:
        self.worker_url = (worker_url or DEFAULT_WORKER_URL).rstrip("/")
        self.admin_secret = (admin_secret or "").strip()
        self.admin_pin = (admin_pin or "").strip()
        self._cookie_sid: Optional[str] = None
        self._csrf_token: Optional[str] = None
        self._session_exp: float = 0.0
        self._lock = asyncio.Lock()

    def _headers(self, include_csrf: bool = False) -> Dict[str, str]:
        hdrs = {
            "Content-Type": "application/json",
            "Accept": "application/json",
            "User-Agent": USER_AGENT,
        }
        if self._cookie_sid:
            hdrs["Cookie"] = f"QT_ADMIN_SID={self._cookie_sid}"
        if include_csrf and self._csrf_token:
            hdrs["X-Admin-CSRF"] = self._csrf_token
        return hdrs

    async def _authenticate(self, http: aiohttp.ClientSession) -> Tuple[bool, str]:
        if not self.admin_secret:
            return (False, "Chưa cấu hình mật khẩu ADMIN_SECRET của Cloudflare Worker.")

        try:
            async with http.post(
                f"{self.worker_url}/admin/challenge",
                headers={"User-Agent": USER_AGENT, "Accept": "application/json"},
                timeout=aiohttp.ClientTimeout(total=12),
            ) as chal_resp:
                chal_data = await chal_resp.json(content_type=None)
                challenge = str(chal_data.get("challenge") or "")
        except Exception as exc:
            return (False, f"Lỗi kết nối Cloudflare /admin/challenge: {exc}")

        # Thử ký bằng SHA256(password) trước; nếu người dùng nhập sẵn chuỗi SHA256 64 ký tự thì fallback
        candidates = [hashlib.sha256(self.admin_secret.encode("utf-8")).hexdigest().lower()]
        if re.fullmatch(r"[0-9a-fA-F]{64}", self.admin_secret):
            candidates.append(self.admin_secret.lower())

        last_err = "Sai mật khẩu quản trị Cloudflare."
        for idx, pass_hash in enumerate(candidates):
            if idx > 0:
                # Xin challenge mới vì challenge cũ chỉ dùng 1 lần
                try:
                    async with http.post(
                        f"{self.worker_url}/admin/challenge",
                        headers={"User-Agent": USER_AGENT, "Accept": "application/json"},
                        timeout=aiohttp.ClientTimeout(total=12),
                    ) as r2:
                        d2 = await r2.json(content_type=None)
                        challenge = str(d2.get("challenge") or "")
                except Exception:
                    break

            auth_body: Dict[str, Any] = {"pin": self.admin_pin}
            if challenge:
                proof = hmac.new(
                    pass_hash.encode("utf-8"),
                    challenge.encode("utf-8"),
                    hashlib.sha256,
                ).hexdigest()
                auth_body["challenge"] = challenge
                auth_body["proof"] = proof
            else:
                auth_body["password"] = self.admin_secret

            try:
                async with http.post(
                    f"{self.worker_url}/admin/auth",
                    json=auth_body,
                    headers={"Content-Type": "application/json", "User-Agent": USER_AGENT},
                    timeout=aiohttp.ClientTimeout(total=12),
                ) as auth_resp:
                    auth_json = await auth_resp.json(content_type=None)
                    set_cookie = auth_resp.headers.get("Set-Cookie", "")
                    if auth_resp.status == 200 and auth_json.get("ok"):
                        m = re.search(r"QT_ADMIN_SID=([^;]+)", set_cookie)
                        if m:
                            self._cookie_sid = m.group(1)
                            self._csrf_token = str(auth_json.get("csrf") or "")
                            self._session_exp = float(auth_json.get("exp") or (time.time() + 7000))
                            return (True, "OK")
                        return (False, "Worker không trả về cookie phiên QT_ADMIN_SID.")
                    last_err = str(auth_json.get("error") or f"HTTP {auth_resp.status}")
            except Exception as exc:
                last_err = f"Lỗi xác thực Cloudflare: {exc}"

        return (False, last_err)

    async def create_license_key(
        self,
        http: aiohttp.ClientSession,
        days: int,
        hours: int,
        note: str,
        max_devices: int = 1,
        prefix: str = "QT",
        allowed_features: Optional[List[str]] = None,
    ) -> Tuple[bool, str]:
        """Tạo License Key thực tế trên Cloudflare Worker (hỗ trợ cả Key Full & Key thuê lẻ theo chức năng)."""
        async with self._lock:
            for attempt in range(2):
                if not self._cookie_sid or not self._csrf_token or time.time() >= (self._session_exp - 60):
                    ok, err = await self._authenticate(http)
                    if not ok:
                        return (False, err)

                payload = {
                    "days": int(days),
                    "hours": int(hours),
                    "minutes": 0,
                    "quantity": 1,
                    "max_devices": max(1, int(max_devices)),
                    "prefix": (prefix or "QT")[:6],
                    "email": note[:110],
                    "start_on_activate": True,
                    "allowed_features": allowed_features or ["all"],
                }
                try:
                    async with http.post(
                        f"{self.worker_url}/admin/generate",
                        json=payload,
                        headers=self._headers(include_csrf=True),
                        timeout=aiohttp.ClientTimeout(total=15),
                    ) as resp:
                        data = await resp.json(content_type=None)
                        if resp.status == 401 and attempt == 0:
                            self._cookie_sid = None
                            self._csrf_token = None
                            continue
                        if resp.status == 200 and data.get("valid") and data.get("key"):
                            return (True, str(data["key"]))
                        return (False, str(data.get("error") or f"Lỗi tạo key HTTP {resp.status}"))
                except Exception as exc:
                    if attempt == 0:
                        self._cookie_sid = None
                        continue
                    return (False, f"Lỗi gọi /admin/generate: {exc}")

            return (False, "Không thể tạo key sau khi thử đăng nhập lại.")


# ==============================================================================
# KẾT NỐI AUTOBANK.DEV & TẠO MÃ VIETQR ĐỘNG THEO TỪNG ĐƠN
# ==============================================================================

class AutobankService:
    def __init__(self, autobank_token: str) -> None:
        self.autobank_token = (autobank_token or "").strip()

    async def fetch_recent_transactions(
        self, http: aiohttp.ClientSession, count_limit: int = 30
    ) -> Tuple[bool, List[Dict[str, Any]], str]:
        if not self.autobank_token:
            return (False, [], "Chưa nhập Token Autobank.dev")

        payload = {
            "token": self.autobank_token,
            "countlimit": int(count_limit),
        }
        try:
            async with http.post(
                AUTOBANK_HISTORY_URL,
                json=payload,
                headers={
                    "Content-Type": "application/json",
                    "Accept": "application/json",
                    "User-Agent": USER_AGENT,
                },
                timeout=aiohttp.ClientTimeout(total=15),
            ) as resp:
                raw = await resp.json(content_type=None)
                if not isinstance(raw, dict):
                    return (False, [], f"Phản hồi Autobank không hợp lệ (HTTP {resp.status})")

                status_val = raw.get("status")
                if status_val in (1, "1", True, "success"):
                    tx_list = raw.get("data") or raw.get("transactions") or []
                    if isinstance(tx_list, list):
                        return (True, tx_list, "OK")
                    return (True, [], "OK")

                return (False, [], str(raw.get("mes") or raw.get("message") or "Autobank trả về thất bại"))
        except Exception as exc:
            return (False, [], f"Lỗi kết nối Autobank.dev: {exc}")

    @staticmethod
    def build_vietqr_url(
        bank_code: str, account_no: str, account_name: str, amount: int, order_code: str
    ) -> str:
        norm_bank = normalize_bank_code(bank_code)
        clean_acc = re.sub(r"\s+", "", account_no or "")
        q_info = urllib.parse.quote(order_code)
        q_name = urllib.parse.quote((account_name or "").upper())
        return (
            f"https://img.vietqr.io/image/{norm_bank}-{clean_acc}-compact2.png"
            f"?amount={int(amount)}&addInfo={q_info}&accountName={q_name}"
        )

    @staticmethod
    async def download_qr_png(http: aiohttp.ClientSession, qr_url: str) -> Optional[bytes]:
        try:
            async with http.get(
                qr_url,
                headers={"User-Agent": USER_AGENT},
                timeout=aiohttp.ClientTimeout(total=12),
            ) as resp:
                if resp.status == 200:
                    body = await resp.read()
                    if len(body) > 500:
                        return body
        except Exception:
            pass
        return None


# ==============================================================================
# DISCORD USER-TOKEN BOT CHÍNH (GATEWAY V9 + REST V9 + AUTO SELL WORKFLOW)
# ==============================================================================

class AutoSellUserBot:
    def __init__(
        self,
        discord_token: str,
        db: SellDatabase,
        autobank: AutobankService,
        issuer: CloudflareKeyIssuer,
    ) -> None:
        self.discord_token = discord_token.strip().strip('"').strip("'")
        if self.discord_token.lower().startswith("bearer "):
            self.discord_token = self.discord_token[7:].strip()

        self.db = db
        self.autobank = autobank
        self.issuer = issuer

        self.http: Optional[aiohttp.ClientSession] = None
        self.bot_user_id: str = ""
        self.bot_username: str = ""
        self.session_id: Optional[str] = None
        self.resume_gateway_url: Optional[str] = None
        self.last_seq: Optional[int] = None
        self._dm_channel_cache: Dict[str, str] = {}
        self._poll_lock = asyncio.Lock()
        self._running = True

    def _discord_headers(self, json_body: bool = True) -> Dict[str, str]:
        hdrs = {
            "Authorization": self.discord_token,
            "User-Agent": USER_AGENT,
            "X-Super-Properties": SUPER_PROPERTIES_B64,
            "X-Discord-Locale": "vi",
            "Accept": "*/*",
            "Origin": "https://discord.com",
            "Referer": "https://discord.com/channels/@me",
        }
        if json_body:
            hdrs["Content-Type"] = "application/json"
        return hdrs

    async def verify_discord_token(self, http: aiohttp.ClientSession) -> Tuple[bool, str]:
        try:
            async with http.get(
                f"{DISCORD_API_BASE}/users/@me",
                headers=self._discord_headers(json_body=False),
                timeout=aiohttp.ClientTimeout(total=12),
            ) as resp:
                data = await resp.json(content_type=None)
                if resp.status == 200 and data.get("id"):
                    self.bot_user_id = str(data["id"])
                    uname = data.get("username") or "Unknown"
                    gname = data.get("global_name") or uname
                    self.bot_username = f"{gname} (@{uname})"
                    return (True, f"{self.bot_username} | ID: {self.bot_user_id}")
                return (False, f"Token Discord không hợp lệ (HTTP {resp.status}: {data})")
        except Exception as exc:
            return (False, f"Không thể kết nối Discord API: {exc}")

    async def open_dm_channel(self, recipient_id: str) -> Optional[str]:
        uid = str(recipient_id)
        if uid in self._dm_channel_cache:
            return self._dm_channel_cache[uid]
        if not self.http:
            return None

        for attempt in range(2):
            try:
                async with self.http.post(
                    f"{DISCORD_API_BASE}/users/@me/channels",
                    json={"recipient_id": uid},
                    headers=self._discord_headers(json_body=True),
                    timeout=aiohttp.ClientTimeout(total=12),
                ) as resp:
                    data = await resp.json(content_type=None)
                    if resp.status == 429 and attempt == 0:
                        wait_s = float(data.get("retry_after", 1.5))
                        await asyncio.sleep(wait_s + 0.25)
                        continue
                    if resp.status in (200, 201) and data.get("id"):
                        ch_id = str(data["id"])
                        self._dm_channel_cache[uid] = ch_id
                        return ch_id
                    return None
            except Exception:
                return None
        return None

    async def send_message(
        self,
        channel_id: str,
        content: str,
        reply_to_message_id: Optional[str] = None,
        reply_guild_id: Optional[str] = None,
        file_bytes: Optional[bytes] = None,
        filename: str = "qr_thanh_toan.png",
    ) -> bool:
        if not self.http:
            return False

        payload: Dict[str, Any] = {"content": content[:1990]}
        if reply_to_message_id:
            ref: Dict[str, Any] = {
                "message_id": str(reply_to_message_id),
                "channel_id": str(channel_id),
                "fail_if_not_exists": False,
            }
            if reply_guild_id:
                ref["guild_id"] = str(reply_guild_id)
            payload["message_reference"] = ref

        for attempt in range(2):
            try:
                if file_bytes:
                    form = aiohttp.FormData()
                    form.add_field(
                        "payload_json",
                        json.dumps(payload, ensure_ascii=False),
                        content_type="application/json",
                    )
                    form.add_field(
                        "files[0]",
                        file_bytes,
                        filename=filename,
                        content_type="image/png",
                    )
                    async with self.http.post(
                        f"{DISCORD_API_BASE}/channels/{channel_id}/messages",
                        data=form,
                        headers=self._discord_headers(json_body=False),
                        timeout=aiohttp.ClientTimeout(total=20),
                    ) as resp:
                        if resp.status == 429 and attempt == 0:
                            d = await resp.json(content_type=None)
                            await asyncio.sleep(float(d.get("retry_after", 1.5)) + 0.25)
                            continue
                        return resp.status in (200, 201)
                else:
                    async with self.http.post(
                        f"{DISCORD_API_BASE}/channels/{channel_id}/messages",
                        json=payload,
                        headers=self._discord_headers(json_body=True),
                        timeout=aiohttp.ClientTimeout(total=15),
                    ) as resp:
                        if resp.status == 429 and attempt == 0:
                            d = await resp.json(content_type=None)
                            await asyncio.sleep(float(d.get("retry_after", 1.5)) + 0.25)
                            continue
                        return resp.status in (200, 201)
            except Exception as exc:
                log_warn(f"Lỗi gửi tin nhắn tới kênh {channel_id}: {exc}")
                return False
        return False

    async def send_dm(
        self,
        user_id: str,
        content: str,
        file_bytes: Optional[bytes] = None,
        filename: str = "qr_thanh_toan.png",
    ) -> bool:
        dm_ch = await self.open_dm_channel(user_id)
        if not dm_ch:
            return False
        return await self.send_message(
            channel_id=dm_ch,
            content=content,
            file_bytes=file_bytes,
            filename=filename,
        )

    # --------------------------------------------------------------------------
    # VÒNG LẶP ĐỐI SOÁT TỰ ĐỘNG AUTOBANK.DEV & GIAO KEY QUA DM RIÊNG
    # --------------------------------------------------------------------------

    async def autobank_poll_loop(self) -> None:
        while self._running:
            await asyncio.sleep(AUTOBANK_POLL_SECONDS)
            try:
                await self.check_pending_orders_once()
            except Exception as exc:
                log_warn(f"Lỗi vòng lặp kiểm tra Autobank: {exc}")

    async def check_pending_orders_once(self, force_poll: bool = False) -> int:
        if not self.http:
            return 0

        async with self._poll_lock:
            now = time.time()
            orders = self.db.data.get("orders", {})
            changed = False

            # Đánh dấu các đơn quá 15 phút sang trạng thái expired (nhưng vẫn cho phép khớp bù nếu tiền vừa về trong 30 phút)
            matchable_orders: List[Dict[str, Any]] = []
            for o in orders.values():
                st = o.get("status")
                exp_at = float(o.get("expires_at", 0))
                created_at = float(o.get("created_at", 0))
                if st == "pending" and now > exp_at:
                    o["status"] = "expired"
                    changed = True
                    st = "expired"
                if st == "pending" or (st == "expired" and (now - created_at) <= LATE_PAYMENT_GRACE_SECONDS):
                    matchable_orders.append(o)

            if changed:
                await self.db.save()

            if not matchable_orders and not force_poll:
                return 0

            ok, tx_list, err_msg = await self.autobank.fetch_recent_transactions(self.http, count_limit=35)
            if not ok:
                if force_poll:
                    log_warn(f"Check Autobank thất bại: {err_msg}")
                return 0

            processed_set = set(str(x) for x in self.db.data.get("processed_tx_ids", []))
            completed_count = 0

            for tx in tx_list:
                if not isinstance(tx, dict):
                    continue

                tx_type = str(tx.get("type", "IN")).strip().upper()
                if tx_type in ("OUT", "DEBIT", "-", "0"):
                    continue

                raw_desc = str(tx.get("description") or tx.get("content") or tx.get("memo") or "")
                desc_norm = re.sub(r"[^A-Z0-9]", "", raw_desc.upper())
                if not desc_norm:
                    continue

                try:
                    raw_amt = str(tx.get("amount", 0)).replace(",", "").strip()
                    tx_amount = int(round(float(raw_amt)))
                except Exception:
                    continue

                if tx_amount <= 0:
                    continue

                tx_id = str(
                    tx.get("transactionID")
                    or tx.get("id")
                    or tx.get("tid")
                    or f"{tx.get('transactionDate', '')}_{tx_amount}_{desc_norm[:24]}"
                )
                if tx_id in processed_set:
                    continue

                # Kiểm tra mốc thời gian giao dịch (nếu có) để không khớp nhầm lịch sử cũ
                tx_epoch = 0.0
                raw_date = tx.get("transactionDate") or tx.get("time")
                if raw_date is not None:
                    try:
                        val_num = float(str(raw_date).strip())
                        tx_epoch = val_num / 1000.0 if val_num > 100_000_000_000 else val_num
                    except Exception:
                        tx_epoch = 0.0

                matched_order: Optional[Dict[str, Any]] = None
                for order in matchable_orders:
                    if order.get("status") not in ("pending", "expired"):
                        continue
                    code = str(order["order_code"]).upper()
                    if code in desc_norm and tx_amount >= int(order["final_amount"]):
                        if tx_epoch > 0 and tx_epoch < (float(order["created_at"]) - 3600):
                            continue
                        matched_order = order
                        break

                if not matched_order:
                    continue

                # Đánh dấu giao dịch ngay lập tức để chống xuất 2 lần
                processed_set.add(tx_id)
                self.db.data["processed_tx_ids"] = list(processed_set)[-2000:]
                matched_order["status"] = "paid"
                matched_order["paid_at"] = time.time()
                matched_order["paid_amount"] = tx_amount
                matched_order["tx_id"] = tx_id
                await self.db.save()

                await self._fulfill_paid_order(matched_order)
                completed_count += 1

            return completed_count

    async def _fulfill_paid_order(self, order: Dict[str, Any]) -> None:
        assert self.http is not None
        order_code = order["order_code"]
        buyer_id = str(order["user_id"])
        buyer_name = order.get("username", buyer_id)
        dur_label = order["duration_label"]

        allowed_features = order.get("allowed_features") or ["all"]
        feat_label = order.get("features_label") or format_features_label_bot(allowed_features)
        note = f"AutoSell #{order_code} | {feat_label} | Discord {buyer_name} ({buyer_id})"
        ok, key_or_err = await self.issuer.create_license_key(
            self.http,
            days=int(order["days"]),
            hours=int(order["hours"]),
            note=note,
            max_devices=int(self.db.data.get("max_devices", 1)),
            prefix=str(self.db.data.get("key_prefix", "QT")),
            allowed_features=allowed_features,
        )

        if not ok:
            order["status"] = "key_failed"
            order["key_error"] = key_or_err
            await self.db.save()
            log_err(f"Đơn #{order_code} đã nhận tiền nhưng tạo Key lỗi: {key_or_err}")
            await self.send_dm(
                SUPER_ADMIN_ID,
                (
                    f"⚠️ **CẢNH BÁO ADMIN**: Đơn `#{order_code}` của <@{buyer_id}> đã thanh toán "
                    f"**{format_vnd(order.get('paid_amount', order['final_amount']))}** nhưng lỗi gọi Cloudflare tạo key:\n"
                    f"`{key_or_err}`\n"
                    f"Dùng lệnh `duyetdon {order_code}` sau khi kiểm tra kết nối Worker để xuất lại key cho khách!"
                ),
            )
            return

        license_key = key_or_err
        order["license_key"] = license_key
        order["status"] = "paid"
        await self.db.save()

        log_ok(f"Đã xuất Key [{license_key}] ({dur_label}) cho đơn #{order_code} - User {buyer_id}")

        dm_text = (
            f"🎉 **THANH TOÁN THÀNH CÔNG — ĐƠN HÀNG `#{order_code}`**\n"
            f"━━━━━━━━━━━━━━━━━━━━━━\n"
            f"📦 **Gói thời hạn:** `{dur_label}`\n"
            f"🧩 **Chức năng mở khóa:** `{feat_label}`\n"
            f"💰 **Số tiền đã nhận:** `{format_vnd(order.get('paid_amount', order['final_amount']))}`\n"
            f"🔑 **LICENSE KEY CỦA BẠN:**\n"
            f"```\n{license_key}\n```\n"
            f"📲 **Kích hoạt bằng Mã QR:** Mở App chọn **Quét Cam QR** hoặc **Chọn Ảnh QR** từ hình QR đính kèm bên dưới để vào App ngay không cần gõ!\n"
            f"📱 **Lưu ý:** Thời gian của Key chỉ bắt đầu đếm ngược từ lúc bạn kích hoạt vào App lần đầu! Muốn mở khóa thêm chức năng lẻ sau này có thể nhắn ngay mục Support trong App!\n"
            f"Cảm ơn bạn đã ủng hộ **Quoc Thang Studio** ❤️"
        )

        key_qr_png = LicenseKeyQRGenerator.make_png(license_key)
        dm_ok = await self.send_dm(
            buyer_id,
            dm_text,
            file_bytes=key_qr_png,
            filename=f"qr_key_{order_code}.png",
        )
        order["dm_delivered"] = dm_ok
        await self.db.save()

        # Nếu đơn được tạo từ trong Server -> báo xác nhận ở kênh Server (TUYỆT ĐỐI KHÔNG lộ key ở kênh chung!)
        origin_guild = order.get("origin_guild_id")
        origin_ch = order.get("origin_channel_id")
        origin_msg = order.get("origin_message_id")
        if origin_guild and origin_ch:
            if dm_ok:
                pub_notice = (
                    f"✅ <@{buyer_id}> Đơn **`#{order_code}`** (`{dur_label}`) đã thanh toán thành công!\n"
                    f"📬 Bot đã **gửi riêng License Key vào hộp thư (DM)** của bạn. Hãy kiểm tra tin nhắn riêng nhé!"
                )
            else:
                pub_notice = (
                    f"⚠️ <@{buyer_id}> Đơn **`#{order_code}`** (`{dur_label}`) đã thanh toán & tạo Key xong, "
                    f"nhưng bạn đang **tắt nhận tin nhắn riêng (DM)**!\n"
                    f"👉 Hãy mở DM hoặc nhắn trực tiếp vào hộp thư riêng của Bot cú pháp: `laykey {order_code}` để nhận Key ngay!"
                )
            await self.send_message(
                channel_id=str(origin_ch),
                content=pub_notice,
                reply_to_message_id=origin_msg,
                reply_guild_id=str(origin_guild),
            )

    # --------------------------------------------------------------------------
    # XỬ LÝ TIN NHẮN & PHÂN LUỒNG SERVER (@TAG BOT) vs DM RIÊNG (KHÔNG CẦN TAG)
    # --------------------------------------------------------------------------

    async def handle_message_create(self, msg: Dict[str, Any]) -> None:
        author = msg.get("author") or {}
        author_id = str(author.get("id") or "")
        if not author_id or author_id == self.bot_user_id or author.get("bot"):
            return

        raw_content = str(msg.get("content") or "").strip()
        if not raw_content:
            return

        guild_id = msg.get("guild_id")
        channel_id = str(msg.get("channel_id") or "")
        message_id = str(msg.get("id") or "")
        username = author.get("global_name") or author.get("username") or author_id

        is_server = bool(guild_id)
        if is_server:
            # Ở Server: BẮT BUỘC phải tag @TênBot trong nội dung tin nhắn mới phản hồi!
            mention_pattern = rf"<@!?{re.escape(self.bot_user_id)}>"
            if not re.search(mention_pattern, raw_content):
                return
            cleaned = re.sub(mention_pattern, " ", raw_content).strip()
        else:
            # Ở Tin nhắn riêng (DM): Nhắn trực tiếp KHÔNG cần tag! (Nếu khách lỡ tag vẫn tự lọc sạch)
            mention_pattern = rf"<@!?{re.escape(self.bot_user_id)}>"
            cleaned = re.sub(mention_pattern, " ", raw_content).strip()

        # Lọc bỏ ký tự tiền tố tùy chọn (!, /, .) nếu người dùng quen tay gõ !mua, /mua
        cleaned = re.sub(r"^[!/.]+", "", cleaned).strip()

        if not cleaned:
            await self._cmd_help(channel_id, message_id, guild_id, author_id, is_server)
            return

        parts = cleaned.split()
        cmd = parts[0].lower()
        args = parts[1:]

        # Nhóm lệnh Khách Hàng & Seller
        if cmd in ("menu", "help", "hdsd", "trogiup", "start"):
            await self._cmd_help(channel_id, message_id, guild_id, author_id, is_server)
        elif cmd in ("gia", "banggia", "price", "prices"):
            await self._cmd_prices(channel_id, message_id, guild_id, author_id)
        elif cmd in ("mua", "buy", "order", "muakey"):
            await self._cmd_buy(channel_id, message_id, guild_id, author_id, username, args, is_server)
        elif cmd in ("kiemtra", "check", "checkdon"):
            await self._cmd_check(channel_id, message_id, guild_id, author_id, args)
        elif cmd in ("huy", "huydon", "cancel"):
            await self._cmd_cancel(channel_id, message_id, guild_id, author_id, args)
        elif cmd in ("laykey", "mykey", "key", "lichsu"):
            await self._cmd_mykeys(channel_id, message_id, guild_id, author_id, args, is_server)

        # Nhóm lệnh Quản Trị Viên (ID 1242677443366748224)
        elif cmd in ("setgia", "chinhgia"):
            await self._cmd_admin_setgia(channel_id, message_id, guild_id, author_id, args)
        elif cmd in ("setgiale", "giale", "setchucnang"):
            await self._cmd_admin_setgiale(channel_id, message_id, guild_id, author_id, args)
        elif cmd in ("setgoi", "themgoi"):
            await self._cmd_admin_setgoi(channel_id, message_id, guild_id, author_id, args)
        elif cmd in ("xoagoi", "delgoi"):
            await self._cmd_admin_xoagoi(channel_id, message_id, guild_id, author_id, args)
        elif cmd in ("setseller", "addseller", "themseller"):
            await self._cmd_admin_setseller(channel_id, message_id, guild_id, author_id, args, add=True)
        elif cmd in ("unseller", "delseller", "xoaseller"):
            await self._cmd_admin_setseller(channel_id, message_id, guild_id, author_id, args, add=False)
        elif cmd in ("listseller", "dsseller", "sellers"):
            await self._cmd_admin_listseller(channel_id, message_id, guild_id, author_id)
        elif cmd in ("setbank", "nganhang"):
            await self._cmd_admin_setbank(channel_id, message_id, guild_id, author_id, args)
        elif cmd in ("setmaxdev", "thietbi"):
            await self._cmd_admin_setmaxdev(channel_id, message_id, guild_id, author_id, args)
        elif cmd in ("taokey", "genkey"):
            await self._cmd_admin_taokey(channel_id, message_id, guild_id, author_id, args, is_server)
        elif cmd in ("duyetdon", "duyet"):
            await self._cmd_admin_duyetdon(channel_id, message_id, guild_id, author_id, args)
        elif cmd in ("doanhthu", "thongke", "stats"):
            await self._cmd_admin_stats(channel_id, message_id, guild_id, author_id)
        else:
            prefix_hint = f"<@{self.bot_user_id}> " if is_server else ""
            await self.send_message(
                channel_id,
                f"❓ Lệnh không hợp lệ. Gõ `{prefix_hint}menu` để xem hướng dẫn mua Key tự động!",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )

    # --------------------------------------------------------------------------
    # CHI TIẾT CÁC LỆNH KHÁCH HÀNG / SELLER
    # --------------------------------------------------------------------------

    async def _cmd_help(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        is_server: bool,
    ) -> None:
        p = f"<@{self.bot_user_id}> " if is_server else ""
        seller_badge = " *(🌟 Tài khoản SELLER: Đang được giảm 30%!)*" if self.db.is_seller(author_id) else ""
        text = (
            f"🤖 **HỆ THỐNG BÁN KEY APP TỰ ĐỘNG 24/7**{seller_badge}\n"
            f"━━━━━━━━━━━━━━━━━━━━━━\n"
            f"📌 **Lệnh mua & tra cứu** *(Ở Server tag Bot, ở IB riêng nhắn thẳng không cần tag)*:\n"
            f"• `{p}gia` — Xem bảng giá Key theo **Giờ / Tháng / Năm**\n"
            f"• `{p}mua <thời_hạn> [chức_năng]` — Tạo đơn mua Key Full hoặc **thuê lẻ từng chức năng** kèm **QR chuyển khoản tự động**\n"
            f"  ↳ Mua **Full chức năng**: `{p}mua 3h`, `{p}mua 1thang`, `{p}mua 1nam`\n"
            f"  ↳ Thuê **Chức năng lẻ** *(chỉ dùng đúng chức năng đã thuê)*: `{p}mua 1thang spam`, `{p}mua 3h voice,music`, `{p}mua 1thang mic,game`\n"
            f"  ↳ Mã chức năng lẻ: `spam`, `voice`, `music`, `mic`, `game`, `botnuke`, `usernuke` (hoặc `full`)\n"
            f"• `{p}kiemtra` — Kiểm tra thanh toán & nhận Key ngay\n"
            f"• `{p}laykey` — Nhận lại danh sách Key đã mua qua hộp thư riêng (DM)\n"
            f"• `{p}huy <mã_đơn>` — Hủy đơn đang chờ\n"
            f"*(Giới hạn bảo vệ: tối đa {MAX_ORDERS_PER_WINDOW} đơn / 10 phút mỗi người)*"
        )
        if self.db.is_admin(author_id):
            text += (
                f"\n\n👑 **Lệnh Admin (`{SUPER_ADMIN_ID}`):**\n"
                f"• `{p}setgia gio <tiền>` | `{p}setgia thang <tiền>` | `{p}setgia nam <tiền>`\n"
                f"• `{p}setgiale <chức_năng> <phần_trăm>` *(VD: `setgiale spam 35`, `setgiale mic 30`)*\n"
                f"• `{p}setgoi <gói> <tiền>` | `{p}xoagoi <gói>` *(VD: `setgoi 3h 12k`)*\n"
                f"• `{p}setseller <@user/ID>` | `{p}unseller <@user/ID>` | `{p}listseller`\n"
                f"• `{p}setbank <MÃ_NH> <SỐ_TK> <CHỦ_TK>` | `{p}setmaxdev <số_máy>`\n"
                f"• `{p}taokey <gói> [@user]` | `{p}duyetdon <mã_đơn>` | `{p}doanhthu`"
            )
        await self.send_message(channel_id, text, reply_to_message_id=message_id, reply_guild_id=guild_id)

    async def _cmd_prices(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
    ) -> None:
        prices = self.db.data["prices"]
        is_sel = self.db.is_seller(author_id)
        p_hour = int(prices.get("hour", 0))
        p_month = int(prices.get("month", 0))
        p_year = int(prices.get("year", 0))

        def fmt_line(label: str, base: int) -> str:
            if base <= 0:
                return f"• **{label}:** `Chưa mở bán`"
            if is_sel:
                disc_val = max(1000, int(round(base * (100 - SELLER_DISCOUNT_PERCENT) / 100.0)))
                return f"• **{label}:** ~~{format_vnd(base)}~~ ➡️ **`{format_vnd(disc_val)}`** *(-30% Seller)*"
            return f"• **{label}:** **`{format_vnd(base)}`**"

        lines = [
            "💎 **BẢNG GIÁ LICENSE KEY APP CHÍNH THỨC**",
            "━━━━━━━━━━━━━━━━━━━━━━",
            fmt_line("1 Giờ (mua theo số giờ tùy ý: 1h, 3h, 12h...)", p_hour),
            fmt_line("1 Tháng / 30 ngày (1thang, 2thang, 6thang...)", p_month),
            fmt_line("1 Năm / 365 ngày (1nam, 2nam...)", p_year),
        ]

        custom_pkgs = self.db.data.get("custom_packages") or {}
        if custom_pkgs:
            lines.append("\n🔥 **Gói Combo Ưu Đãi Riêng:**")
            for k, v in sorted(custom_pkgs.items()):
                lines.append(fmt_line(f"Gói `{k}`", int(v)))

        pct_map = self.db.data.get("feature_price_pct") or {}
        lines.append("\n🧩 **Thuê Key Lẻ Theo Chức Năng** *(tính % theo giá gói Full, mua nhiều chức năng cộng dồn tối đa 100%)*:")
        for fid, meta in FEATURE_CATALOG_BOT.items():
            pct = int(pct_map.get(fid, meta["default_pct"]))
            ex_m = max(1000, int(round(p_month * pct / 100.0))) if p_month > 0 else 0
            if is_sel and ex_m > 0:
                ex_m = max(1000, int(round(ex_m * (100 - SELLER_DISCOUNT_PERCENT) / 100.0)))
            ex_txt = f" *(VD 1 tháng: `{format_vnd(ex_m)}`)*" if ex_m > 0 else ""
            lines.append(f"• `{fid}` ({meta['label']}): **{pct}%** giá Full{ex_txt}")

        if is_sel:
            lines.append("\n🌟 **Trạng thái của bạn:** `SELLER CHÍNH THỨC` *(Đã tự động giảm 30% mọi đơn kể cả Key lẻ!)*")
        else:
            lines.append("\n💡 *Key chỉ bắt đầu tính thời gian khi bạn kích hoạt vào App lần đầu!*")

        prefix_ex = f"<@{self.bot_user_id}> mua 1thang" if guild_id else "mua 1thang"
        lines.append(f"👉 Mua Full: `{prefix_ex}` | Thuê lẻ: `{prefix_ex} spam` hoặc `{prefix_ex} voice,music`")

        await self.send_message(
            channel_id,
            "\n".join(lines),
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
        )

    async def _cmd_buy(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        username: str,
        args: List[str],
        is_server: bool,
    ) -> None:
        if not args:
            ex = f"<@{self.bot_user_id}> " if is_server else ""
            await self.send_message(
                channel_id,
                (
                    f"⚠️ Vui lòng nhập thời hạn Key muốn mua (**Giờ / Tháng / Năm**) và tùy chọn chức năng lẻ.\n"
                    f"• Mua Full: `{ex}mua 3h` | `{ex}mua 1thang` | `{ex}mua 1nam`\n"
                    f"• Thuê lẻ chức năng: `{ex}mua 1thang spam` | `{ex}mua 3h voice,music` | `{ex}mua 1thang mic,game`"
                ),
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        spec = parse_duration_spec(args[0])
        feat_tokens: List[str] = args[1:]
        if not spec and len(args) >= 2:
            spec = parse_duration_spec(args[0] + args[1])
            feat_tokens = args[2:]
        if not spec:
            await self.send_message(
                channel_id,
                "❌ Định dạng thời hạn không hợp lệ! Hãy nhập theo **Giờ (`1h`, `6h`, `24h`)**, **Tháng (`1thang`, `3thang`)**, hoặc **Năm (`1nam`)**.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        allowed_features, unknown_feats = parse_features_tokens(feat_tokens)
        if allowed_features is None:
            valid_codes = ", ".join(f"`{k}`" for k in FEATURE_CATALOG_BOT.keys())
            await self.send_message(
                channel_id,
                (
                    f"❌ Không nhận diện được chức năng: `{', '.join(unknown_feats)}`.\n"
                    f"👉 Mã chức năng hợp lệ: {valid_codes}, hoặc `full` để mua tất cả."
                ),
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        features_label = format_features_label_bot(allowed_features)

        bank = self.db.data.get("bank", {})
        bank_code = str(bank.get("bank_code") or "").strip()
        account_no = str(bank.get("account_no") or "").strip()
        account_name = str(bank.get("account_name") or "").strip()
        if not bank_code or not account_no:
            await self.send_message(
                channel_id,
                "⚠️ Hệ thống chưa cấu hình tài khoản ngân hàng nhận tiền. Admin vui lòng dùng lệnh `setbank <MÃ_NH> <SỐ_TK> <TÊN_CHỦ_TK>`!",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        base_price, disc_pct, final_price = self.db.calculate_price(spec, author_id, allowed_features=allowed_features)
        if final_price <= 0:
            await self.send_message(
                channel_id,
                "⚠️ Gói thời hạn này hiện chưa được Admin mở giá bán.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        # Kiểm tra giới hạn tối đa 3 đơn trong 10 phút của người dùng này
        allowed, wait_sec = await self.db.check_and_record_order_rate(author_id)
        if not allowed:
            mins = wait_sec // 60
            secs = wait_sec % 60
            await self.send_message(
                channel_id,
                (
                    f"⏳ <@{author_id}> Bạn đã tạo tối đa **{MAX_ORDERS_PER_WINDOW} đơn trong 10 phút**!\n"
                    f"Vui lòng thanh toán đơn đang có hoặc đợi **{mins} phút {secs} giây** nữa để tạo đơn mới."
                ),
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        order_code = await self.db.generate_unique_order_code()
        now = time.time()
        exp_at = now + ORDER_EXPIRE_SECONDS

        order_obj: Dict[str, Any] = {
            "order_code": order_code,
            "user_id": author_id,
            "username": username,
            "origin_guild_id": str(guild_id) if guild_id else None,
            "origin_channel_id": channel_id,
            "origin_message_id": message_id,
            "unit": spec["unit"],
            "count": spec["count"],
            "days": spec["days"],
            "hours": spec["hours"],
            "duration_label": spec["label"],
            "allowed_features": allowed_features,
            "features_label": features_label,
            "base_amount": base_price,
            "discount_percent": disc_pct,
            "final_amount": final_price,
            "is_seller": disc_pct > 0,
            "status": "pending",
            "created_at": now,
            "expires_at": exp_at,
            "paid_at": None,
            "tx_id": None,
            "license_key": None,
            "dm_delivered": False,
        }

        async with self.db.lock:
            self.db.data.setdefault("orders", {})[order_code] = order_obj
            self.db._save_sync()

        qr_url = AutobankService.build_vietqr_url(
            bank_code=bank_code,
            account_no=account_no,
            account_name=account_name,
            amount=final_price,
            order_code=order_code,
        )
        qr_bytes = await AutobankService.download_qr_png(self.http, qr_url) if self.http else None

        price_line = (
            f"~~{format_vnd(base_price)}~~ ➡️ **`{format_vnd(final_price)}`** *(🌟 Ưu đãi Seller -{disc_pct}%)*"
            if disc_pct > 0
            else f"**`{format_vnd(final_price)}`**"
        )

        delivery_note = (
            "📬 *Sau khi quét QR chuyển khoản, Bot sẽ tự động duyệt trong 5–10 giây và **gửi Key riêng vào hộp thư (DM)** cho bạn! (Nhớ mở nhận tin nhắn từ thành viên Server)*"
            if is_server
            else "⚡ *Sau khi quét QR chuyển khoản, Bot sẽ tự động duyệt trong 5–10 giây và gửi Key ngay tại cuộc trò chuyện này!*"
        )

        invoice_text = (
            f"🧾 **HÓA ĐƠN MUA KEY TỰ ĐỘNG `#{order_code}`**\n"
            f"━━━━━━━━━━━━━━━━━━━━━━\n"
            f"👤 **Người mua:** <@{author_id}>\n"
            f"📦 **Gói Key:** `{spec['label']}`\n"
            f"🧩 **Chức năng:** `{features_label}`\n"
            f"🏦 **Ngân hàng:** `{normalize_bank_code(bank_code)}`\n"
            f"💳 **Số tài khoản:** `{account_no}`\n"
            f"🏷️ **Chủ tài khoản:** `{account_name.upper()}`\n"
            f"💰 **Số tiền cần chuyển:** {price_line}\n"
            f"📝 **Nội dung chuyển khoản (BẮT BUỘC CHÍNH XÁC):**\n"
            f"```\n{order_code}\n```\n"
            f"⏰ **Hạn thanh toán:** `{format_ts(exp_at)}` *(15 phút)*\n"
            f"{delivery_note}"
        )
        if not qr_bytes:
            invoice_text += f"\n🔗 **Link mã QR:** {qr_url}"

        await self.send_message(
            channel_id=channel_id,
            content=invoice_text,
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
            file_bytes=qr_bytes,
            filename=f"qr_{order_code}.png",
        )
        log_info(
            f"Tạo đơn #{order_code} | User {username} ({author_id}) | {spec['label']} | {format_vnd(final_price)}"
        )

    async def _cmd_check(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
    ) -> None:
        await self.check_pending_orders_once(force_poll=True)
        orders = self.db.data.get("orders", {})

        if args:
            code = args[0].strip().upper().lstrip("#")
            order = orders.get(code)
            if not order or (str(order["user_id"]) != author_id and not self.db.is_admin(author_id)):
                await self.send_message(
                    channel_id,
                    f"❌ Không tìm thấy đơn `#{code}` của bạn.",
                    reply_to_message_id=message_id,
                    reply_guild_id=guild_id,
                )
                return
            target_orders = [order]
        else:
            user_orders = [o for o in orders.values() if str(o.get("user_id")) == author_id]
            user_orders.sort(key=lambda x: float(x.get("created_at", 0)), reverse=True)
            target_orders = user_orders[:3]

        if not target_orders:
            await self.send_message(
                channel_id,
                "📭 Bạn chưa có đơn hàng nào gần đây.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        status_map = {
            "pending": "⏳ Đang chờ chuyển khoản",
            "paid": "✅ Đã thanh toán & Xuất Key",
            "expired": "⌛ Đã hết hạn chờ",
            "cancelled": "🚫 Đã hủy",
            "key_failed": "⚠️ Đã nhận tiền (Chờ xuất bù Key)",
        }
        lines = ["🔎 **TRẠNG THÁI ĐƠN HÀNG GẦN NHẤT:**"]
        for o in target_orders:
            st_txt = status_map.get(str(o.get("status")), str(o.get("status")))
            lines.append(
                f"• **`#{o['order_code']}`** — `{o['duration_label']}` — `{format_vnd(o['final_amount'])}` ➡️ {st_txt}"
            )
        await self.send_message(
            channel_id,
            "\n".join(lines),
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
        )

    async def _cmd_cancel(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
    ) -> None:
        if not args:
            await self.send_message(
                channel_id,
                "⚠️ Nhập mã đơn cần hủy, ví dụ: `huy QT123456`",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        code = args[0].strip().upper().lstrip("#")
        order = self.db.data.get("orders", {}).get(code)
        if not order or (str(order["user_id"]) != author_id and not self.db.is_admin(author_id)):
            await self.send_message(
                channel_id,
                f"❌ Không tìm thấy đơn `#{code}` của bạn.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        if order.get("status") != "pending":
            await self.send_message(
                channel_id,
                f"⚠️ Đơn `#{code}` không ở trạng thái chờ (hiện tại: `{order.get('status')}`).",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        order["status"] = "cancelled"
        await self.db.save()
        await self.send_message(
            channel_id,
            f"🗑️ Đã hủy đơn `#{code}` thành công.",
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
        )

    async def _cmd_mykeys(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
        is_server: bool,
    ) -> None:
        orders = self.db.data.get("orders", {})
        if args:
            code = args[0].strip().upper().lstrip("#")
            o = orders.get(code)
            paid_list = (
                [o]
                if o and str(o.get("user_id")) == author_id and o.get("license_key")
                else []
            )
        else:
            paid_list = [
                o
                for o in orders.values()
                if str(o.get("user_id")) == author_id and o.get("license_key")
            ]
            paid_list.sort(key=lambda x: float(x.get("paid_at") or x.get("created_at") or 0), reverse=True)
            paid_list = paid_list[:10]

        if not paid_list:
            await self.send_message(
                channel_id,
                "📭 Bạn chưa có Key nào đã thanh toán.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        lines = ["🔑 **DANH SÁCH LICENSE KEY ĐÃ MUA CỦA BẠN:**", "━━━━━━━━━━━━━━━━━━━━━━"]
        for o in paid_list:
            lines.append(
                f"• Đơn `#{o['order_code']}` ({o['duration_label']}): `{o['license_key']}`"
            )
            o["dm_delivered"] = True
        await self.db.save()

        lines.append("\n📲 *Đính kèm mã QR của Key mới nhất bên dưới để quét/chọn ảnh vào App ngay!*")
        secret_msg = "\n".join(lines)
        latest_key_qr = LicenseKeyQRGenerator.make_png(str(paid_list[0]["license_key"]))
        if is_server:
            # Luôn gửi riêng qua DM để bảo vệ Key của khách!
            ok_dm = await self.send_dm(
                author_id,
                secret_msg,
                file_bytes=latest_key_qr,
                filename=f"qr_key_{paid_list[0]['order_code']}.png",
            )
            if ok_dm:
                await self.send_message(
                    channel_id,
                    f"📬 <@{author_id}> Bot đã gửi danh sách Key + Mã QR Key vào **tin nhắn riêng (DM)** của bạn!",
                    reply_to_message_id=message_id,
                    reply_guild_id=guild_id,
                )
            else:
                await self.send_message(
                    channel_id,
                    f"⚠️ <@{author_id}> Không thể nhắn riêng cho bạn! Hãy mở chặn DM hoặc bấm vào hồ sơ Bot nhắn trực tiếp chữ `laykey` nhé.",
                    reply_to_message_id=message_id,
                    reply_guild_id=guild_id,
                )
        else:
            await self.send_message(
                channel_id,
                secret_msg,
                file_bytes=latest_key_qr,
                filename=f"qr_key_{paid_list[0]['order_code']}.png",
            )

    # --------------------------------------------------------------------------
    # CÁC LỆNH QUẢN TRỊ VIÊN (ADMIN ID: 1242677443366748224)
    # --------------------------------------------------------------------------

    async def _require_admin(
        self, channel_id: str, message_id: str, guild_id: Optional[str], author_id: str
    ) -> bool:
        if self.db.is_admin(author_id):
            return True
        await self.send_message(
            channel_id,
            "⛔ Lệnh này chỉ dành cho Admin hệ thống!",
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
        )
        return False

    async def _cmd_admin_setgia(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
    ) -> None:
        if not await self._require_admin(channel_id, message_id, guild_id, author_id):
            return
        if len(args) < 2:
            await self.send_message(
                channel_id,
                "⚠️ Cú pháp: `setgia <gio|thang|nam> <số_tiền>`\nVí dụ: `setgia gio 5k`, `setgia thang 100k`, `setgia nam 500k`",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        unit_in = args[0].lower()
        money = parse_money_input(args[1])
        if money is None or money < 1000:
            await self.send_message(
                channel_id,
                "❌ Số tiền không hợp lệ (tối thiểu 1,000đ).",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        unit_map = {
            "gio": ("hour", "1 Giờ"),
            "giờ": ("hour", "1 Giờ"),
            "h": ("hour", "1 Giờ"),
            "hour": ("hour", "1 Giờ"),
            "thang": ("month", "1 Tháng"),
            "tháng": ("month", "1 Tháng"),
            "m": ("month", "1 Tháng"),
            "month": ("month", "1 Tháng"),
            "nam": ("year", "1 Năm"),
            "năm": ("year", "1 Năm"),
            "y": ("year", "1 Năm"),
            "year": ("year", "1 Năm"),
        }
        if unit_in not in unit_map:
            await self.send_message(
                channel_id,
                "❌ Đơn vị phải là `gio`, `thang`, hoặc `nam`.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        key_name, label = unit_map[unit_in]
        self.db.data["prices"][key_name] = money
        await self.db.save()
        seller_price = max(1000, int(round(money * (100 - SELLER_DISCOUNT_PERCENT) / 100.0)))
        await self.send_message(
            channel_id,
            (
                f"✅ Đã cập nhật giá **{label}**:\n"
                f"• Giá khách lẻ: **`{format_vnd(money)}`**\n"
                f"• Giá Seller (-30%): **`{format_vnd(seller_price)}`**"
            ),
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
        )

    async def _cmd_admin_setgiale(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
    ) -> None:
        if not await self._require_admin(channel_id, message_id, guild_id, author_id):
            return
        if len(args) < 2:
            codes = ", ".join(f"`{k}`" for k in FEATURE_CATALOG_BOT.keys())
            await self.send_message(
                channel_id,
                f"⚠️ Cú pháp: `setgiale <chức_năng> <phần_trăm 5..100>`\nVí dụ: `setgiale spam 35`, `setgiale mic 30`\nChức năng: {codes}",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        fid = FEATURE_ALIAS_TO_ID.get(args[0].strip().lower())
        if not fid:
            await self.send_message(
                channel_id,
                f"❌ Không tìm thấy chức năng `{args[0]}`.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return
        raw_pct = args[1].strip().rstrip("%")
        if not raw_pct.isdigit() or not (5 <= int(raw_pct) <= 100):
            await self.send_message(
                channel_id,
                "❌ Phần trăm giá phải là số nguyên từ `5` đến `100` (VD: `35`).",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        pct = int(raw_pct)
        self.db.data.setdefault("feature_price_pct", {})[fid] = pct
        await self.db.save()
        lbl = FEATURE_CATALOG_BOT[fid]["label"]
        await self.send_message(
            channel_id,
            f"✅ Đã đặt tỷ lệ giá thuê lẻ cho **{lbl}** (`{fid}`): **`{pct}%`** giá gói Full *(Seller vẫn được giảm thêm -30%)*!",
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
        )

    async def _cmd_admin_setgoi(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
    ) -> None:
        if not await self._require_admin(channel_id, message_id, guild_id, author_id):
            return
        if len(args) < 2:
            await self.send_message(
                channel_id,
                "⚠️ Cú pháp: `setgoi <thời_hạn> <số_tiền>` (VD: `setgoi 3h 12k`, `setgoi 6thang 450k`)",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        spec = parse_duration_spec(args[0])
        money = parse_money_input(args[1])
        if not spec or money is None or money < 1000:
            await self.send_message(
                channel_id,
                "❌ Thời hạn hoặc số tiền không hợp lệ.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        self.db.data.setdefault("custom_packages", {})[spec["canonical"]] = money
        await self.db.save()
        seller_price = max(1000, int(round(money * 0.70)))
        await self.send_message(
            channel_id,
            f"✅ Đã đặt giá riêng cho gói **`{spec['canonical']}`** ({spec['label']}): **`{format_vnd(money)}`** *(Seller -30%: `{format_vnd(seller_price)}`)*",
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
        )

    async def _cmd_admin_xoagoi(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
    ) -> None:
        if not await self._require_admin(channel_id, message_id, guild_id, author_id):
            return
        if not args:
            await self.send_message(
                channel_id,
                "⚠️ Cú pháp: `xoagoi <thời_hạn>` (VD: `xoagoi 3h`)",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return
        spec = parse_duration_spec(args[0])
        key_c = spec["canonical"] if spec else args[0].lower()
        removed = self.db.data.get("custom_packages", {}).pop(key_c, None)
        await self.db.save()
        msg = f"🗑️ Đã xóa gói giá riêng `{key_c}`." if removed else f"⚠️ Không có gói `{key_c}`."
        await self.send_message(channel_id, msg, reply_to_message_id=message_id, reply_guild_id=guild_id)

    async def _cmd_admin_setseller(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
        add: bool,
    ) -> None:
        if not await self._require_admin(channel_id, message_id, guild_id, author_id):
            return
        if not args:
            cmd_name = "setseller" if add else "unseller"
            await self.send_message(
                channel_id,
                f"⚠️ Cú pháp: `{cmd_name} <@user hoặc ID>`",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        target_id = extract_discord_user_id(" ".join(args))
        if not target_id:
            await self.send_message(
                channel_id,
                "❌ Không nhận diện được User ID Discord hợp lệ.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        sellers = self.db.data.setdefault("sellers", {})
        if add:
            sellers[target_id] = {
                "added_by": author_id,
                "added_at": time.time(),
                "discount_percent": SELLER_DISCOUNT_PERCENT,
            }
            await self.db.save()
            await self.send_message(
                channel_id,
                f"🌟 Đã cấp quyền **SELLER** cho <@{target_id}> (`{target_id}`) — **Tự động giảm {SELLER_DISCOUNT_PERCENT}%** mọi đơn mua Key!",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
        else:
            existed = sellers.pop(target_id, None)
            await self.db.save()
            msg = (
                f"🗑️ Đã gỡ quyền Seller của <@{target_id}> (`{target_id}`)."
                if existed
                else f"⚠️ <@{target_id}> hiện không có trong danh sách Seller."
            )
            await self.send_message(channel_id, msg, reply_to_message_id=message_id, reply_guild_id=guild_id)

    async def _cmd_admin_listseller(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
    ) -> None:
        if not await self._require_admin(channel_id, message_id, guild_id, author_id):
            return
        sellers = self.db.data.get("sellers", {})
        if not sellers:
            await self.send_message(
                channel_id,
                "📭 Danh sách Seller hiện đang trống.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        lines = [f"🌟 **DANH SÁCH SELLER (-{SELLER_DISCOUNT_PERCENT}% GIÁ KEY) [{len(sellers)}]:**"]
        for idx, (uid, info) in enumerate(sellers.items(), start=1):
            added_str = format_ts(float(info.get("added_at", 0)))
            lines.append(f"{idx}. <@{uid}> (`{uid}`) — Cấp lúc: `{added_str}`")
        await self.send_message(
            channel_id,
            "\n".join(lines),
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
        )

    async def _cmd_admin_setbank(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
    ) -> None:
        if not await self._require_admin(channel_id, message_id, guild_id, author_id):
            return
        if len(args) < 3:
            await self.send_message(
                channel_id,
                "⚠️ Cú pháp: `setbank <MÃ_NGÂN_HÀNG> <SỐ_TK> <TÊN_CHỦ_TK>`\nVí dụ: `setbank MB 0123456789 NGUYEN QUOC THANG`",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        b_code = normalize_bank_code(args[0])
        acc_no = args[1].strip()
        acc_name = " ".join(args[2:]).strip().upper()
        self.db.data["bank"] = {
            "bank_code": b_code,
            "account_no": acc_no,
            "account_name": acc_name,
        }
        await self.db.save()
        await self.send_message(
            channel_id,
            f"✅ Đã cập nhật ngân hàng nhận tiền VietQR:\n• Ngân hàng: **`{b_code}`**\n• Số TK: **`{acc_no}`**\n• Chủ TK: **`{acc_name}`**",
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
        )

    async def _cmd_admin_setmaxdev(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
    ) -> None:
        if not await self._require_admin(channel_id, message_id, guild_id, author_id):
            return
        if not args or not args[0].isdigit():
            await self.send_message(
                channel_id,
                "⚠️ Cú pháp: `setmaxdev <số_thiết_bị>` (VD: `setmaxdev 1`)",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return
        devs = max(1, min(50, int(args[0])))
        self.db.data["max_devices"] = devs
        await self.db.save()
        await self.send_message(
            channel_id,
            f"✅ Đã đặt giới hạn thiết bị mặc định cho mỗi Key bán ra: **`{devs} thiết bị`**.",
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
        )

    async def _cmd_admin_taokey(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
        is_server: bool,
    ) -> None:
        if not await self._require_admin(channel_id, message_id, guild_id, author_id):
            return
        if not args or not self.http:
            await self.send_message(
                channel_id,
                "⚠️ Cú pháp: `taokey <thời_hạn> [@user hoặc ID]` (VD: `taokey 1thang` hoặc `taokey 3h @khach`)",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        spec = parse_duration_spec(args[0])
        rest_args = args[1:]
        if not spec and len(args) >= 2:
            spec = parse_duration_spec(args[0] + args[1])
            rest_args = args[2:]
        if not spec:
            await self.send_message(
                channel_id,
                "❌ Thời hạn không hợp lệ (VD: `taokey 3h`, `taokey 1thang spam @khach`).",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        recipient_id = author_id
        feat_tokens_admin: List[str] = []
        for tok in rest_args:
            uid = extract_discord_user_id(tok)
            if uid and recipient_id == author_id:
                recipient_id = uid
            else:
                feat_tokens_admin.append(tok)

        allowed_features, unknown_f = parse_features_tokens(feat_tokens_admin)
        if allowed_features is None:
            await self.send_message(
                channel_id,
                f"❌ Chức năng không hợp lệ: `{', '.join(unknown_f)}`.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return
        feat_lbl = format_features_label_bot(allowed_features)

        ok, key_or_err = await self.issuer.create_license_key(
            self.http,
            days=spec["days"],
            hours=spec["hours"],
            note=f"AdminCreate ({feat_lbl}) by {author_id} -> {recipient_id}",
            max_devices=int(self.db.data.get("max_devices", 1)),
            prefix=str(self.db.data.get("key_prefix", "QT")),
            allowed_features=allowed_features,
        )
        if not ok:
            await self.send_message(
                channel_id,
                f"❌ Lỗi tạo Key từ Cloudflare: `{key_or_err}`",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        dm_msg = (
            f"🎁 **BẠN NHẬN ĐƯỢC LICENSE KEY APP ({spec['label']})**\n"
            f"🧩 **Chức năng mở khóa:** `{feat_lbl}`\n"
            f"```\n{key_or_err}\n```\n"
            f"📲 *Mở App chọn **Quét Cam QR** hoặc **Chọn Ảnh QR** từ hình QR đính kèm bên dưới để kích hoạt nhanh!*\n"
            f"*(Thời gian bắt đầu tính khi kích hoạt lần đầu trong App)*"
        )
        key_qr_png = LicenseKeyQRGenerator.make_png(key_or_err)
        if is_server or recipient_id != author_id:
            sent = await self.send_dm(recipient_id, dm_msg, file_bytes=key_qr_png, filename="qr_license_key.png")
            if sent:
                await self.send_message(
                    channel_id,
                    f"✅ Đã tạo Key `{spec['label']}` + Mã QR Key và gửi riêng vào DM của <@{recipient_id}>!",
                    reply_to_message_id=message_id,
                    reply_guild_id=guild_id,
                )
            else:
                # Nếu người nhận khóa DM thì gửi về DM của Admin để Admin đưa tay
                await self.send_dm(
                    author_id,
                    f"⚠️ <@{recipient_id}> khóa DM. Key + QR vừa tạo (`{spec['label']}`):\n```\n{key_or_err}\n```",
                    file_bytes=key_qr_png,
                    filename="qr_license_key.png",
                )
                await self.send_message(
                    channel_id,
                    f"⚠️ <@{recipient_id}> đang khóa DM nên Bot đã gửi Key + Mã QR về hộp thư riêng của Admin!",
                    reply_to_message_id=message_id,
                    reply_guild_id=guild_id,
                )
        else:
            await self.send_message(channel_id, dm_msg, file_bytes=key_qr_png, filename="qr_license_key.png")

    async def _cmd_admin_duyetdon(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
        args: List[str],
    ) -> None:
        if not await self._require_admin(channel_id, message_id, guild_id, author_id):
            return
        if not args:
            await self.send_message(
                channel_id,
                "⚠️ Cú pháp: `duyetdon <mã_đơn>` (VD: `duyetdon QT123456`)",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        code = args[0].strip().upper().lstrip("#")
        order = self.db.data.get("orders", {}).get(code)
        if not order:
            await self.send_message(
                channel_id,
                f"❌ Không tồn tại đơn `#{code}`.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        if order.get("license_key"):
            await self.send_message(
                channel_id,
                f"ℹ️ Đơn `#{code}` đã được xuất Key trước đó rồi.",
                reply_to_message_id=message_id,
                reply_guild_id=guild_id,
            )
            return

        order["status"] = "paid"
        order["paid_at"] = time.time()
        order["paid_amount"] = order["final_amount"]
        order["tx_id"] = f"MANUAL_ADMIN_{author_id}_{int(time.time())}"
        await self.db.save()
        await self._fulfill_paid_order(order)
        await self.send_message(
            channel_id,
            f"✅ Admin đã duyệt tay đơn `#{code}` và gửi Key vào DM của <@{order['user_id']}>!",
            reply_to_message_id=message_id,
            reply_guild_id=guild_id,
        )

    async def _cmd_admin_stats(
        self,
        channel_id: str,
        message_id: str,
        guild_id: Optional[str],
        author_id: str,
    ) -> None:
        if not await self._require_admin(channel_id, message_id, guild_id, author_id):
            return
        orders = list(self.db.data.get("orders", {}).values())
        paid_orders = [o for o in orders if o.get("status") == "paid" and o.get("license_key")]
        pending_orders = [o for o in orders if o.get("status") == "pending"]
        revenue = sum(int(o.get("paid_amount") or o.get("final_amount") or 0) for o in paid_orders)
        sellers_cnt = len(self.db.data.get("sellers", {}))
        prices = self.db.data["prices"]
        bank = self.db.data["bank"]

        msg = (
            f"📊 **THỐNG KÊ HỆ THỐNG AUTO SELL KEY**\n"
            f"━━━━━━━━━━━━━━━━━━━━━━\n"
            f"💰 **Tổng doanh thu:** `{format_vnd(revenue)}`\n"
            f"✅ **Đơn thành công:** `{len(paid_orders)}` đơn | ⏳ **Đang chờ:** `{len(pending_orders)}` đơn\n"
            f"🌟 **Tổng số Seller (-30%):** `{sellers_cnt}` người\n"
            f"💵 **Giá hiện tại:** Giờ `{format_vnd(prices['hour'])}` | Tháng `{format_vnd(prices['month'])}` | Năm `{format_vnd(prices['year'])}`\n"
            f"🏦 **Bank VietQR:** `{bank.get('bank_code') or 'Chưa cài'}` - `{bank.get('account_no') or 'Chưa cài'}`"
        )
        await self.send_message(channel_id, msg, reply_to_message_id=message_id, reply_guild_id=guild_id)

    # --------------------------------------------------------------------------
    # KẾT NỐI DISCORD GATEWAY WEBSOCKET V9 (TỰ ĐỘNG RESUME / RECONNECT 24/7)
    # --------------------------------------------------------------------------

    async def run_forever(self) -> None:
        async with aiohttp.ClientSession() as http:
            self.http = http
            ok, info = await self.verify_discord_token(http)
            if not ok:
                log_err(info)
                return
            log_ok(f"Đăng nhập Discord User thành công: {info}")

            # Kiểm tra thử kết nối Autobank & Cloudflare lúc khởi động
            ab_ok, ab_txs, ab_msg = await self.autobank.fetch_recent_transactions(http, count_limit=5)
            if ab_ok:
                log_ok(f"Kết nối Autobank.dev sẵn sàng! (Đọc được {len(ab_txs)} giao dịch gần nhất)")
            else:
                log_warn(f"Autobank.dev phản hồi: {ab_msg} (Kiểm tra lại Token Autobank nếu cần)")

            poll_task = asyncio.create_task(self.autobank_poll_loop())

            try:
                while self._running:
                    ws_url = self.resume_gateway_url or DISCORD_GATEWAY_URL
                    if "?v=" not in ws_url:
                        ws_url = ws_url.rstrip("/") + "/?v=9&encoding=json"
                    try:
                        await self._connect_gateway_once(http, ws_url)
                    except asyncio.CancelledError:
                        raise
                    except Exception as exc:
                        log_warn(f"Mất kết nối Gateway Discord ({exc}), tự kết nối lại sau 5s...")
                        await asyncio.sleep(5)
            finally:
                self._running = False
                poll_task.cancel()

    async def _connect_gateway_once(self, http: aiohttp.ClientSession, ws_url: str) -> None:
        heartbeat_task: Optional[asyncio.Task] = None

        async with http.ws_connect(
            ws_url,
            headers={"User-Agent": USER_AGENT, "Origin": "https://discord.com"},
            heartbeat=None,
            max_msg_size=16 * 1024 * 1024,
        ) as ws:
            async def heartbeat_loop(interval_ms: float) -> None:
                # Nhịp đầu có jitter ngẫu nhiên chuẩn tài liệu Discord Gateway
                await asyncio.sleep((interval_ms / 1000.0) * random.uniform(0.2, 0.8))
                while not ws.closed:
                    await ws.send_json({"op": 1, "d": self.last_seq})
                    await asyncio.sleep(interval_ms / 1000.0)

            try:
                async for ws_msg in ws:
                    if ws_msg.type == aiohttp.WSMsgType.TEXT:
                        packet = json.loads(ws_msg.data)
                        op = packet.get("op")
                        t = packet.get("t")
                        s = packet.get("s")
                        d = packet.get("d")

                        if s is not None:
                            self.last_seq = int(s)

                        if op == 10:  # HELLO
                            interval = float(d.get("heartbeat_interval", 41250))
                            if heartbeat_task:
                                heartbeat_task.cancel()
                            heartbeat_task = asyncio.create_task(heartbeat_loop(interval))

                            if self.session_id and self.last_seq is not None:
                                await ws.send_json(
                                    {
                                        "op": 6,
                                        "d": {
                                            "token": self.discord_token,
                                            "session_id": self.session_id,
                                            "seq": self.last_seq,
                                        },
                                    }
                                )
                            else:
                                await ws.send_json(
                                    {
                                        "op": 2,
                                        "d": {
                                            "token": self.discord_token,
                                            "capabilities": 16381,
                                            "properties": {
                                                "os": "Windows",
                                                "browser": "Chrome",
                                                "device": "",
                                                "system_locale": "vi-VN",
                                                "browser_user_agent": USER_AGENT,
                                                "browser_version": "131.0.0.0",
                                                "os_version": "10",
                                                "release_channel": "stable",
                                                "client_build_number": 346892,
                                            },
                                            "presence": {
                                                "status": "online",
                                                "since": 0,
                                                "activities": [],
                                                "afk": False,
                                            },
                                            "compress": False,
                                        },
                                    }
                                )

                        elif op == 1:  # Server yêu cầu Heartbeat ngay
                            await ws.send_json({"op": 1, "d": self.last_seq})

                        elif op == 7:  # RECONNECT
                            log_info("Discord yêu cầu Reconnect phiên Gateway...")
                            break

                        elif op == 9:  # INVALID SESSION
                            resumable = bool(d)
                            if not resumable:
                                self.session_id = None
                                self.resume_gateway_url = None
                                self.last_seq = None
                            await asyncio.sleep(random.uniform(1.5, 4.0))
                            break

                        elif op == 0:  # DISPATCH EVENT
                            if t == "READY" and isinstance(d, dict):
                                self.session_id = d.get("session_id")
                                self.resume_gateway_url = d.get("resume_gateway_url")
                                user_obj = d.get("user") or {}
                                if user_obj.get("id"):
                                    self.bot_user_id = str(user_obj["id"])
                                log_ok(
                                    f"Bot đang trực tuyến 24/7! "
                                    f"(Server: tag @{user_obj.get('username', 'bot')} <lệnh> | IB riêng: nhắn thẳng không cần tag)"
                                )
                            elif t == "MESSAGE_CREATE" and isinstance(d, dict):
                                asyncio.create_task(self._safe_dispatch_message(d))

                    elif ws_msg.type in (aiohttp.WSMsgType.CLOSED, aiohttp.WSMsgType.ERROR):
                        break
            finally:
                if heartbeat_task:
                    heartbeat_task.cancel()

    async def _safe_dispatch_message(self, msg: Dict[str, Any]) -> None:
        try:
            await self.handle_message_create(msg)
        except Exception as exc:
            log_err(f"Lỗi xử lý tin nhắn: {exc}")


# ==============================================================================
# GIAO DIỆN NHẬP CẤU HÌNH TRỰC TIẾP TRONG CMD LÚC KHỞI ĐỘNG
# ==============================================================================

def load_saved_config() -> Dict[str, str]:
    if CONFIG_PATH.exists():
        try:
            data = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                return {str(k): str(v) for k, v in data.items()}
        except Exception:
            pass
    return {}


def save_config(cfg: Dict[str, str]) -> None:
    CONFIG_PATH.write_text(
        json.dumps(cfg, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )


def prompt_cmd_value(label: str, saved_val: str = "", secret: bool = False, default_val: str = "") -> str:
    shown_existing = mask_secret(saved_val) if (secret and saved_val) else saved_val
    while True:
        if saved_val:
            raw = input(f"{C.YELLOW}➤ {label} [{shown_existing}] (Enter để giữ nguyên): {C.RESET}").strip()
            if not raw:
                return saved_val
            return raw
        elif default_val:
            raw = input(f"{C.YELLOW}➤ {label} [{default_val}]: {C.RESET}").strip()
            return raw if raw else default_val
        else:
            raw = input(f"{C.YELLOW}➤ {label}: {C.RESET}").strip()
            if raw:
                return raw
            print(f"{C.RED}  [!] Trường này bắt buộc nhập, vui lòng không để trống!{C.RESET}")


def interactive_cmd_setup(db: SellDatabase) -> Dict[str, str]:
    print(f"{C.MAGENTA}{C.BOLD}============================================================{C.RESET}")
    print(f"{C.MAGENTA}{C.BOLD}   AUTO SELL KEY APP BOT — DISCORD USER + AUTOBANK.DEV      {C.RESET}")
    print(f"{C.MAGENTA}{C.BOLD}   Super Admin cố định: {SUPER_ADMIN_ID}                    {C.RESET}")
    print(f"{C.MAGENTA}{C.BOLD}============================================================{C.RESET}")

    cfg = load_saved_config()

    discord_tok = prompt_cmd_value(
        "Nhập Token User Discord chạy Bot",
        saved_val=cfg.get("discord_token", ""),
        secret=True,
    )
    autobank_tok = prompt_cmd_value(
        "Nhập Token Auto Nạp (https://autobank.dev/)",
        saved_val=cfg.get("autobank_token", ""),
        secret=True,
    )

    bank_info = db.data.get("bank", {})
    bank_code = prompt_cmd_value(
        "Mã Ngân Hàng nhận tiền tạo QR (VD: MB, VCB, ACB, BIDV, TPB...)",
        saved_val=bank_info.get("bank_code", ""),
    )
    account_no = prompt_cmd_value(
        "Số Tài Khoản ngân hàng nhận tiền",
        saved_val=bank_info.get("account_no", ""),
    )
    account_name = prompt_cmd_value(
        "Tên Chủ Tài Khoản (không dấu, VD: NGUYEN QUOC THANG)",
        saved_val=bank_info.get("account_name", ""),
    )

    worker_url = prompt_cmd_value(
        "URL Server Cloudflare tạo Key App",
        saved_val=cfg.get("worker_url", ""),
        default_val=DEFAULT_WORKER_URL,
    )
    admin_secret = prompt_cmd_value(
        "Mật khẩu Admin Cloudflare (ADMIN_SECRET để tự xuất Key)",
        saved_val=cfg.get("admin_secret", ""),
        secret=True,
    )
    saved_pin = cfg.get("admin_pin", "")
    pin_in = input(
        f"{C.YELLOW}➤ Mã PIN Lớp 2 Cloudflare (nếu có, Enter để bỏ qua){f' [{mask_secret(saved_pin)}]' if saved_pin else ''}: {C.RESET}"
    ).strip()
    admin_pin = pin_in if pin_in else saved_pin

    db.data["bank"] = {
        "bank_code": normalize_bank_code(bank_code),
        "account_no": account_no.strip(),
        "account_name": account_name.strip().upper(),
    }
    db._save_sync()

    new_cfg = {
        "discord_token": discord_tok,
        "autobank_token": autobank_tok,
        "worker_url": worker_url,
        "admin_secret": admin_secret,
        "admin_pin": admin_pin,
    }
    save_config(new_cfg)
    print(f"{C.GREEN}------------------------------------------------------------{C.RESET}")
    return new_cfg


def main() -> None:
    db = SellDatabase(DATA_PATH)
    cfg = interactive_cmd_setup(db)

    autobank = AutobankService(cfg["autobank_token"])
    issuer = CloudflareKeyIssuer(
        worker_url=cfg["worker_url"],
        admin_secret=cfg["admin_secret"],
        admin_pin=cfg.get("admin_pin", ""),
    )
    bot = AutoSellUserBot(
        discord_token=cfg["discord_token"],
        db=db,
        autobank=autobank,
        issuer=issuer,
    )

    try:
        asyncio.run(bot.run_forever())
    except KeyboardInterrupt:
        log_info("Đã dừng Bot Auto Sell theo yêu cầu người dùng.")


if __name__ == "__main__":
    main()
