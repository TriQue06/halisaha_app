import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/match_errors.dart';
import '../../../core/utils/phone_launcher.dart';
import '../../../core/widgets/common_widgets.dart';
import '../../../models/models.dart';
import '../../../state/app_providers.dart';
import '../../../state/team_providers.dart';

/// İletişim bilgisi ve puan verme aksiyonlarını içeren alt sayfa.
void showGoalkeeperContactSheet(BuildContext context, WidgetRef ref, Goalkeeper goalkeeper) {
  showModalBottomSheet<void>(
    context: context,
    builder: (BuildContext sheetContext) {
      final ThemeData theme = Theme.of(sheetContext);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                goalkeeper.fullName,
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              RatingStars(rating: goalkeeper.rating, ratingCount: goalkeeper.ratingCount),
              const SizedBox(height: 18),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.phone_rounded),
                title: Text(goalkeeper.phone),
                subtitle: const Text('Telefon numarası'),
                trailing: FilledButton.icon(
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    PhoneLauncher.call(context, goalkeeper.phone);
                  },
                  icon: const Icon(Icons.phone_rounded, size: 16),
                  label: const Text('Ara'),
                ),
              ),
              const Divider(height: 24),
              Text(
                'Bu kaleciyle oynadıysanız puan verebilirsiniz.',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: <Widget>[
                  for (int star = 1; star <= 5; star++)
                    IconButton(
                      onPressed: () async {
                        Navigator.of(sheetContext).pop();
                        final ScaffoldMessengerState messenger =
                            ScaffoldMessenger.of(context);
                        try {
                          await ref.read(repositoryProvider).rateGoalkeeper(
                                goalkeeperId: goalkeeper.id,
                                rating: star,
                              );
                          ref.invalidate(goalkeepersProvider);
                          ref.invalidate(playerProfileProvider);
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                '${goalkeeper.fullName} için $star puan verildi.',
                              ),
                            ),
                          );
                        } catch (error) {
                          messenger.showSnackBar(
                            SnackBar(content: Text('Puan verilemedi. ${turkishMatchError(error)}')),
                          );
                        }
                      },
                      icon: const Icon(Icons.star_rounded, size: 30),
                      color: theme.colorScheme.onSurfaceVariant,
                      tooltip: '$star puan',
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
