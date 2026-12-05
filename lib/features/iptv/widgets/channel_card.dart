import 'package:flutter/material.dart';

import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_decorations.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/features/iptv/widgets/live_widgets.dart';
import 'package:xtremobile/mobile/widgets/tv_focusable.dart';

/// A channel outside its group (last channels, search results): logo and
/// name on a tile of the groups grid.
class ChannelCard extends StatelessWidget {
  const ChannelCard({
    super.key,
    required this.name,
    required this.image,
    required this.onPressed,
    this.autofocus = false,
  });

  final String name;
  final String image;
  final VoidCallback onPressed;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return TVFocusable(
      paintsOwnFocus: true,
      autofocus: autofocus,
      borderRadius: BorderRadius.circular(12),
      onPressed: onPressed,
      child: Builder(
        builder: (context) {
          final lit = TVFocusable.isFocused(context);
          return AnimatedContainer(
            duration: AppTheme.durationFocus,
            curve: AppTheme.curveFocus,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: AppDecorations.tvCard(lit: lit, radius: 12),
            child: Row(
              children: [
                ChannelLogo(
                  url: image,
                  name: name,
                  width: 56,
                  height: 40,
                  inset: true,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.body(
                      fontSize: 15,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                      color: lit ? AppColors.onFocus : AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
