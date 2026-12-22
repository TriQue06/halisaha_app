import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/utils/avatar_image.dart';
import '../models/models.dart';

/// Supabase okuma/yazma işlemleri.
///
/// Ekranlar bu sınıfı doğrudan çağırmaz; provider'lar üzerinden erişir.
/// Böylece UI hangi tablodan ne geldiğini bilmek zorunda kalmaz.
class SupabaseRepository {
  SupabaseRepository(this._client);

  final SupabaseClient _client;

  // -------------------------------------------------------------------
  // HALI SAHALAR
  // -------------------------------------------------------------------

  /// Aktif sahalar, takım sayısıyla birlikte.
  ///
  /// `pitches_with_team_count` view'ı takım sayısını hesaplayarak verir;
  /// "En popüler sahalar" sıralaması buna dayanır.
  Future<List<Pitch>> fetchPitches() async {
    final List<Map<String, dynamic>> rows = await _client
        .from('pitches_with_team_count')
        .select()
        .eq('is_active', true)
        .order('team_count', ascending: false)
        .order('name');

    return rows.map(Pitch.fromRow).toList(growable: false);
  }

  // -------------------------------------------------------------------
  // KALECİLER
  // -------------------------------------------------------------------

  /// Kaleci listesi. [district] verilirse yalnızca o ilçede oynayanlar.
  ///
  /// `districts` bir text[] kolonu olduğu için ilçe filtresi `contains`
  /// (PostgREST `cs`) ile yapılır.
  Future<List<Goalkeeper>> fetchGoalkeepers({String? district}) async {
    var query = _client.from('goalkeeper_profiles').select();

    if (district != null && district.isNotEmpty) {
      query = query.contains('districts', <String>[district]);
    }

    final List<Map<String, dynamic>> rows =
        await query.order('rating_avg', ascending: false);

    return rows.map(Goalkeeper.fromRow).toList(growable: false);
  }

  /// Giriş yapmış kullanıcının kaleci profili (yoksa null).
  Future<Goalkeeper?> fetchMyGoalkeeper() async {
    final String? uid = _client.auth.currentUser?.id;
    if (uid == null) return null;

    final Map<String, dynamic>? row = await _client
        .from('goalkeeper_profiles')
        .select()
        .eq('id', uid)
        .maybeSingle();

    return row == null ? null : Goalkeeper.fromRow(row);
  }

  /// Kaleci profilini oluşturur veya günceller.
  ///
  /// `goalkeepers.id` doğrudan `profiles.id`'dir; bu yüzden upsert
  /// çakışma kolonu olarak id kullanılır. `rating_avg` ve `rating_count`
  /// yazılmaz — onları puanlama trigger'ı yönetir.
  ///
  /// `contact_phone` gönderilmez: veritabanı trigger'ı onu profildeki
  /// numaradan doldurur (tek telefon kaynağı kuralı).
  Future<void> upsertMyGoalkeeper({
    required List<String> districts,
    required String about,
    required bool isAvailable,
  }) async {
    final String? uid = _client.auth.currentUser?.id;
    if (uid == null) {
      throw StateError('Kaleci profili için oturum gerekli.');
    }

    await _client.from('goalkeepers').upsert(<String, dynamic>{
      'id': uid,
      'districts': districts,
      'about': about,
      // contact_phone yazılmıyor; trigger profilden dolduruyor.
      'contact_phone': '',
      'is_available': isAvailable,
    });
  }

  /// Profildeki telefon numarasını günceller ve normalize edilmiş hâlini
  /// döndürür. Takım ve kaleci kayıtları trigger ile kendiliğinden
  /// güncellenir.
  Future<String> updateMyPhone(String phone) async {
    final dynamic result = await _client.rpc<dynamic>(
      'update_my_phone',
      params: <String, dynamic>{'p_phone': phone},
    );
    return result as String? ?? phone;
  }

  // -------------------------------------------------------------------
  // PROFİL FOTOĞRAFI
  // -------------------------------------------------------------------

  /// Fotoğrafı `avatars/<uid>/` klasörüne yükler, profile yazar ve eski
  /// dosyaları siler. Yeni public URL'yi döndürür.
  ///
  /// Dosya adı her yüklemede değişiyor (zaman damgası): aynı adın üzerine
  /// yazılsaydı CDN ve görsel önbelleği eski fotoğrafı göstermeye devam
  /// ederdi.
  Future<String> uploadMyAvatar(Uint8List bytes) async {
    final String uid = _avatarOwnerId();

    final AvatarImageType? type = AvatarImageType.detect(bytes);
    if (type == null) {
      throw const FormatException('Yalnızca JPEG, PNG veya WebP fotoğraf yüklenebilir.');
    }
    if (bytes.length > AvatarImageType.maxBytes) {
      throw const FormatException('Fotoğraf çok büyük (en fazla 2 MB).');
    }

    final StorageFileApi bucket = _client.storage.from(kAvatarBucket);
    final List<String> oldPaths = await _listAvatarPaths(uid);

    final String path =
        '$uid/avatar_${DateTime.now().millisecondsSinceEpoch}.${type.extension}';
    await bucket.uploadBinary(
      path,
      bytes,
      fileOptions: FileOptions(contentType: type.mimeType),
    );
    final String url = bucket.getPublicUrl(path);

    await _client.from('profiles').update(<String, dynamic>{'avatar_url': url}).eq('id', uid);

    // Eskileri profil yeni fotoğrafa geçtikten SONRA sil; önce silinseydi
    // arada kısa bir süre kırık görsel görünürdü.
    if (oldPaths.isNotEmpty) {
      try {
        await bucket.remove(oldPaths);
      } catch (_) {
        // Temizlik başarısız olsa da yükleme tamamlandı; artık kullanılmayan
        // dosya bir sonraki değişiklikte yeniden silinmeye çalışılır.
      }
    }
    return url;
  }

  /// Profil fotoğrafını kaldırır: önce profildeki bağlantıyı siler, sonra
  /// kullanıcının klasöründeki dosyaları.
  ///
  /// Google ile girenlerde fotoğraf Google'dan gelen bir URL'dir; klasör
  /// boştur ve yalnızca bağlantı silinir.
  Future<void> removeMyAvatar() async {
    final String uid = _avatarOwnerId();
    await _client.from('profiles').update(<String, dynamic>{'avatar_url': null}).eq('id', uid);

    final List<String> paths = await _listAvatarPaths(uid);
    if (paths.isNotEmpty) {
      await _client.storage.from(kAvatarBucket).remove(paths);
    }
  }

  String _avatarOwnerId() {
    final String? uid = _client.auth.currentUser?.id;
    if (uid == null) throw StateError('Oturum bulunamadı.');
    return uid;
  }

  Future<List<String>> _listAvatarPaths(String uid) async {
    final List<FileObject> files = await _client.storage.from(kAvatarBucket).list(path: uid);
    return <String>[for (final FileObject file in files) '$uid/${file.name}'];
  }

  Future<void> deleteMyGoalkeeper() async {
    final String? uid = _client.auth.currentUser?.id;
    if (uid == null) return;
    await _client.from('goalkeepers').delete().eq('id', uid);
  }

  /// Kaleciye 1-5 arası puan verir (aynı kullanıcı için upsert).
  Future<void> rateGoalkeeper({
    required String goalkeeperId,
    required int rating,
    String? comment,
  }) async {
    await _client.rpc<void>('rate_goalkeeper', params: <String, dynamic>{
      'p_goalkeeper_id': goalkeeperId,
      'p_rating': rating,
      'p_comment': comment,
    });
  }

  // -------------------------------------------------------------------
  // TAKIMLAR
  // -------------------------------------------------------------------

  /// Sahadaki takımlar. `teams_with_stats` view'ından okunuyor: view,
  /// engellenen ve banlanan kullanıcıların takımlarını veritabanında
  /// eliyor (`is_hidden_from_me`).
  Future<List<Team>> fetchTeamsForPitch(String pitchId) async {
    final List<Map<String, dynamic>> rows = await _client
        .from('teams_with_stats')
        .select()
        .eq('pitch_id', pitchId)
        .eq('is_active', true);

    final List<Team> teams = rows.map(teamFromRow).toList()
      ..sort((Team a, Team b) => b.points.compareTo(a.points));
    return teams;
  }

  Future<List<Team>> fetchMyTeams() async {
    final String? uid = _client.auth.currentUser?.id;
    if (uid == null) return const <Team>[];

    // `teams` tablosundan `select *` yapılamaz (iletişim numarası kolonu
    // yalnızca sunucu tarafında okunabiliyor); istatistik view'ı yeterli.
    final List<Map<String, dynamic>> rows =
        await _client.from('teams_with_stats').select().eq('captain_id', uid);

    return rows.map(teamFromRow).toList(growable: false);
  }

  // -------------------------------------------------------------------
  // MAÇ TEKLİFLERİ
  // -------------------------------------------------------------------

  /// Takımların isim/iletişim/kaptan bilgisini de getiren gömülü seçim.
  ///
  /// Yabancı anahtar adları PostgREST'e hangi ilişki üzerinden gideceğini
  /// söyler; `matches` tablosunda `teams`'e iki ayrı FK olduğu için bu şart.
  static const String _matchSelect = '''
    id, status, responded_at, challenger_confirmed_at, opponent_confirmed_at,
    match_date, challenger_team_id, opponent_team_id, team_size,
    lineups:match_lineups(team_id),
    challenger:teams!matches_challenger_team_id_fkey(
      id, name, captain_id,
      captain:profiles!teams_captain_id_fkey(first_name, last_name)
    ),
    opponent:teams!matches_opponent_team_id_fkey(
      id, name, captain_id,
      captain:profiles!teams_captain_id_fkey(first_name, last_name)
    ),
    pitch:pitches(name)
  ''';

  /// Kullanıcının takımlarını ilgilendiren, henüz sonuçlanmamış maçlar.
  ///
  /// Hem gönderdiğimiz hem bize gelen teklifler tek listede döner;
  /// hangisinin hangisi olduğu [PendingMatch.isChallenger] ile ayrılır.
  Future<List<PendingMatch>> fetchPendingMatches() async {
    final List<Team> myTeams = await fetchMyTeams();
    if (myTeams.isEmpty) return const <PendingMatch>[];

    final Set<String> myTeamIds = myTeams.map((Team t) => t.id).toSet();
    final String idList = myTeamIds.join(',');

    final List<Map<String, dynamic>> rows = await _client
        .from('matches')
        .select(_matchSelect)
        .or('challenger_team_id.in.($idList),opponent_team_id.in.($idList)')
        .inFilter('status', <String>['pending', 'accepted', 'mutually_agreed', 'scheduled'])
        .order('created_at', ascending: false);

    final List<PendingMatch> matches = rows
        .map((Map<String, dynamic> row) => _pendingMatchFromRow(row, myTeamIds))
        .toList();

    // Rakibin numarası yalnızca sunucudan (get_opponent_contact) gelir;
    // liste sorgusunda hiç yok. Teklif alan taraf gönderenin numarasını
    // hemen, gönderen taraf rakibinkini kabulden sonra görür.
    // Bir numara alınamazsa kart yine gösterilsin.
    return Future.wait(matches.map((PendingMatch m) async {
      if (!m.isContactVisible) return m;
      try {
        final List<dynamic> contact = await _client.rpc<List<dynamic>>(
          'get_opponent_contact',
          params: <String, dynamic>{'p_match_id': m.id},
        );
        if (contact.isEmpty) return m;
        final Map<String, dynamic> c = contact.first as Map<String, dynamic>;
        return m.copyWith(
          opponentPhone: (c['contact_phone'] as String?) ?? '',
          opponentCaptainName: c['captain_name'] as String?,
        );
      } catch (_) {
        return m;
      }
    }));
  }

  /// Tamamlanmış maçlar, en yeniden eskiye.
  Future<List<MatchHistoryEntry>> fetchMatchHistory() async {
    final List<Team> myTeams = await fetchMyTeams();
    if (myTeams.isEmpty) return const <MatchHistoryEntry>[];

    final List<MatchHistoryEntry> all = <MatchHistoryEntry>[];
    for (final Team team in myTeams) {
      final List<dynamic> rows = await _client.rpc<List<dynamic>>(
        'get_team_match_history',
        params: <String, dynamic>{'p_team_id': team.id, 'p_limit': 50},
      );

      for (final dynamic raw in rows) {
        all.add(MatchHistoryEntry.fromRow(raw as Map<String, dynamic>));
      }
    }

    all.sort((MatchHistoryEntry a, MatchHistoryEntry b) => b.playedAt.compareTo(a.playedAt));
    return all;
  }

  /// Maç teklifi gönderir.
  Future<void> sendChallenge({
    required String myTeamId,
    required String opponentTeamId,
    String? message,
  }) {
    return _client.rpc<dynamic>('challenge_team', params: <String, dynamic>{
      'p_challenger_team_id': myTeamId,
      'p_opponent_team_id': opponentTeamId,
      'p_message': message,
    });
  }

  /// Gelen teklifi kabul eder veya reddeder (yalnızca teklif edilen takım).
  Future<void> respondToChallenge({required String matchId, required bool accept}) {
    return _client.rpc<dynamic>('respond_to_challenge', params: <String, dynamic>{
      'p_match_id': matchId,
      'p_accept': accept,
    });
  }

  /// "Maça Hazırım" onayı. İki taraf da verince maç kesinleşir.
  Future<void> confirmMatch(String matchId) {
    return _client.rpc<dynamic>('confirm_match', params: <String, dynamic>{
      'p_match_id': matchId,
    });
  }

  /// Maç gün/saatini ve kaç kişilik olacağını kaydeder (yalnızca teklifi
  /// gönderen takım). Kişi sayısı değişirse seçilmiş kadrolar sıfırlanır.
  Future<void> scheduleMatch({
    required String matchId,
    required DateTime date,
    int? teamSize,
  }) {
    return _client.rpc<dynamic>('schedule_match', params: <String, dynamic>{
      'p_match_id': matchId,
      'p_match_date': date.toUtc().toIso8601String(),
      'p_team_size': teamSize,
    });
  }

  /// Sonucu bildirir; trigger iki takımın da G/B/M değerlerini günceller.
  Future<void> reportMatchResult({
    required String matchId,
    required TeamOutcome outcome,
  }) {
    return _client.rpc<dynamic>('report_match_result', params: <String, dynamic>{
      'p_match_id': matchId,
      'p_outcome': switch (outcome) {
        TeamOutcome.win => 'won',
        TeamOutcome.draw => 'draw',
        TeamOutcome.loss => 'lost',
      },
    });
  }

  /// Teklifi geri çeker veya maçı iptal eder.
  Future<void> cancelMatch({required String matchId, String? reason}) {
    return _client.rpc<dynamic>('cancel_match', params: <String, dynamic>{
      'p_match_id': matchId,
      'p_reason': reason,
    });
  }

  // -------------------------------------------------------------------
  // BİLDİRİMLER
  // -------------------------------------------------------------------

  /// Kullanıcının bildirimleri, en yeniden eskiye.
  ///
  /// RLS zaten `user_id = auth.uid()` filtresi uyguluyor; ayrıca filtre
  /// vermeye gerek yok.
  Future<List<AppNotification>> fetchNotifications({int limit = 100}) async {
    final List<dynamic> rows = await _client
        .from('notifications')
        .select('id, type, title, body, is_read, created_at, match_id, team_id')
        .order('created_at', ascending: false)
        .limit(limit);

    return rows
        .cast<Map<String, dynamic>>()
        .map(AppNotification.fromRow)
        .toList(growable: false);
  }

  /// Belirtilen bildirimleri okundu işaretler; [ids] boşsa tümünü işaretler.
  Future<void> markNotificationsRead({List<String>? ids}) {
    return _client.rpc<dynamic>('mark_notifications_read', params: <String, dynamic>{
      'p_ids': ids,
    });
  }

  /// Bildirimi kalıcı olarak siler (RLS: yalnızca kendi bildirimi).
  Future<void> deleteNotification(String id) {
    return _client.from('notifications').delete().eq('id', id);
  }

  /// Veritabanı satırını UI modeline çevirir.
  ///
  /// Kritik nokta: "biz" ve "rakip" alanları, oturumdaki kullanıcının
  /// takımına göre belirlenir. Teklifi gönderen tarafta challenger biziz,
  /// alan tarafta opponent biziz — bu ayrım yapılmazsa iki cihazda da
  /// aynı isim görünür.
  static PendingMatch _pendingMatchFromRow(
    Map<String, dynamic> row,
    Set<String> myTeamIds,
  ) {
    final bool isChallenger = myTeamIds.contains(row['challenger_team_id'] as String);

    final Map<String, dynamic>? mine =
        (isChallenger ? row['challenger'] : row['opponent']) as Map<String, dynamic>?;
    final Map<String, dynamic>? other =
        (isChallenger ? row['opponent'] : row['challenger']) as Map<String, dynamic>?;

    final Map<String, dynamic>? otherCaptain = other?['captain'] as Map<String, dynamic>?;
    final String captainName = <String?>[
      otherCaptain?['first_name'] as String?,
      otherCaptain?['last_name'] as String?,
    ].whereType<String>().join(' ').trim();

    DateTime? parse(String key) {
      final String? value = row[key] as String?;
      return value == null ? null : DateTime.tryParse(value)?.toLocal();
    }

    final String myTeamId = (isChallenger
            ? row['challenger_team_id']
            : row['opponent_team_id']) as String? ??
        '';
    final int myLineupCount = ((row['lineups'] as List<dynamic>?) ?? <dynamic>[])
        .where((dynamic l) => (l as Map<String, dynamic>)['team_id'] == myTeamId)
        .length;

    return PendingMatch(
      id: row['id'] as String,
      myTeamId: myTeamId,
      teamSize: (row['team_size'] as num?)?.toInt(),
      myLineupCount: myLineupCount,
      myTeamName: (mine?['name'] as String?) ?? 'Takımım',
      opponentTeamName: (other?['name'] as String?) ?? 'Rakip',
      opponentTeamId: (isChallenger
              ? row['opponent_team_id']
              : row['challenger_team_id']) as String? ??
          '',
      opponentCaptainId: (other?['captain_id'] as String?) ?? '',
      opponentPhone: '',
      opponentCaptainName: captainName.isEmpty ? 'Takım kaptanı' : captainName,
      pitchName: ((row['pitch'] as Map<String, dynamic>?)?['name'] as String?) ?? '—',
      status: switch (row['status'] as String?) {
        'pending' => MatchStatus.pending,
        'accepted' => MatchStatus.accepted,
        'mutually_agreed' => MatchStatus.mutuallyAgreed,
        'scheduled' => MatchStatus.scheduled,
        'completed' => MatchStatus.completed,
        'rejected' => MatchStatus.rejected,
        'auto_cancelled' => MatchStatus.autoCancelled,
        _ => MatchStatus.cancelled,
      },
      isChallenger: isChallenger,
      // Onay damgaları taraflara göre eşlenir.
      myTeamReady: isChallenger
          ? row['challenger_confirmed_at'] != null
          : row['opponent_confirmed_at'] != null,
      opponentReady: isChallenger
          ? row['opponent_confirmed_at'] != null
          : row['challenger_confirmed_at'] != null,
      acceptedAt: parse('responded_at'),
      matchDate: parse('match_date'),
    );
  }

  static Team teamFromRow(Map<String, dynamic> row) {
    return Team(
      id: row['id'] as String,
      pitchId: row['pitch_id'] as String,
      captainId: row['captain_id'] as String,
      name: (row['name'] as String?) ?? '',
      wins: (row['wins'] as num?)?.toInt() ?? 0,
      draws: (row['draws'] as num?)?.toInt() ?? 0,
      losses: (row['losses'] as num?)?.toInt() ?? 0,
      rosterSize: (row['roster_size'] as num?)?.toInt() ?? 0,
    );
  }
}
