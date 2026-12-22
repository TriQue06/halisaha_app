import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/match_errors.dart';
import '../../models/models.dart';
import '../../state/team_providers.dart';
import 'team_profile_screen.dart';

/// Davet koduyla takıma katılma.
///
/// 1. Kaptanın paylaştığı kodu gir.
/// 2. Takımı ve kadroyu gör, "Kadrodaki hangi isim sensin?" sorusunu yanıtla:
///    kadrodaki ismini seç (o ismin gol/asistleri senin olur), kadroya kendini
///    ekle ya da sadece takip et.
class JoinTeamScreen extends ConsumerStatefulWidget {
  const JoinTeamScreen({super.key, this.initialCode, this.fromLink = false});

  /// Bağlantıdan gelindiyse kod hazır gelir.
  final String? initialCode;

  /// Davet bağlantısıyla açıldı: kod alanı gösterilmez, doğrudan takım ve
  /// "Kadrodaki hangi isim sensin?" listesi gelir. Kod geçersizse alan açılır.
  final bool fromLink;

  @override
  ConsumerState<JoinTeamScreen> createState() => _JoinTeamScreenState();
}

/// Kullanıcının kadrodaki karşılığı.
enum _Choice { player, addMe, follow }

class _JoinTeamScreenState extends ConsumerState<JoinTeamScreen> {
  late final TextEditingController _code =
      TextEditingController(text: widget.initialCode ?? '');
  TeamInvitePreview? _preview;
  _Choice? _choice;
  String? _playerId;
  bool _busy = false;
  String? _error;

  /// Bağlantıyla gelindiğinde kod alanı gizli; bir sorun olursa açılır.
  late bool _showCodeInput = !widget.fromLink;

  @override
  void initState() {
    super.initState();
    if (normalizeInviteCode(_code.text).length == 8) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _lookup());
    }
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _lookup() async {
    final String code = normalizeInviteCode(_code.text);
    if (code.length != 8) {
      setState(() => _error = 'Davet kodu 8 karakter olmalı.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final TeamInvitePreview preview =
          await ref.read(teamRepositoryProvider).previewInvite(code);
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _choice = null;
        _playerId = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = turkishMatchError(e);
        _showCodeInput = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _join() async {
    final TeamInvitePreview? preview = _preview;
    if (preview == null || _choice == null) return;
    if (_choice == _Choice.player && _playerId == null) return;

    final NavigatorState navigator = Navigator.of(context);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final String teamId = await ref.read(teamActionsProvider).joinTeam(
            _code.text,
            playerId: _choice == _Choice.player ? _playerId : null,
            addMe: _choice == _Choice.addMe,
          );
      messenger.showSnackBar(
        SnackBar(content: Text('${preview.teamName} takımına katıldın. Maç haberleri artık sana da gelecek.')),
      );
      navigator.pushReplacement(
        MaterialPageRoute<void>(builder: (_) => TeamProfileScreen(teamId: teamId)),
      );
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
    final ThemeData theme = Theme.of(context);
    final TeamInvitePreview? preview = _preview;

    return Scaffold(
      appBar: AppBar(title: const Text('Takıma Katıl')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: <Widget>[
          if (_showCodeInput) ...<Widget>[
            Text(
              'Kaptanından takımın davet kodunu iste. Katılınca maç programı, '
              'hatırlatmalar, iptal ve sonuç bildirimleri sana da gelir.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _code,
                    enabled: !_busy,
                    autofocus: widget.initialCode == null,
                    textCapitalization: TextCapitalization.characters,
                    maxLength: 9,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9-]')),
                    ],
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Davet kodu',
                      hintText: 'ABCD-2345',
                      prefixIcon: Icon(Icons.vpn_key_outlined),
                      counterText: '',
                    ),
                    onChanged: (_) {
                      if (_preview != null) setState(() => _preview = null);
                    },
                    onSubmitted: (_) => _lookup(),
                  ),
                ),
                const SizedBox(width: 10),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: FilledButton(
                    onPressed: _busy ? null : _lookup,
                    child: const Text('Bul'),
                  ),
                ),
              ],
            ),
          ],
          if (_error != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          if (_busy && preview == null)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (preview != null) ...<Widget>[
            const SizedBox(height: 18),
            _TeamCard(preview: preview),
            const SizedBox(height: 12),
            if (preview.isCaptain || preview.isMember)
              _AlreadyIn(preview: preview)
            else ...<Widget>[
              Text(
                'Kadrodaki hangi isim sensin?',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 2),
              Text(
                'İsmini seçersen o ismin geçmiş maç, gol ve asistleri hesabına bağlanır.',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              Card(
                child: Column(
                  children: <Widget>[
                    for (final InviteRosterSlot slot in preview.roster)
                      _ChoiceTile(
                        selected: _choice == _Choice.player && _playerId == slot.playerId,
                        enabled: !slot.claimed && !_busy,
                        title: slot.displayName,
                        subtitle: slot.claimed ? 'Başka bir üyeye bağlı' : null,
                        onTap: () => setState(() {
                          _choice = _Choice.player;
                          _playerId = slot.playerId;
                        }),
                      ),
                    const Divider(height: 1),
                    _ChoiceTile(
                      selected: _choice == _Choice.addMe,
                      enabled: !_busy,
                      title: 'Kadroda yokum, beni ekle',
                      subtitle: 'Profilindeki adınla kadroya eklenirsin.',
                      onTap: () => setState(() {
                        _choice = _Choice.addMe;
                        _playerId = null;
                      }),
                    ),
                    _ChoiceTile(
                      selected: _choice == _Choice.follow,
                      enabled: !_busy,
                      title: 'Sadece takip et',
                      subtitle: 'Kadroya girmeden maç haberlerini alırsın.',
                      onTap: () => setState(() {
                        _choice = _Choice.follow;
                        _playerId = null;
                      }),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy || _choice == null ? null : _join,
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.group_add_rounded),
                label: Text('${preview.teamName} takımına katıl'),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _TeamCard extends StatelessWidget {
  const _TeamCard({required this.preview});

  final TeamInvitePreview preview;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: <Widget>[
            CircleAvatar(
              radius: 24,
              backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.12),
              child: Icon(Icons.shield_rounded, color: theme.colorScheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    preview.teamName,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${preview.pitchName} · Kaptan: ${preview.captainName}',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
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

class _AlreadyIn extends StatelessWidget {
  const _AlreadyIn({required this.preview});

  final TeamInvitePreview preview;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          preview.isCaptain ? 'Bu takımın kaptanı zaten sensin.' : 'Zaten bu takımın üyesisin.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => TeamProfileScreen(teamId: preview.teamId),
            ),
          ),
          child: const Text('Takıma git'),
        ),
      ],
    );
  }
}

/// Tek seçimli liste satırı (Radio API'sinin sürüm farklarından bağımsız).
class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.selected,
    required this.enabled,
    required this.title,
    required this.onTap,
    this.subtitle,
  });

  final bool selected;
  final bool enabled;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ListTile(
      dense: true,
      enabled: enabled,
      selected: selected,
      onTap: enabled ? onTap : null,
      leading: Icon(
        selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
        color: selected ? scheme.primary : null,
      ),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
    );
  }
}
