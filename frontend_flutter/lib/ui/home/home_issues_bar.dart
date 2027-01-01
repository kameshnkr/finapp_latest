import 'dart:math';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import 'home_issues.dart';

/// Bar above the bottom navigation with one swipeable message per issue. Only
/// its buttons go anywhere, so that nothing about it is hidden.
class HomeIssuesBar extends StatelessWidget {
  const HomeIssuesBar({
    super.key,
    required this.issues,
    required this.onAction,
    required this.onShow,
    required this.onDismiss,
  });

  final List<HomeIssue> issues;
  final ValueChanged<HomeIssue> onAction;

  /// Goes to the account or budget a message is about.
  final ValueChanged<HomeIssue> onShow;

  /// Closes the message that is shown, not the others.
  final ValueChanged<HomeIssue> onDismiss;

  @override
  Widget build(BuildContext context) {
    return _IssuePages(
      issues: issues,
      onAction: onAction,
      onShow: onShow,
      onDismiss: onDismiss,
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
const _Tone _blue = (
  background: Color(0xFFE8F0FE),
  border: Color(0xFFB3CDFB),
  text: Color(0xFF1E3A6E),
  strong: AppColors.amount,
);
const _Tone _red = (
  background: Color(0xFFFEECEC),
  border: Color(0xFFF8B4B4),
  text: Color(0xFF9B1C1C),
  strong: AppColors.loss,
);

/// Blue for information, amber for what waits for the user, red for anything
/// negative or failed.
_Tone _toneOf(HomeIssue issue) => switch (issue.action) {
  HomeIssueAction.gotIt || HomeIssueAction.viewUpload => _blue,
  HomeIssueAction.settleDrafts || HomeIssueAction.reviewUpload => _amber,
  _ => _red,
};

class _IssuePages extends StatefulWidget {
  const _IssuePages({
    required this.issues,
    required this.onAction,
    required this.onShow,
    required this.onDismiss,
  });

  final List<HomeIssue> issues;
  final ValueChanged<HomeIssue> onAction;
  final ValueChanged<HomeIssue> onShow;
  final ValueChanged<HomeIssue> onDismiss;

  @override
  State<_IssuePages> createState() => _IssuePagesState();
}

class _IssuePagesState extends State<_IssuePages> {
  int _page = 0;
  PageController _pages = PageController();

  @override
  void didUpdateWidget(_IssuePages old) {
    super.didUpdateWidget(old);
    final before = [for (final i in old.issues) i.message];
    final now = [for (final i in widget.issues) i.message];
    if (listEquals(before, now)) return;
    // With only the shown one gone, on to the next. Otherwise back to the first.
    before.removeAt(_page);
    _page = listEquals(before, now) ? min(_page, now.length - 1) : 0;
    final unused = _pages;
    WidgetsBinding.instance.addPostFrameCallback((_) => unused.dispose());
    _pages = PageController(initialPage: _page);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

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
  static const _closeSize = 32.0;

  /// Between the text and the end of the padding, for the close button.
  static const _closeSpace = 26.0;

  /// More than this are a number, to leave room for the buttons.
  static const _maxDots = 5;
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
              key: ObjectKey(_pages),
              controller: _pages,
              itemCount: issues.length,
              onPageChanged: (i) => setState(() => _page = i),
              itemBuilder: (context, i) => _message(issues[i]),
            ),
          ),
          if (issues.length > 1)
            Positioned(
              // In line with the text
              left: _padding.left + _iconSize + _iconGap,
              bottom: 10,
              height: _bottomRowHeight,
              child: IgnorePointer(
                child: Center(child: _position(issues.length, tone)),
              ),
            ),
          Positioned(
            top: 3,
            right: 3,
            width: _closeSize,
            height: _closeSize,
            child: IconButton(
              onPressed: () => widget.onDismiss(issues[_page]),
              tooltip: 'Dismiss',
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.standard,
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(Icons.close_rounded, size: 18, color: tone.text),
            ),
          ),
        ],
      ),
    );
  }

  TextSpan _span(HomeIssue issue, [TextStyle? style]) => TextSpan(
    style: style,
    children: [
      for (final part in issue.text)
        TextSpan(
          text: part.text,
          style: part.isName
              ? const TextStyle(fontWeight: FontWeight.w700)
              : null,
        ),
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
        _closeSpace -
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
    final buttonText = Theme.of(
      context,
    ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700);
    return Padding(
      padding: _padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    _toneOf(issue) == _blue
                        ? Icons.info_rounded
                        : Icons.error_rounded,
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
                  const SizedBox(width: _closeSpace),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Padding(
            // Room for the dots
            padding: EdgeInsets.only(left: widget.issues.length > 1 ? 86 : 0),
            child: SizedBox(
              height: _bottomRowHeight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Row(
                  children: [
                    if (issue.canShow)
                      TextButton(
                        onPressed: () => widget.onShow(issue),
                        style: TextButton.styleFrom(
                          foregroundColor: tone.strong,
                          minimumSize: const Size(0, _bottomRowHeight),
                          visualDensity: VisualDensity.standard,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          textStyle: buttonText,
                        ),
                        child: const Text('Show Me'),
                      ),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: () => widget.onAction(issue),
                      style: FilledButton.styleFrom(
                        backgroundColor: tone.strong,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, _bottomRowHeight),
                        // Otherwise it gets shorter in a desktop browser.
                        visualDensity: VisualDensity.standard,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: buttonText,
                      ),
                      child: Text(issue.action.label),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Which message this is: dots, or "2/7" when there are many.
  Widget _position(int count, _Tone tone) => Semantics(
    label: 'Message ${_page + 1} of $count',
    excludeSemantics: true,
    child: count > _maxDots
        ? Text(
            '${_page + 1}/$count',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: tone.text,
            ),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < count; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 6,
                  height: 6,
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i == _page ? tone.strong : tone.border,
                  ),
                ),
            ],
          ),
  );
}
