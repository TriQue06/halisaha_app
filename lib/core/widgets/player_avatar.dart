import 'package:flutter/material.dart';

/// Oyuncu fotoğrafı; yoksa (ya da yüklenemezse) simge.
class PlayerAvatar extends StatelessWidget {
  const PlayerAvatar({
    super.key,
    this.url,
    this.radius = 20,
    this.icon = Icons.person_rounded,
  });

  final String? url;
  final double radius;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String photo = url ?? '';
    final bool hasPhoto = photo.isNotEmpty;
    return CircleAvatar(
      radius: radius,
      backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.12),
      foregroundImage: hasPhoto ? NetworkImage(photo) : null,
      // Bağlantı bozuksa sessizce simgeye dön.
      onForegroundImageError: hasPhoto ? (Object _, StackTrace? __) {} : null,
      child: Icon(icon, size: radius * 1.1, color: theme.colorScheme.primary),
    );
  }
}
