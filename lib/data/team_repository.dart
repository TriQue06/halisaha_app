import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/models.dart';
import 'supabase_repository.dart';

/// Takım kadroları, maç kadrosu, skor ve oyuncu istatistikleri.
///
/// Yazma işlemlerinin tamamı RPC: kadro en az 7 kişi, maç kadrosu tam
/// kişi sayısı kadar, gol toplamı skoru geçemez gibi kurallar veritabanında
/// denetleniyor.
class TeamRepository {
  TeamRepository(this._client);

  final SupabaseClient _client;

  // -------------------------------------------------------------------
  // TAKIM + KADRO
  // -------------------------------------------------------------------

  /// Takımı kadrosuyla birlikte tek işlemde kurar.
  Future<Team> createTeamWithRoster({
    required String pitchId,
    required String name,
    required List<RosterEntry> players,
  }) async {
    final dynamic row = await _client.rpc<dynamic>(
      'create_team_with_roster',
      params: <String, dynamic>{
        'p_pitch_id': pitchId,
        'p_name': name.trim(),
        'p_players': players.map((RosterEntry p) => p.toJson()).toList(),
      },
    );
    return SupabaseRepository.teamFromRow(row as Map<String, dynamic>);
  }

  /// Kadroyu kaydeder. Listede olmayan oyuncular pasifleşir (geçmiş
  /// istatistikleri korunur).
  Future<void> saveRoster(String teamId, List<RosterEntry> players) {
    return _client.rpc<dynamic>('save_team_roster', params: <String, dynamic>{
      'p_team_id': teamId,
      'p_players': players.map((RosterEntry p) => p.toJson()).toList(),
    });
  }

  /// Takımın adını değiştirir (yalnızca kaptan; RLS kontrol eder).
  /// Sunucu uygunsuz kelime filtresini ve "aynı sahada aynı isim olmaz"
  /// kuralını uygular. Güncellenen satır yoksa (kaptan değilse) hata fırlatır.
  Future<void> renameTeam(String teamId, String name) async {
    await _client
        .from('teams')
        .update(<String, dynamic>{'name': name.trim()})
        .eq('id', teamId)
        .select('id')
        .single();
  }

  /// Takım profili başlığı. Engellenen/banlanan kullanıcının takımı için null.
  Future<Team?> fetchTeam(String teamId) async {
    final Map<String, dynamic>? row = await _client
        .from('teams_with_stats')
        .select()
        .eq('id', teamId)
        .maybeSingle();
    return row == null ? null : SupabaseRepository.teamFromRow(row);
  }

  /// Aktif kadro, oyuncu başına maç / gol / asist ile.
  Future<List<TeamPlayer>> fetchRoster(String teamId) async {
    final List<Map<String, dynamic>> rows = await _client
        .from('team_player_stats')
        .select()
        .eq('team_id', teamId)
        .eq('is_active', true)
        .order('display_name');
    return rows.map(TeamPlayer.fromRow).toList(growable: false);
  }

  /// Kadronun tam adları; yalnızca takımın kaptanı alabilir (kadro
  /// düzenleme ekranı). Başkaları oyuncuları "Ahmet Y." biçiminde görür.
  Future<List<RosterMember>> fetchRosterFull(String teamId) async {
    final List<dynamic> rows = await _client.rpc<List<dynamic>>(
      'get_team_roster_full',
      params: <String, dynamic>{'p_team_id': teamId},
    );
    return rows
        .map((dynamic r) => RosterMember.fromRow(r as Map<String, dynamic>))
        .toList(growable: false);
  }

  /// Herhangi bir takımın tamamlanmış maçları (skorlu).
  Future<List<MatchHistoryEntry>> fetchTeamHistory(String teamId) async {
    final List<dynamic> rows = await _client.rpc<List<dynamic>>(
      'get_team_match_history',
      params: <String, dynamic>{'p_team_id': teamId, 'p_limit': 50},
    );
    return rows
        .map((dynamic r) => MatchHistoryEntry.fromRow(r as Map<String, dynamic>))
        .toList(growable: false);
  }

  /// Sahanın gol ([byAssists] false) ya da asist krallığı.
  Future<List<LeaderboardEntry>> fetchPitchLeaders(
    String pitchId, {
    required bool byAssists,
    int limit = 10,
  }) async {
    final String column = byAssists ? 'assists' : 'goals';
    final List<Map<String, dynamic>> rows = await _client
        .from('pitch_player_stats')
        .select()
        .eq('pitch_id', pitchId)
        .gt(column, 0)
        .order(column, ascending: false)
        // Eşitlikte daha az maçta yapan önde.
        .order('appearances')
        .limit(limit);
    return rows.map(LeaderboardEntry.fromRow).toList(growable: false);
  }

  // -------------------------------------------------------------------
  // MAÇ KADROSU + SKOR
  // -------------------------------------------------------------------

  /// Kendi takımımızın maça çıkacak oyuncuları (tam kişi sayısı kadar).
  Future<void> setLineup(String matchId, List<String> playerIds) {
    return _client.rpc<dynamic>('set_match_lineup', params: <String, dynamic>{
      'p_match_id': matchId,
      'p_player_ids': playerIds,
    });
  }

  /// Teklifi gönderen kaptan skoru ve kendi oyuncularının gol/asistini girer.
  Future<void> reportScore({
    required String matchId,
    required int myScore,
    required int opponentScore,
    required Map<String, PlayerMatchStats> stats,
  }) {
    return _client.rpc<dynamic>('report_match_score', params: <String, dynamic>{
      'p_match_id': matchId,
      'p_my_score': myScore,
      'p_opponent_score': opponentScore,
      'p_stats': _statsJson(stats),
    });
  }

  /// Rakibin girdiği sonucu onaylar ya da itiraz eder (yalnızca diğer
  /// takımın kaptanı). İtirazda kısa bir not eklenebilir.
  Future<void> respondToResult({
    required String matchId,
    required bool accept,
    String? reason,
  }) {
    return _client.rpc<dynamic>('respond_match_result', params: <String, dynamic>{
      'p_match_id': matchId,
      'p_accept': accept,
      'p_reason': reason,
    });
  }

  /// Maç bittikten sonra (7 gün içinde) gol/asist girişi ya da düzeltmesi.
  Future<void> savePlayerStats(String matchId, Map<String, PlayerMatchStats> stats) {
    return _client.rpc<dynamic>('save_match_player_stats', params: <String, dynamic>{
      'p_match_id': matchId,
      'p_stats': _statsJson(stats),
    });
  }

  static List<Map<String, dynamic>> _statsJson(Map<String, PlayerMatchStats> stats) =>
      <Map<String, dynamic>>[
        for (final MapEntry<String, PlayerMatchStats> e in stats.entries)
          <String, dynamic>{
            'player_id': e.key,
            'goals': e.value.goals,
            'assists': e.value.assists,
          },
      ];

  /// Skor ve iki takımın kadrosu.
  Future<MatchDetail?> fetchMatchDetail(String matchId) async {
    final Map<String, dynamic>? row = await _client
        .from('matches')
        .select('''
          id, status, match_date, team_size, challenger_score, opponent_score,
          result_reported_at, challenger_team_id, opponent_team_id,
          result_status, result_reported_team_id, result_dispute_reason,
          challenger:teams!matches_challenger_team_id_fkey(id, name, captain_id),
          opponent:teams!matches_opponent_team_id_fkey(id, name, captain_id),
          pitch:pitches(name),
          lineups:match_lineups(team_id, player_id, display_name, slot, goals, assists)
        ''')
        .eq('id', matchId)
        .maybeSingle();
    if (row == null) return null;

    final List<LineupPlayer> lineups = ((row['lineups'] as List<dynamic>?) ?? <dynamic>[])
        .map((dynamic l) => LineupPlayer.fromRow(l as Map<String, dynamic>))
        .toList()
      ..sort((LineupPlayer a, LineupPlayer b) => a.slot.compareTo(b.slot));

    MatchSide side(String key, String scoreKey) {
      final Map<String, dynamic>? team = row[key] as Map<String, dynamic>?;
      final String teamId = (team?['id'] as String?) ?? '';
      return MatchSide(
        teamId: teamId,
        teamName: (team?['name'] as String?) ?? '—',
        captainId: (team?['captain_id'] as String?) ?? '',
        score: (row[scoreKey] as num?)?.toInt(),
        lineup: lineups.where((LineupPlayer p) => p.teamId == teamId).toList(growable: false),
      );
    }

    DateTime? parse(String key) =>
        DateTime.tryParse(row[key] as String? ?? '')?.toLocal();

    return MatchDetail(
      id: row['id'] as String,
      status: matchStatusFromDb(row['status'] as String?),
      pitchName: ((row['pitch'] as Map<String, dynamic>?)?['name'] as String?) ?? '—',
      challenger: side('challenger', 'challenger_score'),
      opponent: side('opponent', 'opponent_score'),
      matchDate: parse('match_date'),
      teamSize: (row['team_size'] as num?)?.toInt(),
      reportedAt: parse('result_reported_at'),
      resultStatus: ResultStatus.parse(row['result_status'] as String?),
      reportedTeamId: row['result_reported_team_id'] as String?,
      disputeReason: row['result_dispute_reason'] as String?,
    );
  }

  // -------------------------------------------------------------------
  // TAKIM ÜYELİĞİ (davet kodu)
  // -------------------------------------------------------------------

  /// Takımın davet kodu (yalnızca kaptan; yoksa sunucu üretir).
  Future<String> fetchInviteCode(String teamId) async {
    final dynamic code = await _client.rpc<dynamic>(
      'get_team_invite_code',
      params: <String, dynamic>{'p_team_id': teamId},
    );
    return code as String;
  }

  /// Yeni davet kodu üretir; eskisi artık çalışmaz.
  Future<String> resetInviteCode(String teamId) async {
    final dynamic code = await _client.rpc<dynamic>(
      'reset_team_invite_code',
      params: <String, dynamic>{'p_team_id': teamId},
    );
    return code as String;
  }

  /// Kodun gösterdiği takım ve kadrosu (katılmadan önce).
  Future<TeamInvitePreview> previewInvite(String code) async {
    final dynamic json = await _client.rpc<dynamic>(
      'preview_team_invite',
      params: <String, dynamic>{'p_code': normalizeInviteCode(code)},
    );
    return TeamInvitePreview.fromJson(json as Map<String, dynamic>);
  }

  /// Takıma katılır. [playerId]: kadrodaki ismini seçtiyse; [addMe]: kadroya
  /// profil adıyla eklensin; ikisi de yoksa sadece üye olur. Takım id'si döner.
  Future<String> joinTeam(String code, {String? playerId, bool addMe = false}) async {
    final dynamic teamId = await _client.rpc<dynamic>(
      'join_team',
      params: <String, dynamic>{
        'p_code': normalizeInviteCode(code),
        'p_player_id': playerId,
        'p_add_me': addMe,
      },
    );
    return teamId as String;
  }

  /// Üyenin kadrodaki ismini değiştirir (null: bağlantıyı kaldırır).
  Future<void> setMyPlayer(String teamId, String? playerId) {
    return _client.rpc<dynamic>('set_my_team_player', params: <String, dynamic>{
      'p_team_id': teamId,
      'p_player_id': playerId,
    });
  }

  Future<void> leaveTeam(String teamId) {
    return _client.rpc<dynamic>('leave_team', params: <String, dynamic>{'p_team_id': teamId});
  }

  /// Kaptan bir üyeyi takımdan çıkarır.
  Future<void> removeMember(String teamId, String userId) {
    return _client.rpc<dynamic>('remove_team_member', params: <String, dynamic>{
      'p_team_id': teamId,
      'p_user_id': userId,
    });
  }

  /// Kaptan + üyeler (yalnızca takımın kaptanı ve üyeleri görebilir).
  Future<List<TeamMember>> fetchMembers(String teamId) async {
    final List<dynamic> rows = await _client.rpc<List<dynamic>>(
      'get_team_members',
      params: <String, dynamic>{'p_team_id': teamId},
    );
    return rows
        .map((dynamic r) => TeamMember.fromRow(r as Map<String, dynamic>))
        .toList(growable: false);
  }

  /// Üyesi olduğum (kaptanı olmadığım) takımlar.
  Future<List<Team>> fetchMemberTeams() async {
    final List<dynamic> ids = await _client.rpc<List<dynamic>>('get_my_member_team_ids');
    if (ids.isEmpty) return const <Team>[];
    final List<Map<String, dynamic>> rows = await _client
        .from('teams_with_stats')
        .select()
        .inFilter('id', ids.map((dynamic e) => e.toString()).toList());
    return rows.map(SupabaseRepository.teamFromRow).toList(growable: false);
  }

  /// Takımın programlanmış, henüz oynanmamış maçları (en yakın önce).
  Future<List<UpcomingMatch>> fetchUpcomingMatches(String teamId) async {
    final String since =
        DateTime.now().subtract(const Duration(hours: 2)).toUtc().toIso8601String();
    final List<Map<String, dynamic>> rows = await _client
        .from('matches')
        .select('''
          id, match_date, team_size, challenger_team_id,
          challenger:teams!matches_challenger_team_id_fkey(name),
          opponent:teams!matches_opponent_team_id_fkey(name),
          pitch:pitches(name)
        ''')
        .or('challenger_team_id.eq.$teamId,opponent_team_id.eq.$teamId')
        .eq('status', 'scheduled')
        .gte('match_date', since)
        .order('match_date')
        .limit(10);

    final List<UpcomingMatch> result = <UpcomingMatch>[];
    for (final Map<String, dynamic> row in rows) {
      final DateTime? date = DateTime.tryParse(row['match_date'] as String? ?? '');
      if (date == null) continue;
      final bool weChallenged = row['challenger_team_id'] == teamId;
      final Map<String, dynamic>? other =
          (weChallenged ? row['opponent'] : row['challenger']) as Map<String, dynamic>?;
      result.add(UpcomingMatch(
        id: row['id'] as String,
        opponentName: (other?['name'] as String?) ?? '—',
        pitchName: ((row['pitch'] as Map<String, dynamic>?)?['name'] as String?) ?? '—',
        matchDate: date.toLocal(),
        teamSize: (row['team_size'] as num?)?.toInt(),
      ));
    }
    return result;
  }

  /// Takım bildirimlerini (üyesi olunan takımların maç haberleri) aç/kapat.
  Future<void> setTeamNotifications(bool enabled) {
    return _client.rpc<dynamic>('set_team_notifications',
        params: <String, dynamic>{'p_enabled': enabled});
  }
}

/// Bir oyuncunun tek maçtaki gol / asisti (giriş formu için).
class PlayerMatchStats {
  const PlayerMatchStats({this.goals = 0, this.assists = 0});

  final int goals;
  final int assists;

  PlayerMatchStats copyWith({int? goals, int? assists}) => PlayerMatchStats(
        goals: goals ?? this.goals,
        assists: assists ?? this.assists,
      );
}
