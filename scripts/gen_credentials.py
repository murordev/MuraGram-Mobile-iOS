#!/usr/bin/env python3
"""Generates build/generated/mg_credentials.h from local/credentials.env or env vars.

Maximum practical static hardening against extraction & compiler constant-folding:
1. Per-build cryptographic Fisher-Yates permutation of hash bytes.
2. Two-share XOR + per-index 64-bit SplitMix64 keystream + bit rotation + additive mask.
3. Split volatile seed halves so no constant matches the decoder seed.
4. Decoy noise table interleaved to defeat naive pattern scanners.
5. `noinline` decoder + volatile writes so clang -O3 cannot fold plaintext into __cstring.
6. Split-masked api_id across three per-build random words.
"""
import os
import plistlib
import secrets
import sys


def parse_env_file(path):
    vals = {}
    if not os.path.exists(path):
        return vals
    with open(path, "r", encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            vals[k.strip()] = v.strip().strip('"').strip("'")
    return vals


def read_bundle_version(root_dir):
    plist_path = os.path.join(root_dir, "resources", "Info.plist")
    try:
        with open(plist_path, "rb") as f:
            pl = plistlib.load(f)
            ver = str(pl.get("CFBundleShortVersionString", "1.0.0")).strip()
            if ver:
                return ver
    except Exception:
        pass
    return "1.0.0"


def rotl8(x, r):
    r &= 7
    return ((x << r) | (x >> (8 - r))) & 0xFF


def keystream_byte(seed_a, seed_b, pos):
    x = (seed_a ^ ((pos + 1) * 0x9E3779B97F4A7C15)) & 0xFFFFFFFFFFFFFFFF
    x = (x * 0xBF58476D1CE4E5B9) & 0xFFFFFFFFFFFFFFFF
    x ^= (x >> 27)
    x = (x + seed_b) & 0xFFFFFFFFFFFFFFFF
    x = (x * 0x94D049BB133111EB) & 0xFFFFFFFFFFFFFFFF
    x ^= (x >> 31)
    k1 = (x >> 8) & 0xFF
    k2 = (x >> 24) & 0xFF
    rot = ((x >> 40) % 7) + 1
    return k1, k2, rot


def emit_sealed_byte_func(lines, fn_name, raw_bytes, add_nul=True):
    n = len(raw_bytes)
    lines.append(f"static __attribute__((noinline)) void {fn_name}(uint8_t *out_buf, size_t buf_cap, size_t *out_len) {{")
    if n == 0:
        lines += [
            "    if (out_len) *out_len = 0;",
            "    if (out_buf && buf_cap > 0) out_buf[0] = 0;",
            "}",
            "",
        ]
        return

    seed_a = secrets.randbits(64)
    seed_a_pad = secrets.randbits(64)
    seed_a_x = seed_a ^ seed_a_pad

    seed_b = secrets.randbits(64)
    seed_b_pad = secrets.randbits(64)
    seed_b_x = seed_b ^ seed_b_pad

    perm = list(range(n))
    for i in range(n - 1, 0, -1):
        j = secrets.randbelow(i + 1)
        perm[i], perm[j] = perm[j], perm[i]

    share_a = [0] * n
    share_b = [0] * n
    decoy = [secrets.randbelow(256) for _ in range(n)]
    for slot, orig_idx in enumerate(perm):
        k1, k2, rot = keystream_byte(seed_a, seed_b, orig_idx)
        v = rotl8((raw_bytes[orig_idx] ^ k1) & 0xFF, rot)
        enc = (v + k2) & 0xFF
        r_share = secrets.randbelow(256)
        share_a[slot] = r_share
        share_b[slot] = (enc ^ r_share) & 0xFF

    perm_list = ", ".join(f"{p}u" for p in perm)
    sa_list = ", ".join(f"0x{b:02x}u" for b in share_a)
    sb_list = ", ".join(f"0x{b:02x}u" for b in share_b)
    dc_list = ", ".join(f"0x{b:02x}u" for b in decoy)
    idx_type = "uint8_t" if n <= 255 else "uint16_t"

    lines += [
        f"    static const uint8_t kShareA[{n}] = {{ {sa_list} }};",
        f"    static const uint8_t kNoise[{n}]  = {{ {dc_list} }};",
        f"    static const uint8_t kShareB[{n}] = {{ {sb_list} }};",
        f"    static const {idx_type} kPerm[{n}] = {{ {perm_list} }};",
        f"    volatile uint64_t sap = 0x{seed_a_pad:016x}ull;",
        f"    volatile uint64_t sax = 0x{seed_a_x:016x}ull;",
        f"    volatile uint64_t sbp = 0x{seed_b_pad:016x}ull;",
        f"    volatile uint64_t sbx = 0x{seed_b_x:016x}ull;",
        "    volatile uint64_t sa = sap ^ sax;",
        "    volatile uint64_t sb = sbp ^ sbx;",
        "    size_t slot;",
        "    (void)kNoise;",
        "    if (out_buf && buf_cap > 0) {",
    ]
    if add_nul:
        lines.append(f"        size_t lim = ({n}u < buf_cap - 1u) ? {n}u : (buf_cap - 1u);")
    else:
        lines.append(f"        size_t lim = ({n}u < buf_cap) ? {n}u : buf_cap;")
    lines += [
        "        for (slot = 0; slot < lim; ++slot) out_buf[slot] = 0;",
        f"        for (slot = 0; slot < {n}u; ++slot) {{",
        f"            volatile {idx_type} idx = kPerm[slot];",
        "            volatile uint8_t a_b = kShareA[slot];",
        "            volatile uint8_t b_b = kShareB[slot];",
        "            uint8_t enc = (uint8_t)(a_b ^ b_b);",
        "            uint64_t x = sa ^ (((uint64_t)idx + 1ull) * 0x9E3779B97F4A7C15ull);",
        "            uint8_t k1, k2, rot, b, v;",
        "            x *= 0xBF58476D1CE4E5B9ull;",
        "            x ^= (x >> 27);",
        "            x += sb;",
        "            x *= 0x94D049BB133111EBull;",
        "            x ^= (x >> 31);",
        "            k1 = (uint8_t)((x >> 8) & 0xffu);",
        "            k2 = (uint8_t)((x >> 24) & 0xffu);",
        "            rot = (uint8_t)(((x >> 40) % 7ull) + 1ull);",
        "            v = (uint8_t)((enc - k2) & 0xffu);",
        "            b = (uint8_t)(((v >> rot) | (v << (8u - rot))) ^ k1);",
        "            if (idx < lim) out_buf[idx] = b;",
        "        }",
    ]
    if add_nul:
        lines.append("        out_buf[lim] = 0;")
    lines += [
        "        if (out_len) *out_len = lim;",
        "    } else if (out_len) {",
        "        *out_len = 0;",
        "    }",
        "}",
        "",
    ]


def main():
    out_path = sys.argv[1] if len(sys.argv) > 1 else "build/generated/mg_credentials.h"
    root_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    env_file = os.path.join(root_dir, "local", "credentials.env")
    file_vals = parse_env_file(env_file)

    api_id_str = os.environ.get("MG_API_ID") or file_vals.get("MG_API_ID") or "0"
    api_hash = os.environ.get("MG_API_HASH") or file_vals.get("MG_API_HASH") or ""
    bundle_ver = read_bundle_version(root_dir)
    ver_check_url = "https://murordev.alwaysdata.net/api2/muragram-mobile-version.txt"
    ver_check_http_url = "http://murordev.alwaysdata.net/api2/muragram-mobile-version.txt"
    update_ipa_url = "https://murordev.alwaysdata.net/update.ipa"
    update_ipa_http_url = "http://murordev.alwaysdata.net/update.ipa"
    # Per-build 32-byte HMAC key for runtime version-gate integrity token
    gate_hmac_key = secrets.token_bytes(32)
    gate_magic_salt = secrets.randbits(64)

    try:
        api_id = int(api_id_str)
    except ValueError:
        api_id = 0

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    hash_bytes = api_hash.encode("utf-8")

    lines = [
        "/* Auto-generated by scripts/gen_credentials.py - DO NOT COMMIT */",
        "#ifndef MG_CREDENTIALS_H",
        "#define MG_CREDENTIALS_H",
        "",
        "#include <stddef.h>",
        "#include <stdint.h>",
        "",
        "static inline int mg_credentials_has_embedded(void) {",
        f"    return {1 if (api_id > 0 and len(hash_bytes) > 0) else 0};",
        "}",
        "",
        f"static inline uint64_t mg_gate_build_salt(void) {{ return 0x{gate_magic_salt:016x}ull; }}",
        "",
    ]

    emit_sealed_byte_func(lines, "mg_sealed_app_version", bundle_ver.encode("utf-8"), add_nul=True)
    emit_sealed_byte_func(lines, "mg_sealed_ver_url_https", ver_check_url.encode("utf-8"), add_nul=True)
    emit_sealed_byte_func(lines, "mg_sealed_ver_url_http", ver_check_http_url.encode("utf-8"), add_nul=True)
    emit_sealed_byte_func(lines, "mg_sealed_update_url_https", update_ipa_url.encode("utf-8"), add_nul=True)
    emit_sealed_byte_func(lines, "mg_sealed_update_url_http", update_ipa_http_url.encode("utf-8"), add_nul=True)
    emit_sealed_byte_func(lines, "mg_sealed_gate_key", gate_hmac_key, add_nul=False)

    lines.append("static __attribute__((noinline)) void mg_credentials_read(int32_t *out_api_id, char *out_hash, size_t hash_cap) {")

    if api_id > 0 and len(hash_bytes) > 0:
        n = len(hash_bytes)
        seed_a = secrets.randbits(64)
        seed_a_pad = secrets.randbits(64)
        seed_a_x = seed_a ^ seed_a_pad

        seed_b = secrets.randbits(64)
        seed_b_pad = secrets.randbits(64)
        seed_b_x = seed_b ^ seed_b_pad

        # Three-part masked api_id: ((ie - m2) ^ m1) - m3
        m1 = secrets.randbits(31)
        m2 = secrets.randbits(31)
        m3 = secrets.randbits(31)
        ie = (((api_id + m3) ^ m1) + m2) & 0xFFFFFFFF

        perm = list(range(n))
        for i in range(n - 1, 0, -1):
            j = secrets.randbelow(i + 1)
            perm[i], perm[j] = perm[j], perm[i]

        share_a = [0] * n
        share_b = [0] * n
        decoy = [secrets.randbelow(256) for _ in range(n)]
        for slot, orig_idx in enumerate(perm):
            k1, k2, rot = keystream_byte(seed_a, seed_b, orig_idx)
            v = rotl8((hash_bytes[orig_idx] ^ k1) & 0xFF, rot)
            enc = (v + k2) & 0xFF
            r_share = secrets.randbelow(256)
            share_a[slot] = r_share
            share_b[slot] = (enc ^ r_share) & 0xFF

        perm_list = ", ".join(f"{p}u" for p in perm)
        sa_list = ", ".join(f"0x{b:02x}u" for b in share_a)
        sb_list = ", ".join(f"0x{b:02x}u" for b in share_b)
        dc_list = ", ".join(f"0x{b:02x}u" for b in decoy)

        lines += [
            f"    static const uint8_t kShareA[{n}] = {{ {sa_list} }};",
            f"    static const uint8_t kNoise[{n}]  = {{ {dc_list} }};",
            f"    static const uint8_t kShareB[{n}] = {{ {sb_list} }};",
            f"    static const uint8_t kPerm[{n}]   = {{ {perm_list} }};",
            f"    volatile uint64_t sap = 0x{seed_a_pad:016x}ull;",
            f"    volatile uint64_t sax = 0x{seed_a_x:016x}ull;",
            f"    volatile uint64_t sbp = 0x{seed_b_pad:016x}ull;",
            f"    volatile uint64_t sbx = 0x{seed_b_x:016x}ull;",
            f"    volatile uint32_t m1 = 0x{m1:08x}u;",
            f"    volatile uint32_t m2 = 0x{m2:08x}u;",
            f"    volatile uint32_t m3 = 0x{m3:08x}u;",
            f"    volatile uint32_t ie = 0x{ie:08x}u;",
            "    volatile uint64_t sa = sap ^ sax;",
            "    volatile uint64_t sb = sbp ^ sbx;",
            "    size_t slot;",
            "    (void)kNoise;",
            "    if (out_api_id) *out_api_id = (int32_t)(((ie - m2) ^ m1) - m3);",
            "    if (out_hash && hash_cap > 0) {",
            f"        size_t lim = ({n}u < hash_cap - 1u) ? {n}u : (hash_cap - 1u);",
            "        for (slot = 0; slot < lim; ++slot) out_hash[slot] = '\\0';",
            f"        for (slot = 0; slot < {n}u; ++slot) {{",
            "            volatile uint8_t idx = kPerm[slot];",
            "            volatile uint8_t a_b = kShareA[slot];",
            "            volatile uint8_t b_b = kShareB[slot];",
            "            uint8_t enc = (uint8_t)(a_b ^ b_b);",
            "            uint64_t x = sa ^ (((uint64_t)idx + 1ull) * 0x9E3779B97F4A7C15ull);",
            "            uint8_t k1, k2, rot, b, v;",
            "            x *= 0xBF58476D1CE4E5B9ull;",
            "            x ^= (x >> 27);",
            "            x += sb;",
            "            x *= 0x94D049BB133111EBull;",
            "            x ^= (x >> 31);",
            "            k1 = (uint8_t)((x >> 8) & 0xffu);",
            "            k2 = (uint8_t)((x >> 24) & 0xffu);",
            "            rot = (uint8_t)(((x >> 40) % 7ull) + 1ull);",
            "            v = (uint8_t)((enc - k2) & 0xffu);",
            "            b = (uint8_t)(((v >> rot) | (v << (8u - rot))) ^ k1);",
            "            if (idx < lim) out_hash[idx] = (char)b;",
            "        }",
            "        out_hash[lim] = '\\0';",
            "    }",
        ]
    else:
        lines += [
            "    if (out_api_id) *out_api_id = 0;",
            "    if (out_hash && hash_cap > 0) out_hash[0] = '\\0';",
        ]

    lines += [
        "}",
        "",
        "#endif",
        "",
    ]

    with open(out_path, "w", encoding="ascii") as f:
        f.write("\n".join(lines))

    status = "embedded (2-share permuted SplitMix64 + split-seed + anti-fold)" if (api_id > 0 and len(hash_bytes) > 0) else "empty (manual API input)"
    print(f"gen_credentials: {status}")


if __name__ == "__main__":
    main()
