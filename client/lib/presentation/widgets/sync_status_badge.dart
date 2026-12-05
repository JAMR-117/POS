import 'package:flutter/material.dart';
import '../../data/sync/sync_models.dart';
import '../../data/sync/sync_worker.dart';

class SyncStatusBadge extends StatelessWidget {
  final SyncWorker syncWorker;
  final bool onDarkBackground;

  const SyncStatusBadge({
    super.key,
    required this.syncWorker,
    this.onDarkBackground = false,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: syncWorker,
      builder: (context, _) {
        final status = syncWorker.status;
        final pending = syncWorker.pendingCount;

        Color badgeColor;
        Color lightBg;
        Color lightBorder;
        IconData badgeIcon;
        String label;

        switch (status) {
          case SyncStatusState.synced:
            badgeColor = const Color(0xFF1B5E20);
            lightBg = const Color(0xFFE8F5E9);
            lightBorder = const Color(0xFF81C784);
            badgeIcon = Icons.cloud_done;
            label = 'En línea';
            break;
          case SyncStatusState.syncing:
            badgeColor = const Color(0xFF01579B);
            lightBg = const Color(0xFFE1F5FE);
            lightBorder = const Color(0xFF4FC3F7);
            badgeIcon = Icons.sync;
            label = 'Sincronizando...';
            break;
          case SyncStatusState.pendingSync:
            badgeColor = const Color(0xFFE65100);
            lightBg = const Color(0xFFFFF3E0);
            lightBorder = const Color(0xFFFFB74D);
            badgeIcon = Icons.cloud_upload;
            label = 'Pendientes: $pending';
            break;
          case SyncStatusState.offline:
            badgeColor = const Color(0xFFB71C1C);
            lightBg = const Color(0xFFFFEBEE);
            lightBorder = const Color(0xFFEF9A9A);
            badgeIcon = Icons.cloud_off;
            label = pending > 0 ? 'Sin red ($pending)' : 'Sin red';
            break;
        }

        final Color bgColor = onDarkBackground ? lightBg : badgeColor.withValues(alpha: 0.12);
        final Color borderColor = onDarkBackground ? lightBorder : badgeColor.withValues(alpha: 0.4);

        return Tooltip(
          message: 'Estado de sincronización central (Fase 3 Outbox)',
          child: InkWell(
            onTap: () => syncWorker.processPendingQueue(),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(badgeIcon, size: 14, color: badgeColor),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      color: badgeColor,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}