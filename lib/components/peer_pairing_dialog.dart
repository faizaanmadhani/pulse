import 'package:flutter/material.dart';

import '../models/sync_peer.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Displays [PeerPairingDialog] to let the user verify the 6-digit pairing
/// code and confirm or decline pairing with a peer device.
Future<bool?> showPeerPairingDialog(
  BuildContext context, {
  required PendingPairingRequest request,
  required Future<bool> Function() onConfirm,
  required Future<void> Function() onDecline,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PeerPairingDialog(
      request: request,
      onConfirm: onConfirm,
      onDecline: onDecline,
    ),
  );
}

/// Clean dark/light adaptive dialog for confirming a 6-digit LAN peer pairing
/// verification code.
class PeerPairingDialog extends StatefulWidget {
  final PendingPairingRequest request;
  final Future<bool> Function() onConfirm;
  final Future<void> Function() onDecline;

  const PeerPairingDialog({
    super.key,
    required this.request,
    required this.onConfirm,
    required this.onDecline,
  });

  @override
  State<PeerPairingDialog> createState() => _PeerPairingDialogState();
}

class _PeerPairingDialogState extends State<PeerPairingDialog> {
  bool _isSubmitting = false;

  bool get _isIosPeer =>
      widget.request.peerPlatform.toLowerCase().contains('ios') ||
      widget.request.peerPlatform.toLowerCase().contains('iphone');

  String get _formattedCode {
    final raw = widget.request.verificationCode.trim();
    if (raw.length == 6) {
      return '${raw.substring(0, 3)} ${raw.substring(3, 6)}';
    }
    return raw;
  }

  void _popIfCurrent(bool result) {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && route.isCurrent && Navigator.of(context).canPop()) {
      Navigator.of(context).pop(result);
    }
  }

  Future<void> _handleConfirm() async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);
    try {
      final paired = await widget.onConfirm();
      _popIfCurrent(paired);
    } catch (_) {
      _popIfCurrent(false);
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _handleDecline() async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);
    try {
      await widget.onDecline();
      _popIfCurrent(false);
    } catch (_) {
      _popIfCurrent(false);
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        AppColors.isDark;
    final surface =
        isDark ? const Color(0xFF2C2C2E) : const Color(0xFFFFFFFF);
    final surfaceLow =
        isDark ? const Color(0xFF242426) : const Color(0xFFF2F2F5);
    final onSurface =
        isDark ? const Color(0xFFF5F5F7) : const Color(0xFF1D1D1F);
    final onSurfaceVariant =
        isDark ? const Color(0xFFAEAEB2) : const Color(0xFF515154);
    final borderSubtle =
        isDark ? const Color(0xFF38383A) : const Color(0xFFD2D2D7);
    final accent =
        isDark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF);

    return Dialog(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderSubtle),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: accent.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  _isIosPeer
                      ? Icons.phone_iphone_rounded
                      : Icons.laptop_mac_rounded,
                  size: 28,
                  color: accent,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                widget.request.isIncoming
                    ? 'Pair with ${widget.request.peerName}?'
                    : 'Confirm Pairing Code',
                style: AppTypography.headlineLg.copyWith(
                  color: onSurface,
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                widget.request.isIncoming
                    ? '${widget.request.peerName} (${widget.request.peerPlatform}) wants to sync locally over Wi-Fi. Verify this 6-digit code matches on both devices.'
                    : 'Verify this 6-digit code matches the code shown on ${widget.request.peerName} (${widget.request.peerPlatform}).',
                style: AppTypography.bodySm.copyWith(
                  color: onSurfaceVariant,
                  height: 1.4,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  color: surfaceLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderSubtle),
                ),
                child: Text(
                  _formattedCode,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'SF Mono',
                    fontFamilyFallback: const ['Menlo', 'monospace'],
                    fontSize: 32,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 6,
                    color: onSurface,
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isSubmitting ? null : _handleDecline,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: onSurfaceVariant,
                        side: BorderSide(color: borderSubtle),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text('Decline'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _isSubmitting ? null : _handleConfirm,
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: _isSubmitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('Confirm & Pair'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
