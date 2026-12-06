import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_decorations.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/mobile/widgets/tv_focusable.dart';

/// Title of a tab, with an optional count in quiet tabular figures.
/// 28 dp on TV, 34 dp on a phone, 32 dp on a tablet.
class TabHeaderTitle extends StatelessWidget {
  final String title;
  final int? count;

  const TabHeaderTitle({super.key, required this.title, this.count});

  @override
  Widget build(BuildContext context) {
    final size = switch (FormFactors.of(context)) {
      FormFactor.tv => 28.0,
      FormFactor.tablet => 32.0,
      FormFactor.phone => 34.0,
    };
    final weight = FormFactors.of(context) == FormFactor.phone
        ? FontWeight.w600
        : FontWeight.w500;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: title),
          if (count != null && count! > 0)
            TextSpan(
              text: '  $count',
              style: AppTheme.body(
                fontSize: size * 0.5,
                color: AppColors.textMuted,
                fontFeatures: AppTheme.tabular,
              ),
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTheme.display(fontSize: size, fontWeight: weight),
    );
  }
}

/// Header of the catalogue tabs (Films, Séries): back link, title and count,
/// then the search field. On TV the search field only shows once asked for
/// (rail « Rechercher ») or while a query is active.
class CatalogHeader extends StatelessWidget {
  const CatalogHeader({
    super.key,
    required this.title,
    required this.count,
    required this.backLabel,
    required this.onBack,
    required this.searchController,
    required this.searchFocusNode,
    required this.searchBoxFocusNode,
    required this.searchHint,
    required this.isSearchEditing,
    required this.isSearching,
    required this.showSearchOnTv,
    required this.onSearchChanged,
    required this.onStartEditing,
    required this.onStopEditing,
    required this.onClear,
    this.searchGroups,
    this.onSearchGroupsChanged,
  });

  final String title;
  final int? count;

  /// `Films`: shown as `‹ Films` above the title inside a group.
  final String? backLabel;
  final VoidCallback? onBack;

  final TextEditingController searchController;
  final FocusNode searchFocusNode;

  /// TV: the box around the field. It takes the focus back whenever the
  /// field stops being edited, so the remote is never left with nothing
  /// focused (or trapped in the text).
  final FocusNode searchBoxFocusNode;
  final String searchHint;
  final bool isSearchEditing;
  final bool isSearching;
  final bool showSearchOnTv;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onStartEditing;
  final VoidCallback onStopEditing;
  final VoidCallback onClear;

  /// When set, a « Titres / Groupes et tags » choice shows under the field:
  /// `true` searches the groups (name and tags) instead of the titles.
  final bool? searchGroups;
  final ValueChanged<bool>? onSearchGroupsChanged;

  /// Same insets as the Live TV tab on TV: clear of the overscan.
  static const tvPadding = EdgeInsets.fromLTRB(48, 16, 48, 0);

  /// TV: hands the focus from the text to its box, then on toward
  /// [toward] (the results below, the menu above).
  static void leaveField(
    FocusNode box,
    VoidCallback onStopEditing, {
    TraversalDirection? toward,
  }) {
    box.requestFocus();
    onStopEditing();
    if (toward == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (box.hasPrimaryFocus) box.focusInDirection(toward);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tv = FormFactors.of(context) == FormFactor.tv;
    final showSearch =
        !tv || showSearchOnTv || searchController.text.isNotEmpty;

    final field = Container(
      height: 48,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          const Icon(Icons.search, size: 22, color: AppColors.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: ExcludeFocus(
              excluding: tv && !isSearchEditing,
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                // TV: arrows up/down and Back leave the text instead of
                // moving its cursor, so the remote can always get out.
                onKeyEvent: (node, event) {
                  if (!tv || event is KeyUpEvent) return KeyEventResult.ignored;
                  final key = event.logicalKey;
                  TraversalDirection? toward;
                  if (key == LogicalKeyboardKey.arrowDown) {
                    toward = TraversalDirection.down;
                  } else if (key == LogicalKeyboardKey.arrowUp) {
                    toward = TraversalDirection.up;
                  } else if (key != LogicalKeyboardKey.goBack &&
                      key != LogicalKeyboardKey.escape) {
                    return KeyEventResult.ignored;
                  }
                  leaveField(searchBoxFocusNode, onStopEditing, toward: toward);
                  return KeyEventResult.handled;
                },
                child: TextField(
                  controller: searchController,
                  focusNode: searchFocusNode,
                  readOnly: tv && !isSearchEditing,
                  cursorColor: AppColors.textPrimary,
                  style: AppTheme.body(fontSize: 16),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: searchHint,
                    hintStyle:
                        AppTheme.body(fontSize: 16, color: AppColors.textMuted),
                    filled: false,
                    border: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                  onChanged: onSearchChanged,
                  onSubmitted: (_) => tv
                      ? leaveField(searchBoxFocusNode, onStopEditing)
                      : onStopEditing(),
                ),
              ),
            ),
          ),
          if (isSearching)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          if (searchController.text.isNotEmpty || (tv && showSearchOnTv))
            IconButton(
              tooltip: 'Effacer',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close, size: 20),
              color: AppColors.textMuted,
              onPressed: onClear,
            ),
        ],
      ),
    );

    return Padding(
      padding: tv ? tvPadding : const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (backLabel != null)
            tv
                ? Text(
                    '‹ $backLabel',
                    style: AppTheme.body(
                      fontSize: 14,
                      color: AppColors.textMuted,
                    ),
                  )
                : Align(
                    alignment: Alignment.centerLeft,
                    child: IconButton(
                      tooltip: 'Retour',
                      onPressed: onBack,
                      icon: const Icon(Icons.arrow_back),
                      color: AppColors.textPrimary,
                    ),
                  ),
          if (backLabel != null && tv) const SizedBox(height: 4),
          TabHeaderTitle(title: title, count: count),
          if (showSearch) ...[
            const SizedBox(height: 16),
            if (tv)
              TVFocusable(
                focusNode: searchBoxFocusNode,
                scale: 1.0,
                borderRadius: BorderRadius.circular(12),
                onPressed: () {
                  onStartEditing();
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    searchFocusNode.requestFocus();
                    SystemChannels.textInput.invokeMethod('TextInput.show');
                  });
                },
                child: field,
              )
            else
              field,
            if (searchGroups != null && onSearchGroupsChanged != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  _ScopeChip(
                    label: 'Titres',
                    icon: Icons.movie_outlined,
                    selected: !searchGroups!,
                    onPressed: () => onSearchGroupsChanged!(false),
                  ),
                  const SizedBox(width: 8),
                  _ScopeChip(
                    label: 'Groupes et tags',
                    icon: Icons.folder_outlined,
                    selected: searchGroups!,
                    onPressed: () => onSearchGroupsChanged!(true),
                  ),
                ],
              ),
            ],
          ],
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}

/// What the results area of Films / Séries says while a search has nothing
/// to show yet. While the whole catalogue is first downloaded (a minute on
/// some TVs), [progress] counts the titles read so the screen visibly moves.
class CatalogSearchState extends StatelessWidget {
  const CatalogSearchState({
    super.key,
    required this.searching,
    required this.failed,
    required this.done,
    required this.emptyText,
    required this.unit,
    this.progress,
  });

  final bool searching;
  final bool failed;
  final bool done;
  final String emptyText;

  /// `films`, `séries`.
  final String unit;
  final ValueListenable<int?>? progress;

  @override
  Widget build(BuildContext context) {
    if (searching && progress != null) {
      return ValueListenableBuilder<int?>(
        valueListenable: progress!,
        builder: (context, read, _) => _body(
          context,
          read == null
              ? 'Recherche dans tout le catalogue…'
              : read == 0
                  ? 'Chargement du catalogue…'
                  : 'Chargement du catalogue… ${thousands(read)} $unit',
        ),
      );
    }
    final String? text;
    if (searching) {
      text = 'Recherche dans tout le catalogue…';
    } else if (failed) {
      text = 'Catalogue indisponible, réessayez dans un instant';
    } else if (done) {
      text = emptyText;
    } else {
      text = null;
    }
    if (text == null) return const SizedBox.shrink();
    return _body(context, text);
  }

  Widget _body(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.all(48),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (searching) ...[
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(height: 16),
          ],
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: AppDecorations.textSecondary(context)),
          ),
        ],
      ),
    );
  }

  /// `45000` → `45 000`.
  static String thousands(int n) {
    final digits = n.toString();
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write('\u202f');
      out.write(digits[i]);
    }
    return out.toString();
  }
}

/// One choice of « Titres / Groupes et tags », lit like every focused
/// control of the app.
class _ScopeChip extends StatelessWidget {
  const _ScopeChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TVFocusable(
      paintsOwnFocus: true,
      scale: 1.0,
      borderRadius: BorderRadius.circular(18),
      onPressed: onPressed,
      child: Builder(
        builder: (context) {
          final lit = TVFocusable.isFocused(context);
          final background = lit
              ? AppColors.focus
              : selected
                  ? AppColors.accentFill
                  : AppColors.surface;
          final ink = lit
              ? AppColors.onFocus
              : selected
                  ? AppColors.accent
                  : AppColors.textMuted;
          return Semantics(
            button: true,
            selected: selected,
            label: label,
            child: AnimatedContainer(
              duration: AppTheme.durationFocus,
              curve: AppTheme.curveFocus,
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(selected ? Icons.check : icon, size: 18, color: ink),
                  const SizedBox(width: 6),
                  ExcludeSemantics(
                    child: Text(
                      label,
                      style: AppTheme.body(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: ink,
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
