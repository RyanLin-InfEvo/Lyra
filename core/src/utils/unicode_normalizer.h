/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#pragma once

#include <string>
#include <string_view>

namespace lyra::utils {

/// Returns true if the Unicode code point is an ASCII or Unicode whitespace character
/// (including NBSP U+00A0, ideographic space U+3000, U+2000..U+200A, U+2028/U+2029,
/// U+202F, U+205F, U+1680, U+0085, and BOM/ZWNBSP U+FEFF).
bool is_unicode_whitespace(char32_t cp) noexcept;

/// Trims leading and trailing ASCII/Unicode whitespace from a UTF-8 string.
/// Unlike normalize_unicode_name(), this only slices off edge whitespace and returns a
/// substring: internal whitespace, BOM/ZWNBSP (U+FEFF), embedded NUL (\0), and malformed
/// UTF-8 byte sequences are preserved verbatim.
std::string trim_unicode_whitespace(std::string_view raw);

/// Normalizes a UTF-8 artist/alias name for canonical matching using a locked lightweight
/// UAX #15 subset (no ICU dependency, intended to remain aligned with any Dart counterpart):
///   1. Strips embedded NUL (U+0000) and BOM/ZWNBSP (U+FEFF) without inserting spaces,
///      and replaces malformed UTF-8 byte sequences with U+FFFD so output is always valid
///      UTF-8 and strictly idempotent.
///   2. Applies canonical NFD decomposition, CCC reordering, and NFC composition for:
///      Latin-1 Supplement, Latin Extended-A, Latin Extended Additional (U+1E00..U+1EFF),
///      Latin Extended-B Vietnamese/cedilla subset (Ơ/Ư/Ȩ), monotonic Greek (U+0386..U+03CE),
///      Cyrillic subset (U+0400..U+045E), Hiragana/Katakana dakuten/handakuten (U+3099/U+309A),
///      and algorithmic Hangul Jamo (U+AC00..U+D7A3).
///      Excluded: singleton decompositions (e.g. U+212B Å, U+2126 Ω, U+212A K), Romanian
///      Ș/Ț (U+0218..U+021B), and non-Latin/non-Kana combining mark CCC tables (e.g. Arabic,
///      Hebrew, Thai).
///   3. Applies Unicode lowercase case-folding for ASCII, Latin-1 Supplement, Latin Extended-A
///      (including Turkish İ -> i), Latin Extended-B subset (Ơ/Ư/Ȩ; excluding Ș/Ț), Latin
///      Extended Additional (including ẞ -> ß), monotonic Greek (including final sigma ς -> σ),
///      Cyrillic (U+0400..U+042F, U+0460..U+0480, U+048A..U+04BE; excluding U+04C0..U+04FF),
///      and Fullwidth Latin (U+FF21..U+FF3A).
///   4. Trims leading/trailing Unicode whitespace and collapses internal runs of Unicode
///      whitespace to a single ASCII ' '.
std::string normalize_unicode_name(std::string_view raw);

} // namespace lyra::utils
