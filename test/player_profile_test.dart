import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:japonkale/data/moderation_repository.dart';
import 'package:japonkale/features/players/player_profile_screen.dart';
import 'package:japonkale/models/models.dart';

const Map<String, dynamic> _json = <String, dynamic>{
  'user_id': 'u1',
  'display_name': 'Ali K.',
  'avatar_url': null,
  'is_me': false,
  'totals': <String, dynamic>{'appearances': 6, 'goals': 4, 'assists': 2},
  'teams': <dynamic>[
    <String, dynamic>{
      'team_id': 't1',
      'team_name': 'Kartallar',
      'pitch_name': 'Eforyum',
      'is_captain': true,
      'appearances': 5,
      'goals': 3,
      'assists': 2,
    },
  ],
};

void main() {
  Widget host(PlayerProfile p, {ValueChanged<String>? onTeam, ValueChanged<Goalkeeper>? onContact}) =>
      MaterialApp(
        home: Scaffold(
          body: PlayerProfileView(
            profile: p,
            onTeam: onTeam ?? (_) {},
            onContact: onContact ?? (_) {},
          ),
        ),
      );

  test('profil verisi okunur, eksik alanlar çökertmez', () {
    final PlayerProfile p = PlayerProfile.fromJson(_json);
    expect(p.displayName, 'Ali K.');
    expect(p.appearances, 6);
    expect(p.teams.single.isCaptain, isTrue);
    expect(p.goalkeeper, isNull);

    final PlayerProfile bos = PlayerProfile.fromJson(<String, dynamic>{'user_id': 'u2'});
    expect(bos.displayName, 'Japon Kale oyuncusu');
    expect(bos.goals, 0);
    expect(bos.teams, isEmpty);
  });

  testWidgets('takıma dokununca takım açılır', (WidgetTester tester) async {
    String? opened;
    await tester.pumpWidget(
      host(PlayerProfile.fromJson(_json), onTeam: (String id) => opened = id),
    );
    expect(find.text('Ali K.'), findsOneWidget);
    expect(find.text('Kaleci'), findsNothing);
    await tester.ensureVisible(find.text('Kartallar'));
    await tester.tap(find.text('Kartallar'));
    expect(opened, 't1');
  });

  testWidgets('kaleci ilanı görünür ama telefon yazmaz', (WidgetTester tester) async {
    const Goalkeeper keeper = Goalkeeper(
      id: 'u1',
      fullName: 'Ali Kaya',
      age: 25,
      districts: <String>['Bornova'],
      about: 'Akşamları müsaitim',
      phone: '+905320000000',
      rating: 4,
      ratingCount: 3,
    );
    Goalkeeper? contacted;
    await tester.pumpWidget(
      host(
        PlayerProfile.fromJson(_json, goalkeeper: keeper),
        onContact: (Goalkeeper g) => contacted = g,
      ),
    );
    expect(find.text('Bornova'), findsOneWidget);
    expect(find.textContaining('0532'), findsNothing);
    expect(find.textContaining('90532'), findsNothing);
    await tester.ensureVisible(find.text('İletişime Geç'));
    await tester.tap(find.text('İletişime Geç'));
    expect(contacted?.id, 'u1');
  });

  test('rapor bağlamları veritabanındaki kontrolle aynı', () {
    final String sql = File(
      'supabase/migrations/20261226000000_v130_player_profiles.sql',
    ).readAsStringSync();
    final String list = RegExp(r'check \(context in \(([^)]*)\)\)').firstMatch(sql)!.group(1)!;
    final Set<String> db = RegExp("'([a-z_]+)'")
        .allMatches(list)
        .map((RegExpMatch m) => m.group(1)!)
        .toSet();
    expect(ReportContext.values.map((ReportContext c) => c.code).toSet(), db);
  });
}
