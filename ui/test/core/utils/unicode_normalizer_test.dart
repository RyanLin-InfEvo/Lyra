// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/utils/unicode_normalizer.dart';

void main() {
  group('isUnicodeWhitespace', () {
    test('recognizes ASCII and Unicode whitespace codepoints', () {
      const whitespaceCps = <int>[
        0x0009, // TAB
        0x000A, // LF
        0x000B, // VT
        0x000C, // FF
        0x000D, // CR
        0x0020, // SPACE
        0x0085, // NEL
        0x00A0, // NBSP
        0x1680, // OGHAM SPACE MARK
        0x2000,
        0x2001,
        0x2002,
        0x2003,
        0x2004,
        0x2005,
        0x2006,
        0x2007,
        0x2008,
        0x2009,
        0x200A,
        0x2028, // LINE SEPARATOR
        0x2029, // PARAGRAPH SEPARATOR
        0x202F, // NARROW NO-BREAK SPACE
        0x205F, // MEDIUM MATHEMATICAL SPACE
        0x3000, // IDEOGRAPHIC SPACE
        0xFEFF, // BOM / ZWNBSP
      ];
      for (final cp in whitespaceCps) {
        expect(
          isUnicodeWhitespace(cp),
          isTrue,
          reason:
              'Expected U+${cp.toRadixString(16).toUpperCase()} to be whitespace',
        );
      }
    });

    test(
      'rejects non-whitespace controls, zero-width space, surrogates, and out-of-range values',
      () {
        const nonWhitespaceCps = <int>[
          -1, // negative out-of-range
          0x0000, // NUL
          0x0008, // BS
          0x000E, // SO
          0x001F, // US
          0x0041, // 'A'
          0x200B, // ZERO WIDTH SPACE (not in C++ whitespace set)
          0x3042, // 'あ'
          0xD800, // UTF-16 surrogate
          0x110000, // above max Unicode scalar value
        ];
        for (final cp in nonWhitespaceCps) {
          expect(
            isUnicodeWhitespace(cp),
            isFalse,
            reason:
                'Expected codepoint $cp (0x${cp.toRadixString(16).toUpperCase()}) not to be whitespace',
          );
        }
      },
    );
  });

  group('trimUnicodeWhitespace', () {
    test(
      'trims edge ASCII and Unicode whitespace while preserving interior',
      () {
        expect(trimUnicodeWhitespace(''), '');
        expect(trimUnicodeWhitespace(' \t\n\r\u00A0\u3000\uFEFF '), '');
        expect(
          trimUnicodeWhitespace('\uFEFF\u3000Yoasobi\u00A0\u2009'),
          'Yoasobi',
        );
        expect(
          trimUnicodeWhitespace('\u00A0米津\u3000\u00A0玄師\u2009'),
          '米津\u3000\u00A0玄師',
        );
      },
    );

    test(
      'preserves embedded NUL, internal BOM, supplementary plane, and lone surrogates',
      () {
        expect(trimUnicodeWhitespace('a\x00b'), 'a\x00b');
        expect(trimUnicodeWhitespace('\x00'), '\x00');
        expect(trimUnicodeWhitespace('\uFEFFa\uFEFFb\uFEFF'), 'a\uFEFFb');
        expect(
          trimUnicodeWhitespace(' \u{1F600} \u{20000} '),
          '\u{1F600} \u{20000}',
        );
        expect(trimUnicodeWhitespace(' \uD800 '), '\uD800');
      },
    );
  });

  group('normalizeArtistName shared golden vectors', () {
    File resolveGoldenFixture() {
      const relativeFixture =
          'core/tests/fixtures/artist_governance_golden_vectors.json';
      var dir = Directory.current.absolute;
      for (var depth = 0; depth < 6; depth++) {
        final candidate = File('${dir.path}/$relativeFixture');
        if (candidate.existsSync()) return candidate;
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
      return File('../$relativeFixture');
    }

    test(
      'matches every vector in core/tests/fixtures/artist_governance_golden_vectors.json',
      () {
        final fixtureFile = resolveGoldenFixture();
        expect(
          fixtureFile.existsSync(),
          isTrue,
          reason:
              'Shared golden vector fixture must exist at ${fixtureFile.path}',
        );

        final decoded =
            jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
        final vectors = decoded['normalize_artist_name'] as List<dynamic>;
        expect(vectors, isNotEmpty);

        for (final entry in vectors) {
          final map = entry as Map<String, dynamic>;
          final label = map['label'] as String;
          final input = map['input'] as String;
          final expected = map['expected'] as String;
          final actual = normalizeArtistName(input);
          expect(actual, expected, reason: 'Golden vector "$label" mismatch');
          expect(
            normalizeArtistName(actual),
            actual,
            reason: 'Golden vector "$label" must be idempotent',
          );
        }
      },
    );
  });

  group('normalizeArtistName C++ parity regressions', () {
    test('strips internal U+FEFF (BOM/ZWNBSP) without inserting space', () {
      expect(normalizeArtistName('Yo\uFEFFasobi'), 'yoasobi');
      expect(normalizeArtistName('a\uFEFFb'), 'ab');
      expect(normalizeArtistName('a\uFEFF\uFEFFb'), 'ab');
      expect(normalizeArtistName('\uFEFFa\uFEFFb\uFEFF'), 'ab');
      // Canonical composition must proceed across stripped BOM
      expect(normalizeArtistName('e\uFEFF\u0301'), '\u00E9');
      expect(normalizeArtistName('a\uFEFF\u0301'), '\u00E1');
      expect(normalizeArtistName('\u1100\uFEFF\u1161'), '\uAC00');
      expect(normalizeArtistName('\u304B\uFEFF\u3099'), '\u304C');
    });

    test(
      'absorbs redundant U+0307 on dotted lowercase i forms (0x012F, 0x1E2D, 0x1ECB)',
      () {
        // i + dot below (U+1ECB)
        for (final input in const <String>[
          '\u0130\u0323',
          'I\u0307\u0323',
          'I\u0323\u0307',
          'i\u0307\u0323',
          'i\u0323\u0307',
          '\u1ECB\u0307',
          '\u1ECA\u0307',
        ]) {
          expect(normalizeArtistName(input), '\u1ECB', reason: 'input=$input');
        }

        // i + ogonek (U+012F)
        for (final input in const <String>[
          '\u0130\u0328',
          'I\u0307\u0328',
          'i\u0307\u0328',
          'i\u0328\u0307',
          '\u012F\u0307',
          '\u012E\u0307',
        ]) {
          expect(normalizeArtistName(input), '\u012F', reason: 'input=$input');
        }

        // i + tilde below (U+1E2D)
        for (final input in const <String>[
          '\u0130\u0330',
          'I\u0307\u0330',
          'i\u0307\u0330',
          'i\u0330\u0307',
          '\u1E2D\u0307',
          '\u1E2C\u0307',
        ]) {
          expect(normalizeArtistName(input), '\u1E2D', reason: 'input=$input');
        }

        // Turkish İ with non-composing lower-CCC mark (cedilla, CCC 202) and
        // same-CCC mark (acute, CCC 230) after U+0307 absorption
        expect(normalizeArtistName('\u0130\u0327'), 'i\u0327');
        expect(normalizeArtistName('\u0130\u0301'), '\u00ED');
      },
    );

    test(
      'replaces lone UTF-16 surrogates with U+FFFD while preserving valid surrogate pairs',
      () {
        expect(normalizeArtistName('\uD800'), '\uFFFD');
        expect(normalizeArtistName('\uDFFF'), '\uFFFD');
        expect(normalizeArtistName('A\uD800B'), 'a\uFFFDb');
        expect(normalizeArtistName('e\uD800\u0301'), 'e\uFFFD\u0301');
        // Split surrogate pairs separated by stripped NUL/BOM must NOT recombine
        expect(normalizeArtistName('\uD83D\x00\uDE00'), '\uFFFD\uFFFD');
        expect(normalizeArtistName('\uD83D\uFEFF\uDE00'), '\uFFFD\uFFFD');
        // Valid supplementary-plane scalar values must round-trip intact
        expect(
          normalizeArtistName('  \u{1F600}  \u{20000}  '),
          '\u{1F600} \u{20000}',
        );
        expect(normalizeArtistName('\u{10FFFF}'), '\u{10FFFF}');
      },
    );

    test(
      'ASCII fast path strips embedded NULs and collapses whitespace identically to slow path',
      () {
        expect(normalizeArtistName(''), '');
        expect(normalizeArtistName('\x00'), '');
        expect(normalizeArtistName('  \x00A\x00B\t\n\v\f\r C  '), 'ab c');
        // Compare ASCII fast path with forced slow path (via trailing BOM)
        expect(
          normalizeArtistName('  \x00A\x00B\t\n\v\f\r C  '),
          normalizeArtistName('  \x00A\x00B\t\n\v\f\r C  \uFEFF'),
        );
      },
    );

    test(
      'stably sorts long combining-mark runs (> 16 marks) in O(N) via counting sort',
      () {
        // 24 alternating CCC=230 (U+0301) and CCC=220 (U+0323) marks after 'x'
        // 'x' does not compose with U+0323 or U+0301, so all 12 U+0323 must
        // precede all 12 U+0301, preserving relative order among equal CCCs.
        final input = 'x${'\u0301\u0323' * 12}';
        final expected = 'x${'\u0323' * 12}${'\u0301' * 12}';
        expect(normalizeArtistName(input), expected);
        expect(normalizeArtistName(expected), expected);

        // Verify stability among distinct marks with identical CCC (230):
        // U+0300 (grave, 230) and U+0301 (acute, 230) interleaved with U+0323 (220)
        final stabilityInput = 'x${'\u0300\u0323\u0301\u0323' * 10}';
        final stabilityExpected = 'x${'\u0323' * 20}${'\u0300\u0301' * 10}';
        expect(normalizeArtistName(stabilityInput), stabilityExpected);
      },
    );

    test(
      'handles exact runLen == 16 (insertion sort) and runLen == 17 (counting sort) boundaries',
      () {
        final run16 = 'x${'\u0300\u0323\u0301\u0323' * 4}';
        final expected16 = 'x${'\u0323' * 8}${'\u0300\u0301' * 4}';
        expect(normalizeArtistName(run16), expected16);
        expect(normalizeArtistName(expected16), expected16);

        final run17 = 'x${'\u0300\u0323\u0301\u0323' * 4}\u0323';
        final expected17 = 'x${'\u0323' * 9}${'\u0300\u0301' * 4}';
        expect(normalizeArtistName(run17), expected17);
        expect(normalizeArtistName(expected17), expected17);
      },
    );

    test(
      'handles leading combining marks, blocked composition, reversed surrogates, and Hangul boundaries',
      () {
        // Leading combining marks with no preceding starter (starterIdx == -1)
        expect(normalizeArtistName('\u0301\u0323a'), '\u0323\u0301a');

        // UAX #15 same-CCC blocking: non-composing CCC=230 mark (U+030D) sets
        // lastCcc=230 and blocks U+0301 (CCC=230) from composing with 'a' -> 'á'
        expect(normalizeArtistName('a\u030D\u0301'), 'a\u030D\u0301');
        // Sequential accents where first composes ('a' + U+0300 -> 'à') and
        // second has no precomposed form with 'à'
        expect(normalizeArtistName('a\u0300\u0301'), '\u00E0\u0301');

        // Lone low surrogate & reversed surrogate pair (not a valid pair)
        expect(normalizeArtistName('\uDC00'), '\uFFFD');
        expect(normalizeArtistName('\uDC00\uD800'), '\uFFFD\uFFFD');
        expect(normalizeArtistName('\u3000\uD800\u3000'), '\uFFFD');

        // Hangul syllable boundaries (U+AC00 first, U+D7A3 last, neighbors unchanged)
        expect(normalizeArtistName('\u1100\u1161'), '\uAC00');
        expect(normalizeArtistName('\u1112\u1175\u11C2'), '\uD7A3');
        expect(normalizeArtistName('\uABFF\uD7A4'), '\uABFF\uD7A4');
        // Hangul LVT + T must NOT double-compose; L + mark + V must NOT compose
        expect(normalizeArtistName('\uAC01\u11A8'), '\uAC01\u11A8');
        expect(normalizeArtistName('\u1100\u0301\u1161'), '\u1100\u0301\u1161');
        // Non-Hangul combining mark blocks trailing Jamo T composition
        expect(
          normalizeArtistName('\u1100\u1161\u0301\u11A8'),
          '\uAC00\u0301\u11A8',
        );
      },
    );

    test(
      'matches extended Cyrillic folding bounds and documented locked UAX #15 subset exclusions',
      () {
        // Extended Cyrillic upper bounds (U+0460, U+048A, U+04BE -> lowercase)
        expect(normalizeArtistName('\u0460\u048A\u04BE'), '\u0461\u048B\u04BF');
        // Singleton decompositions, Romanian Ș/Ț, Cyrillic >= U+04C0
        expect(normalizeArtistName('\u212B'), '\u212B');
        expect(normalizeArtistName('\u2126'), '\u2126');
        expect(normalizeArtistName('\u212A'), '\u212A');
        expect(normalizeArtistName('\u0218\u021A'), '\u0218\u021A');
        expect(normalizeArtistName('\u04C0\u04C1'), '\u04C0\u04C1');
      },
    );
  });
}
