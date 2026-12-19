/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "unicode_normalizer.h"

#include <algorithm>
#include <array>
#include <cstddef>

#include <cstdint>
#include <iterator>
#include <vector>

namespace lyra::utils {
namespace {

constexpr char32_t kRawByteSentinelBase = 0x110000u;

// Decodes one UTF-8 codepoint starting at raw[pos], advancing pos.
// Returns either a valid Unicode scalar value (0..0x10FFFF) or kRawByteSentinelBase + byte on malformed UTF-8.
char32_t decode_utf8_next(std::string_view raw, size_t &pos) noexcept {
    const unsigned char b0 = static_cast<unsigned char>(raw[pos]);
    if (b0 < 0x80u) {
        ++pos;
        return static_cast<char32_t>(b0);
    }
    if ((b0 & 0xE0u) == 0xC0u && pos + 1 < raw.size()) {
        const unsigned char b1 = static_cast<unsigned char>(raw[pos + 1]);
        if ((b1 & 0xC0u) == 0x80u) {
            const char32_t cp = ((static_cast<char32_t>(b0 & 0x1Fu) << 6) |
                                 static_cast<char32_t>(b1 & 0x3Fu));
            if (cp >= 0x80u) {
                pos += 2;
                return cp;
            }
        }
    } else if ((b0 & 0xF0u) == 0xE0u && pos + 2 < raw.size()) {
        const unsigned char b1 = static_cast<unsigned char>(raw[pos + 1]);
        const unsigned char b2 = static_cast<unsigned char>(raw[pos + 2]);
        if ((b1 & 0xC0u) == 0x80u && (b2 & 0xC0u) == 0x80u) {
            const char32_t cp = ((static_cast<char32_t>(b0 & 0x0Fu) << 12) |
                                 (static_cast<char32_t>(b1 & 0x3Fu) << 6) |
                                 static_cast<char32_t>(b2 & 0x3Fu));
            if (cp >= 0x800u && !(cp >= 0xD800u && cp <= 0xDFFFu)) {
                pos += 3;
                return cp;
            }
        }
    } else if ((b0 & 0xF8u) == 0xF0u && pos + 3 < raw.size()) {
        const unsigned char b1 = static_cast<unsigned char>(raw[pos + 1]);
        const unsigned char b2 = static_cast<unsigned char>(raw[pos + 2]);
        const unsigned char b3 = static_cast<unsigned char>(raw[pos + 3]);
        if ((b1 & 0xC0u) == 0x80u && (b2 & 0xC0u) == 0x80u && (b3 & 0xC0u) == 0x80u) {
            const char32_t cp = ((static_cast<char32_t>(b0 & 0x07u) << 18) |
                                 (static_cast<char32_t>(b1 & 0x3Fu) << 12) |
                                 (static_cast<char32_t>(b2 & 0x3Fu) << 6) |
                                 static_cast<char32_t>(b3 & 0x3Fu));
            if (cp >= 0x10000u && cp <= 0x10FFFFu) {
                pos += 4;
                return cp;
            }
        }
    }
    ++pos;
    return kRawByteSentinelBase + static_cast<char32_t>(b0);
}

void encode_utf8_append(std::string &out, char32_t cp) {
    if (cp < 0x80u) {
        out.push_back(static_cast<char>(cp));
    } else if (cp < 0x800u) {
        out.push_back(static_cast<char>(0xC0u | (cp >> 6)));
        out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
    } else if (cp < 0x10000u) {
        out.push_back(static_cast<char>(0xE0u | (cp >> 12)));
        out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
        out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
    } else {
        out.push_back(static_cast<char>(0xF0u | (cp >> 18)));
        out.push_back(static_cast<char>(0x80u | ((cp >> 12) & 0x3Fu)));
        out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
        out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
    }
}

constexpr uint8_t kCombiningClass0300[112] = {
    230, 230, 230, 230, 230, 230, 230, 230, 230, 230, 230, 230, 230, 230, 230, 230,
    230, 230, 230, 230, 230, 232, 220, 220, 220, 220, 232, 216, 220, 220, 220, 220,
    220, 202, 202, 220, 220, 220, 220, 202, 202, 220, 220, 220, 220, 220, 220, 220,
    220, 220, 220, 220,   1,   1,   1,   1,   1, 220, 220, 220, 220, 230, 230, 230,
    230, 230, 230, 230, 230, 240, 230, 220, 220, 220, 230, 230, 230, 220, 220,   0,
    230, 230, 230, 220, 220, 220, 220, 230, 232, 220, 220, 230, 233, 234, 234, 233,
    234, 234, 233, 230, 230, 230, 230, 230, 230, 230, 230, 230, 230, 230, 230, 230,
};

uint8_t canonical_combining_class(char32_t cp) noexcept {
    if (cp >= 0x0300u && cp <= 0x036Fu) {
        return kCombiningClass0300[cp - 0x0300u];
    }
    if (cp == 0x3099u || cp == 0x309Au) {
        return 8u;
    }
    return 0u;
}

struct ExtraCompositionEntry {
    uint32_t key; // (base << 16) | comb
    char32_t composed;
};

constexpr ExtraCompositionEntry kExtraCompositions[249] = {
    {0x00410309u, 0x1EA2u}, {0x00410323u, 0x1EA0u}, {0x00410325u, 0x1E00u}, {0x00420307u, 0x1E02u},
    {0x00420323u, 0x1E04u}, {0x00420331u, 0x1E06u}, {0x00440307u, 0x1E0Au}, {0x00440323u, 0x1E0Cu},
    {0x00440327u, 0x1E10u}, {0x0044032Du, 0x1E12u}, {0x00440331u, 0x1E0Eu}, {0x00450303u, 0x1EBCu},
    {0x00450309u, 0x1EBAu}, {0x00450323u, 0x1EB8u}, {0x0045032Du, 0x1E18u}, {0x00450330u, 0x1E1Au},
    {0x00460307u, 0x1E1Eu}, {0x00470304u, 0x1E20u}, {0x00480307u, 0x1E22u}, {0x00480308u, 0x1E26u},
    {0x00480323u, 0x1E24u}, {0x00480327u, 0x1E28u}, {0x0048032Eu, 0x1E2Au}, {0x00490309u, 0x1EC8u},
    {0x00490323u, 0x1ECAu}, {0x00490330u, 0x1E2Cu}, {0x004B0301u, 0x1E30u}, {0x004B0323u, 0x1E32u},
    {0x004B0331u, 0x1E34u}, {0x004C0323u, 0x1E36u}, {0x004C032Du, 0x1E3Cu}, {0x004C0331u, 0x1E3Au},
    {0x004D0301u, 0x1E3Eu}, {0x004D0307u, 0x1E40u}, {0x004D0323u, 0x1E42u}, {0x004E0307u, 0x1E44u},
    {0x004E0323u, 0x1E46u}, {0x004E032Du, 0x1E4Au}, {0x004E0331u, 0x1E48u}, {0x004F0309u, 0x1ECEu},
    {0x004F031Bu, 0x01A0u}, {0x004F0323u, 0x1ECCu}, {0x00500301u, 0x1E54u}, {0x00500307u, 0x1E56u},
    {0x00520307u, 0x1E58u}, {0x00520323u, 0x1E5Au}, {0x00520331u, 0x1E5Eu}, {0x00530307u, 0x1E60u},
    {0x00530323u, 0x1E62u}, {0x00540307u, 0x1E6Au}, {0x00540323u, 0x1E6Cu}, {0x0054032Du, 0x1E70u},
    {0x00540331u, 0x1E6Eu}, {0x00550309u, 0x1EE6u}, {0x0055031Bu, 0x01AFu}, {0x00550323u, 0x1EE4u},
    {0x00550324u, 0x1E72u}, {0x0055032Du, 0x1E76u}, {0x00550330u, 0x1E74u}, {0x00560303u, 0x1E7Cu},
    {0x00560323u, 0x1E7Eu}, {0x00570300u, 0x1E80u}, {0x00570301u, 0x1E82u}, {0x00570307u, 0x1E86u},
    {0x00570308u, 0x1E84u}, {0x00570323u, 0x1E88u}, {0x00580307u, 0x1E8Au}, {0x00580308u, 0x1E8Cu},
    {0x00590300u, 0x1EF2u}, {0x00590303u, 0x1EF8u}, {0x00590307u, 0x1E8Eu}, {0x00590309u, 0x1EF6u},
    {0x00590323u, 0x1EF4u}, {0x005A0302u, 0x1E90u}, {0x005A0323u, 0x1E92u}, {0x005A0331u, 0x1E94u},
    {0x00610309u, 0x1EA3u}, {0x00610323u, 0x1EA1u}, {0x00610325u, 0x1E01u}, {0x00620307u, 0x1E03u},
    {0x00620323u, 0x1E05u}, {0x00620331u, 0x1E07u}, {0x00640307u, 0x1E0Bu}, {0x00640323u, 0x1E0Du},
    {0x00640327u, 0x1E11u}, {0x0064032Du, 0x1E13u}, {0x00640331u, 0x1E0Fu}, {0x00650303u, 0x1EBDu},
    {0x00650309u, 0x1EBBu}, {0x00650323u, 0x1EB9u}, {0x0065032Du, 0x1E19u}, {0x00650330u, 0x1E1Bu},
    {0x00660307u, 0x1E1Fu}, {0x00670304u, 0x1E21u}, {0x00680307u, 0x1E23u}, {0x00680308u, 0x1E27u},
    {0x00680323u, 0x1E25u}, {0x00680327u, 0x1E29u}, {0x0068032Eu, 0x1E2Bu}, {0x00680331u, 0x1E96u},
    {0x00690309u, 0x1EC9u}, {0x00690323u, 0x1ECBu}, {0x00690330u, 0x1E2Du}, {0x006B0301u, 0x1E31u},
    {0x006B0323u, 0x1E33u}, {0x006B0331u, 0x1E35u}, {0x006C0323u, 0x1E37u}, {0x006C032Du, 0x1E3Du},
    {0x006C0331u, 0x1E3Bu}, {0x006D0301u, 0x1E3Fu}, {0x006D0307u, 0x1E41u}, {0x006D0323u, 0x1E43u},
    {0x006E0307u, 0x1E45u}, {0x006E0323u, 0x1E47u}, {0x006E032Du, 0x1E4Bu}, {0x006E0331u, 0x1E49u},
    {0x006F0309u, 0x1ECFu}, {0x006F031Bu, 0x01A1u}, {0x006F0323u, 0x1ECDu}, {0x00700301u, 0x1E55u},
    {0x00700307u, 0x1E57u}, {0x00720307u, 0x1E59u}, {0x00720323u, 0x1E5Bu}, {0x00720331u, 0x1E5Fu},
    {0x00730307u, 0x1E61u}, {0x00730323u, 0x1E63u}, {0x00740307u, 0x1E6Bu}, {0x00740308u, 0x1E97u},
    {0x00740323u, 0x1E6Du}, {0x0074032Du, 0x1E71u}, {0x00740331u, 0x1E6Fu}, {0x00750309u, 0x1EE7u},
    {0x0075031Bu, 0x01B0u}, {0x00750323u, 0x1EE5u}, {0x00750324u, 0x1E73u}, {0x0075032Du, 0x1E77u},
    {0x00750330u, 0x1E75u}, {0x00760303u, 0x1E7Du}, {0x00760323u, 0x1E7Fu}, {0x00770300u, 0x1E81u},
    {0x00770301u, 0x1E83u}, {0x00770307u, 0x1E87u}, {0x00770308u, 0x1E85u}, {0x0077030Au, 0x1E98u},
    {0x00770323u, 0x1E89u}, {0x00780307u, 0x1E8Bu}, {0x00780308u, 0x1E8Du}, {0x00790300u, 0x1EF3u},
    {0x00790303u, 0x1EF9u}, {0x00790307u, 0x1E8Fu}, {0x00790309u, 0x1EF7u}, {0x0079030Au, 0x1E99u},
    {0x00790323u, 0x1EF5u}, {0x007A0302u, 0x1E91u}, {0x007A0323u, 0x1E93u}, {0x007A0331u, 0x1E95u},
    {0x00C20300u, 0x1EA6u}, {0x00C20301u, 0x1EA4u}, {0x00C20303u, 0x1EAAu}, {0x00C20309u, 0x1EA8u},
    {0x00C70301u, 0x1E08u}, {0x00CA0300u, 0x1EC0u}, {0x00CA0301u, 0x1EBEu},
    {0x00CA0303u, 0x1EC4u}, {0x00CA0309u, 0x1EC2u}, {0x00CF0301u, 0x1E2Eu},
    {0x00D40300u, 0x1ED2u}, {0x00D40301u, 0x1ED0u}, {0x00D40303u, 0x1ED6u}, {0x00D40309u, 0x1ED4u},
    {0x00D50301u, 0x1E4Cu}, {0x00D50308u, 0x1E4Eu}, {0x00E20300u, 0x1EA7u},
    {0x00E20301u, 0x1EA5u}, {0x00E20303u, 0x1EABu}, {0x00E20309u, 0x1EA9u},
    {0x00E70301u, 0x1E09u}, {0x00EA0300u, 0x1EC1u}, {0x00EA0301u, 0x1EBFu}, {0x00EA0303u, 0x1EC5u},
    {0x00EA0309u, 0x1EC3u}, {0x00EF0301u, 0x1E2Fu}, {0x00F40300u, 0x1ED3u},
    {0x00F40301u, 0x1ED1u}, {0x00F40303u, 0x1ED7u}, {0x00F40309u, 0x1ED5u},
    {0x00F50301u, 0x1E4Du}, {0x00F50308u, 0x1E4Fu}, {0x01020300u, 0x1EB0u}, {0x01020301u, 0x1EAEu},
    {0x01020303u, 0x1EB4u}, {0x01020309u, 0x1EB2u}, {0x01030300u, 0x1EB1u},
    {0x01030301u, 0x1EAFu}, {0x01030303u, 0x1EB5u}, {0x01030309u, 0x1EB3u},
    {0x01120300u, 0x1E14u}, {0x01120301u, 0x1E16u}, {0x01130300u, 0x1E15u}, {0x01130301u, 0x1E17u},
    {0x014C0300u, 0x1E50u}, {0x014C0301u, 0x1E52u}, {0x014D0300u, 0x1E51u}, {0x014D0301u, 0x1E53u},
    {0x015A0307u, 0x1E64u}, {0x015B0307u, 0x1E65u}, {0x01600307u, 0x1E66u}, {0x01610307u, 0x1E67u},
    {0x01680301u, 0x1E78u}, {0x01690301u, 0x1E79u}, {0x016A0308u, 0x1E7Au}, {0x016B0308u, 0x1E7Bu},
    {0x017F0307u, 0x1E9Bu}, {0x01A00300u, 0x1EDCu}, {0x01A00301u, 0x1EDAu}, {0x01A00303u, 0x1EE0u},
    {0x01A00309u, 0x1EDEu}, {0x01A00323u, 0x1EE2u}, {0x01A10300u, 0x1EDDu}, {0x01A10301u, 0x1EDBu},
    {0x01A10303u, 0x1EE1u}, {0x01A10309u, 0x1EDFu}, {0x01A10323u, 0x1EE3u}, {0x01AF0300u, 0x1EEAu},
    {0x01AF0301u, 0x1EE8u}, {0x01AF0303u, 0x1EEEu}, {0x01AF0309u, 0x1EECu}, {0x01AF0323u, 0x1EF0u},
    {0x01B00300u, 0x1EEBu}, {0x01B00301u, 0x1EE9u}, {0x01B00303u, 0x1EEFu}, {0x01B00309u, 0x1EEDu},
    {0x01B00323u, 0x1EF1u}, {0x02280306u, 0x1E1Cu}, {0x02290306u, 0x1E1Du}, {0x1E360304u, 0x1E38u},
    {0x1E370304u, 0x1E39u}, {0x1E5A0304u, 0x1E5Cu}, {0x1E5B0304u, 0x1E5Du}, {0x1E620307u, 0x1E68u},
    {0x1E630307u, 0x1E69u}, {0x1EA00302u, 0x1EACu}, {0x1EA00306u, 0x1EB6u}, {0x1EA10302u, 0x1EADu},
    {0x1EA10306u, 0x1EB7u}, {0x1EB80302u, 0x1EC6u}, {0x1EB90302u, 0x1EC7u}, {0x1ECC0302u, 0x1ED8u},
    {0x1ECD0302u, 0x1ED9u},
};

char32_t compose_extra_pair(char32_t base, char32_t comb) noexcept {
    if (base > 0xFFFFu || comb > 0xFFFFu) return 0;
    const uint32_t target = (static_cast<uint32_t>(base) << 16) | static_cast<uint32_t>(comb);
    size_t lo = 0, hi = std::size(kExtraCompositions);
    while (lo < hi) {
        const size_t mid = lo + (hi - lo) / 2;
        if (kExtraCompositions[mid].key < target) {
            lo = mid + 1;
        } else if (kExtraCompositions[mid].key > target) {
            hi = mid;
        } else {
            return kExtraCompositions[mid].composed;
        }
    }
    return 0;
}

// Composes a base codepoint + combining mark into a single NFC codepoint if a canonical composition exists.
// Note: Uppercase Latin/Greek/Cyrillic entries are retained for standalone full-case UAX #15 parity
// even though normalize_unicode_name() case-folds to lowercase before calling compose_pair().
char32_t compose_pair(char32_t base, char32_t comb) noexcept {
    // 1. Hangul Jamo composition
    constexpr char32_t kSBase = 0xAC00u;
    constexpr char32_t kLBase = 0x1100u;
    constexpr char32_t kVBase = 0x1161u;
    constexpr char32_t kTBase = 0x11A7u;
    constexpr char32_t kLCount = 19u;
    constexpr char32_t kVCount = 21u;
    constexpr char32_t kTCount = 28u;
    constexpr char32_t kNCount = kVCount * kTCount;
    constexpr char32_t kSCount = kLCount * kNCount;

    if (base >= kLBase && base < kLBase + kLCount &&
        comb >= kVBase && comb < kVBase + kVCount) {
        return kSBase + ((base - kLBase) * kVCount + (comb - kVBase)) * kTCount;
    }
    if (base >= kSBase && base < kSBase + kSCount &&
        ((base - kSBase) % kTCount) == 0 &&
        comb > kTBase && comb < kTBase + kTCount) {
        return base + (comb - kTBase);
    }

    // 2. Japanese Hiragana & Katakana combining dakuten (U+3099) & handakuten (U+309A)
    if (comb == 0x3099u) {
        if (base == 0x3046u) return 0x3094u; // う -> ゔ
        if (base == 0x30A6u) return 0x30F4u; // ウ -> ヴ
        if (base == 0x309Du) return 0x309Eu; // ゝ -> ゞ
        if (base == 0x30FDu) return 0x30FEu; // ヽ -> ヾ
        if (base == 0x30EFu) return 0x30F7u; // ワ -> ヷ
        if (base == 0x30F0u) return 0x30F8u; // ヰ -> ヸ
        if (base == 0x30F1u) return 0x30F9u; // ヱ -> ヹ
        if (base == 0x30F2u) return 0x30FAu; // ヲ -> ヺ

        const bool is_kata = (base >= 0x30A0u && base <= 0x30FFu);
        const char32_t h = is_kata ? (base - 0x60u) : base;
        if ((h >= 0x304Bu && h <= 0x3061u && (h % 2u) == 1u) ||
            (h >= 0x3064u && h <= 0x3068u && (h % 2u) == 0u) ||
            (h == 0x306Fu || h == 0x3072u || h == 0x3075u || h == 0x3078u || h == 0x307Bu)) {
            return base + 1u;
        }
        return 0;
    }
    if (comb == 0x309Au) {
        const bool is_kata = (base >= 0x30A0u && base <= 0x30FFu);
        const char32_t h = is_kata ? (base - 0x60u) : base;
        if (h == 0x306Fu || h == 0x3072u || h == 0x3075u || h == 0x3078u || h == 0x307Bu) {
            return base + 2u;
        }
        return 0;
    }

    // 3. Latin Extended Additional (U+1E00..U+1EFF) & Vietnamese horn multi-diacritics
    if (const char32_t extra = compose_extra_pair(base, comb); extra != 0) {
        return extra;
    }

    // 4. Latin, Greek, and Cyrillic combining diacritics (U+0300..U+0328)
    if (comb < 0x0300u || comb > 0x0328u) {
        return 0;
    }

    switch (comb) {
        case 0x0300u: // GRAVE
            switch (base) {
                case 'A': return 0x00C0u;
                case 'E': return 0x00C8u;
                case 'I': return 0x00CCu;
                case 'O': return 0x00D2u;
                case 'U': return 0x00D9u;
                case 'a': return 0x00E0u;
                case 'e': return 0x00E8u;
                case 'i': return 0x00ECu;
                case 'o': return 0x00F2u;
                case 'u': return 0x00F9u;
                // Cyrillic grave
                case 0x0415u: return 0x0400u; // Е -> Ѐ
                case 0x0435u: return 0x0450u; // е -> ѐ
                case 0x0418u: return 0x040Du; // И -> Ѝ
                case 0x0438u: return 0x045Du; // и -> ѝ
                default: return 0;
            }
        case 0x0301u: // ACUTE / GREEK TONOS
            switch (base) {
                case 'A': return 0x00C1u;
                case 'E': return 0x00C9u;
                case 'I': return 0x00CDu;
                case 'O': return 0x00D3u;
                case 'U': return 0x00DAu;
                case 'Y': return 0x00DDu;
                case 'a': return 0x00E1u;
                case 'e': return 0x00E9u;
                case 'i': return 0x00EDu;
                case 'o': return 0x00F3u;
                case 'u': return 0x00FAu;
                case 'y': return 0x00FDu;
                case 'C': return 0x0106u;
                case 'c': return 0x0107u;
                case 'L': return 0x0139u;
                case 'l': return 0x013Au;
                case 'N': return 0x0143u;
                case 'n': return 0x0144u;
                case 'R': return 0x0154u;
                case 'r': return 0x0155u;
                case 'S': return 0x015Au;
                case 's': return 0x015Bu;
                case 'Z': return 0x0179u;
                case 'z': return 0x017Au;
                // Greek tonos
                case 0x0391u: return 0x0386u; // Α -> Ά
                case 0x0395u: return 0x0388u; // Ε -> Έ
                case 0x0397u: return 0x0389u; // Η -> Ή
                case 0x0399u: return 0x038Au; // Ι -> Ί
                case 0x039Fu: return 0x038Cu; // Ο -> Ό
                case 0x03A5u: return 0x038Eu; // Υ -> Ύ
                case 0x03A9u: return 0x038Fu; // Ω -> Ώ
                case 0x03B1u: return 0x03ACu; // α -> ά
                case 0x03B5u: return 0x03ADu; // ε -> έ
                case 0x03B7u: return 0x03AEu; // η -> ή
                case 0x03B9u: return 0x03AFu; // ι -> ί
                case 0x03BFu: return 0x03CCu; // ο -> ό
                case 0x03C5u: return 0x03CDu; // υ -> ύ
                case 0x03C9u: return 0x03CEu; // ω -> ώ
                case 0x03CAu: return 0x0390u; // ϊ -> ΐ
                case 0x03CBu: return 0x03B0u; // ϋ -> ΰ
                // Cyrillic acute
                case 0x0413u: return 0x0403u; // Г -> Ѓ
                case 0x0433u: return 0x0453u; // г -> ѓ
                case 0x041Au: return 0x040Cu; // К -> Ќ
                case 0x043Au: return 0x045Cu; // к -> ќ
                default: return 0;
            }
        case 0x0302u: // CIRCUMFLEX
            switch (base) {
                case 'A': return 0x00C2u;
                case 'E': return 0x00CAu;
                case 'I': return 0x00CEu;
                case 'O': return 0x00D4u;
                case 'U': return 0x00DBu;
                case 'a': return 0x00E2u;
                case 'e': return 0x00EAu;
                case 'i': return 0x00EEu;
                case 'o': return 0x00F4u;
                case 'u': return 0x00FBu;
                case 'C': return 0x0108u;
                case 'c': return 0x0109u;
                case 'G': return 0x011Cu;
                case 'g': return 0x011Du;
                case 'H': return 0x0124u;
                case 'h': return 0x0125u;
                case 'J': return 0x0134u;
                case 'j': return 0x0135u;
                case 'S': return 0x015Cu;
                case 's': return 0x015Du;
                case 'W': return 0x0174u;
                case 'w': return 0x0175u;
                case 'Y': return 0x0176u;
                case 'y': return 0x0177u;
                default: return 0;
            }
        case 0x0303u: // TILDE
            switch (base) {
                case 'A': return 0x00C3u;
                case 'N': return 0x00D1u;
                case 'O': return 0x00D5u;
                case 'a': return 0x00E3u;
                case 'n': return 0x00F1u;
                case 'o': return 0x00F5u;
                case 'I': return 0x0128u;
                case 'i': return 0x0129u;
                case 'U': return 0x0168u;
                case 'u': return 0x0169u;
                default: return 0;
            }
        case 0x0304u: // MACRON
            switch (base) {
                case 'A': return 0x0100u;
                case 'a': return 0x0101u;
                case 'E': return 0x0112u;
                case 'e': return 0x0113u;
                case 'I': return 0x012Au;
                case 'i': return 0x012Bu;
                case 'O': return 0x014Cu;
                case 'o': return 0x014Du;
                case 'U': return 0x016Au;
                case 'u': return 0x016Bu;
                default: return 0;
            }
        case 0x0306u: // BREVE
            switch (base) {
                case 'A': return 0x0102u;
                case 'a': return 0x0103u;
                case 'E': return 0x0114u;
                case 'e': return 0x0115u;
                case 'G': return 0x011Eu;
                case 'g': return 0x011Fu;
                case 'I': return 0x012Cu;
                case 'i': return 0x012Du;
                case 'O': return 0x014Eu;
                case 'o': return 0x014Fu;
                case 'U': return 0x016Cu;
                case 'u': return 0x016Du;
                // Cyrillic breve
                case 0x0418u: return 0x0419u; // И -> Й
                case 0x0438u: return 0x0439u; // и -> й
                case 0x0423u: return 0x040Eu; // У -> Ў
                case 0x0443u: return 0x045Eu; // у -> ў
                default: return 0;
            }
        case 0x0307u: // DOT ABOVE
            switch (base) {
                case 'C': return 0x010Au;
                case 'c': return 0x010Bu;
                case 'E': return 0x0116u;
                case 'e': return 0x0117u;
                case 'G': return 0x0120u;
                case 'g': return 0x0121u;
                case 'I': return 0x0130u; // İ (retained for full-case parity; lowercased before Step 4)
                case 'i':
                case 0x012Fu: // į (i + ogonek, CCC 202)
                case 0x1E2Du: // ḭ (i + tilde below, CCC 220)
                case 0x1ECBu: // ị (i + dot below, CCC 220)
                    return base; // absorb redundant dot above on dotted lowercase 'i' forms (symmetric with İ -> 'i')
                case 'Z': return 0x017Bu;
                case 'z': return 0x017Cu;
                default: return 0;
            }
        case 0x0308u: // DIAERESIS / DIALYTIKA
            switch (base) {
                case 'A': return 0x00C4u;
                case 'E': return 0x00CBu;
                case 'I': return 0x00CFu;
                case 'O': return 0x00D6u;
                case 'U': return 0x00DCu;
                case 'Y': return 0x0178u;
                case 'a': return 0x00E4u;
                case 'e': return 0x00EBu;
                case 'i': return 0x00EFu;
                case 'o': return 0x00F6u;
                case 'u': return 0x00FCu;
                case 'y': return 0x00FFu;
                // Greek dialytika
                case 0x0399u: return 0x03AAu; // Ι -> Ϊ
                case 0x03A5u: return 0x03ABu; // Υ -> Ϋ
                case 0x03B9u: return 0x03CAu; // ι -> ϊ
                case 0x03C5u: return 0x03CBu; // υ -> ϋ
                // Cyrillic diaeresis
                case 0x0415u: return 0x0401u; // Е -> Ё
                case 0x0435u: return 0x0451u; // е -> ё
                case 0x0406u: return 0x0407u; // І -> Ї
                case 0x0456u: return 0x0457u; // і -> ї
                default: return 0;
            }
        case 0x030Au: // RING ABOVE
            switch (base) {
                case 'A': return 0x00C5u;
                case 'a': return 0x00E5u;
                case 'U': return 0x016Eu;
                case 'u': return 0x016Fu;
                default: return 0;
            }
        case 0x030Bu: // DOUBLE ACUTE
            switch (base) {
                case 'O': return 0x0150u;
                case 'o': return 0x0151u;
                case 'U': return 0x0170u;
                case 'u': return 0x0171u;
                default: return 0;
            }
        case 0x030Cu: // CARON
            switch (base) {
                case 'C': return 0x010Cu;
                case 'c': return 0x010Du;
                case 'D': return 0x010Eu;
                case 'd': return 0x010Fu;
                case 'E': return 0x011Au;
                case 'e': return 0x011Bu;
                case 'L': return 0x013Du;
                case 'l': return 0x013Eu;
                case 'N': return 0x0147u;
                case 'n': return 0x0148u;
                case 'R': return 0x0158u;
                case 'r': return 0x0159u;
                case 'S': return 0x0160u;
                case 's': return 0x0161u;
                case 'T': return 0x0164u;
                case 't': return 0x0165u;
                case 'Z': return 0x017Du;
                case 'z': return 0x017Eu;
                default: return 0;
            }
        case 0x0327u: // CEDILLA
            switch (base) {
                case 'C': return 0x00C7u;
                case 'c': return 0x00E7u;
                case 'E': return 0x0228u;
                case 'e': return 0x0229u;
                case 'G': return 0x0122u;
                case 'g': return 0x0123u;
                case 'K': return 0x0136u;
                case 'k': return 0x0137u;
                case 'L': return 0x013Bu;
                case 'l': return 0x013Cu;
                case 'N': return 0x0145u;
                case 'n': return 0x0146u;
                case 'R': return 0x0156u;
                case 'r': return 0x0157u;
                case 'S': return 0x015Eu;
                case 's': return 0x015Fu;
                case 'T': return 0x0162u;
                case 't': return 0x0163u;
                default: return 0;
            }
        case 0x0328u: // OGONEK
            switch (base) {
                case 'A': return 0x0104u;
                case 'a': return 0x0105u;
                case 'E': return 0x0118u;
                case 'e': return 0x0119u;
                case 'I': return 0x012Eu;
                case 'i': return 0x012Fu;
                case 'U': return 0x0172u;
                case 'u': return 0x0173u;
                default: return 0;
            }
        default:
            return 0;
    }
}

struct CanonicalDecompEntry {
    uint16_t composed;
    uint16_t base;
    uint16_t comb;
};

constexpr CanonicalDecompEntry kCanonicalDecompositions[448] = {
    {0x00C0u, 0x0041u, 0x0300u}, {0x00C1u, 0x0041u, 0x0301u}, {0x00C2u, 0x0041u, 0x0302u}, {0x00C3u, 0x0041u, 0x0303u},
    {0x00C4u, 0x0041u, 0x0308u}, {0x00C5u, 0x0041u, 0x030Au}, {0x00C7u, 0x0043u, 0x0327u}, {0x00C8u, 0x0045u, 0x0300u},
    {0x00C9u, 0x0045u, 0x0301u}, {0x00CAu, 0x0045u, 0x0302u}, {0x00CBu, 0x0045u, 0x0308u}, {0x00CCu, 0x0049u, 0x0300u},
    {0x00CDu, 0x0049u, 0x0301u}, {0x00CEu, 0x0049u, 0x0302u}, {0x00CFu, 0x0049u, 0x0308u}, {0x00D1u, 0x004Eu, 0x0303u},
    {0x00D2u, 0x004Fu, 0x0300u}, {0x00D3u, 0x004Fu, 0x0301u}, {0x00D4u, 0x004Fu, 0x0302u}, {0x00D5u, 0x004Fu, 0x0303u},
    {0x00D6u, 0x004Fu, 0x0308u}, {0x00D9u, 0x0055u, 0x0300u}, {0x00DAu, 0x0055u, 0x0301u}, {0x00DBu, 0x0055u, 0x0302u},
    {0x00DCu, 0x0055u, 0x0308u}, {0x00DDu, 0x0059u, 0x0301u}, {0x00E0u, 0x0061u, 0x0300u}, {0x00E1u, 0x0061u, 0x0301u},
    {0x00E2u, 0x0061u, 0x0302u}, {0x00E3u, 0x0061u, 0x0303u}, {0x00E4u, 0x0061u, 0x0308u}, {0x00E5u, 0x0061u, 0x030Au},
    {0x00E7u, 0x0063u, 0x0327u}, {0x00E8u, 0x0065u, 0x0300u}, {0x00E9u, 0x0065u, 0x0301u}, {0x00EAu, 0x0065u, 0x0302u},
    {0x00EBu, 0x0065u, 0x0308u}, {0x00ECu, 0x0069u, 0x0300u}, {0x00EDu, 0x0069u, 0x0301u}, {0x00EEu, 0x0069u, 0x0302u},
    {0x00EFu, 0x0069u, 0x0308u}, {0x00F1u, 0x006Eu, 0x0303u}, {0x00F2u, 0x006Fu, 0x0300u}, {0x00F3u, 0x006Fu, 0x0301u},
    {0x00F4u, 0x006Fu, 0x0302u}, {0x00F5u, 0x006Fu, 0x0303u}, {0x00F6u, 0x006Fu, 0x0308u}, {0x00F9u, 0x0075u, 0x0300u},
    {0x00FAu, 0x0075u, 0x0301u}, {0x00FBu, 0x0075u, 0x0302u}, {0x00FCu, 0x0075u, 0x0308u}, {0x00FDu, 0x0079u, 0x0301u},
    {0x00FFu, 0x0079u, 0x0308u}, {0x0100u, 0x0041u, 0x0304u}, {0x0101u, 0x0061u, 0x0304u}, {0x0102u, 0x0041u, 0x0306u},
    {0x0103u, 0x0061u, 0x0306u}, {0x0104u, 0x0041u, 0x0328u}, {0x0105u, 0x0061u, 0x0328u}, {0x0106u, 0x0043u, 0x0301u},
    {0x0107u, 0x0063u, 0x0301u}, {0x0108u, 0x0043u, 0x0302u}, {0x0109u, 0x0063u, 0x0302u}, {0x010Au, 0x0043u, 0x0307u},
    {0x010Bu, 0x0063u, 0x0307u}, {0x010Cu, 0x0043u, 0x030Cu}, {0x010Du, 0x0063u, 0x030Cu}, {0x010Eu, 0x0044u, 0x030Cu},
    {0x010Fu, 0x0064u, 0x030Cu}, {0x0112u, 0x0045u, 0x0304u}, {0x0113u, 0x0065u, 0x0304u}, {0x0114u, 0x0045u, 0x0306u},
    {0x0115u, 0x0065u, 0x0306u}, {0x0116u, 0x0045u, 0x0307u}, {0x0117u, 0x0065u, 0x0307u}, {0x0118u, 0x0045u, 0x0328u},
    {0x0119u, 0x0065u, 0x0328u}, {0x011Au, 0x0045u, 0x030Cu}, {0x011Bu, 0x0065u, 0x030Cu}, {0x011Cu, 0x0047u, 0x0302u},
    {0x011Du, 0x0067u, 0x0302u}, {0x011Eu, 0x0047u, 0x0306u}, {0x011Fu, 0x0067u, 0x0306u}, {0x0120u, 0x0047u, 0x0307u},
    {0x0121u, 0x0067u, 0x0307u}, {0x0122u, 0x0047u, 0x0327u}, {0x0123u, 0x0067u, 0x0327u}, {0x0124u, 0x0048u, 0x0302u},
    {0x0125u, 0x0068u, 0x0302u}, {0x0128u, 0x0049u, 0x0303u}, {0x0129u, 0x0069u, 0x0303u}, {0x012Au, 0x0049u, 0x0304u},
    {0x012Bu, 0x0069u, 0x0304u}, {0x012Cu, 0x0049u, 0x0306u}, {0x012Du, 0x0069u, 0x0306u}, {0x012Eu, 0x0049u, 0x0328u},
    {0x012Fu, 0x0069u, 0x0328u}, {0x0130u, 0x0049u, 0x0307u}, {0x0134u, 0x004Au, 0x0302u}, {0x0135u, 0x006Au, 0x0302u},
    {0x0136u, 0x004Bu, 0x0327u}, {0x0137u, 0x006Bu, 0x0327u}, {0x0139u, 0x004Cu, 0x0301u}, {0x013Au, 0x006Cu, 0x0301u},
    {0x013Bu, 0x004Cu, 0x0327u}, {0x013Cu, 0x006Cu, 0x0327u}, {0x013Du, 0x004Cu, 0x030Cu}, {0x013Eu, 0x006Cu, 0x030Cu},
    {0x0143u, 0x004Eu, 0x0301u}, {0x0144u, 0x006Eu, 0x0301u}, {0x0145u, 0x004Eu, 0x0327u}, {0x0146u, 0x006Eu, 0x0327u},
    {0x0147u, 0x004Eu, 0x030Cu}, {0x0148u, 0x006Eu, 0x030Cu}, {0x014Cu, 0x004Fu, 0x0304u}, {0x014Du, 0x006Fu, 0x0304u},
    {0x014Eu, 0x004Fu, 0x0306u}, {0x014Fu, 0x006Fu, 0x0306u}, {0x0150u, 0x004Fu, 0x030Bu}, {0x0151u, 0x006Fu, 0x030Bu},
    {0x0154u, 0x0052u, 0x0301u}, {0x0155u, 0x0072u, 0x0301u}, {0x0156u, 0x0052u, 0x0327u}, {0x0157u, 0x0072u, 0x0327u},
    {0x0158u, 0x0052u, 0x030Cu}, {0x0159u, 0x0072u, 0x030Cu}, {0x015Au, 0x0053u, 0x0301u}, {0x015Bu, 0x0073u, 0x0301u},
    {0x015Cu, 0x0053u, 0x0302u}, {0x015Du, 0x0073u, 0x0302u}, {0x015Eu, 0x0053u, 0x0327u}, {0x015Fu, 0x0073u, 0x0327u},
    {0x0160u, 0x0053u, 0x030Cu}, {0x0161u, 0x0073u, 0x030Cu}, {0x0162u, 0x0054u, 0x0327u}, {0x0163u, 0x0074u, 0x0327u},
    {0x0164u, 0x0054u, 0x030Cu}, {0x0165u, 0x0074u, 0x030Cu}, {0x0168u, 0x0055u, 0x0303u}, {0x0169u, 0x0075u, 0x0303u},
    {0x016Au, 0x0055u, 0x0304u}, {0x016Bu, 0x0075u, 0x0304u}, {0x016Cu, 0x0055u, 0x0306u}, {0x016Du, 0x0075u, 0x0306u},
    {0x016Eu, 0x0055u, 0x030Au}, {0x016Fu, 0x0075u, 0x030Au}, {0x0170u, 0x0055u, 0x030Bu}, {0x0171u, 0x0075u, 0x030Bu},
    {0x0172u, 0x0055u, 0x0328u}, {0x0173u, 0x0075u, 0x0328u}, {0x0174u, 0x0057u, 0x0302u}, {0x0175u, 0x0077u, 0x0302u},
    {0x0176u, 0x0059u, 0x0302u}, {0x0177u, 0x0079u, 0x0302u}, {0x0178u, 0x0059u, 0x0308u}, {0x0179u, 0x005Au, 0x0301u},
    {0x017Au, 0x007Au, 0x0301u}, {0x017Bu, 0x005Au, 0x0307u}, {0x017Cu, 0x007Au, 0x0307u}, {0x017Du, 0x005Au, 0x030Cu},
    {0x017Eu, 0x007Au, 0x030Cu}, {0x01A0u, 0x004Fu, 0x031Bu}, {0x01A1u, 0x006Fu, 0x031Bu}, {0x01AFu, 0x0055u, 0x031Bu},
    {0x01B0u, 0x0075u, 0x031Bu}, {0x0228u, 0x0045u, 0x0327u}, {0x0229u, 0x0065u, 0x0327u}, {0x0386u, 0x0391u, 0x0301u},
    {0x0388u, 0x0395u, 0x0301u}, {0x0389u, 0x0397u, 0x0301u}, {0x038Au, 0x0399u, 0x0301u}, {0x038Cu, 0x039Fu, 0x0301u},
    {0x038Eu, 0x03A5u, 0x0301u}, {0x038Fu, 0x03A9u, 0x0301u}, {0x0390u, 0x03CAu, 0x0301u}, {0x03AAu, 0x0399u, 0x0308u},
    {0x03ABu, 0x03A5u, 0x0308u}, {0x03ACu, 0x03B1u, 0x0301u}, {0x03ADu, 0x03B5u, 0x0301u}, {0x03AEu, 0x03B7u, 0x0301u},
    {0x03AFu, 0x03B9u, 0x0301u}, {0x03B0u, 0x03CBu, 0x0301u}, {0x03CAu, 0x03B9u, 0x0308u}, {0x03CBu, 0x03C5u, 0x0308u},
    {0x03CCu, 0x03BFu, 0x0301u}, {0x03CDu, 0x03C5u, 0x0301u}, {0x03CEu, 0x03C9u, 0x0301u}, {0x0400u, 0x0415u, 0x0300u},
    {0x0401u, 0x0415u, 0x0308u}, {0x0403u, 0x0413u, 0x0301u}, {0x0407u, 0x0406u, 0x0308u}, {0x040Cu, 0x041Au, 0x0301u},
    {0x040Du, 0x0418u, 0x0300u}, {0x040Eu, 0x0423u, 0x0306u}, {0x0419u, 0x0418u, 0x0306u}, {0x0439u, 0x0438u, 0x0306u},
    {0x0450u, 0x0435u, 0x0300u}, {0x0451u, 0x0435u, 0x0308u}, {0x0453u, 0x0433u, 0x0301u}, {0x0457u, 0x0456u, 0x0308u},
    {0x045Cu, 0x043Au, 0x0301u}, {0x045Du, 0x0438u, 0x0300u}, {0x045Eu, 0x0443u, 0x0306u}, {0x1E00u, 0x0041u, 0x0325u},
    {0x1E01u, 0x0061u, 0x0325u}, {0x1E02u, 0x0042u, 0x0307u}, {0x1E03u, 0x0062u, 0x0307u}, {0x1E04u, 0x0042u, 0x0323u},
    {0x1E05u, 0x0062u, 0x0323u}, {0x1E06u, 0x0042u, 0x0331u}, {0x1E07u, 0x0062u, 0x0331u}, {0x1E08u, 0x00C7u, 0x0301u},
    {0x1E09u, 0x00E7u, 0x0301u}, {0x1E0Au, 0x0044u, 0x0307u}, {0x1E0Bu, 0x0064u, 0x0307u}, {0x1E0Cu, 0x0044u, 0x0323u},
    {0x1E0Du, 0x0064u, 0x0323u}, {0x1E0Eu, 0x0044u, 0x0331u}, {0x1E0Fu, 0x0064u, 0x0331u}, {0x1E10u, 0x0044u, 0x0327u},
    {0x1E11u, 0x0064u, 0x0327u}, {0x1E12u, 0x0044u, 0x032Du}, {0x1E13u, 0x0064u, 0x032Du}, {0x1E14u, 0x0112u, 0x0300u},
    {0x1E15u, 0x0113u, 0x0300u}, {0x1E16u, 0x0112u, 0x0301u}, {0x1E17u, 0x0113u, 0x0301u}, {0x1E18u, 0x0045u, 0x032Du},
    {0x1E19u, 0x0065u, 0x032Du}, {0x1E1Au, 0x0045u, 0x0330u}, {0x1E1Bu, 0x0065u, 0x0330u}, {0x1E1Cu, 0x0228u, 0x0306u},
    {0x1E1Du, 0x0229u, 0x0306u}, {0x1E1Eu, 0x0046u, 0x0307u}, {0x1E1Fu, 0x0066u, 0x0307u}, {0x1E20u, 0x0047u, 0x0304u},
    {0x1E21u, 0x0067u, 0x0304u}, {0x1E22u, 0x0048u, 0x0307u}, {0x1E23u, 0x0068u, 0x0307u}, {0x1E24u, 0x0048u, 0x0323u},
    {0x1E25u, 0x0068u, 0x0323u}, {0x1E26u, 0x0048u, 0x0308u}, {0x1E27u, 0x0068u, 0x0308u}, {0x1E28u, 0x0048u, 0x0327u},
    {0x1E29u, 0x0068u, 0x0327u}, {0x1E2Au, 0x0048u, 0x032Eu}, {0x1E2Bu, 0x0068u, 0x032Eu}, {0x1E2Cu, 0x0049u, 0x0330u},
    {0x1E2Du, 0x0069u, 0x0330u}, {0x1E2Eu, 0x00CFu, 0x0301u}, {0x1E2Fu, 0x00EFu, 0x0301u}, {0x1E30u, 0x004Bu, 0x0301u},
    {0x1E31u, 0x006Bu, 0x0301u}, {0x1E32u, 0x004Bu, 0x0323u}, {0x1E33u, 0x006Bu, 0x0323u}, {0x1E34u, 0x004Bu, 0x0331u},
    {0x1E35u, 0x006Bu, 0x0331u}, {0x1E36u, 0x004Cu, 0x0323u}, {0x1E37u, 0x006Cu, 0x0323u}, {0x1E38u, 0x1E36u, 0x0304u},
    {0x1E39u, 0x1E37u, 0x0304u}, {0x1E3Au, 0x004Cu, 0x0331u}, {0x1E3Bu, 0x006Cu, 0x0331u}, {0x1E3Cu, 0x004Cu, 0x032Du},
    {0x1E3Du, 0x006Cu, 0x032Du}, {0x1E3Eu, 0x004Du, 0x0301u}, {0x1E3Fu, 0x006Du, 0x0301u}, {0x1E40u, 0x004Du, 0x0307u},
    {0x1E41u, 0x006Du, 0x0307u}, {0x1E42u, 0x004Du, 0x0323u}, {0x1E43u, 0x006Du, 0x0323u}, {0x1E44u, 0x004Eu, 0x0307u},
    {0x1E45u, 0x006Eu, 0x0307u}, {0x1E46u, 0x004Eu, 0x0323u}, {0x1E47u, 0x006Eu, 0x0323u}, {0x1E48u, 0x004Eu, 0x0331u},
    {0x1E49u, 0x006Eu, 0x0331u}, {0x1E4Au, 0x004Eu, 0x032Du}, {0x1E4Bu, 0x006Eu, 0x032Du}, {0x1E4Cu, 0x00D5u, 0x0301u},
    {0x1E4Du, 0x00F5u, 0x0301u}, {0x1E4Eu, 0x00D5u, 0x0308u}, {0x1E4Fu, 0x00F5u, 0x0308u}, {0x1E50u, 0x014Cu, 0x0300u},
    {0x1E51u, 0x014Du, 0x0300u}, {0x1E52u, 0x014Cu, 0x0301u}, {0x1E53u, 0x014Du, 0x0301u}, {0x1E54u, 0x0050u, 0x0301u},
    {0x1E55u, 0x0070u, 0x0301u}, {0x1E56u, 0x0050u, 0x0307u}, {0x1E57u, 0x0070u, 0x0307u}, {0x1E58u, 0x0052u, 0x0307u},
    {0x1E59u, 0x0072u, 0x0307u}, {0x1E5Au, 0x0052u, 0x0323u}, {0x1E5Bu, 0x0072u, 0x0323u}, {0x1E5Cu, 0x1E5Au, 0x0304u},
    {0x1E5Du, 0x1E5Bu, 0x0304u}, {0x1E5Eu, 0x0052u, 0x0331u}, {0x1E5Fu, 0x0072u, 0x0331u}, {0x1E60u, 0x0053u, 0x0307u},
    {0x1E61u, 0x0073u, 0x0307u}, {0x1E62u, 0x0053u, 0x0323u}, {0x1E63u, 0x0073u, 0x0323u}, {0x1E64u, 0x015Au, 0x0307u},
    {0x1E65u, 0x015Bu, 0x0307u}, {0x1E66u, 0x0160u, 0x0307u}, {0x1E67u, 0x0161u, 0x0307u}, {0x1E68u, 0x1E62u, 0x0307u},
    {0x1E69u, 0x1E63u, 0x0307u}, {0x1E6Au, 0x0054u, 0x0307u}, {0x1E6Bu, 0x0074u, 0x0307u}, {0x1E6Cu, 0x0054u, 0x0323u},
    {0x1E6Du, 0x0074u, 0x0323u}, {0x1E6Eu, 0x0054u, 0x0331u}, {0x1E6Fu, 0x0074u, 0x0331u}, {0x1E70u, 0x0054u, 0x032Du},
    {0x1E71u, 0x0074u, 0x032Du}, {0x1E72u, 0x0055u, 0x0324u}, {0x1E73u, 0x0075u, 0x0324u}, {0x1E74u, 0x0055u, 0x0330u},
    {0x1E75u, 0x0075u, 0x0330u}, {0x1E76u, 0x0055u, 0x032Du}, {0x1E77u, 0x0075u, 0x032Du}, {0x1E78u, 0x0168u, 0x0301u},
    {0x1E79u, 0x0169u, 0x0301u}, {0x1E7Au, 0x016Au, 0x0308u}, {0x1E7Bu, 0x016Bu, 0x0308u}, {0x1E7Cu, 0x0056u, 0x0303u},
    {0x1E7Du, 0x0076u, 0x0303u}, {0x1E7Eu, 0x0056u, 0x0323u}, {0x1E7Fu, 0x0076u, 0x0323u}, {0x1E80u, 0x0057u, 0x0300u},
    {0x1E81u, 0x0077u, 0x0300u}, {0x1E82u, 0x0057u, 0x0301u}, {0x1E83u, 0x0077u, 0x0301u}, {0x1E84u, 0x0057u, 0x0308u},
    {0x1E85u, 0x0077u, 0x0308u}, {0x1E86u, 0x0057u, 0x0307u}, {0x1E87u, 0x0077u, 0x0307u}, {0x1E88u, 0x0057u, 0x0323u},
    {0x1E89u, 0x0077u, 0x0323u}, {0x1E8Au, 0x0058u, 0x0307u}, {0x1E8Bu, 0x0078u, 0x0307u}, {0x1E8Cu, 0x0058u, 0x0308u},
    {0x1E8Du, 0x0078u, 0x0308u}, {0x1E8Eu, 0x0059u, 0x0307u}, {0x1E8Fu, 0x0079u, 0x0307u}, {0x1E90u, 0x005Au, 0x0302u},
    {0x1E91u, 0x007Au, 0x0302u}, {0x1E92u, 0x005Au, 0x0323u}, {0x1E93u, 0x007Au, 0x0323u}, {0x1E94u, 0x005Au, 0x0331u},
    {0x1E95u, 0x007Au, 0x0331u}, {0x1E96u, 0x0068u, 0x0331u}, {0x1E97u, 0x0074u, 0x0308u}, {0x1E98u, 0x0077u, 0x030Au},
    {0x1E99u, 0x0079u, 0x030Au}, {0x1E9Bu, 0x017Fu, 0x0307u}, {0x1EA0u, 0x0041u, 0x0323u}, {0x1EA1u, 0x0061u, 0x0323u},
    {0x1EA2u, 0x0041u, 0x0309u}, {0x1EA3u, 0x0061u, 0x0309u}, {0x1EA4u, 0x00C2u, 0x0301u}, {0x1EA5u, 0x00E2u, 0x0301u},
    {0x1EA6u, 0x00C2u, 0x0300u}, {0x1EA7u, 0x00E2u, 0x0300u}, {0x1EA8u, 0x00C2u, 0x0309u}, {0x1EA9u, 0x00E2u, 0x0309u},
    {0x1EAAu, 0x00C2u, 0x0303u}, {0x1EABu, 0x00E2u, 0x0303u}, {0x1EACu, 0x1EA0u, 0x0302u}, {0x1EADu, 0x1EA1u, 0x0302u},
    {0x1EAEu, 0x0102u, 0x0301u}, {0x1EAFu, 0x0103u, 0x0301u}, {0x1EB0u, 0x0102u, 0x0300u}, {0x1EB1u, 0x0103u, 0x0300u},
    {0x1EB2u, 0x0102u, 0x0309u}, {0x1EB3u, 0x0103u, 0x0309u}, {0x1EB4u, 0x0102u, 0x0303u}, {0x1EB5u, 0x0103u, 0x0303u},
    {0x1EB6u, 0x1EA0u, 0x0306u}, {0x1EB7u, 0x1EA1u, 0x0306u}, {0x1EB8u, 0x0045u, 0x0323u}, {0x1EB9u, 0x0065u, 0x0323u},
    {0x1EBAu, 0x0045u, 0x0309u}, {0x1EBBu, 0x0065u, 0x0309u}, {0x1EBCu, 0x0045u, 0x0303u}, {0x1EBDu, 0x0065u, 0x0303u},
    {0x1EBEu, 0x00CAu, 0x0301u}, {0x1EBFu, 0x00EAu, 0x0301u}, {0x1EC0u, 0x00CAu, 0x0300u}, {0x1EC1u, 0x00EAu, 0x0300u},
    {0x1EC2u, 0x00CAu, 0x0309u}, {0x1EC3u, 0x00EAu, 0x0309u}, {0x1EC4u, 0x00CAu, 0x0303u}, {0x1EC5u, 0x00EAu, 0x0303u},
    {0x1EC6u, 0x1EB8u, 0x0302u}, {0x1EC7u, 0x1EB9u, 0x0302u}, {0x1EC8u, 0x0049u, 0x0309u}, {0x1EC9u, 0x0069u, 0x0309u},
    {0x1ECAu, 0x0049u, 0x0323u}, {0x1ECBu, 0x0069u, 0x0323u}, {0x1ECCu, 0x004Fu, 0x0323u}, {0x1ECDu, 0x006Fu, 0x0323u},
    {0x1ECEu, 0x004Fu, 0x0309u}, {0x1ECFu, 0x006Fu, 0x0309u}, {0x1ED0u, 0x00D4u, 0x0301u}, {0x1ED1u, 0x00F4u, 0x0301u},
    {0x1ED2u, 0x00D4u, 0x0300u}, {0x1ED3u, 0x00F4u, 0x0300u}, {0x1ED4u, 0x00D4u, 0x0309u}, {0x1ED5u, 0x00F4u, 0x0309u},
    {0x1ED6u, 0x00D4u, 0x0303u}, {0x1ED7u, 0x00F4u, 0x0303u}, {0x1ED8u, 0x1ECCu, 0x0302u}, {0x1ED9u, 0x1ECDu, 0x0302u},
    {0x1EDAu, 0x01A0u, 0x0301u}, {0x1EDBu, 0x01A1u, 0x0301u}, {0x1EDCu, 0x01A0u, 0x0300u}, {0x1EDDu, 0x01A1u, 0x0300u},
    {0x1EDEu, 0x01A0u, 0x0309u}, {0x1EDFu, 0x01A1u, 0x0309u}, {0x1EE0u, 0x01A0u, 0x0303u}, {0x1EE1u, 0x01A1u, 0x0303u},
    {0x1EE2u, 0x01A0u, 0x0323u}, {0x1EE3u, 0x01A1u, 0x0323u}, {0x1EE4u, 0x0055u, 0x0323u}, {0x1EE5u, 0x0075u, 0x0323u},
    {0x1EE6u, 0x0055u, 0x0309u}, {0x1EE7u, 0x0075u, 0x0309u}, {0x1EE8u, 0x01AFu, 0x0301u}, {0x1EE9u, 0x01B0u, 0x0301u},
    {0x1EEAu, 0x01AFu, 0x0300u}, {0x1EEBu, 0x01B0u, 0x0300u}, {0x1EECu, 0x01AFu, 0x0309u}, {0x1EEDu, 0x01B0u, 0x0309u},
    {0x1EEEu, 0x01AFu, 0x0303u}, {0x1EEFu, 0x01B0u, 0x0303u}, {0x1EF0u, 0x01AFu, 0x0323u}, {0x1EF1u, 0x01B0u, 0x0323u},
    {0x1EF2u, 0x0059u, 0x0300u}, {0x1EF3u, 0x0079u, 0x0300u}, {0x1EF4u, 0x0059u, 0x0323u}, {0x1EF5u, 0x0079u, 0x0323u},
    {0x1EF6u, 0x0059u, 0x0309u}, {0x1EF7u, 0x0079u, 0x0309u}, {0x1EF8u, 0x0059u, 0x0303u}, {0x1EF9u, 0x0079u, 0x0303u},
};

const CanonicalDecompEntry *lookup_canonical_decomp(char32_t cp) noexcept {
    if (cp < 0x00C0u || cp > 0x1EFFu) return nullptr;
    const uint16_t target = static_cast<uint16_t>(cp);
    size_t lo = 0, hi = std::size(kCanonicalDecompositions);
    while (lo < hi) {
        const size_t mid = lo + (hi - lo) / 2;
        if (kCanonicalDecompositions[mid].composed < target) {
            lo = mid + 1;
        } else if (kCanonicalDecompositions[mid].composed > target) {
            hi = mid;
        } else {
            return &kCanonicalDecompositions[mid];
        }
    }
    return nullptr;
}

// Appends the recursive canonical NFD decomposition of cp to out (UAX #15 subset).
void decompose_canonical_append(std::vector<char32_t> &out, char32_t cp) {

    // 1. Hangul Syllable algorithmic decomposition (U+AC00..U+D7A3)
    constexpr char32_t kSBase = 0xAC00u;
    constexpr char32_t kLBase = 0x1100u;
    constexpr char32_t kVBase = 0x1161u;
    constexpr char32_t kTBase = 0x11A7u;
    constexpr char32_t kVCount = 21u;
    constexpr char32_t kTCount = 28u;
    constexpr char32_t kNCount = kVCount * kTCount; // 588
    constexpr char32_t kSCount = 19u * kNCount;     // 11172

    if (cp >= kSBase && cp < kSBase + kSCount) {
        const char32_t s_index = cp - kSBase;
        out.push_back(kLBase + s_index / kNCount);
        out.push_back(kVBase + (s_index % kNCount) / kTCount);
        const char32_t t_index = s_index % kTCount;
        if (t_index != 0u) {
            out.push_back(kTBase + t_index);
        }
        return;
    }

    // 2. Japanese Hiragana & Katakana dakuten (U+3099) & handakuten (U+309A)
    if (cp >= 0x304Cu && cp <= 0x30FEu) {
        switch (cp) {
            case 0x3094u: out.push_back(0x3046u); out.push_back(0x3099u); return; // ゔ -> う + ゙
            case 0x30F4u: out.push_back(0x30A6u); out.push_back(0x3099u); return; // ヴ -> ウ + ゙
            case 0x309Eu: out.push_back(0x309Du); out.push_back(0x3099u); return; // ゞ -> ゝ + ゙
            case 0x30FEu: out.push_back(0x30FDu); out.push_back(0x3099u); return; // ヾ -> ヽ + ゙
            case 0x30F7u: out.push_back(0x30EFu); out.push_back(0x3099u); return; // ヷ -> ワ + ゙
            case 0x30F8u: out.push_back(0x30F0u); out.push_back(0x3099u); return; // ヸ -> ヰ + ゙
            case 0x30F9u: out.push_back(0x30F1u); out.push_back(0x3099u); return; // ヹ -> ヱ + ゙
            case 0x30FAu: out.push_back(0x30F2u); out.push_back(0x3099u); return; // ヺ -> ヲ + ゙
            default: break;
        }
        if (cp <= 0x30DDu) {
            const bool is_kata = (cp >= 0x30A0u && cp <= 0x30FFu);
            const char32_t h = is_kata ? (cp - 0x60u) : cp;
            if ((h >= 0x304Cu && h <= 0x3062u && (h % 2u) == 0u) ||
                (h >= 0x3065u && h <= 0x3069u && (h % 2u) == 1u) ||
                h == 0x3070u || h == 0x3073u || h == 0x3076u || h == 0x3079u || h == 0x307Cu) {
                out.push_back(cp - 1u);
                out.push_back(0x3099u);
                return;
            }
            if (h == 0x3071u || h == 0x3074u || h == 0x3077u || h == 0x307Au || h == 0x307Du) {
                out.push_back(cp - 2u);
                out.push_back(0x309Au);
                return;
            }
        }
    }

    // 3. Recursive canonical decomposition for Latin, Greek, Cyrillic, and Latin Extended
    if (const CanonicalDecompEntry *entry = lookup_canonical_decomp(cp); entry != nullptr) {
        decompose_canonical_append(out, static_cast<char32_t>(entry->base));
        out.push_back(static_cast<char32_t>(entry->comb));
        return;
    }

    out.push_back(cp);
}

// Note: Precomposed uppercase entries (including U+0130 İ) are retained for standalone parity;
// in normalize_unicode_name(), Step 1 decomposes them first and Turkish İ is folded via U+0307
// absorption on dotted lowercase 'i' forms in Step 4.
char32_t to_unicode_lower(char32_t cp) noexcept {
    // ASCII
    if (cp >= 'A' && cp <= 'Z') {
        return cp + 0x20u;
    }
    // Latin-1 Supplement
    if ((cp >= 0x00C0u && cp <= 0x00D6u) || (cp >= 0x00D8u && cp <= 0x00DEu)) {
        return cp + 0x20u;
    }
    // Latin Extended-A
    if (cp >= 0x0100u && cp <= 0x017Fu) {
        if (cp == 0x0130u) return 'i';     // İ -> i
        if (cp == 0x0178u) return 0x00FFu; // Ÿ -> ÿ
        if ((cp >= 0x0100u && cp <= 0x012Eu && (cp % 2u) == 0u) ||
            (cp >= 0x0132u && cp <= 0x0136u && (cp % 2u) == 0u) ||
            (cp >= 0x014Au && cp <= 0x0176u && (cp % 2u) == 0u) ||
            (cp >= 0x0139u && cp <= 0x0147u && (cp % 2u) == 1u) ||
            (cp >= 0x0179u && cp <= 0x017Du && (cp % 2u) == 1u)) {
            return cp + 1u;
        }
        return cp;
    }
    // Greek & Coptic
    if (cp == 0x03C2u) return 0x03C3u; // Final sigma ς -> σ
    if ((cp >= 0x0391u && cp <= 0x03A1u) || (cp >= 0x03A3u && cp <= 0x03ABu)) {
        return cp + 0x20u;
    }
    if (cp == 0x0386u) return 0x03ACu;
    if (cp >= 0x0388u && cp <= 0x038Au) return cp + 0x25u;
    if (cp == 0x038Cu) return 0x03CCu;
    if (cp == 0x038Eu || cp == 0x038Fu) return cp + 0x3Fu;
    // Cyrillic
    if (cp >= 0x0410u && cp <= 0x042Fu) {
        return cp + 0x20u;
    }
    if (cp >= 0x0400u && cp <= 0x040Fu) {
        return cp + 0x50u;
    }
    if ((cp >= 0x0460u && cp <= 0x0480u && (cp % 2u) == 0u) ||
        (cp >= 0x048Au && cp <= 0x04BEu && (cp % 2u) == 0u)) {
        return cp + 1u;
    }
    // Latin Extended-B Vietnamese horn uppercase (Ơ -> ơ, Ư -> ư)
    if (cp == 0x01A0u || cp == 0x01AFu || cp == 0x0228u) {
        return cp + 1u;
    }
    // Latin Extended Additional (U+1E00..U+1EFF)
    if (cp >= 0x1E00u && cp <= 0x1EFFu) {
        if (cp == 0x1E9Eu) return 0x00DFu; // ẞ -> ß
        if ((cp <= 0x1E95u && (cp % 2u) == 0u) ||
            (cp >= 0x1EA0u && (cp % 2u) == 0u)) {
            return cp + 1u;
        }
        return cp;
    }
    // Fullwidth Latin uppercase (Ａ-Ｚ -> ａ-ｚ)
    if (cp >= 0xFF21u && cp <= 0xFF3Au) {
        return cp + 0x20u;
    }
    return cp;
}

} // namespace

bool is_unicode_whitespace(char32_t cp) noexcept {
    if (cp >= kRawByteSentinelBase) {
        return false;
    }
    if (cp == 0x20u || (cp >= 0x09u && cp <= 0x0Du)) {
        return true;
    }
    if (cp == 0x0085u || cp == 0x00A0u || cp == 0x1680u ||
        (cp >= 0x2000u && cp <= 0x200Au) ||
        cp == 0x2028u || cp == 0x2029u || cp == 0x202Fu ||
        cp == 0x205Fu || cp == 0x3000u || cp == 0xFEFFu) {
        return true;
    }
    return false;
}

std::string trim_unicode_whitespace(std::string_view raw) {
    size_t pos = 0;
    size_t first_non_ws = raw.size();
    size_t last_non_ws_end = 0;

    while (pos < raw.size()) {
        const size_t cp_start = pos;
        const char32_t cp = decode_utf8_next(raw, pos);
        if (!is_unicode_whitespace(cp)) {
            if (first_non_ws == raw.size()) {
                first_non_ws = cp_start;
            }
            last_non_ws_end = pos;
        }
    }

    if (first_non_ws >= last_non_ws_end) {
        return {};
    }
    return std::string(raw.substr(first_non_ws, last_non_ws_end - first_non_ws));
}

std::string normalize_unicode_name(std::string_view raw) {
    // 1. Decode UTF-8 (stripping embedded NUL and BOM/ZWNBSP U+FEFF, replacing malformed bytes
    //    with U+FFFD for valid-UTF-8 idempotency) & canonical NFD decomposition (UAX #15 subset)
    std::vector<char32_t> cps;
    cps.reserve(raw.size());
    size_t pos = 0;
    while (pos < raw.size()) {
        char32_t cp = decode_utf8_next(raw, pos);
        if (cp == 0u || cp == 0xFEFFu) {
            continue;
        }
        if (cp >= kRawByteSentinelBase) {
            cp = 0xFFFDu;
        }
        decompose_canonical_append(cps, cp);
    }

    // 2. Canonical Combining Class (CCC) stable reordering (UAX #15 subset)
    for (size_t i = 0; i < cps.size();) {
        if (canonical_combining_class(cps[i]) == 0u) {
            ++i;
            continue;
        }
        size_t j = i + 1;
        while (j < cps.size() && canonical_combining_class(cps[j]) > 0u) {
            ++j;
        }
        const size_t run_len = j - i;
        if (run_len <= 16) {
            // Stable insertion sort on [i, j) by CCC ascending for short runs
            for (size_t k = i + 1; k < j; ++k) {
                const char32_t cur = cps[k];
                const uint8_t cur_ccc = canonical_combining_class(cur);
                size_t m = k;
                while (m > i && canonical_combining_class(cps[m - 1]) > cur_ccc) {
                    cps[m] = cps[m - 1];
                    --m;
                }
                cps[m] = cur;
            }
        } else {
            // O(N) 256-bucket stable counting sort for long combining-mark runs
            std::array<size_t, 256> counts{};
            for (size_t k = i; k < j; ++k) {
                ++counts[canonical_combining_class(cps[k])];
            }
            std::array<size_t, 256> offsets{};
            size_t running = 0;
            for (size_t b = 0; b < 256; ++b) {
                offsets[b] = running;
                running += counts[b];
            }
            std::vector<char32_t> sorted(run_len);
            for (size_t k = i; k < j; ++k) {
                const uint8_t ccc = canonical_combining_class(cps[k]);
                sorted[offsets[ccc]++] = cps[k];
            }
            std::copy(sorted.begin(), sorted.end(), cps.begin() + static_cast<std::ptrdiff_t>(i));
        }
        i = j;
    }

    // 3. Unicode case-folding before NFC composition so lowercase-only precomposed
    //    forms (e.g. H+U+0331 -> h+U+0331 -> U+1E96 ẖ, T+U+0308 -> ẗ, W+U+030A -> ẘ,
    //    Y+U+030A -> ẙ) compose identically to their lowercase counterparts and remain
    //    idempotent.
    for (char32_t &cp : cps) {
        cp = to_unicode_lower(cp);
    }

    // 4. Canonical NFC composition (UAX #15 subset)
    std::vector<char32_t> composed;
    composed.reserve(cps.size());
    size_t starter_idx = std::string::npos;
    uint8_t last_ccc = 0u;
    for (char32_t cp : cps) {
        const uint8_t ccc = canonical_combining_class(cp);
        if (starter_idx != std::string::npos && (last_ccc == 0u || last_ccc < ccc)) {
            const char32_t merged = compose_pair(composed[starter_idx], cp);
            if (merged != 0u) {
                composed[starter_idx] = merged;
                continue;
            }
        }
        composed.push_back(cp);
        if (ccc == 0u) {
            starter_idx = composed.size() - 1;
            last_ccc = 0u;
        } else {
            last_ccc = ccc;
        }
    }

    // 5. Trim Unicode whitespace and collapse internal Unicode whitespace to ' '
    std::string out;
    out.reserve(raw.size());
    bool seen_non_ws = false;
    bool pending_space = false;

    for (char32_t cp : composed) {
        if (is_unicode_whitespace(cp)) {
            if (seen_non_ws) {
                pending_space = true;
            }
            continue;
        }
        if (pending_space) {
            out.push_back(' ');
            pending_space = false;
        }
        seen_non_ws = true;
        encode_utf8_append(out, cp);
    }

    return out;
}

} // namespace lyra::utils
