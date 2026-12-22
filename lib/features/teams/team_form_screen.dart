import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/match_errors.dart';
import '../../models/models.dart';
import '../../state/app_providers.dart';
import '../../state/team_providers.dart';
import '../profile/widgets/phone_editor.dart';
import 'team_profile_screen.dart';

/// Bu sahaya takım kurma: yalnızca ad.
///
/// Kadro isimle yazılmaz; kaptan takıma kendiliğinden girer, arkadaşları
/// davet koduyla katılır. Maç teklifi için kaptan dahil 7 üye gerekir.
class TeamFormScreen extends ConsumerStatefulWidget {
  const TeamFormScreen.create({super.key, required this.pitch});

  final Pitch pitch;

  @override
  ConsumerState<TeamFormScreen> createState() => _TeamFormScreenState();
}

class _TeamFormScreenState extends ConsumerState<TeamFormScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _name = TextEditingController();
  bool _isBusy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState navigator = Navigator.of(context);
    final TeamActions actions = ref.read(teamActionsProvider);
    setState(() => _isBusy = true);

    try {
      final Team team = await actions.createTeam(
        pitchId: widget.pitch.id,
        name: _name.text,
      );
      messenger.showSnackBar(
        SnackBar(content: Text('${widget.pitch.name} sahasına takımın kaydedildi.')),
      );
      // Takım sayfası davet penceresiyle açılır: sıradaki iş kadroyu kurmak.
      navigator.pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => TeamProfileScreen(teamId: team.id, openInvite: true),
        ),
      );
    } catch (error) {
      if (mounted) setState(() => _isBusy = false);
      messenger.showSnackBar(SnackBar(content: Text(turkishMatchError(error))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    // Numara olmadan takım kurulamaz (veritabanı da reddediyor).
    final bool hasPhone = (ref.watch(currentUserProvider)?.phone ?? '').isNotEmpty;
    final bool canSubmit = !_isBusy && hasPhone;

    return Scaffold(
      appBar: AppBar(title: const Text('Takımını Oluştur')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: <Widget>[
            Text(
              widget.pitch.name,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Takım Adı',
                hintText: 'Örn. Bornova Kartalları',
                prefixIcon: Icon(Icons.shield_outlined),
              ),
              validator: (String? value) {
                if (value == null || value.trim().length < 3) {
                  return 'Takım adı en az 3 karakter olmalı.';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            // Numara elle girilmiyor: profildeki numara kullanılır.
            const ContactPhoneNotice(label: 'Takım iletişim numarası'),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(Icons.groups_rounded, color: theme.colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Kadroyu arkadaşların kurar: takımı kaydedince bir davet '
                      'kodu alırsın, WhatsApp grubunuza atarsın. Maç teklifi '
                      'gönderip alabilmek için seninle birlikte en az '
                      '$kMinRosterSize kişi olmalısınız.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: canSubmit ? _submit : null,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              child: _isBusy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Takımı Kaydet'),
            ),
          ],
        ),
      ),
    );
  }
}
