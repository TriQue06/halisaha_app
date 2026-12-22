import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:japonkale/features/teams/widgets/team_size_picker.dart';
import 'package:japonkale/models/models.dart';

void main() {
  testWidgets('kişi sayısı seçimi 5v5 ile 11v11 arası', (WidgetTester tester) async {
    int? picked;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (BuildContext context) => TextButton(
          onPressed: () async => picked = await showTeamSizePicker(context),
          child: const Text('aç'),
        ),
      ),
    ));
    await tester.tap(find.text('aç'));
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNWidgets(kMaxTeamSize - kMinTeamSize + 1));
    expect(find.text('5v5'), findsOneWidget);
    expect(find.text('11v11'), findsOneWidget);

    await tester.tap(find.text('9v9'));
    await tester.pump();
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(picked, 9);
  });

  test('maç geçmişi satırı skoru okur', () {
    final MatchHistoryEntry e = MatchHistoryEntry.fromRow(<String, dynamic>{
      'match_id': 'm1',
      'opponent_id': 't2',
      'opponent_name': 'Kartallar',
      'pitch_name': 'Saha',
      'played_at': '2026-10-01T18:00:00Z',
      'outcome': 'win',
      'team_score': 4,
      'opponent_score': 2,
      'team_size': 7,
    });
    expect(e.outcome, TeamOutcome.win);
    expect(e.scoreLabel, '4 - 2');
    expect(e.teamSize, 7);

    final MatchHistoryEntry legacy = MatchHistoryEntry.fromRow(<String, dynamic>{
      'match_id': 'm2',
      'outcome': 'draw',
    });
    expect(legacy.scoreLabel, isNull);
  });

  test('uygulamadaki sınırlar veritabanıyla aynı', () {
    final String sql = File(
      'supabase/migrations/20261003000000_rosters_lineups_stats.sql',
    ).readAsStringSync();
    expect(sql, contains('team_size between $kMinTeamSize and $kMaxTeamSize'));

    // 1.2.0: teklif göndermek ve almak için iki takımda da 7 üye.
    final String v120 = File(
      'supabase/migrations/20261222000000_v120_member_rosters.sql',
    ).readAsStringSync();
    expect(v120, contains('team_roster_size(new.challenger_team_id) < $kMinRosterSize'));
    expect(v120, contains('team_roster_size(new.opponent_team_id) < $kMinRosterSize'));
  });

  test('takımın teklif için hazır olması kadro sayısına bağlı', () {
    const Team eksik = Team(id: 't', pitchId: 'p', captainId: 'c', name: 'A', rosterSize: 4);
    const Team tam = Team(id: 't', pitchId: 'p', captainId: 'c', name: 'A', rosterSize: 7);
    expect(eksik.isReady, isFalse);
    expect(eksik.missingMembers, 3);
    expect(tam.isReady, isTrue);
    expect(tam.missingMembers, 0);
  });
}
