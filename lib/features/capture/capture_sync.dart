import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../capture/capture_controller.dart';
import '../../capture/capture_platform.dart';
import '../../l10n/gen/app_localizations.dart';

/// Records the payments that came while the app was closed: on start and
/// every time the user returns.
class CaptureSync extends ConsumerStatefulWidget {
  const CaptureSync({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<CaptureSync> createState() => _CaptureSyncState();
}

class _CaptureSyncState extends ConsumerState<CaptureSync> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // The user may be back from the system settings.
      ref.invalidate(captureAccessProvider);
      _sync();
    }
  }

  void _sync() {
    if (mounted) {
      ref.read(captureProvider.notifier).sync(AppLocalizations.of(context));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (CapturePlatform.isSupported) {
      ref.listen(captureInboxProvider, (_, next) async {
        final inbox = next.valueOrNull;
        if (inbox != null && await ref.read(captureAccessProvider.future) != null) {
          await ref.read(capturePlatformProvider).setToReview(inbox.toReview.length);
        }
      });
    }
    return widget.child;
  }
}
