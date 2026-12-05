import 'package:flutter/material.dart';

import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/mobile/widgets/tv_focusable.dart';

/// A button of a detail page (« Lire », « Ma liste »): the menu's pill, lit
/// like every focused control of the app. [primary] is the page's main
/// action; [active] marks a state that is on (« Dans ma liste »).
class ActionPill extends StatelessWidget {
  const ActionPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.active = false,
    this.autofocus = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool primary;
  final bool active;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return TVFocusable(
      paintsOwnFocus: true,
      autofocus: autofocus,
      scale: 1.0,
      borderRadius: BorderRadius.circular(22),
      onPressed: onPressed,
      child: Builder(
        builder: (context) {
          final lit = TVFocusable.isFocused(context);
          final Color background;
          final Color ink;
          if (lit) {
            background = AppColors.focus;
            ink = AppColors.onFocus;
          } else if (primary) {
            background = AppColors.accentStrong;
            ink = Colors.white;
          } else if (active) {
            background = AppColors.accentFill;
            ink = AppColors.accent;
          } else {
            background = AppColors.surfaceHigh;
            ink = AppColors.textPrimary;
          }
          return Semantics(
            button: true,
            label: label,
            child: AnimatedContainer(
              duration: AppTheme.durationFocus,
              curve: AppTheme.curveFocus,
              height: 44,
              padding: const EdgeInsets.only(left: 16, right: 20),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 20, color: ink),
                  const SizedBox(width: 8),
                  ExcludeSemantics(
                    child: Text(
                      label,
                      style: AppTheme.body(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: ink,
                        fontFeatures: AppTheme.tabular,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
