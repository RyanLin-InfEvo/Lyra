/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "utils/unicode_normalizer.h"

#include <cstdint>
#include <iostream>
#include <string>
#include <string_view>
#include <vector>

using namespace lyra::utils;

namespace {

bool is_valid_utf8(std::string_view s) {
    size_t i = 0;
    while (i < s.size()) {
        const unsigned char b0 = static_cast<unsigned char>(s[i]);
        if (b0 < 0x80u) {
            ++i;
            continue;
        }
        if ((b0 & 0xE0u) == 0xC0u) {
            if (i + 1 >= s.size()) return false;
            const unsigned char b1 = static_cast<unsigned char>(s[i + 1]);
            if ((b1 & 0xC0u) != 0x80u) return false;
            const uint32_t cp = ((static_cast<uint32_t>(b0 & 0x1Fu) << 6) | (b1 & 0x3Fu));
            if (cp < 0x80u) return false;
            i += 2;
        } else if ((b0 & 0xF0u) == 0xE0u) {
            if (i + 2 >= s.size()) return false;
            const unsigned char b1 = static_cast<unsigned char>(s[i + 1]);
            const unsigned char b2 = static_cast<unsigned char>(s[i + 2]);
            if ((b1 & 0xC0u) != 0x80u || (b2 & 0xC0u) != 0x80u) return false;
            const uint32_t cp = ((static_cast<uint32_t>(b0 & 0x0Fu) << 12) |
                                 (static_cast<uint32_t>(b1 & 0x3Fu) << 6) |
                                 (b2 & 0x3Fu));
            if (cp < 0x800u || (cp >= 0xD800u && cp <= 0xDFFFu)) return false;
            i += 3;
        } else if ((b0 & 0xF8u) == 0xF0u) {
            if (i + 3 >= s.size()) return false;
            const unsigned char b1 = static_cast<unsigned char>(s[i + 1]);
            const unsigned char b2 = static_cast<unsigned char>(s[i + 2]);
            const unsigned char b3 = static_cast<unsigned char>(s[i + 3]);
            if ((b1 & 0xC0u) != 0x80u || (b2 & 0xC0u) != 0x80u || (b3 & 0xC0u) != 0x80u) return false;
            const uint32_t cp = ((static_cast<uint32_t>(b0 & 0x07u) << 18) |
                                 (static_cast<uint32_t>(b1 & 0x3Fu) << 12) |
                                 (static_cast<uint32_t>(b2 & 0x3Fu) << 6) |
                                 (b3 & 0x3Fu));
            if (cp < 0x10000u || cp > 0x10FFFFu) return false;
            i += 4;
        } else {
            return false;
        }
    }
    return true;
}

bool expect_eq(std::string_view actual, std::string_view expected, const char *label) {
    if (actual != expected) {
        std::cerr << "[FAIL] " << label << "\n  expected (len=" << expected.size() << "): ";
        for (unsigned char c : expected) {
            std::cerr << std::hex << static_cast<int>(c) << ' ';
        }
        std::cerr << "\n  actual   (len=" << actual.size() << "): ";
        for (unsigned char c : actual) {
            std::cerr << std::hex << static_cast<int>(c) << ' ';
        }
        std::cerr << std::dec << "\n";
        return false;
    }
    return true;
}

bool expect_idempotent_and_valid(std::string_view input, const char *label) {
    const std::string once = normalize_unicode_name(input);
    if (!is_valid_utf8(once)) {
        std::cerr << "[FAIL] " << label << ": output is not valid UTF-8\n";
        return false;
    }
    const std::string twice = normalize_unicode_name(once);
    return expect_eq(twice, once, label);
}

bool test_is_unicode_whitespace() {
    std::cout << "Running test_is_unicode_whitespace..." << std::endl;
    for (char32_t cp : {U' ', U'\t', U'\n', U'\v', U'\f', U'\r',
                        static_cast<char32_t>(0x0085u), static_cast<char32_t>(0x00A0u),
                        static_cast<char32_t>(0x1680u), static_cast<char32_t>(0x2000u),
                        static_cast<char32_t>(0x2005u), static_cast<char32_t>(0x200Au),
                        static_cast<char32_t>(0x2028u), static_cast<char32_t>(0x2029u),
                        static_cast<char32_t>(0x202Fu), static_cast<char32_t>(0x205Fu),
                        static_cast<char32_t>(0x3000u), static_cast<char32_t>(0xFEFFu)}) {
        if (!is_unicode_whitespace(cp)) {
            std::cerr << "[FAIL] Expected whitespace for U+" << std::hex << static_cast<uint32_t>(cp) << std::dec << "\n";
            return false;
        }
    }
    for (char32_t cp : {static_cast<char32_t>(0x0000u), U'A', U'0',
                        static_cast<char32_t>(0x00E9u), static_cast<char32_t>(0x200Bu),
                        static_cast<char32_t>(0x3042u), static_cast<char32_t>(0x110000u),
                        static_cast<char32_t>(0x110020u)}) {
        if (is_unicode_whitespace(cp)) {
            std::cerr << "[FAIL] Expected non-whitespace for U+" << std::hex << static_cast<uint32_t>(cp) << std::dec << "\n";
            return false;
        }
    }
    return true;
}

bool test_trim_unicode_whitespace() {
    std::cout << "Running test_trim_unicode_whitespace..." << std::endl;
    bool ok = true;
    ok &= expect_eq(trim_unicode_whitespace(""), "", "trim_empty");
    ok &= expect_eq(trim_unicode_whitespace(" \t\r\n\xC2\xA0\xE3\x80\x80\xEF\xBB\xBF"), "", "trim_all_ws");
    ok &= expect_eq(trim_unicode_whitespace("\xEF\xBB\xBF\xE3\x80\x80Yoasobi\xC2\xA0\n"), "Yoasobi", "trim_edges");
    ok &= expect_eq(trim_unicode_whitespace("  A\xE3\x80\x80"
                                            "B  "),
                    "A\xE3\x80\x80"
                    "B",
                    "trim_preserves_internal_ws");
    ok &= expect_eq(trim_unicode_whitespace("  \xFF\xFE  "), "\xFF\xFE", "trim_preserves_malformed_bytes");
    ok &= expect_eq(trim_unicode_whitespace(std::string("\0A\0", 3)), std::string("\0A\0", 3), "trim_preserves_embedded_nul");
    ok &= expect_eq(trim_unicode_whitespace("\xE3\x80"), "\xE3\x80", "trim_preserves_truncated_u3000_prefix");
    ok &= expect_eq(trim_unicode_whitespace("  \xF0\x9F\x8E\xB5\xF0\xA0\xAE\xB7  "),
                    "\xF0\x9F\x8E\xB5\xF0\xA0\xAE\xB7", "trim_valid_4byte_astral");
    return ok;
}

bool test_normalize_ascii_whitespace_and_bom() {
    std::cout << "Running test_normalize_ascii_whitespace_and_bom..." << std::endl;
    bool ok = true;
    ok &= expect_eq(normalize_unicode_name(""), "", "norm_empty");
    ok &= expect_eq(normalize_unicode_name("   \xC2\xA0\xE3\x80\x80  "), "", "norm_ws_only");
    ok &= expect_eq(normalize_unicode_name("  Hello\t\xC2\xA0\xE3\x80\x80World  "), "hello world", "norm_collapse_ws");

    // Embedded NUL stripping
    const std::string with_nul("A\0B", 3);
    ok &= expect_eq(normalize_unicode_name(with_nul), "ab", "norm_strip_nul");
    const std::string only_nul("\0\0", 2);
    ok &= expect_eq(normalize_unicode_name(only_nul), "", "norm_only_nul");

    // Regression: U+FEFF (BOM/ZWNBSP) must be ignored without inserting internal whitespace
    ok &= expect_eq(normalize_unicode_name("Yo\xEF\xBB\xBF"
                                           "asobi"),
                    "yoasobi", "norm_internal_bom_no_space");
    ok &= expect_eq(normalize_unicode_name("\xEF\xBB\xBF  Yoasobi \xEF\xBB\xBF"), "yoasobi", "norm_edge_bom");
    ok &= expect_eq(normalize_unicode_name("Yo \xEF\xBB\xBF asobi"), "yo asobi", "norm_bom_between_spaces");
    // BOM between base and combining mark must still compose idempotently
    ok &= expect_eq(normalize_unicode_name("e\xEF\xBB\xBF\xCC\x81"), "\xC3\xA9", "norm_bom_between_base_and_comb");
    ok &= expect_idempotent_and_valid("e\xEF\xBB\xBF\xCC\x81", "idempotent_bom_between_base_and_comb");
    return ok;
}

bool test_normalize_latin_turkish_greek_cyrillic_fullwidth() {
    std::cout << "Running test_normalize_latin_turkish_greek_cyrillic_fullwidth..." << std::endl;
    bool ok = true;

    // Latin-1 / Ext-A NFC vs NFD equivalence
    ok &= expect_eq(normalize_unicode_name("Caf\xC3\xA9"), normalize_unicode_name("Cafe\xCC\x81"), "latin_cafe_nfc_nfd");
    ok &= expect_eq(normalize_unicode_name("CAF\xC3\x89"), "caf\xC3\xA9", "latin_cafe_upper");
    ok &= expect_eq(normalize_unicode_name("A\xCC\x8A"), "\xC3\xA5", "latin_a_ring");
    ok &= expect_eq(normalize_unicode_name("C\xCC\xA7"), "\xC3\xA7", "latin_c_cedilla");
    ok &= expect_eq(normalize_unicode_name("N\xCC\x83"), "\xC3\xB1", "latin_n_tilde");

    // Vietnamese / Latin Extended Additional multi-diacritic canonical equivalence
    // ệ (U+1EC7) = \xE1\xBB\x87
    ok &= expect_eq(normalize_unicode_name("\xE1\xBB\x86"), "\xE1\xBB\x87", "viet_upper_ecirc_dotbelow");
    ok &= expect_eq(normalize_unicode_name("E\xCC\x82\xCC\xA3"), "\xE1\xBB\x87", "viet_nfd_circ_then_dotbelow");
    ok &= expect_eq(normalize_unicode_name("E\xCC\xA3\xCC\x82"), "\xE1\xBB\x87", "viet_nfd_dotbelow_then_circ");
    ok &= expect_eq(normalize_unicode_name("\xC3\x8A\xCC\xA3"), "\xE1\xBB\x87", "viet_mixed_ecirc_dotbelow");
    ok &= expect_eq(normalize_unicode_name("\xE1\xBA\xB8\xCC\x82"), "\xE1\xBB\x87", "viet_mixed_edotbelow_circ");
    // Ơ/Ư horn + tone mark: Ờ (U+1EDC) -> ờ (U+1EDD)
    ok &= expect_eq(normalize_unicode_name("\xE1\xBB\x9C"), "\xE1\xBB\x9D", "viet_o_horn_grave");
    ok &= expect_eq(normalize_unicode_name("O\xCC\x9B\xCC\x80"), "\xE1\xBB\x9D", "viet_o_horn_grave_nfd");
    // German capital sharp S (ẞ U+1E9E -> ß U+00DF)
    ok &= expect_eq(normalize_unicode_name("\xE1\xBA\x9E"), "\xC3\x9F", "german_capital_sharp_s");

    // Lowercase-only precomposed forms (H+U+0331 -> ẖ U+1E96, T+U+0308 -> ẗ U+1E97, W+U+030A -> ẘ U+1E98, Y+U+030A -> ẙ U+1E99)
    ok &= expect_eq(normalize_unicode_name("H\xCC\xB1"), "\xE1\xBA\x96", "lowercase_only_h_line_below");
    ok &= expect_eq(normalize_unicode_name("T\xCC\x88"), "\xE1\xBA\x97", "lowercase_only_t_diaeresis");
    ok &= expect_eq(normalize_unicode_name("W\xCC\x8A"), "\xE1\xBA\x98", "lowercase_only_w_ring");
    ok &= expect_eq(normalize_unicode_name("Y\xCC\x8A"), "\xE1\xBA\x99", "lowercase_only_y_ring");

    // Regression: Turkish İ (U+0130) alone and with low-CCC combining marks must NOT leave trailing U+0307
    ok &= expect_eq(normalize_unicode_name("\xC4\xB0"), "i", "turkish_dotted_I_plain");
    // İ + U+0323 (COMBINING DOT BELOW, CCC 220) -> ị (U+1ECB = \xE1\xBB\x8B)
    ok &= expect_eq(normalize_unicode_name("\xC4\xB0\xCC\xA3"), "\xE1\xBB\x8B", "turkish_dotted_I_dot_below");
    ok &= expect_eq(normalize_unicode_name("I\xCC\x87\xCC\xA3"), "\xE1\xBB\x8B", "turkish_nfd_I_dotabove_dotbelow");
    ok &= expect_eq(normalize_unicode_name("I\xCC\xA3\xCC\x87"), "\xE1\xBB\x8B", "turkish_nfd_I_dotbelow_dotabove");
    // İ + U+0328 (COMBINING OGONEK, CCC 202) -> į (U+012F = \xC4\xAF)
    ok &= expect_eq(normalize_unicode_name("\xC4\xB0\xCC\xA8"), "\xC4\xAF", "turkish_dotted_I_ogonek");
    // İ + U+0330 (COMBINING TILDE BELOW, CCC 220) -> ḭ (U+1E2D = \xE1\xB8\xAD)
    ok &= expect_eq(normalize_unicode_name("\xC4\xB0\xCC\xB0"), "\xE1\xB8\xAD", "turkish_dotted_I_tilde_below");
    // İ + U+0327 (COMBINING CEDILLA, CCC 202, non-composing with i) -> i + U+0327 (no trailing U+0307)
    ok &= expect_eq(normalize_unicode_name("\xC4\xB0\xCC\xA7"), "i\xCC\xA7", "turkish_dotted_I_cedilla");
    // İ + U+0301 (COMBINING ACUTE, CCC 230) -> í (U+00ED = \xC3\xAD)
    ok &= expect_eq(normalize_unicode_name("\xC4\xB0\xCC\x81"), "\xC3\xAD", "turkish_dotted_I_acute");

    // Greek & Coptic: tonos, final sigma, dialytika + tonos
    // Ὀ/Ό: Ό (U+038C) -> ό (U+03CC = \xCF\x8C); final sigma ς (U+03C2) -> σ (U+03C3 = \xCF\x83)
    ok &= expect_eq(normalize_unicode_name("\xCE\x8C\xCF\x82"), "\xCF\x8C\xCF\x83", "greek_omicron_tonos_final_sigma");
    ok &= expect_eq(normalize_unicode_name("\xCE\x9F\xCC\x81"), "\xCF\x8C", "greek_omicron_nfd_tonos");
    // Ϊ (U+03AA) + tonos (U+0301) -> ΐ (U+0390 = \xCE\x90) via lowercasing Ϊ -> ϊ then composing with U+0301
    ok &= expect_eq(normalize_unicode_name("\xCE\xAA\xCC\x81"), "\xCE\x90", "greek_iota_dialytika_tonos");
    // Ϋ (U+03AB) + tonos (U+0301) -> ΰ (U+03B0 = \xCE\xB0)
    ok &= expect_eq(normalize_unicode_name("\xCE\xAB\xCC\x81"), "\xCE\xB0", "greek_upsilon_dialytika_tonos");
    ok &= expect_eq(normalize_unicode_name("\xCE\x99\xCC\x88\xCC\x81"), "\xCE\x90", "greek_iota_nfd_dialytika_tonos");

    // Cyrillic
    // Ё (U+0401) == Е (U+0415) + U+0308 -> ё (U+0451 = \xD1\x91)
    ok &= expect_eq(normalize_unicode_name("\xD0\x81"), "\xD1\x91", "cyrillic_yo_nfc");
    ok &= expect_eq(normalize_unicode_name("\xD0\x95\xCC\x88"), "\xD1\x91", "cyrillic_yo_nfd");
    // Й (U+0419) == И (U+0418) + U+0306 -> й (U+0439 = \xD0\xB9)
    ok &= expect_eq(normalize_unicode_name("\xD0\x98\xCC\x86"), "\xD0\xB9", "cyrillic_short_i_nfd");
    // Ѐ (U+0400) == Е + U+0300 -> ѐ (U+0450 = \xD1\x90)
    ok &= expect_eq(normalize_unicode_name("\xD0\x95\xCC\x80"), "\xD1\x90", "cyrillic_ie_grave_nfd");
    // Ї (U+0407) == І (U+0406) + U+0308 -> ї (U+0457 = \xD1\x97)
    ok &= expect_eq(normalize_unicode_name("\xD0\x86\xCC\x88"), "\xD1\x97", "cyrillic_yi_nfd");

    // Fullwidth Latin uppercase (ＡＢＣ -> ａｂｃ)
    ok &= expect_eq(normalize_unicode_name("\xEF\xBC\xA1\xEF\xBC\xA2\xEF\xBC\xA3"),
                    "\xEF\xBD\x81\xEF\xBD\x82\xEF\xBD\x83",
                    "fullwidth_latin_lower");

    // Extended Latin-Ext-B (Ȩ U+0228 -> ȩ U+0229) and extended Cyrillic (U+0460, U+048A, U+04BE)
    ok &= expect_eq(normalize_unicode_name("\xC8\xA8"), "\xC8\xA9", "latin_ext_b_e_cedilla");
    ok &= expect_eq(normalize_unicode_name("\xD1\xA0\xD2\x8A\xD2\xBE"),
                    "\xD1\xA1\xD2\x8B\xD2\xBF", "cyrillic_extended_upper_bounds");

    // Documented locked exclusions remain untouched (no singleton decomposition, no Romanian Ș, no Cyrillic > U+04BE)
    ok &= expect_eq(normalize_unicode_name("\xE2\x84\xAB"), "\xE2\x84\xAB", "excluded_singleton_angstrom");
    ok &= expect_eq(normalize_unicode_name("\xC8\x98"), "\xC8\x98", "excluded_romanian_S_comma");
    ok &= expect_eq(normalize_unicode_name("\xD3\x81"), "\xD3\x81", "excluded_cyrillic_above_04be");

    // Valid 4-byte UTF-8 (astral plane: U+1F3B5 🎵, U+20BB7 𠮷, U+10000, U+10FFFF)
    const std::string astral = "\xF0\x9F\x8E\xB5\xF0\xA0\xAE\xB7\xF0\x90\x80\x80\xF4\x8F\xBF\xBF";
    ok &= expect_eq(normalize_unicode_name("  " + astral + "  "), astral, "valid_4byte_astral_roundtrip");
    ok &= expect_idempotent_and_valid(astral, "valid_4byte_astral_idempotent");

    return ok;
}

bool test_normalize_hangul_and_kana() {
    std::cout << "Running test_normalize_hangul_and_kana..." << std::endl;
    bool ok = true;

    // Hangul LV: U+1100 (ᄀ) + U+1161 (ᅡ) -> U+AC00 (가 = \xEA\xB0\x80)
    ok &= expect_eq(normalize_unicode_name("\xE1\x84\x80\xE1\x85\xA1"), "\xEA\xB0\x80", "hangul_lv_compose");
    // Hangul LVT: U+1100 + U+1161 + U+11A8 (ᆨ) -> U+AC01 (각 = \xEA\xB0\x81)
    ok &= expect_eq(normalize_unicode_name("\xE1\x84\x80\xE1\x85\xA1\xE1\x86\xA8"), "\xEA\xB0\x81", "hangul_lvt_compose");
    // Hangul multi-syllable NFC == NFD (한글: U+D55C U+AE00)
    const std::string hangul_nfc = "\xED\x95\x9C\xEA\xB8\x80";
    const std::string hangul_nfd = "\xE1\x84\x92\xE1\x85\xA1\xE1\x86\xAB\xE1\x84\x80\xE1\x85\xB3\xE1\x86\xAF";
    ok &= expect_eq(normalize_unicode_name(hangul_nfd), hangul_nfc, "hangul_hangeul_nfd_to_nfc");
    ok &= expect_eq(normalize_unicode_name(hangul_nfc), hangul_nfc, "hangul_hangeul_nfc_stable");
    // Hangul LVT + T must NOT double-compose (각 + ᆨ stays 각 + ᆨ)
    ok &= expect_eq(normalize_unicode_name("\xEA\xB0\x81\xE1\x86\xA8"),
                    "\xEA\xB0\x81\xE1\x86\xA8", "hangul_lvt_plus_t_unmerged");
    // Hangul L + combining mark + V must NOT compose across intervening mark
    ok &= expect_eq(normalize_unicode_name("\xE1\x84\x80\xCC\x81\xE1\x85\xA1"),
                    "\xE1\x84\x80\xCC\x81\xE1\x85\xA1", "hangul_l_mark_v_blocked");

    // Hiragana dakuten (U+3099 = \xE3\x82\x99) & handakuten (U+309A = \xE3\x82\x9A)
    // か (U+304B) + ゙ -> が (U+304C = \xE3\x81\x8C)
    ok &= expect_eq(normalize_unicode_name("\xE3\x81\x8B\xE3\x82\x99"), "\xE3\x81\x8C", "hiragana_ga");
    // は (U+306F) + ゚ -> ぱ (U+3071 = \xE3\x81\xB1)
    ok &= expect_eq(normalize_unicode_name("\xE3\x81\xAF\xE3\x82\x9A"), "\xE3\x81\xB1", "hiragana_pa");
    // う (U+3046) + ゙ -> ゔ (U+3094 = \xE3\x82\x94)
    ok &= expect_eq(normalize_unicode_name("\xE3\x81\x86\xE3\x82\x99"), "\xE3\x82\x94", "hiragana_vu");
    // ゝ (U+309D) + ゙ -> ゞ (U+309E = \xE3\x82\x9E)
    ok &= expect_eq(normalize_unicode_name("\xE3\x82\x9D\xE3\x82\x99"), "\xE3\x82\x9E", "hiragana_iteration_voiced");

    // Katakana dakuten & handakuten
    // カ (U+30AB) + ゙ -> ガ (U+30AC = \xE3\x82\xAC)
    ok &= expect_eq(normalize_unicode_name("\xE3\x82\xAB\xE3\x82\x99"), "\xE3\x82\xAC", "katakana_ga");
    // ハ (U+30CF) + ゚ -> パ (U+30D1 = \xE3\x83\x91)
    ok &= expect_eq(normalize_unicode_name("\xE3\x83\x8F\xE3\x82\x9A"), "\xE3\x83\x91", "katakana_pa");
    // ウ (U+30A6) + ゙ -> ヴ (U+30F4 = \xE3\x83\xB4)
    ok &= expect_eq(normalize_unicode_name("\xE3\x82\xA6\xE3\x82\x99"), "\xE3\x83\xB4", "katakana_vu");
    // ワ (U+30EF) + ゙ -> ヷ (U+30F7 = \xE3\x83\xB7)
    ok &= expect_eq(normalize_unicode_name("\xE3\x83\xAF\xE3\x82\x99"), "\xE3\x83\xB7", "katakana_va");
    // Non-composing kana: あ (U+3042) + ゙ remains unchanged
    ok &= expect_eq(normalize_unicode_name("\xE3\x81\x82\xE3\x82\x99"), "\xE3\x81\x82\xE3\x82\x99", "hiragana_a_dakuten_uncomposed");

    return ok;
}

bool test_ccc_reordering_short_and_counting_sort() {
    std::cout << "Running test_ccc_reordering_short_and_counting_sort..." << std::endl;
    bool ok = true;

    // Short run (run_len <= 16): insertion sort branch
    // Base 'x' (does not compose with these marks):
    // U+0300 (CCC 230), U+0323 (CCC 220), U+0327 (CCC 202), U+0334 (CCC 1), U+0301 (CCC 230)
    // Expected sorted order: U+0334 (1), U+0327 (202), U+0323 (220), U+0300 (230), U+0301 (230)
    const std::string short_in = "x\xCC\x80\xCC\xA3\xCC\xA7\xCC\xB4\xCC\x81";
    const std::string short_expected = "x\xCC\xB4\xCC\xA7\xCC\xA3\xCC\x80\xCC\x81";
    ok &= expect_eq(normalize_unicode_name(short_in), short_expected, "ccc_short_run_stable");
    // UAX #15 blocking: intervening non-composing CCC-230 mark (U+030D) blocks composition of a + U+0301
    ok &= expect_eq(normalize_unicode_name("a\xCC\x8D\xCC\x81"),
                    "a\xCC\x8D\xCC\x81", "uax15_same_ccc_blocks_composition");

    // Long run (run_len = 24 > 16): exercises the 256-bucket counting sort branch AND verifies stability!
    // Interleave distinct marks with CCC 230 (U+0300, U+0301, U+0302, U+0303, U+0304, U+0306),
    // CCC 220 (U+0323, U+0324, U+0325, U+0326, U+0329, U+032A),
    // CCC 202 (U+0327, U+0328, U+0321, U+0322, U+0327, U+0328),
    // and CCC 1 (U+0334, U+0335, U+0336, U+0337, U+0338, U+0334).
    const std::vector<std::string> ccc230 = {"\xCC\x80", "\xCC\x81", "\xCC\x82", "\xCC\x83", "\xCC\x84", "\xCC\x86"};
    const std::vector<std::string> ccc220 = {"\xCC\xA3", "\xCC\xA4", "\xCC\xA5", "\xCC\xA6", "\xCC\xA9", "\xCC\xAA"};
    const std::vector<std::string> ccc202 = {"\xCC\xA7", "\xCC\xA8", "\xCC\xA1", "\xCC\xA2", "\xCC\xA7", "\xCC\xA8"};
    const std::vector<std::string> ccc1 = {"\xCC\xB4", "\xCC\xB5", "\xCC\xB6", "\xCC\xB7", "\xCC\xB8", "\xCC\xB4"};

    std::string long_in = "x";
    for (size_t i = 0; i < 6; ++i) {
        long_in += ccc230[i];
        long_in += ccc220[i];
        long_in += ccc202[i];
        long_in += ccc1[i];
    }
    std::string long_expected = "x";
    for (const auto &m : ccc1)
        long_expected += m;
    for (const auto &m : ccc202)
        long_expected += m;
    for (const auto &m : ccc220)
        long_expected += m;
    for (const auto &m : ccc230)
        long_expected += m;

    ok &= expect_eq(normalize_unicode_name(long_in), long_expected, "ccc_long_run_counting_sort_stable");
    ok &= expect_idempotent_and_valid(long_in, "ccc_long_run_idempotent");

    // Threshold boundary runs: run_len == 16 (insertion sort upper bound) and run_len == 17 (counting sort lower bound)
    auto check_boundary_run = [&](size_t run_len, const char *label, const char *idem_label) {
        std::vector<std::string> b1, b202, b220, b230;
        std::string in = "x";
        for (size_t i = 0; i < run_len; ++i) {
            const size_t idx = i / 4;
            switch (i % 4) {
                case 0:
                    in += ccc230[idx];
                    b230.push_back(ccc230[idx]);
                    break;
                case 1:
                    in += ccc220[idx];
                    b220.push_back(ccc220[idx]);
                    break;
                case 2:
                    in += ccc202[idx];
                    b202.push_back(ccc202[idx]);
                    break;
                default:
                    in += ccc1[idx];
                    b1.push_back(ccc1[idx]);
                    break;
            }
        }
        std::string expected = "x";
        for (const auto &m : b1)
            expected += m;
        for (const auto &m : b202)
            expected += m;
        for (const auto &m : b220)
            expected += m;
        for (const auto &m : b230)
            expected += m;
        ok &= expect_eq(normalize_unicode_name(in), expected, label);
        ok &= expect_idempotent_and_valid(in, idem_label);
    };
    check_boundary_run(16, "ccc_boundary_16_insertion_sort_stable", "ccc_boundary_16_idempotent");
    check_boundary_run(17, "ccc_boundary_17_counting_sort_stable", "ccc_boundary_17_idempotent");

    return ok;
}

bool test_malformed_utf8_and_idempotency() {
    std::cout << "Running test_malformed_utf8_and_idempotency..." << std::endl;
    bool ok = true;

    // U+FFFD in UTF-8 is "\xEF\xBF\xBD"
    const std::string fffd = "\xEF\xBF\xBD";

    // Regression: malformed UTF-8 split across NUL must NOT recombine into valid UTF-8 (NBSP or É)
    const std::string split_nbsp("\xC2\x00\xA0", 3);
    ok &= expect_eq(normalize_unicode_name(split_nbsp), fffd + fffd, "malformed_utf8_across_nul_nbsp");
    ok &= expect_idempotent_and_valid(split_nbsp, "idempotent_across_nul_nbsp");

    const std::string split_eacute("\xC3\x00\x89", 3);
    ok &= expect_eq(normalize_unicode_name(split_eacute), fffd + fffd, "malformed_utf8_across_nul_eacute");
    ok &= expect_idempotent_and_valid(split_eacute, "idempotent_across_nul_eacute");

    // Regression: malformed UTF-8 split across U+FEFF BOM must NOT recombine into NBSP
    const std::string split_bom_nbsp = std::string("\xC2") + "\xEF\xBB\xBF" + "\xA0";
    ok &= expect_eq(normalize_unicode_name(split_bom_nbsp), fffd + fffd, "malformed_utf8_across_bom_nbsp");
    ok &= expect_idempotent_and_valid(split_bom_nbsp, "idempotent_across_bom_nbsp");

    // Other malformed UTF-8 forms: verify exact U+FFFD replacement & preservation of valid neighbors
    struct MalformedCase {
        const char *label;
        std::string input;
        std::string expected;
    };
    const std::vector<MalformedCase> malformed_cases = {
        {"lone_cont_80", "\x80", fffd},
        {"lone_cont_BF", "\xBF", fffd},
        {"truncated_2byte", "a\xC3", "a" + fffd},
        {"truncated_3byte", "a\xE0\xA4", "a" + fffd + fffd},
        {"truncated_4byte", "a\xF0\x9F\x98", "a" + fffd + fffd + fffd},
        {"overlong_2byte_slash", "\xC0\xAF", fffd + fffd},
        {"overlong_3byte_slash", "\xE0\x80\xAF", fffd + fffd + fffd},
        {"utf8_surrogate_D800", "\xED\xA0\x80", fffd + fffd + fffd},
        {"above_10FFFF", "\xF4\x90\x80\x80", fffd + fffd + fffd + fffd},
        {"invalid_lead_FE_FF", "\xFE\xFF", fffd + fffd},
    };
    for (const auto &mc : malformed_cases) {
        ok &= expect_eq(normalize_unicode_name(mc.input), mc.expected, mc.label);
        ok &= expect_idempotent_and_valid(mc.input, mc.label);
    }

    // Broad idempotency check across scripts & edge cases
    const std::vector<std::string> corpus = {
        "",
        "  YOASOBI  ",
        "Yo\xEF\xBB\xBF"
        "asobi",
        "Caf\xC3\xA9",
        "Cafe\xCC\x81",
        "\xC4\xB0\xCC\xA3",
        "\xE1\xBB\x86",
        "\xCE\xAA\xCC\x81",
        "\xD0\x95\xCC\x88",
        "\xE1\x84\x92\xE1\x85\xA1\xE1\x86\xAB\xE1\x84\x80\xE1\x85\xB3\xE1\x86\xAF",
        "\xE3\x82\xAB\xE3\x82\x99\xE3\x83\x8F\xE3\x82\x9A",
        "\xEF\xBC\xA1\xEF\xBC\xA2\xEF\xBC\xA3",
    };
    for (size_t i = 0; i < corpus.size(); ++i) {
        ok &= expect_idempotent_and_valid(corpus[i], "corpus_idempotent");
    }

    return ok;
}

} // namespace

int main() {
    bool success = true;
    if (!test_is_unicode_whitespace()) success = false;
    if (!test_trim_unicode_whitespace()) success = false;
    if (!test_normalize_ascii_whitespace_and_bom()) success = false;
    if (!test_normalize_latin_turkish_greek_cyrillic_fullwidth()) success = false;
    if (!test_normalize_hangul_and_kana()) success = false;
    if (!test_ccc_reordering_short_and_counting_sort()) success = false;
    if (!test_malformed_utf8_and_idempotency()) success = false;

    if (!success) {
        std::cerr << "SOME TESTS FAILED" << std::endl;
        return 1;
    }
    std::cout << "ALL_TESTS_PASSED" << std::endl;
    return 0;
}
