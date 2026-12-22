import 'package:flutter_test/flutter_test.dart';
import 'package:japonkale/core/services/invite_link_service.dart';
import 'package:japonkale/core/utils/match_errors.dart';
import 'package:japonkale/features/teams/widgets/team_members_section.dart';
import 'package:japonkale/models/models.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('davet kodu', () {
    test('kullanıcının yazdığı biçim normalleşir', () {
      expect(normalizeInviteCode('abcd-2345'), 'ABCD2345');
      expect(normalizeInviteCode(' ab cd 23 45 '), 'ABCD2345');
      expect(normalizeInviteCode('ABCD2345'), 'ABCD2345');
    });

    test('okunur biçimde gösterilir', () {
      expect(formatInviteCode('ABCD2345'), 'ABCD-2345');
      expect(formatInviteCode('abcd-2345'), 'ABCD-2345');
      // Beklenmeyen uzunlukta olduğu gibi kalır.
      expect(formatInviteCode('ABC'), 'ABC');
    });

    test('WhatsApp mesajı takım adını, davet bağlantısını ve kodu içerir', () {
      final String text = teamInviteMessage('Akıncılarspor', 'ABCD2345');
      expect(text, contains('Akıncılarspor'));
      expect(text, contains('https://omersarikan35.github.io/katil/?kod=ABCD2345'));
      expect(text, contains('ABCD-2345'));
    });

    test('davet bağlantısından kod okunur, başka bağlantılar yok sayılır', () {
      expect(
        InviteLinkService.codeFrom(Uri.parse('https://omersarikan35.github.io/katil/?kod=abcd-2345')),
        'ABCD2345',
      );
      expect(
        InviteLinkService.codeFrom(Uri.parse('https://omersarikan35.github.io/katil?kod=ABCD2345')),
        'ABCD2345',
      );
      expect(InviteLinkService.codeFrom(Uri.parse('https://omersarikan35.github.io/katil/')), isNull);
      expect(InviteLinkService.codeFrom(Uri.parse('https://omersarikan35.github.io/katil/?kod=ABC')), isNull);
      expect(InviteLinkService.codeFrom(Uri.parse('https://ornek.com/katil/?kod=ABCD2345')), isNull);
    });
  });

  group('üyelik modelleri', () {
    test('TeamMember satırı okunur', () {
      final TeamMember m = TeamMember.fromRow(<String, dynamic>{
        'user_id': 'u1',
        'display_name': 'Mehmet Y.',
        'avatar_url': null,
        'role': 'member',
        'player_id': 'p1',
        'joined_at': '2026-12-10T10:00:00+00:00',
        'is_me': true,
      });
      expect(m.isCaptain, isFalse);
      expect(m.isMe, isTrue);
      expect(m.playerId, 'p1');
      expect(m.displayName, 'Mehmet Y.');

      final TeamMember c = TeamMember.fromRow(<String, dynamic>{
        'user_id': 'u2',
        'display_name': '',
        'role': 'captain',
      });
      expect(c.isCaptain, isTrue);
      expect(c.displayName, 'Japon Kale oyuncusu');
    });

    test('davet önizlemesi kadroyu ve kadro sayısını okur', () {
      final TeamInvitePreview p = TeamInvitePreview.fromJson(<String, dynamic>{
        'team_id': 't1',
        'team_name': 'Akıncılarspor',
        'pitch_name': 'Eforyum',
        'captain_name': 'Ali K.',
        'is_captain': false,
        'is_member': false,
        'roster_size': 2,
        'roster': <dynamic>[
          <String, dynamic>{'id': 'p1', 'display_name': 'Ali K.', 'claimed': true},
          <String, dynamic>{'id': 'p2', 'display_name': 'Ece A.', 'claimed': true},
        ],
      });
      expect(p.teamName, 'Akıncılarspor');
      expect(p.roster, hasLength(2));
      expect(p.rosterSize, 2);
      expect(p.roster.first.displayName, 'Ali K.');
    });

    test('maç durumu veritabanı değerinden okunur', () {
      expect(matchStatusFromDb('scheduled'), MatchStatus.scheduled);
      expect(matchStatusFromDb('completed'), MatchStatus.completed);
      expect(matchStatusFromDb('auto_cancelled'), MatchStatus.autoCancelled);
      expect(matchStatusFromDb('cancelled'), MatchStatus.cancelled);
    });

    test('bildirim takım id\'sini taşır', () {
      final AppNotification n = AppNotification.fromRow(<String, dynamic>{
        'id': 'n1',
        'type': 'generic',
        'title': 'Takımına yeni üye',
        'body': '',
        'is_read': false,
        'created_at': '2026-12-10T10:00:00+00:00',
        'match_id': null,
        'team_id': 't1',
      });
      expect(n.teamId, 't1');
      expect(n.kind, NotificationKind.generic);
    });
  });

  group('üyelik hata mesajları', () {
    String msg(String m) => turkishMatchError(PostgrestException(message: m, code: 'P0001'));

    test('sunucu mesajları Türkçe karşılığına çevrilir', () {
      expect(msg('Davet kodu gecersiz'), contains('Davet kodu geçersiz'));
      expect(msg('Zaten bu takimin uyesisin'), 'Zaten bu takımın üyesisin.');
      expect(msg('Bu takimin zaten kaptanisin'), 'Bu takımın zaten kaptanısın.');
    });

    test('7 kişilik kadro kuralı Türkçe anlatılır', () {
      expect(msg('Mac teklifi icin takiminda en az 7 uye olmali'), contains('en az 7 üye'));
      expect(msg('Teklifi kabul etmek icin takiminda en az 7 uye olmali'), contains('kabul etmek'));
      expect(msg('Rakip takimin kadrosu henuz 7 uyeye ulasmadi'), contains('henüz 7 üyeye'));
      expect(msg('Rakip takimin kadrosu 7 uyenin altina dustu'), contains('altına düştü'));
      expect(msg('Takim kadrosu dolu (en fazla 30 kisi)'), contains('30 kişi'));
      expect(msg('Takima katilmak icin profilinde adin olmali'), contains('profilinde adın'));
    });
  });
}
