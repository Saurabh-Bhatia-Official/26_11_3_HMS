import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Shared responsive breakpoints matching CareSync HMS supported viewports:
/// - Large Desktop: >= 1600 (1920x1080)
/// - Desktop / Laptop: >= 1100 (1440x900, 1366x768, 1280x800)
/// - Tablet Landscape / Small Window: >= 768 (1024x768, 800x600)
/// - Mobile / Small Portrait: < 768 (600x800)
abstract class ResponsiveBreakpoints {
  ResponsiveBreakpoints._();

  static const double largeDesktop = 1600;
  static const double desktop = 1100;
  static const double tablet = 768;
  static const double compact = 600;

  static bool isLargeDesktop(double width) => width >= largeDesktop;
  static bool isDesktop(double width) => width >= desktop;
  static bool isTablet(double width) => width >= tablet && width < desktop;
  static bool isCompact(double width) => width < tablet;

  static EdgeInsets pagePadding(double width) {
    if (width >= largeDesktop) {
      return const EdgeInsets.symmetric(horizontal: 32, vertical: 24);
    }
    if (width >= desktop) {
      return const EdgeInsets.all(24);
    }
    if (width >= tablet) {
      return const EdgeInsets.all(16);
    }
    return const EdgeInsets.all(12);
  }

  /// Clamps dialog content width safely inside the viewport so popups never
  /// overflow horizontally on 800x600 or 600x800 windows.
  static double dialogWidth(BuildContext context, {double maxWidth = 520}) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    return math.max(280, math.min(maxWidth, screenWidth - 48));
  }
}

/// Centers page content with adaptive horizontal padding and a clean max width.
class ResponsivePageBody extends StatelessWidget {
  const ResponsivePageBody({
    super.key,
    required this.child,
    this.maxWidth = 1480,
    this.scrollable = false,
  });

  final Widget child;
  final double maxWidth;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final padding = ResponsiveBreakpoints.pagePadding(constraints.maxWidth);
        final inner = Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Padding(padding: padding, child: child),
          ),
        );
        return scrollable ? SingleChildScrollView(child: inner) : inner;
      },
    );
  }
}

/// Arranges two panels side-by-side when constraints allow, or stacks them
/// vertically on narrower windows without overflowing.
class ResponsiveTwoColumn extends StatelessWidget {
  const ResponsiveTwoColumn({
    super.key,
    required this.primary,
    required this.secondary,
    this.breakpoint = 900,
    this.spacing = 16,
    this.primaryFlex = 1,
    this.secondaryFlex = 1,
  });

  final Widget primary;
  final Widget secondary;
  final double breakpoint;
  final double spacing;
  final int primaryFlex;
  final int secondaryFlex;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < breakpoint) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              primary,
              SizedBox(height: spacing),
              secondary,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: primaryFlex, child: primary),
            SizedBox(width: spacing),
            Expanded(flex: secondaryFlex, child: secondary),
          ],
        );
      },
    );
  }
}
