import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

/// Responsive breakpoint & adaptive modal helpers for macOS desktop and iOS mobile.
class Responsive {
  Responsive._();

  static const double compactBreakpoint = 760.0;
  static const double phoneBreakpoint = 600.0;

  /// True when the viewport width is narrower than the desktop shell threshold (< 760pt).
  static bool isCompact(BuildContext context) =>
      MediaQuery.sizeOf(context).width < compactBreakpoint;

  /// True for phone-sized viewports (< 600pt).
  static bool isPhone(BuildContext context) =>
      MediaQuery.sizeOf(context).width < phoneBreakpoint;

  /// Standard page padding: tighter on compact/iPhone viewports, spacious on desktop.
  static EdgeInsets pagePadding(BuildContext context) => isCompact(context)
      ? const EdgeInsets.symmetric(horizontal: 16, vertical: 14)
      : const EdgeInsets.all(24);

  /// Presents a draggable rounded bottom sheet on compact viewports and a
  /// standard dialog on desktop.
  static Future<T?> showAdaptiveModal<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    bool barrierDismissible = true,
  }) {
    if (isCompact(context)) {
      return showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        isDismissible: barrierDismissible,
        enableDrag: barrierDismissible,
        useSafeArea: true,
        backgroundColor: AppColors.surfaceContainer,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (sheetContext) {
          final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
          return Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.72,
              minChildSize: 0.35,
              maxChildSize: 0.94,
              builder: (innerContext, scrollController) {
                return Container(
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainer,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(20),
                    ),
                    border: Border(
                      top: BorderSide(color: AppColors.borderSubtle),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: 10),
                      Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.outlineVariant,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: SingleChildScrollView(
                          controller: scrollController,
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                          child: builder(innerContext),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      );
    }

    return showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: builder,
    );
  }
}
