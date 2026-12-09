import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/models.dart';
import '../../state/app_providers.dart';

/// Bildirime dokununca maç detayı mı açılsın, yoksa Maçlar sekmesindeki
/// kart mı yeterli?
///
/// * Sonuç bildirimleri her zaman detayı açar (onay/itiraz orada).
/// * Programlandı / hatırlatma / iptal: kaptanın aksiyon kartı Maçlar
///   sekmesinde duruyorsa orası yeterli. Kart yoksa (takım üyesiyiz ya da
///   maç iptal olmuş) detay açılır; yoksa kullanıcı boş bir sekmeye düşerdi.
Future<bool> shouldOpenMatchDetail(
  WidgetRef ref,
  NotificationKind kind,
  String? matchId,
) async {
  if (matchId == null || matchId.isEmpty) return false;
  if (kind == NotificationKind.matchCompleted) return true;
  if (!matchDetailKinds.contains(kind)) return false;
  try {
    final List<PendingMatch> pending = await ref.read(pendingMatchesProvider.future);
    return !pending.any((PendingMatch m) => m.id == matchId);
  } catch (_) {
    return true;
  }
}

/// Takım üyelerine de giden, maç detayıyla açılabilen bildirim türleri.
const Set<NotificationKind> matchDetailKinds = <NotificationKind>{
  NotificationKind.matchScheduled,
  NotificationKind.matchCancelled,
  NotificationKind.matchAutoCancelled,
};
