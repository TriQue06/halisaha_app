import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/utils/match_errors.dart';
import '../../core/widgets/common_widgets.dart';
import '../../models/models.dart';
import '../../state/app_providers.dart';
import '../../state/team_providers.dart';
import 'match_detail_screen.dart';
import 'team_form_screen.dart';
import 'widgets/match_history_tile.dart';
import 'widgets/team_members_section.dart';

/// Herhangi bir takımın profili: G/B/M, kadro (oyuncu başına maç/gol/asist)
/// ve skorlu maç geçmişi. Kendi takımında kadro düzenleme butonu çıkar.
class TeamProfileScreen extends ConsumerWidget {
  const TeamProfileScreen({super.key, required this.teamId});

  final String teamId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<Team?> teamAsync = ref.watch(teamByIdProvider(teamId));
    final AsyncValue<List<TeamPlayer>> rosterAsync = ref.watch(teamRosterProvider(teamId));
    final AsyncValue<List<MatchHistoryEntry>> historyAsync =
        ref.watch(teamHistoryProvider(teamId));
    final String? me = ref.watch(currentUserIdProvider);

    final Team? team = teamAsync.valueOrNull;

    if (team == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Takım')),
        body: Center(
          child: teamAsync.isLoading
              ? const CircularProgressIndicator()
              : EmptyState(
                  icon: Icons.shield_outlined,
                  title: 'Takım bulunamadı',
                  message: teamAsync.hasError ? turkishMatchError(teamAsync.error!) : null,
                ),
        ),
      );
    }

    final bool isMine = team.captainId == me;
    // Davet koduyla katılmış üye: maçları ve üyeleri görür, karar veremez.
    final bool isMember = !isMine && ref.watch(isTeamMemberProvider(teamId));
    final bool isInsider = isMine || isMember;
    final List<TeamMember> members = isInsider
        ? (ref.watch(teamMembersProvider(teamId)).valueOrNull ?? const <TeamMember>[])
        : const <TeamMember>[];
    final Set<String> linkedPlayerIds = <String>{
      for (final TeamMember m in members)
        if (m.playerId != null) m.playerId!,
    };
    final List<UpcomingMatch> upcoming = isInsider
        ? (ref.watch(teamUpcomingMatchesProvider(teamId)).valueOrNull ?? const <UpcomingMatch>[])
        : const <UpcomingMatch>[];
    final List<TeamPlayer> roster = rosterAsync.valueOrNull ?? const <TeamPlayer>[];
    final List<MatchHistoryEntry> history =
        historyAsync.valueOrNull ?? const <MatchHistoryEntry>[];

    Future<void> refresh() async {
      ref.invalidate(teamByIdProvider(teamId));
      ref.invalidate(teamRosterProvider(teamId));
      ref.invalidate(teamHistoryProvider(teamId));
      ref.invalidate(teamMembersProvider(teamId));
      ref.invalidate(teamUpcomingMatchesProvider(teamId));
      ref.invalidate(memberTeamsProvider);
      await ref.read(teamHistoryProvider(teamId).future);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(team.name),
        actions: <Widget>[
          if (isMine)
            IconButton(
              tooltip: 'Oyuncu davet et',
              icon: const Icon(Icons.person_add_alt_1_rounded),
              onPressed: () => showTeamInviteSheet(context, team),
            ),
          if (isMine)
            IconButton(
              tooltip: 'Takım adını değiştir',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => showRenameTeamDialog(context, team),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 28),
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: _TeamHeader(team: team, isMine: isMine, isMember: isMember),
            ),
            SectionHeader(
              title: 'Kadro',
              subtitle: '${roster.length} oyuncu',
              icon: Icons.groups_rounded,
              action: isMine
                  ? TextButton(
                      onPressed: rosterAsync.hasValue
                          ? () => Navigator.of(context).push(
                                MaterialPageRoute<bool>(
                                  builder: (_) =>
                                      TeamFormScreen.editRoster(team: team),
                                ),
                              )
                          : null,
                      child: const Text('Düzenle'),
                    )
                  : null,
            ),
            if (rosterAsync.isLoading)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (roster.isEmpty)
              EmptyState(
                icon: Icons.person_off_outlined,
                title: 'Kadro girilmemiş',
                message: isMine
                    ? 'Maç teklifi göndermek ve kabul etmek için en az $kMinRosterSize oyuncu ekle.'
                    : null,
                compact: true,
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _RosterTable(players: roster, linkedPlayerIds: linkedPlayerIds),
              ),
            if (isInsider && upcoming.isNotEmpty) ...<Widget>[
              SectionHeader(
                title: 'Yaklaşan Maçlar',
                subtitle: '${upcoming.length} maç',
                icon: Icons.event_available_rounded,
              ),
              for (final UpcomingMatch m in upcoming)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: _UpcomingTile(match: m),
                ),
            ],
            if (isInsider)
              TeamMembersSection(team: team, isCaptain: isMine, roster: roster),
            SectionHeader(
              title: 'Maç Geçmişi',
              subtitle: '${history.length} tamamlanmış maç',
              icon: Icons.history_rounded,
            ),
            if (history.isEmpty)
              const EmptyState(
                icon: Icons.sports_soccer_outlined,
                title: 'Henüz tamamlanmış maç yok',
                compact: true,
              )
            else
              for (final MatchHistoryEntry entry in history)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: MatchHistoryTile(
                    entry: entry,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => MatchDetailScreen(matchId: entry.id),
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// Kaptanın takım adını değiştirmesi için pencere.
Future<void> showRenameTeamDialog(BuildContext context, Team team) {
  return showDialog<void>(
    context: context,
    builder: (_) => _RenameTeamDialog(team: team),
  );
}

class _RenameTeamDialog extends ConsumerStatefulWidget {
  const _RenameTeamDialog({required this.team});

  final Team team;

  @override
  ConsumerState<_RenameTeamDialog> createState() => _RenameTeamDialogState();
}

class _RenameTeamDialogState extends ConsumerState<_RenameTeamDialog> {
  late final TextEditingController _name = TextEditingController(text: widget.team.name);
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final String name = _name.text.trim();
    if (name == widget.team.name) {
      Navigator.of(context).pop();
      return;
    }
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState navigator = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(teamActionsProvider).renameTeam(widget.team.id, name);
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text('Takımın adı "$name" oldu.')));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = turkishMatchError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Takım adını değiştir'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextFormField(
              controller: _name,
              autofocus: true,
              enabled: !_busy,
              maxLength: 40,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Takım Adı',
                prefixIcon: Icon(Icons.shield_outlined),
              ),
              validator: (String? value) {
                if (value == null || value.trim().length < 3) {
                  return 'Takım adı en az 3 karakter olmalı.';
                }
                return null;
              },
              onFieldSubmitted: (_) => _save(),
            ),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 4),
            Text(
              'Yeni ad sahadaki takım listesinde, maç geçmişinde ve '
              'krallık tablosunda hemen görünür.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Vazgeç'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Kaydet'),
        ),
      ],
    );
  }
}

class _TeamHeader extends StatelessWidget {
  const _TeamHeader({required this.team, required this.isMine, this.isMember = false});

  final Team team;
  final bool isMine;
  final bool isMember;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: <Widget>[
            CircleAvatar(
              radius: 26,
              backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.12),
              child: Icon(Icons.shield_rounded, color: theme.colorScheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    team.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${team.played} maç · ${team.points} puan'
                    '${isMine ? ' · Kaptan' : (isMember ? ' · Üyesin' : '')}',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: <Widget>[
                      StatBadge.win(value: team.wins),
                      const SizedBox(width: 5),
                      StatBadge.draw(value: team.draws),
                      const SizedBox(width: 5),
                      StatBadge.loss(value: team.losses),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Oyuncu | Maç | Gol | Asist tablosu (gol sayısına göre sıralı).
class _RosterTable extends StatelessWidget {
  const _RosterTable({required this.players, this.linkedPlayerIds = const <String>{}});

  final List<TeamPlayer> players;

  /// Bir üyenin hesabına bağlı isimler (yanında küçük bir işaret çıkar).
  final Set<String> linkedPlayerIds;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<TeamPlayer> sorted = <TeamPlayer>[...players]..sort((TeamPlayer a, TeamPlayer b) {
        final int byGoals = b.goals.compareTo(a.goals);
        return byGoals != 0 ? byGoals : b.assists.compareTo(a.assists);
      });
    final TextStyle? head = theme.textTheme.labelSmall?.copyWith(
      fontWeight: FontWeight.w800,
      color: theme.colorScheme.onSurfaceVariant,
    );

    Widget cell(String text, {TextStyle? style}) => SizedBox(
          width: 44,
          child: Text(text, textAlign: TextAlign.center, style: style),
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(child: Text('OYUNCU', style: head)),
                cell('MAÇ', style: head),
                cell('GOL', style: head),
                cell('ASİST', style: head),
              ],
            ),
            const Divider(),
            for (final TeamPlayer p in sorted)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Row(
                        children: <Widget>[
                          Flexible(child: Text(p.fullName, overflow: TextOverflow.ellipsis)),
                          if (linkedPlayerIds.contains(p.id)) ...<Widget>[
                            const SizedBox(width: 4),
                            Tooltip(
                              message: 'Uygulamada üye',
                              child: Icon(
                                Icons.verified_rounded,
                                size: 15,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    cell('${p.appearances}'),
                    cell('${p.goals}', style: const TextStyle(fontWeight: FontWeight.w800)),
                    cell('${p.assists}'),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Programlanmış maç satırı; dokununca maç detayı.
class _UpcomingTile extends StatelessWidget {
  const _UpcomingTile({required this.match});

  final UpcomingMatch match;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.12),
          child: Icon(Icons.sports_soccer_rounded, color: theme.colorScheme.primary),
        ),
        title: Text(
          'vs ${match.opponentName}',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Text(<String>[
          DateFormat('d MMMM EEEE, HH:mm', 'tr_TR').format(match.matchDate),
          match.pitchName,
          if (match.teamSize != null) '${match.teamSize}v${match.teamSize}',
        ].join(' · ')),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => MatchDetailScreen(matchId: match.id)),
        ),
      ),
    );
  }
}
