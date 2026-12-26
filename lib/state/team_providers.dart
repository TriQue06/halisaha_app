import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/team_repository.dart';
import '../models/models.dart';
import 'app_providers.dart';
import 'auth_controller.dart';

final Provider<TeamRepository> teamRepositoryProvider =
    Provider<TeamRepository>((Ref ref) => TeamRepository(ref.watch(supabaseProvider)));

/// Takım profili başlığı (engellenen takım için null).
final AutoDisposeFutureProviderFamily<Team?, String> teamByIdProvider =
    FutureProvider.autoDispose.family<Team?, String>((Ref ref, String teamId) {
  ref.watch(sessionProvider);
  return ref.watch(teamRepositoryProvider).fetchTeam(teamId);
});

/// Takımın aktif kadrosu ve oyuncu istatistikleri.
final AutoDisposeFutureProviderFamily<List<TeamPlayer>, String> teamRosterProvider =
    FutureProvider.autoDispose.family<List<TeamPlayer>, String>((Ref ref, String teamId) {
  ref.watch(sessionProvider);
  return ref.watch(teamRepositoryProvider).fetchRoster(teamId);
});

/// Herhangi bir takımın maç geçmişi.
final AutoDisposeFutureProviderFamily<List<MatchHistoryEntry>, String> teamHistoryProvider =
    FutureProvider.autoDispose.family<List<MatchHistoryEntry>, String>(
        (Ref ref, String teamId) {
  ref.watch(sessionProvider);
  return ref.watch(teamRepositoryProvider).fetchTeamHistory(teamId);
});

/// Maç detayı: skor + iki takımın kadrosu.
final AutoDisposeFutureProviderFamily<MatchDetail?, String> matchDetailProvider =
    FutureProvider.autoDispose.family<MatchDetail?, String>((Ref ref, String matchId) {
  ref.watch(sessionProvider);
  return ref.watch(teamRepositoryProvider).fetchMatchDetail(matchId);
});

/// Üyesi olduğum (kaptanı olmadığım) takımlar. Kaptan yetkisi gerektiren
/// hiçbir ekran bu listeyi kullanmaz; [myTeamsProvider] yalnızca kaptanlık.
final FutureProvider<List<Team>> memberTeamsProvider = FutureProvider<List<Team>>((Ref ref) {
  ref.watch(sessionProvider);
  return ref.watch(teamRepositoryProvider).fetchMemberTeams();
});

/// Bu takımın üyesi miyim? (Kaptan için false.)
final ProviderFamily<bool, String> isTeamMemberProvider =
    Provider.family<bool, String>((Ref ref, String teamId) {
  final List<Team>? teams = ref.watch(memberTeamsProvider).valueOrNull;
  return teams?.any((Team t) => t.id == teamId) ?? false;
});

/// Takımın kaptanı ve üyeleri (yalnızca takımdakiler görebilir).
final AutoDisposeFutureProviderFamily<List<TeamMember>, String> teamMembersProvider =
    FutureProvider.autoDispose.family<List<TeamMember>, String>((Ref ref, String teamId) {
  ref.watch(sessionProvider);
  return ref.watch(teamRepositoryProvider).fetchMembers(teamId);
});

/// Takımın davet kodu (yalnızca kaptan).
final AutoDisposeFutureProviderFamily<String, String> teamInviteCodeProvider =
    FutureProvider.autoDispose.family<String, String>((Ref ref, String teamId) {
  ref.watch(sessionProvider);
  return ref.watch(teamRepositoryProvider).fetchInviteCode(teamId);
});

/// Takımın programlanmış maçları.
final AutoDisposeFutureProviderFamily<List<UpcomingMatch>, String> teamUpcomingMatchesProvider =
    FutureProvider.autoDispose.family<List<UpcomingMatch>, String>((Ref ref, String teamId) {
  ref.watch(sessionProvider);
  return ref.watch(teamRepositoryProvider).fetchUpcomingMatches(teamId);
});

/// Oyuncu profili anahtarı: kullanıcı ya da kadro satırı.
typedef PlayerProfileKey = ({String? userId, String? playerId});

/// Herkese açık oyuncu profili (gizliyse null).
final AutoDisposeFutureProviderFamily<PlayerProfile?, PlayerProfileKey> playerProfileProvider =
    FutureProvider.autoDispose.family<PlayerProfile?, PlayerProfileKey>(
        (Ref ref, PlayerProfileKey key) {
  ref.watch(sessionProvider);
  return ref
      .watch(teamRepositoryProvider)
      .fetchPlayerProfile(userId: key.userId, playerId: key.playerId);
});

/// Saha krallık listesi anahtarı.
typedef PitchLeadersKey = ({String pitchId, bool byAssists});

/// Sahanın gol / asist krallığı (ilk 10).
final AutoDisposeFutureProviderFamily<List<LeaderboardEntry>, PitchLeadersKey>
    pitchLeadersProvider =
    FutureProvider.autoDispose.family<List<LeaderboardEntry>, PitchLeadersKey>(
        (Ref ref, PitchLeadersKey key) {
  ref.watch(sessionProvider);
  return ref
      .watch(teamRepositoryProvider)
      .fetchPitchLeaders(key.pitchId, byAssists: key.byAssists);
});

/// Kadro, maç kadrosu ve istatistik aksiyonları; sonrasında ilgili
/// listeleri tazeler.
class TeamActions {
  const TeamActions(this._ref);

  final Ref _ref;

  TeamRepository get _repo => _ref.read(teamRepositoryProvider);

  Future<Team> createTeam({required String pitchId, required String name}) async {
    final Team team = await _repo.createTeam(pitchId: pitchId, name: name);
    _ref.invalidate(myTeamsProvider);
    _ref.invalidate(teamsForPitchProvider(pitchId));
    _ref.invalidate(pitchesProvider); // takım sayısı değişti
    return team;
  }

  /// Takım adını değiştirir; adın göründüğü tüm listeleri tazeler.
  Future<void> renameTeam(String teamId, String name) async {
    await _repo.renameTeam(teamId, name);
    _ref.invalidate(teamByIdProvider(teamId));
    _ref.invalidate(myTeamsProvider);
    _ref.invalidate(memberTeamsProvider);
    _ref.invalidate(teamsForPitchProvider);
    _ref.invalidate(pitchLeadersProvider);
    _ref.invalidate(teamHistoryProvider);
    _ref.invalidate(matchHistoryProvider);
    _ref.invalidate(pendingMatchesProvider);
    _ref.invalidate(matchDetailProvider);
  }

  Future<void> setLineup(String matchId, List<String> playerIds) async {
    await _repo.setLineup(matchId, playerIds);
    _ref.invalidate(pendingMatchesProvider);
    _ref.invalidate(matchDetailProvider(matchId));
  }

  Future<void> reportScore({
    required String matchId,
    required int myScore,
    required int opponentScore,
    required Map<String, PlayerMatchStats> stats,
  }) async {
    await _repo.reportScore(
      matchId: matchId,
      myScore: myScore,
      opponentScore: opponentScore,
      stats: stats,
    );
    _afterResult(matchId);
  }

  Future<void> respondToResult({
    required String matchId,
    required bool accept,
    String? reason,
  }) async {
    await _repo.respondToResult(matchId: matchId, accept: accept, reason: reason);
    _afterResult(matchId);
  }

  Future<void> savePlayerStats(String matchId, Map<String, PlayerMatchStats> stats) async {
    await _repo.savePlayerStats(matchId, stats);
    _afterResult(matchId);
  }

  // --- Üyelik ---------------------------------------------------------

  /// Davet koduyla takıma katılır; takım id'si döner.
  Future<String> joinTeam(String code) async {
    final String teamId = await _repo.joinTeam(code);
    _afterMembership(teamId);
    return teamId;
  }

  Future<void> leaveTeam(String teamId) async {
    await _repo.leaveTeam(teamId);
    _afterMembership(teamId);
  }

  Future<void> removeMember(String teamId, String userId) async {
    await _repo.removeMember(teamId, userId);
    _afterMembership(teamId);
  }

  Future<String> resetInviteCode(String teamId) async {
    final String code = await _repo.resetInviteCode(teamId);
    _ref.invalidate(teamInviteCodeProvider(teamId));
    return code;
  }

  void _afterMembership(String teamId) {
    // Kadro sayısı değişti: takım listeleri ve rozetler de yenilensin.
    _ref.invalidate(teamByIdProvider(teamId));
    _ref.invalidate(myTeamsProvider);
    _ref.invalidate(teamsForPitchProvider);
    _ref.invalidate(memberTeamsProvider);
    _ref.invalidate(teamMembersProvider(teamId));
    _ref.invalidate(teamRosterProvider(teamId));
    _ref.invalidate(teamUpcomingMatchesProvider(teamId));
  }

  void _afterResult(String matchId) {
    _ref.invalidate(pendingMatchesProvider);
    _ref.invalidate(matchHistoryProvider);
    _ref.invalidate(myTeamsProvider); // G/B/M değişti
    _ref.invalidate(notificationsProvider);
    _ref.invalidate(matchDetailProvider(matchId));
    _ref.invalidate(teamRosterProvider);
    _ref.invalidate(teamHistoryProvider);
    _ref.invalidate(pitchLeadersProvider);
    _ref.invalidate(teamsForPitchProvider);
  }
}

final Provider<TeamActions> teamActionsProvider = Provider<TeamActions>(TeamActions.new);
