import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/services/invite_link_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/match_errors.dart';
import '../../../core/widgets/common_widgets.dart';
import '../../../models/models.dart';
import '../../../state/team_providers.dart';

/// Uygulamayı indirme sayfası (QR afişindekiyle aynı).
const String kAppDownloadUrl = 'https://trique06.github.io/halisaha_app/indir/';

/// WhatsApp'a yapıştırılacak davet mesajı.
///
/// Bağlantı uygulama yüklüyse doğrudan "Kadrodaki hangi isim sensin?"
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
              'Kodla katılan oyuncular maç programı, hatırlatma, iptal ve sonuç '
              'bildirimlerini alır. Teklif, onay ve skor gibi kararlar yine sende.',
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
              icon: const FaIcon(FontAwesomeIcons.whatsapp, size: 20),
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

/// Takım profilindeki "Üyeler" bölümü. Yalnızca kaptan ve üyeler görür.
///
/// Kaptan üyeyi çıkarabilir; üye kadrodaki ismini değiştirebilir ya da
/// takımdan ayrılabilir.
class TeamMembersSection extends ConsumerWidget {
  const TeamMembersSection({
    super.key,
    required this.team,
    required this.isCaptain,
    required this.roster,
  });

  final Team team;
  final bool isCaptain;
  final List<TeamPlayer> roster;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<TeamMember>> async = ref.watch(teamMembersProvider(team.id));
    final List<TeamMember> members = async.valueOrNull ?? const <TeamMember>[];
    final int memberCount = members.where((TeamMember m) => !m.isCaptain).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SectionHeader(
          title: 'Üyeler',
          subtitle: async.hasValue ? '$memberCount üye + kaptan' : null,
          icon: Icons.how_to_reg_rounded,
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
            title: 'Üyeler yüklenemedi',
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
                    _MemberTile(team: team, member: m, isCaptain: isCaptain, roster: roster),
                  if (isCaptain && memberCount == 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                      child: Text(
                        'Henüz üye yok. "Davet et" ile kodu WhatsApp grubunuza at; '
                        'katılanlara maç bildirimleri gider.',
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
    required this.roster,
  });

  final Team team;
  final TeamMember member;
  final bool isCaptain;
  final List<TeamPlayer> roster;

  String? get _playerName {
    final String? id = member.playerId;
    if (id == null) return null;
    for (final TeamPlayer p in roster) {
      if (p.id == id) return p.displayName;
    }
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final String? playerName = _playerName;
    final String subtitle = member.isCaptain
        ? 'Kaptan'
        : (playerName != null ? 'Kadroda: $playerName' : 'Takip ediyor');

    Widget? trailing;
    if (member.isMe && !member.isCaptain) {
      trailing = PopupMenuButton<String>(
        tooltip: 'Seçenekler',
        onSelected: (String v) {
          if (v == 'player') _pickMyPlayer(context, ref);
          if (v == 'leave') _leave(context, ref);
        },
        itemBuilder: (_) => const <PopupMenuEntry<String>>[
          PopupMenuItem<String>(value: 'player', child: Text('Kadrodaki ismimi değiştir')),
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
          'Takımın maç bildirimleri artık ona gitmez. Kadrodaki ismi ve '
          'istatistikleri yerinde kalır.',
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
          'Bu takımın maç bildirimleri artık sana gelmez. Tekrar katılmak için '
          'kaptandan kodu istemen gerekir.',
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

  Future<void> _pickMyPlayer(BuildContext context, WidgetRef ref) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final TeamActions actions = ref.read(teamActionsProvider);
    final List<TeamMember> members =
        ref.read(teamMembersProvider(team.id)).valueOrNull ?? const <TeamMember>[];
    final Set<String> taken = <String>{
      for (final TeamMember m in members)
        if (!m.isMe && m.playerId != null) m.playerId!,
    };

    // Seçim: oyuncu id'si; '' = bağlantıyı kaldır; null = vazgeçti.
    final String? picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (BuildContext ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: ListView(
            shrinkWrap: true,
            children: <Widget>[
              const ListTile(
                title: Text(
                  'Kadrodaki hangi isim sensin?',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              for (final TeamPlayer p in roster)
                ListTile(
                  enabled: !taken.contains(p.id),
                  leading: Icon(
                    p.id == member.playerId
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                  ),
                  title: Text(p.displayName),
                  subtitle: taken.contains(p.id) ? const Text('Başka bir üyeye bağlı') : null,
                  onTap: () => Navigator.of(ctx).pop(p.id),
                ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(
                  member.playerId == null
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                ),
                title: const Text('Kadroda değilim, sadece takip ediyorum'),
                onTap: () => Navigator.of(ctx).pop(''),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || picked == (member.playerId ?? '')) return;
    try {
      await actions.setMyPlayer(team.id, picked.isEmpty ? null : picked);
      messenger.showSnackBar(const SnackBar(content: Text('Kadrodaki ismin güncellendi.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(turkishMatchError(e))));
    }
  }
}
