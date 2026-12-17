import 'package:material_ui/material_ui.dart';

import '../haptics.dart';
import '../models.dart';
import '../theme.dart';

/// Inserts [text] into [value] at the current selection using pure route-search clamping rules.
TextEditingValue applyRouteSearchInsert(TextEditingValue value, String text) {
  final result = insertRouteSearchText(
    value.text,
    text,
    selectionStart: value.selection.isValid ? value.selection.start : null,
    selectionEnd: value.selection.isValid ? value.selection.end : null,
  );
  return TextEditingValue(
    text: result.text,
    selection: TextSelection.collapsed(offset: result.offset),
  );
}

/// Deletes the selected range or preceding character in [value], returning [value] on a no-op.
TextEditingValue applyRouteSearchBackspace(TextEditingValue value) {
  final result = backspaceRouteSearchText(
    value.text,
    selectionStart: value.selection.isValid ? value.selection.start : null,
    selectionEnd: value.selection.isValid ? value.selection.end : null,
  );
  if (result == null) return value;
  return TextEditingValue(
    text: result.text,
    selection: TextSelection.collapsed(offset: result.offset),
  );
}

/// Custom keypad enabling only digits and letters that match routes in the catalog.
class RouteSearchKeyboard extends StatelessWidget {
  const RouteSearchKeyboard({
    super.key,
    required this.enabledDigits,
    required this.enabledLetters,
    required this.onInsert,
    required this.onBackspace,
    required this.onDone,
  });

  static const _alphabet = [
    'A',
    'B',
    'C',
    'D',
    'E',
    'F',
    'G',
    'H',
    'I',
    'J',
    'K',
    'L',
    'M',
    'N',
    'O',
    'P',
    'Q',
    'R',
    'S',
    'T',
    'U',
    'V',
    'W',
    'X',
    'Y',
    'Z',
  ];

  final Set<String> enabledDigits;
  final Set<String> enabledLetters;
  final ValueChanged<String> onInsert;
  final VoidCallback onBackspace;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    final visibleLetters = [
      for (final letter in _alphabet)
        if (enabledLetters.contains(letter)) letter,
    ];
    final zeroEnabled = enabledDigits.contains('0');

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => AppHaptics.prepare(),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.cardSurface,
          border: Border(top: BorderSide(color: tokens.cardBorder)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _LetterBar(letters: visibleLetters, onInsert: onInsert),
                  const SizedBox(height: 8),
                  _NumberKeys(enabledDigits: enabledDigits, onInsert: onInsert),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _KeyboardControl(
                        key: const ValueKey('route-keyboard-done'),
                        tooltip: '完成輸入',
                        onPressed: () {
                          AppHaptics.keyDone();
                          onDone();
                        },
                        variant: _KeyVariant.primary,
                        child: const Icon(Icons.keyboard_hide_outlined),
                      ),
                      const SizedBox(width: 8),
                      _KeyboardControl(
                        key: const ValueKey('route-key-0'),
                        tooltip: '輸入 0',
                        onPressed: zeroEnabled
                            ? () {
                                AppHaptics.keyTap();
                                onInsert('0');
                              }
                            : null,
                        child: const Text('0'),
                      ),
                      const SizedBox(width: 8),
                      _KeyboardControl(
                        key: const ValueKey('route-key-backspace'),
                        tooltip: '刪除',
                        onPressed: () {
                          AppHaptics.keyTap();
                          onBackspace();
                        },
                        variant: _KeyVariant.utility,
                        child: const Icon(Icons.backspace_outlined),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LetterBar extends StatelessWidget {
  const _LetterBar({required this.letters, required this.onInsert});

  static const double _barHeight = 44;
  static const double _keyWidth = 48;
  static const double _spacing = 6;

  final List<String> letters;
  final ValueChanged<String> onInsert;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: _barHeight,
      child: SingleChildScrollView(
        key: const ValueKey('route-keyboard-letters'),
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < letters.length; index++) ...[
              if (index > 0) const SizedBox(width: _spacing),
              SizedBox(
                width: _keyWidth,
                height: _barHeight,
                child: _KeyboardControl(
                  key: ValueKey('route-key-${letters[index]}'),
                  tooltip: '輸入 ${letters[index]}',
                  onPressed: () {
                    AppHaptics.keyTap();
                    onInsert(letters[index]);
                  },
                  expanded: false,
                  minSize: const Size(_keyWidth, _barHeight),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  child: Text(letters[index]),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NumberKeys extends StatelessWidget {
  const _NumberKeys({required this.enabledDigits, required this.onInsert});

  final Set<String> enabledDigits;
  final ValueChanged<String> onInsert;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var row = 0; row < 3; row++) ...[
          if (row > 0) const SizedBox(height: 8),
          Row(
            children: [
              for (var column = 0; column < 3; column++) ...[
                if (column > 0) const SizedBox(width: 8),
                _buildDigitKey('${row * 3 + column + 1}'),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildDigitKey(String digit) {
    final enabled = enabledDigits.contains(digit);
    return _KeyboardControl(
      key: ValueKey('route-key-$digit'),
      tooltip: '輸入 $digit',
      onPressed: enabled
          ? () {
              AppHaptics.keyTap();
              onInsert(digit);
            }
          : null,
      child: Text(digit),
    );
  }
}

enum _KeyVariant { standard, utility, primary }

class _KeyboardControl extends StatelessWidget {
  const _KeyboardControl({
    super.key,
    required this.tooltip,
    required this.onPressed,
    required this.child,
    this.expanded = true,
    this.variant = _KeyVariant.standard,
    this.minSize = const Size(36, 48),
    this.tapTargetSize,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;
  final bool expanded;
  final _KeyVariant variant;
  final Size minSize;
  final MaterialTapTargetSize? tapTargetSize;

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    final enabled = onPressed != null;
    final (background, foreground, borderSide) = switch (variant) {
      _KeyVariant.standard => (
        tokens.subtleSurface,
        tokens.textPrimary,
        BorderSide(color: tokens.cardBorder),
      ),
      _KeyVariant.utility => (
        tokens.stopCodeBg,
        tokens.textPrimary,
        BorderSide(color: tokens.cardBorder),
      ),
      _KeyVariant.primary => (
        tokens.kmbAccent,
        tokens.onOperatorAccent,
        BorderSide.none,
      ),
    };
    final disabledBackground = background.withValues(alpha: 0.35);
    final disabledForeground = tokens.textSecondary.withValues(alpha: 0.38);
    final disabledBorderSide = borderSide == BorderSide.none
        ? BorderSide.none
        : BorderSide(color: tokens.cardBorder.withValues(alpha: 0.45));

    final button = Tooltip(
      message: tooltip,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: background,
          foregroundColor: foreground,
          disabledBackgroundColor: disabledBackground,
          disabledForegroundColor: disabledForeground,
          elevation: 0,
          minimumSize: minSize,
          tapTargetSize: tapTargetSize,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: enabled ? borderSide : disabledBorderSide,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: DefaultTextStyle.merge(
            maxLines: 1,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
            child: child,
          ),
        ),
      ),
    );
    return expanded ? Expanded(child: button) : button;
  }
}
