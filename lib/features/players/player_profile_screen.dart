import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/match_errors.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/player_avatar.dart';
import '../../data/moderation_repository.dart';
import '../../models/models.dart';
import '../../state/team_providers.dart';
import '../goalkeepers/widgets/goalkeeper_contact_sheet.dart';
import '../moderation/report_action_sheet.dart';
import '../teams/team_profile_screen.dart';

/// Oyuncu profilini açar. Kullanıcı biliniyorsa [userId], yalnızca kadro
/// satırı biliniyorsa (maç kadrosu) [playerId] verilir.
Future<void> openPlayerProfile(BuildContext context, {String? userId, String? playerId}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PlayerProfileScreen(userId: userId, playerId: playerId),
    ),
  );
}

/// Herkese açık oyuncu profili: fotoğraf, ad, toplam maç/gol/asist, takımlar
/// ve varsa kaleci ilanı. Telefon ve soyad burada gösterilmez.
class PlayerProfileScreen extends ConsumerWidget {
  const PlayerProfileScreen({super.key, this.userId, this.playerId});

  final String? userId;
  final String? playerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PlayerProfileKey key = (userId: userId, playerId: playerId);
    final AsyncValue<PlayerProfile?> async = ref.watch(playerProfileProvider(key));
    final PlayerProfile? loaded = async.valueOrNull;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Oyuncu Profili'),
        actions: <Widget>[
          // Kendi profilimde kendiliğinden gizlenir.
          if (loaded != null)
            ModerationMenuButton(
              userId: loaded.userId,
              displayName: loaded.displayName,
              reportContext: ReportContext.player,
              iconSize: 24,
            ),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object e, _) => Center(
          child: EmptyState(
            icon: Icons.cloud_off_rounded,
            title: 'Profil yüklenemedi',
            message: turkishMatchError(e),
            action: FilledButton(
              onPressed: () => ref.invalidate(playerProfileProvider(key)),
              child: const Text('Tekrar dene'),
            ),
          ),
        ),
        data: (PlayerProfile? p) => p == null
            ? const Center(
                child: EmptyState(
                  icon: Icons.person_off_outlined,
                  title: 'Profil görüntülenemiyor',
                  message: 'Bu oyuncunun hesabı artık yok ya da profili sana kapalı.',
                ),
              )
            : RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(playerProfileProvider(key));
                  await ref.read(playerProfileProvider(key).future);
                },
                child: PlayerProfileView(
                  profile: p,
                  onTeam: (String teamId) => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => TeamProfileScreen(teamId: teamId),
                    ),
                  ),
                  onContact: (Goalkeeper g) => showGoalkeeperContactSheet(context, ref, g),
                ),
              ),
      ),
    );
  }
}

/// Profilin içeriği (veri dışarıdan verilir).
class PlayerProfileView extends StatelessWidget {
  const PlayerProfileView({
    super.key,
    required this.profile,
    required this.onTeam,
    required this.onContact,
  });

  final PlayerProfile profile;
  final ValueChanged<String> onTeam;
  final ValueChanged<Goalkeeper> onContact;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Goalkeeper? keeper = profile.goalkeeper;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 28),
      children: <Widget>[
        const SizedBox(height: 20),
        Center(child: PlayerAvatar(url: profile.avatarUrl, radius: 56)),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            profile.isMe ? '${profile.displayName} (sen)' : profile.displayName,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Row(
                children: <Widget>[
                  _Total(label: 'Maç', value: profile.appearances),
                  _Total(label: 'Gol', value: profile.goals),
                  _Total(label: 'Asist', value: profile.assists),
                ],
              ),
            ),
          ),
        ),
        if (keeper != null) ...<Widget>[
          const SectionHeader(title: 'Kaleci', icon: Icons.sports_mma_rounded),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _KeeperCard(
              keeper: keeper,
              onContact: profile.isMe ? null : () => onContact(keeper),
            ),
          ),
        ],
        const SectionHeader(title: 'Takımları', icon: Icons.shield_rounded),
        if (profile.teams.isEmpty)
          const EmptyState(
            icon: Icons.shield_outlined,
            title: 'Şu an bir takımı yok',
            compact: true,
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: <Widget>[
                  for (final PlayerTeam t in profile.teams)
                    ListTile(
                      onTap: () => onTeam(t.teamId),
                      leading: const PlayerAvatar(icon: Icons.shield_rounded),
                      title: Text(t.teamName, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${t.isCaptain ? 'Kaptan · ' : ''}${t.pitchName}\n'
                        '${t.appearances} maç · ${t.goals} gol · ${t.assists} asist',
                      ),
                      isThreeLine: true,
                      trailing: const Icon(Icons.chevron_right_rounded),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Total extends StatelessWidget {
  const _Total({required this.label, required this.value});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Expanded(
      child: Column(
        children: <Widget>[
          Text(
            '$value',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w900,
              color: theme.colorScheme.primary,
            ),
          ),
          Text(
            label,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _KeeperCard extends StatelessWidget {
  const _KeeperCard({required this.keeper, required this.onContact});

  final Goalkeeper keeper;

  /// Kendi ilanımda null: düğme gösterilmez.
  final VoidCallback? onContact;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                RatingStars(rating: keeper.rating, ratingCount: keeper.ratingCount),
                const Spacer(),
                if (keeper.isAvailable)
                  const InfoPill(label: 'Müsait', icon: Icons.circle, color: Color(0xFF17A45C)),
              ],
            ),
            if (keeper.districts.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final String d in keeper.districts)
                    InfoPill(label: d, color: theme.colorScheme.onSurfaceVariant),
                ],
              ),
            ],
            if (keeper.about.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Text(keeper.about, style: theme.textTheme.bodyMedium),
            ],
            if (onContact != null) ...<Widget>[
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: onContact,
                icon: const Icon(Icons.phone_rounded, size: 18),
                label: const Text('İletişime Geç'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
