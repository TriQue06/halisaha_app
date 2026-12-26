import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/match_errors.dart';
import '../../core/widgets/common_widgets.dart';
import '../../data/moderation_repository.dart';
import '../../models/models.dart';
import '../../state/app_providers.dart';
import '../moderation/report_action_sheet.dart';
import '../players/player_profile_screen.dart';
import 'widgets/district_picker.dart';
import 'widgets/goalkeeper_card.dart';
import 'widgets/goalkeeper_contact_sheet.dart';

/// Kaleci Arama sekmesi.
///
/// Liste Supabase'deki `goalkeeper_profiles` view'ından gelir; ilçe filtresi
/// veritabanı tarafında uygulanır. Aşağı çekerek yenilenebilir.
class GoalkeepersScreen extends ConsumerWidget {
  const GoalkeepersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? selectedDistrict = ref.watch(selectedDistrictProvider);
    final bool onlyAvailable = ref.watch(onlyAvailableGoalkeepersProvider);
    final AsyncValue<List<Goalkeeper>> goalkeepers = ref.watch(goalkeepersProvider).whenData(
          (List<Goalkeeper> all) => onlyAvailable
              ? all.where((Goalkeeper g) => g.isAvailable).toList(growable: false)
              : all,
        );
    final ThemeData theme = Theme.of(context);

    Future<void> refresh() async {
      ref.invalidate(goalkeepersProvider);
      await ref.read(goalkeepersProvider.future);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Kaleciler'),
        actions: <Widget>[
          IconButton(
            onPressed: refresh,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Yenile',
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          // --- İlçe filtresi -------------------------------------------
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: DistrictSelectorButton(
              selectedDistrict: selectedDistrict,
              onChanged: (String? district) =>
                  ref.read(selectedDistrictProvider.notifier).state = district,
            ),
          ),

          // --- Sonuç sayısı --------------------------------------------
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
            child: Row(
              children: <Widget>[
                Text(
                  selectedDistrict == null
                      ? 'Tüm İzmir'
                      : '$selectedDistrict bölgesinde oynayanlar',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                FilterChip(
                  label: const Text('Müsait'),
                  selected: onlyAvailable,
                  visualDensity: VisualDensity.compact,
                  onSelected: (bool v) =>
                      ref.read(onlyAvailableGoalkeepersProvider.notifier).state = v,
                ),
                const SizedBox(width: 8),
                goalkeepers.when(
                  loading: () => const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  error: (_, __) => const SizedBox.shrink(),
                  data: (List<Goalkeeper> list) => Text(
                    '${list.length} kaleci',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // --- Kaleci listesi ------------------------------------------
          Expanded(
            child: RefreshIndicator(
              onRefresh: refresh,
              child: goalkeepers.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (Object error, StackTrace stack) => _ErrorView(
                  message: turkishMatchError(error),
                  onRetry: refresh,
                ),
                data: (List<Goalkeeper> list) {
                  if (list.isEmpty) {
                    // AlwaysScrollable: liste boşken de aşağı çekilebilsin.
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: <Widget>[
                        const SizedBox(height: 40),
                        EmptyState(
                          icon: Icons.sports_mma_outlined,
                          title: selectedDistrict == null
                              ? 'Henüz kayıtlı kaleci yok'
                              : '$selectedDistrict için kaleci bulunamadı',
                          message: selectedDistrict == null
                              ? 'İlk kaleci sen ol: Profilim → Kaleci Profilim.'
                              : 'Farklı bir ilçe seçebilir veya filtreyi kaldırabilirsin.',
                          action: selectedDistrict == null
                              ? null
                              : OutlinedButton(
                                  onPressed: () => ref
                                      .read(selectedDistrictProvider.notifier)
                                      .state = null,
                                  child: const Text('Filtreyi Temizle'),
                                ),
                        ),
                      ],
                    );
                  }

                  return ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (BuildContext context, int index) {
                      final Goalkeeper goalkeeper = list[index];
                      return GoalkeeperCard(
                        goalkeeper: goalkeeper,
                        onOpenProfile: () => openPlayerProfile(context, userId: goalkeeper.id),
                        onContact: () => showGoalkeeperContactSheet(context, ref, goalkeeper),
                        menu: ModerationMenuButton(
                          userId: goalkeeper.id,
                          displayName: goalkeeper.fullName,
                          reportContext: ReportContext.goalkeeper,
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Veri çekilemediğinde gösterilen, yeniden denenebilir hata görünümü.
class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: <Widget>[
        const SizedBox(height: 40),
        EmptyState(
          icon: Icons.cloud_off_rounded,
          title: 'Kaleciler yüklenemedi',
          message: message,
          action: FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Tekrar Dene'),
          ),
        ),
      ],
    );
  }
}
