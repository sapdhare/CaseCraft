import 'package:material_ui/material_ui.dart';
import 'package:local_auth/local_auth.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../widgets/app_ui.dart';

final _auth = LocalAuthentication();

/// Fingerprint / face / device PIN check. True when the user proved it's them.
/// Devices without screen authentication cannot verify identity.
Future<bool> confirmIdentity(String reason) async {
  try {
    if (!await _auth.isDeviceSupported()) return false;
    return await _auth.authenticate(localizedReason: reason);
  } catch (_) {
    return false;
  }
}

Future<bool> deviceCanLock() async {
  try {
    return await _auth.isDeviceSupported();
  } catch (_) {
    return false;
  }
}

/// Covers the whole app when App lock is on: at launch and after 30 s in the background.
class LockGate extends StatefulWidget {
  final Widget child;
  const LockGate({super.key, required this.child});
  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  late bool _locked = context.read<AppState>().appLockEnabled;
  DateTime? _backgroundedAt;
  bool _covered = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_locked) WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _backgroundedAt ??= DateTime.now();
      if (mounted) setState(() => _covered = true);
    } else if (state == AppLifecycleState.resumed) {
      final away = _backgroundedAt == null
          ? Duration.zero
          : DateTime.now().difference(_backgroundedAt!);
      _backgroundedAt = null;
      if (mounted) setState(() => _covered = false);
      if (!_busy &&
          context.read<AppState>().appLockEnabled &&
          away >= const Duration(seconds: 30)) {
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() => _locked = true);
        _unlock();
      }
    }
  }

  Future<void> _unlock() async {
    if (_busy) return;
    _busy = true;
    final ok = await confirmIdentity('Unlock CaseCraft');
    _busy = false;
    if (ok && mounted) setState(() => _locked = false);
  }

  // The app stays mounted under the lock so open screens and half-filled forms survive.
  @override
  Widget build(BuildContext context) => Stack(
    children: [
      ExcludeFocus(
        excluding: _locked || _covered,
        child: ExcludeSemantics(
          excluding: _locked || _covered,
          child: IgnorePointer(
            ignoring: _locked || _covered,
            child: widget.child,
          ),
        ),
      ),
      if (_locked || _covered)
        Positioned.fill(
          child: Material(
            color: ink,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandMark(size: 72),
                  const SizedBox(height: 20),
                  const Text(
                    'CaseCraft is locked',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 22),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: gold,
                      foregroundColor: ink,
                    ),
                    onPressed: _unlock,
                    icon: const Icon(Icons.fingerprint_rounded),
                    label: const Text('Unlock'),
                  ),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}
