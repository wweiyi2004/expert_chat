import 'package:flutter/material.dart';

/// Derived colour tokens for the chat surface.
///
/// The CSS prototype derives a handful of colours with `color-mix()`
/// (`--app-img-a/b/c`, `--app-img-ink`, `--app-ok`, `--app-warn`). Flutter has
/// no colour-mix function at runtime, so they are computed once when the theme
/// is built and exposed here. Components must read these instead of blending
/// colours themselves — see `docs/design/chat-ui-redesign.html` §12.
@immutable
class ChatPalette extends ThemeExtension<ChatPalette> {
  const ChatPalette({
    required this.imagePlaceholderStart,
    required this.imagePlaceholderEnd,
    required this.imagePlaceholderInk,
    required this.ok,
    required this.warn,
    required this.railLine,
    required this.railThumb,
    required this.railThumbActive,
    required this.brandSoft,
  });

  /// Gradient start for an image placeholder / thumbnail.
  final Color imagePlaceholderStart;

  /// Gradient end for an image placeholder / thumbnail.
  final Color imagePlaceholderEnd;

  /// Label colour drawn on top of the placeholder.
  final Color imagePlaceholderInk;

  /// Success text (terminal output, resolved states).
  final Color ok;

  /// Warning text (failed tool steps, destructive hints).
  final Color warn;

  /// Timeline / scroll rail stroke.
  final Color railLine;

  /// Scroll rail thumb at rest.
  final Color railThumb;

  /// Scroll rail thumb while scrolling or hovered.
  final Color railThumbActive;

  /// Tinted fill behind a selected pill / citation — design `--app-brand-soft`.
  ///
  /// The prototype pins this to `#EEF1FF` for the minimal palette; deriving it
  /// as `primary` at 9% over the page keeps the same weight on the other
  /// themes without hand-listing 22 values.
  final Color brandSoft;

  /// Build from the active [ColorScheme].
  ///
  /// The ratios match the prototype: the placeholder gradient leans on
  /// `primary` at 16% / 28% over the page background, the ink is `primary`
  /// mixed 38% toward `onSurface`, and the semantic colours are desaturated
  /// toward the text colour so they stay legible on tinted palettes.
  factory ChatPalette.from(ColorScheme scheme) {
    final bg = scheme.surface;
    final ink = scheme.onSurface;
    final brand = scheme.primary;
    return ChatPalette(
      imagePlaceholderStart: Color.lerp(bg, brand, 0.16)!,
      imagePlaceholderEnd: Color.lerp(bg, brand, 0.28)!,
      imagePlaceholderInk: Color.lerp(brand, ink, 0.38)!,
      ok: Color.lerp(const Color(0xFF16A34A), ink, 0.22)!,
      warn: Color.lerp(const Color(0xFFD97706), ink, 0.18)!,
      railLine: scheme.outlineVariant,
      railThumb: brand.withValues(alpha: 0.55),
      railThumbActive: brand,
      brandSoft: Color.lerp(bg, brand, 0.09)!,
    );
  }

  @override
  ChatPalette copyWith({
    Color? imagePlaceholderStart,
    Color? imagePlaceholderEnd,
    Color? imagePlaceholderInk,
    Color? ok,
    Color? warn,
    Color? railLine,
    Color? railThumb,
    Color? railThumbActive,
    Color? brandSoft,
  }) => ChatPalette(
    imagePlaceholderStart: imagePlaceholderStart ?? this.imagePlaceholderStart,
    imagePlaceholderEnd: imagePlaceholderEnd ?? this.imagePlaceholderEnd,
    imagePlaceholderInk: imagePlaceholderInk ?? this.imagePlaceholderInk,
    ok: ok ?? this.ok,
    warn: warn ?? this.warn,
    railLine: railLine ?? this.railLine,
    railThumb: railThumb ?? this.railThumb,
    railThumbActive: railThumbActive ?? this.railThumbActive,
    brandSoft: brandSoft ?? this.brandSoft,
  );

  @override
  ChatPalette lerp(ThemeExtension<ChatPalette>? other, double t) {
    if (other is! ChatPalette) return this;
    return ChatPalette(
      imagePlaceholderStart:
          Color.lerp(imagePlaceholderStart, other.imagePlaceholderStart, t)!,
      imagePlaceholderEnd:
          Color.lerp(imagePlaceholderEnd, other.imagePlaceholderEnd, t)!,
      imagePlaceholderInk:
          Color.lerp(imagePlaceholderInk, other.imagePlaceholderInk, t)!,
      ok: Color.lerp(ok, other.ok, t)!,
      warn: Color.lerp(warn, other.warn, t)!,
      railLine: Color.lerp(railLine, other.railLine, t)!,
      railThumb: Color.lerp(railThumb, other.railThumb, t)!,
      railThumbActive: Color.lerp(railThumbActive, other.railThumbActive, t)!,
      brandSoft: Color.lerp(brandSoft, other.brandSoft, t)!,
    );
  }
}
