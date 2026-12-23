// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/features/models/artist_governance.dart';

void main() {
  group('Wave 1C: TrackArtistInput & AliasRecordInput serialization', () {
    test(
      'TrackArtistInput.toJson preserves blank/whitespace non-null fields instead of omitting them',
      () {
        const mutualExclusion = TrackArtistInput(
          artistId: '550e8400-e29b-41d4-a716-446655440000',
          name: '   ',
        );
        final meJson = mutualExclusion.toJson();
        expect(meJson.containsKey('artist_id'), isTrue);
        expect(meJson.containsKey('name'), isTrue);
        expect(meJson['artist_id'], '550e8400-e29b-41d4-a716-446655440000');
        expect(meJson['name'], '');
        expect(meJson.containsKey('role'), isFalse);

        const blankRole = TrackArtistInput(
          artistId: '550e8400-e29b-41d4-a716-446655440000',
          role: '   ',
        );
        final roleJson = blankRole.toJson();
        expect(roleJson.containsKey('role'), isTrue);
        expect(roleJson['role'], '');

        const blankId = TrackArtistInput(artistId: '   ', name: 'Yorushika');
        final blankIdJson = blankId.toJson();
        expect(blankIdJson.containsKey('artist_id'), isTrue);
        expect(blankIdJson['artist_id'], '');
        expect(blankIdJson['name'], 'Yorushika');
      },
    );

    test(
      'TrackArtistInput.toJson handles position 0, omitted nulls, and value equality',
      () {
        const empty = TrackArtistInput();
        expect(empty.toJson(), isEmpty);

        const posZero = TrackArtistInput(name: '  Ado  ', position: 0);
        expect(posZero.toJson(), {'name': 'Ado', 'position': 0});

        const same = TrackArtistInput(name: '  Ado  ', position: 0);
        const different = TrackArtistInput(name: 'Ado', position: 1);
        expect(posZero, equals(same));
        expect(posZero.hashCode, equals(same.hashCode));
        expect(posZero, isNot(equals(different)));
      },
    );

    test(
      'AliasRecordInput.toJson preserves blank/whitespace non-null fields instead of omitting them',
      () {
        const mutualExclusion = AliasRecordInput(
          aliasName: 'Old Name',
          artistId: '550e8400-e29b-41d4-a716-446655440000',
          canonicalArtistName: '   ',
        );
        final meJson = mutualExclusion.toJson();
        expect(meJson['alias_name'], 'Old Name');
        expect(meJson.containsKey('artist_id'), isTrue);
        expect(meJson.containsKey('canonical_artist_name'), isTrue);
        expect(meJson['canonical_artist_name'], '');

        const blankSource = AliasRecordInput(
          aliasName: 'Old Name',
          canonicalArtistName: '   ',
          source: '   ',
        );
        final srcJson = blankSource.toJson();
        expect(srcJson.containsKey('canonical_artist_name'), isTrue);
        expect(srcJson['canonical_artist_name'], '');
        expect(srcJson.containsKey('source'), isTrue);
        expect(srcJson['source'], '');
      },
    );

    test(
      'AliasRecordInput.toJson trims aliasName, omits null optional fields, and supports value equality',
      () {
        const minimal = AliasRecordInput(aliasName: '  Hachi  ');
        expect(minimal.toJson(), {'alias_name': 'Hachi'});

        const blankAlias = AliasRecordInput(aliasName: '   ');
        expect(blankAlias.toJson(), {'alias_name': ''});

        const a = AliasRecordInput(
          aliasName: 'Hachi',
          artistId: 'art-1',
          source: 'manual',
        );
        const b = AliasRecordInput(
          aliasName: 'Hachi',
          artistId: 'art-1',
          source: 'manual',
        );
        const c = AliasRecordInput(
          aliasName: 'Hachi',
          artistId: 'art-2',
          source: 'manual',
        );
        expect(a, equals(b));
        expect(a.hashCode, equals(b.hashCode));
        expect(a, isNot(equals(c)));
      },
    );
  });
}
