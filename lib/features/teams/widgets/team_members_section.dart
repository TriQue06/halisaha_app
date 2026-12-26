import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/services/invite_link_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/match_errors.dart';
import '../../../core/widgets/common_widgets.dart';
import '../../../core/widgets/whatsapp_icon.dart';
import '../../../models/models.dart';
import '../../../state/team_providers.dart';

/// Uygulamayı indirme sayfası (QR afişindekiyle aynı).
const String kAppDownloadUrl = 'https://trique06.github.io/halisaha_app/indir/';

/// WhatsApp'a yapıştırılacak davet mesajı.
///
/// Bağlantı uygulama yüklüyse doğrudan takıma katılma
/// ekranını açar; değilse kodu ve mağaza düğmelerini gösteren sayfayı.
String teamInviteMessage(String teamName, String code) =>
    '$teamName takımına katıl! ⚽\n'
    'Katılmak için dokun: ${InviteLinkService.linkFor(code)}\n'
    'Ya da Japon Kale\'de Profil → Takımlarım → "Davet koduyla katıl" '
    'kısmına bu kodu gir: ${formatInviteCode(code)}';

/// Kaptanın davet kodu penceresi: kopyala, WhatsApp'ta paylaş, yenile.
Future<void> showTeamInviteSheet(BuildContext context, Team team) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _InviteSheet(team: team),
  );
}

class _InviteSheet extends ConsumerStatefulWidget {
  const _InviteSheet({required this.team});

  final Team team;

  @override
  ConsumerState<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends ConsumerState<_InviteSheet> {
  bool _busy = false;

  Future<void> _share(String code) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final String text = teamInviteMessage(widget.team.name, code);
    final Uri uri = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}');
    bool opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      await Clipboard.setData(ClipboardData(text: text));
      messenger.showSnackBar(
        const SnackBar(content: Text('WhatsApp açılamadı; davet mesajı kopyalandı.')),
      );
    }
  }

  Future<void> _copy(String code) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(
      ClipboardData(text: teamInviteMessage(widget.team.name, code)),
    );
    messenger.showSnackBar(const SnackBar(content: Text('Davet mesajı kopyalandı.')));
  }

  Future<void> _reset() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Yeni kod oluşturulsun mu?'),
        content: const Text(
          'Eski kod artık çalışmaz. Takımdaki üyeler etkilenmez; yalnızca '
          'yeni katılacaklar yeni kodu kullanır.',
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Vazgeç')),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Yeni kod'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (!mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(teamActionsProvider).resetInviteCode(widget.team.id);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(turkishMatchError(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<String> codeAsync = ref.watch(teamInviteCodeProvider(widget.team.id));
    final String? code = codeAsync.valueOrNull;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Takımına arkadaşlarını ekle',
              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              'Kodla katılan oyuncular kadroya girer; maç programı, hatırlatma, '
              'iptal ve sonuç bildirimlerini alır. Maç teklifi için kaptan dahil '
              '$kMinRosterSize kişi gerekir. Teklif, onay ve skor kararları yine sende.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Center(
                child: codeAsync.when(
                  loading: () => const SizedBox(
                    height: 34,
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (Object e, _) => Text(
                    turkishMatchError(e),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                  data: (String c) => SelectableText(
                    formatInviteCode(c),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                      letterSpacing: 4,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: code == null || _busy ? null : () => _share(code),
              icon: const WhatsAppIcon(size: 20),
              label: const Text('WhatsApp\'ta paylaş'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.whatsApp,
                foregroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: code == null || _busy ? null : () => _copy(code),
                    icon: const Icon(Icons.copy_rounded),
                    label: const Text('Kopyala'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: code == null || _busy ? null : _reset,
                    icon: const Icon(Icons.autorenew_rounded),
                    label: const Text('Yeni kod'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "6 maç · 4 gol · 2 asist".
String playerStatsLabel(TeamPlayer p) =>
    '${p.appearances} maç · ${p.goals} gol · ${p.assists} asist';

/// Üyenin istatistik satırı (maç/gol/asist).
///
/// Sunucu kaptan için `player_id` döndürmüyor. Kadro yalnızca kaptan ve
/// üyelerden oluştuğu için, hiçbir üyeye bağlı olmayan tek satır kaptanındır.
TeamPlayer? playerForMember(
  TeamMember member,
  List<TeamMember> members,
  List<TeamPlayer> roster,
) {
  if (member.playerId != null) {
    for (final TeamPlayer p in roster) {
      if (p.id == member.playerId) return p;
    }
    return null;
  }
  if (!member.isCaptain) return null;
  final Set<String> linked = <String>{
    for (final TeamMember m in members)
      if (m.playerId != null) m.playerId!,
  };
  final List<TeamPlayer> rest =
      roster.where((TeamPlayer p) => !linked.contains(p.id)).toList(growable: false);
  return rest.length == 1 ? rest.first : null;
}

/// Takım profilindeki "Kadro" bölümü, takımın içindekiler için: fotoğraf,
/// isim, görev ve maç/gol/asist. (Dışarıdan bakanlar [TeamPlayer] listesini
/// görür; üye bilgilerini sunucu yalnızca takıma veriyor.)
///
/// Kaptan üyeyi çıkarabilir; üye takımdan ayrılabilir. Bu ekrandaki tek
/// "Davet et" düğmesi buradadır.
class TeamMembersSection extends ConsumerWidget {
  const TeamMembersSection({
    super.key,
    required this.team,
    required this.isCaptain,
  });

  final Team team;
  final bool isCaptain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<TeamMember>> async = ref.watch(teamMembersProvider(team.id));
    final List<TeamMember> members = async.valueOrNull ?? const <TeamMember>[];
    final List<TeamPlayer> roster =
        ref.watch(teamRosterProvider(team.id)).valueOrNull ?? const <TeamPlayer>[];
    final int memberCount = members.where((TeamMember m) => !m.isCaptain).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SectionHeader(
          title: 'Kadro',
          subtitle: '${async.hasValue ? members.length : team.rosterSize} üye',
          icon: Icons.groups_rounded,
          action: isCaptain
              ? TextButton.icon(
                  onPressed: () => showTeamInviteSheet(context, team),
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                  label: const Text('Davet et'),
                )
              : null,
        ),
        if (async.isLoading && !async.hasValue)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (async.hasError && !async.hasValue)
          EmptyState(
            icon: Icons.cloud_off_rounded,
            title: 'Kadro yüklenemedi',
            message: turkishMatchError(async.error!),
            compact: true,
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Card(
              child: Column(
                children: <Widget>[
                  for (final TeamMember m in members)
                    _MemberTile(
                      team: team,
                      member: m,
                      isCaptain: isCaptain,
                      stats: playerForMember(m, members, roster),
                    ),
                  if (isCaptain && memberCount == 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                      child: Text(
                        'Henüz üye yok. "Davet et" ile kodu WhatsApp grubunuza at; '
                        'katılan herkes kadroya girer.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _MemberTile extends ConsumerWidget {
  const _MemberTile({
    required this.team,
    required this.member,
    required this.isCaptain,
    this.stats,
  });

  final Team team;
  final TeamMember member;
  final bool isCaptain;

  /// Maç/gol/asist; henüz yüklenmediyse null.
  final TeamPlayer? stats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final String role = member.isCaptain ? 'Kaptan' : 'Üye';
    final TeamPlayer? player = stats;
    final String subtitle = player == null ? role : '$role · ${playerStatsLabel(player)}';

    Widget? trailing;
    if (member.isMe && !member.isCaptain) {
      trailing = PopupMenuButton<String>(
        tooltip: 'Seçenekler',
        onSelected: (String v) {
          if (v == 'leave') _leave(context, ref);
        },
        itemBuilder: (_) => const <PopupMenuEntry<String>>[
          PopupMenuItem<String>(value: 'leave', child: Text('Takımdan ayrıl')),
        ],
      );
    } else if (isCaptain && !member.isCaptain) {
      trailing = IconButton(
        tooltip: 'Takımdan çıkar',
        icon: const Icon(Icons.person_remove_outlined),
        onPressed: () => _remove(context, ref),
      );
    }

    return ListTile(
      leading: CircleAvatar(
        backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.12),
        foregroundImage: (member.avatarUrl?.isNotEmpty ?? false)
            ? NetworkImage(member.avatarUrl!)
            : null,
        child: Icon(
          member.isCaptain ? Icons.star_rounded : Icons.person_rounded,
          color: theme.colorScheme.primary,
        ),
      ),
      title: Text(member.isMe ? '${member.displayName} (sen)' : member.displayName),
      subtitle: Text(subtitle),
      trailing: trailing,
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final TeamActions actions = ref.read(teamActionsProvider);
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('${member.displayName} çıkarılsın mı?'),
        content: const Text(
          'Kadrodan çıkarılır ve takımın maç bildirimleri artık ona gitmez. '
          'Geçmiş gol ve asistleri silinmez.',
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Çıkar')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await actions.removeMember(team.id, member.userId);
      messenger.showSnackBar(SnackBar(content: Text('${member.displayName} takımdan çıkarıldı.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(turkishMatchError(e))));
    }
  }

  Future<void> _leave(BuildContext context, WidgetRef ref) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final TeamActions actions = ref.read(teamActionsProvider);
    final NavigatorState navigator = Navigator.of(context);
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('${team.name} takımından ayrılıyor musun?'),
        content: const Text(
          'Kadrodan çıkarsın ve bu takımın maç bildirimleri artık sana gelmez. '
          'Kadro 7 kişinin altına düşerse takım yeni maç teklifi gönderip '
          'alamaz. Tekrar katılmak için kaptandan kodu istemen gerekir.',
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Ayrıl')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await actions.leaveTeam(team.id);
      messenger.showSnackBar(SnackBar(content: Text('${team.name} takımından ayrıldın.')));
      if (navigator.canPop()) navigator.pop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(turkishMatchError(e))));
    }
  }
}

/// Kadro 7 kişiye ulaşmadıysa gösterilen ilerleme kartı. Davet düğmesi
/// hemen altındaki "Kadro" başlığında.
class RosterProgressCard extends StatelessWidget {
  const RosterProgressCard({super.key, required this.team, required this.isCaptain});

  final Team team;
  final bool isCaptain;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final int size = team.rosterSize.clamp(0, kMinRosterSize);
    final int missing = team.missingMembers;
    return Card(
      color: theme.colorScheme.primary.withValues(alpha: 0.06),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.groups_rounded, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Kadro $size/$kMinRosterSize',
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: size / kMinRosterSize,
                minHeight: 8,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isCaptain
                  ? 'Maç teklifi gönderip alabilmek için $missing kişi daha davet et. '
                      'Arkadaşların kodla katılınca kadroya girer.'
                  : 'Maç teklifi için $missing kişi daha katılmalı. Kaptandan davet '
                      'kodunu isteyip arkadaşlarınla paylaşabilirsin.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
