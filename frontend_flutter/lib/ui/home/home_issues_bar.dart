import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import 'home_issues.dart';

/// Bar above the bottom navigation with one swipeable message per issue.
class HomeIssuesBar extends StatelessWidget {
  const HomeIssuesBar({
    super.key,
    required this.issues,
    required this.onAction,
    required this.onAccountTap,
  });

  final List<HomeIssue> issues;
  final ValueChanged<HomeIssue> onAction;

  /// Called with the id of the account the tapped message links to. A message
  /// without one does the same as its button when tapped.
  final ValueChanged<String> onAccountTap;

  @override
  Widget build(BuildContext context) {
    return _IssuePages(
      // Back to the first message whenever the messages change.
      key: ValueKey(issues.map((i) => i.message).join('\n')),
      issues: issues,
      onAction: onAction,
      onAccountTap: onAccountTap,
    );
  }
}

typedef _Tone = ({Color background, Color border, Color text, Color strong});

// Tinted, so the bar stands out from the white cards above it.
const _Tone _amber = (
  background: Color(0xFFFEF3C7),
  border: Color(0xFFFCD34D),
  text: Color(0xFF92400E),
  strong: Color(0xFFB45309),
);
const _Tone _red = (
  background: Color(0xFFFEECEC),
  border: Color(0xFFF8B4B4),
  text: Color(0xFF9B1C1C),
  strong: AppColors.loss,
);

/// Amber for pending drafts, red for anything negative.
_Tone _toneOf(HomeIssue issue) =>
    issue.action == HomeIssueAction.settleDrafts ? _amber : _red;

class _IssuePages extends StatefulWidget {
  const _IssuePages({
    super.key,
    required this.issues,
    required this.onAction,
    required this.onAccountTap,
  });

  final List<HomeIssue> issues;
  final ValueChanged<HomeIssue> onAction;
  final ValueChanged<String> onAccountTap;

  @override
  State<_IssuePages> createState() => _IssuePagesState();
}

class _IssuePagesState extends State<_IssuePages> {
  int _page = 0;

  static const _textStyle = TextStyle(
    fontSize: 13,
    height: 1.3,
    fontWeight: FontWeight.w400,
  );
  static const _minLines = 2;
  static const _maxLines = 4;
  static const _bottomRowHeight = 34.0;
  static const _iconSize = 18.0;
  static const _iconGap = 8.0;
  static const _padding = EdgeInsets.fromLTRB(14, 10, 10, 10);

  // The + button sticks out 22 px above the bottom navigation.
  static const _margin = EdgeInsets.fromLTRB(12, 4, 12, 28);

  @override
  Widget build(BuildContext context) {
    final issues = widget.issues;
    final tone = _toneOf(issues[_page]);

    return LayoutBuilder(
      builder: (context, constraints) => _bar(
        tone,
        _textHeight(context, constraints.maxWidth - _margin.horizontal),
      ),
    );
  }

  Widget _bar(_Tone tone, double textHeight) {
    final issues = widget.issues;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      margin: _margin,
      height: textHeight + _bottomRowHeight + _padding.vertical + 6,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tone.background,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: tone.border),
        boxShadow: [
          BoxShadow(
            color: tone.strong.withAlpha(30),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Stack(
        children: [
          ScrollConfiguration(
            // Lets a mouse swipe it too, for the web version.
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
            child: PageView.builder(
              itemCount: issues.length,
              onPageChanged: (i) => setState(() => _page = i),
              itemBuilder: (context, i) => _message(issues[i]),
            ),
          ),
          if (issues.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: 8,
              child: IgnorePointer(child: _dots(issues.length, tone)),
            ),
        ],
      ),
    );
  }

  TextSpan _span(HomeIssue issue, [TextStyle? style]) => TextSpan(
    style: style,
    text: issue.text.before,
    children: [
      TextSpan(
        text: issue.text.link,
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          decoration: TextDecoration.underline,
        ),
      ),
      TextSpan(text: issue.text.after),
    ],
  );

  /// Room for the longest message, so the bar keeps its height while swiping.
  double _textHeight(BuildContext context, double barWidth) {
    final scaler = MediaQuery.textScalerOf(context);
    final style = DefaultTextStyle.of(context).style.merge(_textStyle);
    var height =
        scaler.scale(_textStyle.fontSize!) * _textStyle.height! * _minLines;
    final textWidth =
        barWidth -
        _padding.horizontal -
        _iconSize -
        _iconGap -
        2; // 2 = borders
    for (final issue in widget.issues) {
      final painter = TextPainter(
        text: _span(issue, style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: _maxLines,
      )..layout(maxWidth: textWidth);
      if (painter.height > height) height = painter.height;
      painter.dispose();
    }
    return height;
  }

  Widget _message(HomeIssue issue) {
    final tone = _toneOf(issue);
    final account = issue.account;
    return Padding(
      padding: _padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            // All of the text, as the link alone is a small target.
            child: Semantics(
              link: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: account == null
                    ? () => widget.onAction(issue)
                    : () => widget.onAccountTap(account.id),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_rounded,
                        size: _iconSize,
                        color: tone.strong,
                      ),
                      const SizedBox(width: _iconGap),
                      Expanded(
                        child: Text.rich(
                          _span(issue),
                          style: _textStyle.copyWith(color: tone.text),
                          maxLines: _maxLines,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: _bottomRowHeight,
            child: Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: () => widget.onAction(issue),
                style: FilledButton.styleFrom(
                  backgroundColor: tone.strong,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, _bottomRowHeight),
                  // Otherwise it gets shorter in a desktop browser.
                  visualDensity: VisualDensity.standard,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: Text(issue.action.label),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dots(int count, _Tone tone) => Semantics(
    label: 'Message ${_page + 1} of $count',
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 6,
            height: 6,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i == _page ? tone.strong : tone.border,
            ),
          ),
      ],
    ),
  );
}
